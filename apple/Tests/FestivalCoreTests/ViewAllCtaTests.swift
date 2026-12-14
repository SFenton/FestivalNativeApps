import Foundation
import Testing
@testable import FestivalCore

// MARK: - Shared copy

struct ViewAllCtaTests {
    @Test func canonicalViewAllLabelsUseTitleCase() {
        #expect(ViewAllCta.viewAll == "View All")
        #expect(ViewAllCta.viewAllScores == "View All Scores")
        #expect(ViewAllCta.viewFullLeaderboard == "View Full Leaderboard")
        #expect(ViewAllCta.viewAllRivals == "View All Rivals")
        #expect(ViewAllCta.viewAllRankings == "View All Rankings")
        #expect(ViewAllCta.viewAllBandRankings == "View All Band Rankings")
        #expect(ViewAllCta.viewAllBands == "View All Bands")
    }

    @Test func rankingLabelsIncludeOnlyPositiveCounts() {
        let count = 868_901.formatted(.number.grouping(.automatic))
        #expect(ViewAllCta.rankings(count: 868_901) == "View All Rankings (\(count))")
        #expect(ViewAllCta.rankings(count: 0) == "View All Rankings")
        #expect(ViewAllCta.bandRankings(count: 72_450) == "View All Band Rankings (\(72_450.formatted(.number.grouping(.automatic))))")
        #expect(ViewAllCta.bandRankings(count: 0) == "View All Band Rankings")
        #expect(ViewAllCta.bands(count: 12) == "View All Bands (12)")
        #expect(ViewAllCta.bands(count: 0) == "View All Bands")
        #expect(ViewAllCta.viewAll(listName: "Rivalry") == "View All Rivalry")
    }

    @Test func accessibleNameKeepsTheVisibleLabelFirst() {
        #expect(ViewAllCta.name(label: ViewAllCta.viewFullLeaderboard, card: "Lead")
            == "View Full Leaderboard, Lead")
    }

    @Test func controlNamesAreModuleCycleFreeLiterals() {
        #expect(FestivalControlNames.select == "Select")
        #expect(FestivalControlNames.switchProfile == "Switch")
        #expect(FestivalControlNames.sort == "Sort")
        #expect(FestivalControlNames.filter == "Filter")
        #expect(FestivalControlNames.paths == "Paths")
        #expect(FestivalControlNames.rankBy == "Rank By")
    }
}
