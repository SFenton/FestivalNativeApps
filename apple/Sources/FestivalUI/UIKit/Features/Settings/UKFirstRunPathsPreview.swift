#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Paths lesson

/// Interactive Song Info Paths lesson using the production selector menus and local paper chart.
final class UKFirstRunPathsPreview: UIView, UKFirstRunDemoHosting {
    private let selectorHolder = UIView()
    private let chart = UKFirstRunPathChartView()
    private let layout: () -> DeviceLayout
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var instrument: Instrument = .lead
    private var difficulty: PathDifficulty = .expert
    private var mode: PathViewMode = .image
    private var committedInstrument: Instrument = .lead
    private var committedDifficulty: PathDifficulty = .expert
    private var selectorRow: UIView?
    private var selectorHeight: CGFloat = 44
    private var active = false
    private var swapGeneration = 0
    private var pending: (Instrument, PathDifficulty)?
    private var observer: UKAccessibilityObserver?
    private var measuredBodyHeight: CGFloat?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// Creates the local, session-free lesson.
    init(layout: @escaping () -> DeviceLayout) {
        self.layout = layout
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        clipsToBounds = false
        accessibilityIdentifier = "fst.first-run.demo.songinfo-paths"
        selectorHolder.translatesAutoresizingMaskIntoConstraints = true
        chart.translatesAutoresizingMaskIntoConstraints = true
        addSubview(selectorHolder)
        addSubview(chart)
        chart.setSample(instrument: instrument, difficulty: difficulty)
        rebuildSelectors()
        observer = UKAccessibilityObserver { [weak self] in
            guard let self else { return }
            if UKAccessibility.cardIsOpaque || UKAccessibility.reduceMotion
                || DebugAnimationOverride.stillBackground {
                self.swapGeneration += 1
                self.commitPendingIfNeeded()
                self.chart.setSwappingContentAlpha(1)
            }
            self.chart.applyAccessibilityAppearance()
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: UKFirstRunPathsPreview, _) in self.rebuildSelectors()
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let scene = notification.object as? UIScene else { return }
                MainActor.assumeIsolated {
                    guard let self, let ownScene = self.window?.windowScene,
                          ObjectIdentifier(scene) == ObjectIdentifier(ownScene) else { return }
                    if name == UIScene.willDeactivateNotification {
                        self.swapGeneration += 1
                        self.commitPendingIfNeeded()
                        self.chart.setSwappingContentAlpha(1)
                    }
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { sceneObservers.forEach(NotificationCenter.default.removeObserver) }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        let accessibility = UKFont.isAccessibilitySize(traits)
        let selectors: CGFloat = accessibility ? 96 : 44
        return FirstRunDemoMetrics(
            minimumHeight: selectors + 8 + 104, minimumWidth: 220,
            preferredHeight: 300, fit: .reflow, interactive: true
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        Self.firstRunDemoMetrics(for: traitCollection)
    }

    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard width > 0 else { return nil }
        // Measure without touching live frames: this runs inside the shell's
        // viewDidLayoutSubviews, and a frame round-trip re-dirties layout forever.
        let target = CGSize(width: width, height: .greatestFiniteMagnitude)
        let selectors = ceil(
            selectorHolder.systemLayoutSizeFitting(
                target,
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
        )
        let measured = max(
            ceil(selectors + 8 + chart.minimumSampleHeight(at: width)),
            measuredBodyHeight ?? 0
        )
        return measured
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        let controls = selectorControls
        var items: [(UIView, TimeInterval)] = []
        if controls.indices.contains(0) { items.append((controls[0], 0)) }
        if controls.indices.contains(1) { items.append((controls[1], FirstRunMotion.staggerSeconds)) }
        items.append((chart, FirstRunMotion.staggerSeconds * 2))
        return items
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        view === chart ? 0 : min(8, max(0, selectorHolder.frame.maxY + 8))
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        rebuildSelectors()
        layoutContent()
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        self.active = active
        if !active {
            swapGeneration += 1
            commitPendingIfNeeded()
            chart.setSwappingContentAlpha(1)
        }
    }

    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool {
        selectorControls.contains { $0.point(inside: convert(point, to: $0), with: nil) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutContent()
    }

    private var selectorControls: [UIButton] {
        guard let row = selectorRow else { return [] }
        return row.subviewsRecursive().compactMap { $0 as? UIButton }.sorted { lhs, rhs in
            if lhs.accessibilityIdentifier?.contains(".instrument") == true { return true }
            if rhs.accessibilityIdentifier?.contains(".instrument") == true { return false }
            return lhs.accessibilityIdentifier?.contains(".difficulty") == true
        }
    }

    private func rebuildSelectors() {
        selectorRow?.removeFromSuperview()
        let row = UKSongPathsSelectorRow.make(
            instrument: instrument, difficulty: difficulty, mode: mode,
            instruments: [.lead, .bass, .drums, .vocals], songUsesKeyboardIcon: false,
            traits: traitCollection, layout: layout, includeView: true,
            allowedModes: [.image, .text],
            identifierPrefix: "fst.first-run.demo.songinfo-paths"
        ) { [weak self] choice in
            guard let self else { return }
            switch choice {
            case let .instrument(value): self.choose(instrument: value, difficulty: self.difficulty)
            case let .difficulty(value): self.choose(instrument: self.instrument, difficulty: value)
            case let .mode(value): self.choose(mode: value)
            }
        }
        row.translatesAutoresizingMaskIntoConstraints = false
        selectorHolder.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: selectorHolder.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: selectorHolder.trailingAnchor),
            row.topAnchor.constraint(equalTo: selectorHolder.topAnchor),
            row.bottomAnchor.constraint(equalTo: selectorHolder.bottomAnchor),
        ])
        selectorRow = row
        selectorHolder.accessibilityElements = selectorControls
        layoutContent()
    }

