using System.ComponentModel;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using Festival.Core.Domain;

namespace Festival.Core.ViewModels;

#region Overview
/// <summary>
/// <c>/leaderboards</c>: a top-ten card per Settings-visible instrument plus one per band size, sharing a Rank By
/// metric (web <c>LeaderboardsOverviewPage.tsx</c>, Apple <c>LeaderboardsScreen</c>). Cards load independently
/// and each has its own retry; the selected player is highlighted in place or spotlighted below each card.
/// </summary>
public sealed partial class LeaderboardsViewModel : ObservableObject
{
    private RankingMetric? visitMetric;
    private readonly FestivalSession session;
    private readonly OwnRankingReader? reader;
    private readonly ComboRankingReader? comboReader;
    private CancellationTokenSource? load;
    private string? loadedKey;
    private bool attached;

    /// <summary>Creates the overview.</summary>
    /// <param name="session">Shared session.</param>
    /// <param name="reader">Selected player's own-row reader (defaults to the public single-account read).</param>
    /// <param name="comboReader">Selected player's combo-row reader (defaults to the public single-account combo read).</param>
    public LeaderboardsViewModel(FestivalSession session, OwnRankingReader? reader = null, ComboRankingReader? comboReader = null)
    {
        this.session = session;
        this.reader = reader ?? LeaderboardPreferences.DefaultReader(session);
        this.comboReader = comboReader ?? LeaderboardPreferences.DefaultComboReader(session);
        metric = LeaderboardPreferences.RankBy(session);
        LoadSwap = new LoadSwap(session.Time);
        LoadSwap.ContentRevealed += (_, _) => QuickLinks.IsContentShown = true;
    }

    /// <summary>Metrics offered by the Rank By picker (web <c>getEnabledRankingMetrics</c>).</summary>
    public IReadOnlyList<RankingMetric> MetricOptions => RankingMetricInfo.Enabled(session.Settings.ExperimentalRanks);

    /// <summary>Whether the Rank By picker shows: only with Settings' Experimental Ranks on, as on the web.</summary>
    public bool ShowRankBy => session.Settings.ExperimentalRanks;

    /// <summary>Shared Rank By metric (band cards narrow it; Max Score falls back to Total Score).</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(MetricLabel), nameof(MetricButtonName))]
    private RankingMetric metric;

    /// <summary>
    /// Player cards in page order (web <c>resolveSupportedRankingScopes</c>, issue #602): per family, the combo board first
    /// when two or more OG band or Pro Strings instruments are visible, then each visible instrument.
    /// </summary>
    [ObservableProperty]
    private List<RankingCardViewModel> instrumentCards = [];

    /// <summary>
    /// Whether the page content may show: false while a load's first <see cref="RevealCardCount"/> instrument cards are
    /// still loading, so the page shows one spinner and then fades its cards in (web page-ready gate, operator batch 6.41)
    /// instead of appearing as a wall of skeletons.
    /// </summary>
    [ObservableProperty]
    private bool isReady;

    /// <summary>Instrument cards that settle (rows, empty or failed) before the page is revealed: the first screenful.</summary>
    public const int RevealCardCount = 4;

    /// <summary>Band cards (Duos, Trios, Quads).</summary>
    [ObservableProperty]
    private List<BandRankingCardViewModel> bandCards = [];

    /// <summary>Quick Links: one per card in page order (web <c>instrument:&lt;key&gt;</c>, <c>band:&lt;type&gt;</c>). Held until the
    /// first reveal's cards enter (web <c>loadPhase === ContentIn</c>, after the spinner's fade-out), then kept while later
    /// reloads run (load-transition R1, issue #649).</summary>
    public QuickLinksViewModel QuickLinks { get; } = new("Leaderboards Quick Links", contentShown: false);

    /// <summary>Whole-page cards load-swap gate.</summary>
    public LoadSwap LoadSwap { get; }

    /// <summary>Whether load-swap motion is allowed; the app layer supplies <c>Motion.Allowed</c>.</summary>
    public Func<bool> AnimateLoadSwaps { get; set; } = () => false;

