#if os(macOS)
import AppKit
import FestivalCore

// MARK: - Rank history

/// A bounded AppKit chart with native readable points and the shared rank-history scale.
@MainActor
final class AKProfileHistory: NSView {
    struct Point {
        let date: String
        let rank: Int
        let value: Double
        let total: Int?
    }

    private let points: [Point]
    private var start = 0
    private var size = 1
    private let chartID: String
    private let textScale: CGFloat
    private let valueKind: RankHistoryValueKind
    private lazy var axes = AKHistoryChartAxes(parent: self, identifier: chartID)
    private let summary = NSTextField(wrappingLabelWithString: "")
    private let range = NSTextField(wrappingLabelWithString: "")
    private lazy var legend = AKProfileHistoryLegend(value: valueKind.title, identifier: "\(chartID).legend", scale: textScale)
    private lazy var olderButton = pagerButton("Older", id: "older", label: "Back one page", symbol: "chevron.backward.2")
    private lazy var backEntry = pagerButton("‹", id: "back-entry", label: "Back one entry", symbol: "chevron.backward")
    private lazy var forwardEntry = pagerButton("›", id: "forward-entry", label: "Forward one entry", symbol: "chevron.forward")
    private lazy var newerButton = pagerButton("Newer", id: "newer", label: "Forward one page", symbol: "chevron.forward.2")
    private var height: NSLayoutConstraint?
    private var plot = NSRect.zero
    private var wheelX: CGFloat = 0
    private var wheelY: CGFloat = 0
    private var wheeled = false
    private var pointElements: [Int: AKHistoryChartElement] = [:]
    private weak var orderedScroll: NSScrollView?

    /// The actual plot, excluding the numeric axes and date band, in chart coordinates.
    var chartPlotFrame: NSRect { plot }

    /// The visible date labels, with their real frames for native geometry and collision checks.
    var chartDateLabels: [(text: String, frame: NSRect)] {
        let shown = visiblePoints
        let attributes = dateAttributes
        let widths = shown.map { (RankHistoryChartFormat.axisDate($0.date) as NSString).size(withAttributes: attributes).width }
        let centres = shown.indices.map { plot.minX + (CGFloat($0) + 0.5) * slot }
        return zip(shown, HistoryChartWindow.dateLabelLefts(centres: centres, widths: widths, in: bounds, gap: 4)).compactMap { point, left in
            guard let left else { return nil }
            let text = RankHistoryChartFormat.axisDate(point.date)
            let size = (text as NSString).size(withAttributes: attributes)
            return (text, NSRect(x: left, y: plot.maxY + 5, width: size.width, height: size.height))
        }
    }

