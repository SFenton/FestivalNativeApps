#if os(iOS)
import Accessibility
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Plot

/// The Rank History plot (``RankHistoryCharts`` without its chrome), drawn with Core Graphics:
/// value bars on a leading axis (each coloured by its rank's place in the field), the rank
/// line on a trailing reversed rank axis (bright blue with dots), and a date label under each
/// visible bar. Every point sits at its series index and the x domain is the visible window,
/// so paging slides the window instead of re-laying out.
///
/// It is an accessibility container: one adjustable chart element over the plot (the whole plot
/// is the hit target, HIG Charts) that reads every visible snapshot and carries the Audio Graph,
/// then one static-text element per axis.
final class UKRankHistoryPlotView: UKHistoryChartViewport {
    /// Plot height (``RankHistoryCharts/plotHeight``).
    static let height = RankHistoryCharts.plotHeight

    private(set) var points: [RankHistoryCharts.Point] = []
    private(set) var valueKind: RankHistoryValueKind = .playerTotalScore
    private var range: Range<Int> = 0..<0
    private var scale = RankHistoryChartScale(values: [], ranks: [])
    private var chartTitle = ""
    private let chartElement: UKRankHistoryChartElement
    private let leadingAxis: UIAccessibilityElement
    private let trailingAxis: UIAccessibilityElement
    private let bottomAxis: UIAccessibilityElement
    private static let dateGap: CGFloat = 4
    /// Two points remain 96 pt-wide in a 308.5 pt readable card without abbreviating dates.
    private static let compactAxisLabelGap: CGFloat = 2
    private var measuredFont: UIFont?
    private var measuredLabels: (leading: CGFloat, trailing: CGFloat, dates: [CGFloat]) = (0, 0, [])
    private var heightConstraint: NSLayoutConstraint?
    private typealias PageFit = (count: Int, readable: Bool)
    private var pageFits: [CGFloat: PageFit] = [:]

    #if DEBUG
    private static let pagerProbeFile = ProcessInfo.processInfo.environment["FST_PERF_PROFILE_PAGER_FILE"]
    private var pagerProbe: (
        action: String, start: CFTimeInterval, initial: HistoryChartWindow,
        destination: HistoryChartWindow, first: Double?
    )?
    #endif

    /// Called to page by the chart element's adjustable action (`+1` newer, `-1` older).
    var onAdjust: ((Int) -> Void)? {
        didSet { chartElement.onAdjust = onAdjust }
    }

    /// Creates the plot.
    ///
    /// - Parameter identifier: The chart element's identifier (`<prefix>.chart`).
    init(identifier: String) {
        chartElement = UKRankHistoryChartElement(accessibilityContainer: UIView())
        leadingAxis = UIAccessibilityElement(accessibilityContainer: UIView())
        trailingAxis = UIAccessibilityElement(accessibilityContainer: UIView())
        bottomAxis = UIAccessibilityElement(accessibilityContainer: UIView())
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        contentMode = .redraw
        isOpaque = false
        let heightConstraint = heightAnchor.constraint(equalToConstant: Self.height(for: traitCollection))
        heightConstraint.isActive = true
        self.heightConstraint = heightConstraint
        chartElement.accessibilityContainer = self
        chartElement.accessibilityIdentifier = identifier
        for axis in [leadingAxis, trailingAxis, bottomAxis] {
            axis.accessibilityContainer = self
            axis.accessibilityTraits = .staticText
        }
        accessibilityElements = [chartElement, leadingAxis, trailingAxis, bottomAxis]
        isAccessibilityElement = false
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UKRankHistoryPlotView, _) in
            view.heightConstraint?.constant = Self.height(for: view.traitCollection)
            view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Data

    /// Installs the immutable series before measuring or presenting a page.
    ///
    /// - Parameters:
    ///   - points: Every snapshot, oldest first.
    ///   - valueKind: What the bars measure.
    ///   - title: The chart's accessibility title, e.g. "Lead rank history".
    func setSeries(_ points: [RankHistoryCharts.Point], valueKind: RankHistoryValueKind, title: String) {
        self.points = points
        self.valueKind = valueKind
        chartTitle = title
        scale = RankHistoryChartScale(values: points.map(\.value), ranks: points.map(\.rank))
        measuredFont = nil
        chartElement.descriptor = points.isEmpty ? nil : RankHistoryDescriptor(
            points: points, valueKind: valueKind, title: title
        ).makeChartDescriptor()
    }

    /// Shows a window of the installed series.
    ///
    /// - Parameters:
    ///   - range: The visible index window.
    ///   - animated: Whether this is a paging action rather than a refit.
    func show(range: Range<Int>, animated: Bool) {
        self.range = range
        updateAccessibility()
        showWindow(range, animated: animated)
    }

    // MARK: Geometry

    /// Preserves the plot area while accessibility text enlarges the date band.
    ///
    /// - Parameter traits: Text traits proposed for the chart.
    /// - Returns: Total plot-view height at those traits.
    private static func height(for traits: UITraitCollection) -> CGFloat {
        let standard = UITraitCollection(preferredContentSizeCategory: .large)
        let growth = max(0, axisFont(for: traits).lineHeight - axisFont(for: standard).lineHeight)
        return height + ceil(growth)
    }