    /// <summary>Picker label.</summary>
    public string MetricLabel => Metric.Label();

    /// <summary>Accessible name of the Rank By button.</summary>
    public string MetricButtonName => $"Rank by: {Metric.Label()}";

    /// <summary>Reload identity: metric, visible instruments and selected player.</summary>
    private string Key => $"{Metric.ServiceId()}|{string.Join(',', session.Settings.VisibleInstruments)}|{session.SelectedPlayer?.AccountId}";

    /// <summary>Starts following selection and Settings changes, loading if anything changed.</summary>
    /// <param name="rankBy">Optional route metric for this visit, without changing the saved choice.</param>
    /// <returns>Load task.</returns>
    public Task ActivateAsync(string? rankBy = null)
    {
        visitMetric = rankBy is null ? null : RankingMetricInfo.Coerce(rankBy);
        SyncRankBy();
        if (!attached)
        {
            session.PropertyChanged += OnSessionChanged;
            attached = true;
        }
        return loadedKey == Key ? Task.CompletedTask : LoadAsync();
    }

    /// <summary>
    /// Stops following the session while another page is shown (no background reloads). An unfinished load is
    /// cancelled and repeated on the next activation; finished cards are kept.
    /// </summary>
    public void Deactivate()
    {
        if (attached) session.PropertyChanged -= OnSessionChanged;
        attached = false;
        if (InstrumentCards.Any(c => c.IsLoading) || BandCards.Any(c => c.IsLoading))
        {
            load?.Cancel();
            loadedKey = null;
        }
    }

    /// <summary>Selects a metric, persists it (web <c>saveLeaderboardRankBy</c>) and reloads.</summary>
    /// <param name="value">Metric.</param>
    /// <returns>Load task.</returns>
    [RelayCommand]
    public Task SelectMetricAsync(RankingMetric value)
    {
        if (!session.Settings.ExperimentalRanks) return Task.CompletedTask;
        value = value.Gate(session.Settings.ExperimentalRanks);
        visitMetric = null;
        if (value == Metric && loadedKey == Key)
        {
            session.UpdateSettings(s => s with { LeaderboardRankBy = value.ServiceId() });
            return Task.CompletedTask;
        }
        Metric = value;
        // Start the load first so the settings-change notification sees an up-to-date key (it used to start a second,
        // cancelling load of every card).
        var loading = LoadAsync();
        session.UpdateSettings(s => s with { LeaderboardRankBy = value.ServiceId() });
        return loading;
    }

    /// <summary>Rebuilds every card and loads them concurrently.</summary>
    /// <returns>Load task.</returns>
    [RelayCommand]
    public async Task LoadAsync()
    {
        load?.Cancel();
        load = new CancellationTokenSource();
        var token = load.Token;
        var swap = LoadSwap.BeginReloadAsync(AnimateLoadSwaps(), IsReady && LoadSwap.ContentVisible);
        loadedKey = Key;
        var visible = session.Settings.VisibleInstruments;
        var cards = RankingBoard.Scopes(visible)
            .Select(b => new RankingCardViewModel(session, b, Metric, reader, comboReader)).ToList();
        var bands = BandTypeInfo.All.Select(b => new BandRankingCardViewModel(session, b, Metric.ToBandMetric())).ToList();
        var swapRequest = await swap;
        if (token.IsCancellationRequested) return;
        InstrumentCards = cards;
        BandCards = bands;
        QuickLinks.SetSections(cards.Select(c => c.Board.IsCombo
                ? new QuickLinkSection(c.QuickLinkId, c.Title, ComboQuickLinkGlyph)
                : new QuickLinkSection(c.QuickLinkId, c.Title, Instrument: c.Instrument))
            .Concat(bands.Select(b => new QuickLinkSection(b.QuickLinkId, b.Title, BandQuickLinkGlyph))));
        IsReady = false;
        using var gate = new SemaphoreSlim(MaxConcurrentLoads);
        var loads = cards.Select(c => Throttled(gate, () => c.LoadAsync(token)))
            .Concat(bands.Select(b => Throttled(gate, () => b.LoadAsync(token)))).ToList();
        // Instrument cards start first (the gate admits them in order), so the first screenful settles first. The reveal
        // waits for their top tens only: a selected player's own row arrives later in its card (web: player rankings are
        // not part of the page's load phase), and once one of them has settled a slow board (a cold combo read took
        // 5.5 s, #649) shows its own skeleton after RevealDeadline rather than holding the whole page behind the spinner.
        var first = Math.Min(RevealCardCount, cards.Count);
        await RevealGateAsync(cards.Take(first).Select((c, i) => Task.WhenAny(c.RowsSettled, loads[i])), token);
        if (!token.IsCancellationRequested)
            await LoadSwap.CommitAsync(swapRequest, () => IsReady = true, AnimateLoadSwaps());
        await Task.WhenAll(loads);
        if (!token.IsCancellationRequested) IsReady = true;
    }

