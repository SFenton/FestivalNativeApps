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
        #expect(ViewAllCta.viewAllBands == "View All Bands")
    }

    @Test func bandLabelsIncludeOnlyPositiveCounts() {
        #expect(ViewAllCta.bands(count: 12) == "View All Bands (12)")
        #expect(ViewAllCta.bands(count: 0) == "View All Bands")
        #expect(ViewAllCta.viewAll(listName: "Rivalry") == "View All Rivalry")
    }

    @Test func accessibleNameKeepsTheVisibleLabelFirst() {
        #expect(ViewAllCta.name(label: ViewAllCta.viewFullLeaderboard, card: "Lead")
            == "View Full Leaderboard, Lead")
        #expect(ViewAllCta.name(label: ViewAllCta.viewFullLeaderboard, card: "Duos")
            == "View Full Leaderboard, Duos")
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