    /// - Parameters:
    ///   - points: Chronological, ranked points.
    ///   - identifier: Stable chart identifier.
    ///   - textScale: Explicit accessibility sizing in addition to the native preference.
    ///   - valueKind: The value and rank vocabulary used in the latest summary.
    init(points: [Point], identifier: String, textScale: CGFloat = 1, valueKind: RankHistoryValueKind = .playerTotalScore) {
        self.points = points
        chartID = identifier
        self.textScale = textScale
        self.valueKind = valueKind
        start = max(0, points.count - 1)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        height = heightAnchor.constraint(greaterThanOrEqualToConstant: 180)
        height?.isActive = true
        setAccessibilityIdentifier(identifier)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Rank history")
        setAccessibilityElement(false)
        summary.font = AKProfileUI.font(.title3, scale: textScale)
        summary.maximumNumberOfLines = 0
        summary.translatesAutoresizingMaskIntoConstraints = false
        summary.setAccessibilityRole(.staticText)
        summary.setAccessibilityIdentifier("\(identifier).latest")
        summary.setAccessibilityElement(true)
        summary.cell?.setAccessibilityElement(false)
        summary.setAccessibilityChildren([])
        range.font = AKProfileUI.font(.caption1, scale: textScale)
        range.maximumNumberOfLines = 0
        range.alignment = .center
        range.translatesAutoresizingMaskIntoConstraints = false
        range.setAccessibilityRole(.staticText)
        range.setAccessibilityIdentifier("\(identifier).range")
        range.setAccessibilityLabel("Showing no dates")
        range.setAccessibilityElement(true)
        range.cell?.setAccessibilityElement(false)
        range.setAccessibilityChildren([])
        if let latest = points.last {
            let field = latest.total.map { " of \($0.formatted())" } ?? ""
            summary.stringValue = "Latest rank #\(latest.rank.formatted())\(field) · \(valueKind.title) \(valueKind.text(latest.value))"
            summary.setAccessibilityLabel("Latest \(valueKind.rankName) \(latest.rank.formatted())\(field), \(valueKind.inlineName) \(valueKind.text(latest.value))")
        }
        addSubview(summary)
        addSubview(legend)
        addSubview(olderButton)
        addSubview(backEntry)
        addSubview(range)
        addSubview(forwardEntry)
        addSubview(newerButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        orderPageScrollAccessibility()
    }

    override func layout() {
        super.layout()
        orderPageScrollAccessibility()
        let plotWidth = max(0, bounds.width - gutters.leading - gutters.trailing)
        let minimum = CGFloat(RankHistoryPaging.minBarWidth)
        let capacity = max(RankHistoryPaging.pageSize(forPlotWidth: Double(plotWidth)), Int((plotWidth / minimum).rounded(.down)))
        let next = max(1, min(points.count, capacity))
        if size != next {
            let wasLatest = start == max(0, points.count - size)
            size = next
            if wasLatest { start = max(0, points.count - size) }
            else { start = min(start, max(0, points.count - size)) }
        }
        updateRangeText()
        let width = max(0, bounds.width - 16)
        let summaryHeight = max(0, textHeight(summary.stringValue, font: summary.font, width: width))
        summary.frame = NSRect(x: 8, y: 4, width: width, height: summaryHeight)
        let legendHeight = legend.height(for: width)
        legend.frame = NSRect(x: 8, y: summary.frame.maxY + 6, width: width, height: legendHeight)
        let buttons = [olderButton, backEntry, forwardEntry, newerButton]
        let buttonHeight = max(28, buttons.map { max($0.fittingSize.height, AKProfileUI.font(.body, scale: textScale).pointSize + 8) }.max() ?? 28)
        let buttonWidths = buttons.map { max($0 == backEntry || $0 == forwardEntry ? 28 : 52, ceil($0.fittingSize.width)) }
        let rangeWidth = min(width, max(0, ceil(range.fittingSize.width)))
        let buttonWidth = buttonWidths.reduce(0, +) + 18
        let separateRange = width < buttonWidth + rangeWidth + 12 && paging.needsPagination
        let assignedRangeWidth = separateRange ? width : rangeWidth
        let rangeHeight = max(0, range.stringValue.isEmpty ? 0 : max(
            textHeight(range.stringValue, font: range.font, width: assignedRangeWidth),
            ceil(range.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: assignedRangeWidth, height: .greatestFiniteMagnitude)).height ?? 0)
        ))
        let controlsHeight = (paging.needsPagination ? buttonHeight : 0) + (separateRange ? rangeHeight + 4 : 0)
        let bottom = max(0, bounds.height - 5)
        let buttonsY = bottom - buttonHeight
        let rangeY = separateRange ? buttonsY - rangeHeight - 4 : bottom - (paging.needsPagination ? max(buttonHeight, rangeHeight) : rangeHeight)
        let dateHeight = ("0" as NSString).size(withAttributes: dateAttributes).height
        let top = legend.frame.maxY + 8
        let plotBottom = max(top, rangeY - dateHeight - 10)
        plot = NSRect(x: gutters.leading, y: top, width: max(0, bounds.width - gutters.leading - gutters.trailing), height: plotBottom - top)
        if paging.needsPagination {
            let spacing = max(0, (width - buttonWidths.reduce(0, +) - (separateRange ? 0 : rangeWidth)) / (separateRange ? 3 : 4))
            var x: CGFloat = 8
            for (index, button) in buttons.enumerated() {
                if index == 2, !separateRange { x += rangeWidth + spacing }
                button.frame = NSRect(x: x, y: buttonsY, width: buttonWidths[index], height: buttonHeight)
                if index < 3 { x += buttonWidths[index] + spacing }
            }
        }
        range.frame = NSRect(x: 8 + max(0, (width - assignedRangeWidth) / 2), y: rangeY + (separateRange || !paging.needsPagination ? 0 : max(0, (buttonHeight - rangeHeight) / 2)),
                             width: assignedRangeWidth, height: rangeHeight)
        if paging.needsPagination, !separateRange {
            range.frame.origin.x = backEntry.frame.maxX + max(0, (forwardEntry.frame.minX - backEntry.frame.maxX - rangeWidth) / 2)
        }
        height?.constant = max(180, top + 80 + dateHeight + 10 + controlsHeight + (paging.needsPagination ? 0 : rangeHeight) + 5)
        updatePage()
    }

    /// Keeps the native page scroller separate from the chart's document reading order.
    private func orderPageScrollAccessibility() {
        guard let scroll = enclosingScrollView, scroll !== orderedScroll,
              let document = scroll.documentView else { return }
        orderedScroll = scroll
        let clip = scroll.contentView
        clip.setAccessibilityChildren([document])
        clip.setAccessibilityChildrenInNavigationOrder([document])
        var children: [NSView] = [clip]
        if scroll.hasVerticalScroller, let scroller = scroll.verticalScroller { children.append(scroller) }
        if scroll.hasHorizontalScroller, let scroller = scroll.horizontalScroller { children.append(scroller) }
        scroll.setAccessibilityChildren(children)
        scroll.setAccessibilityChildrenInNavigationOrder(children)
    }

    private func updateRangeText() {
        let text = rangeText
        if range.stringValue != text {
            range.stringValue = text
            range.setAccessibilityLabel(text.isEmpty ? "Showing no dates" : "Showing \(text)")
            needsLayout = true
        }
    }

    private func updatePage() {
        updateRangeText()
        olderButton.isEnabled = paging.canGoBack(from: start)
        backEntry.isEnabled = olderButton.isEnabled
        newerButton.isEnabled = paging.canGoForward(from: start)
        forwardEntry.isEnabled = newerButton.isEnabled
        for button in [olderButton, backEntry, forwardEntry, newerButton] { button.isHidden = !paging.needsPagination }
        updateAxes(visiblePoints)
        let children = orderedAccessibilityChildren()
        setAccessibilityChildren(children)
        setAccessibilityChildrenInNavigationOrder(children.compactMap { $0 as? any NSAccessibilityElementProtocol })
        needsDisplay = true
    }

    private var rangeText: String {
        let dates = visiblePoints.map { RankHistoryChartFormat.axisDate($0.date) }
        return dates.first == dates.last ? dates.first ?? "" : "\(dates.first ?? "") – \(dates.last ?? "")"
    }

    private var paging: RankHistoryPaging { RankHistoryPaging(count: points.count, pageSize: size) }
    private var slot: CGFloat { plot.width / CGFloat(max(1, visiblePoints.count)) }

    private var dateAttributes: [NSAttributedString.Key: Any] {
        [.font: AKProfileUI.font(.caption1, scale: textScale), .foregroundColor: NSColor.secondaryLabelColor]
    }

    private var gutters: (leading: CGFloat, trailing: CGFloat) {
        let font = AKProfileUI.font(.caption1, scale: textScale)
        let full = RankHistoryChartScale(values: points.map(\.value), ranks: points.map(\.rank))
        let value = HistoryAxisTicks.linear(top: full.valueTop, intervals: 4).map { (valueKind.tick($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let rank = full.rankTicks.map { ("#\($0.formatted())" as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return (min(bounds.width / 3, max(12, ceil(value) + 3)), min(bounds.width / 3, max(12, ceil(rank) + 3)))
    }

    private var visiblePoints: [Point] { Array(points.dropFirst(start).prefix(size)) }

    private func textHeight(_ text: String, font: NSFont?, width: CGFloat) -> CGFloat {
        guard let font, width > 0, !text.isEmpty else { return 0 }
        return ceil((text as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                                     options: .usesLineFragmentOrigin, attributes: [.font: font]).height) + 2
    }

    private func pagerButton(_ title: String, id: String, label: String, symbol: String) -> AKProfileButton {
        let button = AKProfileUI.button(title, identifier: "\(chartID).\(id)", scale: textScale) { [weak self] in
            guard let self else { return }
            let paging = self.paging
            let destination = switch id {
            case "older": paging.backPage(from: start)
            case "back-entry": paging.backEntry(from: start)
            case "forward-entry": paging.forwardEntry(from: start)
            default: paging.forwardPage(from: start)
            }
            self.move(to: destination)
        }
        button.setAccessibilityLabel(label)
        button.toolTip = label
        if id == "back-entry" || id == "forward-entry" {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.title = ""
            button.imagePosition = .imageOnly
            button.contentTintColor = .labelColor
        }
        return button
    }

    private func move(to destination: Int) {
        let destination = paging.clamp(destination)
        guard destination != start else { return }
        start = destination
        updatePage()
    }

    /// Handles a native horizontal swipe; vertical movement is left to the page.
    /// - Parameters:
    ///   - deltaX: Horizontal travel; left goes newer and right goes older.
    ///   - deltaY: Vertical travel in the same event.
    /// - Returns: Whether the chart consumed the gesture.
    @discardableResult
    func handleChartSwipe(deltaX: CGFloat, deltaY: CGFloat) -> Bool {
        guard paging.needsPagination, abs(deltaX) > 50, abs(deltaX) > abs(deltaY) else { return false }
        let forward = deltaX < 0
        guard forward ? paging.canGoForward(from: start) : paging.canGoBack(from: start) else { return false }
        move(to: forward ? paging.forwardPage(from: start) : paging.backPage(from: start))
        return true
    }

    override func swipe(with event: NSEvent) {
        let forward = event.deltaX < 0
        guard paging.needsPagination, event.deltaX != 0, abs(event.deltaX) > abs(event.deltaY),
              forward ? paging.canGoForward(from: start) : paging.canGoBack(from: start) else {
            super.swipe(with: event)
            return
        }
        // AppKit reports a completed swipe as a direction, not wheel travel in points.
        move(to: forward ? paging.forwardPage(from: start) : paging.backPage(from: start))
    }

    override func scrollWheel(with event: NSEvent) {
        guard paging.needsPagination, event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else {
            if event.phase == .began || event.phase == .ended || event.phase == .cancelled { wheelX = 0; wheelY = 0; wheeled = false }
            super.scrollWheel(with: event)
            return
        }
        if event.phase == .began { wheelX = 0; wheelY = 0; wheeled = false }
        if !wheeled {
            wheelX += event.scrollingDeltaX
            wheelY += event.scrollingDeltaY
            if abs(wheelX) > abs(wheelY), abs(wheelX) > 50 {
                wheeled = handleChartSwipe(deltaX: wheelX, deltaY: wheelY)
            }
        }
        if event.phase == .ended || event.phase == .cancelled { wheelX = 0; wheelY = 0; wheeled = false }
        if !wheeled { super.scrollWheel(with: event) }
    }

    private func updateAxes(_ shown: [Point]) {
        let scale = RankHistoryChartScale(values: shown.map(\.value), ranks: shown.map(\.rank))
        let dates = shown.map { RankHistoryChartFormat.axisDate($0.date) }
        axes.update(ChartAxisLabels(
            leading: "\(valueKind.title) scale, 0 to \(valueKind.tick(scale.valueTop))",
            trailing: "Rank scale, " + ChartAxisLabels.span(
                scale.rankTicks.first.map { "#\($0.formatted())" }, scale.rankTicks.last.map { "#\($0.formatted())" }
            ),
            bottom: "Dates" + (dates.isEmpty ? "" : ", " + ChartAxisLabels.span(dates.first, dates.last))
        ), plot: plot, in: NSRect(x: 0, y: 0, width: bounds.width, height: range.frame.minY))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let shown = visiblePoints
        guard !shown.isEmpty else { return }
        let scale = RankHistoryChartScale(values: shown.map(\.value), ranks: shown.map(\.rank))
        let plot = self.plot
        guard plot.width > 0, plot.height > 0 else { return }
        let step = slot
        let centres = shown.indices.map { plot.minX + (CGFloat($0) + 0.5) * step }
        let font = AKProfileUI.font(.caption1, scale: textScale)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        let valueTicks = HistoryAxisTicks.linear(top: scale.valueTop, intervals: 4)
        for tick in valueTicks {
            let y = plot.maxY - plot.height * CGFloat(tick / scale.valueTop)
            let grid = NSBezierPath()
            grid.move(to: NSPoint(x: plot.minX, y: y))
            grid.line(to: NSPoint(x: plot.maxX, y: y))
            NSColor.separatorColor.withAlphaComponent(0.4).setStroke(); grid.stroke()
            let text = valueKind.tick(tick) as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: max(0, plot.minX - 3 - size.width), y: tickY(y, height: size.height)), withAttributes: attributes)
        }
        for rank in scale.rankTicks {
            let y = plot.maxY - plot.height * CGFloat(scale.y(forRank: rank) / scale.valueTop)
            let text = "#\(rank.formatted())" as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: plot.maxX + 3, y: tickY(y, height: size.height)), withAttributes: attributes)
        }
        for label in chartDateLabels { (label.text as NSString).draw(at: label.frame.origin, withAttributes: dateAttributes) }
        let line = NSBezierPath()
        for (index, point) in shown.enumerated() {
            let x = centres[index]
            let barHeight = plot.height * CGFloat(point.value / scale.valueTop)
            let bar = NSRect(x: x - min(15, step * 0.3), y: plot.maxY - barHeight, width: min(30, step * 0.6), height: max(1, barHeight))
            let rgb = RankHistoryChartFormat.rankColor(rank: point.rank, totalAccounts: point.total)
            NSColor(red: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255, alpha: 0.8).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
            let y = plot.maxY - plot.height * CGFloat(scale.y(forRank: point.rank) / scale.valueTop)
            if index == 0 { line.move(to: NSPoint(x: x, y: y)) } else { line.line(to: NSPoint(x: x, y: y)) }
        }
        AKProfileHistoryLegend.rankColor.setStroke(); line.lineWidth = 2; line.stroke()
        AKProfileHistoryLegend.rankColor.setFill()
        for (index, point) in shown.enumerated() {
            let y = plot.maxY - plot.height * CGFloat(scale.y(forRank: point.rank) / scale.valueTop)
            NSBezierPath(ovalIn: NSRect(x: centres[index] - 3, y: y - 3, width: 6, height: 6)).fill()
        }
    }

    private func tickY(_ y: CGFloat, height: CGFloat) -> CGFloat {
        min(max(y - height / 2, plot.minY), max(plot.minY, plot.maxY - height))
    }

    override func accessibilityChildren() -> [Any]? { orderedAccessibilityChildren() }

    /// - Returns: The same native point elements, in their displayed chronological order.
    private func orderedAccessibilityChildren() -> [Any] {
        let shown = visiblePoints
        let plot = self.plot
        let step = slot
        updateAxes(shown)
        let values = shown.enumerated().map { index, point in
            let key = start + index
            let element = pointElements[key] ?? AKHistoryChartElement()
            pointElements[key] = element
            element.setAccessibilityIdentifier("\(chartID).\(point.date)")
            element.setAccessibilityRole(.staticText)
            element.setAccessibilityElement(true)
            element.setAccessibilityLabel(RankHistoryChartFormat.axisDate(point.date))
            let field = point.total.map { " of \($0.formatted())" } ?? ""
            element.setAccessibilityValue("Rank \(point.rank)\(field), \(valueKind.inlineName) \(valueKind.text(point.value))")
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(NSRect(
                x: plot.minX + CGFloat(index) * step, y: plot.minY, width: step, height: plot.height
            ))
            return element
        }
        var children: [Any] = [summary]
        children.append(contentsOf: axes.elements)
        children.append(legend)
        children.append(contentsOf: values)
        if paging.needsPagination {
            children.append(olderButton)
            children.append(backEntry)
        }
        children.append(range)
        if paging.needsPagination {
            children.append(forwardEntry)
            children.append(newerButton)
        }
        return children
    }

    override func accessibilityChildrenInNavigationOrder() -> [any NSAccessibilityElementProtocol]? {
        accessibilityChildren()?.compactMap { $0 as? any NSAccessibilityElementProtocol }
    }
}

