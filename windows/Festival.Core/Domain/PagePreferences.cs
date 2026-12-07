namespace Festival.Core.Domain;

#region Registry
/// <summary>Reset operations that a persisted page preference participates in.</summary>
[Flags]
public enum PagePreferenceResetPolicy
{
    /// <summary>Kept by every reset.</summary>
    None = 0,
    /// <summary>Reset when the selected profile is cleared or changes identity type.</summary>
    ProfileChange = 1 << 0,
    /// <summary>Reset by the Settings page's Reset App Settings action.</summary>
    AppSettingsReset = 1 << 1,
}

/// <summary>One persisted CLR property and its stable JSON representation.</summary>
/// <param name="PropertyName"><see cref="AppSettings"/> property name.</param>
/// <param name="JsonName">Stable JSON property name.</param>
/// <param name="DefaultValue">Web-compatible default used by reset and fallback.</param>
public sealed record PagePreferenceProperty(string PropertyName, string JsonName, object DefaultValue);

/// <summary>A page preference descriptor with its properties, sanitizer and reset policies.</summary>
/// <param name="Name">Stable registry entry name.</param>
/// <param name="Properties">Properties persisted for the preference.</param>
/// <param name="ResetPolicy">Reset operations that apply to the preference.</param>
/// <param name="Sanitize">Sanitizer applied while loading and saving.</param>
/// <param name="Reset">Reset transformation for any declared policy.</param>
public sealed record PagePreference(
    string Name,
    IReadOnlyList<PagePreferenceProperty> Properties,
    PagePreferenceResetPolicy ResetPolicy,
    Func<AppSettings, AppSettings> Sanitize,
    Func<AppSettings, AppSettings> Reset);

/// <summary>
/// The Windows page-preference registry. Every page-owned filter, sort, direction, view mode or ranking metric is
/// declared once here; <see cref="AppSettings"/> delegates load sanitization and reset policy to this registry.
/// </summary>
public static class PagePreferenceRegistry
{
    /// <summary>All persisted page preferences in page order.</summary>
    public static IReadOnlyList<PagePreference> Entries { get; } =
    [
        new("songs.sort",
        [
            Property(nameof(AppSettings.SongSort), "songSort", SongSortMode.Title),
            Property(nameof(AppSettings.SongSortAscending), "songSortAscending", true),
        ], PagePreferenceResetPolicy.ProfileChange, SanitizeSongSort, ResetSongSort),
        new("songs.general-filter",
        [
            Property(nameof(AppSettings.GeneralFilter), "songGeneralFilter", SongGeneralFilter.None),
            Property(nameof(AppSettings.ShopFilter), "songShopFilter", SongShopFilter.None),
        ], PagePreferenceResetPolicy.ProfileChange, SanitizeSongFilters, ResetSongFilters),
        new("songs.instrument-filter",
        [
            Property(nameof(AppSettings.SongFilter), "songFilter", SongFilter.None),
        ], PagePreferenceResetPolicy.ProfileChange, SanitizeInstrumentFilter, ResetInstrumentFilter),
        new("songs.player-score-filter",
        [
            Property(nameof(AppSettings.PlayerScoreFilter), "songPlayerScoreFilter", SongPlayerScoreFilter.None),
        ], PagePreferenceResetPolicy.ProfileChange, SanitizePlayerScoreFilter, ResetPlayerScoreFilter),
        new("shop.sort",
        [
            Property(nameof(AppSettings.ShopSort), "shopSort", SongSortMode.Title),
            Property(nameof(AppSettings.ShopSortAscending), "shopSortAscending", true),
        ], PagePreferenceResetPolicy.None, SanitizeShopSort, Keep),
        new("shop.offer-filter",
        [
            Property(nameof(AppSettings.ShopOfferFilter), "shopOfferFilter", new ShopOfferFilter()),
        ], PagePreferenceResetPolicy.None, SanitizeShopOfferFilter, Keep),
        new("shop.view-mode",
        [
            Property(nameof(AppSettings.ShopViewMode), "shopViewMode", ShopViewMode.Grid),
        ], PagePreferenceResetPolicy.None, SanitizeShopViewMode, Keep),
        new("suggestions.filter",
        [
            Property(nameof(AppSettings.SuggestionFilter), "suggestionFilter", SuggestionFilterSettings.Default),
        ], PagePreferenceResetPolicy.None, SanitizeSuggestionFilter, Keep),
        new("leaderboards.rank-by",
        [
            Property(nameof(AppSettings.LeaderboardRankBy), "leaderboardRankBy", "totalscore"),
        ], PagePreferenceResetPolicy.None, SanitizeLeaderboardRankBy, Keep),
        new("rivals.rank-by",
        [
            Property(nameof(AppSettings.RivalsRankBy), "rivalsRankBy", "totalscore"),
        ], PagePreferenceResetPolicy.None, SanitizeRivalsRankBy, Keep),
        new("rivalry.sort",
        [
            Property(nameof(AppSettings.RivalrySort), "rivalrySort", RivalrySort.Category),
        ], PagePreferenceResetPolicy.None, SanitizeRivalrySort, Keep),
        new("band-detail.rank-by",
        [
            Property(nameof(AppSettings.BandDetailRankBy), "bandDetailRankBy", "totalscore"),
        ], PagePreferenceResetPolicy.None, SanitizeBandDetailRankBy, Keep),
        new("history.sort",
        [
            Property(nameof(AppSettings.HistorySort), "historySort", PlayerScoreSortMode.Score),
            Property(nameof(AppSettings.HistorySortAscending), "historySortAscending", false),
        ], PagePreferenceResetPolicy.None, SanitizeHistorySort, Keep),
    ];

