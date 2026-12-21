#if os(macOS)
import AppKit
#endif
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Policy (issue #342)

/// A song board in a split's trailing pane beside Song Detail drops the song header
/// (owner-approved `song-leaderboard-header` variant); every other place keeps it.
@Test func songBoardsDropTheSongHeaderOnlyBesideSongDetail() {
    #expect(!SongLeaderboardBoardLine.showsSongHeader(besideList: .songDetail))
    #expect(SongLeaderboardBoardLine.showsSongHeader(besideList: nil), "Pushed full width")
    for page: OnDemandSplitPolicy.ListPage in [.rivals, .compete, .leaderboards, .settings] {
        #expect(SongLeaderboardBoardLine.showsSongHeader(besideList: page), "\(page)")
    }
}

/// The board title's secondary line is the entry total, on the board line's terms.
@Test func boardTitleTotalFollowsTheServicesTotalsFlag() {
    #expect(SongLeaderboardBoardLine.totalText(totalEntries: 1234, showsTotals: true)
        == "\(1234.formatted()) entries")
    #expect(SongLeaderboardBoardLine.totalText(totalEntries: 1234, showsTotals: false) == nil)
    #expect(SongLeaderboardBoardLine.totalText(totalEntries: 7, showsTotals: nil) == nil)
    #expect(SongLeaderboardBoardLine.totalText(totalEntries: nil, showsTotals: true) == nil)
    for count in [0, -1] {
        #expect(SongLeaderboardBoardLine.totalText(totalEntries: count, showsTotals: true) == nil)
        #expect(SongLeaderboardBoardLine.text(name: "Trios", totalEntries: count, showsTotals: true) == "Trios")
    }
}

/// Only the item opened beside the list page knows that page: a page pushed inside the
/// trailing pane (a player, then their Song Detail and its board) is a page of its own.
@Test func pagesPushedInTheTrailingPaneAreNotBesideTheList() {
    let root = SplitPaneContext(paneWidth: 600, role: .trailing, besideList: .songDetail)
    let pushed = root.pushedPage
    #expect(pushed.besideList == nil)
    #expect(pushed.role == .trailing && pushed.paneWidth == 600, "Same pane otherwise")
    #expect(root != pushed, "The list page counts for equality")
    #expect(root == SplitPaneContext(paneWidth: 600, role: .trailing, besideList: .songDetail))
}

#if os(macOS)
// MARK: - Hosted renders

/// Host the solo board, optionally as the trailing root beside a list page.

/// Beside Song Detail the board is titled by its instrument and never repeats the song's
/// title or artist; pushed full width it keeps the song header (#342).
#endif