    /// <summary>
    /// Longest the rest of the first screenful's top tens hold the page behind its spinner once one of them has settled;
    /// cards still reading then show their own skeleton, as the cards below the first screenful always do (issue #649).
    /// A page whose first-screen boards are all still reading keeps its spinner rather than revealing only skeletons.
    /// </summary>
    public static readonly TimeSpan RevealDeadline = TimeSpan.FromSeconds(1);

    /// <summary>
    /// Waits until the given cards' top tens settle, or <see cref="RevealDeadline"/> after the first of them settles,
    /// whichever is first.
    /// </summary>
    /// <param name="settled">The first screenful's top-ten tasks (each completes on settling or on the card's load ending).</param>
    /// <param name="cancellationToken">Cancelled by a newer load.</param>
    /// <returns>Wait task (never faults).</returns>
    private async Task RevealGateAsync(IEnumerable<Task> settled, CancellationToken cancellationToken)
    {
        var tops = settled.ToList();
        if (tops.Count == 0) return;
        var all = Task.WhenAll(tops);
        await Task.WhenAny(tops);
        if (all.IsCompleted) return;
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        await Task.WhenAny(all, Task.Delay(RevealDeadline, session.Time, deadline.Token));
        deadline.Cancel();
    }

    /// <summary>Glyph for combo sections (the Rivals hub's combo glyph; the web shows the combo's instrument icons).</summary>
    public const string ComboQuickLinkGlyph = "\uE8D6";

    /// <summary>People glyph for band sections (web <c>IoPeople</c>).</summary>
    public const string BandQuickLinkGlyph = "\uE716";

    /// <summary>Card reads in flight at once (twelve cards would otherwise open twelve connections together).</summary>
    public const int MaxConcurrentLoads = 4;

    /// <summary>Runs one card load inside the concurrency gate.</summary>
    /// <param name="gate">Shared gate.</param>
    /// <param name="load">Card load.</param>
    /// <returns>Load task.</returns>
    private static async Task Throttled(SemaphoreSlim gate, Func<Task> load)
    {
        await gate.WaitAsync();
        try
        {
            await load();
        }
        finally
        {
            gate.Release();
        }
    }

    /// <summary>
    /// Re-derives the metric from the saved Rank By and Settings' Experimental Ranks (web: <c>coerceRankingMetric</c>
    /// on every render): turning the toggle off falls back to Total Score; turning it on restores the saved metric.
    /// </summary>
    private void SyncRankBy()
    {
        Metric = visitMetric is { } requested
            ? requested.Gate(session.Settings.ExperimentalRanks)
            : LeaderboardPreferences.RankBy(session);
        OnPropertyChanged(nameof(ShowRankBy));
        OnPropertyChanged(nameof(MetricOptions));
    }

    /// <summary>Reloads when the selected player, visible instruments or the allowed metric change.</summary>
    /// <param name="sender">Session.</param>
    /// <param name="e">Changed property.</param>
    private void OnSessionChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName != nameof(FestivalSession.Settings)) return;
        SyncRankBy();
        if (loadedKey != Key) _ = LoadAsync();
    }
}
#endregion

