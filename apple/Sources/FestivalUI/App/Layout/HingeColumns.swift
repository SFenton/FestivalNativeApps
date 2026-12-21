import CoreGraphics
import Foundation

// MARK: - Geometry (pure)

/// A container's horizontal extent in window coordinates (leading-edge x, like
/// ``DeviceLayout/splitHinge``). Measured instead of the whole frame so vertical
/// scrolling never reports a change.
struct HorizontalSpan: Sendable, Equatable {
    /// Leading edge in window coordinates.
    var minX: CGFloat
    /// Trailing edge in window coordinates.
    var maxX: CGFloat

    /// The span's width.
    var width: CGFloat { maxX - minX }

    /// Create a span.
    ///
    /// - Parameters:
    ///   - minX: Leading edge in window coordinates.
    ///   - maxX: Trailing edge in window coordinates.
    init(minX: CGFloat, maxX: CGFloat) {
        self.minX = minX
        self.maxX = maxX
    }

    /// The horizontal extent of a frame.
    ///
    /// - Parameter frame: A frame in window coordinates.
    init(_ frame: CGRect) {
        self.init(minX: frame.minX, maxX: frame.maxX)
    }
}

/// Where a vertical fold divides a container, in the container's own coordinates:
/// the leading side, the clearance over the fold, and the trailing side.
struct HingeBand: Sendable, Equatable {
    /// Container leading edge to the start of the fold clearance.
    let leadingWidth: CGFloat
    /// The fold clearance: the fold's own width, at least the container's gutter.
    let gap: CGFloat
    /// End of the fold clearance to the container trailing edge.
    let trailingWidth: CGFloat

    /// The whole container width.
    var width: CGFloat { leadingWidth + gap + trailingWidth }
}

/// Column widths for a grid whose centre gutter sits on a fold.
struct HingeColumnSpec: Sendable, Equatable {
    /// Columns on the leading side of the fold.
    let leadingCount: Int
    /// Width of each leading column.
    let leadingColumnWidth: CGFloat
    /// Columns on the trailing side of the fold (always ``leadingCount``: even totals).
    let trailingCount: Int
    /// Width of each trailing column.
    let trailingColumnWidth: CGFloat
    /// Gap between columns on the same side.
    let spacing: CGFloat
    /// Gap over the fold, between the last leading and first trailing column.
    let gap: CGFloat

    /// Every column's width, leading to trailing.
    var widths: [CGFloat] {
        Array(repeating: leadingColumnWidth, count: leadingCount)
            + Array(repeating: trailingColumnWidth, count: trailingCount)
    }

    /// Total number of columns.
    var count: Int { leadingCount + trailingCount }

    /// The space after each column (the last is 0).
    var gaps: [CGFloat] {
        (0..<count).map { index in
            if index == count - 1 { return 0 }
            return index == leadingCount - 1 ? gap : spacing
        }
    }

    /// Each column's leading x, relative to the container's leading edge.
    var offsets: [CGFloat] {
        var x: CGFloat = 0
        return zip(widths, gaps).map { width, gap in
            defer { x += width + gap }
            return x
        }
    }

    /// The whole width the columns fill.
    var width: CGFloat { widths.reduce(0, +) + gaps.reduce(0, +) }
}

/// Hinge-aligned columns (pattern `hinge-columns`, issue #343): while an iPhone Duo
/// is partially folded with a vertical fold (book pose), two-column layouts put their
/// centre gutter on the fold (``DeviceLayout/splitHinge``: the reported fold, else the
/// inner display's middle) instead of at half their own width, and full-width titles
/// stay on the side they start on. Fully open, folded and every other device keep the
/// flat layout; the same views reflow, nothing reloads.
///
/// Mirrors Android `core/rivals/HingeColumns.kt` and `core/shop/ShopColumns.kt`: the
/// clearance is the fold's width but at least the layout's own gutter, centred on the
/// fold, and the leading side ends where it starts (so the iPhone Duo vertical bar stays
/// inside the trailing side, like ``OnDemandSplitPolicy``). Apple keeps the same column
/// count on both sides (HIG Designing for iPhone Duo: "Prefer … even grid column counts").
enum HingeColumns {
    /// The between-column gap of a grid that does not specify one.
    static let defaultGridGutter: CGFloat = 8
    /// Narrowest side worth splitting a fixed-count grid for; a fold nearer a container
    /// edge leaves the flat layout alone (HIG: "move only what's necessary").
    static let minimumSide: CGFloat = 120
    /// Narrowest leading side a title is limited to; nearer the fold, it keeps its width.
    static let minimumTitleSide: CGFloat = 160
    /// Clearance a title keeps from the fold's centre line when the fold is narrower.
    static let titleClearance: CGFloat = 16

