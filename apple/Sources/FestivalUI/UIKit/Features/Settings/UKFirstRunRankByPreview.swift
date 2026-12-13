#if os(iOS)
import FestivalCore
import UIKit

/// Interactive Rank By guide using the same checkmark rows as the production Sort picker.
@MainActor
final class UKFirstRunRankByPreview: UIView, UKFirstRunDemoHosting {
    private static let heading = "Rank By"
    private static let hint = "Choose how players are ranked."
    private static let exampleHint = "Example only. Doesn't change your leaderboards."
    private static let labels: [RankingMetric: String] = [
        .adjusted: "Adjusted Percentile",
        .weighted: "Popularity-Weighted Percentile",
        .fcrate: "FC Rate",
        .maxscore: "Max Score %",
    ]

    /// Horizontal clearance that keeps the heading's first glyph out of the stage's
    /// 20 pt continuous corner clip when the composition fills the stage height.
    private static let cornerClearance: CGFloat = 8

    private let content = UIView()
    private let formSection = UKFirstRunFormSectionView(
        title: heading,
        footer: hint,
        headerIdentifier:
            "fst.first-run.demo.leaderboards-experimental-metrics.heading",
        cardIdentifier:
            "fst.first-run.demo.leaderboards-experimental-metrics.card",
        footerIdentifier:
            "fst.first-run.demo.leaderboards-experimental-metrics.footer"
    )
    private var rows: [RankingMetric: UKRadioRow] = [:]
    private var rotation = FirstRunRankByRotation()
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var fit = FirstRunRankByFit.Result(
        showsHint: true, rowCount: 4, requiredHeight: 228, travel: 12
    )
    private var active = false
    private var playbackPaused = false
    private var pressed = false
    private var playbackTask: Task<Void, Never>?
    private var playbackAllowed = false
    private var accessibilityObserver: UKAccessibilityObserver?
    private nonisolated(unsafe) var sceneObservers: [NSObjectProtocol] = []
    private nonisolated(unsafe) var accessibilityObservers: [NSObjectProtocol] = []

    /// Creates the local, write-free experimental-metrics lesson.
    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        accessibilityIdentifier = "fst.first-run.demo.leaderboards-experimental-metrics.root"
        content.accessibilityIdentifier = "fst.first-run.demo.leaderboards-experimental-metrics"
        content.translatesAutoresizingMaskIntoConstraints = true
        addSubview(content)
        formSection.translatesAutoresizingMaskIntoConstraints = true
        content.addSubview(formSection)