/// The two visual series remain distinguishable without colour; accessibility reads one legend.
@MainActor
private final class AKProfileHistoryLegend: NSView {
    static let rankColor = NSColor(srgbRed: 76 / 255, green: 125 / 255, blue: 1, alpha: 1)
    private let value: String
    private let font: NSFont

    /// - Parameter width: The available legend width.
    /// - Returns: Height for either a single row or two rows with a wrapped value.
    func height(for width: CGFloat) -> CGFloat {
        let valueWidth = (value as NSString).size(withAttributes: [.font: font]).width
        let rankWidth = ("Rank" as NSString).size(withAttributes: [.font: font]).width
        let single = 48 + valueWidth + rankWidth + 12 <= width
        let valueHeight = single ? lineHeight : max(lineHeight, textHeight(width: max(1, width - 24)))
        return single ? lineHeight : valueHeight + lineHeight + 2
    }

    private var lineHeight: CGFloat { ceil(font.pointSize + 6) }

    private func textHeight(width: CGFloat) -> CGFloat {
        ceil((value as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                                             options: .usesLineFragmentOrigin, attributes: [.font: font]).height) + 2
    }

    init(value: String, identifier: String, scale: CGFloat) {
        self.value = value
        font = AKProfileUI.font(.caption1, scale: scale)
        super.init(frame: .zero)
        setAccessibilityIdentifier(identifier)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("Legend: bars show \(value), the line shows Rank")
        setAccessibilityElement(true)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        let valueWidth = (value as NSString).size(withAttributes: attributes).width
        let rankWidth = ("Rank" as NSString).size(withAttributes: attributes).width
        let gap: CGFloat = 12
        let total = 20 + 4 + valueWidth + gap + 20 + 4 + rankWidth
        let wide = total <= bounds.width
        let barX = wide ? max(0, (bounds.width - total) / 2) : 0
        let valueY: CGFloat = 0
        let rankX = wide ? barX + 24 + valueWidth + gap : 0
        let rankY = wide ? 0 : max(lineHeight, textHeight(width: max(1, bounds.width - 24))) + 2
        let swatch = NSBezierPath(roundedRect: NSRect(x: barX, y: valueY + 3, width: 18, height: 10), xRadius: 2, yRadius: 2)
        NSGradient(starting: NSColor(srgbRed: 220 / 255, green: 40 / 255, blue: 40 / 255, alpha: 1),
                   ending: NSColor(srgbRed: 46 / 255, green: 204 / 255, blue: 113 / 255, alpha: 1))?.draw(in: swatch, angle: 0)
        (value as NSString).draw(in: NSRect(x: barX + 24, y: valueY, width: max(1, bounds.width - barX - 24),
                                            height: wide ? lineHeight : max(lineHeight, textHeight(width: max(1, bounds.width - 24)))),
                                 withAttributes: attributes)
        Self.rankColor.setStroke()
        let line = NSBezierPath()
        line.move(to: NSPoint(x: rankX, y: rankY + 8)); line.line(to: NSPoint(x: rankX + 18, y: rankY + 8))
        line.lineWidth = 2; line.stroke()
        Self.rankColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: rankX + 15, y: rankY + 5, width: 6, height: 6)).fill()
        ("Rank" as NSString).draw(at: NSPoint(x: rankX + 24, y: rankY), withAttributes: attributes)
    }
}

