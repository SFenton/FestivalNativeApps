using System.Net;
using Festival.Core.ViewModels;
using Microsoft.Extensions.Time.Testing;

namespace Festival.Core.Tests;

/// <summary>A fake service that answers the Rivals endpoints from the shared fixtures, with per-path overrides.</summary>
public sealed class RivalsFakeService
{
    public const string Me = "fixture-me";
    public const string Rival = "f1c749eb07c32578cfa3e59ec38c03a8";

    public FakeService Service { get; } = new();
    public FakeTimeProvider Time { get; } = new();
    public Dictionary<string, Func<HttpResponseMessage>> Paths { get; } = new(StringComparer.Ordinal);
    public Func<string, HttpResponseMessage?>? Fallback { get; set; }

    public RivalsFakeService()
    {
        Service.Override = request =>
        {
            var path = request.RequestUri!.AbsolutePath;
            if (!path.StartsWith("/api/player/", StringComparison.Ordinal)) return null;
            if (Paths.TryGetValue(path, out var custom)) return custom();
            if (Fallback?.Invoke(path) is { } fallback) return fallback;
            var depth = path.Count(c => c == '/');
            if (path.Contains("/leaderboard-rivals/", StringComparison.Ordinal))
                return Wire.Ok(depth == 6
                    ? RivalsCoreTests.Fixture("leaderboard-rival-detail-demo").Replace("f1c71052e0052ae7143f3b3c750f2f49", Rival)
                    : RivalsCoreTests.Fixture("leaderboard-rivals-demo"));
            return Wire.Ok(RivalsCoreTests.Fixture(depth == 6 ? "rival-detail-demo" : "rivals-list-demo"));
        };
    }

    public FestivalSession Session(AppSettings? settings = null) =>
        Service.Session(Time, settings ?? Settings());

    public static AppSettings Settings(params Instrument[] visible) => new AppSettings
    {
        SelectedPlayer = new SelectedPlayer(Me, "Me Player"),
        VisibleInstruments = visible.Length == 0 ? [Instrument.Lead, Instrument.Bass] : visible,
    }.Sanitized();

    public int Count(string path) => Service.Handler.To(path).Count();

    public static HttpResponseMessage Frozen() => Wire.Response(HttpStatusCode.ServiceUnavailable, "",
        ("Retry-After", "30"), (ServiceFreezeReason.Header, "scrape"));
}

public class RivalsViewModelTests
{
    private const string Me = RivalsFakeService.Me;
    private const string Rival = RivalsFakeService.Rival;

    #region Hub
    [Fact]
    public void Hub_WithoutPlayerShowsChooseProfile()
    {
        var fake = new RivalsFakeService();
        var hub = new RivalsHubViewModel(fake.Session(new AppSettings()));
        hub.Activate();
        Assert.Equal(RivalsHubState.NoPlayer, hub.State);
        Assert.True(hub.ShowNoPlayer);
        Assert.Empty(hub.Sections);
        hub.Deactivate();
        hub.Deactivate();
    }

    [Fact]
    public async Task Hub_SongTabBuildsCommonComboAndInstrumentSections()
    {
        var fake = new RivalsFakeService();
        var hub = new RivalsHubViewModel(fake.Session());
        hub.Activate();
        await Async.Until(() => hub.State == RivalsHubState.Loaded && hub.Sections.All(s => s.State == LoadState.Loaded));

        Assert.Equal(["common", "combo", "Solo_Guitar", "Solo_Bass"], hub.Sections.Select(s => s.Id));
        Assert.True(hub.QuickLinks.IsAvailable);
        Assert.Equal(["common", "combo", "Solo_Guitar", "Solo_Bass"], hub.QuickLinks.Items.Select(i => i.Section.Id));
        Assert.Equal([RivalsHubViewModel.CommonGlyph, RivalsHubViewModel.ComboGlyph, "", ""], hub.QuickLinks.Items.Select(i => i.Glyph));
        Assert.Equal(Instrument.Bass, hub.QuickLinks.Items[3].Section.Instrument);
        Assert.Equal(["Common Rivals", "Combined Rivals", "Lead Rivals", "Bass Rivals"], hub.Sections.Select(s => s.Title));
        var lead = hub.Sections[2];
        Assert.Equal(6, lead.Rows.Count);
        Assert.Equal(RivalDirection.Above, lead.Rows[0].Direction);
        Assert.Equal(RivalDirection.Below, lead.Rows[5].Direction);
        Assert.Equal(new AppRoute.AllRivals(new RivalScope.Song([Instrument.Lead])), lead.ViewAllRoute);
        Assert.Equal(new RivalScope.Song([Instrument.Lead]), lead.Rows[0].Route.Scope);
        Assert.True(lead.HasIcon);
        Assert.Equal("instrument_guitar.png", lead.IconFile);
        Assert.Equal("fst.rivals.section.Solo_Guitar", lead.AutomationId);
        // Title-row link (section-headers R8, #321): "View All", spoken label first, distinct from View All Rivals.
        Assert.Equal(("View All", "View All, Lead Rivals"), (RivalSectionViewModel.ListLinkText, lead.ListLinkName));
        Assert.Equal(("View All Rivals", "View All Rivals, Lead Rivals"), (lead.ViewAllText, lead.ViewAllName));
        Assert.Equal("fst.rivals.section.Solo_Guitar.view-all", lead.ViewAllAutomationId);
        Assert.False(hub.Sections[0].HasIcon);
        Assert.Equal("", hub.Sections[0].IconFile);
        Assert.Equal(new RivalScope.Combo("03"), hub.Sections[1].Rows[0].Route.Scope);
        Assert.True(lead.ShowRows);
        Assert.False(lead.IsLoading);
        Assert.False(lead.ShowError);

        // Common Rivals reuses the per-instrument reads through the shared cache.
        Assert.Equal(1, fake.Count($"/api/player/{Me}/rivals/Solo_Guitar"));
        Assert.Equal(1, fake.Count($"/api/player/{Me}/rivals/03"));
        hub.Deactivate();
    }

    [Fact]
    public async Task Hub_RemovesEmptySectionsAndShowsEmptyState()
    {
        var fake = new RivalsFakeService { Fallback = _ => Wire.Response(HttpStatusCode.NotFound, """{"error":"No rivals found."}""") };
        var hub = new RivalsHubViewModel(fake.Session());
        hub.Activate();
        await Async.Until(() => hub.State == RivalsHubState.Empty);
        Assert.Empty(hub.Sections);
        Assert.False(hub.QuickLinks.IsAvailable);
        Assert.True(hub.ShowEmpty);
        Assert.StartsWith("Not enough data", hub.EmptyTitle);
        Assert.Contains("instruments", hub.EmptySubtitle);

        var single = new RivalsHubViewModel(fake.Session(RivalsFakeService.Settings(Instrument.Drums)));
        single.Activate();
        await Async.Until(() => single.State == RivalsHubState.Empty);
        Assert.Contains("instrument to", single.EmptySubtitle);
    }