    private func layoutContent() {
        guard stage.size.width > 0, stage.size.height > 0 else {
            frame = bounds
            return
        }
        let target = CGSize(width: stage.size.width, height: .greatestFiniteMagnitude)
        selectorHeight = ceil(
            selectorHolder.systemLayoutSizeFitting(
                target,
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            ).height
        )
        selectorHolder.frame = CGRect(x: 0, y: 0, width: stage.size.width, height: selectorHeight)
        selectorHolder.layoutIfNeeded()
        selectorRow?.layoutIfNeeded()
        chart.frame = CGRect(
            x: 0, y: selectorHeight + 8, width: stage.size.width,
            height: max(0, stage.size.height - selectorHeight - 8)
        )
        measuredBodyHeight = ceil(
            selectorHeight + 8 + chart.minimumSampleHeight(at: stage.size.width)
        )
        chart.layoutIfNeeded()
        chart.setMode(mode)
        chart.setSample(instrument: committedInstrument, difficulty: committedDifficulty)
    }

    private func choose(mode: PathViewMode) {
        guard self.mode != mode else { return }
        self.mode = mode
        rebuildSelectors()
        chart.setMode(mode)
        measuredBodyHeight = nil
        layoutContent()
        if let focus = selectorControls.first(where: {
            $0.accessibilityIdentifier == "fst.first-run.demo.songinfo-paths.display"
        }) {
            UIAccessibility.post(notification: .layoutChanged, argument: focus)
        }
    }

    func choose(instrument: Instrument, difficulty: PathDifficulty) {
        guard self.instrument != instrument || self.difficulty != difficulty else { return }
        let changedInstrument = self.instrument != instrument
        self.instrument = instrument
        self.difficulty = difficulty
        rebuildSelectors()
        let focusID = changedInstrument
            ? "fst.first-run.demo.songinfo-paths.instrument"
            : "fst.first-run.demo.songinfo-paths.difficulty"
        if let focus = selectorControls.first(where: { $0.accessibilityIdentifier == focusID }) {
            UIAccessibility.post(notification: .layoutChanged, argument: focus)
        }
        pending = (instrument, difficulty)
        swapGeneration += 1
        let generation = swapGeneration
        if stage.reduceMotion || UKAccessibility.reduceMotion
            || UKAccessibility.cardIsOpaque || DebugAnimationOverride.stillBackground || !active {
            commitPendingIfNeeded()
            return
        }
        chart.fadeSwappingContent(alpha: 0, duration: 0.3) { [weak self] in
            guard let self, self.swapGeneration == generation else { return }
            self.commitPendingIfNeeded()
            self.chart.fadeSwappingContent(alpha: 1, duration: 0.3, completion: nil)
        }
    }