    private var valueTicks: [Double] { HistoryAxisTicks.linear(top: scale.valueTop, intervals: 4) }

    private func labelWidths(font: UIFont) -> (leading: CGFloat, trailing: CGFloat, dates: [CGFloat]) {
        if measuredFont != font {
            measuredLabels = (
                valueTicks.map { Self.labelWidth(valueKind.tick($0), font: font) }.max() ?? 0,
                scale.rankTicks.map { Self.labelWidth("#\($0.formatted())", font: font) }.max() ?? 0,
                points.map { Self.labelWidth($0.label, font: font) }
            )
            measuredFont = font
            pageFits.removeAll(keepingCapacity: true)
        }
        return measuredLabels
    }

    private var plotRect: CGRect { plotFrame(in: bounds, font: axisFont) }

    private func plotFrame(in bounds: CGRect, font: UIFont) -> CGRect {
        let labels = labelWidths(font: font)
        let leading = labels.leading + Self.compactAxisLabelGap
        let trailing = labels.trailing + Self.compactAxisLabelGap
        let dateBand = ceil(font.lineHeight) + Self.axisLabelGap
        return CGRect(
            x: leading, y: 0,
            width: max(0, bounds.width - leading - trailing),
            height: max(0, bounds.height - dateBand)
        )
    }

    /// Fits a steady page against the real gutters and date labels at the proposed text size.
    ///
    /// - Parameters:
    ///   - width: Chart width after the card padding and rotated axis titles.
    ///   - traits: Traits of the proposed column.
    /// - Returns: The number of visible entries, and whether a single bar and its date fit.
    func pageFit(width: CGFloat, traits: UITraitCollection) -> (count: Int, readable: Bool) {
        let font = Self.axisFont(for: traits)
        let frame = CGRect(x: 0, y: 0, width: width, height: Self.height(for: traits))
        let plot = plotFrame(in: frame, font: font)
        if let fit = pageFits[width] { return fit }
        let fit = measurePage(in: frame, plot: plot, widths: measuredLabels.dates)
        // A chart measures its live width and the grid's proposed width.
        if pageFits.count == 2 { pageFits.removeAll(keepingCapacity: true) }
        pageFits[width] = fit
        return fit
    }

    private func measurePage(in frame: CGRect, plot: CGRect, widths: [CGFloat]) -> PageFit {
        let width = frame.width
        guard plot.width >= CGFloat(RankHistoryPaging.minBarWidth), (widths.max() ?? 0) <= width else {
            return (1, false)
        }
        let capacity = min(widths.count, RankHistoryPaging.pageSize(forPlotWidth: Double(plot.width)))
        guard capacity > 1 else { return (1, true) }
        for count in stride(from: capacity, through: 2, by: -1) {
            let slot = plot.width / CGFloat(count)
            let centers = (0..<count).map { plot.minX + (CGFloat($0) + 0.5) * slot }
            let fits = (0...(widths.count - count)).allSatisfy { first in
                HistoryChartWindow.dateLabelLefts(
                    centres: centers, widths: Array(widths[first..<(first + count)]), in: frame, gap: Self.dateGap
                ).allSatisfy { $0 != nil }
            }
            if fits { return (count, true) }
        }
        return (1, true)
    }