    [Fact]
    public async Task Hub_SectionFailureShowsInlineStatusAndRetries()
    {
        var fake = new RivalsFakeService();
        var frozen = true;
        fake.Paths[$"/api/player/{Me}/rivals/Solo_Guitar"] = () =>
            frozen ? RivalsFakeService.Frozen() : Wire.Ok(RivalsCoreTests.Fixture("rivals-list-demo"));
        var hub = new RivalsHubViewModel(fake.Session(RivalsFakeService.Settings(Instrument.Lead)));
        hub.Activate();
        var lead = hub.Sections.Single();
        await Async.Until(() => lead.State == LoadState.Failed);
        Assert.Equal(RivalsHubState.Loaded, hub.State);
        Assert.True(lead.ShowError);
        Assert.True(lead.Status.Issue!.RetriesAutomatically);

        frozen = false;
        await lead.Status.RetryCommand.ExecuteAsync(null);
        await Async.Until(() => lead.State == LoadState.Loaded);
        Assert.Null(lead.Status.Issue);
    }

    [Fact]
    public async Task Hub_SectionsShowProgressUntilRowsOrInlineStatus()
    {
        var fake = new RivalsFakeService { Fallback = path => path.EndsWith("/Solo_Bass", StringComparison.Ordinal) ? RivalsFakeService.Frozen() : null };
        var gate = new TaskCompletionSource();
        var respond = fake.Service.Handler.Responder;
        fake.Service.Handler.Responder = async (request, ct) =>
        {
            await gate.Task;
            return await respond(request, ct);
        };
        var hub = new RivalsHubViewModel(fake.Session(RivalsFakeService.Settings(Instrument.Lead, Instrument.Bass)));
        hub.Activate();

        // Every card starts with its own named progress ring, never blank.
        Assert.Equal(RivalsHubState.Loading, hub.State);
        Assert.All(hub.Sections, s => Assert.True(s.IsLoading && !s.ShowRows && !s.ShowError));
        var lead = hub.Sections.Single(s => s.Id == "Solo_Guitar");
        var bass = hub.Sections.Single(s => s.Id == "Solo_Bass");
        Assert.Equal("Loading Lead Rivals", lead.LoadingName);
        Assert.Equal("fst.rivals.section.Solo_Guitar.loading", lead.LoadingAutomationId);

        gate.SetResult();
        await Async.Until(() => lead.State == LoadState.Loaded && bass.State == LoadState.Failed);
        Assert.False(lead.IsLoading);
        Assert.True(lead.ShowRows);
        Assert.False(bass.IsLoading);
        Assert.True(bass.ShowError);
        hub.Deactivate();
    }

    [Fact]
    public async Task Hub_CommonReportsFailureWhenFewerThanTwoListsLoad()
    {
        var fake = new RivalsFakeService { Fallback = path => path.EndsWith("/Solo_Bass", StringComparison.Ordinal) ? RivalsFakeService.Frozen() : null };
        var hub = new RivalsHubViewModel(fake.Session());
        hub.Activate();
        await Async.Until(() => hub.Sections.Count == 4 && hub.Sections.All(s => s.State is LoadState.Loaded or LoadState.Failed));
        Assert.Equal(LoadState.Failed, hub.Sections[0].State);
        Assert.Equal(LoadState.Failed, hub.Sections[3].State);
        Assert.Equal(LoadState.Loaded, hub.Sections[2].State);
    }

    [Fact]
    public async Task Hub_LeaderboardTabHonoursExperimentalMetric()
    {
        var fake = new RivalsFakeService();
        var session = fake.Session(RivalsFakeService.Settings(Instrument.Lead));
        var hub = new RivalsHubViewModel(session);
        hub.Activate();
        hub.ToggleTabCommand.Execute(null);
        Assert.True(hub.IsLeaderboardTab);
        Assert.Equal("Leaderboard Rivals", hub.Title);
        Assert.Equal("Song Rivals", hub.ToggleTabLabel);
        Assert.False(hub.ShowMetricPicker);
        await Async.Until(() => hub.Sections.Single().State == LoadState.Loaded);
        var row = hub.Sections.Single().Rows[0];
        Assert.True(row.HasRank);
        Assert.Equal("#2", row.RankText);
        Assert.Contains("rank 2", row.AccessibleName);
        Assert.Equal(new RivalScope.Leaderboard(Instrument.Lead, RankingMetric.TotalScore), row.Route.Scope);
        Assert.Equal("fst.rivals.section.leaderboard.Solo_Guitar", hub.Sections.Single().AutomationId);
        Assert.Equal("fst.rivals.section.leaderboard.Solo_Guitar.view-all", hub.Sections.Single().ViewAllAutomationId);

        hub.MetricIndex = RankingMetricInfo.All.ToList().IndexOf(RankingMetric.FcRate);
        Assert.Equal(RankingMetric.FcRate, hub.Metric);
        hub.MetricIndex = 99;
        Assert.Equal(RankingMetric.FcRate, hub.Metric);
        Assert.DoesNotContain(fake.Service.Handler.Requests, r => r.Uri.Query.Contains("fcrate", StringComparison.Ordinal));

        // Experimental Ranks shows the picker and the saved choice takes effect; turning it off returns to Total Score.
        session.UpdateSettings(s => s with { ExperimentalRanks = true });
        Assert.True(hub.ShowMetricPicker);
        Assert.Equal(hub.MetricLabels[hub.MetricIndex], RankingMetric.FcRate.Label());
        await Async.Until(() => fake.Service.Handler.Requests.Any(r => r.Uri.Query.Contains("fcrate", StringComparison.Ordinal)));
        await Async.Until(() => hub.Sections.Single().State == LoadState.Loaded);
        Assert.Equal(RankingMetric.FcRate, Assert.IsType<RivalScope.Leaderboard>(hub.Sections.Single().Rows[0].Route.Scope).RankBy);
        session.UpdateSettings(s => s with { ExperimentalRanks = false });
        Assert.False(hub.ShowMetricPicker);
        await Async.Until(() => hub.Sections.Single().State == LoadState.Loaded);
        Assert.Equal(RankingMetric.TotalScore, Assert.IsType<RivalScope.Leaderboard>(hub.Sections.Single().Rows[0].Route.Scope).RankBy);

        hub.IsLeaderboardTab = false;
        Assert.Equal("Song Rivals", hub.Title);
    }

    [Fact]
    public async Task Hub_ReturningWithNothingChangedKeepsSectionsWithoutReading()
    {
        // Back from View All or a rival re-activates the cached hub (issues #82, #276): same sections, no reads.
        var fake = new RivalsFakeService();
        var hub = new RivalsHubViewModel(fake.Session());
        hub.Activate();
        await Async.Until(() => hub.State == RivalsHubState.Loaded && hub.Sections.All(s => s.State == LoadState.Loaded));
        var sections = hub.Sections.ToList();
        var rows = hub.Sections[2].Rows.ToList();
        var lead = fake.Count($"/api/player/{Me}/rivals/Solo_Guitar");
        var combo = fake.Count($"/api/player/{Me}/rivals/03");

        hub.Deactivate();
        hub.Activate();
        await Async.Settle();
        Assert.Equal(RivalsHubState.Loaded, hub.State);
        Assert.Equal(sections, hub.Sections, ReferenceEqualityComparer.Instance);
        Assert.Equal(rows, hub.Sections[2].Rows, ReferenceEqualityComparer.Instance);
        Assert.All(hub.Sections, s => Assert.False(s.IsLoading));
        Assert.Equal(lead, fake.Count($"/api/player/{Me}/rivals/Solo_Guitar"));
        Assert.Equal(combo, fake.Count($"/api/player/{Me}/rivals/03"));
        hub.Deactivate();
    }

