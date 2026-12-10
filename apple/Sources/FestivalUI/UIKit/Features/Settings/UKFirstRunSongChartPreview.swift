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
    private var chart: UKScoreHistoryChartView?
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var visibleEntries: [ScoreHistoryEntry] = []
    private var selectedID: String?
    private var visibleCount = 0
    private var active = false
    private var playbackTask: Task<Void, Never>?
    private var playbackEpoch: ContinuousClock.Instant?
    private var playbackTick = 0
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
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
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
        FirstRunDemoMetrics(minimumHeight: 180, minimumWidth: 220, preferredHeight: 300, fit: .reflow)
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: showsSelection ? 208 : 180,
            minimumWidth: 220, preferredHeight: 300, fit: .reflow
        )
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
            reservedBelow: showsSelection ? 48 : 0
        )
        let countChanged = layout.visibleCount != visibleCount
        visibleCount = layout.visibleCount
        visibleEntries = Array(all.suffix(visibleCount))
        let selection = showsSelection ? selectedID : nil
        selectedID = visibleEntries.contains(where: { $0.changedAt == selection })
            ? selection : visibleEntries.first?.changedAt
        rebuildChart(layout: layout)
        if countChanged { rearmPlayback() }
        refreshPlayback()
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        self.active = active
        refreshPlayback()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        card.frame = bounds
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPlayback()
    }

    private func rebuildChart(layout: UKScoreHistoryChartView.DemoLayout) {
        let previousSelection = showsSelection ? selectedID : nil
        let graph = UIView()
        graph.clipsToBounds = false
        let chart = UKScoreHistoryChartView(
            rows: visibleEntries, instrument: .lead, chartWidth: max(0, stage.size.width - 28),
            reservesPager: false, currentSeason: nil,
            configuration: .demo(.init(
                plotHeight: layout.plotHeight, visibleCount: visibleEntries.count,
                titles: layout.titles, tickLevel: layout.tickLevel,
                selectionStyle: showsSelection ? .stroke : .dim
            ))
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
        } else if showsSelection {
            chart.applyDemoSelection(0)
        }
        setNeedsLayout()
        layoutIfNeeded()
    }

    private func refreshPlayback(sceneActive: Bool? = nil) {
        guard showsSelection else { return }
        let foreground = sceneActive ?? (window?.windowScene?.activationState == .foregroundActive)
        let running = FirstRunDemoTickerPolicy.runs(
            active: active && foreground, enabled: visibleEntries.count >= 2, constrained: false,
            reduceMotion: stage.reduceMotion || UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground,
            opaque: UKAccessibility.cardIsOpaque
        )
        if running {
            startPlaybackIfNeeded()
        } else {
            playbackTask?.cancel()
            playbackTask = nil
            playbackEpoch = nil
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
        playbackEpoch = ContinuousClock.now
        playbackTick = 0
        playbackTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                self.playbackTick += 1
                guard let epoch = self.playbackEpoch else { return }
                let target = epoch.advanced(by: .milliseconds(2_500 * self.playbackTick))
                do { try await Task.sleep(until: target, tolerance: .milliseconds(8), clock: .continuous) }
                catch { return }
                guard !Task.isCancelled else { return }
                await self.advanceSelection()
            }
        }
    }

    private func rearmPlayback() {
        playbackTask?.cancel()
        playbackTask = nil
        playbackEpoch = nil
        if active, visibleEntries.count >= 2 { startPlaybackIfNeeded() }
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
        let current = visibleEntries.firstIndex(where: { $0.changedAt == selectedID }) ?? 0
        let next = (current + 1) % visibleEntries.count
        selectedID = visibleEntries[next].changedAt
        chart.applyDemoSelection(next)
        let inAnimator = UIViewPropertyAnimator(
            duration: FirstRunDemoTiming.barSelectQuickFadeSeconds, timingParameters: fade
        )
        inAnimator.addAnimations { chart.demoDetail.alpha = 1 }
        swapAnimator = inAnimator
        inAnimator.startAnimation()
    }
}
#endif