    /// How many columns a grid places on each side of the fold.
    enum PerSide: Sendable, Equatable {
        /// A fixed number per side (a two-column grid has one).
        case columns(Int)
        /// As many as fit the narrower side at this minimum width (an adaptive grid).
        case fit(minimum: CGFloat)
    }

    /// The vertical fold crossing a container, if any.
    ///
    /// - Parameters:
    ///   - span: The container's horizontal extent in window coordinates; nil before it is measured.
    ///   - fold: The book-pose hinge (``DeviceLayout/splitHinge``) in window coordinates, or nil.
    ///   - gutter: The container's normal gap between columns (the narrowest clearance).
    ///   - minimumSide: Narrowest side the split is worth making.
    /// - Returns: The band, or nil without a vertical fold through the container's interior
    ///   or when either side would be narrower than `minimumSide`.
    static func band(span: HorizontalSpan?, fold: CGRect?, gutter: CGFloat, minimumSide: CGFloat) -> HingeBand? {
        guard let span, let fold, span.width > 0, fold.height > fold.width,
              fold.midX > span.minX, fold.midX < span.maxX else { return nil }
        let gap = max(fold.width, gutter)
        let leading = fold.midX - gap / 2 - span.minX
        let trailing = span.width - leading - gap
        guard leading >= minimumSide, trailing >= minimumSide else { return nil }
        return HingeBand(leadingWidth: leading, gap: gap, trailingWidth: trailing)
    }

    /// The vertical fold crossing an adaptive grid, if the grid splits there.
    ///
    /// An adaptive grid that already shows two or more flat columns always splits at the
    /// fold (one column a side at least, even a little under `minimum`): otherwise its
    /// flat gutter sits beside the fold and a card straddles it. A grid that is one flat
    /// column stays one column (R4).
    ///
    /// - Parameters:
    ///   - span: The grid's horizontal extent in window coordinates; nil before it is measured.
    ///   - fold: The active fold in window coordinates, or nil.
    ///   - gutter: Gap between columns (the narrowest clearance).
    ///   - minimum: The adaptive grid's narrowest column.
    /// - Returns: The band, or nil when the grid keeps its flat layout.
    static func adaptiveBand(span: HorizontalSpan?, fold: CGRect?, gutter: CGFloat, minimum: CGFloat) -> HingeBand? {
        guard let span, fitCount(width: span.width, minimum: minimum, spacing: gutter) >= 2 else { return nil }
        return band(span: span, fold: fold, gutter: gutter, minimumSide: minimumSide)
    }

    /// Columns that meet at the fold, the same count on each side.
    ///
    /// - Parameters:
    ///   - band: Where the fold divides the container.
    ///   - spacing: Gap between columns on one side.
    ///   - perSide: Columns per side.
    /// - Returns: The column widths.
    static func spec(band: HingeBand, spacing: CGFloat, perSide: PerSide) -> HingeColumnSpec {
        let count: Int
        switch perSide {
        case let .columns(fixed):
            count = max(1, fixed)
        case let .fit(minimum):
            count = min(
                fitCount(width: band.leadingWidth, minimum: minimum, spacing: spacing),
                fitCount(width: band.trailingWidth, minimum: minimum, spacing: spacing)
            )
        }
        func columnWidth(_ side: CGFloat) -> CGFloat {
            max(0, (side - spacing * CGFloat(count - 1)) / CGFloat(count))
        }
        return HingeColumnSpec(
            leadingCount: count, leadingColumnWidth: columnWidth(band.leadingWidth),
            trailingCount: count, trailingColumnWidth: columnWidth(band.trailingWidth),
            spacing: spacing, gap: band.gap
        )
    }

