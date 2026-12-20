import Foundation

// MARK: - View-all copy

/// Canonical copy for card-footing actions that open a complete list.
public enum ViewAllCta {
    /// A complete list whose card title already names the destination.
    public static let viewAll = "View All"
    /// Song Detail score-history action.
    public static let viewAllScores = "View All Scores"
    /// Song Detail and Leaderboards leaderboard action.
    public static let viewFullLeaderboard = "View Full Leaderboard"
    /// Rivals overview action.
    public static let viewAllRivals = "View All Rivals"
    /// Profile Bands group action before its count.
    public static let viewAllBands = "View All Bands"

    /// Builds a Bands action, adding the locale-grouped count only when it is positive.
    ///
    /// - Parameter count: Band count in the previewed group.
    /// - Returns: `"View All Bands"` with an optional parenthesized count.
    public static func bands(count: Int) -> String {
        count > 0 ? "\(viewAllBands) (\(grouped(count)))" : viewAllBands
    }

    /// Builds a title-row action that names the list after its visible label.
    ///
    /// - Parameter listName: List named by the title-row action.
    /// - Returns: `"View All"` followed by the list name.
    public static func viewAll(listName: String) -> String {
        "\(viewAll) \(listName)"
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
