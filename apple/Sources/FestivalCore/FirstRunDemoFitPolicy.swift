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

// MARK: - Leaderboards fit

/// Whole-row fitting for the Leaderboards overview guide.
public enum FirstRunRankingsFit {
    /// A complete overview composition that fits in the published demo stage.
    public struct Result: Equatable, Sendable {
        /// Whether the Lead header is part of the composition.
        public let showsHeader: Bool
        /// Number of complete ranking rows.
        public let rowCount: Int
        /// Pixel-aligned height of the fitted composition.
        public let requiredHeight: Double

        /// Creates a solved overview fit.
        public init(showsHeader: Bool, rowCount: Int, requiredHeight: Double) {
            self.showsHeader = showsHeader
            self.rowCount = max(0, rowCount)
            self.requiredHeight = max(0, requiredHeight)
        }
    }

    /// Solves the largest complete heading-and-row group, then the whole-row fallback.
    ///
    /// - Parameters:
    ///   - availableHeight: Published stage height.
    ///   - headerHeight: Measured instrument header height.
    ///   - headerGap: Gap from the header to the grouped card.
    ///   - rowHeights: Measured ranking-row heights in source order.
    ///   - separatorHeight: Height of each hairline between grouped rows.
    ///   - displayScale: Display scale used for deterministic pixel rounding.
    /// - Returns: A whole fit, or a zero-row result for modal body overflow.
    public static func solve(
        availableHeight: Double,
        headerHeight: Double,
        headerGap: Double = 6,
        rowHeights: [Double],
        separatorHeight: Double = 1,
        displayScale: Double = 1
    ) -> Result {
        let capacity = FirstRunFitPixel.floor(availableHeight, scale: displayScale)
        guard capacity > 0, !rowHeights.isEmpty else {
            return Result(showsHeader: false, rowCount: 0, requiredHeight: 0)
        }

        let header = FirstRunFitPixel.ceil(headerHeight, scale: displayScale)
        let gap = FirstRunFitPixel.ceil(headerGap, scale: displayScale)
        let separator = FirstRunFitPixel.ceil(separatorHeight, scale: displayScale)
        let rows = rowHeights.map { FirstRunFitPixel.ceil($0, scale: displayScale) }
        let fullFixed = header + gap
        let count = firstRunPrefixCount(rows, available: capacity - fullFixed, spacing: separator)
        if count > 0 {
            let required = fullFixed
                + rows.prefix(count).reduce(0, +)
                + Double(max(0, count - 1)) * separator
            return Result(showsHeader: true, rowCount: count, requiredHeight: required)
        }

        let compact = rows[0]
        if compact <= capacity + 0.000_1 {
            return Result(showsHeader: false, rowCount: 1, requiredHeight: compact)
        }
        return Result(showsHeader: false, rowCount: 0, requiredHeight: compact)
    }
}

/// Player-centred whole-row fitting for the "Your Rank" guide.
public enum FirstRunRankWindow {
    /// A solved set of rows around the player.
    public struct Result: Equatable, Sendable {
        /// Number of rows above the player.
        public let above: Int
        /// Number of rows below the player.
        public let below: Int
        /// Pixel-aligned height of the complete row-and-action group.
        public let requiredHeight: Double

        /// Number of visible rows, including the player.
        public var count: Int { above + 1 + below }
    }

    /// Fits a symmetric player-centred window, placing the odd extra row above.
    ///
    /// - Parameters:
    ///   - stageHeight: Published stage height.
    ///   - rowHeights: Measured rows in rank order, containing the player at the centre.
    ///   - hairline: Height of each separator between rows.
    ///   - actionBlock: Total CTA height including its in-card inset.
    ///   - playerIndex: Index of the player's row; the middle row by default.
    ///   - displayScale: Display scale used for deterministic pixel rounding.
    /// - Returns: Largest complete centred window, or nil when even the player and CTA do not fit.
    public static func fit(
        stageHeight: Double,
        rowHeights: [Double],
        hairline: Double,
        actionBlock: Double,
        playerIndex: Int? = nil,
        displayScale: Double = 1
    ) -> Result? {
        let capacity = FirstRunFitPixel.floor(stageHeight, scale: displayScale)
        let player = playerIndex ?? rowHeights.count / 2
        guard capacity > 0, rowHeights.indices.contains(player),
              FirstRunFitPixel.isValid(hairline), FirstRunFitPixel.isValid(actionBlock) else {
            return nil
        }
        let rows = rowHeights.map { FirstRunFitPixel.ceil($0, scale: displayScale) }
        guard rows[player] > 0 else { return nil }
        let separator = FirstRunFitPixel.ceil(hairline, scale: displayScale)
        let action = FirstRunFitPixel.ceil(actionBlock, scale: displayScale)

        for count in stride(from: rows.count, through: 1, by: -1) {
            let above = min(count / 2, player)
            let below = min(count - 1 - above, rows.count - player - 1)
            guard above + 1 + below == count else { continue }
            let start = player - above
            let end = player + below
            let rowTotal = rows[start...end].reduce(0, +)
            let required = rowTotal + Double(count - 1) * separator + action
            if required <= capacity + 0.000_1 {
                return Result(above: above, below: below, requiredHeight: required)
            }
        }
        return nil
    }
}

