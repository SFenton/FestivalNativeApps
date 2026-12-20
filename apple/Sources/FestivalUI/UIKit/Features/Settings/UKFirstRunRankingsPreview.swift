#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Score and ranking guide previews

/// Read-only Leaderboards rankings built from the same production rows as the page.
@MainActor
final class UKFirstRunRankingsPreview: UIView, UKFirstRunDemoHosting {
    private enum Kind {
        case overview, competeOverview, yourRank

        var showsHeader: Bool { self != .yourRank }
        var rotatesInstruments: Bool { self != .yourRank }
        var identifierPrefix: String {
            switch self {
            case .overview: "fst.first-run.demo.leaderboards-overview"
            case .competeOverview: "fst.first-run.demo.compete-leaderboards"
            case .yourRank: "fst.first-run.demo.leaderboards-your-rank"
            }
        }
    }

    private let kind: Kind
    private let card = UKGroupSectionView(rows: .flush(separatorInset: UKLeaderboardMetrics.horizontalPadding))
    private let pulse = UKRowPulseBorderView()
    private var header: UKInstrumentSectionHeaderView?
    private var rows: [UIView] = []
    private var action: UKPurpleActionButton?
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var visibleRowRange: Range<Int> = 0..<0
    private var fittedHeaderHeight: CGFloat = 0
    private var fittedCardHeight: CGFloat = 0
    private var active = false
    private var playbackPaused = false
    private var rotation = FirstRunInstrumentRotation(
        visibleInstruments: Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
    )
    private var rotationTask: Task<Void, Never>?
    private var rotationTransition: Task<Void, Never>?
    private var rotationRunStarted: ContinuousClock.Instant?
    private var pulseEpoch: CFTimeInterval?
    private var accessibilityObserver: UKAccessibilityObserver?
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    private nonisolated(unsafe) var sceneObservers: [NSObjectProtocol] = []

