#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Grid layout

@Test func statTileGridSplitsTheCardIntoEqualColumns() {
    let layout = StatTileGridLayout(spacing: 8)
    // iPhone 17 Pro card content width: two 165 pt tiles.
    let phone = layout.metrics(for: 338)
    #expect(phone.columns == 2)
    #expect(phone.tileWidth == 165)
    // A regular-width card: four columns.
    let wide = layout.metrics(for: 640)
    #expect(wide.columns == 4)
    #expect(wide.tileWidth == 154)
    // No proposal: the two-column ideal.
    #expect(layout.metrics(for: nil).columns == 2)
}

/// Accessibility sizes drop to fewer, wider columns where three or four would fit, down
/// to one column where two tiles would be narrower than the accessibility minimum (a
/// 375 pt window, iPad ⅓ or iPhone); standard sizes keep two columns as the floor.
@Test func statTileGridUsesWiderTilesAtAccessibilitySizes() {
    let regular = StatTileGridLayout()
    let large = StatTileGridLayout(
        minimumTileWidth: StatGridColumns.accessibilityMinimumTileWidth,
        minimumColumns: StatGridColumns.accessibilityMinimumColumns
    )
    #expect(regular.metrics(for: 480).columns == 3)
    #expect(regular.metrics(for: 200).columns == 2)
    #expect(large.metrics(for: 480).columns == 2)
    #expect(large.metrics(for: 343).columns == 1)
    #expect(large.metrics(for: 343).tileWidth == 343)
    #expect(large.metrics(for: 720).columns == 3)
}

@Test func statTileHintsNameTheirDestination() {
    #expect(StatTilePresentation.hint(for: .songs(.instrument(.hasScores, .lead))) == "Shows these songs in Songs")
    #expect(StatTilePresentation.hint(for: .songDetail(songId: "pulse", instrument: .lead)) == "Opens the song")
    #expect(StatTilePresentation.hint(for: .fullRankings(.lead, rankBy: "totalscore")) == "Opens the full rankings")
}

// MARK: - Rank history sizing

/// Tile values wrap to a second line only at accessibility text sizes (AX5 truncated
/// "2 (66.6%)" in an iPad tile).
@MainActor
@Test func statTileValuesWrapOnlyAtAccessibilitySizes() {
    #expect(StatTilePresentation.valueLineLimit(accessibility: false) == 1)
    #expect(StatTilePresentation.valueLineLimit(accessibility: true) == 2)
    #expect(StatTilePresentation.valueMinimumScale(accessibility: false) == 0.6)
    #expect(StatTilePresentation.valueMinimumScale(accessibility: true) == 0.5)
}

@Test func rankHistoryChartWidthComesFromTheCardWidth() {
    #expect(RankHistoryCharts.chartWidth(forCardWidth: 0) == 0)
    #expect(RankHistoryCharts.chartWidth(forCardWidth: 40) == 0)
    // 370 pt card: minus row insets and axis titles.
    #expect(RankHistoryCharts.chartWidth(forCardWidth: 370) == 302)
}

// MARK: - Songs preset store

@MainActor
@Test func songsPresetStoreWritesTheSongsTabsSavedState() throws {
    let suite = "fst.tests.songs-preset.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(SongSortMode.shop.rawValue, forKey: SongsPresetStore.sortModeKey)
    defaults.set(false, forKey: SongsPresetStore.sortAscendingKey)
    defaults.set(true, forKey: SongGeneralFilter.legacyInShopKey)
    defaults.set(
        try SongPlayerScoreFilter(hasScores: [.bass]).encoded(), forKey: SongPlayerScoreFilter.storageKey
    )

    let saved = SongsPresetStore.apply(
        .instrument(.hasFCs, .lead), visibleInstruments: [.lead, .bass], instrument: nil, defaults: defaults
    )
    #expect(saved.instrument == .lead)
    let reloaded = SongsPresetStore.load(from: defaults, instrument: saved.instrument)
    #expect(reloaded == saved)
    #expect(reloaded.playerFilter == SongPlayerScoreFilter(hasScores: [.bass], hasFCs: [.lead]))
    #expect(reloaded.sortMode == .score && reloaded.sortAscending)
    // The legacy In Shop toggle migrated into the General filter and was retired.
    #expect(reloaded.generalFilter == SongGeneralFilter(shop: .availableOnly))
    #expect(defaults.object(forKey: SongGeneralFilter.legacyInShopKey) == nil)
}

@MainActor
@Test func songsPresetStoreReplacesACorruptSavedFilter() throws {
    let suite = "fst.tests.songs-preset.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(Data("not json".utf8), forKey: SongPlayerScoreFilter.storageKey)
    // Defaults read as the Songs tab's own defaults.
    #expect(SongsPresetStore.load(from: defaults, instrument: nil) == SongsSavedState())

    SongsPresetStore.apply(
        .overall(.hasScores, visible: [.lead]), visibleInstruments: [.lead], instrument: .drums, defaults: defaults
    )
    let data = try #require(defaults.data(forKey: SongPlayerScoreFilter.storageKey))
    #expect(try SongPlayerScoreFilter.decodeSaved(data) == SongPlayerScoreFilter(hasScores: [.lead]))
}
#endif