    [Fact]
    public async Task Hub_RebuildsOnSettingsAndRefresh()
    {
        var fake = new RivalsFakeService();
        var session = fake.Session(RivalsFakeService.Settings(Instrument.Lead));
        var hub = new RivalsHubViewModel(session);
        hub.Activate();
        await Async.Until(() => hub.State == RivalsHubState.Loaded);
        session.UpdateSettings(s => s.WithInstrumentVisible(Instrument.Bass, true));
        Assert.Equal(4, hub.Sections.Count);

        hub.Deactivate();
        session.UpdateSettings(s => s.WithInstrumentVisible(Instrument.Bass, false));
        Assert.Equal(4, hub.Sections.Count);
        hub.Activate();
        Assert.Single(hub.Sections);

        await Async.Until(() => hub.State == RivalsHubState.Loaded);
        var before = fake.Count($"/api/player/{Me}/rivals/Solo_Guitar");
        hub.RefreshCommand.Execute(null);
        await Async.Until(() => fake.Count($"/api/player/{Me}/rivals/Solo_Guitar") == before + 1);

        session.DeselectPlayer();
        Assert.Equal(RivalsHubState.NoPlayer, hub.State);
    }
    #endregion

    #region Find rival
    [Fact]
    public async Task FindRival_DebouncesSearchesAndExcludesSelf()
    {
        var fake = new RivalsFakeService();
        fake.Service.Override = request => request.RequestUri!.AbsolutePath == "/api/account/search"
            ? Wire.Ok($$"""{"results":[{"accountId":"{{Me}}","displayName":"Me Player"},{"accountId":"r2","displayName":"Other"}]}""")
            : null;
        var find = new RivalsHubViewModel(fake.Session()).FindRival;
        Assert.StartsWith("Enter at least", find.PlayersHint);
        find.Query = "Ot";
        Assert.Equal("Searching…", find.PlayersHint);
        await Async.Advance(fake.Time, ShellViewModel.SearchDebounce);
        await Async.Until(() => find.Players.Count == 1);
        Assert.Equal("r2", find.Players[0].AccountId);
        Assert.Equal("", find.PlayersHint);
        Assert.Empty(find.Songs);
        Assert.Empty(find.Suggestions);
        Assert.Empty(fake.Service.Handler.To("/api/songs"));
        Assert.Equal(new AppRoute.RivalDetail("r2", "Other", AllowLiveFallback: true), RivalsHubViewModel.FindRivalRoute(find.Players[0]));

        find.Query = "x";
        await Async.Settle();
        Assert.Empty(find.Players);
        find.Reset();
        Assert.Equal("", find.Query);
        Assert.Equal(SearchScope.Players, find.Scope);
    }

    [Fact]
    public async Task FindRival_ReportsFailures()
    {
        var fake = new RivalsFakeService();
        fake.Service.Override = _ => Wire.Response(HttpStatusCode.TooManyRequests);
        var find = new RivalsHubViewModel(fake.Session()).FindRival;
        find.Query = "Name";
        await Async.Advance(fake.Time, ShellViewModel.SearchDebounce);
        await Async.Until(() => find.PlayersFailed);
        Assert.Equal(find.PlayersStatus.Message, find.PlayersHint);
        Assert.True(find.CanRetryPlayers);
        Assert.False(find.PlayersLoading);
    }

    [Fact]
    public async Task FindRival_ShowsNoResults()
    {
        var fake = new RivalsFakeService();
        fake.Service.Override = _ => Wire.Ok("""{"results":[]}""");
        var find = new RivalsHubViewModel(fake.Session()).FindRival;
        find.Query = "Nobody";
        await Async.Advance(fake.Time, ShellViewModel.SearchDebounce);
        await Async.Until(() => find.PlayersHint == "No players found.");
        Assert.True(find.CanRetryPlayers);
    }
    #endregion

    #region Rows
    [Fact]
    public void RivalRow_UsesRivalPerspectiveCounts()
    {
        var row = RivalRowItem.From(new RivalSummary("a1", null, 1, 1234, 7, 3, 0), RivalDirection.Below, null);
        Assert.Equal(RivalRowItem.UnknownName, row.Name);
        Assert.True(row.IsWinning);
        Assert.Equal("3 songs Ahead", row.AheadText);
        Assert.Equal("7 songs Behind", row.BehindText);
        Assert.Equal("", row.RankText);
        Assert.Contains("behind you", row.AccessibleName);
        Assert.Equal("fst.rivals.row.a1", row.AutomationId);
        Assert.Contains("ahead of you", (row with { Direction = RivalDirection.Above }).AccessibleName);
    }

    [Fact]
    public void RivalRow_ReadsAheadAndBehindWithoutSharedCount()
    {
        // Issue #67 (port of #40): the shared count is always ahead + behind, so rows and Narrator omit it.
        var song = RivalRowItem.From(new RivalSummary("a1", "Alpha", 1, 1234, 7, 3, 0), RivalDirection.Below, null);
        Assert.Equal("Alpha, behind you, 3 songs ahead, 7 songs behind", song.AccessibleName);
        var board = RivalRowItem.From(new LeaderboardRivalSummary("b2", "Beta", 40, 25, 15, 0, 12, 14), RivalDirection.Above,
            new RivalScope.Leaderboard(Instrument.Lead, RankingMetric.TotalScore));
        Assert.Equal("Beta, rank 12, ahead of you, 15 songs ahead, 25 songs behind", board.AccessibleName);
        foreach (var row in new[] { song, board })
        {
            Assert.DoesNotContain("shared", row.AccessibleName, StringComparison.OrdinalIgnoreCase);
        }
        Assert.DoesNotContain(typeof(RivalRowItem).GetProperties(), p => p.Name.Contains("Shared", StringComparison.Ordinal));
    }

    [Fact]
    public void RivalRow_AnonymousRowIsUnlinkedUnknownUser()
    {
        // Issue #200: production serves anonymous rows (empty account ID, no name); Android shows "Unknown User", unlinked.
        var board = RivalRowItem.From(new LeaderboardRivalSummary("", null, 728, 157, 571, 0, 13, 4), RivalDirection.Below,
            new RivalScope.Leaderboard(Instrument.Lead, RankingMetric.TotalScore));
        Assert.False(board.HasProfile);
        Assert.Equal(RivalRowItem.AnonymousName, board.Name);
        Assert.Equal("Unknown User, rank 13, behind you, 571 songs ahead, 157 songs behind", board.AccessibleName);
        Assert.Equal("fst.rivals.row.rank-13", board.AutomationId);
        var song = RivalRowItem.From(new RivalSummary("", "Ghost", 1, 2, 1, 1, 0), RivalDirection.Above, null);
        Assert.Equal(RivalRowItem.AnonymousName, song.Name);
        Assert.Equal("rank-unknown", song.RowKey);
        Assert.Null(song.ProfileRoute);
        var named = RivalRowItem.From(new RivalSummary("a1", "Alpha", 1, 2, 1, 1, 0), RivalDirection.Above, null);
        Assert.True(named.HasProfile);
        Assert.Equal("a1", named.RowKey);
    }

