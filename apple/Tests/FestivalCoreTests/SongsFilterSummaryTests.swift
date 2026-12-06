import Testing
@testable import FestivalCore

@Suite struct SongsFilterSummaryTests {
    @Test func bucketSummaryIgnoresUnavailableAndSummarizesShownChoices() {
        let available = [1990, 2000, 2010, 2020]
        #expect(SongsFilterSummary.buckets(excluded: [], available: available) == "All")
        #expect(SongsFilterSummary.buckets(
            excluded: [1990], available: available
        ) == "3 of 4")
        let seven = Array(1990...2050).filter { $0 % 10 == 0 }
        #expect(SongsFilterSummary.buckets(
            excluded: [1990, 2000], available: seven
        ) == "5 of 7")
        #expect(SongsFilterSummary.buckets(
            excluded: Set(available).union([1980]), available: available
        ) == "None")
        #expect(SongsFilterSummary.buckets(excluded: [1980], available: available) == "All")
    }

    @Test func shopSummaryCoversEveryState() {
        #expect(SongsFilterSummary.shop(SongShopFilter()) == "Any")
        #expect(SongsFilterSummary.shop(.init(available: true, unavailable: false)) == "Available")
        #expect(SongsFilterSummary.shop(.init(available: false, unavailable: true)) == "Not Available")
        #expect(SongsFilterSummary.shop(.init(available: false, unavailable: false)) == "None")
    }

    @Test func doubleBassSummaryCoversEveryState() {
        #expect(SongsFilterSummary.doubleBass(.init()) == "Any")
        #expect(SongsFilterSummary.doubleBass(.init(doubleBassUnsupported: false)) == "Supported")
        #expect(SongsFilterSummary.doubleBass(.init(doubleBassSupported: false)) == "Not Supported")
        #expect(SongsFilterSummary.doubleBass(.init(
            doubleBassSupported: false, doubleBassUnsupported: false
        )) == "None")
    }

    @Test func globalSummaryUsesCaseOrderAndThresholdOffer() {
        let visible: [Instrument] = [.lead, .bass]
        let enabled = SongPlayerScoreFilter()
            .settingAll(.hasScores, visibleInstruments: Set(visible), enabled: true)
            .settingAll(.missingFCs, visibleInstruments: Set(visible), enabled: true)
            .settingAllOverThreshold(visibleInstruments: Set(visible), enabled: true)
        #expect(SongsFilterSummary.global(.init(), visible: visible, overThreshold: true) == "Off")
        #expect(SongsFilterSummary.global(
            SongPlayerScoreFilter().settingAll(
                .hasScores, visibleInstruments: Set(visible), enabled: true
            ),
            visible: visible, overThreshold: false
        ) == "Has Scores")
        #expect(SongsFilterSummary.global(
            enabled, visible: visible, overThreshold: false
        ) == "Has Scores, Missing FCs")
        #expect(SongsFilterSummary.global(
            enabled, visible: visible, overThreshold: true
        ) == "Has Scores, Missing FCs, Over CHOpt Threshold")
    }

    @Test func individualSummaryCountsOnlyVisibleCharts() {
        let lead: SongPlayerScoreFilter = SongPlayerScoreFilter()
            .setting(.hasScores, for: .lead, enabled: true)
        let three = lead
            .setting(.missingFCs, for: .bass, enabled: true)
            .settingOverThreshold(.drums, enabled: true)
            .setting(.hasFCs, for: .vocals, enabled: true)
        #expect(SongsFilterSummary.individual(.init(), visible: Instrument.allCases) == "Off")
        #expect(SongsFilterSummary.individual(lead, visible: [.lead]) == "1 chart")
        #expect(SongsFilterSummary.individual(three, visible: [.lead, .bass, .drums]) == "3 charts")
        #expect(SongsFilterSummary.individual(three, visible: [.vocals]) == "1 chart")
        #expect(SongsFilterSummary.individual(three, visible: [.proLead]) == "Off")
    }
}
