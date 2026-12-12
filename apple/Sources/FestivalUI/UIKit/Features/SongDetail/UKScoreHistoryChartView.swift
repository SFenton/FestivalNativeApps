#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Plot

/// The drawn part of the Score History chart: accuracy bars on the trailing 0 to 100 % axis
/// (gold for a 100 % full combo), the score line and its points on the leading axis, date
/// labels below, in Core Graphics from the same data the SwiftUI chart plots.
final class UKScoreHistoryPlotView: UKHistoryChartViewport {
    /// One plotted score.
    struct Point {
        let id: Int
        let label: String
        let score: Double
        let accuracy: Double
        let gold: Bool
    }

    /// The plot's total height (Swift Charts' `.frame(height: 220)`).
    static let height: CGFloat = 220
    /// Web `accentBlueBright` (#4C7DFF), the score line and its dots.
    static let lineColor = UIColor(red: 76 / 255, green: 125 / 255, blue: 1, alpha: 1)

    var points: [Point] = [] { didSet { setNeedsDisplay() } }
    var range: Range<Int> = 0..<0 { didSet { setNeedsDisplay() } }
    var top: Double = 1 { didSet { setNeedsDisplay() } }
    var selectedIndex: Int? { didSet { setNeedsDisplay() } }
    /// Demo-only selection treatment. Live charts retain their dimmed selection.
    var selectionStyle: UKScoreHistoryChartView.DemoLayout.SelectionStyle = .dim {
        didSet { setNeedsDisplay() }
    }
    /// Whether the guide's demo hides the live chart grid.
    var showsGridlines = true { didSet { setNeedsDisplay() } }
    /// Which y-axis tick density fits the supplied stage.
    var tickLevel: UKScoreHistoryChartView.DemoLayout.TickLevel = .full {
        didSet { setNeedsDisplay() }
    }
    /// Demo charts distribute their 0.85 fill over the measured slot, not the live 96 pt allowance.
    var usesMeasuredDemoWidth = false { didSet { setNeedsDisplay() } }
    /// The card's measured width, which sizes the bars.
    var chartWidth: CGFloat = 0
    /// Called with the nearest bar's index when the plot is tapped.
    var onSelect: ((Int) -> Void)?
    /// Called with +1 (newer page) or -1 (older page) on a horizontal swipe.
    var onPage: ((Int) -> Void)?
    private var heightConstraint: NSLayoutConstraint?
    private let accuracyCeiling = UILabel()
    private var demoAxisFont: UIFont?
    private var swipeRecognizers: [UISwipeGestureRecognizer] = []