    /// <summary>Sanitizes every registered page preference in dependency order.</summary>
    /// <param name="settings">Settings with non-page fields already sanitized.</param>
    /// <returns>Settings with every page preference bounded to a valid value.</returns>
    public static AppSettings Sanitize(AppSettings settings)
    {
        foreach (var preference in Entries) settings = preference.Sanitize(settings);
        return settings;
    }

    /// <summary>Applies the reset entries declared for a profile change.</summary>
    /// <param name="settings">Current settings.</param>
    /// <returns>Settings with Songs-owned profile preferences reset.</returns>
    public static AppSettings ResetForProfileChange(AppSettings settings) =>
        Reset(settings, PagePreferenceResetPolicy.ProfileChange);

    /// <summary>Applies the reset entries declared for Reset App Settings.</summary>
    /// <param name="settings">Current settings.</param>
    /// <returns>Settings with reset-eligible page preferences restored.</returns>
    public static AppSettings ResetForAppSettings(AppSettings settings) =>
        Reset(settings, PagePreferenceResetPolicy.AppSettingsReset);

    private static PagePreferenceProperty Property(string property, string json, object defaultValue) =>
        new(property, json, defaultValue);

    private static AppSettings Reset(AppSettings settings, PagePreferenceResetPolicy policy)
    {
        foreach (var preference in Entries.Where(entry => (entry.ResetPolicy & policy) != 0))
            settings = preference.Reset(settings);
        return settings;
    }

    private static AppSettings Keep(AppSettings settings) => settings;

    private static AppSettings SanitizeSongSort(AppSettings settings)
    {
        var sort = Enum.IsDefined(settings.SongSort) ? settings.SongSort : SongSortMode.Title;
        var needsPlayer = sort.IsInstrumentMode() || sort == SongSortMode.LastPlayed;
        var needsChart = sort.IsInstrumentMode() &&
            (settings.SongFilter ?? SongFilter.None).Migrated().ScopedTo(settings.VisibleInstruments).Instrument is null;
        return (needsPlayer && settings.SelectedPlayer is null) || needsChart
            ? settings with { SongSort = SongSortMode.Title, SongSortAscending = true }
            : settings with { SongSort = sort };
    }