#region Preferences
/// <summary>Persisted Rank By metric and the default own-row reader shared by the rankings pages.</summary>
public static class LeaderboardPreferences
{
    /// <summary>
    /// Saved Rank By metric (<c>AppSettings.LeaderboardRankBy</c>), coerced like <c>coerceRankingMetric</c>: Total Score
    /// while Settings' Experimental Ranks is off (the saved value is kept for when it is turned back on).
    /// </summary>
    /// <param name="session">Shared session.</param>
    /// <returns>Metric.</returns>
    public static RankingMetric RankBy(FestivalSession session) =>
        RankingMetricInfo.Coerce(session.Settings.LeaderboardRankBy, session.Settings.ExperimentalRanks);

    /// <summary>
    /// Reads the selected player's own row through <c>GET /api/rankings/{instrument}/{accountId}</c>
    /// (pure read; 404 → unranked → <see langword="null"/>).
    /// </summary>
    /// <param name="session">Shared session.</param>
    /// <returns>Reader.</returns>
    public static OwnRankingReader DefaultReader(FestivalSession session) => async (instrument, accountId, cancellationToken) =>
        (await session.Api.GetPlayerInstrumentRankingAsync(instrument, accountId, cancellationToken)).Ranking;

    /// <summary>
    /// Reads the selected player's combo row through <c>GET /api/rankings/combo/{accountId}?combo=&amp;rankBy=</c>
    /// (pure read; 404 → unranked → <see langword="null"/>).
    /// </summary>
    /// <param name="session">Shared session.</param>
    /// <returns>Reader.</returns>
    public static ComboRankingReader DefaultComboReader(FestivalSession session) => async (board, accountId, metric, cancellationToken) =>
        await session.Api.GetPlayerComboRankingAsync(board, accountId, metric, cancellationToken);

    /// <summary>The own-row read for one board and metric: the instrument reader, or the combo reader for a combo board.</summary>
    /// <param name="board">Board.</param>
    /// <param name="metric">Rank By metric (a combo row has one rank, for this metric).</param>
    /// <param name="reader">Instrument reader.</param>
    /// <param name="comboReader">Combo reader.</param>
    /// <returns>Read, or <see langword="null"/> when the board's reader is missing.</returns>
    public static Func<string, CancellationToken, Task<AccountRankingEntry?>>? BoardReader(
        RankingBoard board, RankingMetric metric, OwnRankingReader? reader, ComboRankingReader? comboReader) =>
        board.IsCombo
            ? comboReader is null ? null : (account, token) => comboReader(board, account, metric, token)
            : reader is null ? null : (account, token) => reader(board.Instrument, account, token);
}
#endregion

#region Instrument card
/// <summary>
/// One board's top-ten card (an instrument, or a within-group combo as on the web's Compete page, issue #602) with loading,
/// empty, failed and rows states plus the selected-player spotlight.
/// </summary>
public sealed partial class RankingCardViewModel : ObservableObject
{
    private readonly FestivalSession session;

    /// <summary>Creates a card.</summary>
    /// <param name="session">Shared session.</param>
    /// <param name="instrument">Board.</param>
    /// <param name="metric">Rank By metric.</param>
    /// <param name="reader">Own-row reader.</param>
    public RankingCardViewModel(FestivalSession session, Instrument instrument, RankingMetric metric, OwnRankingReader? reader)
        : this(session, RankingBoard.Single(instrument), metric, reader, null)
    {
    }