    private func commitPendingIfNeeded() {
        guard let pending else { return }
        committedInstrument = pending.0
        committedDifficulty = pending.1
        chart.setSample(instrument: committedInstrument, difficulty: committedDifficulty)
        self.pending = nil
    }
}

// MARK: - Paper chart

/// Opaque paper pane containing deterministic, whole-path-staff examples.
final class UKFirstRunPathChartView: UIView {
    private let paperTitle = UKLabel("Example path", style: .caption1, weight: .semibold, lines: 0)
    private let selectionLabel = UKLabel("Lead · Expert", style: .caption1, lines: 0)
    private let staffView = UKFirstRunPathStaffView()
    private let textStack = UIStackView()
    private lazy var bottomFade = UKEdgeFadeMask(view: staffView)
    private var instrument: Instrument = .lead
    private var difficulty: PathDifficulty = .expert
    private var mode: PathViewMode = .image
    private var activationCards: [UKPathActivationCardView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .white
        layer.cornerCurve = .continuous
        layer.cornerRadius = 16
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityLabel = "Example path"
        accessibilityIdentifier = "fst.first-run.demo.songinfo-paths.chart"
        accessibilityValue = "Lead, Expert"
        for label in [paperTitle, selectionLabel] {
            label.textColor = UIColor(white: 0.09, alpha: 1)
            label.isAccessibilityElement = false
        }
        selectionLabel.textAlignment = .left
        textStack.axis = .vertical
        textStack.spacing = 8
        textStack.alignment = .fill
        textStack.accessibilityIdentifier =
            "fst.first-run.demo.songinfo-paths.activations"
        for view in [paperTitle, selectionLabel, staffView, textStack] {
            addSubview(view)
        }
        rebuildActivationCards()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitAccessibilityContrast.self]) {
            (self: UKFirstRunPathChartView, _) in self.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset: CGFloat = 14
        let width = max(0, bounds.width - inset * 2)
        let titleHeight = ceil(paperTitle.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        ).height)
        let selectionHeight = ceil(selectionLabel.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        ).height)
        paperTitle.frame = CGRect(x: inset, y: 10, width: width, height: titleHeight)
        selectionLabel.frame = CGRect(
            x: inset, y: paperTitle.frame.maxY + 2, width: width, height: selectionHeight
        )
        let top = selectionLabel.frame.maxY + 8
        let available = max(0, bounds.height - top)
        if mode == .text {
            staffView.isHidden = true
            textStack.isHidden = false
            layoutActivationCards(width: width, availableHeight: available, top: top)
        } else {
            staffView.isHidden = false
            textStack.isHidden = true
            staffView.frame = CGRect(x: inset, y: top, width: width, height: available)
        }
        applyAccessibilityAppearance()
    }

    func setSample(instrument: Instrument, difficulty: PathDifficulty) {
        self.instrument = instrument
        self.difficulty = difficulty
        selectionLabel.text = "\(instrument.label) · \(difficulty.label)"
        accessibilityValue = "\(instrument.label), \(difficulty.label)"
        staffView.apply(instrument: instrument, difficulty: difficulty)
        rebuildActivationCards()
        setNeedsLayout()
    }

    func setMode(_ mode: PathViewMode) {
        guard self.mode != mode else { return }
        self.mode = mode
        isAccessibilityElement = mode != .text
        accessibilityTraits = mode == .text ? [] : .image
        accessibilityLabel = mode == .text ? nil : "Example path"
        accessibilityValue = mode == .text
            ? nil
            : "\(instrument.label), \(difficulty.label)"
        textStack.accessibilityElementsHidden = mode != .text
        rebuildActivationCards()
        setNeedsLayout()
    }

    /// Height for the title, selection and one complete staff at `width`.
    func minimumSampleHeight(at width: CGFloat) -> CGFloat {
        let inset: CGFloat = 14
        let contentWidth = max(0, width - inset * 2)
        let title = ceil(paperTitle.sizeThatFits(
            CGSize(width: contentWidth, height: .greatestFiniteMagnitude)
        ).height)
        let selection = ceil(selectionLabel.sizeThatFits(
            CGSize(width: contentWidth, height: .greatestFiniteMagnitude)
        ).height)
        let staffTop = 10 + title + 2 + selection + 8
        if mode == .text {
            let cardHeight = activationCards.map {
                ceil(UKSelfSizing.fittingHeight(of: $0, width: contentWidth))
            }.max() ?? 120
            return max(104, ceil(staffTop + cardHeight + 8))
        }
        return max(104, ceil(staffTop + 36 + 8))
    }

    func fadeSwappingContent(alpha: CGFloat, duration: TimeInterval, completion: (() -> Void)?) {
        let curve = UICubicTimingParameters(
            controlPoint1: CGPoint(x: 0.25, y: 0.1),
            controlPoint2: CGPoint(x: 0.25, y: 1)
        )
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: curve)
        animator.addAnimations {
            self.staffView.alpha = alpha
            self.textStack.alpha = alpha
            self.selectionLabel.alpha = alpha
        }
        animator.addCompletion { if $0 == .end { completion?() } }
        animator.startAnimation()
    }

    func setSwappingContentAlpha(_ alpha: CGFloat) {
        staffView.layer.removeAllAnimations()
        textStack.layer.removeAllAnimations()
        selectionLabel.layer.removeAllAnimations()
        staffView.alpha = alpha
        textStack.alpha = alpha
        selectionLabel.alpha = alpha
    }

    func applyAccessibilityAppearance() {
        staffView.highContrast = UKAccessibility.hardEdge(traitCollection)
        if mode == .text || UKAccessibility.hardEdge(traitCollection) {
            bottomFade.remove()
            return
        }
        let count = FirstRunPathSample.staffCount(
            chartHeight: Double(staffView.bounds.height),
            staffTop: Double(0)
        )
        let bottom = CGFloat(count) * 36 + CGFloat(max(0, count - 1)) * 22
        let start = max(bottom + 4, staffView.bounds.height - 48)
        bottomFade.apply(stops: [(start, 1), (staffView.bounds.height, 0)])
        bottomFade.layout()
        staffView.setNeedsDisplay()
    }

    private func rebuildActivationCards() {
        activationCards.forEach { $0.removeFromSuperview() }
        activationCards = FirstRunPathSample.activations(
            instrument: instrument, difficulty: difficulty
        ).map {
            UKPathActivationCardView(
                row: $0,
                identifierPrefix: "fst.first-run.demo.songinfo-paths.activation"
            )
        }
        activationCards.forEach {
            $0.isHidden = mode != .text
            textStack.addArrangedSubview($0)
        }
    }

    private func layoutActivationCards(
        width: CGFloat, availableHeight: CGFloat, top: CGFloat
    ) {
        var required: CGFloat = 0
        var visibleCount = 0
        for card in activationCards {
            let height = ceil(UKSelfSizing.fittingHeight(of: card, width: width))
            let withSpacing = height + (visibleCount > 0 ? 8 : 0)
            if visibleCount > 0, required + withSpacing > availableHeight {
                break
            }
            required += withSpacing
            visibleCount += 1
        }
        visibleCount = max(1, min(visibleCount, activationCards.count))
        for (index, card) in activationCards.enumerated() {
            card.isHidden = index >= visibleCount
        }
        textStack.frame = CGRect(
            x: 14, y: top, width: width,
            height: min(availableHeight, required)
        )
        textStack.layoutIfNeeded()
    }
}

