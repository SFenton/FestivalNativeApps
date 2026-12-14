import Foundation

// MARK: - Songs header subtitle

/// Formats the Songs page header subtitle showing total and filtered song counts.
public enum SongsHeaderSubtitle {
    /// Formats the Songs page header subtitle.
    ///
    /// Shows `"{n} Songs"` when all available songs are shown, or
    /// `"{m} Filtered Songs · {n} Total Songs"` when search or filters narrow
    /// the visible count below the total catalogue size.
    ///
    /// - Parameters:
    ///   - filteredCount: Visible songs after active search and filters (`m`).
    ///   - totalCount: Total songs available in Festival (`n`).
    ///   - locale: Locale used for integer grouping.
    /// - Returns: The formatted header subtitle.
    public static func format(
        filteredCount: Int,
        totalCount: Int,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let total = max(0, totalCount)
        let filtered = max(0, filteredCount)
        let style = IntegerFormatStyle<Int>.number.grouping(.automatic).locale(locale)
        let totalText = total.formatted(style)
        if filtered == total {
            return "\(totalText) \(total == 1 ? "Song" : "Songs")"
        }
        let filteredText = filtered.formatted(style)
        let filteredLabel = filtered == 1 ? "Filtered Song" : "Filtered Songs"
        let totalLabel = total == 1 ? "Total Song" : "Total Songs"
        return "\(filteredText) \(filteredLabel) · \(totalText) \(totalLabel)"
    }
}