    /// <summary>Creates a card for any board.</summary>
    /// <param name="session">Shared session.</param>
    /// <param name="board">Instrument or combo board.</param>
    /// <param name="metric">Rank By metric.</param>
    /// <param name="reader">Own-row reader for an instrument board.</param>
    /// <param name="comboReader">Own-row reader for a combo board.</param>
    public RankingCardViewModel(FestivalSession session, RankingBoard board, RankingMetric metric, OwnRankingReader? reader,
        ComboRankingReader? comboReader)
    {
        this.session = session;
        Board = board;
        Metric = metric;
        SkeletonRows = LeaderboardRowMetrics.SkeletonRows(metric, AutomationId);
        Status = new ServiceStatusViewModel($"leaderboards.{board.Id}", $"{board.Label} unavailable", () => LoadAsync(), session.Time);
        Spotlight = new RankingSpotlightViewModel(board, LeaderboardPreferences.BoardReader(board, metric, reader, comboReader), session.Time,
            $"leaderboards.spotlight.{board.Id}", opensFullBoard: true);
        // The pinned row arrives after the top ten: widen every rank column to fit it (operator batch 7.9).
        Spotlight.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(RankingSpotlightViewModel.Row)) RankingRowViewModel.ShareColumns(Rows, Spotlight.Row);
        };
    }

    /// <summary>Board.</summary>
    public RankingBoard Board { get; }

    /// <summary>The board's (first) instrument.</summary>
    public Instrument Instrument => Board.Instrument;

    /// <summary>Displayed metric.</summary>
    public RankingMetric Metric { get; }

    /// <summary>Card title: the instrument, or the combo's instruments joined with " + " (web <c>rankingScopeLabel</c>).</summary>
    public string Title => Board.Label;

    /// <summary>Metric subtitle.</summary>
    public string Subtitle => Metric.Label();

    /// <summary>Icon file (an instrument card's single icon).</summary>
    public string IconFile => Instrument.IconFile();

    /// <summary>A combo card's icon row above its title (web <c>CompeteScopeHeader</c>); empty for an instrument card.</summary>
    public IReadOnlyList<string> IconFiles => Board.IsCombo ? Board.IconFiles : [];

    /// <summary>Card automation ID (<c>…card.lead</c>, or <c>…card.0f</c> for a combo).</summary>
    public string AutomationId => "fst.leaderboards.card." + Board.Id;

    /// <summary>Quick Links section ID (web <c>instrumentQuickLinkId</c>; <c>combo:&lt;id&gt;</c> for a combo).</summary>
    public string QuickLinkId => (Board.IsCombo ? "combo:" : "instrument:") + Board.Id;

    /// <summary>"View All" automation ID.</summary>
    public string ViewAllAutomationId => AutomationId + ".view-all";

    /// <summary>Spotlight automation ID (<c>…spotlight</c>, <c>.loading</c>, <c>.unranked</c>).</summary>
    public string SpotlightAutomationId => AutomationId + ".spotlight";

    /// <summary>Accessible name of "View All": the visible label first, then the board (WCAG 2.5.3 label in name),
    /// e.g. "View All Rankings (868,901), Lead".</summary>
    public string ViewAllName => RankingViewAll.Name(ViewAllText, Title);

    /// <summary>Button text, web <c>rankings.viewAllRankingsWithCount</c>: "View all rankings (868,901)".</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(ViewAllName))]
    private string viewAllText = RankingViewAll.Label(0);

    /// <summary>Full Rankings route for this board and metric.</summary>
    public AppRoute ViewAllRoute => AppRoute.FullRankings.For(Board, Metric.ServiceId());

    /// <summary>Inline failure.</summary>
    public ServiceStatusViewModel Status { get; }

    /// <summary>Selected-player spotlight.</summary>
    public RankingSpotlightViewModel Spotlight { get; }

    /// <summary>Lifecycle.</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsLoading), nameof(ShowRows), nameof(ShowEmpty), nameof(ShowError))]
    private LoadState state = LoadState.Idle;

    /// <summary>Top rows.</summary>
    [ObservableProperty]
    private List<RankingRowViewModel> rows = [];

    /// <summary>Loading skeleton rows, fitted like this card's loaded rows (issue #281).</summary>
    public IReadOnlyList<LeaderboardSkeletonRow> SkeletonRows { get; }

    /// <summary>Whether the skeleton is shown.</summary>
    public bool IsLoading => State is LoadState.Idle or LoadState.Loading;

    /// <summary>Whether rows (and View All) are shown.</summary>
    public bool ShowRows => State == LoadState.Loaded;

    /// <summary>Whether the empty text is shown.</summary>
    public bool ShowEmpty => State == LoadState.Empty;

    /// <summary>Whether the inline failure is shown.</summary>
    public bool ShowError => State == LoadState.Failed;

    /// <summary>Empty text.</summary>
    public string EmptyText => $"No ranked {Board.Label} players yet.";

    private readonly TaskCompletionSource rowsSettled = new(TaskCreationOptions.RunContinuationsAsynchronously);

    /// <summary>
    /// Completes once the first top-ten read settles (rows, empty, failed or cancelled), before the selected player's own
    /// row is read: the overview reveals on it (issue #649).
    /// </summary>
    public Task RowsSettled => rowsSettled.Task;

    /// <summary>Loads the top ten, then the spotlight when the selected player is not among them.</summary>
    /// <param name="cancellationToken">Cancelled by a newer overview load.</param>
    /// <returns>Load task.</returns>
    public async Task LoadAsync(CancellationToken cancellationToken = default)
    {
        State = LoadState.Loading;
        List<AccountRankingEntry> entries;
        try
        {
            var board = Board.IsCombo
                ? (await session.Api.GetComboRankingsAsync(Board, Metric, 1, LeaderboardPaging.CardSize, cancellationToken)).ToBoard()
                : await session.Api.GetRankingsAsync(Instrument, Metric, 1, LeaderboardPaging.CardSize, cancellationToken);
            entries = board.Entries;
            ViewAllText = RankingViewAll.Label(board.TotalAccounts);
        }
        catch (OperationCanceledException)
        {
            rowsSettled.TrySetResult();
            return;
        }
        catch (FestivalApiException error)
        {
            Status.Report(error);
            State = LoadState.Failed;
            rowsSettled.TrySetResult();
            return;
        }
        Status.Clear();
        var selected = session.SelectedPlayer?.AccountId;
        Rows = entries.Select(e => new RankingRowViewModel(e, Metric, RankingSpotlight.SameAccount(e.AccountId, selected))).ToList();
        State = entries.Count == 0 ? LoadState.Empty : LoadState.Loaded;
        Spotlight.Apply(selected, entries, Metric, 1, LeaderboardPaging.CardSize);
        RankingRowViewModel.ShareColumns(Rows, Spotlight.Row);
        rowsSettled.TrySetResult();
        await Spotlight.EnsureLoadedAsync(selected, !entries.Any(e => RankingSpotlight.SameAccount(e.AccountId, selected)), cancellationToken);
    }
}
#endregion