    private func y(forValue value: Double, in plot: CGRect) -> CGFloat {
        plot.maxY - CGFloat(value / scale.valueTop) * plot.height
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), !points.isEmpty, !range.isEmpty else { return }
        let plot = plotRect
        guard plot.width > 0, plot.height > 0 else { return }
        drawGrid(in: context, plot: plot)
        context.saveGState()
        context.clip(to: plot)
        drawRankMarks(in: context, plot: plot)
        context.restoreGState()
        drawAxisLabels(plot: plot)
        #if DEBUG
        recordPagerDraw()
        #endif
    }

    #if DEBUG
    /// Times actual plot drawing after a native pager action, not the accessibility update.
    ///
    /// - Parameters:
    ///   - action: The pressed pager button's identifier suffix.
    ///   - start: Monotonic time when the action handler began.
    ///   - range: The destination page.
    func beginPagerProbe(action: String, start: CFTimeInterval, range: Range<Int>) {
        guard Self.pagerProbeFile != nil else { return }
        pagerProbe = (action, start, windowDomain, HistoryChartWindow(range), nil)
    }

    private func recordPagerDraw() {
        guard var sample = pagerProbe,
              windowDomain.lower != sample.initial.lower || windowDomain.upper != sample.initial.upper else { return }
        let elapsed = (CACurrentMediaTime() - sample.start) * 1000
        if sample.first == nil { sample.first = elapsed }
        guard windowDomain.lower == sample.destination.lower, windowDomain.upper == sample.destination.upper else {
            pagerProbe = sample
            return
        }
        pagerProbe = nil
        PerfOutput(path: Self.pagerProbeFile).write(
            name: chartTitle, kind: sample.action,
            summary: "first_draw_ms=\(PerfFormat.oneDecimal(sample.first ?? elapsed)) "
                + "settled_draw_ms=\(PerfFormat.oneDecimal(elapsed))"
        )
    }
    #endif

    private func drawGrid(in context: CGContext, plot: CGRect) {
        context.setStrokeColor(BrandUIColors.glassBorder.cgColor)
        context.setLineWidth(1)
        for tick in valueTicks {
            let y = y(forValue: tick, in: plot).rounded() + 0.5
            context.move(to: CGPoint(x: plot.minX, y: y))
            context.addLine(to: CGPoint(x: plot.maxX, y: y))
        }
        context.strokePath()
    }

    private func drawBars(in context: CGContext, plot: CGRect) {
        let barWidth = max(8, plot.width / CGFloat(windowDomain.upper - windowDomain.lower) * 0.85)
        for point in points[windowDomain.indexes(in: points.indices, padding: 1)] {
            let rgb = RankHistoryChartFormat.rankColor(rank: point.rank, totalAccounts: point.rankedAccountCount)
            let color = UIColor(red: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255, alpha: 0.8)
            let centre = windowDomain.x(point.index, in: plot)
            let top = y(forValue: point.value, in: plot)
            let bar = CGRect(x: centre - barWidth / 2, y: top, width: barWidth, height: max(0, plot.maxY - top))
            context.setFillColor(color.cgColor)
            context.addPath(UIBezierPath(roundedRect: bar, cornerRadius: min(4, bar.height / 2)).cgPath)
            context.fillPath()
        }
    }

    private func drawRankMarks(in context: CGContext, plot: CGRect) {
        let visible = points[windowDomain.indexes(in: points.indices, padding: 2)]
        let xs = visible.map { windowDomain.x($0.index, in: plot) }
        let ys = visible.map { y(forValue: scale.y(forRank: $0.rank), in: plot) }
        guard !visible.isEmpty else { return }
        let line = BrandUIColors.rankHistoryLine
        context.setStrokeColor(line.cgColor)
        context.setLineWidth(2)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        if visible.count > 1 {
            context.addPath(Self.monotonePath(xs: xs, ys: ys).cgPath)
            context.strokePath()
        }
        // Swift Charts tints the line through the translucent bars but keeps the dots opaque.
        drawBars(in: context, plot: plot)
        context.setFillColor(line.cgColor)
        let radius = (30 / CGFloat.pi).squareRoot()
        for (px, py) in zip(xs, ys) {
            context.fillEllipse(in: CGRect(x: px - radius, y: py - radius, width: radius * 2, height: radius * 2))
        }
    }

    /// A monotone cubic through the points (Fritsch-Carlson), the `.monotone` interpolation.
    ///
    /// - Parameters:
    ///   - xs: Increasing x positions.
    ///   - ys: Y positions.
    /// - Returns: The curve.
    static func monotonePath(xs: [CGFloat], ys: [CGFloat]) -> UIBezierPath {
        let path = UIBezierPath()
        guard let firstX = xs.first, let firstY = ys.first else { return path }
        path.move(to: CGPoint(x: firstX, y: firstY))
        let n = xs.count
        guard n > 1 else { return path }
        var secants: [CGFloat] = []
        for k in 0 ..< n - 1 { secants.append((ys[k + 1] - ys[k]) / max(0.0001, xs[k + 1] - xs[k])) }
        var tangents = [CGFloat](repeating: 0, count: n)
        tangents[0] = secants[0]
        tangents[n - 1] = secants[n - 2]
        if n > 2 {
            for k in 1 ..< n - 1 {
                tangents[k] = secants[k - 1] * secants[k] <= 0 ? 0 : (secants[k - 1] + secants[k]) / 2
            }
        }
        for k in 0 ..< n - 1 {
            if secants[k] == 0 {
                tangents[k] = 0
                tangents[k + 1] = 0
                continue
            }
            let a = tangents[k] / secants[k], b = tangents[k + 1] / secants[k]
            let s = a * a + b * b
            if s > 9 {
                let t = 3 / s.squareRoot()
                tangents[k] = t * a * secants[k]
                tangents[k + 1] = t * b * secants[k]
            }
        }
        for k in 0 ..< n - 1 {
            let h = xs[k + 1] - xs[k]
            path.addCurve(
                to: CGPoint(x: xs[k + 1], y: ys[k + 1]),
                controlPoint1: CGPoint(x: xs[k] + h / 3, y: ys[k] + tangents[k] * h / 3),
                controlPoint2: CGPoint(x: xs[k + 1] - h / 3, y: ys[k + 1] - tangents[k + 1] * h / 3)
            )
        }
        return path
    }

    /// Every value and rank tick with the frame it draws in, beside the plot in the gutters
    /// ``plotFrame(in:font:)`` reserves.
    var axisLabels: [(text: String, frame: CGRect)] {
        let plot = plotRect
        let height = ceil(axisFont.lineHeight)
        let values = valueTicks.map { tick in
            let text = valueKind.tick(tick)
            let width = Self.labelWidth(text, font: axisFont)
            return (text, CGRect(x: plot.minX - Self.compactAxisLabelGap - width,
                                 y: axisLabelTop(at: y(forValue: tick, in: plot)), width: width, height: height))
        }
        let ranks = scale.rankTicks.map { rank in
            let text = "#\(rank.formatted())"
            return (text, CGRect(x: plot.maxX + Self.compactAxisLabelGap,
                                 y: axisLabelTop(at: y(forValue: scale.y(forRank: rank), in: plot)),
                                 width: Self.labelWidth(text, font: axisFont), height: height))
        }
        return values + ranks
    }

    private func drawAxisLabels(plot: CGRect) {
        let white = BrandUIColors.textPrimary
        // Drawn from a point, not in a rect, so a label can never wrap and lose its end.
        for label in axisLabels {
            (label.text as NSString).draw(
                at: label.frame.origin, withAttributes: [.font: axisFont, .foregroundColor: white]
            )
        }
        drawDateLabels(
            points[windowDomain.indexes(in: points.indices)].map { ($0.label, windowDomain.x($0.index, in: plot)) },
            top: plot.maxY + Self.axisLabelGap, color: white, gap: Self.dateGap
        )
    }

    // MARK: Accessibility

    override func layoutSubviews() {
        super.layoutSubviews()
        updateAccessibility()
        setNeedsDisplay()
    }

    private func updateAccessibility() {
        let plot = plotRect
        let visible = points.filter { range.contains($0.index) }
        chartElement.accessibilityLabel = "\(chartTitle) chart"
        chartElement.accessibilityValue = RankHistoryCharts.accessibilityValue(page: visible, kind: valueKind)
        chartElement.accessibilityTraits = .adjustable
        chartElement.accessibilityFrameInContainerSpace = plot
        leadingAxis.accessibilityLabel = "\(valueKind.title) scale, 0 to \(valueKind.tick(scale.valueTop))"
        leadingAxis.accessibilityFrameInContainerSpace = CGRect(x: 0, y: plot.minY, width: max(1, plot.minX), height: plot.height)
        trailingAxis.accessibilityLabel = "Rank scale, " + ChartAxisLabels.span(
            scale.rankTicks.first.map { "#\($0.formatted())" }, scale.rankTicks.last.map { "#\($0.formatted())" }
        )
        trailingAxis.accessibilityFrameInContainerSpace = CGRect(x: plot.maxX, y: plot.minY, width: max(1, bounds.width - plot.maxX), height: plot.height)
        bottomAxis.accessibilityLabel = "Dates, " + ChartAxisLabels.span(visible.first?.label, visible.last?.label)
        bottomAxis.accessibilityFrameInContainerSpace = CGRect(x: plot.minX, y: plot.maxY, width: plot.width, height: max(1, bounds.height - plot.maxY))
    }
}