    [Fact]
    public void RivalRow_AnonymousLeaderboardRivalIsNotInteractive()
    {
        // Issue #213: production leaderboard-rival lists include a row with an empty account ID and no name.
        var scope = new RivalScope.Leaderboard(Instrument.Lead, RankingMetric.TotalScore);
        var anonymous = RivalRowItem.From(new LeaderboardRivalSummary("", null, 728, 157, 571, 857.2, 13, 4), RivalDirection.Below, scope);
        Assert.False(anonymous.HasProfile);
        Assert.Null(anonymous.ProfileRoute);
        Assert.Equal(RivalRowItem.AnonymousName, anonymous.Name);
        Assert.Equal("rank-13", anonymous.RowKey);
        Assert.Equal("fst.rivals.row.rank-13", anonymous.AutomationId);
        Assert.Equal("Unknown User, rank 13, behind you, 571 songs ahead, 157 songs behind", anonymous.AccessibleName);
        Assert.Equal("rank-unknown", (anonymous with { LeaderboardRank = null }).RowKey);

        var named = RivalRowItem.From(new LeaderboardRivalSummary("b2", "Beta", 40, 25, 15, 0, 12, 14), RivalDirection.Above, scope);
        Assert.True(named.HasProfile);
        Assert.Equal(named.Route, named.ProfileRoute);
        Assert.Equal("fst.rivals.row.b2", named.AutomationId);
    }

    [Fact]
    public void RivalSongItem_EnrichesFromCatalogue()
    {
        var comparison = new RivalSongComparison("s1", null, null, "Solo_PeripheralCymbals", "Solo_PeripheralCymbals", "Solo_PeripheralDrums",
            3, 9, 6, 1000, null);
        var song = new Song { SongId = "s1", Title = "Catalog", Artist = "Band", Year = 2024, AlbumArt = "art.jpg", Sig = "Keyboard" };
        var item = new RivalSongItem(comparison, song, "Me", "Them");
        Assert.Equal("Catalog", item.Title);
        Assert.Equal("Band", item.Artist);
        Assert.True(item.HasArtist);
        Assert.Equal("art.jpg", item.AlbumArt);
        Assert.True(item.IsMixedInstrument);
        Assert.Equal("Pro Drums + Cymbals vs Pro Drums", item.InstrumentLabel);
        Assert.Equal(RivalSongOutcome.Winning, item.Outcome);
        Assert.True(item.IsWinning);
        Assert.False(item.IsLosing);
        Assert.Equal("#3", item.UserRankText);
        Assert.Equal("#9", item.RivalRankText);
        Assert.Equal("+6", item.RankDeltaText);
        Assert.Equal(new AppRoute.SongDetail("s1", Instrument.ProCymbals), item.Route);
        Assert.Equal("fst.rivalry.song.s1.Solo_PeripheralCymbals", item.AutomationId);

        var plain = new RivalSongItem(comparison with { Title = "T", Artist = null, UserInstrument = null, RivalInstrument = null, RankDelta = 0 }, null, "Me", "Them");
        Assert.Equal("T", plain.Title);
        Assert.Equal("", plain.Artist);
        Assert.False(plain.HasArtist);
        Assert.False(plain.IsMixedInstrument);
        Assert.Equal(RivalSongOutcome.Losing, new RivalSongItem(comparison with { RankDelta = -1 }, null, "Me", "Them").Outcome);
        Assert.Equal("Service Artist", new RivalSongItem(comparison with { Artist = "Service Artist" }, song, "Me", "Them").Artist);
    }

    [Fact]
    public void RivalSongItem_StandingPillsMirrorWhoLeads()
    {
        // rival-rows R3 (issue #603): "#rank Name" for each side, the leader green, the trailer red, both neutral when tied.
        var comparison = new RivalSongComparison("s1", "T", null, "Solo_Guitar", null, null, 1234, 9, 1225, null, null);
        var leading = new RivalSongItem(comparison, null, "Me", "Them");
        Assert.Equal("#1,234 Me", leading.PlayerPillText);
        Assert.Equal("#9 Them", leading.RivalPillText);
        Assert.Equal((RivalSongOutcome.Winning, RivalSongOutcome.Losing), (leading.Outcome, leading.RivalOutcome));

        var trailing = new RivalSongItem(comparison with { RankDelta = -3 }, null, "Me", "Them");
        Assert.Equal((RivalSongOutcome.Losing, RivalSongOutcome.Winning), (trailing.Outcome, trailing.RivalOutcome));

        var tied = new RivalSongItem(comparison with { RankDelta = 0 }, null, "Me", "Them");
        Assert.Equal((RivalSongOutcome.Tie, RivalSongOutcome.Tie), (tied.Outcome, tied.RivalOutcome));
    }

    [Theory]
    [InlineData(6, "6")]
    [InlineData(-6, "6")]
    [InlineData(0, "0")]
    [InlineData(-15_400, "15K")]
    [InlineData(1_500_000, "1.5M")]
    public void RivalSongItem_RankGapIsUnsigned(int delta, string expected)
    {
        // The badge's glyph carries the direction (▲/▼/=), so its number is the gap's magnitude in the web's compact form.
        var comparison = new RivalSongComparison("s1", "T", null, "Solo_Guitar", null, null, 3, 9, delta, null, null);
        Assert.Equal(expected, new RivalSongItem(comparison, null, "Me", "Them").RankGapText);
    }

    [Fact]
    public void RivalSongItem_AccessibleNameReadsWhatTheRowShows()
    {
        // rival-rows R5: one stop per row reading the song, artist, chart, both ranks and who leads (the rival by name).
        var comparison = new RivalSongComparison("s1", "Song", "Artist", "Solo_Guitar", null, null, 12, 13, 1, 1000, 900);
        Assert.Equal("Song, Artist, Lead, you rank 12, Them ranks 13, you lead", new RivalSongItem(comparison, null, "Me", "Them").AccessibleName);
        Assert.Equal("Song, Lead, you rank 12, Them ranks 13, Them leads",
            new RivalSongItem(comparison with { Artist = null, RankDelta = -1 }, null, "Me", "Them").AccessibleName);
        Assert.Equal("Song, Artist, Lead, you rank 12, Them ranks 12, tied",
            new RivalSongItem(comparison with { RivalRank = 12, RankDelta = 0 }, null, "Me", "Them").AccessibleName);
        Assert.DoesNotContain("points", new RivalSongItem(comparison, null, "Me", "Them").AccessibleName, StringComparison.Ordinal);
    }
    #endregion