    /// Creates a Leaderboards illustration.
    ///
    /// - Parameter slideID: The slide's registered catalogue identifier.
    init?(slideID: String) {
        switch slideID {
        case "leaderboards-overview": kind = .overview
        case "compete-leaderboards": kind = .competeOverview
        case "leaderboards-your-rank": kind = .yourRank
        default: return nil
        }
        super.init(frame: .zero)
        clipsToBounds = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        translatesAutoresizingMaskIntoConstraints = true
        card.translatesAutoresizingMaskIntoConstraints = true

        switch kind {
        case .overview, .competeOverview:
            let instrument = rotation.currentInstrument ?? .lead
            header = UKInstrumentSectionHeaderView(
                title: instrument.label, instrument: instrument, variant: .leaderboard
            )
            rows = Self.rankingRows(FirstRunDemoPool.rankings(for: instrument), showsSongsColumn: false)
            let prefix = kind.identifierPrefix
            accessibilityIdentifier = prefix
            header?.accessibilityIdentifier = "\(prefix).header"
            header?.accessibilityValue = instrument.label
            accessibilityValue = instrument.label
            card.accessibilityIdentifier = "\(prefix).card"
            rows.enumerated().forEach { index, row in
                row.accessibilityIdentifier = "\(prefix).row.\(index + 1)"
            }
            if kind == .competeOverview {
                action = UKPurpleActionButton(
                    title: ViewAllCta.viewFullLeaderboard,
                    card: nil,
                    identifier: "fst.first-run.demo.compete-leaderboards.view-all"
                )
            }
        case .yourRank:
            rows = Self.rankingRows(FirstRunDemoPool.rankingNeighborhood, showsSongsColumn: false)
            action = UKPurpleActionButton(
                title: ViewAllCta.viewFullLeaderboard, card: nil,
                identifier: "fst.first-run.demo.leaderboards-your-rank.view-all"
            )
            card.accessibilityIdentifier = "fst.first-run.demo.leaderboards-your-rank.card"
            for (row, entry) in zip(rows, FirstRunDemoPool.rankingNeighborhood) {
                row.accessibilityIdentifier =
                    "fst.first-run.demo.leaderboards-your-rank.row.\(entry.rank)"
            }
        }
        header?.translatesAutoresizingMaskIntoConstraints = true
        card.setRows(rows)
        card.setAction(action)
        if let header { addSubview(header) }
        addSubview(card)

        if let action {
            pulse.accessibilityIdentifier =
                "fst.first-run.demo.\(slideID).pulse"
            action.ukPin(pulse)
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            self?.refreshPulse()
            self?.refreshRotation()
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                let sceneID = ObjectIdentifier(scene)
                MainActor.assumeIsolated {
                    guard let self, let ownScene = self.window?.windowScene,
                          ObjectIdentifier(ownScene) == sceneID else { return }
                    let foreground = name == UIScene.didActivateNotification
                    self.refreshPulse(sceneActive: foreground)
                    self.refreshRotation(sceneActive: foreground)
                }
            }
        }
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshVisibleInstruments() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        rotationTask?.cancel()
        rotationTransition?.cancel()
        sceneObservers.forEach(NotificationCenter.default.removeObserver)
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPulse()
        refreshRotation()
    }

    // MARK: UKFirstRunDemoHosting

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: traits.preferredContentSizeCategory.isAccessibilityCategory ? 64 : 180,
            minimumWidth: 240, preferredHeight: 300,
            fit: .uniform(design: CGSize(width: 520, height: 300), minScale: 0)
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        let width: CGFloat = 240
        let minimumHeight: CGFloat
        let rowHeight = measuredRowHeights(width: width).first ?? 48
        if kind == .yourRank {
            minimumHeight = rowHeight + measuredActionBlock(width: width)
        } else if kind.showsHeader {
            minimumHeight = measuredHeaderHeight(width: width)
                + UKInstrumentSectionHeaderView.spacingToCard + rowHeight
                + (kind == .competeOverview ? measuredActionBlock(width: width) : 0)
        } else {
            minimumHeight = rowHeight
        }
        return FirstRunDemoMetrics(
            minimumHeight: ceilToPixel(minimumHeight),
            minimumWidth: 240, preferredHeight: 300, fit: .reflow
        )
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        solveFit()
        layoutFittedDemo()
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        var items: [(UIView, TimeInterval)] = []
        if let header, !header.isHidden {
            items.append((header, 0))
        }
        if let materials = card.cardSurface?.materialEntranceViews {
            let delay = kind.showsHeader ? FirstRunMotion.rowStaggerSeconds : 0
            items += materials.map { ($0, delay) }
        }
        let visible = Array(rows[visibleRowRange])
        for (index, row) in visible.enumerated() {
            let step = kind.showsHeader ? index + 1 : index
            let delay = Double(step) * FirstRunMotion.rowStaggerSeconds
            items.append((row, delay))
            // Each divider enters with the row below it.
            if let separator = card.separator(above: row), !separator.isHidden {
                items.append((separator, delay))
            }
        }
        if let action {
            items.append((
                action,
                Double(visible.count) * FirstRunMotion.rowStaggerSeconds
            ))
        }
        return items
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        if card.cardSurface?.materialEntranceViews.contains(where: { $0 === view }) == true {
            return 0
        }
        if view === action { return 9 }
        if rows.contains(where: { $0 === view || card.separator(above: $0) === view }),
           UKFont.isAccessibilitySize(traitCollection) {
            return 8
        }
        return CGFloat(FirstRunMotion.entranceRise)
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        self.active = active
        if active, pulseEpoch == nil { pulseEpoch = CACurrentMediaTime() }
        refreshPulse()
        refreshRotation()
    }

    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        refreshPulse()
        refreshRotation()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        solveFit()
        layoutFittedDemo()
    }

    // MARK: Fit

    private func solveFit() {
        let width = stage.size.width > 0 ? stage.size.width : bounds.width
        guard width > 0, stage.size.height > 0 else { return }
        let heights = measuredRowHeights(width: width)
        let scale = window?.screen.scale ?? UIScreen.main.scale
        let headerHeight = measuredHeaderHeight(width: width)

        switch kind {
        case .overview, .competeOverview:
            let actionBlock = kind == .competeOverview
                ? measuredActionBlock(width: width)
                : 0
            let result = FirstRunRankingsFit.solve(
                availableHeight: Double(max(0, stage.size.height - actionBlock)),
                headerHeight: Double(headerHeight),
                headerGap: Double(UKInstrumentSectionHeaderView.spacingToCard),
                rowHeights: heights.map(Double.init),
                separatorHeight: Double(FestivalLeadingHairline.height),
                displayScale: Double(scale)
            )
            header?.isHidden = !result.showsHeader
            fittedHeaderHeight = result.showsHeader ? ceil(headerHeight * scale) / scale : 0
            visibleRowRange = 0..<result.rowCount
            fittedCardHeight = CGFloat(result.requiredHeight)
                - fittedHeaderHeight
                - (result.showsHeader ? UKInstrumentSectionHeaderView.spacingToCard : 0)
                + actionBlock
        case .yourRank:
            let actionBlock = measuredActionBlock(width: width)
            let result = FirstRunRankWindow.fit(
                stageHeight: Double(stage.size.height),
                rowHeights: heights.map(Double.init),
                hairline: Double(FestivalLeadingHairline.height),
                actionBlock: Double(actionBlock),
                playerIndex: FirstRunDemoPool.rankingNeighborhood.firstIndex(where: \.isPlayer),
                displayScale: Double(scale)
            )
            if let result {
                let player = FirstRunDemoPool.rankingNeighborhood.firstIndex(where: \.isPlayer) ?? 3
                visibleRowRange = (player - result.above)..<(player + result.below + 1)
                fittedCardHeight = CGFloat(result.requiredHeight)
            } else {
                visibleRowRange = 0..<0
                fittedCardHeight = 0
            }
            fittedHeaderHeight = 0
            header?.isHidden = true
        }
        applyRowVisibility()
    }

    private func applyRowVisibility() {
        let visible = visibleRowRange
        for (index, row) in rows.enumerated() {
            let shown = visible.contains(index)
            row.isHidden = !shown
            if let separator = card.separator(above: row) {
                separator.isHidden = !shown || index == visible.lowerBound
            }
        }
        card.isHidden = visible.isEmpty
    }

    private func layoutFittedDemo() {
        let width = bounds.width
        guard width > 0, fittedCardHeight > 0 else {
            header?.isHidden = true
            card.isHidden = true
            return
        }
        let headerGap = fittedHeaderHeight > 0 ? UKInstrumentSectionHeaderView.spacingToCard : 0
        let contentHeight = fittedHeaderHeight + headerGap + fittedCardHeight
        var y = max(0, (bounds.height - contentHeight) / 2)
        if let header, fittedHeaderHeight > 0 {
            header.frame = CGRect(x: 0, y: y, width: width, height: fittedHeaderHeight)
            header.layoutIfNeeded()
            y += fittedHeaderHeight + headerGap
        }
        card.frame = CGRect(x: 0, y: y, width: width, height: fittedCardHeight)
        card.layoutIfNeeded()
    }

    // MARK: Pulse

    private func refreshPulse(sceneActive: Bool? = nil) {
        guard action != nil else { return }
        let foreground = window?.windowScene?.activationState == .foregroundActive
        let running = FirstRunPulsePolicy.runs(
            slideActive: active && !playbackPaused && (sceneActive ?? foreground),
            reduceMotion: UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground
        ) && !UKAccessibility.cardIsOpaque
        if running, pulseEpoch == nil { pulseEpoch = CACurrentMediaTime() }
        pulse.configure(
            color: BrandUIColors.accentBlue,
            cornerRadius: PurpleActionSurface.cornerRadius,
            guideOrigin: pulseEpoch,
            guidePeak: 0.7,
            allowsMotion: running
        )
    }

    // MARK: Builders and measurement

    /// Builds inert native ranking rows for Rankings and Compete lessons.
    static func rankingRows(
        _ entries: [FirstRunDemoPool.RankingEntry], showsSongsColumn: Bool = true
    ) -> [UIView] {
        entries.map { entry in
            let row = UKRankingRowView()
            row.apply(.init(
                rank: entry.rank, name: entry.name, songs: entry.songs, spokenSongs: "",
                rating: entry.rating, emphasized: entry.isPlayer,
                showsSongsColumn: showsSongsColumn, identifier: "", opensSomething: false
            ))
            return UKCardRowControl(
                content: row, selectedBand: entry.isPlayer, onTap: nil
            )
        }
    }

    private func measuredHeaderHeight(width: CGFloat) -> CGFloat {
        guard let header else { return 0 }
        return measuredHeight(of: header, width: width)
    }

    private func measuredRowHeights(width: CGFloat) -> [CGFloat] {
        rows.map { ceilToPixel(measuredHeight(of: $0, width: width)) }
    }

    private func measuredActionBlock(width: CGFloat) -> CGFloat {
        guard let action else { return 0 }
        let inset = FestivalGroupCardMetrics.actionInset
        let actionHeight = measuredHeight(
            of: action, width: max(0, width - inset * 2)
        )
        return actionHeight + inset * 2
    }

    private func measuredHeight(of view: UIView, width: CGFloat) -> CGFloat {
        UKSelfSizing.fittingHeight(of: view, width: max(0, width))
    }

    private func ceilToPixel(_ value: CGFloat) -> CGFloat {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        return ceil(max(0, value) * scale) / scale
    }

    private func refreshVisibleInstruments() {
        let visible = Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
        guard rotation.setVisibleInstruments(visible) else { return }
        pauseRotation()
        applyRotatedInstrument(animated: false)
    }

    private func refreshRotation(sceneActive: Bool? = nil) {
        guard kind.rotatesInstruments else { return }
        let foreground = sceneActive ?? (
            window?.windowScene?.activationState == .foregroundActive
        )
        if rotation.canRotate(
            isActive: active,
            isPaused: playbackPaused,
            reduceMotion: stage.reduceMotion || UKAccessibility.reduceMotion,
            voiceOver: UIAccessibility.isVoiceOverRunning,
            switchControl: UIAccessibility.isSwitchControlRunning,
            stillBackground: DebugAnimationOverride.stillBackground,
            opaqueCard: UKAccessibility.cardIsOpaque,
            sceneActive: foreground
        ) {
            startRotationIfNeeded()
        } else {
            pauseRotation()
        }
    }

    private func startRotationIfNeeded() {
        guard rotationTask == nil else { return }
        let started = ContinuousClock.now
        rotationRunStarted = started
        let remaining = rotation.deadline.remaining
        rotationTask = Task { @MainActor [weak self] in
            var deadline = started.advanced(by: remaining)
            while !Task.isCancelled {
                do { try await Task.sleep(until: deadline, tolerance: .milliseconds(8), clock: .continuous) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                self.rotationRunStarted = deadline
                if self.rotation.advance() {
                    self.applyRotatedInstrument(animated: true)
                }
                deadline = deadline.advanced(by: FirstRunDemoTiming.swapInterval)
            }
        }
    }

    private func pauseRotation() {
        if let started = rotationRunStarted {
            rotation.pause(after: ContinuousClock.now - started)
        }
        rotationTask?.cancel()
        rotationTask = nil
        rotationRunStarted = nil
    }

    /// Rebinds the rotating header and rows while leaving the in-card CTA mounted.
    ///
    /// - Parameter animated: Whether to use the web's two-sided CSS ease fade.
    private func applyRotatedInstrument(animated: Bool) {
        guard kind.rotatesInstruments, let instrument = rotation.currentInstrument else { return }
        rotationTransition?.cancel()
        let apply = { [weak self] in
            guard let self else { return }
            self.bindInstrument(instrument)
        }
        guard animated, !stage.reduceMotion, !UKAccessibility.reduceMotion else {
            apply()
            return
        }
        let oldContent = ([header].compactMap { $0 } as [UIView]) + rows
        let fadeOut = UIViewPropertyAnimator(
            duration: FirstRunDemoTiming.fadeSeconds,
            controlPoint1: CGPoint(x: 0.25, y: 0.1),
            controlPoint2: CGPoint(x: 0.25, y: 1)
        ) {
            oldContent.forEach { $0.alpha = 0 }
        }
        fadeOut.startAnimation()
        rotationTransition = Task { @MainActor [weak self] in
            try? await Task.sleep(for: FirstRunDemoTiming.fade)
            apply()
            guard let self else { return }
            let newContent = ([self.header].compactMap { $0 } as [UIView]) + self.rows
            newContent.forEach { $0.alpha = 0 }
            let fadeIn = UIViewPropertyAnimator(
                duration: FirstRunDemoTiming.fadeSeconds,
                controlPoint1: CGPoint(x: 0.25, y: 0.1),
                controlPoint2: CGPoint(x: 0.25, y: 1)
            ) {
                newContent.forEach { $0.alpha = 1 }
            }
            fadeIn.startAnimation()
        }
    }

    /// Installs one complete instrument sample using stable slide-prefixed identifiers.
    ///
    /// - Parameter instrument: Instrument whose header and eight ranking rows should be shown.
    private func bindInstrument(_ instrument: Instrument) {
        header?.removeFromSuperview()
        let next = UKInstrumentSectionHeaderView(
            title: instrument.label, instrument: instrument, variant: .leaderboard
        )
        next.translatesAutoresizingMaskIntoConstraints = true
        next.accessibilityIdentifier = "\(kind.identifierPrefix).header"
        next.accessibilityValue = instrument.label
        header = next
        rows = Self.rankingRows(
            FirstRunDemoPool.rankings(for: instrument), showsSongsColumn: false
        )
        rows.enumerated().forEach { index, row in
            row.accessibilityIdentifier = "\(kind.identifierPrefix).row.\(index + 1)"
        }
        card.setRows(rows)
        accessibilityValue = instrument.label
        addSubview(next)
        solveFit()
        layoutFittedDemo()
        refreshRotation()
    }
}

