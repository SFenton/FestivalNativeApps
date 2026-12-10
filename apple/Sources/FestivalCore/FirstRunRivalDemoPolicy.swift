import Foundation

// MARK: - Rivals overview fit

/// Measured fit for the first-run Rivals overview's canonical Above/Below groups.
public enum FirstRunRivalGroupsFit {
    /// The whole-row composition that fits a first-run stage.
    public enum Layout: Equatable, Sendable {
        case sections(above: Int, below: Int)
        case compact
    }

    /// One maximal fit decision; `fits` is false when the modal must own overflow.
    public struct Solution: Equatable, Sendable {
        public let layout: Layout
        public let height: Double
        public let fits: Bool

        public init(layout: Layout, height: Double, fits: Bool) {
            self.layout = layout
            self.height = height
            self.fits = fits
        }
    }

    /// The height of one titled group card.
    ///
    /// - Parameters:
    ///   - header: Measured section-header height.
    ///   - rows: Complete rows in the card.
    ///   - row: Measured padded row height.
    ///   - hairline: Measured separator height.
    ///   - headerGap: Gap from header to card.
    /// - Returns: Total group height in points.
    public static func cardHeight(
        header: Double, rows: Int, row: Double, hairline: Double, headerGap: Double = 8
    ) -> Double {
        guard rows > 0 else { return 0 }
        return header + headerGap + Double(rows) * row
            + Double(max(0, rows - 1)) * hairline
    }

    /// Solves the largest whole-row Above/Below composition before compact and overflow.
    ///
    /// - Parameters:
    ///   - availableHeight: Stage height in points.
    ///   - rowHeight: Height of the tallest canonical padded row.
    ///   - headerHeight: Height of the tallest canonical section header.
    ///   - hairline: Separator height.
    ///   - groupGap: Gap between the two groups.
    ///   - pool: Maximum rows available per direction.
    /// - Returns: Maximal whole-row solution.
    public static func solve(
        availableHeight: Double, rowHeight: Double, headerHeight: Double,
        hairline: Double = 1, groupGap: Double = 8, pool: Int = 6
    ) -> Solution {
        let cap = max(0, pool)
        let maximumRows = cap * 2
        if maximumRows >= 2 {
            for count in stride(from: maximumRows, through: 2, by: -1) {
                let above = min((count + 1) / 2, cap)
                let below = min(count - above, cap)
                guard below > 0 else { continue }
                let height = cardHeight(
                    header: headerHeight, rows: above, row: rowHeight, hairline: hairline
                ) + groupGap + cardHeight(
                    header: headerHeight, rows: below, row: rowHeight, hairline: hairline
                )
                if height <= availableHeight {
                    return .init(layout: .sections(above: above, below: below), height: height, fits: true)
                }
            }
        }
        let compact = cardHeight(
            header: headerHeight, rows: 1, row: rowHeight, hairline: hairline
        )
        return .init(layout: .compact, height: compact, fits: compact <= availableHeight)
    }
}

// MARK: - Rivals instruments fit

/// Measured whole-section fit for the first-run per-instrument Rivals lesson.
public enum FirstRunRivalsInstrumentsLayout {
    /// Number of complete rival rows in each visible instrument section.
    public enum Mode: Equatable, Sendable {
        case single
        case double
    }

    /// The selected mode and visible source-order section count.
    public struct Solution: Equatable, Sendable {
        public let mode: Mode
        public let sections: Int
        public let height: Double
        public let fits: Bool

        public init(mode: Mode, sections: Int, height: Double, fits: Bool) {
            self.mode = mode
            self.sections = sections
            self.height = height
            self.fits = fits
        }
    }

    public static let sectionGap: Double = 10
    public static let headerToCard: Double = 8

    /// One instrument header and card containing complete rows.
    ///
    /// - Parameters:
    ///   - rows: Rows in the card.
    ///   - header: Measured header height.
    ///   - row: Measured padded row height.
    ///   - hairline: Separator height.
    /// - Returns: One complete section's height.
    public static func sectionHeight(
        rows: Int, header: Double, row: Double, hairline: Double
    ) -> Double {
        guard rows > 0 else { return 0 }
        return header + headerToCard + Double(rows) * row
            + Double(max(0, rows - 1)) * hairline
    }

    /// Solves whole sections, preferring two rows before adding source-order sections.
    ///
    /// - Parameters:
    ///   - stageHeight: Available stage height.
    ///   - header: Measured instrument-header height.
    ///   - row: Tallest canonical padded row.
    ///   - hairline: Separator height.
    ///   - instruments: Number of source-order instruments.
    /// - Returns: The maximal native composition, or single-row overflow.
    public static func solve(
        stageHeight: Double, header: Double, row: Double, hairline: Double = 1,
        instruments: Int = 3
    ) -> Solution {
        let cap = max(0, min(instruments, 3))
        let single = sectionHeight(rows: 1, header: header, row: row, hairline: hairline)
        let double = sectionHeight(rows: 2, header: header, row: row, hairline: hairline)
        if stageHeight >= double, cap > 0 {
            let count = min(cap, Int(floor((stageHeight + sectionGap) / (double + sectionGap))))
            let sections = max(1, count)
            return .init(
                mode: .double, sections: sections,
                height: Double(sections) * double + Double(max(0, sections - 1)) * sectionGap,
                fits: true
            )
        }
        return .init(mode: .single, sections: 1, height: single, fits: stageHeight >= single)
    }
}

// MARK: - Rivals detail fit

/// Measured whole-row fit for one canonical Head-to-Head category card.
public enum FirstRunRivalsDetailFit {
    /// Total height of a category header and grouped rows.
    ///
    /// - Parameters:
    ///   - rows: Complete rows to show.
    ///   - header: Measured section-header height.
    ///   - row: Measured padded canonical song-row height.
    ///   - hairline: Separator height.
    ///   - headerGap: Header-to-card gap.
    /// - Returns: The complete group height.
    public static func height(
        rows: Int, header: Double, row: Double, hairline: Double = 1,
        headerGap: Double = 8
    ) -> Double {
        guard rows > 0 else { return 0 }
        return header + headerGap + Double(rows) * row
            + Double(max(0, rows - 1)) * hairline
    }

    /// Chooses the largest complete row prefix.
    ///
    /// - Parameters:
    ///   - availableHeight: Stage height.
    ///   - header: Measured category header.
    ///   - row: Tallest canonical padded song row.
    ///   - poolCount: Distinct usable examples; redaction supplies four.
    ///   - hairline: Separator height.
    /// - Returns: A count from one to four; compact modal overflow owns a true non-fit.
    public static func count(
        availableHeight: Double, header: Double, row: Double,
        poolCount: Int = 4, hairline: Double = 1
    ) -> Int {
        let cap = min(4, max(0, poolCount))
        guard cap > 0 else { return 0 }
        for count in stride(from: cap, through: 1, by: -1) {
            if height(rows: count, header: header, row: row, hairline: hairline) <= availableHeight {
                return count
            }
        }
        return 1
    }
}