    #region Pages
    [Fact]
    public async Task AllRivals_LoadsEachScope()
    {
        var fake = new RivalsFakeService();
        var session = fake.Session();

        var lead = await Loaded(new AllRivalsViewModel(session, new AppRoute.AllRivals(new RivalScope.Song([Instrument.Lead]))));
        Assert.Equal("Lead Rivals", lead.Title);
        Assert.True(lead.HasIcon);
        Assert.Equal(6, lead.Rows.Count);
        Assert.Equal(["ahead", "behind"], lead.Sections.Select(section => section.Id));
        Assert.Equal(["ahead", "behind"], lead.QuickLinkSections.Select(section => section.Id));
        Assert.Equal(["\uE74A", "\uE74B"], lead.QuickLinkSections.Select(section => section.Glyph));
        Assert.Equal("", lead.Subtitle);
        Assert.False(lead.HasSubtitle);

        var board = await Loaded(new AllRivalsViewModel(session, new AppRoute.AllRivals(new RivalScope.Leaderboard(Instrument.Bass, RankingMetric.TotalScore))));
        Assert.Equal("Ranked by Total Score · You are #1", board.Subtitle);
        Assert.True(board.HasSubtitle);
        Assert.Equal("instrument_bass.png", board.IconFile);

        var common = await Loaded(new AllRivalsViewModel(session, new AppRoute.AllRivals(new RivalScope.FromSettings(RivalSettingsScope.Common))));
        Assert.Equal("Common Rivals", common.Title);
        Assert.Equal("Lead, Bass", common.Subtitle);
        Assert.False(common.HasIcon);

        var combo = await Loaded(new AllRivalsViewModel(session, new AppRoute.AllRivals(new RivalScope.Combo("pro_drums"))));
        Assert.Equal("Pro Drums Family Rivals", combo.Title);
        Assert.Equal("Pro Drums + Cymbals, Pro Drums", combo.Subtitle);

        var unknown = new AllRivalsViewModel(fake.Session(RivalsFakeService.Settings(Instrument.Lead)),
            new AppRoute.AllRivals(new RivalScope.FromSettings(RivalSettingsScope.Combo)));
        await unknown.LoadAsync();
        Assert.Equal(RivalPageState.Unknown, unknown.State);
        Assert.True(unknown.ShowEmpty);
        Assert.StartsWith("This rivals list", unknown.EmptyTitle);
        Assert.Equal("Combined Rivals", unknown.Title);
    }

    [Fact]
    public void AllRivals_GroupsByDirectionAndOmitsEmptyBuckets()
    {
        var ahead = RivalRowItem.From(
            new RivalSummary("ahead", "Ahead", 1, 1, 1, 0, 0),
            RivalDirection.Above,
            null
        );
        var behind = RivalRowItem.From(
            new RivalSummary("behind", "Behind", 1, 1, 0, 1, 0),
            RivalDirection.Below,
            null
        );

        Assert.Equal(["ahead", "behind"], AllRivalsSection.Group([behind, ahead]).Select(section => section.Id));
        var behindOnly = AllRivalsSection.Group([behind]);
        Assert.Equal(["behind"], behindOnly.Select(section => section.Id));
        Assert.Empty(AllRivalsSection.QuickLinks(behindOnly));
        Assert.Equal(["ahead", "behind"], AllRivalsSection.QuickLinks(
            AllRivalsSection.Group([behind, ahead])
        ).Select(section => section.Id));
        Assert.Empty(AllRivalsSection.Group([]));
    }

    [Fact]
    public async Task AllRivals_EmptyAndFailureStates()
    {
        var fake = new RivalsFakeService { Fallback = _ => Wire.Response(HttpStatusCode.NotFound) };
        var empty = new AllRivalsViewModel(fake.Session(), new AppRoute.AllRivals(new RivalScope.Song([Instrument.Lead])));
        await empty.LoadAsync();
        Assert.Equal(RivalPageState.Empty, empty.State);
        Assert.StartsWith("Not enough data", empty.EmptyTitle);

        fake.Fallback = _ => RivalsFakeService.Frozen();
        var failed = new AllRivalsViewModel(fake.Session(), new AppRoute.AllRivals(new RivalScope.Song([Instrument.Lead])));
        await failed.LoadAsync();
        Assert.Equal(RivalPageState.Failed, failed.State);
        Assert.True(failed.ShowError);
        Assert.Equal("Scores are updating", failed.Status.Title);

        var noPlayer = new AllRivalsViewModel(fake.Session(new AppSettings()), new AppRoute.AllRivals(new RivalScope.Song([Instrument.Lead])));
        await noPlayer.LoadAsync();
        Assert.True(noPlayer.ShowNoPlayer);
    }

    [Fact]
    public async Task RivalDetail_CategorizesAndLinksRivalry()
    {
        var fake = new RivalsFakeService();
        var scope = new RivalScope.Song([Instrument.Lead]);
        var detail = await Loaded(new RivalDetailViewModel(fake.Session(), new AppRoute.RivalDetail(Rival, null, scope)));
        Assert.Equal("Fixture Rival Golf", detail.Title);
        Assert.Equal("View Fixture Rival Golf's Profile", detail.ViewProfileLabel);
        Assert.Equal(new AppRoute.Player(Rival), detail.ProfileRoute);
        // #604: titled with the rival's name over the decorative icon + "{Instrument} Rivals".
        Assert.Equal(("Lead Rivals", "instrument_guitar.png", true), (detail.Subtitle, detail.SubtitleIconFile, detail.HasSubtitleIcon));
        Assert.Equal("4 shared songs · 2 ahead / 1 behind", detail.Summary);
        Assert.Equal(["closest_battles", "almost_passed", "barely_winning", "pulling_forward"], detail.Categories.Select(c => c.Category.Key));
        Assert.Equal(["rival-category:closest_battles", "rival-category:almost_passed", "rival-category:barely_winning", "rival-category:pulling_forward"],
            detail.QuickLinkSections.Select(s => s.Id));
        Assert.Equal(detail.Categories[0].Title, detail.QuickLinkSections[0].Title);
        // #605: every entry has its category's decorative glyph and speaks only the category name.
        Assert.Equal(["\uE8AB", "\uEAFC", "\uE7C1", "\uEB9D"], detail.QuickLinkSections.Select(s => s.Glyph));
        Assert.All(detail.QuickLinkSections, s => Assert.Null(s.Instrument));
        Assert.Equal(detail.Categories.Select(c => c.Title), detail.QuickLinkSections.Select(s => s.AccessibleTitle));
        var closest = detail.Categories[0];
        // Each category ends with the shared View All button (view-all-cta R6, #321), whatever its song count.
        Assert.Equal(("View All", "View All, Closest Battles"), (closest.ViewAllText, closest.ViewAllName));
        Assert.Equal(("View All", "fst.rival-detail.category.almost_passed.view-all"),
            (detail.Categories[1].ViewAllText, detail.Categories[1].ViewAllAutomationId));
        Assert.Equal("fst.rival-detail.category.closest_battles.view-all", closest.ViewAllAutomationId);
        Assert.Equal(new AppRoute.Rivalry(Rival, "closest_battles", "Fixture Rival Golf", scope), closest.ViewAllRoute);
        Assert.Equal("fst.rival-detail.category.closest_battles", closest.AutomationId);
        Assert.Equal(RivalCategorySentiment.Neutral, closest.Sentiment);
        Assert.NotEmpty(closest.Title + closest.Subtitle);
        Assert.Equal("Me Player", closest.Preview[0].PlayerName);
    }