    private static AppSettings ResetSongSort(AppSettings settings) =>
        settings.SongSort.IsInstrumentMode() || settings.SongSort == SongSortMode.LastPlayed
            ? settings with { SongSort = SongSortMode.Title, SongSortAscending = true }
            : settings;

    private static AppSettings SanitizeSongFilters(AppSettings settings)
    {
        var general = SongGeneralFilter.Repaired(settings.GeneralFilter);
        return settings with
        {
            GeneralFilter = general.IsValid ? general.Normalized() : general,
            ShopFilter = (settings.ShopFilter ?? SongShopFilter.None).Normalized(),
        };
    }

    private static AppSettings ResetSongFilters(AppSettings settings) =>
        settings with { GeneralFilter = SongGeneralFilter.None, ShopFilter = SongShopFilter.None };

    private static AppSettings SanitizePlayerScoreFilter(AppSettings settings)
    {
        var player = SongPlayerScoreFilter.Repaired(settings.PlayerScoreFilter);
        if (settings.LegacyScoreBandFilter is { IsValid: true, IsActive: true } band &&
            band.Instrument == settings.SongFilter.Instrument && player.IsValid)
        {
            if (band.TopPercent is { } top) player = player.Only(SongBucketKind.Percentile, top);
            if (band.Stars is { } stars) player = player.Only(SongBucketKind.Stars, stars);
        }
        return settings with { PlayerScoreFilter = player };
    }

    private static AppSettings ResetPlayerScoreFilter(AppSettings settings) =>
        settings with { PlayerScoreFilter = SongPlayerScoreFilter.None };

    private static AppSettings SanitizeInstrumentFilter(AppSettings settings)
    {
        var migrated = (settings.SongFilter ?? SongFilter.None).Migrated();
        return settings with
        {
            SongFilter = migrated.Instrument is null || Enum.IsDefined(migrated.Instrument.Value)
                ? migrated.ScopedTo(settings.VisibleInstruments)
                : SongFilter.None,
        };
    }

    private static AppSettings ResetInstrumentFilter(AppSettings settings) =>
        settings with { SongFilter = SongFilter.None };

    private static AppSettings SanitizeShopSort(AppSettings settings) =>
        settings with { ShopSort = ShopOfferSort.Normalize(settings.ShopSort) };

    private static AppSettings SanitizeShopOfferFilter(AppSettings settings) =>
        settings with { ShopOfferFilter = settings.ShopOfferFilter ?? new ShopOfferFilter() };

    private static AppSettings SanitizeShopViewMode(AppSettings settings) =>
        settings with { ShopViewMode = Enum.IsDefined(settings.ShopViewMode) ? settings.ShopViewMode : ShopViewMode.Grid };

    private static AppSettings SanitizeSuggestionFilter(AppSettings settings) =>
        settings with { SuggestionFilter = settings.SuggestionFilter ?? SuggestionFilterSettings.Default };

    private static AppSettings SanitizeLeaderboardRankBy(AppSettings settings) =>
        settings with { LeaderboardRankBy = RankingMetricInfo.Coerce(settings.LeaderboardRankBy).ServiceId() };

    private static AppSettings SanitizeRivalsRankBy(AppSettings settings) =>
        settings with { RivalsRankBy = RankingMetricInfo.Coerce(settings.RivalsRankBy).ServiceId() };

    private static AppSettings SanitizeRivalrySort(AppSettings settings) =>
        settings with { RivalrySort = Enum.IsDefined(settings.RivalrySort) ? settings.RivalrySort : RivalrySort.Category };

    private static AppSettings SanitizeBandDetailRankBy(AppSettings settings) =>
        settings with
        {
            BandDetailRankBy = BandRankingMetricInfo.TryParse(settings.BandDetailRankBy, out var metric)
                ? metric.ServiceId()
                : BandRankingMetric.TotalScore.ServiceId(),
        };

    private static AppSettings SanitizeHistorySort(AppSettings settings) =>
        settings with
        {
            HistorySort = Enum.IsDefined(settings.HistorySort) ? settings.HistorySort : PlayerScoreSortMode.Score,
        };
}
#endregion
