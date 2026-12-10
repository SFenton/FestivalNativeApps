import Foundation
import Testing
@testable import FestivalCore

@Suite("First-run sort demo policy")
struct FirstRunDemoSortTests {
    @Test func playerHistoryConfigurationMatchesTheProductionDefaults() {
        let configuration = FirstRunSortDemoConfiguration.playerHistory
        #expect(configuration.modes.map(\.label) == ["Date", "Score", "Accuracy", "Season"])
        #expect(configuration.initialModeID == PlayerScoreHistorySort.defaultMode.rawValue)
        #expect(configuration.initialAscending == PlayerScoreHistorySort.defaultAscending)
        #expect(configuration.modeHint == "Choose which property to sort your score history by.")
        #expect(configuration.ascendingDetail == "Ascending (oldest first, low–high)")
        #expect(configuration.descendingDetail == "Descending (newest first, high–low)")
    }

    @Test func visibleModeWindowContainsTheSelectionWithoutReordering() {
        let configuration = FirstRunSortDemoConfiguration.playerHistory
        func labels(_ selected: String, _ count: Int) -> [String] {
            configuration.visibleModes(selectedID: selected, count: count).map(\.label)
        }
        #expect(labels("score", 1) == ["Score"])
        #expect(labels("score", 2) == ["Date", "Score"])
        #expect(labels("score", 3) == ["Date", "Score", "Accuracy"])
        #expect(labels("season", 2) == ["Accuracy", "Season"])
        #expect(labels("season", 3) == ["Score", "Accuracy", "Season"])
    }

    @Test func fitRungsAreMonotonicAndKeepDirectionUntilTheFloor() {
        let rungs = FirstRunSortDemoConfiguration.playerHistory.rungs
        #expect(rungs.map(\.id) == ["R1", "R2", "R3", "R4", "R5", "R6"])
        #expect(rungs.map(\.modeCount) == [4, 4, 3, 2, 1, 1])
        #expect(rungs.prefix(5).allSatisfy { $0.showsDirection })
        #expect(!rungs[5].showsDirection)
        #expect(rungs[0].showsHint)
        #expect(rungs.dropFirst().allSatisfy { !$0.showsHint })
    }

    @Test func pressGateCommitsAtTwelvePointsAndRejectsFartherMovement() {
        #expect(FirstRunDemoPress.commits(horizontal: 12, vertical: 0))
        #expect(FirstRunDemoPress.commits(horizontal: 9, vertical: 7))
        #expect(!FirstRunDemoPress.commits(horizontal: 12, vertical: 1))
        #expect(!FirstRunDemoPress.commits(horizontal: 20, vertical: 0))
    }

    @Test func playerHistoryMotionUsesTheWebGroupAndTextDelays() {
        #expect(FirstRunMotion.secondGroupSeconds == 0.3)
        let delays = FirstRunMotion.textDelays(slideId: "playerhistory-sort")
        #expect(abs(delays.title - 0.375) < 0.0001)
        #expect(abs(delays.description - 0.5) < 0.0001)
    }
}