    [Fact]
    public async Task RivalDetail_LiveFallbackOnlyForFindRivalRoutes()
    {
        var fake = new RivalsFakeService();
        var session = fake.Session(RivalsFakeService.Settings(Instrument.Lead, Instrument.Bass));
        bool Live(SentRequest r) => r.Uri.Query.Contains("allowLiveFallback=true", StringComparison.Ordinal);

        await Loaded(new RivalDetailViewModel(session, new AppRoute.RivalDetail(Rival, "Hint")));
        Assert.DoesNotContain(fake.Service.Handler.Requests, Live);

        var found = await Loaded(new RivalDetailViewModel(session, new AppRoute.RivalDetail(Rival, "Hint", AllowLiveFallback: true)));
        Assert.Equal(2, fake.Service.Handler.Requests.Count(Live));
        Assert.NotEmpty(found.Categories);
        Assert.All(found.Categories, c => Assert.True(c.ViewAllRoute.AllowLiveFallback));
        // A deep link can never ask for it: the flag is navigation state, not part of the path.
        Assert.Equal($"/rivals/{Rival}?name=Hint", new AppRoute.RivalDetail(Rival, "Hint", AllowLiveFallback: true).ToPath());

        var before = fake.Service.Handler.Requests.Count(Live);
        await Loaded(new RivalryViewModel(session, new AppRoute.Rivalry(Rival, "closest_battles", "Hint", null, AllowLiveFallback: true)));
        Assert.Equal(before, fake.Service.Handler.Requests.Count(Live)); // served from the live-keyed cache

        await Loaded(new RivalDetailViewModel(session,
            new AppRoute.RivalDetail(Rival, null, new RivalScope.Leaderboard(Instrument.Lead, RankingMetric.TotalScore), AllowLiveFallback: true)));
        Assert.DoesNotContain(fake.Service.Handler.To($"/api/player/{Me}/leaderboard-rivals/Solo_Guitar/{Rival}"), Live);
    }

    [Fact]
    public async Task RivalDetail_MergesVisibleChartsWithoutScope()
    {
        var fake = new RivalsFakeService();
        var detail = await Loaded(new RivalDetailViewModel(fake.Session(), new AppRoute.RivalDetail(Rival, "Hint")));
        Assert.Equal(("Rivals", "", false), (detail.Subtitle, detail.SubtitleIconFile, detail.HasSubtitleIcon));
        Assert.Equal(1, fake.Count($"/api/player/{Me}/rivals/Solo_Guitar/{Rival}"));
        Assert.Equal(1, fake.Count($"/api/player/{Me}/rivals/Solo_Bass/{Rival}"));
        Assert.Equal("4 shared songs · 2 ahead / 1 behind", detail.Summary);

        // One failed chart still merges the rest; all failing reports the failure.
        fake.Paths[$"/api/player/{Me}/rivals/Solo_Bass/{Rival}"] = RivalsFakeService.Frozen;
        var session = fake.Session(RivalsFakeService.Settings(Instrument.Lead, Instrument.Bass));
        var partial = await Loaded(new RivalDetailViewModel(session, new AppRoute.RivalDetail(Rival)));
        Assert.Equal(RivalPageState.Loaded, partial.State);

        // Frozen after a successful read (refresh or expiry): the last good detail keeps showing, as on the web (7.13).
        fake.Paths[$"/api/player/{Me}/rivals/Solo_Guitar/{Rival}"] = RivalsFakeService.Frozen;
        session.RivalsCache.Clear();
        var stale = new RivalDetailViewModel(session, new AppRoute.RivalDetail(Rival, "Hint"));
        await stale.LoadAsync();
        Assert.Equal(RivalPageState.Loaded, stale.State);

        // Never loaded in this session: the freeze surfaces with Retry.
        var failed = new RivalDetailViewModel(fake.Session(RivalsFakeService.Settings(Instrument.Lead, Instrument.Bass)), new AppRoute.RivalDetail(Rival, "Hint"));
        await failed.LoadAsync();
        Assert.Equal(RivalPageState.Failed, failed.State);
        Assert.Equal("Hint", failed.Title);
        Assert.Equal("No song data for this rival.", failed.EmptyTitle);
    }

    [Fact]
    public async Task RivalDetail_UsesLeaderboardAndComboEndpoints()
    {
        var fake = new RivalsFakeService();
        var session = fake.Session(RivalsFakeService.Settings() with { ExperimentalRanks = true });
        var board = await Loaded(new RivalDetailViewModel(session,
            new AppRoute.RivalDetail(Rival, null, new RivalScope.Leaderboard(Instrument.Lead, RankingMetric.Weighted))));
        Assert.Equal(("Lead Rivals", "instrument_guitar.png"), (board.Subtitle, board.SubtitleIconFile));
        Assert.Single(fake.Service.Handler.Requests, r => r.Uri.AbsolutePath == $"/api/player/{Me}/leaderboard-rivals/Solo_Guitar/{Rival}");

        var combo = await Loaded(new RivalDetailViewModel(session, new AppRoute.RivalDetail(Rival, null, new RivalScope.Combo("03"))));
        Assert.Equal(("Rivals", false), (combo.Subtitle, combo.HasSubtitleIcon));
        Assert.Equal(1, fake.Count($"/api/player/{Me}/rivals/03/{Rival}"));

        var common = new RivalDetailViewModel(session, new AppRoute.RivalDetail(Rival, null, new RivalScope.FromSettings(RivalSettingsScope.Common)));
        Assert.Equal(("Rivals", false), (common.Subtitle, common.HasSubtitleIcon));
    }

    [Fact]
    public async Task RivalDetail_FreezeRebuildsFromAllRivals()
    {
        // Issue #95: every uncached detail is 503 during publication, but the precomputed rivals/all stays readable.
        const string all = $$"""
            {"accountId":"{{Me}}","songs":["s-a","s2","s-c"],"combos":[
              {"combo":"01","above":[{"accountId":"{{Rival}}","displayName":"All Name","direction":"above","sharedSongCount":3,"aheadCount":1,"behindCount":2,"rivalScore":1,
                "samples":[{"s":0,"i":"Solo_Guitar","ur":5,"rr":3,"us":1000,"rs":1100},{"s":1,"i":"Solo_Guitar","ur":2,"rr":10,"us":2000,"rs":1500},
                           {"s":2,"i":"Solo_Bass","ur":4,"rr":5,"us":900,"rs":800},{"s":2,"i":"Solo_PeripheralDrums","ur":4,"rr":5,"us":900,"rs":800}]}],"below":[]}]}
            """;
        var fake = new RivalsFakeService { Fallback = path => path.Count(c => c == '/') == 6 ? RivalsFakeService.Frozen() : null };
        var allPath = $"/api/player/{Me}/rivals/all";
        fake.Paths[allPath] = () => Wire.Ok(all);
        var session = fake.Session(RivalsFakeService.Settings(Instrument.Lead, Instrument.Bass));

        var merged = await Loaded(new RivalDetailViewModel(session, new AppRoute.RivalDetail(Rival, "Hint")));
        Assert.Equal("All Name", merged.Title);
        Assert.Equal("3 shared songs · 2 ahead / 1 behind", merged.Summary);
        Assert.Equal(1, fake.Count(allPath));

        var combo = await Loaded(new RivalDetailViewModel(session, new AppRoute.RivalDetail(Rival, null, new RivalScope.Combo("02"))));
        Assert.Equal("1 shared songs · 1 ahead / 0 behind", combo.Summary);
        var rivalry = await Loaded(new RivalryViewModel(session, new AppRoute.Rivalry(Rival, "closest_battles", null, new RivalScope.Song([Instrument.Lead]))));
        Assert.Equal(["s-a", "s2"], rivalry.Rows.Select(r => r.Comparison.SongId));
        // Samples carry no titles: catalogue titles fill in (Title sort), unknown songs stay untitled.
        Assert.Equal([null, "Beta"], rivalry.Rows.Select(r => r.Comparison.Title));
        Assert.Equal("Ann Artist", rivalry.Rows[1].Comparison.Artist);
        Assert.Equal(1, fake.Count(allPath)); // one shared rivals/all read

        // Pro Drums family samples carry no per-player chart, so that scope keeps the retry state.
        var family = new RivalDetailViewModel(session, new AppRoute.RivalDetail(Rival, null, new RivalScope.Combo(RivalCombo.ProDrumsToken)));
        await family.LoadAsync();
        Assert.Equal(RivalPageState.Failed, family.State);
        Assert.Equal("Scores are updating", family.Status.Title);

        // A rival without samples in rivals/all, or rivals/all failing, keeps the original freeze.
        var missing = new RivalDetailViewModel(session, new AppRoute.RivalDetail("0000000000000000000000000000beef", "Other"));
        await missing.LoadAsync();
        Assert.Equal(RivalPageState.Failed, missing.State);
        fake.Paths[allPath] = RivalsFakeService.Frozen;
        var allFrozen = new RivalDetailViewModel(fake.Session(RivalsFakeService.Settings(Instrument.Lead)), new AppRoute.RivalDetail(Rival, "Hint"));
        await allFrozen.LoadAsync();
        Assert.Equal(RivalPageState.Failed, allFrozen.State);
        Assert.Equal("Scores are updating", allFrozen.Status.Title);
    }