/// Measured fit tiers for the interactive experimental-rankings guide.
public enum FirstRunRankByFit {
    /// A whole heading-and-row composition.
    public struct Result: Equatable, Sendable {
        /// Whether the helper text is visible.
        public let showsHint: Bool
        /// Number of complete metric rows.
        public let rowCount: Int
        /// Pixel-aligned block height.
        public let requiredHeight: Double
        /// Clearance-limited rise distance during entrance.
        public let travel: Double

        /// The complete four-row tier, including the helper text.
        public var isFull: Bool { showsHint && rowCount == 4 }

        /// Creates a solved Rank By fit.
        public init(
            showsHint: Bool, rowCount: Int, requiredHeight: Double, travel: Double
        ) {
            self.showsHint = showsHint
            self.rowCount = max(0, rowCount)
            self.requiredHeight = max(0, requiredHeight)
            self.travel = min(FirstRunMotion.entranceRise, max(0, travel))
        }
    }

    /// Fits the hint tier, then the largest heading-and-row prefix without the hint.
    ///
    /// - Parameters:
    ///   - availableHeight: Published stage height.
    ///   - headingHeight: Measured "Rank By" heading.
    ///   - hintHeight: Measured "Choose how players are ranked." helper text.
    ///   - rowHeights: Measured experimental metric rows in menu order.
    ///   - headingHintGap: Gap between heading and hint.
    ///   - rowsGap: Gap from the heading block to the first row.
    ///   - displayScale: Display scale used for deterministic pixel rounding.
    /// - Returns: The largest complete tier, including its permitted entrance travel.
    public static func solve(
        availableHeight: Double,
        headingHeight: Double,
        hintHeight: Double,
        rowHeights: [Double],
        headingHintGap: Double = 2,
        rowsGap: Double = 8,
        displayScale: Double = 1
    ) -> Result {
        let capacity = FirstRunFitPixel.floor(availableHeight, scale: displayScale)
        let heading = FirstRunFitPixel.ceil(headingHeight, scale: displayScale)
        let hint = FirstRunFitPixel.ceil(hintHeight, scale: displayScale)
        let hintGap = FirstRunFitPixel.ceil(headingHintGap, scale: displayScale)
        let rowGap = FirstRunFitPixel.ceil(rowsGap, scale: displayScale)
        let rows = rowHeights.map { FirstRunFitPixel.ceil($0, scale: displayScale) }
        guard capacity > 0, !rows.isEmpty else {
            return Result(showsHint: false, rowCount: 0, requiredHeight: 0, travel: 0)
        }

        let rowTotal = rows.prefix(4).reduce(0, +)
        let fullHeight = heading + hintGap + hint + rowGap + rowTotal
        if rows.count >= 4, fullHeight <= capacity + 0.000_1 {
            return makeResult(
                capacity: capacity, showsHint: true, rowCount: 4, requiredHeight: fullHeight,
                displayScale: displayScale
            )
        }

        let count = firstRunPrefixCount(
            rows, available: capacity - heading - rowGap, spacing: 0
        )
        let required = count > 0
            ? heading + rowGap + rows.prefix(count).reduce(0, +)
            : heading + rowGap + rows[0]
        return makeResult(
            capacity: capacity, showsHint: false, rowCount: count, requiredHeight: required,
            displayScale: displayScale
        )
    }

    private static func makeResult(
        capacity: Double, showsHint: Bool, rowCount: Int, requiredHeight: Double,
        displayScale: Double
    ) -> Result {
        let clearance = max(0, (capacity - requiredHeight) / 2)
        let travel = min(
            FirstRunMotion.entranceRise,
            FirstRunFitPixel.floor(clearance, scale: displayScale)
        )
        return Result(
            showsHint: showsHint, rowCount: rowCount,
            requiredHeight: requiredHeight, travel: max(0, travel)
        )
    }
}

private func firstRunPrefixCount(_ heights: [Double], available: Double, spacing: Double) -> Int {
    var used = 0.0
    var count = 0
    for height in heights {
        let gap = count == 0 ? 0 : max(0, spacing)
        guard height.isFinite, height > 0,
              used + gap + height <= available + 0.000_1 else { break }
        used += gap + height
        count += 1
    }
    return count
}

private enum FirstRunFitPixel {
    static func ceil(_ value: Double, scale: Double) -> Double {
        guard value.isFinite else { return 0 }
        let pixels = max(1, scale)
        return Foundation.ceil(max(0, value) * pixels) / pixels
    }

    static func floor(_ value: Double, scale: Double) -> Double {
        guard value.isFinite else { return 0 }
        let pixels = max(1, scale)
        return Foundation.floor(max(0, value) * pixels) / pixels
    }

    static func isValid(_ value: Double) -> Bool {
        value.isFinite && value >= 0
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