        for metric in FirstRunRankByRotation.metrics {
            let row = UKRadioRow(
                title: Self.labels[metric] ?? metric.label,
                subtitle: nil,
                identifier: "fst.first-run.demo.leaderboards-experimental-metrics.\(metric.rawValue)",
                density: .compact
            )
            row.accessibilityHint = Self.exampleHint
            row.addAction(UIAction { [weak self, weak row] _ in
                guard let self, let row else { return }
                row.isHighlighted = true
                self.pressed = true
                self.refreshPlayback()
            }, for: .touchDown)
            row.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.select(metric)
                self.pressed = false
                self.refreshPlayback()
            }, for: .touchUpInside)
            for event: UIControl.Event in [.touchUpOutside, .touchCancel, .touchDragExit] {
                row.addAction(UIAction { [weak self, weak row] _ in
                    row?.isHighlighted = false
                    self?.pressed = false
                    self?.refreshPlayback()
                }, for: event)
            }
            rows[metric] = row
            row.translatesAutoresizingMaskIntoConstraints = true
            formSection.card.contentView.addSubview(row)
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in self?.refreshPlayback() }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                let sceneID = ObjectIdentifier(scene)
                MainActor.assumeIsolated {
                    guard let self, let ownScene = self.window?.windowScene,
                          ObjectIdentifier(ownScene) == sceneID else { return }
                    self.refreshPlayback(
                        sceneActive: name == UIScene.didActivateNotification
                    )
                }
            }
        }
        accessibilityObservers = [
            UIAccessibility.voiceOverStatusDidChangeNotification,
            UIAccessibility.switchControlStatusDidChangeNotification,
        ].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshPlayback() }
            }
        }
        updateSelection()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        playbackTask?.cancel()
        sceneObservers.forEach(NotificationCenter.default.removeObserver)
        accessibilityObservers.forEach(NotificationCenter.default.removeObserver)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPlayback()
    }

    override func didUpdateFocus(
        in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator
    ) {
        super.didUpdateFocus(in: context, with: coordinator)
        refreshPlayback()
    }

    // MARK: UKFirstRunDemoHosting

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: traits.preferredContentSizeCategory.isAccessibilityCategory ? 148 : 162,
            minimumWidth: 240, preferredHeight: 300, fit: .reflow, interactive: true
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        let full = measuredComposition(width: 240)
        let minimum = UKFont.isAccessibilitySize(traitCollection)
            ? full.heading + (full.rows.first ?? 44)
            : full.heading + full.rows.prefix(3).reduce(0, +)
        let preferred = full.fullHeight + 24
        return FirstRunDemoMetrics(
            minimumHeight: ceilToPixel(minimum),
            minimumWidth: 240,
            preferredHeight: ceilToPixel(preferred),
            fit: .reflow, interactive: true
        )
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        solveFit()
        layoutFit()
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        [(content, 0)]
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        view === content ? CGFloat(fit.travel) : 0
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        let becameActive = active && !self.active
        self.active = active
        if becameActive {
            rotation.reset(nowMilliseconds: nowMilliseconds())
            updateSelection()
        }
        refreshPlayback()
    }

    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        refreshPlayback()
    }

    /// Measures the complete Rank By form for accessibility-size scrolling.
    ///
    /// At standard text sizes, returns `nil` so the demo drops rows cleanly to fit the
    /// stage height instead of inflating a clipped scrolling viewport.
    ///
    /// - Parameter width: Offered demo width.
    /// - Returns: The full section height at accessibility text sizes, or `nil`.
    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        else { return nil }
        let outerWidth = width - 2 * Self.cornerClearance
        guard outerWidth > 0 else { return nil }
        let measured = measuredComposition(width: outerWidth)
        guard !measured.rows.isEmpty else { return nil }
        return ceil(measured.fullHeight)
    }

    func firstRunDemoClaimsHorizontalPan(at point: CGPoint) -> Bool { false }

    override func layoutSubviews() {
        super.layoutSubviews()
        solveFit()
        layoutFit()
    }

    // MARK: Fit

    private func solveFit() {
        let width = stage.size.width > 0 ? stage.size.width : bounds.width
        guard width > 0, stage.size.height > 0 else { return }
        let measured = measuredComposition(width: width)
        let previousCount = fit.rowCount
        var solved = FirstRunRankByFit.solve(
            availableHeight: Double(stage.size.height),
            headingHeight: Double(measured.heading),
            hintHeight: Double(measured.footer),
            rowHeights: measured.rows.map(Double.init),
            displayScale: Double(window?.screen.scale ?? UIScreen.main.scale)
        )
        if solved.rowCount == 0, let firstRow = measured.rows.first {
            solved = FirstRunRankByFit.Result(
                showsHint: false,
                rowCount: 1,
                requiredHeight: Double(ceil(measured.heading + 8 + firstRow)),
                travel: 0
            )
        }
        fit = solved
        if fit.rowCount != previousCount {
            rotation.setVisibleCount(fit.rowCount, nowMilliseconds: nowMilliseconds())
            playbackTask?.cancel()
            playbackTask = nil
            playbackAllowed = false
            refreshPlayback()
        }
        formSection.setCompactSpacing(stage.size.height < 220)
        formSection.setFooterVisible(fit.showsHint)
        for (index, metric) in FirstRunRankByRotation.metrics.enumerated() {
            let visible = index < fit.rowCount
            rows[metric]?.isHidden = !visible
            rows[metric]?.accessibilityElementsHidden = !visible
        }
        content.isHidden = fit.rowCount == 0
        updateSelection()
    }

    private func layoutFit() {
        let outerWidth = bounds.width - 2 * Self.cornerClearance
        guard outerWidth > 0, fit.rowCount > 0 else { return }
        let measured = measuredComposition(width: outerWidth)
        let rowWidth = max(1, outerWidth - 2 * UKGroupSectionView.formInset)
        var rowY: CGFloat = 0
        for (index, metric) in FirstRunRankByRotation.metrics.enumerated() where index < fit.rowCount {
            let row = rows[metric]
            let height = measured.rows[index]
            row?.frame = CGRect(x: 0, y: rowY, width: rowWidth, height: height)
            row?.layoutIfNeeded()
            rowY += height
        }
        let required = max(0, min(bounds.height, CGFloat(fit.requiredHeight)))
        let compact = stage.size.height < 220 || !fit.showsHint
        formSection.setCompactSpacing(compact)
        formSection.setFooterVisible(fit.showsHint)
        let sectionHeight = formSection.fittingHeight(
            width: outerWidth,
            contentHeight: rowY,
            showHeader: true,
            showFooter: fit.showsHint,
            compact: compact
        )
        let height = max(sectionHeight, required)
        content.frame = CGRect(
            x: Self.cornerClearance, y: max(0, (bounds.height - height) / 2),
            width: outerWidth, height: height
        )
        formSection.frame = CGRect(
            x: 0, y: max(0, (height - sectionHeight) / 2),
            width: outerWidth, height: sectionHeight
        )
        formSection.layoutIfNeeded()
        var sectionElements: [Any] = [formSection.headerLabel]
        sectionElements += FirstRunRankByRotation.metrics
            .prefix(fit.rowCount)
            .compactMap { rows[$0] }
        if fit.showsHint {
            sectionElements.append(formSection.footerLabel)
        }
        formSection.accessibilityElements = sectionElements
        content.accessibilityElements = sectionElements
    }

    private struct Composition {
        let heading: CGFloat
        let footer: CGFloat
        let rows: [CGFloat]

        var fullHeight: CGFloat {
            heading + rows.prefix(4).reduce(0, +) + footer
        }
    }

    private func measuredComposition(width stageWidth: CGFloat) -> Composition {
        let outerWidth = max(1, stageWidth - 2 * Self.cornerClearance)
        let width = max(
            1,
            outerWidth - 2 * UKGroupSectionView.formInset
        )
        let compact = stage.size.height < 220
        formSection.setCompactSpacing(compact)
        let heading = formSection.fittingHeight(
            width: outerWidth,
            contentHeight: 0,
            showHeader: true,
            showFooter: false,
            compact: compact
        )
        let footer = formSection.fittingHeight(
            width: outerWidth,
            contentHeight: 0,
            showHeader: false,
            showFooter: true,
            compact: compact
        )
        let rowHeights = FirstRunRankByRotation.metrics.map {
            ceilToPixel(UKSelfSizing.fittingHeight(
                of: rows[$0] ?? UKRadioRow(
                    title: Self.labels[$0] ?? $0.label,
                    subtitle: nil,
                    identifier: "", density: .compact
                ),
                width: width
            ))
        }
        return Composition(
            heading: ceilToPixel(heading),
            footer: ceilToPixel(footer),
            rows: rowHeights
        )
    }

    // MARK: Selection and playback

    private func select(_ metric: RankingMetric) {
        guard rotation.select(metric, nowMilliseconds: nowMilliseconds()) else { return }
        rows.values.forEach { $0.isHighlighted = false }
        updateSelection()
        restartPlayback()
    }

    private func updateSelection() {
        for metric in FirstRunRankByRotation.metrics {
            rows[metric]?.isSelected = metric == rotation.visibleSelection
        }
    }

    private func refreshPlayback(sceneActive: Bool? = nil) {
        let foreground = sceneActive ?? (window?.windowScene?.activationState == .foregroundActive)
        let assistiveFocus = rows.values.contains { $0.isFocused }
        let allowed = FirstRunDemoTickerPolicy.runs(
            active: active && foreground && !assistiveFocus && !playbackPaused,
            enabled: fit.rowCount > 1 && !pressed,
            constrained: false,
            reduceMotion: UKAccessibility.reduceMotion
                || UIAccessibility.isVoiceOverRunning
                || UIAccessibility.isSwitchControlRunning,
            stillBackground: DebugAnimationOverride.stillBackground
        ) && !UKAccessibility.cardIsOpaque
        if allowed == playbackAllowed { return }
        playbackAllowed = allowed
        if allowed {
            rotation.resume(nowMilliseconds: nowMilliseconds())
            startPlayback()
        } else {
            rotation.hold()
            playbackTask?.cancel()
            playbackTask = nil
        }
    }

    private func restartPlayback() {
        guard playbackAllowed else { return }
        playbackTask?.cancel()
        playbackTask = nil
        startPlayback()
    }

    private func startPlayback() {
        guard playbackTask == nil, let deadline = rotation.nextTickMilliseconds else { return }
        let delay = max(0, deadline - nowMilliseconds())
        playbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let self, !Task.isCancelled, self.playbackAllowed else { return }
            self.playbackTask = nil
            if self.rotation.advance(nowMilliseconds: self.nowMilliseconds()) {
                self.updateSelection()
            }
            self.startPlayback()
        }
    }

    private func nowMilliseconds() -> Int {
        Int((ProcessInfo.processInfo.systemUptime * 1_000).rounded(.down))
    }

    private func ceilToPixel(_ value: CGFloat) -> CGFloat {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        return ceil(max(0, value) * scale) / scale
    }
}
#endif