/// A compact native percentile chart; the table below remains the actionable reading surface.
@MainActor
final class AKProfilePercentileChart: NSView {
    private let buckets: [PlayerPercentileBucket]
    private let textScale: CGFloat

    /// - Parameters:
    ///   - buckets: Nonempty percentile bands, best first.
    ///   - instrument: The instrument these bands describe.
    ///   - textScale: The native text scale for axis labels.
    init(buckets: [PlayerPercentileBucket], instrument: Instrument, textScale: CGFloat) {
        self.buckets = buckets
        self.textScale = textScale
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let line = max(28, AKProfileUI.font(.caption1, scale: textScale).pointSize + 12)
        heightAnchor.constraint(equalToConstant: CGFloat(buckets.count) * line + 8).isActive = true
        setAccessibilityIdentifier("fst.player.percentile-chart.\(instrument.rawValue)")
        setAccessibilityRole(.image)
        setAccessibilityLabel("\(instrument.label) percentile distribution")
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !buckets.isEmpty, bounds.width > 24 else { return }
        let font = AKProfileUI.font(.caption1, scale: textScale)
        let labels = buckets.map(PlayerPercentileTableCard.label)
        let widths = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }
        let labelWidth = min(bounds.width * 0.3, (widths.max() ?? 0) + 4)
        let countWidth = min(60, max(20, font.pointSize * 3))
        let plot = NSRect(x: labelWidth + 4, y: 4, width: max(0, bounds.width - labelWidth - countWidth - 8), height: max(0, bounds.height - 8))
        let step = plot.height / CGFloat(buckets.count)
        let maximum = max(1, CGFloat(buckets.map(\.count).max() ?? 1))
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        for (index, bucket) in buckets.enumerated() {
            let y = plot.minY + CGFloat(index) * step
            let barHeight = min(18, step - 4)
            let bar = NSRect(x: plot.minX, y: y + (step - barHeight) / 2, width: plot.width * CGFloat(bucket.count) / maximum, height: barHeight)
            (bucket.topPercent <= 5 ? NSColor.systemYellow : NSColor.controlAccentColor).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
            let label = labels[index] as NSString
            let labelSize = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: max(0, labelWidth - labelSize.width), y: y + (step - labelSize.height) / 2), withAttributes: attributes)
            let value = bucket.count.formatted() as NSString
            value.draw(at: NSPoint(x: bar.maxX + 4, y: y + (step - labelSize.height) / 2), withAttributes: attributes)
        }
    }
}
#endif
