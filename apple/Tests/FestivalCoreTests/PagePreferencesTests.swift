import Foundation
import Testing
@testable import FestivalCore

// MARK: - Isolated preferences

/// Runs a test against a disposable persistent defaults domain.
private func withPreferences(_ body: (String, UserDefaults, PagePreferenceStore) throws -> Void) throws {
    let suite = "fst.tests.page-preferences.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(suite, defaults, PagePreferenceStore(defaults: defaults))
}

@Suite struct PagePreferencesTests {
    @Test func allChoicesSurviveFreshStoreAndLaunchPriming() throws {
        try withPreferences { suite, _, store in
            let general = try SongGeneralFilter(excludedDecades: [1990]).encoded()
            let scores = try SongPlayerScoreFilter(hasScores: [.lead]).encoded()
            var suggestions = SuggestionFilterSettings.defaults()
            suggestions.setInstrumentEnabled(.bass, enabled: false)
            store.set(PagePreferences.songsInstrument, .lead)
            store.set(PagePreferences.songsSort, SongsSortPreference(mode: .intensity, ascending: false))
            store.set(PagePreferences.songsGeneralFilter, general)
            store.set(PagePreferences.songsPlayerScoreFilter, scores)
            store.set(PagePreferences.shopSort, ShopSortChoice(mode: .artist, ascending: false))
            store.set(PagePreferences.shopOfferFilter, ShopOfferFilter(new: false))
            store.set(PagePreferences.shopViewMode, "list")
            store.set(PagePreferences.suggestionsFilter, suggestions)
            store.set(PagePreferences.leaderboardsRankBy, .weighted)
            store.set(PagePreferences.rivalsRankBy, .fcrate)
            store.set(PagePreferences.bandDetailRankBy, .totalscore)
            store.set(PagePreferences.scoreHistorySort, PlayerHistorySortPreference(mode: .date, ascending: true))

            let reader = PagePreferenceStore(defaults: try #require(UserDefaults(suiteName: suite)))
            reader.primeAtLaunch(visibleInstruments: Set(Instrument.allCases))
            #expect(reader.value(PagePreferences.songsInstrument) == .lead)
            #expect(reader.value(PagePreferences.songsSort) == SongsSortPreference(mode: .intensity, ascending: false))
            #expect(reader.value(PagePreferences.songsGeneralFilter) == general)
            #expect(reader.value(PagePreferences.songsPlayerScoreFilter) == scores)
            #expect(reader.value(PagePreferences.shopSort) == ShopSortChoice(mode: .artist, ascending: false))
            #expect(reader.value(PagePreferences.shopOfferFilter) == ShopOfferFilter(new: false))
            #expect(reader.value(PagePreferences.shopViewMode) == "list")
            #expect(reader.value(PagePreferences.suggestionsFilter) == suggestions)
            #expect(reader.value(PagePreferences.leaderboardsRankBy) == .weighted)
            #expect(reader.value(PagePreferences.rivalsRankBy) == .fcrate)
            #expect(reader.value(PagePreferences.bandDetailRankBy) == .totalscore)
            #expect(reader.value(PagePreferences.scoreHistorySort) == PlayerHistorySortPreference(mode: .date, ascending: true))
        }
    }

    @Test func invalidValuesAndHiddenChartAreSanitizedAtLaunch() throws {
        try withPreferences { _, defaults, store in
            defaults.set("removed", forKey: PagePreferences.songsSortModeKey)
            defaults.set("removed", forKey: PagePreferences.shopSortModeKey)
            defaults.set("removed", forKey: PagePreferences.shopViewModeKey)
            defaults.set("removed", forKey: PagePreferences.leaderboardsRankByKey)
            defaults.set("removed", forKey: PagePreferences.rivalsRankByKey)
            defaults.set("removed", forKey: PagePreferences.bandDetailRankByKey)
            defaults.set("removed", forKey: PagePreferences.historySortModeKey)
            defaults.set("removed", forKey: PagePreferences.songsInstrumentKey)
            defaults.set("removed", forKey: PagePreferences.shopOfferFilterKey)
            defaults.set(Data("broken".utf8), forKey: PagePreferences.suggestionsFilterKey)
            store.primeAtLaunch(visibleInstruments: Set(Instrument.allCases))
            #expect(store.value(PagePreferences.songsSort) == SongsSortPreference())
            #expect(store.value(PagePreferences.shopSort) == ShopSortChoice())
            #expect(store.value(PagePreferences.shopViewMode) == "grid")
            #expect(store.value(PagePreferences.leaderboardsRankBy) == .totalscore)
            #expect(store.value(PagePreferences.rivalsRankBy) == .totalscore)
            #expect(store.value(PagePreferences.bandDetailRankBy) == .adjusted)
            #expect(store.value(PagePreferences.scoreHistorySort) == PlayerHistorySortPreference())
            #expect(store.value(PagePreferences.songsInstrument) == nil)
            #expect(store.value(PagePreferences.shopOfferFilter) == ShopOfferFilter())
            #expect(store.value(PagePreferences.suggestionsFilter) == .defaults())

            store.set(PagePreferences.songsInstrument, .lead)
            store.set(PagePreferences.songsSort, SongsSortPreference(mode: .intensity, ascending: false))
            store.primeAtLaunch(visibleInstruments: [.bass])
            #expect(store.value(PagePreferences.songsInstrument) == nil)
            #expect(store.value(PagePreferences.songsSort) == SongsSortPreference())
            store.set(PagePreferences.songsSort, SongsSortPreference(mode: .intensity, ascending: false))
            store.primeAtLaunch(visibleInstruments: Set(Instrument.allCases))
            #expect(store.value(PagePreferences.songsSort) == SongsSortPreference())
        }
    }

    @Test func corruptSongFiltersRemainBlockingAndSuggestionsDiscardUnknownIdentifiers() throws {
        try withPreferences { _, _, store in
            let broken = Data("invalid".utf8)
            store.set(PagePreferences.songsGeneralFilter, broken)
            store.set(PagePreferences.songsPlayerScoreFilter, broken)
            let unknown = SuggestionFilterSettings(
                instrumentOff: [Instrument.lead.rawValue, "retired"],
                globalTypeOff: ["retired"],
                perInstrumentTypeOff: ["retired|retired"]
            )
            store.set(PagePreferences.suggestionsFilter, unknown)
            store.primeAtLaunch(visibleInstruments: Set(Instrument.allCases))
            #expect(throws: (any Error).self) {
                try SongGeneralFilter.decodeSaved(store.value(PagePreferences.songsGeneralFilter))
            }
            #expect(throws: (any Error).self) {
                try SongPlayerScoreFilter.decodeSaved(store.value(PagePreferences.songsPlayerScoreFilter))
            }
            #expect(store.value(PagePreferences.suggestionsFilter)
                == SuggestionFilterSettings(instrumentOff: [Instrument.lead.rawValue]))
        }
    }

    @Test func legacySwitchesMigrateOnceWithoutOverridingNewChoices() throws {
        try withPreferences { _, defaults, store in
            defaults.set(true, forKey: PagePreferences.songsGeneralFilterLegacyLeavingTomorrowKey)
            defaults.set(true, forKey: PagePreferences.shopOfferFilterLegacyNewKey)
            store.primeAtLaunch(visibleInstruments: Set(Instrument.allCases))
            let migrated = try SongGeneralFilter.decodeSaved(store.value(PagePreferences.songsGeneralFilter))
            #expect(migrated.shop == .availableOnly)
            #expect(store.value(PagePreferences.shopOfferFilter) == ShopOfferFilter(new: true, available: false, leavingTomorrow: false))
            #expect(defaults.object(forKey: PagePreferences.songsGeneralFilterLegacyLeavingTomorrowKey) == nil)
            #expect(defaults.object(forKey: PagePreferences.shopOfferFilterLegacyNewKey) == nil)
            store.set(PagePreferences.songsGeneralFilter, Data())
            store.set(PagePreferences.shopOfferFilter, ShopOfferFilter())
            store.primeAtLaunch(visibleInstruments: Set(Instrument.allCases))
            let reset = try SongGeneralFilter.decodeSaved(store.value(PagePreferences.songsGeneralFilter))
            #expect(reset == SongGeneralFilter())
            #expect(store.value(PagePreferences.shopOfferFilter) == ShopOfferFilter())
        }
    }

    @Test func allLegacySwitchCombinationsMigrate() throws {
        try withPreferences { _, defaults, store in
            for inShop in [false, true] {
                for leaving in [false, true] {
                    store.resetAll()
                    defaults.set(inShop, forKey: PagePreferences.songsGeneralFilterLegacyInShopKey)
                    defaults.set(leaving, forKey: PagePreferences.songsGeneralFilterLegacyLeavingTomorrowKey)
                    store.primeAtLaunch(visibleInstruments: Set(Instrument.allCases))
                    let filter = try SongGeneralFilter.decodeSaved(store.value(PagePreferences.songsGeneralFilter))
                    #expect(filter.shop == (inShop || leaving ? .availableOnly : SongShopFilter()))
                }
            }
            for new in [false, true] {
                for available in [false, true] {
                    for leaving in [false, true] {
                        store.resetAll()
                        defaults.set(new, forKey: PagePreferences.shopOfferFilterLegacyNewKey)
                        defaults.set(available, forKey: PagePreferences.shopOfferFilterLegacyAvailableKey)
                        defaults.set(leaving, forKey: PagePreferences.shopOfferFilterLegacyLeavingTomorrowKey)
                        store.primeAtLaunch(visibleInstruments: Set(Instrument.allCases))
                        let expected = new || available || leaving
                            ? ShopOfferFilter(new: new, available: available, leavingTomorrow: leaving)
                            : ShopOfferFilter()
                        #expect(store.value(PagePreferences.shopOfferFilter) == expected)
                    }
                }
            }
        }
    }

    @Test func profileAndSettingsResetsRespectPolicies() throws {
        try withPreferences { _, _, store in
            for mode in SongSortMode.allCases {
                store.set(PagePreferences.songsInstrument, .lead)
                store.set(PagePreferences.songsSort, SongsSortPreference(mode: mode, ascending: false))
                store.set(PagePreferences.songsGeneralFilter, Data([1]))
                store.set(PagePreferences.songsPlayerScoreFilter, Data([1]))
                store.resetForProfileChange()
                let expected = mode.needsScores || mode.needsChart
                    ? SongsSortPreference() : SongsSortPreference(mode: mode, ascending: false)
                #expect(store.value(PagePreferences.songsSort) == expected)
                #expect(store.value(PagePreferences.songsInstrument) == nil)
                #expect(store.value(PagePreferences.songsGeneralFilter).isEmpty)
                #expect(store.value(PagePreferences.songsPlayerScoreFilter).isEmpty)
            }
            var suggestions = SuggestionFilterSettings.defaults()
            suggestions.setInstrumentEnabled(.lead, enabled: false)
            store.set(PagePreferences.suggestionsFilter, suggestions)
            store.set(PagePreferences.shopViewMode, "list")
            store.set(PagePreferences.leaderboardsRankBy, .weighted)
            store.set(PagePreferences.scoreHistorySort, PlayerHistorySortPreference(mode: .date, ascending: true))
            store.resetForProfileChange()
            #expect(store.value(PagePreferences.suggestionsFilter) == suggestions)
            store.resetForAppSettings()
            #expect(store.value(PagePreferences.suggestionsFilter) == .defaults())
            #expect(store.value(PagePreferences.shopViewMode) == "list")
            #expect(store.value(PagePreferences.leaderboardsRankBy) == .weighted)
            #expect(store.value(PagePreferences.scoreHistorySort) == PlayerHistorySortPreference(mode: .date, ascending: true))
            store.resetAll()
            #expect(store.value(PagePreferences.shopViewMode) == "grid")
            #expect(store.value(PagePreferences.leaderboardsRankBy) == .totalscore)
            #expect(store.value(PagePreferences.scoreHistorySort) == PlayerHistorySortPreference())
            #expect(PagePreferences.all.allSatisfy { entry in
                entry.keys.all.allSatisfy { store.defaults.object(forKey: $0) == nil }
            })
        }
    }

    @Test func experimentalGateDoesNotOverwriteRequestedMetrics() throws {
        try withPreferences { _, _, store in
            store.set(PagePreferences.leaderboardsRankBy, .weighted)
            store.set(PagePreferences.rivalsRankBy, .adjusted)
            store.set(PagePreferences.bandDetailRankBy, .fcrate)
            #expect(store.value(PagePreferences.leaderboardsRankBy).coerced(experimentalRanks: false) == .totalscore)
            #expect(store.value(PagePreferences.rivalsRankBy).coerced(experimentalRanks: false) == .totalscore)
            #expect(store.value(PagePreferences.bandDetailRankBy).coerced(experimentalRanks: false) == .totalscore)
            #expect(store.value(PagePreferences.leaderboardsRankBy).coerced(experimentalRanks: true) == .weighted)
            #expect(store.value(PagePreferences.rivalsRankBy).coerced(experimentalRanks: true) == .adjusted)
            #expect(store.value(PagePreferences.bandDetailRankBy).coerced(experimentalRanks: true) == .fcrate)
        }
    }

    @Test func bandRankingsRouteWithoutMetricOpensAtSavedRankByWithoutWriting() throws {
        try withPreferences { _, _, store in
            store.set(PagePreferences.leaderboardsRankBy, .maxscore)
            #expect(BandRankingMetric.initial(route: nil, store: store) == .totalscore)
            store.set(PagePreferences.leaderboardsRankBy, .weighted)
            #expect(BandRankingMetric.initial(route: nil, store: store) == .weighted)
            #expect(BandRankingMetric.initial(route: "fcrate", store: store) == .fcrate)
            #expect(BandRankingMetric.initial(route: "bogus", store: store) == .totalscore)
            #expect(store.value(PagePreferences.leaderboardsRankBy) == .weighted)
        }
    }
}