#region View all
/// <summary>The Leaderboards cards' "View all" label (web <c>RankingCard</c> <c>viewAllLabel</c>).</summary>
public static class RankingViewAll
{
    /// <summary>"View All Rankings (868,901)", or "View All Rankings" when the total is unknown (Title Case, operator 7.16).</summary>
    /// <param name="total">Ranked accounts or teams.</param>
    /// <returns>Label.</returns>
    public static string Label(int total) => total > 0
        ? string.Create(System.Globalization.CultureInfo.CurrentCulture, $"{ViewAllCta.RankingsLabel} ({total:N0})")
        : ViewAllCta.RankingsLabel;

    /// <summary>Accessible name that starts with the visible label so voice control and Narrator match it (WCAG 2.5.3),
    /// then names the board so equal buttons in different cards stay distinct.</summary>
    /// <param name="label">Visible button text from <see cref="Label"/>.</param>
    /// <param name="board">Card title, e.g. "Lead" or "Duos".</param>
    /// <returns>"View All Rankings (868,901), Lead".</returns>
    public static string Name(string label, string board) => ViewAllCta.Name(label, board);
}
#endregion

#region Band card
/// <summary>One band size's top-ten card (no selected-band spotlight: Windows has no selected-band identity yet).</summary>
public sealed partial class BandRankingCardViewModel : ObservableObject
{
    private readonly FestivalSession session;

