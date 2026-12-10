import Foundation

// MARK: - Measured row fit

/// Whole-row fitting shared by first-run song demos.
public enum FirstRunDemoRowsFit {
    /// Largest complete prefix whose measured rows and local chrome fit.
    ///
    /// - Parameters:
    ///   - availableHeight: Published demo-stage height.
    ///   - rowHeights: Measured row heights in source order.
    ///   - spacing: Gap between consecutive rows.
    ///   - localChromeHeight: Caption/status height reserved outside the rows.
    /// - Returns: Count of complete rows; zero means the modal's fallback must decide.
    public static func count(
        availableHeight: Double,
        rowHeights: [Double],
        spacing: Double = 4,
        localChromeHeight: Double = 0
    ) -> Int {
        guard availableHeight > 0, !rowHeights.isEmpty else { return 0 }
        var used = max(0, localChromeHeight)
        var count = 0
        for height in rowHeights {
            let gap = count == 0 ? 0 : max(0, spacing)
            guard height.isFinite, height > 0, used + gap + height <= availableHeight + 0.000_1 else {
                break
            }
            used += gap + height
            count += 1
        }
        return count
    }
}

// MARK: - Instrument-filter fit

/// Measured branch order for the Songs and Suggestions instrument-filter lessons.
public enum FirstRunFilterDemoFit {
    /// The visible heading and row-prefix result.
    public struct Result: Equatable, Sendable {
        /// Whether the chart heading is visible.
        public let showsHeading: Bool
        /// Ordered row prefix to show.
        public let rowCount: Int

        /// Creates a solved filter fit.
        public init(showsHeading: Bool, rowCount: Int) {
            self.showsHeading = showsHeading
            self.rowCount = max(0, rowCount)
        }
    }

    /// Solves the web's branch order with measured native heights.
    ///
    /// - Parameters:
    ///   - availableHeight: Published stage height.
    ///   - hasSelection: Whether an instrument is selected.
    ///   - selectorHeight: Instrument selector height.
    ///   - headingHeight: Optional heading height.
    ///   - selectorGap: Gap after the selector.
    ///   - headingGap: Gap after the heading.
    ///   - rowHeights: Ordered row heights.
    /// - Returns: A whole-row fit; selector-only is valid.
    public static func solve(
        availableHeight: Double, hasSelection: Bool,
        selectorHeight: Double, headingHeight: Double?,
        selectorGap: Double, headingGap: Double,
        rowHeights: [Double]
    ) -> Result {
        guard hasSelection, availableHeight > 0 else { return .init(showsHeading: false, rowCount: 0) }
        let fixed = max(0, selectorHeight) + max(0, selectorGap)
        guard let first = rowHeights.first, fixed + first <= availableHeight + 0.000_1 else {
            return .init(showsHeading: false, rowCount: 0)
        }
        let heading = max(0, headingHeight ?? 0)
        let headedFixed = fixed + heading + max(0, headingGap)
        if headedFixed + first <= availableHeight + 0.000_1 {
            return .init(
                showsHeading: true,
                rowCount: prefixCount(rowHeights, available: availableHeight - headedFixed)
            )
        }
        return .init(
            showsHeading: false,
            rowCount: prefixCount(rowHeights, available: availableHeight - fixed)
        )
    }

    private static func prefixCount(_ heights: [Double], available: Double) -> Int {
        var used = 0.0
        var count = 0
        for height in heights {
            guard height.isFinite, height > 0, used + height <= available + 0.000_1 else { break }
            used += height
            count += 1
        }
        return count
    }
}