    override var axisFont: UIFont { demoAxisFont ?? super.axisFont }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        translatesAutoresizingMaskIntoConstraints = false
        heightConstraint = heightAnchor.constraint(equalToConstant: Self.height)
        heightConstraint?.isActive = true
        // Center the top tick on the plot edge without clipping its upper half or moving the plot.
        accuracyCeiling.text = "100%"
        accuracyCeiling.font = axisFont
        accuracyCeiling.textColor = BrandUIColors.textPrimary
        accuracyCeiling.isAccessibilityElement = false
        accuracyCeiling.translatesAutoresizingMaskIntoConstraints = false
        addSubview(accuracyCeiling)
        NSLayoutConstraint.activate([
            accuracyCeiling.centerYAnchor.constraint(equalTo: topAnchor),
            accuracyCeiling.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            addGestureRecognizer(swipe)
            swipeRecognizers.append(swipe)
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKScoreHistoryPlotView, _) in
            self.accuracyCeiling.font = self.axisFont
            self.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Geometry

    private var leadingTicks: [Double] {
        let ticks = SongScoreHistoryChartMath.scoreTicks(top: top)
        switch tickLevel {
        case .full: return ticks
        case .alternate:
            guard ticks.count > 2 else { return ticks }
            var chosen = Array(stride(from: 0, to: ticks.count, by: 2)).map { ticks[$0] }
            if let last = ticks.last, chosen.last != last { chosen.append(last) }
            return chosen
        case .endpoints:
            return ticks.count > 2 ? [ticks[0], ticks[ticks.count - 1]] : ticks
        }
    }
    private var percentTicks: [Double] {
        switch tickLevel {
        case .full: [0, 25, 50, 75]
        case .alternate: [0, 50]
        case .endpoints: [0]
        }
    }

    private var axisTextAttributes: [NSAttributedString.Key: Any] {
        [.font: axisFont, .foregroundColor: BrandUIColors.textPrimary]
    }

    private func width(of text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: axisTextAttributes).width)
    }

    /// The plot area, between the two label columns.
    var plotRect: CGRect {
        axisPlotFrame(
            leadingLabelWidth: leadingTicks.map { width(of: SongScoreHistoryChartMath.scoreAxisLabel($0)) }.max() ?? 0,
            trailingLabelWidth: ceil(accuracyCeiling.intrinsicContentSize.width)
        )
    }

    private func y(_ value: Double, plot: CGRect) -> CGFloat {
        plot.maxY - CGFloat(min(max(value / top, 0), 1)) * plot.height
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        let plot = plotRect
        guard let context = UIGraphicsGetCurrentContext(), !plot.isEmpty,
              !range.isEmpty, range.upperBound <= points.count else { return }
        // Gridlines and the leading (score) labels.
        for tick in leadingTicks {
            let yy = y(tick, plot: plot)
            if showsGridlines {
                context.setStrokeColor(BrandUIColors.glassBorder.cgColor)
                context.setLineWidth(1)
                context.move(to: CGPoint(x: plot.minX, y: yy))
                context.addLine(to: CGPoint(x: plot.maxX, y: yy))
                context.strokePath()
            }
            let text = SongScoreHistoryChartMath.scoreAxisLabel(tick) as NSString
            let size = text.size(withAttributes: axisTextAttributes)
            text.draw(at: CGPoint(x: plot.minX - Self.axisLabelGap - size.width, y: axisLabelTop(at: yy)),
                      withAttributes: axisTextAttributes)
        }
        for tick in percentTicks {
            let text = "\(Int(tick))%" as NSString
            text.draw(at: CGPoint(x: plot.maxX + Self.axisLabelGap, y: axisLabelTop(at: y(tick / 100 * top, plot: plot))),
                      withAttributes: axisTextAttributes)
        }
        // Bars, line and points are clipped to the plot.
        context.saveGState()
        context.clip(to: plot.insetBy(dx: selectionStyle == .stroke ? -1.5 : 0, dy: -2))
        let visibleCount = max(1, windowDomain.upper - windowDomain.lower)
        let barWidth = usesMeasuredDemoWidth
            ? max(8, plot.width / CGFloat(visibleCount) * 0.85)
            : max(8, (chartWidth - 96) / CGFloat(visibleCount) * 0.85)
        let visible = points[windowDomain.indexes(in: points.indices, padding: 2)]
        for point in visible {
            let center = windowDomain.x(point.id, in: plot)
            let barTop = y(point.accuracy / 100 * top, plot: plot)
            let bar = CGRect(x: center - barWidth / 2, y: barTop, width: barWidth, height: plot.maxY - barTop)
            let alpha: CGFloat = selectionStyle == .stroke
                || selectedIndex == nil || selectedIndex == point.id ? 1 : 0.55
            let color = point.gold ? BrandUIColors.gold : Self.accuracyColor(point.accuracy)
            context.setFillColor(color.withAlphaComponent(alpha).cgColor)
            context.addPath(UIBezierPath(roundedRect: bar, cornerRadius: min(4, bar.height / 2)).cgPath)
            context.fillPath()
            if selectionStyle == .stroke, selectedIndex == point.id {
                context.setStrokeColor(BrandUIColors.accentPurple.cgColor)
                context.setLineWidth(3)
                context.addPath(
                    UIBezierPath(roundedRect: bar, cornerRadius: min(4, bar.height / 2)).cgPath
                )
                context.strokePath()
            }
        }
        let positions = visible.map { CGPoint(x: windowDomain.x($0.id, in: plot), y: y($0.score, plot: plot)) }
        if let line = Self.monotonePath(positions) {
            context.setStrokeColor(Self.lineColor.cgColor)
            context.setLineWidth(2)
            context.setLineJoin(.round)
            context.addPath(line)
            context.strokePath()
        }
        context.setFillColor(Self.lineColor.cgColor)
        for position in positions {
            context.fillEllipse(in: CGRect(x: position.x - 3, y: position.y - 3, width: 6, height: 6))
        }
        context.restoreGState()
        drawDateLabels(
            points[windowDomain.indexes(in: points.indices)].map { ($0.label, windowDomain.x($0.id, in: plot)) },
            top: plot.maxY + Self.axisLabelGap, color: BrandUIColors.textPrimary, gap: 6
        )
    }

    /// Web `accuracyColor`: red to green over 0 to 100 %.
    static func accuracyColor(_ percent: Double) -> UIColor {
        let rgb = SongScoreHistoryChartMath.accuracyRGB(percent)
        return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }

    /// A monotone cubic path through the points (Swift Charts' `.monotone` interpolation).
    ///
    /// - Parameter points: Left-to-right positions.
    /// - Returns: The curve, or nil for no points.
    static func monotonePath(_ points: [CGPoint]) -> CGPath? {
        guard let first = points.first else { return nil }
        let path = CGMutablePath()
        path.move(to: first)
        guard points.count > 1 else { return path }
        let n = points.count
        var slopes = [CGFloat](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            let dx = points[i + 1].x - points[i].x
            slopes[i] = dx == 0 ? 0 : (points[i + 1].y - points[i].y) / dx
        }
        var tangents = [CGFloat](repeating: 0, count: n)
        tangents[0] = slopes[0]
        tangents[n - 1] = slopes[n - 2]
        for i in 1..<(n - 1) {
            tangents[i] = slopes[i - 1] * slopes[i] <= 0 ? 0 : (slopes[i - 1] + slopes[i]) / 2
        }
        for i in 0..<(n - 1) {
            if slopes[i] == 0 { tangents[i] = 0; tangents[i + 1] = 0; continue }
            let a = tangents[i] / slopes[i], b = tangents[i + 1] / slopes[i]
            let h = (a * a + b * b).squareRoot()
            if h > 3 {
                tangents[i] = 3 * a / h * slopes[i]
                tangents[i + 1] = 3 * b / h * slopes[i]
            }
        }
        for i in 0..<(n - 1) {
            let dx = (points[i + 1].x - points[i].x) / 3
            path.addCurve(
                to: points[i + 1],
                control1: CGPoint(x: points[i].x + dx, y: points[i].y + tangents[i] * dx),
                control2: CGPoint(x: points[i + 1].x - dx, y: points[i + 1].y - tangents[i + 1] * dx)
            )
        }
        return path
    }

    // MARK: Gestures

    /// Applies a measured demo plot shape while preserving the live defaults.
    func applyDemo(
        _ layout: UKScoreHistoryChartView.DemoLayout,
        interactive: Bool
    ) {
        demoAxisFont = layout.axisFont
        accuracyCeiling.font = axisFont
        heightConstraint?.constant = layout.plotHeight
        showsGridlines = false
        selectionStyle = layout.selectionStyle
        tickLevel = layout.tickLevel
        usesMeasuredDemoWidth = true
        isUserInteractionEnabled = interactive
        swipeRecognizers.forEach { $0.isEnabled = false }
        setNeedsLayout()
        setNeedsDisplay()
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let plot = plotRect
        let location = gesture.location(in: self)
        guard plot.insetBy(dx: -8, dy: 0).contains(CGPoint(x: location.x, y: plot.midY)), !range.isEmpty else { return }
        let visible = windowDomain.indexes(in: points.indices)
        let nearest = visible.min {
            abs(windowDomain.x($0, in: plot) - location.x) < abs(windowDomain.x($1, in: plot) - location.x)
        }
        if let nearest, range.contains(nearest) { onSelect?(nearest) }
    }

    @objc private func swiped(_ gesture: UISwipeGestureRecognizer) {
        onPage?(gesture.direction == .left ? 1 : -1)
    }
}

