import Foundation

// MARK: - Copy

/// Stable local identity used by the Head-to-Head first-run sample.
public enum FirstRunRivalDemoCopy {
    /// The verbatim rival name shown in the web and native sample.
    public static let headToHeadRival = "KeyDrifter"
}

// MARK: - Compete hub fit

/// Measured whole-row layouts for the Compete hub's ranking and rivals phases.
public enum FirstRunCompeteHubFit {
    /// Complete Above/Below row counts for the hub's rivals phase.
    public struct RivalCounts: Equatable, Sendable {
        public let above: Int
        public let below: Int

        public init(above: Int, below: Int) {
            self.above = above
            self.below = below
        }
    }

    /// The largest complete composition available to each phase.
    public struct Solution: Equatable, Sendable {
        /// Ranking rows before the final player row, or nil when the player row does not fit.
        public let rankingRows: Int?
        /// Rival allocation, or nil while the hub must hold on rankings.
        public let rivals: RivalCounts?
        public let rankingHeight: Double
        public let rivalsHeight: Double

        public init(
            rankingRows: Int?, rivals: RivalCounts?,
            rankingHeight: Double, rivalsHeight: Double
        ) {
            self.rankingRows = rankingRows
            self.rivals = rivals
            self.rankingHeight = max(0, rankingHeight)
            self.rivalsHeight = max(0, rivalsHeight)
        }
    }

    /// Solves both phases at their committed phase contents' measured heights.
    ///
    /// - Parameters:
    ///   - fitHeight: Stage height after reserving motion travel.
    ///   - rankingRowHeights: Top-ranking rows in source order.
    ///   - playerRowHeight: Measured height of the final "You" row.
    ///   - rankingHeaderHeight: Measured Lead header height.
    ///   - rankingHeaderGap: Gap from the Lead header to its grouped card.
    ///   - rivalRowHeight: Tallest canonical padded rival row.
    ///   - headingHeight: Tallest canonical group heading.
    ///   - hairline: In-card separator height.
    ///   - headingGap: Gap from a heading to its card.
    ///   - groupGap: Gap between the Above and Below groups.
    ///   - pool: Maximum rows available in either direction.
    /// - Returns: Complete ranking and rivals fits; nil phase values defer to the modal fallback or rank hold.
    public static func solve(
        fitHeight: Double,
        rankingRowHeights: [Double],
        playerRowHeight: Double,
        rankingHeaderHeight: Double = 0,
        rankingHeaderGap: Double = 8,
        rivalRowHeight: Double,
        headingHeight: Double,
        hairline: Double = 1,
        headingGap: Double = 8,
        groupGap: Double = 12,
        pool: Int = 6
    ) -> Solution {
        let capacity = max(0, fitHeight)
        guard capacity > 0, playerRowHeight.isFinite, playerRowHeight > 0,
              rivalRowHeight.isFinite, rivalRowHeight > 0,
              rankingHeaderHeight.isFinite, rankingHeaderHeight >= 0,
              rankingHeaderGap.isFinite, rankingHeaderGap >= 0,
              headingHeight.isFinite, headingHeight > 0,
              hairline.isFinite, hairline >= 0,
              headingGap.isFinite, headingGap >= 0,
              groupGap.isFinite, groupGap >= 0
        else {
            return .init(rankingRows: nil, rivals: nil, rankingHeight: 0, rivalsHeight: 0)
        }

        let ranking = rankingRowHeights.filter { $0.isFinite && $0 > 0 }
        let rankingFixed = rankingHeaderHeight > 0
            ? rankingHeaderHeight + rankingHeaderGap
            : 0
        var rankingRows: Int?
        var rankingHeight = 0.0
        for count in stride(from: min(8, ranking.count), through: 0, by: -1) {
            let height = rankingFixed + ranking.prefix(count).reduce(0, +)
                + playerRowHeight + Double(count) * hairline
            if height <= capacity + 0.000_1 {
                rankingRows = count
                rankingHeight = height
                break
            }
        }

        var rivals: RivalCounts?
        var rivalsHeight = 0.0
        let cappedPool = max(0, pool)
        for total in stride(from: cappedPool * 2, through: 2, by: -1) {
            let above = min((total + 1) / 2, cappedPool)
            let below = min(total - above, cappedPool)
            guard below > 0 else { continue }
            func groupHeight(_ rows: Int) -> Double {
                headingHeight + headingGap + Double(rows) * rivalRowHeight
                    + Double(max(0, rows - 1)) * hairline
            }
            let height = groupHeight(above) + groupGap + groupHeight(below)
            if height <= capacity + 0.000_1 {
                rivals = .init(above: above, below: below)
                rivalsHeight = height
                break
            }
        }
        return .init(
            rankingRows: rankingRows, rivals: rivals,
            rankingHeight: rankingHeight, rivalsHeight: rivalsHeight
        )
    }
}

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