    [Fact]
    public async Task RivalDetail_FillsOnlyFrozenChartsAndIgnoresOtherFailures()
    {
        var fake = new RivalsFakeService();
        var allPath = $"/api/player/{Me}/rivals/all";
        fake.Paths[allPath] = () => Wire.Ok($$"""
            {"accountId":"{{Me}}","songs":["bass-only","fixture-echo"],"combos":[{"combo":"02","above":[],"below":[{"accountId":"{{Rival}}","displayName":null,
              "direction":"below","sharedSongCount":2,"aheadCount":0,"behindCount":2,"rivalScore":1,
              "samples":[{"s":0,"i":"Solo_Bass","ur":1,"rr":2,"us":5,"rs":4},{"s":1,"i":"Solo_Guitar","ur":1,"rr":2,"us":5,"rs":4}]}]}]}
            """);
        fake.Paths[$"/api/player/{Me}/rivals/Solo_Bass/{Rival}"] = RivalsFakeService.Frozen;
        var partial = await Loaded(new RivalDetailViewModel(fake.Session(RivalsFakeService.Settings(Instrument.Lead, Instrument.Bass)), new AppRoute.RivalDetail(Rival)));
        Assert.Equal("5 shared songs · 3 ahead / 1 behind", partial.Summary); // 4 fixture Lead songs + the rebuilt Bass song
        Assert.Equal("Fixture Rival Golf", partial.Title);

        // A non-freeze failure (500) is not a publication pause: no rivals/all substitution.
        fake.Paths[$"/api/player/{Me}/rivals/Solo_Bass/{Rival}"] = () => Wire.Response(HttpStatusCode.InternalServerError);
        var reads = fake.Count(allPath);
        var failed = new RivalDetailViewModel(fake.Session(RivalsFakeService.Settings(Instrument.Bass)), new AppRoute.RivalDetail(Rival));
        await failed.LoadAsync();
        Assert.Equal(RivalPageState.Failed, failed.State);
        Assert.Equal(reads, fake.Count(allPath));
    }

    [Fact]
    public async Task RivalDetail_EmptyWhenNoSharedSongs()
    {
        var fake = new RivalsFakeService { Fallback = _ => Wire.Response(HttpStatusCode.NotFound) };
        var detail = new RivalDetailViewModel(fake.Session(), new AppRoute.RivalDetail(Rival, "Named", new RivalScope.Song([Instrument.Lead])));
        await detail.LoadAsync();
        Assert.Equal(RivalPageState.Empty, detail.State);
        Assert.Equal("Named", detail.Title);
    }

    [Fact]
    public async Task Rivalry_ShowsCategorySortedAndReloadsOnPlayerChange()
    {
        var fake = new RivalsFakeService();
        var session = fake.Session();
        var rivalry = new RivalryViewModel(session, new AppRoute.Rivalry(Rival, "closest_battles", null, new RivalScope.Song([Instrument.Lead])));
        rivalry.Activate();
        await Async.Until(() => rivalry.State == RivalPageState.Loaded);
        Assert.Equal("Closest Battles", rivalry.Title);
        // #604: the section titles the page, the rival's name is its subtitle and the description has its own line.
        Assert.Equal("Fixture Rival Golf", rivalry.Subtitle);
        Assert.StartsWith("Songs where", rivalry.Description);
        Assert.True(rivalry.HasDescription);
        Assert.Equal("View Fixture Rival Golf's Profile", rivalry.ViewProfileLabel);
        Assert.Equal(new AppRoute.Player(Rival), rivalry.ProfileRoute);
        Assert.Equal(4, rivalry.Rows.Count);
        Assert.Equal(RivalHeadToHead.Label(RivalrySort.Category), rivalry.SortLabels[rivalry.SortIndex]);

        rivalry.SortIndex = (int)RivalrySort.YouLead;
        Assert.Equal(RivalrySort.YouLead, rivalry.Sort);
        Assert.Equal("fixture-echo", rivalry.Rows[0].Comparison.SongId);
        rivalry.SortIndex = 42;
        Assert.Equal(RivalrySort.YouLead, rivalry.Sort);
        rivalry.SortIndex = (int)RivalrySort.Title;
        Assert.Equal(rivalry.Rows.Select(r => r.Title).Order(StringComparer.CurrentCultureIgnoreCase), rivalry.Rows.Select(r => r.Title));

        rivalry.RefreshCommand.Execute(null);
        await Async.Until(() => fake.Count($"/api/player/{Me}/rivals/Solo_Guitar/{Rival}") == 2);

        session.DeselectPlayer();
        await Async.Until(() => rivalry.State == RivalPageState.NoPlayer);
        rivalry.Deactivate();
        rivalry.Deactivate();
    }

    [Fact]
    public async Task Rivalry_UnknownModeIsEmpty()
    {
        var fake = new RivalsFakeService();
        var rivalry = new RivalryViewModel(fake.Session(), new AppRoute.Rivalry(Rival, "mystery"));
        await rivalry.LoadAsync();
        Assert.Equal(RivalPageState.Empty, rivalry.State);
        Assert.Equal("mystery", rivalry.Title);
        Assert.Equal("Fixture Rival Golf", rivalry.Subtitle);
        Assert.False(rivalry.HasDescription);
        var unnamed = new RivalryViewModel(fake.Session(), new AppRoute.Rivalry(Rival, "x"));
        Assert.Equal(("Rival", "Rival"), (unnamed.Subtitle, new RivalDetailViewModel(fake.Session(), new AppRoute.RivalDetail(Rival)).Title));
        Assert.Equal("No song data for this rival.", rivalry.EmptyTitle);
        Assert.Equal("View Profile", new RivalryViewModel(fake.Session(), new AppRoute.Rivalry(Rival, "x")).ViewProfileLabel);
        Assert.Equal("View Profile", new RivalDetailViewModel(fake.Session(), new AppRoute.RivalDetail(Rival)).ViewProfileLabel);
    }

    private static async Task<T> Loaded<T>(T page) where T : RivalPageViewModel
    {
        await page.LoadAsync();
        Assert.Equal(RivalPageState.Loaded, page.State);
        Assert.True(page.ShowContent);
        Assert.False(page.IsLoading);
        return page;
    }
    #endregion

