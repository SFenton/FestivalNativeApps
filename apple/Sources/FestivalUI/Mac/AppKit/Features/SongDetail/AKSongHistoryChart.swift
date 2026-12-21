#if os(macOS)
import AppKit
import FestivalCore
import FestivalDesign

// MARK: - Shared native chart axes

/// A virtual chart stop that also participates in AppKit's explicit navigation order.
@MainActor
final class AKHistoryChartElement: NSAccessibilityElement, NSAccessibilityElementProtocol {
    override func accessibilityIdentifier() -> String { super.accessibilityIdentifier() ?? "" }
}

/// Static AppKit elements over the axes' labels, not over their selectable plot points.
@MainActor
final class AKHistoryChartAxes {
    private let leading = AKHistoryChartElement()
    private let trailing = AKHistoryChartElement()
    private let bottom = AKHistoryChartElement()

    /// - Parameters:
    ///   - parent: The chart whose coordinate space owns the axes.
    ///   - identifier: The chart's stable accessibility identifier.
    init(parent: NSView, identifier: String) {
        for (suffix, element) in [("leading", leading), ("trailing", trailing), ("bottom", bottom)] {
            element.setAccessibilityIdentifier("\(identifier).axis.\(suffix)")
            element.setAccessibilityRole(.staticText)
            element.setAccessibilityElement(true)
            element.setAccessibilityParent(parent)
        }
    }

    /// The three static axes in leading, trailing, then bottom reading order.
    var elements: [AKHistoryChartElement] { [leading, trailing, bottom] }

    /// Updates the text and positions of the chart axes without exposing drawn tick text.
    /// - Parameters:
    ///   - labels: The shared plain-text descriptions of the scales and dates.
    ///   - plot: The plotted data area in the chart's coordinates.
    ///   - bounds: The chart region reserved for this plot and its axis labels.
    func update(_ labels: ChartAxisLabels, plot: NSRect, in bounds: NSRect) {
        leading.setAccessibilityLabel(labels.leading)
        trailing.setAccessibilityLabel(labels.trailing)
        bottom.setAccessibilityLabel(labels.bottom)
        leading.setAccessibilityFrameInParentSpace(NSRect(
            x: bounds.minX, y: plot.minY, width: max(1, plot.minX - bounds.minX), height: plot.height
        ))
        trailing.setAccessibilityFrameInParentSpace(NSRect(
            x: plot.maxX, y: plot.minY, width: max(1, bounds.maxX - plot.maxX), height: plot.height
        ))
        bottom.setAccessibilityFrameInParentSpace(NSRect(
            x: plot.minX, y: plot.maxY, width: plot.width, height: max(1, bounds.maxY - plot.maxY)
        ))
    }
}

// MARK: - History chart

/// The song history graph: score line plus accuracy bars, in native AppKit. The rows under
/// it are real, accessible values; the graph is labelled and its bars are native buttons.
@MainActor
final class AKSongHistoryChart: NSView {
    private let rows: [ScoreHistoryEntry]
    private let instrument: Instrument
    private let currentSeason: Int?
    private let select: (ScoreHistoryEntry) -> Void
    private lazy var axes = AKHistoryChartAxes(parent: self, identifier: "fst.song-detail.history.chart")
    private let detail = NSView()
    private var detailRow: AKSongHistoryRow?
    private var selection: ScoreHistoryEntry?
    private var buttons: [AKSongButton] = []
    private var height: NSLayoutConstraint!
    private var scoreTop: Double { max(1, Double(rows.map(\.newScore).max() ?? 0) * 1.1) }

