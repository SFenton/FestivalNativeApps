using Festival.Core.ViewModels;

namespace Festival.Core.Tests;

/// <summary>Page preferences survive a fresh settings store and session without a page-mount load.</summary>
public sealed class PagePreferencesPersistenceTests : IDisposable
{
    private readonly string folder = Path.Combine(Path.GetTempPath(), "fst-page-preferences-" + Guid.NewGuid());
    private string SettingsPath => Path.Combine(folder, "settings.json");
    private string LegacyPath => Path.Combine(folder, "suggestions-filter.json");

    private FestivalSession Session() => new(new FakeService().Client(), new JsonFileSettingsStore(SettingsPath));

    private void Write(string path, string value)
    {
        Directory.CreateDirectory(folder);
        File.WriteAllText(path, value);
    }

    /// <inheritdoc />
    public void Dispose()
    {
        if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true);
    }

    [Fact]
    public void SongsFiltersAndSortAppearOnFirstFrameAfterRelaunch()
    {
        var session = Session();
        session.UpdateSettings(s => s with { SelectedPlayer = new SelectedPlayer("p1", "Player") });
        var songs = new SongsViewModel(session);
        songs.FilterDraft.Begin();
        songs.FilterDraft.SelectedInstrument = Instrument.Lead;
        songs.FilterDraft.DoubleBassSupported = false;
        songs.FilterDraft.ShopAvailable = false;
        songs.FilterDraft.Set(SongScoreFilterKind.HasScores, Instrument.Lead, true);
        songs.SortDraft.Begin();
        songs.SortDraft.Mode = SongSortMode.Year;
        songs.SortDraft.Ascending = false;

        var restored = Session();
        var firstFrame = new SongsViewModel(restored);
        firstFrame.FilterDraft.Begin();
        firstFrame.SortDraft.Begin();
        Assert.Equal(Instrument.Lead, firstFrame.FilterDraft.SelectedInstrument);
        Assert.False(firstFrame.FilterDraft.DoubleBassSupported);
        Assert.False(firstFrame.FilterDraft.ShopAvailable);
        Assert.True(firstFrame.FilterDraft.Get(SongScoreFilterKind.HasScores, Instrument.Lead));
        Assert.Equal(SongSortMode.Year, firstFrame.SortDraft.Mode);
        Assert.False(firstFrame.SortDraft.Ascending);
    }

    [Fact]
    public void ShopChoicesAndOfferFilterReopenAfterRelaunch()
    {
        var session = Session();
        var shop = new ShopViewModel(session);
        shop.FilterRows[0].IsOn = false;
        shop.SortDraft.Begin();
        shop.SortDraft.Mode = SongSortMode.Duration;
        shop.SortDraft.Ascending = false;
        shop.ToggleViewCommand.Execute(null);

        var restored = Session();
        var firstFrame = new ShopViewModel(restored);
        firstFrame.SortDraft.Begin();
        Assert.False(firstFrame.FilterRows[0].IsOn);
        Assert.True(firstFrame.FilterRows[1].IsOn);
        Assert.Equal(SongSortMode.Duration, firstFrame.SortDraft.Mode);
        Assert.False(firstFrame.SortDraft.Ascending);
        Assert.Equal(ShopViewMode.List, restored.Settings.ShopViewMode);
        Assert.False(new ShopViewModel(restored).FilterRows[0].IsOn);
    }

    [Fact]
    public void SuggestionsFilterAppearsOnFirstFrameAfterRelaunch()
    {
        var session = Session();
        var view = new SuggestionsViewModel(session);
        view.ApplyFilter(view.Filter.WithInstrument(Instrument.Bass, false));
        var restored = new SuggestionsViewModel(Session());
        Assert.False(restored.Filter.IsInstrumentEnabled(Instrument.Bass));
        Assert.True(restored.Filter.IsInstrumentEnabled(Instrument.Lead));
    }

    [Fact]
    public void HistoryRivalryRivalsAndBandDetailRestoreTheirOwnChoices()
    {
        var session = Session();
        session.UpdateSettings(s => s with { ExperimentalRanks = true });
        using var history = new PlayerHistoryViewModel(session, new AppRoute.PlayerHistory("song", Instrument.Lead));
        history.SortBy(PlayerScoreSortMode.Date);
        history.ToggleDirection();
        var rivalry = new RivalryViewModel(session, new AppRoute.Rivalry("rival", "song"));
        rivalry.SortIndex = (int)RivalrySort.TheyLead;
        var rivals = new RivalsHubViewModel(session);
        rivals.MetricIndex = RankingMetricInfo.All.ToList().IndexOf(RankingMetric.Weighted);
        var band = new BandDetailViewModel(session, new AppRoute.Band("band"));
        band.MetricIndex = band.Metrics.IndexOf(BandRankingMetric.FcRate);

        var restored = Session();
        using var nextHistory = new PlayerHistoryViewModel(restored, new AppRoute.PlayerHistory("song", Instrument.Lead));
        Assert.Equal(PlayerScoreSortMode.Date, nextHistory.SortMode);
        Assert.True(nextHistory.SortAscending);
        Assert.Equal(RivalrySort.TheyLead, new RivalryViewModel(restored, new AppRoute.Rivalry("rival", "song")).Sort);
        Assert.Equal(RankingMetric.Weighted, new RivalsHubViewModel(restored).Metric);
        Assert.Equal(BandRankingMetric.FcRate, new BandDetailViewModel(restored, new AppRoute.Band("band")).Metric);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void ValidLegacySuggestionsMigrateOnceAndIgnoreLaterLegacyEdits(bool existingSettings)
    {
        if (existingSettings) Write(SettingsPath, """{"hideShop":true}""");
        var legacy = SuggestionFilterSettings.Default.WithInstrument(Instrument.Bass, false);
        new JsonFileSuggestionFilterStore(LegacyPath).Save(legacy);
        var initial = Session();
        Assert.Equal(existingSettings, initial.Settings.HideShop);
        Assert.Equal(legacy, initial.Settings.SuggestionFilter);
        Assert.True(File.Exists(SettingsPath));
        new JsonFileSuggestionFilterStore(LegacyPath).Save(SuggestionFilterSettings.Default.WithInstrument(Instrument.Lead, false));
        Assert.Equal(legacy, Session().Settings.SuggestionFilter);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void MissingOrCorruptLegacyMigratesToDefaultsOnlyOnce(bool corrupt)
    {
        Write(SettingsPath, """{"hideShop":true}""");
        if (corrupt) Write(LegacyPath, "{broken");
        Assert.True(Session().Settings.HideShop);
        Assert.False(Session().Settings.SuggestionFilter.IsActive);
        new JsonFileSuggestionFilterStore(LegacyPath).Save(SuggestionFilterSettings.Default.WithInstrument(Instrument.Bass, false));
        Assert.False(Session().Settings.SuggestionFilter.IsActive);
    }

    [Fact]
    public void ExistingSuggestionSettingWinsOverLegacyFile()
    {
        var session = Session();
        var saved = SuggestionFilterSettings.Default.WithInstrument(Instrument.Lead, false);
        session.UpdateSettings(s => s with { SuggestionFilter = saved });
        new JsonFileSuggestionFilterStore(LegacyPath).Save(SuggestionFilterSettings.Default.WithInstrument(Instrument.Bass, false));
        Assert.Equal(saved, Session().Settings.SuggestionFilter);
    }

    [Fact]
    public void InvalidNumericPreferencesAndUnknownMetricAreSanitizedWithoutLosingOtherSettings()
    {
        Write(SettingsPath, """
            {"songSort":999,"shopSort":999,"shopViewMode":999,"historySort":999,"rivalrySort":999,
             "leaderboardRankBy":"removed","rivalsRankBy":"removed","bandDetailRankBy":"removed",
             "suggestionFilter":{"instrumentOff":["Solo_Bass","not-a-chart"]},"hideShop":true}
            """);
        var loaded = Session().Settings;
        Assert.True(loaded.HideShop);
        Assert.Equal(SongSortMode.Title, loaded.SongSort);
        Assert.Equal(SongSortMode.Title, loaded.ShopSort);
        Assert.Equal(ShopViewMode.Grid, loaded.ShopViewMode);
        Assert.Equal(PlayerScoreSortMode.Score, loaded.HistorySort);
        Assert.Equal(RivalrySort.Category, loaded.RivalrySort);
        Assert.Equal("totalscore", loaded.LeaderboardRankBy);
        Assert.Equal("totalscore", loaded.RivalsRankBy);
        Assert.Equal("totalscore", loaded.BandDetailRankBy);
        Assert.False(loaded.SuggestionFilter.IsInstrumentEnabled(Instrument.Bass));
    }

    [Theory]
    [InlineData("songSort")]
    [InlineData("shopSort")]
    [InlineData("shopViewMode")]
    [InlineData("historySort")]
    [InlineData("rivalrySort")]
    public void UnknownStringPreferenceFallsBackWithoutDiscardingUnrelatedSettings(string key)
    {
        Write(SettingsPath, $$"""{"{{key}}":"removed","hideShop":true,"leaderboardRankBy":"weighted"}""");
        var session = Session();
        Assert.False(session.SettingsRecovered);
        Assert.True(session.Settings.HideShop);
        Assert.Equal(SongSortMode.Title, session.Settings.SongSort);
        Assert.Equal(SongSortMode.Title, session.Settings.ShopSort);
        Assert.Equal(ShopViewMode.Grid, session.Settings.ShopViewMode);
        Assert.Equal(PlayerScoreSortMode.Score, session.Settings.HistorySort);
        Assert.Equal(RivalrySort.Category, session.Settings.RivalrySort);
        Assert.Equal("weighted", session.Settings.LeaderboardRankBy);
    }

    [Fact]
    public void CorruptSettingsAreReportedAndUseDefaults()
    {
        Write(SettingsPath, "{broken");
        var session = Session();
        Assert.True(session.SettingsRecovered);
        Assert.Equal(new AppSettings().Sanitized(), session.Settings.Sanitized());
    }

    [Fact]
    public void DeselectResetsSongsButKeepsOtherPagesAcrossRelaunch()
    {
        var session = Session();
        session.UpdateSettings(s => s with { SelectedPlayer = new SelectedPlayer("p1", "Player") });
        var songs = new SongsViewModel(session);
        songs.FilterDraft.Begin();
        songs.FilterDraft.SelectedInstrument = Instrument.Lead;
        songs.FilterDraft.DoubleBassSupported = false;
        songs.FilterDraft.ShopAvailable = false;
        songs.FilterDraft.Set(SongScoreFilterKind.HasScores, Instrument.Lead, true);
        songs.SortDraft.Begin();
        songs.SortDraft.Mode = SongSortMode.LastPlayed;
        songs.SortDraft.Ascending = false;
        session.UpdateSettings(s => s with
        {
            ShopOfferFilter = new ShopOfferFilter { New = false },
            SuggestionFilter = SuggestionFilterSettings.Default.WithInstrument(Instrument.Bass, false),
            HistorySort = PlayerScoreSortMode.Date,
            RivalrySort = RivalrySort.Title,
            RivalsRankBy = "weighted",
        });
        session.DeselectPlayer();
        var settings = Session().Settings;
        Assert.Equal((SongSortMode.Title, true), (settings.SongSort, settings.SongSortAscending));
        Assert.Null(settings.SongFilter.Instrument);
        Assert.False(settings.GeneralFilter.IsActive);
        Assert.False(settings.ShopFilter.IsActive);
        Assert.False(settings.PlayerScoreFilter.IsActive);
        Assert.False(settings.ShopOfferFilter.New);
        Assert.False(settings.SuggestionFilter.IsInstrumentEnabled(Instrument.Bass));
        Assert.Equal(PlayerScoreSortMode.Date, settings.HistorySort);
        Assert.Equal(RivalrySort.Title, settings.RivalrySort);
        Assert.Equal("weighted", settings.RivalsRankBy);
    }

    [Fact]
    public void ChartSortWithoutVisibleInstrumentNormalizesButNonPlayerSortSurvivesDeselect()
    {
        var session = Session();
        session.UpdateSettings(s => s with
        {
            SelectedPlayer = new SelectedPlayer("p1", "Player"),
            SongSort = SongSortMode.Score,
            SongSortAscending = false,
        });
        Assert.Equal((SongSortMode.Title, true), (session.Settings.SongSort, session.Settings.SongSortAscending));
        session.UpdateSettings(s => s with
        {
            SongFilter = new SongFilter(Instrument.Lead, []),
            SongSort = SongSortMode.Score,
            SongSortAscending = false,
        });
        Assert.Equal(SongSortMode.Score, Session().Settings.SongSort);
        session.UpdateSettings(s => s.WithInstrumentVisible(Instrument.Lead, false));
        Assert.Equal((SongSortMode.Title, true), (session.Settings.SongSort, session.Settings.SongSortAscending));
        session.UpdateSettings(s => s with { SongSort = SongSortMode.Year, SongSortAscending = false });
        session.DeselectPlayer();
        Assert.Equal((SongSortMode.Year, false), (Session().Settings.SongSort, Session().Settings.SongSortAscending));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void LaunchOnlyPlayerKeepsSavedPlayerSortsWithoutPersistingThePlayer(bool legacySuggestions)
    {
        // An in-memory launch profile (FST_DEBUG_PROFILE) is the sort's player input (#715); the file has none.
        Write(SettingsPath, legacySuggestions
            ? """{"songSort":"LastPlayed","songSortAscending":false}"""
            : """{"songSort":"LastPlayed","songSortAscending":false,"suggestionFilter":{}}""");
        if (legacySuggestions) new JsonFileSuggestionFilterStore(LegacyPath).Save(SuggestionFilterSettings.Default.WithInstrument(Instrument.Bass, false));
        var player = new SelectedPlayer("launch-only", "Launch Player");
        var launch = new JsonFileSettingsStore(SettingsPath).Load(s => s with { SelectedPlayer = player });
        Assert.Equal(player, launch.SelectedPlayer);
        Assert.Equal((SongSortMode.LastPlayed, false), (launch.SongSort, launch.SongSortAscending));
        Assert.Equal(legacySuggestions, !launch.SuggestionFilter.IsInstrumentEnabled(Instrument.Bass));
        Assert.DoesNotContain("launch-only", File.ReadAllText(SettingsPath), StringComparison.Ordinal);
        // Without a player the same file still normalizes to Title (page-preferences R5).
        Assert.Equal((SongSortMode.Title, true), (Session().Settings.SongSort, Session().Settings.SongSortAscending));
    }

    [Fact]
    public void ResetAppSettingsKeepsPageChoicesOnWindows()
    {
        var session = Session();
        session.UpdateSettings(s => s with
        {
            HideShop = true,
            HistorySort = PlayerScoreSortMode.Date,
            SuggestionFilter = SuggestionFilterSettings.Default.WithInstrument(Instrument.Bass, false),
        });
        session.UpdateSettings(s => s.ResetAppSettings());
        var restored = Session().Settings;
        Assert.False(restored.HideShop);
        Assert.Equal(PlayerScoreSortMode.Date, restored.HistorySort);
        Assert.False(restored.SuggestionFilter.IsInstrumentEnabled(Instrument.Bass));
    }

    [Fact]
    public void BandDetailInitializationDoesNotOverwriteHiddenMetric()
    {
        var session = Session();
        session.UpdateSettings(s => s with { BandDetailRankBy = "weighted" });
        var band = new BandDetailViewModel(session, new AppRoute.Band("band"));
        Assert.Equal(BandRankingMetric.TotalScore, band.Metric);
        Assert.Equal("weighted", Session().Settings.BandDetailRankBy);
        session.UpdateSettings(s => s with { ExperimentalRanks = true });
        Assert.Equal(BandRankingMetric.Weighted, new BandDetailViewModel(session, new AppRoute.Band("band")).Metric);
    }

    [Fact]
    public async Task RouteMetricDoesNotWriteButExplicitSameMetricDoes()
    {
        var session = Session();
        session.UpdateSettings(s => s with { ExperimentalRanks = true, LeaderboardRankBy = "weighted" });
        var full = new FullRankingsViewModel(session, new AppRoute.FullRankings(Instrument.Lead, "fcrate"));
        Assert.Equal(RankingMetric.FcRate, full.Metric);
        Assert.Equal("weighted", Session().Settings.LeaderboardRankBy);
        await full.SelectMetricAsync(RankingMetric.FcRate);
        Assert.Equal("fcrate", Session().Settings.LeaderboardRankBy);
        Assert.Equal(BandRankingMetric.FcRate, new BandRankingsViewModel(Session(), new AppRoute.BandRankings("Band_Trios")).Metric);
    }

    [Fact]
    public void FullRankingsWithoutRouteMetricUsesSavedSharedChoiceOnFirstFrame()
    {
        var session = Session();
        session.UpdateSettings(s => s with { ExperimentalRanks = true, LeaderboardRankBy = "weighted" });
        Assert.True(AppRouteParser.TryParse("/leaderboards/all?instrument=Solo_Guitar", out var route, out _));
        var full = new FullRankingsViewModel(Session(), Assert.IsType<AppRoute.FullRankings>(route));
        Assert.Equal(RankingMetric.Weighted, full.Metric);
        Assert.Equal("weighted", Session().Settings.LeaderboardRankBy);
    }

    [Fact]
    public async Task HiddenMetricSurvivesOverviewAndReenable()
    {
        var fake = new RankingsFake();
        var session = new FestivalSession(fake.Service.Client(), new JsonFileSettingsStore(SettingsPath));
        session.UpdateSettings(s => s with { LeaderboardRankBy = "weighted", VisibleInstruments = [Instrument.Lead] });
        var overview = new LeaderboardsViewModel(session, new FakeReader().Read);
        Assert.Equal(RankingMetric.TotalScore, overview.Metric);
        await overview.SelectMetricAsync(RankingMetric.Weighted);
        Assert.Equal("weighted", Session().Settings.LeaderboardRankBy);
        session.UpdateSettings(s => s with { ExperimentalRanks = true });
        Assert.Equal(RankingMetric.Weighted, new LeaderboardsViewModel(Session()).Metric);
    }

    [Fact]
    public async Task NotificationMetricWinsForVisitWithoutWritingAndSamePickerChoicePersists()
    {
        var fake = new RankingsFake();
        var session = new FestivalSession(fake.Service.Client(), new JsonFileSettingsStore(SettingsPath));
        session.UpdateSettings(s => s with
        {
            LeaderboardRankBy = "weighted",
            ExperimentalRanks = true,
            VisibleInstruments = [Instrument.Lead],
        });
        var notification = new ImprovementNotification { EventKind = "player_fc_rate_rank_improved" };
        var destination = Assert.IsType<NotificationDestination.Rankings>(NotificationRouting.Destination(notification));
        var route = new AppRoute.Leaderboards(destination.RankBy);
        Assert.True(AppRouteParser.TryParse(route.ToPath(), out var parsed, out _));
        Assert.Equal(route, parsed);
        var overview = new LeaderboardsViewModel(session, new FakeReader().Read);
        await overview.ActivateAsync(route.RankBy);
        Assert.Equal(RankingMetric.FcRate, overview.Metric);
        Assert.Equal("weighted", Session().Settings.LeaderboardRankBy);
        await overview.SelectMetricAsync(RankingMetric.FcRate);
        Assert.Equal("fcrate", Session().Settings.LeaderboardRankBy);
        overview.Deactivate();
    }

    [Fact]
    public async Task BandRankingPickerUpdatesSharedChoiceEvenWhenAlreadyDisplayed()
    {
        var session = Session();
        session.UpdateSettings(s => s with { ExperimentalRanks = true, LeaderboardRankBy = "maxscore" });
        var band = new BandRankingsViewModel(session, new AppRoute.BandRankings("Band_Trios"));
        Assert.Equal(BandRankingMetric.TotalScore, band.Metric);
        await band.SelectMetricAsync(BandRankingMetric.TotalScore);
        Assert.Equal("totalscore", Session().Settings.LeaderboardRankBy);
        Assert.Equal(RankingMetric.TotalScore, new LeaderboardsViewModel(Session()).Metric);
    }
}
