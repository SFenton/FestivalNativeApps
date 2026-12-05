import Foundation

/// One card's frame and the first row's portion of its top-light rim.
struct UKBoardMaterialColumn: Equatable, Sendable {
    let frame: CGRect
    let firstRowHeight: CGFloat
}

/// Pure column-card frame and accessibility policy for compositional board rows.
enum UKBoardMaterialPolicy {
    /// The first and last row in each populated column.
    ///
    /// - Parameters:
    ///   - rowCount: Number of row-major items.
    ///   - columns: Number of columns.
    /// - Returns: Inclusive row-index pairs in column order.
    static func columns(rowCount: Int, columns: Int) -> [(first: Int, last: Int)] {
        let columns = max(1, columns)
        return (0..<min(columns, rowCount)).map { column in
            var last = column
            while last + columns < rowCount { last += columns }
            return (column, last)
        }
    }

    /// Derives each material frame from the corresponding column's item attributes.
    ///
    /// - Parameters:
    ///   - rowFrames: Final or estimated frames in row-major display order.
    ///   - columnCount: Number of columns.
    ///   - separateCards: Whether row surfaces must be left untouched.
    /// - Returns: One frame per populated column.
    static func materialColumns(
        rowFrames: [CGRect], columnCount: Int, separateCards: Bool
    ) -> [UKBoardMaterialColumn] {
        guard !separateCards else { return [] }
        return columns(rowCount: rowFrames.count, columns: columnCount).map { range in
            UKBoardMaterialColumn(
                frame: rowFrames[range.first].union(rowFrames[range.last]),
                firstRowHeight: rowFrames[range.first].height
            )
        }
    }

    /// Whether a card uses the opaque accessibility fallback.
    ///
    /// System Increase Contrast is deliberately not an input: it keeps the material and
    /// strengthens its tint (``UKCardView/tint(increasedContrast:)``), as SwiftUI's
    /// `FestivalCardModifier` does.
    ///
    /// - Parameters:
    ///   - systemReduceTransparency: System Reduce Transparency.
    ///   - lessTransparency: The app's Reduce Transparency setting.
    ///   - moreContrast: The app's Increase Contrast setting.
    /// - Returns: Whether translucent material is replaced by the solid card.
    static func cardIsOpaque(
        systemReduceTransparency: Bool, lessTransparency: Bool, moreContrast: Bool
    ) -> Bool {
        systemReduceTransparency || lessTransparency || moreContrast
    }
}
