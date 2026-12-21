import Foundation
import FestivalCore

// MARK: - Song row

/// One flat row inside a category's material card (web `CategoryCard` `SongRow`): album art,
/// title and "artist · year" (web `SongInfo`), then the category's metadata. On a compact
/// width the metadata wraps to a right-aligned second line unless it is only an icon or
/// pill (web `twoRow` / `iconOnly`).
enum SuggestionSongRowView {

    /// Web `CategoryCard.showStars`: star-progress categories only.
    ///
    /// - Parameter categoryKey: `SuggestionCategory.key`.
    /// - Returns: Whether rows in that category show stars.
    nonisolated static func showsStars(categoryKey: String) -> Bool {
        SuggestionRowLayout.showsStars(categoryKey: categoryKey)
    }

    // MARK: Metadata by layout

    /// Web `PercentilePill` auto tier: gold italic for Top 1%, gold for Top 5%.
    ///
    /// - Parameter display: "Top N%" label.
    /// - Returns: The pill tier.
    static func tier(_ display: String) -> SongPercentileTier {
        let digits = display.filter { $0.isNumber || $0 == "." }
        guard let value = Double(digits) else { return .ordinary }
        return value <= 1 ? .topOne : value <= 5 ? .topFive : .ordinary
    }

}
