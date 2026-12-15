#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Chart lessons

/// The canonical Score History chart in its single-page guide configuration.
final class UKFirstRunSongChartPreview: UIView, UKFirstRunDemoHosting {
    private let slideID: String
    private let showsSelection: Bool
    private let presentationDate = Date()
    private let card = UKGroupSectionView(rows: .flush(separatorInset: 14))
    private let adjustableElement = UKFirstRunBarSelectAccessibilityView()
    private var chart: UKScoreHistoryChartView?
    private var selector: UKInstrumentSelectorView?
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var visibleEntries: [ScoreHistoryEntry] = []
    private var selectedInstrument: Instrument = .lead
    private var selectedID: String?
    private var visibleCount = 0
    private var active = false
    private var playbackPaused = false
    private var playbackStoppedByUser = false
    private var playbackTask: Task<Void, Never>?
    private var playbackDeadline = FirstRunDemoPausableDeadline(
        interval: FirstRunDemoTiming.barSelectInterval
    )
    private var playbackRunStarted: ContinuousClock.Instant?
    private var swapAnimator: UIViewPropertyAnimator?
    private var observer: UKAccessibilityObserver?
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// Creates the chart or bar-selection lesson.
    init?(slideID: String) {
        switch slideID {
        case "songinfo-chart":
            showsSelection = false
        case "songinfo-bar-select":
            showsSelection = true
        default:
            return nil
        }
        self.slideID = slideID
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        clipsToBounds = true
        isUserInteractionEnabled = true
        isAccessibilityElement = false
        accessibilityElementsHidden = false
        if showsSelection {
            adjustableElement.accessibilityLabel = "Score history"
            adjustableElement.accessibilityTraits = .adjustable
            adjustableElement.accessibilityIdentifier =
                "fst.first-run.demo.songinfo-bar-select.adjustable"
            adjustableElement.onIncrement = { [weak self] in self?.selectAdjusted(by: 1) }
            adjustableElement.onDecrement = { [weak self] in self?.selectAdjusted(by: -1) }
            addSubview(adjustableElement)
        }
        accessibilityIdentifier = "fst.first-run.demo.\(slideID)"
        card.accessibilityIdentifier = "fst.first-run.demo.\(slideID).card"
        card.translatesAutoresizingMaskIntoConstraints = true
        addSubview(card)
        observer = UKAccessibilityObserver { [weak self] in self?.refreshPlayback() }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshVisibleInstruments()
            }
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let scene = notification.object as? UIScene else { return }
                MainActor.assumeIsolated {
                    guard let self, let ownScene = self.window?.windowScene,
                          ObjectIdentifier(scene) == ObjectIdentifier(ownScene) else { return }
                    self.refreshPlayback(sceneActive: name == UIScene.didActivateNotification)
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        playbackTask?.cancel()
        settingsObserver.map(NotificationCenter.default.removeObserver)
        sceneObservers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Publishes shared chart metrics plus interactive accessibility for the guide host.
    ///
    /// - Parameter traits: Typography traits used to measure the chart.
    /// - Returns: Minimum dimensions and the guide's interactive policy.
    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        let layout = UKScoreHistoryChartView.demoLayout(
            rows: FirstRunDemoPool.chartHistory(now: Date()),
            size: CGSize(width: 220, height: 0), traits: traits
        )
        return FirstRunDemoMetrics(
            minimumHeight: ceil(layout.minimumHeight),
            minimumWidth: 220, preferredHeight: 300, fit: .reflow, interactive: true
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        let width: CGFloat = showsSelection ? 360 : 220
        let layout = UKScoreHistoryChartView.demoLayout(
            rows: FirstRunDemoPool.chartHistory(
                for: selectedInstrument, now: presentationDate
            ),
            size: CGSize(width: width, height: 0), traits: traitCollection,
            includesDetail: showsSelection
        )
        let selectorChrome: CGFloat = showsSelection ? 0 : 44 + 8
        return FirstRunDemoMetrics(
            minimumHeight: ceil(layout.minimumHeight + selectorChrome),
            minimumWidth: width, preferredHeight: 300, fit: .reflow,
            interactive: true
        )
    }

    /// Measures the complete chart and, for the instrument lesson, its selector row.
    ///
    /// - Parameter width: Available guide-body width.
    /// - Returns: Complete body height, or nil for an invalid width.
    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard width > 0 else { return nil }
        let layout = UKScoreHistoryChartView.demoLayout(
            rows: FirstRunDemoPool.chartHistory(
                for: selectedInstrument, now: presentationDate
            ),
            size: CGSize(width: width, height: 0), traits: traitCollection,
            includesDetail: showsSelection
        )
        guard !showsSelection else { return ceil(layout.minimumHeight) }
        let selectorChrome: CGFloat = traitCollection.preferredContentSizeCategory
            .isAccessibilityCategory ? 44 + 10
            : (stage.size.height >= 200 ? 64 + 12 : 44 + 8)
        return ceil(layout.minimumHeight + selectorChrome)
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        var items: [(view: UIView, delay: TimeInterval)] = [(card, 0)]
        if let chart { items.append((chart, 0)) }
        return items
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        min(12, max(0, card.bounds.height - 14))
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        if !showsSelection,
           !visibleInstruments.contains(selectedInstrument),
           let first = visibleInstruments.first {
            selectedInstrument = first
        }
        card.frame = bounds
        let all = FirstRunDemoPool.chartHistory(
            for: selectedInstrument, now: presentationDate
        )
        let chartBudget = max(0, stage.size.height - selectorChrome)
        let layout = UKScoreHistoryChartView.demoLayout(
            rows: all,
            size: CGSize(width: stage.size.width, height: chartBudget),
            traits: traitCollection,
            includesDetail: showsSelection
        )
        let countChanged = layout.visibleCount != visibleCount
        visibleCount = layout.visibleCount
        visibleEntries = Array(all.suffix(visibleCount))
        let selection = showsSelection ? selectedID : nil
        selectedID = FirstRunDemoSelection.resolve(
            selected: selection, visible: visibleEntries.map(\.changedAt)
        )
        rebuildChart(layout: layout)
        if countChanged { rearmPlayback() }
        refreshPlayback()
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        if active && !self.active {
            playbackStoppedByUser = false
            playbackDeadline.rearm()
        }
        self.active = active
        refreshPlayback()
    }

    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        refreshPlayback()
    }

    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool { false }

    override func layoutSubviews() {
        super.layoutSubviews()
        card.frame = bounds
        adjustableElement.frame = bounds
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPlayback()
    }

    private func rebuildChart(layout: UKScoreHistoryChartView.DemoLayout) {
        swapAnimator?.stopAnimation(true)
        swapAnimator = nil
        chart?.demoDetail.alpha = 1
        let previousSelection = showsSelection ? selectedID : nil
        let graph = UIView()
        graph.clipsToBounds = false
        let chart = UKScoreHistoryChartView(
            rows: visibleEntries, instrument: selectedInstrument,
            chartWidth: max(0, stage.size.width - 28),
            reservesPager: false, currentSeason: nil,
            configuration: .demo(.init(
                plotHeight: layout.plotHeight, visibleCount: visibleEntries.count,
                titles: layout.titles, tickLevel: layout.tickLevel,
                selectionStyle: showsSelection ? .stroke : .dim,
                axisFont: layout.axisFont
            )),
            interactive: showsSelection,
            onDemoSelect: { [weak self] in self?.selectManually($0) },
            traits: traitCollection
        )
        chart.translatesAutoresizingMaskIntoConstraints = false
        chart.accessibilityIdentifier = "fst.first-run.demo.\(slideID).chart"
        chart.accessibilityElementsHidden = true
        chart.applyDemoIdentifiers(prefix: "fst.first-run.demo.\(slideID)")
        graph.addSubview(chart)
        var chartConstraints = [
            chart.leadingAnchor.constraint(equalTo: graph.leadingAnchor, constant: 14),
            chart.trailingAnchor.constraint(equalTo: graph.trailingAnchor, constant: -14),
            chart.bottomAnchor.constraint(equalTo: graph.bottomAnchor, constant: -14),
        ]
        if showsSelection {
            chartConstraints.append(
                chart.topAnchor.constraint(equalTo: graph.topAnchor, constant: 14)
            )
            selector = nil
        } else {
            let sizing = selectorSizing
            let selector = UKInstrumentSelectorView(
                instruments: visibleInstruments,
                selected: selectedInstrument,
                required: true,
                look: .graph,
                buttonSize: sizing.button,
                iconSize: sizing.icon,
                identifier: "fst.first-run.demo.songinfo-chart"
            )
            selector.onSelect = { [weak self] instrument in
                guard let instrument else { return }
                self?.selectInstrument(instrument)
            }
            selector.translatesAutoresizingMaskIntoConstraints = false
            graph.addSubview(selector)
            NSLayoutConstraint.activate([
                selector.leadingAnchor.constraint(
                    equalTo: graph.leadingAnchor, constant: 14
                ),
                selector.trailingAnchor.constraint(
                    equalTo: graph.trailingAnchor, constant: -14
                ),
                selector.topAnchor.constraint(
                    equalTo: graph.topAnchor, constant: 14
                ),
                selector.heightAnchor.constraint(equalToConstant: sizing.button),
            ])
            chartConstraints.append(
                chart.topAnchor.constraint(
                    equalTo: selector.bottomAnchor, constant: sizing.gap
                )
            )
            self.selector = selector
        }
        NSLayoutConstraint.activate(chartConstraints)
        card.setRows([graph])
        self.chart = chart
        if let previousSelection,
           let index = visibleEntries.firstIndex(where: { $0.changedAt == previousSelection }) {
            chart.applyDemoSelection(index)
        } else if showsSelection, let last = visibleEntries.indices.last {
            chart.applyDemoSelection(last)
        }
        updateAccessibilityValue()
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// Current Settings-visible instruments, with the standard four-chart fallback.
    private var visibleInstruments: [Instrument] {
        let visible = Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
        return visible.isEmpty ? [.lead, .bass, .drums, .vocals] : visible
    }

    /// Selector geometry for the current stage's fit-ladder rung.
    private var selectorSizing: (button: CGFloat, icon: CGFloat, gap: CGFloat) {
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            return (44, 32, 10)
        }
        return stage.size.height < 200 ? (44, 32, 8) : (64, 48, 12)
    }

    /// Selector chrome reserved outside the chart's own measured height.
    private var selectorChrome: CGFloat {
        guard !showsSelection else { return 0 }
        let sizing = selectorSizing
        return sizing.button + sizing.gap
    }

    /// Reseeds the selector when Settings changes the visible chart set.
    private func refreshVisibleInstruments() {
        guard !showsSelection else { return }
        let instruments = visibleInstruments
        if !instruments.contains(selectedInstrument),
           let first = instruments.first {
            selectedInstrument = first
        }
        rebuildForInstrument(animated: false)
    }

    /// Updates the plotted instrument and announces the completed chart when VoiceOver runs.
    ///
    /// - Parameter instrument: Newly selected chart.
    private func selectInstrument(_ instrument: Instrument) {
        guard instrument != selectedInstrument else { return }
        selectedInstrument = instrument
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(
                notification: .announcement,
                argument: "\(instrument.label) score history"
            )
        }
        rebuildForInstrument(animated: true)
    }

    /// Rebuilds the chart on the selected instrument with a guide-appropriate cross-fade.
    ///
    /// - Parameter animated: Whether to cross-fade the instrument change.
    private func rebuildForInstrument(animated: Bool) {
        let duration = 0.18
        guard animated,
              let chart,
              !stage.reduceMotion,
              !UKAccessibility.reduceMotion,
              !DebugAnimationOverride.stillBackground else {
            firstRunDemoAvailableSizeDidChange(stage)
            return
        }
        UIView.animate(withDuration: duration / 2, animations: { chart.alpha = 0 }) {
            [weak self] _ in
            guard let self else { return }
            self.firstRunDemoAvailableSizeDidChange(self.stage)
            self.chart?.alpha = 0
            UIView.animate(withDuration: duration / 2) {
                self.chart?.alpha = 1
            }
        }
    }

    /// The instrument currently plotted by the interactive guide.
    var firstRunDemoSelectedInstrument: Instrument { selectedInstrument }

    private func refreshPlayback(sceneActive: Bool? = nil) {
        guard showsSelection else { return }
        let foreground = sceneActive ?? (window?.windowScene?.activationState == .foregroundActive)
        let running = FirstRunDemoTickerPolicy.runs(
            active: active && foreground && !playbackPaused && !playbackStoppedByUser,
            enabled: visibleEntries.count >= 2, constrained: false,
            reduceMotion: stage.reduceMotion || UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground,
            opaque: UKAccessibility.cardIsOpaque
        )
        if running {
            startPlaybackIfNeeded()
        } else {
            pausePlayback()
            swapAnimator?.stopAnimation(true)
            swapAnimator = nil
            chart?.demoDetail.alpha = 1
            if stage.reduceMotion || UKAccessibility.reduceMotion {
                selectedID = visibleEntries.first?.changedAt
                chart?.applyDemoSelection(0)
            }
        }
    }

    private func startPlaybackIfNeeded() {
        guard playbackTask == nil else { return }
        let started = ContinuousClock.now
        playbackRunStarted = started
        let remaining = playbackDeadline.remaining
        playbackTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var target = started.advanced(by: remaining)
            while !Task.isCancelled {
                do { try await Task.sleep(until: target, tolerance: .milliseconds(8), clock: .continuous) }
                catch { return }
                guard !Task.isCancelled else { return }
                self.playbackDeadline.rearm()
                self.playbackRunStarted = target
                target = target.advanced(by: FirstRunDemoTiming.barSelectInterval)
                await self.advanceSelection()
            }
        }
    }

    private func rearmPlayback() {
        pausePlayback()
        playbackDeadline.rearm()
        if active, visibleEntries.count >= 2 { startPlaybackIfNeeded() }
    }

    private func pausePlayback() {
        if let started = playbackRunStarted {
            playbackDeadline.pause(after: ContinuousClock.now - started)
        }
        playbackTask?.cancel()
        playbackTask = nil
        playbackRunStarted = nil
    }

    private func advanceSelection() async {
        guard let chart, visibleEntries.count >= 2 else { return }
        let fade = UICubicTimingParameters(
            controlPoint1: CGPoint(x: 0.25, y: 0.1),
            controlPoint2: CGPoint(x: 0.25, y: 1)
        )
        let out = UIViewPropertyAnimator(
            duration: FirstRunDemoTiming.barSelectQuickFadeSeconds, timingParameters: fade
        )
        out.addAnimations { chart.demoDetail.alpha = 0 }
        swapAnimator = out
        out.startAnimation()
        do {
            try await Task.sleep(for: FirstRunDemoTiming.barSelectSwapDelay)
        } catch {
            chart.demoDetail.alpha = 1
            return
        }
        guard !Task.isCancelled else {
            chart.demoDetail.alpha = 1
            return
        }
        let current = visibleEntries.firstIndex(where: { $0.changedAt == selectedID })
            ?? 0
        let next = (current + 1) % visibleEntries.count
        guard self.chart === chart else { return }
        selectedID = visibleEntries[next].changedAt
        chart.applyDemoSelection(next)
        let inAnimator = UIViewPropertyAnimator(
            duration: FirstRunDemoTiming.barSelectQuickFadeSeconds, timingParameters: fade
        )
        inAnimator.addAnimations { chart.demoDetail.alpha = 1 }
        swapAnimator = inAnimator
        inAnimator.startAnimation()
    }

    private func selectAdjusted(by offset: Int) {
        guard showsSelection, !visibleEntries.isEmpty else { return }
        let current = visibleEntries.firstIndex(where: { $0.changedAt == selectedID }) ?? 0
        selectManually(min(max(0, current + offset), visibleEntries.count - 1), announce: true)
    }

    func selectManually(_ index: Int, announce: Bool = false) {
        guard visibleEntries.indices.contains(index) else { return }
        playbackStoppedByUser = true
        pausePlayback()
        swapAnimator?.stopAnimation(true)
        swapAnimator = nil
        selectedID = visibleEntries[index].changedAt
        chart?.demoDetail.alpha = 1
        chart?.applyDemoSelection(index)
        updateAccessibilityValue()
        if announce || UIAccessibility.isVoiceOverRunning,
           let value = adjustableElement.accessibilityValue {
            UIAccessibility.post(notification: .announcement, argument: value)
        }
    }

    var firstRunDemoPlaybackStoppedByUser: Bool { playbackStoppedByUser }

    private func updateAccessibilityValue() {
        guard showsSelection else {
            adjustableElement.accessibilityValue = nil
            return
        }
        guard let index = visibleEntries.firstIndex(where: {
            $0.changedAt == selectedID
        }), visibleEntries.indices.contains(index) else {
            adjustableElement.accessibilityValue = "No score selected"
            return
        }
        let entry = visibleEntries[index]
        let date = SongScoreHistoryChartMath.dateLabel(entry)
        let season = entry.season.map {
            ScoreSeasonPill.spokenLabel(season: $0, current: false)
        } ?? "season not shown"
        let accuracy = entry.accuracy.map {
            "accuracy \(ScoreFormatting.accuracy($0)) percent"
        } ?? "accuracy not available"
        adjustableElement.accessibilityValue =
            "\(date), \(season), score \(entry.newScore.formatted()), \(accuracy)"
    }
}

private final class UKFirstRunBarSelectAccessibilityView: UIView {
    var onIncrement: (() -> Void)?
    var onDecrement: (() -> Void)?

    override func accessibilityIncrement() { onIncrement?() }
    override func accessibilityDecrement() { onDecrement?() }
}
#endif
