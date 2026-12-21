import CoreGraphics
import Foundation
import FestivalCore
import FestivalDesign

// MARK: - Entrance order

/// Reading-order stagger positions for Compete's dual-source panes (web
/// `useStagger().next()`, load-transition R5): the Leaderboards header, the leaderboard
/// cards on screen, then the Rivals header and its cards. Leaderboard cards off screen
/// to the right only show after a swipe, which rushes the page's pending fades, so they
/// don't hold back the Rivals pane.
enum CompeteDualSourceEntrance {
    /// Narrowest Compete carousel card, in points.
    static let minimumCardWidth: CGFloat = 300
    /// The Leaderboards pane header.
    static let leaderboardsHeader = 0
    /// The first leaderboard card (or the pane's no-instruments message).
    static let firstLeaderboardCard = 1

    /// The Rivals pane header's stagger position.
    ///
    /// - Parameters:
    ///   - cardCount: Leaderboard cards (one per ranking scope).
    ///   - leaderboardColumns: Cards the Leaderboards carousel shows side by side
    ///     (``CarouselPaging/columns(width:minimumCardWidth:)``).
    /// - Returns: The position after the leaderboard cards on screen (or the pane's
    ///   message when there are no instruments).
    static func rivalsHeader(cardCount: Int, leaderboardColumns: Int) -> Int {
        firstLeaderboardCard + max(1, min(cardCount, leaderboardColumns))
    }

    /// Leaderboard cards the top carousel shows side by side: both carousels span the
    /// dual-source regions' width.
    ///
    /// - Parameter regionWidth: ``EnvironmentValues/dualSourceRegionWidth``, or nil
    ///   before the layout measured itself.
    /// - Returns: ``CarouselPaging/columns(width:minimumCardWidth:)`` at that width; the
    ///   most a carousel shows (``CarouselPaging/maximumColumns``) when the width is
    ///   unknown, so an unmeasured Rivals header never shares an entrance with a card.
    static func leaderboardColumns(regionWidth: CGFloat?) -> Int {
        guard let regionWidth else { return CarouselPaging.maximumColumns }
        return CarouselPaging.columns(width: regionWidth.rounded(), minimumCardWidth: minimumCardWidth)
    }
}