    #region Session and cache
    [Fact]
    public async Task Session_RequiresPlayerAndCoercesMetric()
    {
        var fake = new RivalsFakeService();
        var session = fake.Session(new AppSettings());
        Assert.Equal(FestivalApiErrorKind.InvalidResource,
            (await Assert.ThrowsAsync<FestivalApiException>(() => session.GetRivalsListAsync("Solo_Guitar"))).Kind);
        Assert.Equal(RankingMetric.TotalScore, session.EffectiveRivalMetric(RankingMetric.MaxScore));
        var ok = fake.Session();
        Assert.Empty((await ok.GetCommonRivalsAsync([Instrument.Lead])).Above);
    }

    [Fact]
    public void Session_ResolvesRivalScopeAgainstExperimentalRanks()
    {
        var session = new RivalsFakeService().Session();
        var weighted = new RivalScope.Leaderboard(Instrument.Lead, RankingMetric.Weighted);
        // A saved or deep-linked experimental metric falls back to Total Score while the toggle is off (web coerceRankingMetric).
        Assert.Equal(weighted with { RankBy = RankingMetric.TotalScore }, session.ResolveRivalScope(weighted));
        Assert.Equal(new RivalScope.Combo("03"), session.ResolveRivalScope(new RivalScope.Combo("03")));
        session.UpdateSettings(s => s with { ExperimentalRanks = true });
        Assert.Equal(weighted, session.ResolveRivalScope(weighted));
        Assert.Equal(RankingMetric.MaxScore, session.EffectiveRivalMetric(RankingMetric.MaxScore));
    }

    [Fact]
    public async Task Session_LimitsConcurrentRivalReads()
    {
        var fake = new RivalsFakeService();
        var inFlight = 0;
        var peak = 0;
        var release = new TaskCompletionSource();
        fake.Service.Handler.Responder = async (request, _) =>
        {
            if (!request.RequestUri!.AbsolutePath.StartsWith("/api/player/", StringComparison.Ordinal))
                return Wire.Ok(Wire.Publication());
            var now = Interlocked.Increment(ref inFlight);
            InterlockedMax(ref peak, now);
            await release.Task;
            Interlocked.Decrement(ref inFlight);
            return Wire.Ok(RivalsCoreTests.Fixture("rivals-list-demo"));
        };
        var session = fake.Session();
        var reads = InstrumentInfo.All.Select(i => session.GetRivalsListAsync(i.ServiceId())).ToList();
        await Async.Until(() => Volatile.Read(ref inFlight) == FestivalSession.RivalsConcurrency);
        await Async.Settle();
        Assert.Equal(FestivalSession.RivalsConcurrency, Volatile.Read(ref peak));
        release.SetResult();
        await Task.WhenAll(reads);
        Assert.Equal(FestivalSession.RivalsConcurrency, peak);
    }

    private static void InterlockedMax(ref int target, int value)
    {
        int current;
        while ((current = Volatile.Read(ref target)) < value && Interlocked.CompareExchange(ref target, value, current) != current)
        {
        }
    }

    [Fact]
    public async Task Cache_SharesInFlightReadsAndExpires()
    {
        var time = new FakeTimeProvider();
        var cache = new RivalsReadCache(time, TimeSpan.FromSeconds(10), capacity: 2);
        var gate = new TaskCompletionSource<int>();
        var loads = 0;
        Task<int> Load()
        {
            loads++;
            return gate.Task;
        }
        var first = cache.GetAsync("a", Load);
        var second = cache.GetAsync("a", Load);
        gate.SetResult(5);
        Assert.Equal(5, await first);
        Assert.Equal(5, await second);
        Assert.Equal(1, loads);

        time.Advance(TimeSpan.FromSeconds(11));
        Assert.Equal(5, await cache.GetAsync("a", Load));
        Assert.Equal(2, loads);

        await cache.GetAsync("b", () => Task.FromResult(1));
        await cache.GetAsync("c", () => Task.FromResult(2));
        Assert.Equal(2, cache.Count);
        cache.Clear();
        Assert.Equal(0, cache.Count);
    }

    [Fact]
    public async Task Cache_ForgetsFailuresAndHonoursCallerCancellation()
    {
        var cache = new RivalsReadCache(new FakeTimeProvider());
        await Assert.ThrowsAsync<FestivalApiException>(() =>
            cache.GetAsync<int>("x", () => Task.FromException<int>(new FestivalApiException(FestivalApiErrorKind.Offline))));
        Assert.Equal(0, cache.Count);
        Assert.Equal(3, await cache.GetAsync("x", () => Task.FromResult(3)));

        using var cts = new CancellationTokenSource();
        var pending = new TaskCompletionSource<int>();
        var wait = cache.GetAsync("slow", () => pending.Task, cts.Token);
        cts.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => wait);
        Assert.Equal(2, cache.Count);
        pending.SetResult(9);
        Assert.Equal(9, await cache.GetAsync("slow", () => Task.FromResult(0)));
    }
    [Fact]
    public async Task Cache_ServesLastGoodValueDuringAFreeze()
    {
        var time = new FakeTimeProvider();
        var cache = new RivalsReadCache(time, TimeSpan.FromSeconds(10), capacity: 1);
        Task<int> Frozen() => Task.FromException<int>(new FestivalApiException(FestivalApiErrorKind.PublicReadFrozen, 503, "30", "scrape"));
        Task<int> Maintenance() => Task.FromException<int>(new FestivalApiException(FestivalApiErrorKind.Unavailable, 503, "30"));

        // Nothing loaded yet: the freeze surfaces.
        await Assert.ThrowsAsync<FestivalApiException>(() => cache.GetAsync("a", Frozen));
        Assert.Equal(7, await cache.GetAsync("a", () => Task.FromResult(7)));

        // Expired and refreshed during a freeze (or after an explicit refresh): the last good value stands in.
        time.Advance(TimeSpan.FromSeconds(11));
        Assert.Equal(7, await cache.GetAsync("a", Frozen));
        Assert.Equal(0, cache.Count); // the failed refresh is not cached, so the next read tries again
        cache.Clear();
        Assert.Equal(7, await cache.GetAsync("a", Maintenance));

        // Other failures, other types and old values still surface.
        await Assert.ThrowsAsync<FestivalApiException>(() =>
            cache.GetAsync<int>("a", () => Task.FromException<int>(new FestivalApiException(FestivalApiErrorKind.Offline))));
        await Assert.ThrowsAsync<FestivalApiException>(() =>
            cache.GetAsync<string>("a", () => Task.FromException<string>(new FestivalApiException(FestivalApiErrorKind.PublicReadFrozen, 503))));
        time.Advance(RivalsReadCache.StaleGrace);
        await Assert.ThrowsAsync<FestivalApiException>(() => cache.GetAsync("a", Frozen));

        // Bounded: a newer key evicts the oldest fallback.
        Assert.Equal(1, await cache.GetAsync("b", () => Task.FromResult(1)));
        Assert.Equal(2, await cache.GetAsync("c", () => Task.FromResult(2)));
        cache.Clear();
        await Assert.ThrowsAsync<FestivalApiException>(() => cache.GetAsync("b", Frozen));
        Assert.Equal(2, await cache.GetAsync("c", Frozen));
        Assert.Equal(3, await cache.GetAsync("c", () => Task.FromResult(3)));
    }
    #endregion
}
