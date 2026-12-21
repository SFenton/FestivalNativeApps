#if os(macOS)
import AppKit
import Testing
@testable import FestivalCore
@testable import FestivalUI

/// The shared rank copy remains native on both Apple renderers.
@MainActor
struct PlayerRowEntranceAccessibilityTests {
    @Test func spokenRankNamesOnlyThePlayersOwnRow() {
        #expect(SongLeaderboardEntryRow.spokenRank(3, isPlayer: true) == "Your rank, 3rd")
        #expect(SongLeaderboardEntryRow.spokenRank(1_234, isPlayer: true) == "Your rank, \(RankingFormatting.ordinal(1_234))")
        #expect(SongLeaderboardEntryRow.spokenRank(3, isPlayer: false) == "#3")
        #expect(SongLeaderboardEntryRow.spokenRank(1_234, isPlayer: false) == "#\(1_234.formatted())")
    }
}
#endif