// MARK: - Chart

/// Accuracy bars and the score line for one instrument, one page at a time (the SwiftUI
/// `ScoreHistoryChart`): the plot, a legend, the pager when the series is wider than one
/// page, and the tapped bar's detail row. Spoken as one chart element with its three axes.
final class UKScoreHistoryChartView: UIView {
    /// The measured plot shape shared by both Song Info chart lessons.
    struct DemoLayout: Equatable {
        enum Titles: Equatable { case rotated, heading }
        enum TickLevel: Equatable { case full, alternate, endpoints }
        enum SelectionStyle: Equatable { case dim, stroke }

        let plotHeight: CGFloat
        let visibleCount: Int
        let titles: Titles
        let tickLevel: TickLevel
        let selectionStyle: SelectionStyle
        let legendHeight: CGFloat
        let detailHeight: CGFloat
        let minimumHeight: CGFloat
        let axisFont: UIFont

        init(
            plotHeight: CGFloat, visibleCount: Int, titles: Titles,
            tickLevel: TickLevel, selectionStyle: SelectionStyle,
            legendHeight: CGFloat = 0, detailHeight: CGFloat = 0,
            minimumHeight: CGFloat = 0, axisFont: UIFont
        ) {
            self.plotHeight = plotHeight
            self.visibleCount = max(1, visibleCount)
            self.titles = titles
            self.tickLevel = tickLevel
            self.selectionStyle = selectionStyle
            self.legendHeight = max(0, legendHeight)
            self.detailHeight = max(0, detailHeight)
            self.minimumHeight = max(0, minimumHeight)
            self.axisFont = axisFont
        }
    }

    /// A live production chart or the opt-in single-page guide presentation.
    enum Configuration: Equatable {
        case live
        case demo(DemoLayout)
    }

