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
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var visibleEntries: [ScoreHistoryEntry] = []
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
        isUserInteractionEnabled = showsSelection
        isAccessibilityElement = false
        accessibilityElementsHidden = !showsSelection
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
        sceneObservers.forEach(NotificationCenter.default.removeObserver)
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        let layout = UKScoreHistoryChartView.demoLayout(
            rows: FirstRunDemoPool.chartHistory(now: Date()),
            size: CGSize(width: 220, height: 0), traits: traits
        )
        return FirstRunDemoMetrics(
            minimumHeight: ceil(layout.minimumHeight),
            minimumWidth: 220, preferredHeight: 300, fit: .reflow
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        let width: CGFloat = showsSelection ? 360 : 220
        let layout = UKScoreHistoryChartView.demoLayout(
            rows: FirstRunDemoPool.chartHistory(now: presentationDate),
            size: CGSize(width: width, height: 0), traits: traitCollection,
            includesDetail: showsSelection
        )
        return FirstRunDemoMetrics(
            minimumHeight: ceil(layout.minimumHeight),
            minimumWidth: width, preferredHeight: 300, fit: .reflow,
            interactive: showsSelection
        )
    }

    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard width > 0 else { return nil }
        let layout = UKScoreHistoryChartView.demoLayout(
            rows: FirstRunDemoPool.chartHistory(now: presentationDate),
            size: CGSize(width: width, height: 0), traits: traitCollection,
            includesDetail: showsSelection
        )
        return ceil(layout.minimumHeight)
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
        card.frame = bounds
        let all = FirstRunDemoPool.chartHistory(now: presentationDate)
        let layout = UKScoreHistoryChartView.demoLayout(
            rows: all, size: stage.size, traits: traitCollection,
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
            rows: visibleEntries, instrument: .lead, chartWidth: max(0, stage.size.width - 28),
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
        NSLayoutConstraint.activate([
            chart.leadingAnchor.constraint(equalTo: graph.leadingAnchor, constant: 14),
            chart.trailingAnchor.constraint(equalTo: graph.trailingAnchor, constant: -14),
            chart.topAnchor.constraint(equalTo: graph.topAnchor, constant: 14),
            chart.bottomAnchor.constraint(equalTo: graph.bottomAnchor, constant: -14),
        ])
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