    /// - Parameters:
    ///   - rows: The currently paged chronological score history.
    ///   - instrument: The chart to name in accessibility.
    ///   - firstIndex: The first visible row's stable index in the chronological series.
    ///   - selected: The last selected score, if any.
    ///   - currentSeason: The catalogue's current season.
    ///   - select: Publishes a native bar selection to the page.
    init(rows: [ScoreHistoryEntry], instrument: Instrument, firstIndex: Int = 0, selected: ScoreHistoryEntry? = nil,
         currentSeason: Int? = nil, select: @escaping (ScoreHistoryEntry) -> Void = { _ in }) {
        self.rows = rows
        self.instrument = instrument
        self.currentSeason = currentSeason
        self.select = select
        selection = selected
        super.init(frame: .zero)
        height = heightAnchor.constraint(equalToConstant: 150)
        height.isActive = true
        setAccessibilityIdentifier("fst.song-detail.history.chart")
        setAccessibilityRole(.image)
        setAccessibilityLabel("\(instrument.label) score and accuracy history")
        setAccessibilityValue(rows.isEmpty ? "No scores" : rows.map {
            "\($0.displayDate.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? $0.changedAt): \($0.newScore.formatted()), \(SongScoreHistoryModel.accuracyPercent($0).formatted()) percent"
        }.joined(separator: "; "))
        setAccessibilityElement(true)
        detail.setAccessibilityElement(false)
        detail.translatesAutoresizingMaskIntoConstraints = false
        addSubview(detail)
        NSLayoutConstraint.activate([
            detail.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            detail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            detail.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        buttons = rows.enumerated().map { index, entry in
            let button = AKSongButton(title: "", action: { [weak self] in self?.choose(entry) })
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.setAccessibilityIdentifier("fst.song-detail.history.bar.\(firstIndex + index)")
            button.setAccessibilityLabel("\(SongScoreHistoryChartMath.dateLabel(entry)), score \(entry.newScore.formatted()), accuracy \(SongScoreHistoryModel.accuracyPercent(entry).formatted()) percent")
            button.setAccessibilityRole(.button)
            button.setAccessibilityElement(true)
            button.setAccessibilityHelp("Shows score details")
            addSubview(button)
            return button
        }
        updateSelection()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    /// Chooses a real bar through click, keyboard or its native accessibility action.
    /// - Parameter entry: The score represented by this bar.
    private func choose(_ entry: ScoreHistoryEntry) {
        selection = entry
        updateSelection()
        select(entry)
    }

    private func updateSelection() {
        if let selection {
            if let detailRow {
                detailRow.update(selection)
            } else {
                let row = AKSongHistoryRow(selection, index: -1, currentSeason: currentSeason, detail: true)
                detailRow = row
                AKLayout.pin(row, in: detail)
            }
            detail.isHidden = false
        } else {
            detail.isHidden = true
            height.constant = 150
        }
        for (index, button) in buttons.enumerated() { button.setAccessibilitySelected(rows[index] == selection) }
        updateAxes()
        var children: [Any] = axes.elements
        children.append(contentsOf: buttons)
        if selection != nil, let detailRow { children.append(detailRow) }
        setAccessibilityChildren(children)
        setAccessibilityChildrenInNavigationOrder(children.compactMap { $0 as? any NSAccessibilityElementProtocol })
        needsDisplay = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if selection != nil {
            let measured = detailRow?.fittingSize.height ?? 0
            height.constant = max(198, 150 + max(48, measured) + 16)
        }
        updateAxes()
        let plot = plotRect
        guard !rows.isEmpty else { return }
        let width = plot.width / CGFloat(rows.count)
        for (index, button) in buttons.enumerated() {
            button.frame = NSRect(x: plot.minX + CGFloat(index) * width, y: plot.minY, width: width, height: plot.height)
        }
    }

    private var plotRect: NSRect {
        NSRect(x: 12, y: 12, width: max(0, bounds.width - 24), height: max(0, min(150, bounds.height) - 30))
    }

    private func updateAxes() {
        let dates = rows.map(SongScoreHistoryChartMath.dateLabel)
        axes.update(ChartAxisLabels(
            leading: "Score scale, 0 to \(SongScoreHistoryChartMath.scoreAxisLabel(scoreTop))",
            trailing: "Accuracy scale, 0% to 100%",
            bottom: "Dates" + (dates.isEmpty ? "" : ", " + ChartAxisLabels.span(dates.first, dates.last))
        ), plot: plotRect, in: NSRect(x: 0, y: 0, width: bounds.width, height: min(150, bounds.height)))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !rows.isEmpty, bounds.width > 24, bounds.height > 24 else { return }
        let plot = plotRect
        let highest = CGFloat(scoreTop)
        let step = plot.width / CGFloat(rows.count)
        let center = { (index: Int) in plot.minX + (CGFloat(index) + 0.5) * step }
        let y = { (score: Int) in plot.maxY - CGFloat(score) / highest * plot.height }
        let labels = rows.map(SongScoreHistoryChartMath.dateLabel)
        let font = NSFont.preferredFont(forTextStyle: .caption1)
        let widths = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }
        let lefts = HistoryChartWindow.dateLabelLefts(centres: rows.indices.map { center($0) }, widths: widths, in: bounds, gap: 6)
        for (index, row) in rows.enumerated() {
            let width = min(28, step * 0.6)
            let amount = CGFloat(SongScoreHistoryModel.accuracyPercent(row)) / 100
            let rect = NSRect(x: center(index) - width / 2, y: plot.maxY - plot.height * amount, width: width, height: plot.height * amount)
            let rgb = SongScoreHistoryChartMath.accuracyRGB(SongScoreHistoryModel.accuracyPercent(row))
            (SongScoreHistoryModel.isGold(row) ? BrandTokens.gold.nsColor
                : NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)).withAlphaComponent(0.5).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            if selection == row {
                NSColor.labelColor.setStroke()
                let outline = NSBezierPath(roundedRect: rect.insetBy(dx: -2, dy: -2), xRadius: 4, yRadius: 4)
                outline.lineWidth = 2
                outline.stroke()
            }
            if let left = lefts[index] {
                (labels[index] as NSString).draw(at: NSPoint(x: left, y: plot.maxY + 2), withAttributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
            }
        }
        let line = NSBezierPath()
        for (index, row) in rows.enumerated() {
            let point = NSPoint(x: center(index), y: y(row.newScore))
            if index == 0 { line.move(to: point) } else { line.line(to: point) }
        }
        NSColor.labelColor.setStroke()
        line.lineWidth = 2
        line.stroke()
        for (index, row) in rows.enumerated() {
            let rect = NSRect(x: center(index) - 3, y: y(row.newScore) - 3, width: 6, height: 6)
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
    }
}
#endif