// MARK: - Staff drawing

private final class UKFirstRunPathStaffView: UIView {
    private var instrument: Instrument = .lead
    private var difficulty: PathDifficulty = .expert
    var highContrast = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func apply(instrument: Instrument, difficulty: PathDifficulty) {
        self.instrument = instrument
        self.difficulty = difficulty
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let count = FirstRunPathSample.staffCount(chartHeight: Double(bounds.height), staffTop: 0)
        let dark = UIColor(white: 0.09, alpha: 1).cgColor
        let divider = (highContrast ? UIColor(white: 0.09, alpha: 1) : UIColor(white: 0.47, alpha: 1)).cgColor
        let lane = (highContrast ? UIColor(white: 0.47, alpha: 1) : UIColor(white: 0.72, alpha: 1)).cgColor
        for row in 0..<count {
            let y = CGFloat(row * 58)
            let staff = CGRect(x: 0, y: y, width: bounds.width, height: 36)
            let sample = FirstRunPathSample.staff(index: row, instrument: instrument, difficulty: difficulty)
            UIColor(red: 46 / 255, green: 204 / 255, blue: 113 / 255, alpha: 0.22).setFill()
            let band = CGRect(
                x: staff.minX + staff.width * CGFloat(sample.bandMeasure) / 4,
                y: staff.minY, width: staff.width / 4, height: staff.height
            )
            UIRectFill(band)
            context.setStrokeColor(dark)
            context.setLineWidth(1)
            context.move(to: CGPoint(x: band.minX, y: band.minY))
            context.addLine(to: CGPoint(x: band.minX, y: band.maxY))
            context.strokePath()
            for measure in 0...4 {
                let x = staff.minX + staff.width * CGFloat(measure) / 4
                context.setStrokeColor(divider)
                context.setLineWidth(1)
                context.move(to: CGPoint(x: x, y: staff.minY))
                context.addLine(to: CGPoint(x: x, y: staff.maxY))
                context.strokePath()
            }
            for fret in 0..<5 {
                let yy = staff.minY + staff.height * CGFloat(fret) / 4
                context.setStrokeColor(lane)
                context.setLineWidth(1)
                context.move(to: CGPoint(x: staff.minX, y: yy))
                context.addLine(to: CGPoint(x: staff.maxX, y: yy))
                context.strokePath()
            }
            for note in sample.notes {
                let point = FirstRunPathSample.notePoint(
                    for: note, width: Double(staff.width), height: Double(staff.height),
                    glyphRadius: 3.5
                )
                let x = staff.minX + CGFloat(point.x)
                let y = staff.minY + CGFloat(point.y)
                let color = Self.fretColors[note.lane]
                color.setFill()
                context.setFillColor(color.cgColor)
                context.setStrokeColor(dark)
                context.setLineWidth(1)
                if note.isStar {
                    let path = Self.star(center: CGPoint(x: x, y: y), outer: 3.5, inner: 1.6)
                    context.addPath(path.cgPath)
                } else {
                    context.addEllipse(in: CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5))
                }
                context.drawPath(using: .fillStroke)
            }
        }
    }

    private static let fretColors: [UIColor] = [
        UIColor(red: 46 / 255, green: 204 / 255, blue: 113 / 255, alpha: 1),
        UIColor(red: 231 / 255, green: 76 / 255, blue: 60 / 255, alpha: 1),
        UIColor(red: 241 / 255, green: 196 / 255, blue: 15 / 255, alpha: 1),
        UIColor(red: 52 / 255, green: 152 / 255, blue: 219 / 255, alpha: 1),
        UIColor(red: 230 / 255, green: 126 / 255, blue: 34 / 255, alpha: 1),
    ]

    private static func star(center: CGPoint, outer: CGFloat, inner: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        for index in 0..<10 {
            let radius = index.isMultiple(of: 2) ? outer : inner
            let angle = -CGFloat.pi / 2 + CGFloat(index) * .pi / 5
            let point = CGPoint(
                x: center.x + cos(angle) * radius,
                y: center.y + sin(angle) * radius
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.close()
        return path
    }
}

private extension UIView {
    func subviewsRecursive() -> [UIView] {
        [self] + subviews.flatMap { $0.subviewsRecursive() }
    }
}
#endif