    private let rows: [ScoreHistoryEntry]
    private let instrument: Instrument
    private let reservesPager: Bool
    private let currentSeason: Int?
    private let chartWidth: CGFloat
    private let plot = UKScoreHistoryPlotView()
    private let stack = UIStackView()
    private let detailHolder = UIView()
    private var pagerView: UIView?
    private var pagerButtons: [UIButton] = []
    private var legendView: UIView?
    private var demoHeadingView: UIView?
    private var paging: RankHistoryPaging
    private var start: Int?
    private var selectedIndex: Int?
    private let configuration: Configuration
    private let points: [UKScoreHistoryPlotView.Point]
    private let top: Double
    /// Creates the chart.
    ///
    /// - Parameters:
    ///   - rows: The instrument's history, oldest first.
    ///   - instrument: The chart's instrument.
    ///   - chartWidth: The card's measured width (the page size).
    ///   - reservesPager: Keep the pager row's space even when one page holds everything.
    ///   - currentSeason: The catalogue's current season, for the detail row.
    ///   - configuration: The live production chart or the opt-in guide presentation.
    ///   - interactive: Whether a demo accepts direct bar selection.
    ///   - onDemoSelect: Guide callback for a tapped bar index.
    ///   - traits: Optional guide traits when the chart is created before joining its host.
    init(
        rows: [ScoreHistoryEntry], instrument: Instrument, chartWidth: CGFloat,
        reservesPager: Bool, currentSeason: Int?,
        configuration: Configuration = .live,
        interactive: Bool = false,
        onDemoSelect: ((Int) -> Void)? = nil,
        traits: UITraitCollection? = nil
    ) {
        self.rows = rows
        self.instrument = instrument
        self.reservesPager = reservesPager
        self.currentSeason = currentSeason
        self.chartWidth = chartWidth
        self.configuration = configuration
        points = rows.enumerated().map { index, entry in
            .init(
                id: index, label: SongScoreHistoryChartMath.dateLabel(entry), score: Double(entry.newScore),
                accuracy: SongScoreHistoryModel.accuracyPercent(entry), gold: SongScoreHistoryModel.isGold(entry)
            )
        }
        top = max(1, (points.map(\.score).max() ?? 0) * 1.1)
        switch configuration {
        case .live:
            paging = SongScoreHistoryModel.paging(count: rows.count, chartWidth: Double(chartWidth))
        case .demo:
            paging = RankHistoryPaging(count: rows.count, pageSize: max(1, rows.count))
        }
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        plot.chartWidth = chartWidth
        plot.points = points
        plot.top = top
        plot.onSelect = { [weak self] in
            if case .live = configuration {
                self?.select($0)
            } else if interactive {
                onDemoSelect?($0)
            }
        }
        plot.onPage = { [weak self] direction in
            guard case .live = configuration else { return }
            guard let self, self.paging.needsPagination else { return }
            let first = self.first
            self.move(to: direction > 0 ? self.paging.forwardPage(from: first) : self.paging.backPage(from: first))
        }
        plot.isAccessibilityElement = false
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        if case let .demo(layout) = configuration {
            plot.applyDemo(layout, interactive: interactive)
            if layout.titles == .rotated {
                let row = UIStackView(arrangedSubviews: [
                    UKRotatedAxisTitle(text: "Score", degrees: -90),
                    plot,
                    UKRotatedAxisTitle(text: "Accuracy", degrees: 90),
                ])
                row.spacing = 2
                row.alignment = .fill
                stack.addArrangedSubview(row)
            } else {
                let titles = Self.makeDemoHeading(
                    chartWidth: chartWidth, traits: traits ?? traitCollection
                )
                demoHeadingView = titles
                stack.addArrangedSubview(titles)
                stack.addArrangedSubview(plot)
            }
        } else {
            stack.addArrangedSubview(plot)
        }
        let legend = legend(traits: traits)
        legendView = legend
        stack.addArrangedSubview(legend)
        if case .live = configuration, paging.needsPagination {
            let pager = makePager()
            pagerView = pager
            stack.addArrangedSubview(pager)
        } else if reservesPager {
            let pager = makePager()
            pager.isHidden = false
            pager.alpha = 0
            pager.accessibilityElementsHidden = true
            pager.isUserInteractionEnabled = false
            stack.addArrangedSubview(pager)
        }
        stack.addArrangedSubview(detailHolder)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applyWindow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var first: Int { paging.clamp(start ?? paging.latestStart) }

    /// Builds the complete Score/Accuracy heading used by every guide chart measurement.
    ///
    /// - Parameters:
    ///   - chartWidth: The heading's rendered width.
    ///   - traits: The guide's current Dynamic Type traits.
    /// - Returns: A one-row heading when both labels fit, otherwise two complete rows.
    static func makeDemoHeading(
        chartWidth: CGFloat, traits: UITraitCollection
    ) -> UIView {
        var heading: UIStackView!
        traits.performAsCurrent {
            let score = UKLabel(
                "Score", style: .caption1, weight: .semibold, lines: 1,
                alignment: .left
            )
            let accuracy = UKLabel(
                "Accuracy", style: .caption1, weight: .semibold, lines: 1,
                alignment: .right
            )
            score.accessibilityIdentifier = "fst.score-history.demo.heading.score"
            accuracy.accessibilityIdentifier = "fst.score-history.demo.heading.accuracy"
            for label in [score, accuracy] {
                label.setContentCompressionResistancePriority(.required, for: .horizontal)
            }
            let gap: CGFloat = 12
            let fitsOneLine = score.intrinsicContentSize.width
                + gap + accuracy.intrinsicContentSize.width <= chartWidth
            if fitsOneLine {
                let spacer = UIView()
                spacer.translatesAutoresizingMaskIntoConstraints = false
                spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: gap).isActive = true
                spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
                heading = UIStackView(arrangedSubviews: [score, spacer, accuracy])
                heading.axis = .horizontal
                heading.alignment = .center
            } else {
                score.numberOfLines = 0
                score.lineBreakMode = .byWordWrapping
                accuracy.numberOfLines = 0
                accuracy.lineBreakMode = .byWordWrapping
                heading = UIStackView(arrangedSubviews: [score, accuracy])
                heading.axis = .vertical
                heading.alignment = .fill
                heading.spacing = 0
            }
            heading.translatesAutoresizingMaskIntoConstraints = false
            heading.accessibilityIdentifier = "fst.score-history.demo.heading"
        }
        return heading
    }

