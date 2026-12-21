import FestivalDesign
import CoreGraphics

// MARK: - Section card metrics

/// The group card's metrics, non-generic so the UIKit port's `UKGroupSectionView` reads
/// the same numbers as ``FestivalGlassSection``.
enum FestivalGroupCardMetrics {
    /// The card's corner radius.
    static let cornerRadius: CGFloat = 22
    /// Margin between the card's edge and its in-card action on every side.
    static var actionInset: CGFloat { cornerRadius - 12 }
}

// MARK: - Stacked-row hairline

/// The iOS 17 / macOS 14 flush-row separator: a hairline in a one-point band above the row,
/// inset like the iOS 18 separator (issue #381, surface-materials R8).
enum FestivalLeadingHairline {
    /// The hairline's thickness, the same as the enumerated separator.
    static var height: CGFloat { 1 }

}

// MARK: - Group card segments

/// Where one row of a full board sits in the board's group card (owner-approved
/// variant, issue #543; leaderboard-row R10, surface-materials R8).
///
/// A full board (song, song band, Full Rankings and Band Rankings) shows each page's
/// rows in one ``FestivalGlassSection`` card, like the previews and Rivals. Its rows
/// stay separate lazy list rows (virtualization, row identities for the selected-row
/// reveal, row-major wide-columns pairs), so each row draws its own **segment** of the
/// card instead: the first row carries the card's top corners, the last its bottom
/// corners, and every row below the first a hairline above it. In wide-columns pairs
/// each column is one card.
struct FestivalGroupSegment: Equatable, Sendable {
    /// The row is in the card's first row (its top corners and rim).
    var isFirst: Bool
    /// The row is in the card's last row (its bottom corners).
    var isLast: Bool
    /// The row shares a wide-columns pair and stretches to the pair's height, so the
    /// column's card has no gap below a shorter cell.
    var fillsPair = false

    /// The segment of the item at `index` in a board of `count` items laid out row-major
    /// in `columns` columns, one card per column.
    ///
    /// - Parameters:
    ///   - index: The item's position on the page.
    ///   - count: Items on the page.
    ///   - columns: Columns across the page (1 outside wide landscape).
    /// - Returns: The item's segment.
    static func position(index: Int, count: Int, columns: Int) -> FestivalGroupSegment {
        let columns = max(1, columns)
        return FestivalGroupSegment(
            isFirst: index < columns, isLast: index + columns >= count, fillsPair: columns > 1
        )
    }

    /// The segment's corner radii: the group card's on its open card ends only.
    ///
    /// - Parameter radius: The group card's corner radius.
    /// - Returns: Top corners for the first row, bottom corners for the last.
    func cornerRadii(_ radius: CGFloat) -> (topLeading: CGFloat, bottomLeading: CGFloat, bottomTrailing: CGFloat, topTrailing: CGFloat) {
        (
            topLeading: isFirst ? radius : 0, bottomLeading: isLast ? radius : 0,
            bottomTrailing: isLast ? radius : 0, topTrailing: isFirst ? radius : 0
        )
    }
}

// MARK: - Row style

/// How a ``FestivalGlassSection`` lays out its rows.
public enum FestivalGroupRows: Equatable, Sendable {
    /// Settings-style controls: each child padded to a 44 pt (Mac 28 pt) row, hairlines
    /// inset 16 pt.
    case padded
    /// Repeated entries that bring their own padding and minimum height (leaderboard,
    /// score-history and rival rows): no extra padding, hairlines inset to the rows'
    /// text, and rows told they are grouped.
    ///
    /// - Parameter separatorInset: Leading hairline inset, matching the rows' own
    ///   horizontal padding.
    case flush(separatorInset: CGFloat = 12)

    /// The leading inset of the hairline between two rows.
    var separatorInset: CGFloat {
        switch self {
        case .padded: 16
        case .flush(let inset): inset
        }
    }
}
