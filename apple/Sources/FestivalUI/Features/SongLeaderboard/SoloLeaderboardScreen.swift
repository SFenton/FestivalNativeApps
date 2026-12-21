import CoreGraphics
import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Solo leaderboard

/// Loads one 25-row page and owns the native, one-based pagination controls.
enum SoloLeaderboardScreen {

    /// The group card's inset above its first row and below its last (rows inside it
    /// abut); the pinned chrome still rests ``rowGap`` below the card.
    nonisolated private static let rowInset: CGFloat = 4
    /// Space between two rows, also kept above the pinned chrome (issue #293).
    nonisolated private static let rowGap: CGFloat = rowInset * 2
    /// Space between the bar and the song header row.
    nonisolated private static let headerTopInset: CGFloat = 20
    /// Scroll anchors of the song header and of the result area that replaces the rows
    /// while a page loads or after it failed.
    nonisolated private static let headerAnchor = "fst.song-leaderboard.header-anchor"
    nonisolated private static let resultAnchor = "fst.song-leaderboard.result-anchor"

    /// Coordinate space shared by the rows' fade mask and the pinned chrome.
    nonisolated private static let pageSpace = "fst.song-leaderboard.page"

    enum LoadState {
        case loading
        case loaded(LeaderboardPayload)
        case failed(ServiceIssue)

        /// Whether the page is still loading (drives ``FestivalReloadGate``).
        var isLoading: Bool {
            if case .loading = self { return true }
            return false
        }
    }

}