    /// How many columns of at least `minimum` fit a width.
    ///
    /// - Parameters:
    ///   - width: Available width.
    ///   - minimum: Narrowest column.
    ///   - spacing: Gap between columns.
    /// - Returns: At least 1; 1 for a non-finite width (a layout probe's `.infinity`).
    static func fitCount(width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> Int {
        guard minimum > 0, width > 0, width.isFinite else { return 1 }
        return max(1, Int(((width + spacing) / (minimum + spacing)).rounded(.down)))
    }

    /// Columns per side for a flat grid: an adaptive minimum, else half a fixed count.
    static func perSide(count: Int, adaptiveMinimum: CGFloat? = nil) -> PerSide {
        if count == 1, let adaptiveMinimum { return .fit(minimum: adaptiveMinimum) }
        return .columns(max(1, count / 2))
    }

    /// The widest a full-width title may be so it stays on the fold side it starts on.
    ///
    /// - Parameters:
    ///   - span: The title's horizontal extent in window coordinates, or nil.
    ///   - fold: The active fold in window coordinates, or nil.
    /// - Returns: The leading side's width, or nil (no limit) without a vertical fold
    ///   through the title, or when the title starts too close to the fold.
    static func titleWidth(span: HorizontalSpan?, fold: CGRect?) -> CGFloat? {
        band(span: span, fold: fold, gutter: titleClearance * 2, minimumSide: 0)
            .flatMap { $0.leadingWidth >= minimumTitleSide ? $0.leadingWidth : nil }
    }

}

// MARK: - Two panes

/// Where an iPhone Duo fold divides a pair of full-height panes.
struct HingePaneSplit: Sendable, Equatable {
    /// The direction the panes sit in.
    enum Axis: Sendable, Equatable {
        /// Side by side across a vertical fold (book pose in landscape).
        case horizontal
        /// One above the other across a horizontal fold (book pose in portrait).
        case vertical
    }

    /// The direction the panes sit in.
    let axis: Axis
    /// The first pane, the clearance over the fold and the second pane, along ``axis``.
    let band: HingeBand
}

extension HingeColumns {
    /// Where a fold divides two panes that fill a container (``HingePanes``).
    ///
    /// A vertical fold puts the panes side by side and a horizontal fold stacks them,
    /// each meeting the other on the fold (HIG Designing for iPhone Duo: "Split: divides
    /// the area horizontally when wider than tall and vertically when taller than wide").
    ///
    /// - Parameters:
    ///   - frame: The container's frame in window coordinates; nil before it is measured.
    ///   - fold: The book-pose hinge (``DeviceLayout/splitHinge``) in window coordinates, or nil.
    ///   - spacing: The panes' flat gap (the narrowest clearance over the fold).
    /// - Returns: The split, or nil without a fold through the container's interior or
    ///   when a pane would be narrower than ``minimumSide``.
    static func paneSplit(frame: CGRect?, fold: CGRect?, spacing: CGFloat) -> HingePaneSplit? {
        guard let frame, let fold else { return nil }
        if fold.height > fold.width {
            return band(span: HorizontalSpan(frame), fold: fold, gutter: spacing, minimumSide: minimumSide)
                .map { HingePaneSplit(axis: .horizontal, band: $0) }
        }
        // Transpose a horizontal fold so the vertical-fold band does the work.
        let transposed = CGRect(x: fold.minY, y: fold.minX, width: fold.height, height: fold.width)
        return band(
            span: HorizontalSpan(minX: frame.minY, maxX: frame.maxY), fold: transposed,
            gutter: spacing, minimumSide: minimumSide
        ).map { HingePaneSplit(axis: .vertical, band: $0) }
    }
}
