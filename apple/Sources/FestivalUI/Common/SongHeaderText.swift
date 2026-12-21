import CoreGraphics
import FestivalCore

// MARK: - Scrolled-away policy

/// When a board's ``SongHeaderRow`` has scrolled under the navigation bar, read from
/// the board's scroll offset rather than from the header itself: a `List` (the Song
/// Leaderboard) recycles the header's row as it leaves the screen, so a geometry
/// observer on the header stopped reporting before the header passed the bar, and the
/// pinned bar title never appeared (issue #315).
enum SongHeaderScrollAway {
    /// The coordinate space of a song page's scroll content
    /// (``SwiftUI/View/songHeaderContentSpace()``).
    static let contentSpace = "fst.song-header.content"

    /// Whether the header has scrolled away: the content has scrolled at least as far
    /// as the header's bottom edge, so that edge sits at or above the bar's lower edge
    /// (Song Details passes its hero title's bottom edge instead).
    ///
    /// - Parameters:
    ///   - offset: Distance scrolled from the resting top
    ///     (``PlatformScrollObserver/Reading/offset``).
    ///   - headerBottom: The header's bottom edge in the scroll content (space above it
    ///     plus its height); 0 or less before it has been measured.
    /// - Returns: True when the bar should show the song title.
    static func isHidden(offset: CGFloat, headerBottom: CGFloat) -> Bool {
        headerBottom > 0 && offset.isFinite && offset >= headerBottom
    }
}