    private static func prepareForDemoMeasurement(
        _ view: UIView, traits: UITraitCollection
    ) {
        view.traitOverrides.preferredContentSizeCategory =
            traits.preferredContentSizeCategory
        view.updateTraitsIfNeeded()
    }

    /// Measures a guide plot from the real tick, date and legend fonts.
    static func demoLayout(
        rows: [ScoreHistoryEntry], size: CGSize, traits: UITraitCollection,
        includesDetail: Bool = false
    ) -> DemoLayout {
        let chartWidth = max(0, size.width - 28)
        let axisFont = demoAxisFont(chartWidth: chartWidth, traits: traits)
        let dates = rows.map { SongScoreHistoryChartMath.dateLabel($0) }
        let widestDate = dates.map {
            UKHistoryChartViewport.labelWidth($0, font: axisFont)
        }.max() ?? 0
        let minimumSlot = max(RankHistoryPaging.minBarWidth, widestDate + 6)
        let axisGutter = demoAxisGutter(font: axisFont)
        let rotatedWidth = chartWidth - axisGutter
            - 2 * (UKRotatedAxisTitle.width(for: traits) + 2)
        let headingWidth = chartWidth - axisGutter
        func count(_ plotWidth: CGFloat) -> Int {
            min(rows.count, max(1, Int(floor((plotWidth + 8) / (minimumSlot + 8)))))
        }
        let rotatedCount = count(rotatedWidth)
        let headingCount = count(headingWidth)
        let minimumRotatedPlot = max(96, minimumSlot, chartWidth * 0.45)
        let canRotate = !traits.preferredContentSizeCategory.isAccessibilityCategory
            && rotatedWidth >= minimumRotatedPlot
        let titles: DemoLayout.Titles = canRotate ? .rotated : .heading
        let visibleCount = max(1, min(rows.count, titles == .rotated ? rotatedCount : headingCount))
        let headingHeight: CGFloat
        if titles == .heading {
            let heading = makeDemoHeading(chartWidth: chartWidth, traits: traits)
            prepareForDemoMeasurement(heading, traits: traits)
            headingHeight = UKSelfSizing.fittingHeight(
                of: heading, width: chartWidth
            )
        } else {
            headingHeight = 0
        }
        let sample = Array(rows.suffix(visibleCount))
        let points = sample.enumerated().map { index, entry in
            UKScoreHistoryPlotView.Point(
                id: index, label: SongScoreHistoryChartMath.dateLabel(entry),
                score: Double(entry.newScore),
                accuracy: SongScoreHistoryModel.accuracyPercent(entry),
                gold: SongScoreHistoryModel.isGold(entry)
            )
        }
        let legend = Self.makeLegend(
            points: points, isDemo: true, compactDemo: includesDetail, traits: traits
        )
        prepareForDemoMeasurement(legend, traits: traits)
        let legendHeight = UKSelfSizing.fittingHeight(of: legend, width: chartWidth)
        let detailHeight = includesDetail
            ? {
                let presentation = UKScoreHistoryRowView.demoDatePresentation(
                    entries: sample, width: chartWidth, scoreTemplate: nil, traits: traits
                )
                return sample.map {
                    let row = UKScoreHistoryRowView(
                        entry: $0, isBest: false, seasonColumn: false, currentSeason: nil,
                        grouped: false, scoreTemplate: nil,
                        dateStyle: presentation.dateStyle,
                        reflows: presentation.reflows, traits: traits
                    )
                    prepareForDemoMeasurement(row, traits: traits)
                    return UKSelfSizing.fittingHeight(
                        of: row,
                        width: chartWidth
                    )
                }.max() ?? 0
            }()
            : 0
        let minimumPlotHeight = axisFont.lineHeight * 2 + 12 + 18
        let headingChrome = titles == .heading ? headingHeight + 10 : 0
        let detailChrome = includesDetail ? detailHeight + 10 : 0
        let chrome = 28 + headingChrome + 10 + legendHeight + detailChrome
        let plotHeight = max(
            minimumPlotHeight,
            size.height - chrome
        )
        let tickLevel: DemoLayout.TickLevel
        let tickRoom = max(0, plotHeight - axisFont.lineHeight - 4)
        if tickRoom >= 4 * (axisFont.lineHeight + 4) { tickLevel = .full }
        else if tickRoom >= 2 * (axisFont.lineHeight + 4) { tickLevel = .alternate }
        else { tickLevel = .endpoints }
        return DemoLayout(
            plotHeight: plotHeight, visibleCount: visibleCount, titles: titles,
            tickLevel: tickLevel, selectionStyle: includesDetail ? .stroke : .dim,
            legendHeight: legendHeight, detailHeight: detailHeight,
            minimumHeight: chrome + minimumPlotHeight, axisFont: axisFont
        )
    }

    private static func demoAxisGutter(font: UIFont) -> CGFloat {
        ceil(("400k" as NSString).size(withAttributes: [.font: font]).width)
            + 4
            + ceil(("100%" as NSString).size(withAttributes: [.font: font]).width)
            + 4
    }