/// The adjustable chart element: swiping up or down pages, as the pager buttons do.
final class UKRankHistoryChartElement: UIAccessibilityElement, @preconcurrency AXChart {
    /// Called with `+1` (newer page) or `-1` (older page).
    var onAdjust: ((Int) -> Void)?
    /// The Audio Graph descriptor.
    var descriptor: AXChartDescriptor?

    var accessibilityChartDescriptor: AXChartDescriptor? {
        get { descriptor }
        set { descriptor = newValue }
    }

    override func accessibilityIncrement() { onAdjust?(+1) }
    override func accessibilityDecrement() { onAdjust?(-1) }
}

private extension BrandUIColors {
    /// Web `Colors.accentBlueBright` (#4C7DFF), the rank line and its dots.
    static let rankHistoryLine = UIColor(red: 76 / 255, green: 125 / 255, blue: 1, alpha: 1)
}

// MARK: - Round glyph button

/// A 44 pt pager button with a 36 pt frosted circle and a footnote glyph (the Rank History
/// pager's `pagerButton`).
final class UKRoundGlyphButton: UIControl {
    private let circle = UIView()
    private let glyph: UIImageView

    /// Creates the button.
    ///
    /// - Parameters:
    ///   - symbol: SF Symbol name.
    ///   - label: Spoken action.
    ///   - identifier: Accessibility identifier.
    ///   - action: Tap handler.
    init(symbol: String, label: String, identifier: String, action: @escaping () -> Void) {
        glyph = UIImageView(image: UIImage(systemName: symbol))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        circle.backgroundColor = UIColor.white.withAlphaComponent(0.08)
        circle.layer.cornerRadius = 18
        circle.layer.borderWidth = 1
        circle.layer.borderColor = BrandUIColors.glassBorder.cgColor
        circle.isUserInteractionEnabled = false
        circle.translatesAutoresizingMaskIntoConstraints = false
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
        glyph.contentMode = .center
        glyph.isUserInteractionEnabled = false
        glyph.translatesAutoresizingMaskIntoConstraints = false
        addSubview(circle)
        addSubview(glyph)
        NSLayoutConstraint.activate([
            circle.widthAnchor.constraint(equalToConstant: 36), circle.heightAnchor.constraint(equalToConstant: 36),
            circle.centerXAnchor.constraint(equalTo: centerXAnchor), circle.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyph.centerXAnchor.constraint(equalTo: centerXAnchor), glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            widthAnchor.constraint(equalToConstant: 44), heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        isAccessibilityElement = true
        accessibilityLabel = label
        accessibilityIdentifier = identifier
        accessibilityTraits = .button
        addAction(UIAction { _ in action() }, for: .touchUpInside)
        applyState()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isEnabled: Bool {
        didSet { applyState() }
    }

    private func applyState() {
        let opacity: CGFloat = isEnabled ? 1 : 0.5
        circle.alpha = opacity
        glyph.alpha = opacity
        glyph.tintColor = isEnabled ? BrandUIColors.textPrimary : BrandUIColors.textDisabled
        accessibilityTraits = isEnabled ? .button : [.button, .notEnabled]
    }
}

// MARK: - Chart with chrome

/// The combined Rank History chart with its latest summary, rotated axis titles, legend and
/// pager (``RankHistoryCharts``): a swipeable window of history (a page at a time) with the
/// web's four pagination buttons. One chart for every rank history (pattern `chart-date-axis`):
/// the Player profile plots an instrument's Total Score, Band Detail its Rank By metric.
final class UKRankHistoryChartView: UIView {
    /// Horizontal chrome kept inside a flush history card so two 96 pt bars fit at 308.5 pt.
    static let rowInset: CGFloat = 11
    /// Space above the summary and below the last row. The flush history card adds none itself;
    /// this matches Song Detail's Score History graph row.
    static let verticalInset: CGFloat = 14
    private static let axisSpacing: CGFloat = 0
    private var points: [RankHistoryCharts.Point]
    private let title: String
    private let valueKind: RankHistoryValueKind
    private let identifierPrefix: String
    private let plot: UKRankHistoryPlotView
    private let summary = UIStackView()
    private let legend = UIView()
    private let pager = UIStackView()
    private let rangeLabel = UKLabel(style: .footnote, monospacedDigit: true, lines: 0, alignment: .center)
    private var buttons: [UKRoundGlyphButton] = []
    private var chartWidth: CGFloat = 0
    /// The most bars a page may show, or nil when only the width decides.
    private var maximumBars: Int?
    private let layoutProvider: () -> DeviceLayout
    private var start: Int?
    private let gestureDelegate = UKRankHistoryPagingGesture()

    /// Creates a chart of any rank history.
    ///
    /// - Parameters:
    ///   - points: Ranked snapshots, oldest first, indexed from 0.
    ///   - valueKind: What the bars measure.
    ///   - title: Accessibility title, e.g. "Band rank history".
    ///   - identifierPrefix: Identifier prefix for the chart and its pager buttons.
    ///   - initialCardWidth: Expected card width so the first frame already pages correctly.
    ///   - layoutProvider: The window layout, for the iPhone Duo bar limit.
    init(
        points: [RankHistoryCharts.Point], valueKind: RankHistoryValueKind, title: String, identifierPrefix: String,
        initialCardWidth: CGFloat = 0, layoutProvider: @escaping () -> DeviceLayout = { .standardPhone }
    ) {
        self.points = points
        self.title = title
        self.valueKind = valueKind
        self.identifierPrefix = identifierPrefix
        self.layoutProvider = layoutProvider
        plot = UKRankHistoryPlotView(identifier: "\(identifierPrefix).chart")
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        plot.setSeries(points, valueKind: valueKind, title: title)
        chartWidth = proposedPlotWidth(cardWidth: initialCardWidth, traits: traitCollection)
        maximumBars = HingeColumns.maximumChartBars(width: initialCardWidth, layout: layoutProvider())
        build()
        reload(animated: false)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (chart: UKRankHistoryChartView, _) in
            chart.reload(animated: false)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Replaces the series without replacing the chart or the active page.
    func update(_ points: [RankHistoryCharts.Point]) {
        guard points != self.points else { return }
        let latest = start == nil
        let previous = self.points
        let anchor = start.flatMap { previous.indices.contains($0) ? previous[$0].label : nil }
        self.points = points
        if !latest, let anchor { start = points.firstIndex(where: { $0.label == anchor }) ?? start }
        plot.setSeries(points, valueKind: valueKind, title: title)
        if let latest = points.last {
            summary.arrangedSubviews.forEach { $0.removeFromSuperview() }
            _ = makeSummary(latest)
        }
        reload(animated: false)
    }

    // MARK: Build

    private func build() {
        let column = UIStackView()
        column.axis = .vertical
        column.spacing = 12
        column.alignment = .fill
        if let latest = points.last { column.addArrangedSubview(makeSummary(latest)) }
        let plotRow = UIStackView(arrangedSubviews: [axisTitle(valueKind.title, degrees: -90), plot, axisTitle("Rank", degrees: 90)])
        plotRow.axis = .horizontal
        plotRow.spacing = Self.axisSpacing
        plotRow.alignment = .fill
        column.addArrangedSubview(plotRow)
        column.addArrangedSubview(makeLegend())
        column.addArrangedSubview(makePager())
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.rowInset),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.rowInset),
            column.topAnchor.constraint(equalTo: topAnchor, constant: Self.verticalInset),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.verticalInset),
        ])
        plot.onAdjust = { [weak self] direction in
            guard let self else { return }
            let paging = self.paging
            let start = self.currentStart
            self.move(to: direction > 0 ? paging.forwardPage(from: start) : paging.backPage(from: start))
        }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(swiped(_:)))
        gestureDelegate.pagesAvailable = { [weak self] in self?.paging.needsPagination ?? false }
        pan.delegate = gestureDelegate
        plot.addGestureRecognizer(pan)
    }

    private func makeSummary(_ latest: RankHistoryCharts.Point) -> UIView {
        let field = latest.rankedAccountCount.map { " of \($0.formatted())" } ?? ""
        let headline = UKLabel("#\(latest.rank.formatted())\(field)", style: .title3, weight: .bold, monospacedDigit: true)
        summary.axis = .vertical
        summary.spacing = 2
        summary.addArrangedSubview(headline)
        if latest.hasValue {
            summary.addArrangedSubview(UKLabel("\(valueKind.title) \(valueKind.text(latest.value))", style: .footnote))
        }
        summary.isAccessibilityElement = true
        summary.accessibilityLabel = "Latest \(valueKind.rankName) \(latest.rank.formatted())\(field)"
            + (latest.hasValue ? ", \(valueKind.inlineName) \(valueKind.text(latest.value))" : "")
        return summary
    }

    private func axisTitle(_ text: String, degrees: CGFloat) -> UIView {
        UKRotatedAxisTitle(text: text, degrees: degrees)
    }

    private func makeLegend() -> UIView {
        let swatch = UIView()
        swatch.translatesAutoresizingMaskIntoConstraints = false
        let gradient = CAGradientLayer()
        gradient.colors = [UIColor(red: 220 / 255, green: 40 / 255, blue: 40 / 255, alpha: 1).cgColor,
                           UIColor(red: 46 / 255, green: 204 / 255, blue: 113 / 255, alpha: 1).cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.cornerRadius = 2
        gradient.frame = CGRect(x: 0, y: 0, width: 16, height: 12)
        swatch.layer.addSublayer(gradient)
        NSLayoutConstraint.activate([swatch.widthAnchor.constraint(equalToConstant: 16), swatch.heightAnchor.constraint(equalToConstant: 12)])
        let value = UIStackView(arrangedSubviews: [swatch, UKLabel(valueKind.title, style: .subheadline)])
        value.spacing = 6
        value.alignment = .center
        let lineMark = UIView()
        lineMark.translatesAutoresizingMaskIntoConstraints = false
        let stroke = UIView(frame: CGRect(x: 0, y: 5, width: 18, height: 2))
        stroke.backgroundColor = BrandUIColors.rankHistoryLine
        let dot = UIView(frame: CGRect(x: 15, y: 3, width: 6, height: 6))
        dot.backgroundColor = BrandUIColors.rankHistoryLine
        dot.layer.cornerRadius = 3
        lineMark.addSubview(stroke)
        lineMark.addSubview(dot)
        NSLayoutConstraint.activate([lineMark.widthAnchor.constraint(equalToConstant: 24), lineMark.heightAnchor.constraint(equalToConstant: 12)])
        let rank = UIStackView(arrangedSubviews: [lineMark, UKLabel("Rank", style: .subheadline)])
        rank.spacing = 6
        rank.alignment = .center
        let row = UIStackView(arrangedSubviews: [UIView(), value, rank, UIView()])
        row.spacing = 20
        row.alignment = .center
        row.distribution = .equalCentering
        legend.translatesAutoresizingMaskIntoConstraints = false
        legend.ukPin(row)
        legend.isAccessibilityElement = true
        legend.accessibilityLabel = "Legend: bars show \(valueKind.title), the line shows Rank"
        legend.accessibilityTraits = .staticText
        return legend
    }

    private func makePager() -> UIView {
        let specs: [(String, String, String)] = [
            ("chevron.backward.2", "Back one page", "back-page"), ("chevron.backward", "Back one entry", "back-entry"),
            ("chevron.forward", "Forward one entry", "forward-entry"), ("chevron.forward.2", "Forward one page", "forward-page"),
        ]
        buttons = specs.map { symbol, label, id in
            UKRoundGlyphButton(symbol: symbol, label: label, identifier: "\(identifierPrefix).\(id)") { [weak self] in
                self?.pagerTapped(id)
            }
        }
        rangeLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pager.axis = .horizontal
        pager.spacing = 12
        pager.alignment = .center
        pager.addArrangedSubview(buttons[0])
        pager.addArrangedSubview(buttons[1])
        pager.addArrangedSubview(rangeLabel)
        pager.addArrangedSubview(buttons[2])
        pager.addArrangedSubview(buttons[3])
        return pager
    }

    // MARK: Paging

    private var paging: RankHistoryPaging {
        let size = chartWidth > 0 ? plot.pageFit(width: chartWidth, traits: traitCollection).count : points.count
        return RankHistoryPaging(count: points.count, pageSize: maximumBars.map { min($0, size) } ?? size)
    }

    private var currentStart: Int { paging.clamp(start ?? paging.latestStart) }

    private func pagerTapped(_ id: String) {
        #if DEBUG
        let actionStart = CACurrentMediaTime()
        #endif
        let paging = paging
        let start = currentStart
        let destination = switch id {
        case "back-page": paging.backPage(from: start)
        case "back-entry": paging.backEntry(from: start)
        case "forward-entry": paging.forwardEntry(from: start)
        default: paging.forwardPage(from: start)
        }
        guard destination != start else { return }
        #if DEBUG
        plot.beginPagerProbe(action: id, start: actionStart, range: paging.visibleRange(from: destination))
        #endif
        move(to: destination)
    }

    private func move(to index: Int) {
        guard points.indices.contains(index), index != currentStart else { return }
        start = index == paging.latestStart ? nil : index
        reload(animated: true)
    }

    @objc private func swiped(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .ended, paging.needsPagination else { return }
        let drag = gesture.translation(in: plot)
        guard abs(drag.x) > 50, abs(drag.x) > abs(drag.y) else { return }
        let paging = paging
        move(to: drag.x < 0 ? paging.forwardPage(from: currentStart) : paging.backPage(from: currentStart))
    }

    /// Redraws the window and the pager.
    ///
    /// - Parameter animated: Slide the plot (not under Reduce Motion).
    private func reload(animated: Bool) {
        let paging = paging
        let first = currentStart
        let range = paging.visibleRange(from: first)
        plot.show(range: range, animated: animated)
        pager.isHidden = !paging.needsPagination
        buttons[0].isEnabled = paging.canGoBack(from: first)
        buttons[1].isEnabled = paging.canGoBack(from: first)
        buttons[2].isEnabled = paging.canGoForward(from: first)
        buttons[3].isEnabled = paging.canGoForward(from: first)
        rangeLabel.text = rangeText(range)
        rangeLabel.accessibilityLabel = "Showing \(rangeText(range))"
    }

    private func rangeText(_ range: Range<Int>) -> String {
        guard let first = range.first, let last = range.last, last < points.count else { return "" }
        return first == last ? points[first].label : "\(points[first].label) – \(points[last].label)"
    }

    private func proposedPlotWidth(cardWidth: CGFloat, traits: UITraitCollection) -> CGFloat {
        max(0, cardWidth - 2 * (Self.rowInset + Self.axisSpacing + UKRotatedAxisTitle.width(for: traits)))
    }

    /// Updates the page capacity before the padded card row lays out.
    func prepare(cardWidth: CGFloat) {
        let measured = proposedPlotWidth(cardWidth: cardWidth, traits: traitCollection)
        let limit = HingeColumns.maximumChartBars(width: cardWidth, layout: layoutProvider())
        guard abs(measured - chartWidth) > 0.5 || limit != maximumBars else { return }
        chartWidth = measured
        maximumBars = limit
        reload(animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The nested plot still has its previous frame here, so its width is one resize behind.
        if bounds.width > 0 { prepare(cardWidth: bounds.width) }
    }

    /// Uses the actual rank and date labels to decide if a proposed card can remain paired.
    func fitsColumn(cardWidth: CGFloat, traits: UITraitCollection) -> Bool {
        let fit = plot.pageFit(width: proposedPlotWidth(cardWidth: cardWidth, traits: traits), traits: traits)
        return fit.readable && fit.count >= min(2, points.count)
    }
}

/// Lets the chart's horizontal swipe pages while the page still scrolls vertically over it.
@MainActor
private final class UKRankHistoryPagingGesture: NSObject, UIGestureRecognizerDelegate {
    var pagesAvailable: () -> Bool = { false }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pagesAvailable() else { return false }
        let velocity = pan.velocity(in: pan.view)
        return abs(velocity.x) > abs(velocity.y)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool { true }
}

// MARK: - Card

/// One instrument's 30-day Total Score rank history card (``PlayerRankHistoryCard``): a
/// placeholder while the read is in flight, an inline retry card on failure, nothing for an
/// empty history, else the chart. Reads only the pure rank-history GET, never player-stats.
final class UKPlayerRankHistoryCardView: UIView, UKWidthDependent {
    private let session: FestivalSession
    private let accountId: String
    private let instrument: Instrument
    private var phase: PlayerRankHistoryCard.Phase
    private var cardWidth: CGFloat = 0
    private var loadTask: Task<Void, Never>?
    private let host = UIView()
    private var chart: UKRankHistoryChartView?
    private let navigator: (any UKNavigating)?
    private let layoutProvider: () -> DeviceLayout
    /// Called when the card's visibility or size may have changed (the page re-collects Quick Links).
    var onChange: (() -> Void)?

    private var title: String { "\(instrument.label) Rank History" }

    /// Creates the card.
    ///
    /// - Parameters:
    ///   - session: Shared app session.
    ///   - accountId: Viewed account.
    ///   - instrument: Played, Settings-visible chart.
    ///   - preloaded: The page's finished history read, or nil to read here.
    ///   - navigator: Opens routes from the status row.
    ///   - layoutProvider: The window layout, for the iPhone Duo bar limit.
    init(session: FestivalSession, accountId: String, instrument: Instrument, preloaded: PlayerRankHistoryCard.Phase?, navigator: (any UKNavigating)? = nil,
         layoutProvider: @escaping () -> DeviceLayout = { .standardPhone }) {
        self.session = session
        self.accountId = accountId
        self.instrument = instrument
        self.navigator = navigator
        self.layoutProvider = layoutProvider
        phase = preloaded ?? .loading
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        ukPin(host)
        render()
        if case .loading = phase { load() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { loadTask?.cancel() }

    /// Whether the card shows a chart (it takes a Quick Links entry then).
    var showsChart: Bool {
        if case let .loaded(points) = phase { return !points.isEmpty }
        return false
    }

    func prepare(width: CGFloat) {
        guard abs(width - cardWidth) > 0.5 else { return }
        cardWidth = width
        chart?.prepare(cardWidth: width)
    }

    /// An empty, loading or failed chart has no plot to budget for.
    func fitsColumn(width: CGFloat, traits: UITraitCollection) -> Bool {
        chart?.fitsColumn(cardWidth: width, traits: traits) ?? true
    }

    /// Reconciles a refreshed history while keeping the mounted chart and its active window.
    func update(_ phase: PlayerRankHistoryCard.Phase?) {
        guard let phase else { return }
        if case .loaded = self.phase {
            switch phase {
            case .loading, .failed: return
            case .loaded: break
            }
        }
        if case let .loaded(points) = phase, let chart {
            self.phase = phase
            if points.isEmpty { render() } else { chart.update(RankHistoryCharts.points(points)); onChange?() }
            return
        }
        self.phase = phase
        render()
    }

    private func render() {
        host.subviews.forEach { $0.removeFromSuperview() }
        chart = nil
        host.accessibilityIdentifier = nil
        host.accessibilityContainerType = .none
        isHidden = false
        switch phase {
        case .loading:
            let section = UKGroupSectionView("Rank History", subtitle: "Ranking progression over the past 30 days.")
            let loading = UKLoadingView(accessibilityLabel: "Loading \(title)")
            loading.heightAnchor.constraint(equalToConstant: RankHistoryCharts.plotHeight).isActive = true
            section.setRows([loading])
            host.ukPin(section)
            section.ukContain(identifier: "fst.player.rank-history.\(instrument.rawValue).loading")
        case let .failed(issue):
            let section = UKGroupSectionView(title)
            let status = UKServiceStatusInlineView(issue, scope: "player.rank-history.\(instrument.rawValue)", retry: { [weak self] in
                self?.retry()
            }, navigator: navigator)
            section.setRows([status])
            host.ukPin(section)
            section.ukContain(identifier: issue == .offlineUnavailable(.profileDetailRequiresConnection(.rankHistory)) ? "fst.player.rank-history.offline" : "fst.player.rank-history.\(instrument.rawValue).error")
        case let .loaded(snapshots) where snapshots.isEmpty:
            isHidden = true
        case let .loaded(snapshots):
            let section = UKGroupSectionView(
                "Rank History", subtitle: "Ranking progression over the past 30 days.",
                rows: .flush(separatorInset: 0)
            )
            let chart = UKRankHistoryChartView(
                points: RankHistoryCharts.points(snapshots), valueKind: .playerTotalScore,
                title: "\(instrument.label) rank history", identifierPrefix: "fst.player.rank-history.\(instrument.rawValue)",
                initialCardWidth: cardWidth, layoutProvider: layoutProvider
            )
            self.chart = chart
            section.setRows([chart])
            host.ukPin(section)
            section.ukContain(identifier: "fst.player.rank-history.\(instrument.rawValue)")
        }
        onChange?()
    }

    private func retry() {
        phase = .loading
        render()
        load()
    }

    /// Read the pure rank-history GET, never player-stats.
    private func load() {
        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let history = try await self.session.playerRankHistory(instrument: self.instrument, accountId: self.accountId)
                try Task.checkCancellation()
                self.phase = .loaded(history.rankedChronological)
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.phase = .failed(ServiceIssue(error))
            }
            self.render()
            if self.showsChart { UKFadeIn.fadeIn(self.host) }
        }
    }
}

// MARK: - Rotated axis title

/// A rotated axis title beside the plot, like the web's rotated Recharts labels. Drawn text
/// in a plain view (a rotated `UILabel` reads as clipped to the Dynamic Type audit), one
/// static-text element read as "<title> axis".
final class UKRotatedAxisTitle: UIView {
    private let text: String
    private let degrees: CGFloat

    /// Creates the title.
    ///
    /// - Parameters:
    ///   - text: The axis name.
    ///   - degrees: -90 reads bottom to top, 90 top to bottom.
    init(text: String, degrees: CGFloat) {
        self.text = text
        self.degrees = degrees
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = "\(text) axis"
        accessibilityTraits = .staticText
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: UKRotatedAxisTitle, _) in
            self.invalidateIntrinsicContentSize()
            self.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private static func font(for traits: UITraitCollection) -> UIFont {
        .preferredFont(forTextStyle: .caption1, compatibleWith: traits)
    }

    /// Keeps the default gutter and grows it to the height of the rotated text when needed.
    static func width(for traits: UITraitCollection) -> CGFloat {
        max(16, ceil(font(for: traits).lineHeight))
    }

    private var font: UIFont { Self.font(for: traitCollection) }

    override var intrinsicContentSize: CGSize {
        let size = (text as NSString).size(withAttributes: [.font: font])
        return CGSize(width: Self.width(for: traitCollection), height: ceil(size.width))
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let size = (text as NSString).size(withAttributes: [.font: font])
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: degrees * .pi / 180)
        (text as NSString).draw(
            at: CGPoint(x: -size.width / 2, y: -size.height / 2),
            withAttributes: [.font: font, .foregroundColor: BrandUIColors.textPrimary]
        )
    }
}
#endif