// MARK: - Guide pulse

/// One canonical outset row-pulse border on every guide CTA.
@MainActor
final class UKFirstRunPulseGroup {
    private let pulses: [UKRowPulseBorderView]
    private let radius: CGFloat
    private var origin: CFTimeInterval?
    private var accessibilityObserver: UKAccessibilityObserver?
    nonisolated(unsafe) var sceneObservers: [NSObjectProtocol] = []
    private var active = false

    /// Creates guide borders at the first live bind epoch.
    init(
        targets: [UIView], shape: FirstRunGlowShape,
        identifier: String = "", identifiers: [String] = [],
        origin: CFTimeInterval? = nil
    ) {
        radius = shape.cornerRadius ?? PurpleActionSurface.cornerRadius
        self.origin = origin
        pulses = targets.enumerated().map { index, target in
            let pulse = UKRowPulseBorderView()
            pulse.accessibilityIdentifier = identifiers.indices.contains(index)
                ? identifiers[index]
                : identifier.isEmpty || targets.count == 1 ? identifier : "\(identifier).\(index)"
            pulse.translatesAutoresizingMaskIntoConstraints = false
            target.addSubview(pulse)
            NSLayoutConstraint.activate([
                pulse.leadingAnchor.constraint(equalTo: target.leadingAnchor),
                pulse.trailingAnchor.constraint(equalTo: target.trailingAnchor),
                pulse.topAnchor.constraint(equalTo: target.topAnchor),
                pulse.bottomAnchor.constraint(equalTo: target.bottomAnchor),
            ])
            return pulse
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in self?.updatePulse() }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                let sceneID = ObjectIdentifier(scene)
                MainActor.assumeIsolated {
                    guard let self, let own = self.pulses.first?.window?.windowScene,
                          ObjectIdentifier(own) == sceneID else { return }
                    self.updatePulse(sceneActive: name == UIScene.didActivateNotification)
                }
            }
        }
    }

    deinit { sceneObservers.forEach(NotificationCenter.default.removeObserver) }

    /// Publishes whether the containing slide is active.
    func setActive(_ active: Bool) {
        self.active = active
        updatePulse()
    }

    /// Replans the guide ring while preserving its first-bind epoch.
    func updatePulse(sceneActive: Bool? = nil) {
        let foreground = sceneActive ?? (pulses.first?.window?.windowScene?.activationState == .foregroundActive)
        let allows = FirstRunPulsePolicy.runs(
            slideActive: active && foreground,
            reduceMotion: UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground
        ) && !UKAccessibility.cardIsOpaque
        if active && foreground, origin == nil { origin = CACurrentMediaTime() }
        let pulseOrigin = origin ?? CACurrentMediaTime()
        for pulse in pulses {
            pulse.configure(
                color: BrandUIColors.accentBlue, cornerRadius: radius,
                guideOrigin: pulseOrigin, guidePeak: ShopRowPulseBorder.peak, allowsMotion: allows
            )
        }
    }
}

private extension FirstRunGlowShape {
    var cornerRadius: CGFloat? {
        if case let .roundedRect(radius) = self { return radius }
        return nil
    }
}
#endif