    private static func demoAxisFont(
        chartWidth: CGFloat, traits: UITraitCollection
    ) -> UIFont {
        let preferred = UKHistoryChartViewport.axisFont(for: traits)
        let standard = UKHistoryChartViewport.axisFont(
            for: UITraitCollection(preferredContentSizeCategory: .large)
        )
        let healthyPlot = max(96, chartWidth * 0.45)
        let maximumGutter = max(0, chartWidth - healthyPlot)
        var pointSize = preferred.pointSize
        while pointSize > standard.pointSize,
              demoAxisGutter(font: preferred.withSize(pointSize)) > maximumGutter {
            pointSize = max(standard.pointSize, pointSize - 1)
        }
        return preferred.withSize(pointSize)
    }

    private func applyWindow(animated: Bool = false) {
        let range = paging.visibleRange(from: first)
        plot.range = range
        plot.selectedIndex = selectedIndex
        plot.showWindow(range, animated: animated)
        updatePager()
        detailHolder.isHidden = selectedIndex == nil
        accessibilityElements = nil
    }

    private func select(_ index: Int) {
        guard points.indices.contains(index) else { return }
        selectedIndex = index
        plot.selectedIndex = index
        detailHolder.subviews.forEach { $0.removeFromSuperview() }
        let row = UKScoreHistoryRowView(
            entry: rows[index], isBest: false, seasonColumn: ScoreRowSeasonPolicy.showsColumn(.historyDetail, width: 0),
            currentSeason: currentSeason, grouped: false, scoreTemplate: nil
        )
        row.accessibilityIdentifier = "fst.song-detail.history.detail"
        row.translatesAutoresizingMaskIntoConstraints = false
        detailHolder.addSubview(row)
        detailHolder.isHidden = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: detailHolder.leadingAnchor), row.trailingAnchor.constraint(equalTo: detailHolder.trailingAnchor),
            row.topAnchor.constraint(equalTo: detailHolder.topAnchor), row.bottomAnchor.constraint(equalTo: detailHolder.bottomAnchor),
        ])
        accessibilityElements = nil
        if !UKAccessibility.reduceMotion {
            row.alpha = 0
            UIView.animate(withDuration: ChartMotion.duration, delay: 0, options: .curveEaseOut) { row.alpha = 1 }
        }
    }

    /// Rebinds the guide's selected score by index without invoking live chart selection.
    ///
    /// - Parameter index: Visible row index selected by the demo.
    func applyDemoSelection(_ index: Int) {
        guard rows.indices.contains(index), case let .demo(layout) = configuration else { return }
        selectedIndex = index
        plot.selectedIndex = layout.selectionStyle == .stroke ? index : nil
        detailHolder.subviews.forEach { $0.removeFromSuperview() }
        let presentation = UKScoreHistoryRowView.demoDatePresentation(
            entries: rows, width: chartWidth, scoreTemplate: nil, traits: traitCollection
        )
        let row = UKScoreHistoryRowView(
            entry: rows[index], isBest: false, seasonColumn: false,
            currentSeason: currentSeason, grouped: false, scoreTemplate: nil,
            dateStyle: presentation.dateStyle, reflows: presentation.reflows,
            traits: traitCollection
        )
        row.accessibilityIdentifier = "fst.first-run.demo.songinfo-bar-select.detail"
        row.translatesAutoresizingMaskIntoConstraints = false
        detailHolder.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: detailHolder.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: detailHolder.trailingAnchor),
            row.topAnchor.constraint(equalTo: detailHolder.topAnchor),
            row.bottomAnchor.constraint(equalTo: detailHolder.bottomAnchor),
        ])
        detailHolder.isHidden = false
        accessibilityElementsHidden = true
    }

    /// The guide detail wrapper whose alpha follows the 150 ms selection swap.
    var demoDetail: UIView { detailHolder }

    /// Assigns slide-scoped inspection identifiers without adding accessibility elements.
    func applyDemoIdentifiers(prefix: String) {
        plot.accessibilityIdentifier = "\(prefix).plot"
        demoHeadingView?.accessibilityIdentifier = "\(prefix).heading"
        legendView?.accessibilityIdentifier = "\(prefix).legend"
        detailHolder.accessibilityIdentifier = "\(prefix).detail"
    }

    private func move(to index: Int) {
        guard index != first else { return }
        start = index == paging.latestStart ? nil : index
        selectedIndex = nil
        detailHolder.subviews.forEach { $0.removeFromSuperview() }
        applyWindow(animated: true)
    }

    // MARK: Legend

    private static func swatch(
        color: UIColor?, gradient: [UIColor]?, title: String
    ) -> UIView {
        let box = UIView()
        box.layer.cornerRadius = 2
        box.clipsToBounds = true
        if let gradient {
            let layer = CAGradientLayer()
            layer.colors = gradient.map(\.cgColor)
            layer.startPoint = CGPoint(x: 0, y: 0.5)
            layer.endPoint = CGPoint(x: 1, y: 0.5)
            layer.frame = CGRect(x: 0, y: 0, width: 16, height: 12)
            box.layer.addSublayer(layer)
        } else {
            box.backgroundColor = color
        }
        box.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([box.widthAnchor.constraint(equalToConstant: 16), box.heightAnchor.constraint(equalToConstant: 12)])
        let label = UKLabel(title, style: .subheadline, lines: 1)
        let row = UIStackView(arrangedSubviews: [box, label])
        row.spacing = 6
        row.alignment = .center
        return row
    }

    private func legend(traits: UITraitCollection? = nil) -> UIView {
        Self.makeLegend(
            points: points, isDemo: configuration.isDemo,
            compactDemo: configuration.usesCompactDemoLegend,
            traits: traits ?? traitCollection
        )
    }

    private static func makeLegend(
        points: [UKScoreHistoryPlotView.Point], isDemo: Bool, compactDemo: Bool = false,
        traits: UITraitCollection
    ) -> UIView {
        var holder: UIView!
        traits.performAsCurrent {
            let keepsCompleteAccessibilityLegend = isDemo
                && traits.preferredContentSizeCategory.isAccessibilityCategory
            let hasGraded = keepsCompleteAccessibilityLegend
                || points.contains { !$0.gold }
            let hasGold = keepsCompleteAccessibilityLegend
                || points.contains(where: \.gold)
            var items: [UIView] = []
            if hasGraded {
                items.append(swatch(
                    color: nil,
                    gradient: [
                        UKScoreHistoryPlotView.accuracyColor(0),
                        UKScoreHistoryPlotView.accuracyColor(100),
                    ],
                    title: "Accuracy"
                ))
            }
            if hasGold {
                items.append(swatch(
                    color: BrandUIColors.gold, gradient: nil, title: "Accuracy (FC)"
                ))
            }
            let line = UIView()
            line.translatesAutoresizingMaskIntoConstraints = false
            let bar = UIView()
            bar.backgroundColor = UKScoreHistoryPlotView.lineColor
            let dot = UIView()
            dot.backgroundColor = UKScoreHistoryPlotView.lineColor
            dot.layer.cornerRadius = 3
            for view in [bar, dot] {
                view.translatesAutoresizingMaskIntoConstraints = false
                line.addSubview(view)
            }
            NSLayoutConstraint.activate([
                line.widthAnchor.constraint(equalToConstant: 24),
                line.heightAnchor.constraint(equalToConstant: 12),
                bar.leadingAnchor.constraint(equalTo: line.leadingAnchor),
                bar.widthAnchor.constraint(equalToConstant: 18),
                bar.heightAnchor.constraint(equalToConstant: 2),
                bar.centerYAnchor.constraint(equalTo: line.centerYAnchor),
                dot.widthAnchor.constraint(equalToConstant: 6),
                dot.heightAnchor.constraint(equalToConstant: 6),
                dot.centerYAnchor.constraint(equalTo: line.centerYAnchor),
                dot.leadingAnchor.constraint(
                    equalTo: line.leadingAnchor, constant: 18
                ),
            ])
            let score = UIStackView(arrangedSubviews: [
                line, UKLabel("Score", style: .subheadline, lines: 1),
            ])
            score.spacing = 6
            score.alignment = .center
            items.append(score)
            let row: UIStackView
            var accuracyGroup: UIStackView?
            if isDemo, items.count == 3 {
                let first = UIStackView(arrangedSubviews: Array(items.prefix(2)))
                first.spacing = 16
                first.alignment = .center
                row = UIStackView(arrangedSubviews: [first, items[2]])
                row.axis = .vertical
                accuracyGroup = first
            } else {
                row = UIStackView(arrangedSubviews: items)
            }
            func fit(_ row: UIStackView, traits: UITraitCollection) {
                let stacked = traits.preferredContentSizeCategory.isAccessibilityCategory
                func fitLabels(in view: UIView) {
                    if let label = view as? UILabel {
                        let wraps = stacked || isDemo
                        label.numberOfLines = wraps ? 0 : 1
                        label.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
                    }
                    for child in view.subviews { fitLabels(in: child) }
                }
                fitLabels(in: row)
                if let accuracyGroup {
                    accuracyGroup.axis = stacked ? .vertical : .horizontal
                    accuracyGroup.spacing = stacked ? 6 : 16
                    accuracyGroup.alignment = stacked ? .fill : .center
                }
                if isDemo, items.count == 3 {
                    row.axis = .vertical
                } else {
                    row.axis = stacked ? .vertical : .horizontal
                }
                row.spacing = stacked ? 6 : compactDemo ? 4 : 16
                row.alignment = stacked ? .fill : .center
            }
            fit(row, traits: traits)
            row.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
                (row: UIStackView, _) in
                fit(row, traits: row.traitCollection)
            }
            row.translatesAutoresizingMaskIntoConstraints = false
            holder = UIView()
            holder.addSubview(row)
            var constraints = [
                row.topAnchor.constraint(equalTo: holder.topAnchor),
                row.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            ]
            if isDemo {
                constraints += [
                    row.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
                    row.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
                ]
            } else {
                constraints += [
                    row.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
                    row.leadingAnchor.constraint(greaterThanOrEqualTo: holder.leadingAnchor),
                ]
            }
            NSLayoutConstraint.activate(constraints)
            // Static text, not a control (the audit judged it an 18 pt interactive element otherwise).
            holder.isAccessibilityElement = true
            holder.accessibilityLabel = "Legend: bars show accuracy, the line shows score"
            holder.accessibilityTraits = .staticText
        }
        return holder
    }

    // MARK: Pager

    private func makePager() -> UIStackView {
        func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> UIButton {
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(systemName: symbol)
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
            configuration.baseForegroundColor = BrandUIColors.textPrimary
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
            let button = UIButton(configuration: configuration)
            button.accessibilityLabel = label
            button.addAction(UIAction { _ in action() }, for: .primaryActionTriggered)
            button.translatesAutoresizingMaskIntoConstraints = false
            let circle = UIView()
            circle.isUserInteractionEnabled = false
            circle.backgroundColor = UIColor.white.withAlphaComponent(0.08)
            circle.layer.cornerRadius = 18
            circle.layer.borderWidth = 1
            circle.layer.borderColor = BrandUIColors.glassBorder.cgColor
            circle.translatesAutoresizingMaskIntoConstraints = false
            button.insertSubview(circle, at: 0)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 44), button.heightAnchor.constraint(equalToConstant: 44),
                circle.widthAnchor.constraint(equalToConstant: 36), circle.heightAnchor.constraint(equalToConstant: 36),
                circle.centerXAnchor.constraint(equalTo: button.centerXAnchor), circle.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            ])
            return button
        }
        let buttons = [
            button("chevron.backward.2", "Back one page") { [weak self] in guard let self else { return }; self.move(to: self.paging.backPage(from: self.first)) },
            button("chevron.backward", "Back one entry") { [weak self] in guard let self else { return }; self.move(to: self.paging.backEntry(from: self.first)) },
            button("chevron.forward", "Forward one entry") { [weak self] in guard let self else { return }; self.move(to: self.paging.forwardEntry(from: self.first)) },
            button("chevron.forward.2", "Forward one page") { [weak self] in guard let self else { return }; self.move(to: self.paging.forwardPage(from: self.first)) },
        ]
        pagerButtons = buttons
        let row = UIStackView(arrangedSubviews: [buttons[0], buttons[1], UIView(), buttons[2], buttons[3]])
        row.spacing = 12
        row.alignment = .center
        return row
    }

    private func updatePager() {
        guard pagerButtons.count == 4 else { return }
        let first = first
        let back = paging.canGoBack(from: first)
        let forward = paging.canGoForward(from: first)
        for (index, button) in pagerButtons.enumerated() {
            let enabled = index < 2 ? back : forward
            button.isEnabled = enabled
            button.configuration?.baseForegroundColor = enabled ? BrandUIColors.textPrimary : BrandUIColors.textDisabled
        }
    }

    // MARK: Accessibility

    override var accessibilityElements: [Any]? {
        get {
            if let cached = super.accessibilityElements { return cached }
            let area = plot.plotRect
            let visible = Array(points[plot.range])
            let chart = UIAccessibilityElement(accessibilityContainer: self)
            chart.accessibilityLabel = "\(instrument.label) score history chart"
            chart.accessibilityValue = SongScoreHistoryChartMath.spokenValue(rows)
            chart.accessibilityIdentifier = "fst.song-detail.history.chart"
            chart.accessibilityTraits = .image
            chart.accessibilityFrameInContainerSpace = plot.convert(plot.bounds, to: self)
            func axis(_ label: String, _ rect: CGRect) -> UIAccessibilityElement {
                let element = UIAccessibilityElement(accessibilityContainer: self)
                element.accessibilityLabel = label
                element.accessibilityTraits = .staticText
                element.accessibilityFrameInContainerSpace = plot.convert(rect, to: self)
                return element
            }
            let leading = axis(
                "Score scale, 0 to \(SongScoreHistoryChartMath.scoreAxisLabel(top))",
                CGRect(x: 0, y: area.minY, width: max(1, area.minX), height: area.height)
            )
            let trailing = axis(
                "Accuracy scale, 0% to 100%",
                CGRect(x: area.maxX, y: area.minY, width: max(1, plot.bounds.width - area.maxX), height: area.height)
            )
            let bottom = axis(
                "Dates, " + ChartAxisLabels.span(visible.first?.label, visible.last?.label),
                CGRect(x: area.minX, y: area.maxY, width: area.width, height: max(1, plot.bounds.height - area.maxY))
            )
            let rest: [Any] = stack.arrangedSubviews.dropFirst().filter { !$0.isHidden && !$0.accessibilityElementsHidden }
            let elements: [Any] = [chart, leading, trailing, bottom] + rest
            super.accessibilityElements = elements
            return elements
        }
        set { super.accessibilityElements = newValue }
    }
}

private extension UKScoreHistoryChartView.Configuration {
    var isDemo: Bool {
        if case .demo = self { return true }
        return false
    }

    var usesCompactDemoLegend: Bool {
        guard case let .demo(layout) = self else { return false }
        return layout.selectionStyle == .stroke
    }
}
#endif