    /// <summary>Creates a card.</summary>
    /// <param name="session">Shared session.</param>
    /// <param name="bandType">Band size.</param>
    /// <param name="metric">Band-safe metric.</param>
    public BandRankingCardViewModel(FestivalSession session, BandType bandType, BandRankingMetric metric)
    {
        this.session = session;
        BandType = bandType;
        Metric = metric;
        SkeletonRows = LeaderboardRowMetrics.SkeletonRows(metric.ToRankingMetric(), AutomationId,
            LeaderboardRowMetrics.BandNameLines(bandType.MemberCount()));
        Status = new ServiceStatusViewModel($"leaderboards.{bandType.ServiceId()}", $"{bandType.Label()} unavailable",
            () => LoadAsync(), session.Time);
    }

    /// <summary>Band size.</summary>
    public BandType BandType { get; }

    /// <summary>Displayed metric.</summary>
    public BandRankingMetric Metric { get; }

    /// <summary>Card title.</summary>
    public string Title => BandType.Label();

    /// <summary>Metric subtitle.</summary>
    public string Subtitle => Metric.ToRankingMetric().Label();

    /// <summary>Card automation ID.</summary>
    public string AutomationId => "fst.leaderboards.band-card." + BandType.ServiceId();

    /// <summary>Quick Links section ID (web <c>bandQuickLinkId</c>).</summary>
    public string QuickLinkId => "band:" + BandType.ServiceId();

    /// <summary>"View All" automation ID.</summary>
    public string ViewAllAutomationId => AutomationId + ".view-all";

    /// <summary>Accessible name of "View All": the visible label first, then the band size (WCAG 2.5.3 label in name).</summary>
    public string ViewAllName => RankingViewAll.Name(ViewAllText, Title);

    /// <summary>Button text with the ranked-team count.</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(ViewAllName))]
    private string viewAllText = RankingViewAll.Label(0);

    /// <summary>Band Rankings route.</summary>
    public AppRoute ViewAllRoute => new AppRoute.BandRankings(BandType.ServiceId());

    /// <summary>Inline failure.</summary>
    public ServiceStatusViewModel Status { get; }

    /// <summary>Lifecycle.</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsLoading), nameof(ShowRows), nameof(ShowEmpty), nameof(ShowError))]
    private LoadState state = LoadState.Idle;

    /// <summary>Top rows.</summary>
    [ObservableProperty]
    private List<BandRankingRowViewModel> rows = [];

    /// <summary>Loading skeleton rows, fitted like this card's loaded rows (issue #281).</summary>
    public IReadOnlyList<LeaderboardSkeletonRow> SkeletonRows { get; }

    /// <summary>Whether the skeleton is shown.</summary>
    public bool IsLoading => State is LoadState.Idle or LoadState.Loading;

    /// <summary>Whether rows are shown.</summary>
    public bool ShowRows => State == LoadState.Loaded;

    /// <summary>Whether the empty text is shown.</summary>
    public bool ShowEmpty => State == LoadState.Empty;

    /// <summary>Whether the inline failure is shown.</summary>
    public bool ShowError => State == LoadState.Failed;

    /// <summary>Empty text.</summary>
    public string EmptyText => $"No ranked {BandType.Label().ToLowerInvariant()} yet.";

    /// <summary>Loads the top ten.</summary>
    /// <param name="cancellationToken">Cancelled by a newer overview load.</param>
    /// <returns>Load task.</returns>
    public async Task LoadAsync(CancellationToken cancellationToken = default)
    {
        State = LoadState.Loading;
        try
        {
            var board = await session.Api.GetBandRankingsAsync(BandType, Metric, 1, LeaderboardPaging.CardSize, cancellationToken);
            Status.Clear();
            var rows = board.Entries.Select(e => new BandRankingRowViewModel(e, BandType, Metric)).ToList();
            BandRankingRowViewModel.ShareColumns(rows);
            Rows = rows;
            ViewAllText = RankingViewAll.Label(board.TotalTeams);
            State = Rows.Count == 0 ? LoadState.Empty : LoadState.Loaded;
        }
        catch (OperationCanceledException)
        {
            // Superseded by a newer overview load.
        }
        catch (FestivalApiException error)
        {
            Status.Report(error);
            State = LoadState.Failed;
        }
    }
}
#endregion
