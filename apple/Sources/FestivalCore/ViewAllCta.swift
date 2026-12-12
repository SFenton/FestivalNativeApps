import Foundation

// MARK: - View-all copy

/// Canonical copy for card-footing actions that open a complete list.
public enum ViewAllCta {
    /// Song Detail score-history action.
    public static let viewAllScores = "View All Scores"
    /// Song Detail leaderboard action.
    public static let viewFullLeaderboard = "View Full Leaderboard"
    /// Leaderboards player-ranking action.
    public static let viewAllRankings = "View All Rankings"
    /// Leaderboards band-ranking action.
    public static let viewAllBandRankings = "View All Band Rankings"

    /// Builds a rankings action, adding the locale-grouped count only when it is positive.
    ///
    /// - Parameter count: Ranked account count.
    /// - Returns: `"View All Rankings"` with an optional parenthesized count.
    public static func rankings(count: Int) -> String {
        count > 0 ? "\(viewAllRankings) (\(grouped(count)))" : viewAllRankings
    }

    /// Builds a band-rankings action, adding the locale-grouped count only when it is positive.
    ///
    /// - Parameter count: Ranked band count.
    /// - Returns: `"View All Band Rankings"` with an optional parenthesized count.
    public static func bandRankings(count: Int) -> String {
        count > 0 ? "\(viewAllBandRankings) (\(grouped(count)))" : viewAllBandRankings
    }

    /// Builds an accessible name whose visible label remains the spoken prefix.
    ///
    /// - Parameters:
    ///   - label: Visible action label.
    ///   - card: Name of the card that contains the action.
    /// - Returns: A comma-separated label and card name.
    public static func name(label: String, card: String) -> String {
        "\(label), \(card)"
    }

    private static func grouped(_ count: Int) -> String {
        count.formatted(.number.grouping(.automatic))
    }
}
