#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Shared playback owner

/// Absolute-deadline playback shared by every staged Rivals first-run demo.
@MainActor
class UKFirstRunRivalPlaybackView: UIView {
    private(set) var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private(set) var isFirstRunActive = false
    private var rotationTask: Task<Void, Never>?
    private var accessibilityObserver: UKAccessibilityObserver?
    private var nextDeadline: ContinuousClock.Instant?
    private var heldForStillPresentation = false
    private var firstRunSwapInFlight = false
    /// Whether the pager currently owns a transient playback pause.
    private(set) var isFirstRunPlaybackPaused = false
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// - Parameter frame: Initial frame.
    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            self?.firstRunPlaybackPolicyDidChange()
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let scene = note.object as? UIScene else { return }
                MainActor.assumeIsolated {
                    guard self?.window?.windowScene === scene else { return }
                    self?.firstRunPlaybackPolicyDidChange()
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        sceneObservers.forEach { NotificationCenter.default.removeObserver($0) }
        rotationTask?.cancel()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        firstRunPlaybackPolicyDidChange()
    }

    /// Updates the stage without changing a running absolute deadline.
    func firstRunApplyStage(_ stage: FirstRunStage) {
        self.stage = stage
        firstRunPlaybackPolicyDidChange()
    }

    /// Updates activity and pauses inactive demos.
    ///
    /// - Parameters:
    ///   - active: Whether the slide is currently shown.
    ///   - animated: Whether the shell entrance is animated.
    func firstRunSetActive(_ active: Bool, animated: Bool) {
        isFirstRunActive = active
        if !active { settleFirstRunMotion() }
        firstRunPlaybackPolicyDidChange()
    }

    /// Pauses first-run rotation without deactivating artwork or accessibility.
    ///
    /// - Parameter paused: Whether the shell currently owns a transition.
    func firstRunDemoPausePlayback(_ paused: Bool) {
        isFirstRunPlaybackPaused = paused
        firstRunPlaybackPolicyDidChange()
    }

    /// Restarts the absolute clock after a count or source pool changes.
    func firstRunRestartClock() {
        rotationTask?.cancel()
        rotationTask = nil
        nextDeadline = nil
        settleFirstRunMotion()
        firstRunPlaybackPolicyDidChange()
    }

    /// Cancels an interrupted swap but keeps its absolute next deadline.
    func firstRunSettleAfterGeometryChange() {
        let deadline = nextDeadline
        rotationTask?.cancel()
        rotationTask = nil
        settleFirstRunMotion()
        nextDeadline = deadline
        firstRunPlaybackPolicyDidChange()
    }

    /// Whether this preview currently has a meaningful automatic swap.
    var firstRunHasAutomaticWork: Bool { true }

    /// Performs one committed swap.
    func firstRunPerformSwap() async {}

    /// Settles all presentation-layer motion at the committed state.
    func settleFirstRunMotion() {
        for view in firstRunAnimatedViews {
            UKFirstRunSlideView.removeDemoAnimations(from: view)
            if isFirstRunActive || firstRunSwapInFlight {
                view.alpha = 1
            }
            view.transform = .identity
        }
    }

    /// Views whose transforms must always settle after cancellation.
    var firstRunAnimatedViews: [UIView] { [] }

    /// Rebuilds the initial state for the shared Reduce Motion / Debug still path.
    func firstRunResetStillState() {}

    /// Re-evaluates playback and the 5 s start-to-start clock.
    func firstRunPlaybackPolicyDidChange() {
        let still = UKAccessibility.reduceMotion || DebugAnimationOverride.stillBackground
        if still, !heldForStillPresentation {
            settleFirstRunMotion()
            firstRunResetStillState()
        }
        heldForStillPresentation = still
        let sceneActive = window?.windowScene?.activationState == .foregroundActive
        let runs = FirstRunDemoTickerPolicy.runs(
            active: isFirstRunActive && sceneActive
                && !UKAccessibility.cardIsOpaque && !isFirstRunPlaybackPaused,
            enabled: firstRunHasAutomaticWork, constrained: false,
            reduceMotion: UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground
        )
        if runs {
            armFirstRunClock()
        } else {
            rotationTask?.cancel()
            rotationTask = nil
            nextDeadline = nil
            settleFirstRunMotion()
        }
    }

    /// Starts a 400 ms ease-in-out animation, optionally moving down.
    func firstRunFade(
        _ views: [UIView], alpha: CGFloat, drop: CGFloat = 0,
        duration: TimeInterval = FirstRunDemoTiming.fadeSeconds
    ) {
        let animator = UIViewPropertyAnimator(
            duration: duration,
            controlPoint1: CGPoint(x: 0.25, y: 0.1),
            controlPoint2: CGPoint(x: 0.25, y: 1)
        ) {
            for view in views {
                view.alpha = alpha
                view.transform = drop == 0 && alpha == 1
                    ? .identity
                    : CGAffineTransform(translationX: 0, y: drop)
            }
        }
        animator.startAnimation()
    }

    /// Limits the web's 4 pt swap drop to real clearance inside this stage.
    func firstRunSwapTravel(for view: UIView) -> CGFloat {
        let frame = view.convert(view.bounds, to: self)
        return min(4, max(0, bounds.maxY - frame.maxY))
    }

    private func armFirstRunClock() {
        guard rotationTask == nil else { return }
        let clock = ContinuousClock()
        var deadline = nextDeadline ?? clock.now.advanced(by: FirstRunDemoTiming.swapInterval)
        nextDeadline = deadline
        rotationTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await clock.sleep(until: deadline, tolerance: nil)
                    guard let self else { return }
                    self.firstRunSwapInFlight = true
                    await self.firstRunPerformSwap()
                    self.firstRunSwapInFlight = false
                    deadline += FirstRunDemoTiming.swapInterval
                    self.nextDeadline = deadline
                    while deadline <= clock.now {
                        deadline += FirstRunDemoTiming.swapInterval
                    }
                } catch {
                    return
                }
            }
        }
    }
}

// MARK: - Reusable canonical row group

/// Stable position inside an inert canonical-rival group.
@MainActor
final class UKFirstRunRivalRowSlot: UIView {
    func setRival(_ rival: FirstRunDemoPool.RivalEntry, direction: RivalDirection, identifier: String) {
        subviews.forEach { $0.removeFromSuperview() }
        let row = UKRivalRowView(
            displayName: rival.displayName, behindCount: rival.behindCount,
            aheadCount: rival.aheadCount, direction: direction, identifier: ""
        )
        row.isUserInteractionEnabled = false
        accessibilityIdentifier = identifier
        ukPin(row)
    }

    func setComparison(
        _ comparison: RivalSongComparison, song: Song?, session: FestivalSession,
        identifier: String, allowsArtwork: Bool
    ) {
        subviews.forEach { $0.removeFromSuperview() }
        let row = UKRivalSongRowView(
            song: comparison,
            albumArt: allowsArtwork ? song?.albumArt : nil,
            session: session, playerName: "You",
            rivalName: FirstRunRivalDemoCopy.headToHeadRival,
            opensSong: false, redactsSongText: song == nil || song?.title.isEmpty == true,
            pillBenchmark: .firstRunHeadToHead
        )
        row.isUserInteractionEnabled = false
        accessibilityIdentifier = identifier
        ukPin(row)
    }
}

/// One canonical `UKGroupSectionView` and stable row slots for Rivals FRE previews.
@MainActor
struct UKFirstRunRivalRowGroup {
    let section: UKGroupSectionView
    let slots: [UKFirstRunRivalRowSlot]

    /// Builds a titled group, or an untitled card for an instrument's external header.
    static func make(
        title: String?, count: Int, identifierPrefix: String, compactSuffix: String? = nil
    ) -> UKFirstRunRivalRowGroup {
        let section = UKGroupSectionView(
            title, rows: .flush(separatorInset: UKGroupSectionView.paddedRowInset)
        )
        section.translatesAutoresizingMaskIntoConstraints = true
        let slots = (0..<count).map { _ in UKFirstRunRivalRowSlot() }
        section.setRows(slots.map { UKGroupSectionView.paddedRow($0) })
        let prefix = compactSuffix.map { "\(identifierPrefix).\($0)" } ?? identifierPrefix
        section.accessibilityIdentifier = prefix
        section.headerView?.accessibilityIdentifier = "\(prefix).heading"
        section.cardView.accessibilityIdentifier = "\(prefix).card"
        for (index, slot) in slots.enumerated() {
            slot.accessibilityIdentifier = "\(prefix).row.\(index)"
        }
        return .init(section: section, slots: slots)
    }

    /// Builds a production-shaped Head-to-Head category card.
    ///
    /// - Parameters:
    ///   - title: Exact rival-category title.
    ///   - subtitle: Exact production category explanation, or nil on the tight fit rung.
    ///   - count: Complete canonical song rows.
    ///   - showsAction: Whether the inert production View All action fits.
    ///   - identifierPrefix: Stable identifier stem for the section and its action.
    /// - Returns: A padded group with unpadded comparison-row slots.
    static func makeDetail(
        title: String, subtitle: String?, count: Int, showsAction: Bool,
        identifierPrefix: String
    ) -> UKFirstRunRivalRowGroup {
        let section = UKGroupSectionView(title, subtitle: subtitle)
        section.translatesAutoresizingMaskIntoConstraints = true
        let slots = (0..<count).map { _ in UKFirstRunRivalRowSlot() }
        section.setRows(slots)
        if showsAction {
            let action = UKPurpleActionButton(
                title: ViewAllCta.viewAll, card: title,
                identifier: "\(identifierPrefix).view-all"
            )
            action.isUserInteractionEnabled = false
            section.setAction(action)
        }
        section.accessibilityIdentifier = identifierPrefix
        section.headerView?.accessibilityIdentifier = "\(identifierPrefix).category"
        section.cardView.accessibilityIdentifier = "\(identifierPrefix).group"
        for (index, slot) in slots.enumerated() {
            slot.accessibilityIdentifier = "\(identifierPrefix).row.\(index)"
        }
        return .init(section: section, slots: slots)
    }
}

// MARK: - Your Rivals

/// Above/Below canonical row groups for the Rivals overview and future Compete reuse.
@MainActor
final class UKFirstRunRivalGroupsPreview: UKFirstRunRivalPlaybackView, UKFirstRunDemoHosting {
    private let slideID: String
    private var above = FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsAbove, count: 3)
    private var below = FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsBelow, count: 3)
    private var groups: [UKFirstRunRivalRowGroup] = []
    private var solution = FirstRunRivalGroupsFit.Solution(layout: .compact, height: 86, fits: true)
    private var nextSection = 0
    private var compactSide = 0
    private var measuredRowHeight: CGFloat = 58
    private var measuredHeaderHeight: CGFloat = 21

    /// - Parameters:
    ///   - slideID: Demo identifier. `compete-rivals` can reuse this specimen.
    init(slideID: String = "rivals-overview") {
        self.slideID = slideID
        super.init(frame: .zero)
        clipsToBounds = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "fst.first-run.demo.\(slideID)"
        rebuildGroups()
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(minimumHeight: 180, minimumWidth: 240, preferredHeight: 300, fit: .reflow)
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        let row = rivalRowHeight(at: 240)
        let header = Self.headerHeight(at: 240, traits: traitCollection)
        let compact = FirstRunRivalGroupsFit.cardHeight(
            header: Double(header), rows: 1, row: Double(row), hairline: 1
        )
        return FirstRunDemoMetrics(
            minimumHeight: max(180, CGFloat(compact)), minimumWidth: 240,
            preferredHeight: 300, fit: .reflow
        )
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        let geometryChanged = self.stage != stage
        firstRunApplyStage(stage)
        refit(geometryChanged: geometryChanged)
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        firstRunSetActive(active, animated: animated)
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        var result: [(UIView, TimeInterval)] = []
        var item = 0
        for group in groups {
            if let header = group.section.headerView {
                result.append((header, Double(item) * FirstRunMotion.rowStaggerSeconds))
                item += 1
            }
            for (index, slot) in group.slots.enumerated() {
                if index == 0 {
                    result.append((group.section.cardView, Double(item) * FirstRunMotion.rowStaggerSeconds))
                }
                result.append((slot, Double(item) * FirstRunMotion.rowStaggerSeconds))
                item += 1
            }
        }
        return result
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        let frame = view.convert(view.bounds, to: self)
        return min(CGFloat(FirstRunMotion.entranceRise), max(0, bounds.maxY - frame.maxY))
    }

    override var firstRunAnimatedViews: [UIView] {
        groups.flatMap {
            [$0.section, $0.section.cardView]
                + ($0.section.headerView.map { [$0] } ?? [])
                + $0.slots
        }
    }

    override func firstRunResetStillState() {
        above = FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsAbove, count: above.count)
        below = FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsBelow, count: below.count)
        nextSection = 0
        compactSide = 0
        rebuildGroups()
    }

    override func firstRunPerformSwap() async {
        switch solution.layout {
        case .sections:
            await swapSection(nextSection)
        case .compact:
            await swapCompact()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !groups.isEmpty, bounds.width > 0 else { return }
        let heights = groups.map { UKSelfSizing.fittingHeight(of: $0.section, width: bounds.width) }
        let gap: CGFloat = 8
        let total = heights.reduce(0, +) + gap * CGFloat(max(0, heights.count - 1))
        var y = max(0, (bounds.height - total) / 2)
        for (group, height) in zip(groups, heights) {
            group.section.frame = CGRect(x: 0, y: y, width: bounds.width, height: height)
            group.section.layoutIfNeeded()
            y += height + gap
        }
        updateSnapshot()
    }

    private func refit(geometryChanged: Bool) {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        measuredRowHeight = rivalRowHeight(at: stage.size.width)
        measuredHeaderHeight = Self.headerHeight(at: stage.size.width, traits: traitCollection)
        var next = FirstRunRivalGroupsFit.solve(
            availableHeight: Double(stage.size.height),
            rowHeight: Double(measuredRowHeight),
            headerHeight: Double(measuredHeaderHeight)
        )
        if case let .sections(aboveCount, belowCount) = next.layout {
            var count = aboveCount + belowCount
            while count >= 2 {
                let above = min((count + 1) / 2, FirstRunDemoPool.rivalsAbove.count)
                let below = min(count - above, FirstRunDemoPool.rivalsBelow.count)
                let height = measuredGroupsHeight(
                    aboveCount: above, belowCount: below, width: stage.size.width
                )
                if height <= stage.size.height + 0.5 {
                    next = .init(
                        layout: .sections(above: above, below: below),
                        height: Double(height), fits: true
                    )
                    break
                }
                count -= 1
            }
            if count < 2 {
                let compact = measuredGroupHeight(side: compactSide, count: 1, width: stage.size.width)
                next = .init(
                    layout: .compact, height: Double(compact),
                    fits: compact <= stage.size.height + 0.5
                )
            }
        }
        let old = solution.layout
        solution = next
        switch next.layout {
        case let .sections(aboveCount, belowCount):
            above.resize(visible: aboveCount)
            below.resize(visible: belowCount)
        case .compact:
            above.resize(visible: 1)
            below.resize(visible: 1)
        }
        if old != next.layout {
            settleFirstRunMotion()
            rebuildGroups()
            firstRunRestartClock()
        } else {
            if geometryChanged { firstRunSettleAfterGeometryChange() }
            rebuildGroups()
        }
        setNeedsLayout()
    }

    private func rivalRowHeight(at width: CGFloat) -> CGFloat {
        let entries = FirstRunDemoPool.rivalsAbove + FirstRunDemoPool.rivalsBelow
        var measured: CGFloat = 58
        traitCollection.performAsCurrent {
            measured = entries.map { entry in
                let row = UKRivalRowView(
                    displayName: entry.displayName, behindCount: entry.behindCount,
                    aheadCount: entry.aheadCount, direction: .above, identifier: ""
                )
                let padded = UKGroupSectionView.paddedRow(row)
                padded.frame = CGRect(x: 0, y: 0, width: width, height: 1)
                padded.setNeedsLayout()
                padded.layoutIfNeeded()
                return UKSelfSizing.fittingHeight(of: padded, width: width)
            }.max() ?? 58
        }
        return measured
    }

    private static func headerHeight(at width: CGFloat, traits: UITraitCollection) -> CGFloat {
        var measured: CGFloat = 21
        traits.performAsCurrent {
            measured = max(
                UKSelfSizing.fittingHeight(of: UKSectionHeaderView("Above You"), width: max(1, width - 8)),
                UKSelfSizing.fittingHeight(of: UKSectionHeaderView("Below You"), width: max(1, width - 8))
            )
        }
        return measured
    }

    private func measuredGroupsHeight(
        aboveCount: Int, belowCount: Int, width: CGFloat
    ) -> CGFloat {
        measuredGroupHeight(side: 0, count: aboveCount, width: width)
            + 8
            + measuredGroupHeight(side: 1, count: belowCount, width: width)
    }

    private func measuredGroupHeight(side: Int, count: Int, width: CGFloat) -> CGFloat {
        let group = UKFirstRunRivalRowGroup.make(
            title: side == 0 ? "Above You" : "Below You", count: count,
            identifierPrefix: "fst.first-run.demo.measure"
        )
        let rivals = side == 0
            ? Array(FirstRunDemoPool.rivalsAbove.prefix(count))
            : Array(FirstRunDemoPool.rivalsBelow.prefix(count))
        bind(group: group, rivals: rivals, direction: side == 0 ? .above : .below)
        return group.section.fittedHeight(at: width)
    }

    private func rebuildGroups() {
        groups.forEach { $0.section.removeFromSuperview() }
        switch solution.layout {
        case let .sections(aboveCount, belowCount):
            groups = [
                UKFirstRunRivalRowGroup.make(
                    title: "Above You", count: aboveCount,
                    identifierPrefix: "fst.first-run.demo.\(slideID).above"
                ),
                UKFirstRunRivalRowGroup.make(
                    title: "Below You", count: belowCount,
                    identifierPrefix: "fst.first-run.demo.\(slideID).below"
                ),
            ]
        case .compact:
            let side = compactSide == 0 ? "above" : "below"
            groups = [
                UKFirstRunRivalRowGroup.make(
                    title: compactSide == 0 ? "Above You" : "Below You", count: 1,
                    identifierPrefix: "fst.first-run.demo.\(slideID)",
                    compactSuffix: "compact"
                ),
            ]
            groups[0].section.accessibilityValue = side
        }
        groups.forEach { addSubview($0.section) }
        rebindGroups()
        setNeedsLayout()
    }

    private func rebindGroups() {
        switch solution.layout {
        case .sections:
            bind(group: groups[0], rivals: above.rows, direction: .above)
            bind(group: groups[1], rivals: below.rows, direction: .below)
        case .compact:
            bind(
                group: groups[0], rivals: compactSide == 0 ? Array(above.rows.prefix(1)) : Array(below.rows.prefix(1)),
                direction: compactSide == 0 ? .above : .below
            )
        }
        updateSnapshot()
    }

    private func bind(
        group: UKFirstRunRivalRowGroup, rivals: [FirstRunDemoPool.RivalEntry], direction: RivalDirection
    ) {
        for (index, slot) in group.slots.enumerated() {
            guard rivals.indices.contains(index) else { continue }
            slot.setRival(rivals[index], direction: direction, identifier: slot.accessibilityIdentifier ?? "")
        }
    }

    private func swapSection(_ index: Int) async {
        guard groups.indices.contains(index) else { return }
        let group = groups[index]
        firstRunFade(
            [group.section.cardView], alpha: 0,
            drop: firstRunSwapTravel(for: group.section.cardView)
        )
        do { try await Task.sleep(for: FirstRunDemoTiming.fade) } catch {
            settleFirstRunMotion()
            return
        }
        if index == 0 { above.advance() } else { below.advance() }
        nextSection = 1 - index
        rebindGroups()
        let rise = min(CGFloat(FirstRunMotion.entranceRise), max(0, bounds.maxY - group.section.frame.maxY))
        for (row, slot) in group.slots.enumerated() {
            slot.alpha = 0
            slot.transform = CGAffineTransform(translationX: 0, y: rise)
            Self.animateEntrance(slot, delay: Double(row) * FirstRunMotion.rowStaggerSeconds, rise: 0)
        }
        group.section.cardView.transform = CGAffineTransform(
            translationX: 0, y: firstRunSwapTravel(for: group.section.cardView)
        )
        group.section.cardView.alpha = 0
        Self.animateEntrance(group.section.cardView, delay: 0, rise: 0)
    }

    private func swapCompact() async {
        guard let group = groups.first else { return }
        firstRunFade(
            [group.section], alpha: 0, drop: firstRunSwapTravel(for: group.section)
        )
        do { try await Task.sleep(for: FirstRunDemoTiming.fade) } catch {
            settleFirstRunMotion()
            return
        }
        if compactSide == 0 { above.advance() } else { below.advance() }
        compactSide = 1 - compactSide
        rebuildGroups()
        guard let replacement = groups.first else { return }
        replacement.section.alpha = 0
        replacement.section.transform = CGAffineTransform(
            translationX: 0, y: firstRunSwapTravel(for: replacement.section)
        )
        Self.animateEntrance(replacement.section, delay: 0, rise: 0)
    }

    static func animateEntrance(_ view: UIView, delay: TimeInterval, rise: CGFloat) {
        UIViewPropertyAnimator(
            duration: FirstRunMotion.entranceSeconds,
            controlPoint1: CGPoint(x: 0, y: 0),
            controlPoint2: CGPoint(x: 0.58, y: 1),
            animations: {
                view.alpha = 1
                view.transform = .identity
            }
        ).startAnimation(afterDelay: delay)
    }

    private func updateSnapshot() {
        let names = groups.flatMap { $0.slots.compactMap { $0.subviews.first?.accessibilityLabel } }
        let mode: String
        switch solution.layout {
        case let .sections(above, below): mode = "sections-\(above)-\(below)"
        case .compact: mode = "compact-\(compactSide == 0 ? "above" : "below")"
        }
        accessibilityValue = "\(mode):\(names.joined(separator: ","))"
    }
}

// MARK: - Per-Instrument Rivals

/// Canonical per-instrument rival sections with measured one/two-row reflow.
@MainActor
final class UKFirstRunRivalInstrumentsPreview: UKFirstRunRivalPlaybackView, UKFirstRunDemoHosting {
    private struct Section {
        let container: UIView
        let header: UKInstrumentSectionHeaderView
        let instrument: Instrument
        let group: UKFirstRunRivalRowGroup
        let slots: [UKFirstRunRivalRowSlot]
    }

    private var rotation = FirstRunInstrumentRotation(
        visibleInstruments: Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
    )
    private var sections: [Section] = []
    private var solution = FirstRunRivalsInstrumentsLayout.Solution(
        mode: .single, sections: 1, height: 102, fits: true
    )
    private var measuredRowHeight: CGFloat = 58
    private var measuredHeaderHeight: CGFloat = 36
    private var lastWidth: CGFloat = 0
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "fst.first-run.demo.rivals-instruments"
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshVisibleInstruments() }
        }
        rebuildSections()
    }

    deinit {
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(minimumHeight: 102, minimumWidth: 240, preferredHeight: 300, fit: .reflow)
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        let row = rivalRowHeight(at: 240)
        let header = headerHeight(at: 240)
        return FirstRunDemoMetrics(
            minimumHeight: CGFloat(FirstRunRivalsInstrumentsLayout.sectionHeight(
                rows: 1, header: Double(header), row: Double(row), hairline: 1
            )),
            minimumWidth: 240, preferredHeight: 300, fit: .reflow
        )
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        let geometryChanged = self.stage != stage
        firstRunApplyStage(stage)
        refit(geometryChanged: geometryChanged)
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        firstRunSetActive(active, animated: animated)
    }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        var result: [(UIView, TimeInterval)] = []
        var index = 0
        for section in sections {
            result.append((section.header, Double(index) * FirstRunMotion.rowStaggerSeconds))
            index += 1
            for (row, slot) in section.slots.enumerated() {
                if row == 0 {
                    result.append((section.group.section.cardView, Double(index) * FirstRunMotion.rowStaggerSeconds))
                }
                result.append((slot, Double(index) * FirstRunMotion.rowStaggerSeconds))
                index += 1
            }
        }
        return result
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        let frame = view.convert(view.bounds, to: self)
        return min(CGFloat(FirstRunMotion.entranceRise), max(0, bounds.maxY - frame.maxY))
    }

    override var firstRunAnimatedViews: [UIView] {
        sections.flatMap {
            [$0.container, $0.header, $0.group.section, $0.group.section.cardView] + $0.slots
        }
    }

    override func firstRunResetStillState() {
        rotation.reset()
        rebuildSections()
    }

    override var firstRunHasAutomaticWork: Bool {
        let foreground = window?.windowScene?.activationState == .foregroundActive
        return rotation.visibleInstruments.count > solution.sections
            && rotation.canRotate(
                isActive: isFirstRunActive,
                isPaused: isFirstRunPlaybackPaused,
                reduceMotion: stage.reduceMotion || UKAccessibility.reduceMotion,
                voiceOver: UIAccessibility.isVoiceOverRunning,
                switchControl: UIAccessibility.isSwitchControlRunning,
                stillBackground: DebugAnimationOverride.stillBackground,
                opaqueCard: UKAccessibility.cardIsOpaque,
                sceneActive: foreground
            )
    }

    override func firstRunPerformSwap() async {
        guard firstRunHasAutomaticWork else { return }
        let containers = sections.map(\.container)
        let travel = containers.map(firstRunSwapTravel).min() ?? 4
        firstRunFade(containers, alpha: 0, drop: min(4, travel))
        do { try await Task.sleep(for: FirstRunDemoTiming.fade) } catch {
            settleFirstRunMotion()
            return
        }
        guard rotation.advance() else {
            settleFirstRunMotion()
            return
        }
        rebuildSections()
        let replacements = sections.map(\.container)
        for container in replacements {
            container.alpha = 0
            container.transform = CGAffineTransform(
                translationX: 0, y: firstRunSwapTravel(for: container)
            )
        }
        firstRunFade(replacements, alpha: 1)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !sections.isEmpty, bounds.width > 0 else { return }
        let heights = sections.map { section in
            UKSelfSizing.fittingHeight(of: section.header, width: bounds.width)
                + 8 + section.group.section.fittedHeight(at: bounds.width)
        }
        let gap = CGFloat(FirstRunRivalsInstrumentsLayout.sectionGap)
        let total = heights.reduce(0, +) + gap * CGFloat(max(0, sections.count - 1))
        var y = max(0, (bounds.height - total) / 2)
        for (section, height) in zip(sections, heights) {
            section.container.frame = CGRect(x: 0, y: y, width: bounds.width, height: height)
            let headerHeight = UKSelfSizing.fittingHeight(of: section.header, width: bounds.width)
            section.header.frame = CGRect(x: 0, y: 0, width: bounds.width, height: headerHeight)
            section.group.section.frame = CGRect(
                x: 0, y: headerHeight + 8,
                width: bounds.width, height: height - headerHeight - 8
            )
            section.group.section.layoutIfNeeded()
            y += height + gap
        }
        updateSnapshot()
    }

    private func refit(geometryChanged: Bool) {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        let widthChanged = stage.size.width != lastWidth
        lastWidth = stage.size.width
        measuredRowHeight = rivalRowHeight(at: stage.size.width)
        measuredHeaderHeight = headerHeight(at: stage.size.width)
        var next = FirstRunRivalsInstrumentsLayout.solve(
            stageHeight: Double(stage.size.height),
            header: Double(measuredHeaderHeight),
            row: Double(measuredRowHeight),
            instruments: rotation.visibleInstruments.count
        )
        var fittedDouble = false
        if next.mode == .double {
            var count = next.sections
            while count > 0 {
                let height = (0..<count).reduce(CGFloat(0)) {
                    $0 + measuredInstrumentSectionHeight(
                        instrument: visibleInstrument(at: $1), rows: 2, width: stage.size.width
                    ) + ($1 > 0 ? 10 : 0)
                }
                if height <= stage.size.height + 0.5 {
                    next = .init(mode: .double, sections: count, height: Double(height), fits: true)
                    fittedDouble = true
                    break
                }
                count -= 1
            }
        }
        if !fittedDouble {
            let height = measuredInstrumentSectionHeight(
                instrument: visibleInstrument(at: 0), rows: 1, width: stage.size.width
            )
            next = .init(
                mode: .single, sections: 1, height: Double(height),
                fits: height <= stage.size.height + 0.5
            )
        }
        let changed = next.mode != solution.mode || next.sections != solution.sections
        solution = next
        if changed || widthChanged {
            settleFirstRunMotion()
            rebuildSections()
        }
        if changed { firstRunRestartClock() }
        else if geometryChanged { firstRunSettleAfterGeometryChange() }
        setNeedsLayout()
    }

    private func rivalRowHeight(at width: CGFloat) -> CGFloat {
        var measured: CGFloat = 58
        traitCollection.performAsCurrent {
            measured = instrumentsForMeasurement.compactMap { instrument -> CGFloat? in
                let pools = FirstRunDemoPool.instrumentRivals[instrument]
                return (pools.flatMap { $0.above + $0.below } ?? []).map { entry in
                    let row = UKRivalRowView(
                        displayName: entry.displayName, behindCount: entry.behindCount,
                        aheadCount: entry.aheadCount, direction: .above, identifier: ""
                    )
                    return UKSelfSizing.fittingHeight(
                        of: UKGroupSectionView.paddedRow(row), width: width
                    )
                }.max()
            }.max() ?? 58
        }
        return measured
    }

    private func headerHeight(at width: CGFloat) -> CGFloat {
        var measured: CGFloat = 36
        traitCollection.performAsCurrent {
            measured = instrumentsForMeasurement.map {
                UKSelfSizing.fittingHeight(
                    of: UKInstrumentSectionHeaderView(scope: .instrument($0)), width: width
                )
            }.max() ?? 36
        }
        return measured
    }

    private func measuredInstrumentSectionHeight(
        instrument: Instrument, rows: Int, width: CGFloat
    ) -> CGFloat {
        let header = UKInstrumentSectionHeaderView(scope: .instrument(instrument))
        let group = UKFirstRunRivalRowGroup.make(
            title: nil, count: rows, identifierPrefix: "fst.first-run.demo.measure"
        )
        for (side, slot) in group.slots.enumerated() {
            let direction: RivalDirection = side == 0 ? .above : .below
            let pools = FirstRunDemoPool.instrumentRivals[instrument]
            let rival = side == 0 ? pools?.above.first : pools?.below.first
            if let rival {
                slot.setRival(rival, direction: direction, identifier: "")
            }
        }
        return UKSelfSizing.fittingHeight(of: header, width: width)
            + 8 + group.section.fittedHeight(at: width)
    }

    private func rebuildSections() {
        sections.forEach { $0.container.removeFromSuperview() }
        let rowCount = solution.mode == .double ? 2 : 1
        let visible = visibleInstrumentSlice()
        sections = visible.enumerated().map { index, instrument in
            let prefix = "fst.first-run.demo.rivals-instruments.section.\(index)"
            let group = UKFirstRunRivalRowGroup.make(
                title: nil, count: rowCount,
                identifierPrefix: prefix
            )
            group.section.accessibilityIdentifier = nil
            let header = UKInstrumentSectionHeaderView(scope: .instrument(instrument))
            header.accessibilityIdentifier = "\(prefix).heading"
            header.accessibilityValue = instrument.rawValue
            let container = UIView()
            container.accessibilityIdentifier = prefix
            container.addSubview(header)
            container.addSubview(group.section)
            addSubview(container)
            return Section(
                container: container, header: header, instrument: instrument,
                group: group, slots: group.slots
            )
        }
        rebindSections()
        setNeedsLayout()
    }

    private func rebindSections() {
        for (sectionIndex, section) in sections.enumerated() {
            for (slotIndex, slot) in section.slots.enumerated() {
                let side = slotIndex
                let direction: RivalDirection = side == 0 ? .above : .below
                guard let rival = rival(instrument: section.instrument, side: side)
                else { continue }
                let prefix =
                    "fst.first-run.demo.rivals-instruments.section.\(sectionIndex)"
                slot.setRival(
                    rival, direction: direction,
                    identifier: "\(prefix).row.\(slotIndex)"
                )
            }
        }
        updateSnapshot()
    }

    /// The primary rival for a category and direction.
    ///
    /// - Parameters:
    ///   - instrument: Visible chart category.
    ///   - side: Zero for Above, one for Below.
    /// - Returns: The category's first rival in that direction.
    private func rival(instrument: Instrument, side: Int) -> FirstRunDemoPool.RivalEntry? {
        guard let pools = FirstRunDemoPool.instrumentRivals[instrument] else { return nil }
        let pool = side == 0 ? pools.above : pools.below
        return pool.first
    }

    /// The rotation's safely clamped zero-based selection index.
    private var currentIndex: Int {
        let visible = rotation.visibleInstruments
        guard let selected = rotation.currentInstrument,
              let index = visible.firstIndex(of: selected) else { return 0 }
        return index
    }

    /// Visible instruments used for measurement, with Lead as the no-settings fallback.
    private var instrumentsForMeasurement: [Instrument] {
        rotation.visibleInstruments.isEmpty ? [.lead] : rotation.visibleInstruments
    }

    /// Safely selects an instrument from the current visible source order.
    ///
    /// - Parameter index: Requested visible-instrument slot.
    /// - Returns: The chart at `index`, or Lead for an empty Settings set.
    private func visibleInstrument(at index: Int) -> Instrument {
        let visible = instrumentsForMeasurement
        return visible.indices.contains(index) ? visible[index] : visible[0]
    }

    /// The current category slice, clamped by the fitted section count.
    ///
    /// - Returns: Stable-position instruments to draw, beginning at the rotation index.
    private func visibleInstrumentSlice() -> [Instrument] {
        let visible = rotation.visibleInstruments
        guard !visible.isEmpty, solution.sections > 0 else { return [] }
        let count = min(solution.sections, visible.count)
        return (0..<count).map { visible[(currentIndex + $0) % visible.count] }
    }

    /// Reseeds the category rotation after a live Settings change.
    private func refreshVisibleInstruments() {
        let visible = Instrument.allCases.filter(UKSettings.visibleInstruments().contains)
        guard rotation.setVisibleInstruments(visible) else { return }
        lastWidth = 0
        refit(geometryChanged: false)
        firstRunRestartClock()
    }

    private func updateSnapshot() {
        let rows = sections.flatMap { section in
            section.slots.enumerated().compactMap { index, slot in
                let rival = rival(instrument: section.instrument, side: index)
                return rival.map { "\(section.instrument.rawValue).\(index).\($0.name)" }
            }
        }
        accessibilityValue = "\(solution.mode).\(solution.sections):\(rows.joined(separator: ","))"
    }
}

// MARK: - Head-to-Head

/// A measured canonical `RivalSongComparison` card over Songs' session-published pool.
@MainActor
final class UKFirstRunRivalsDetailPreview: UKFirstRunRivalPlaybackView, UKFirstRunDemoHosting {
    private let session: FestivalSession
    private let sessionObservation = UKObservationBag()
    private let networkObservation = UKObservationBag()
    private let gate = UKReloadGate(
        key: "rivals-detail",
        isLoading: true,
        spinnerLabel: "Loading Rivals"
    )
    private var rotation: FirstRunRowRotation<Song>?
    private var group: UKFirstRunRivalRowGroup?
    private var sourceSignature = ""
    private var phase = 0
    private var fittedCount = 0
    private var showsSubtitle = true
    private var showsAction = true
    private var measuredRowHeight: CGFloat = 84
    private var measuredHeaderHeight: CGFloat = 22
    private var mayLoadArtwork = false
    private var hasRevealed = false
    var firstRunDemoAllowsArtwork: Bool { mayLoadArtwork }

    /// - Parameter session: Session-published song pool and ephemeral artwork cache.
    init(session: FestivalSession) {
        self.session = session
        super.init(frame: .zero)
        clipsToBounds = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "fst.first-run.demo.rivals-detail"
        gate.translatesAutoresizingMaskIntoConstraints = true
        gate.onReveal = { [weak self] in self?.revealContent() }
        addSubview(gate)
        sessionObservation.observe { [weak self] in
            _ = session.firstRunSongPool
            _ = session.firstRunSongPoolObservation
            _ = session.isCatalogLoading
            _ = session.publicationRevision
            self?.rebindPool()
        }
        networkObservation.observe { [weak self] in
            _ = ArtworkNetworkStatus.shared.isConstrained
            self?.refreshArtwork()
        }
        rebindPool()
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(minimumHeight: 130, minimumWidth: 240, preferredHeight: 283, fit: .reflow)
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        let row = detailRowHeight(at: 240)
        let header = headerHeight(at: 240)
        let minimum = FirstRunRivalsDetailFit.height(
            rows: 1, header: Double(header), row: Double(row)
        )
        return FirstRunDemoMetrics(
            minimumHeight: max(130, CGFloat(minimum)), minimumWidth: 240,
            preferredHeight: 283, fit: .reflow
        )
    }

    func firstRunDemoBodyHeight(width: CGFloat) -> CGFloat? {
        guard width > 0 else { return nil }
        return ceil(CGFloat(FirstRunRivalsDetailFit.height(
            rows: 1,
            header: Double(headerHeight(at: width)),
            row: Double(detailRowHeight(at: width))
        )))
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        let geometryChanged = self.stage != stage
        firstRunApplyStage(stage)
        refit(geometryChanged: geometryChanged)
        refreshArtwork()
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        firstRunSetActive(active, animated: animated)
        if active, gate.showsContent {
            revealContent()
        }
        refreshArtwork()
    }

    override var firstRunHasAutomaticWork: Bool { rotation != nil && !rotation!.rows.isEmpty }

    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        guard let group else { return [] }
        var items: [(UIView, TimeInterval)] = []
        if let header = group.section.headerView { items.append((header, 0)) }
        if let first = group.slots.first {
            items.append((group.section.cardView, FirstRunMotion.detailStaggerSeconds))
            items.append((first, FirstRunMotion.detailStaggerSeconds))
        }
        for (index, slot) in group.slots.dropFirst().enumerated() {
            items.append((slot, Double(index + 2) * FirstRunMotion.detailStaggerSeconds))
        }
        return items
    }

    func firstRunDemoEntranceRise(for view: UIView) -> CGFloat {
        let frame = view.convert(view.bounds, to: self)
        return min(CGFloat(FirstRunMotion.entranceRise), max(0, bounds.maxY - frame.maxY))
    }

    override var firstRunAnimatedViews: [UIView] {
        guard let group else { return [] }
        return [group.section, group.section.cardView]
            + (group.section.headerView.map { [$0] } ?? [])
            + group.slots
    }

    override func firstRunResetStillState() {
        phase = 0
        if let pool = rotation?.pool {
            rotation = FirstRunRowRotation(pool: pool, visible: fittedCount)
        }
        rebuildGroup()
    }

    override func firstRunPerformSwap() async {
        guard let old = group else { return }
        if let header = old.section.headerView { firstRunFade([header], alpha: 0) }
        firstRunFade(
            [old.section.cardView], alpha: 0,
            drop: firstRunSwapTravel(for: old.section.cardView)
        )
        do { try await Task.sleep(for: FirstRunDemoTiming.fade) } catch {
            settleFirstRunMotion()
            return
        }
        if var next = rotation, next.canRotate {
            let indices = next.nextSwap()
            next.replace(indices)
            rotation = next
        }
        phase += 1
        rebuildGroup()
        guard let replacement = group else { return }
        animateReplacement(replacement)
    }

    override func firstRunPlaybackPolicyDidChange() {
        super.firstRunPlaybackPolicyDidChange()
        refreshArtwork()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gate.frame = bounds
        guard let group, bounds.width > 0 else { return }
        Self.settle(group.section, width: bounds.width)
        let height = group.section.fittedHeight(at: bounds.width)
        group.section.frame = CGRect(
            x: 0, y: max(0, (bounds.height - height) / 2),
            width: bounds.width, height: height
        )
        group.section.layoutIfNeeded()
        updateSnapshot()
    }

    private func rebindPool() {
        let songs = session.firstRunDemoSongs(
            count: FirstRunDemoSongs.rotationPoolSize, prefersShop: false
        )
        let signature = songs.map(\.songId).joined(separator: "|")
        gate.update(
            key: "\(session.firstRunSongPoolObservation ?? -1):\(signature)",
            isLoading: songs.isEmpty && session.isCatalogLoading
        )
        if signature != sourceSignature || rotation == nil && !songs.isEmpty {
            sourceSignature = signature
            rotation = songs.isEmpty ? nil : FirstRunRowRotation(pool: songs, visible: fittedCount)
            refit(geometryChanged: false)
            firstRunRestartClock()
        }
    }

    private func refit(geometryChanged: Bool) {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        measuredRowHeight = detailRowHeight(at: stage.size.width)
        measuredHeaderHeight = headerHeight(at: stage.size.width)
        let old = fittedCount
        let poolCount = rotation?.pool.count ?? 4
        fittedCount = min(3, max(1, FirstRunRivalsDetailFit.count(
            availableHeight: Double(stage.size.height),
            header: Double(measuredHeaderHeight),
            row: Double(measuredRowHeight),
            poolCount: poolCount == 0 ? 4 : poolCount
        )))
        showsSubtitle = true
        showsAction = true
        while measuredDetailGroupHeight(rows: fittedCount, width: stage.size.width)
                > stage.size.height + 0.5 {
            if showsSubtitle {
                showsSubtitle = false
            } else if showsAction {
                showsAction = false
            } else if fittedCount > 1 {
                fittedCount -= 1
            } else {
                break
            }
        }
        rotation?.resize(visible: fittedCount)
        rebuildGroup()
        if old != fittedCount { firstRunRestartClock() }
        else if geometryChanged { firstRunSettleAfterGeometryChange() }
    }

    private func detailRowHeight(at width: CGFloat) -> CGFloat {
        let category = FirstRunDemoPool.rivalDetailCategories[0]
        let songs = rotation?.pool ?? FirstRunDemoSongs.placeholders(count: 4)
        var measured: CGFloat = 84
        traitCollection.performAsCurrent {
            measured = songs.prefix(4).enumerated().map { index, song in
                let isPlaceholder = rotation == nil || song.isFirstRunPlaceholder
                let comparison = Self.comparison(
                    song: song, rank: category.ranks[index % category.ranks.count], redacted: isPlaceholder
                )
                let row = UKRivalSongRowView(
                    song: comparison, albumArt: nil, session: session,
                    playerName: "You",
                    rivalName: FirstRunRivalDemoCopy.headToHeadRival,
                    opensSong: false, redactsSongText: isPlaceholder,
                    pillBenchmark: .firstRunHeadToHead
                )
                return Self.settledHeight(
                    of: UKGroupSectionView.paddedRow(row), width: width
                )
            }.max() ?? 84
        }
        return measured
    }

    /// Lays a view out at `width` so width-dependent stacks (the rank pills'
    /// ``UKFittingStack``) choose their axis before Auto Layout measures the height.
    ///
    /// - Parameters:
    ///   - view: The view to settle.
    ///   - width: The width the view is shown at.
    private static func settle(_ view: UIView, width: CGFloat) {
        guard width > 0 else { return }
        let height = max(1, UKSelfSizing.fittingHeight(of: view, width: width))
        view.bounds.size = CGSize(width: width, height: max(view.bounds.height, height))
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    /// The fitting height of `view` at `width` after its width-dependent stacks settle.
    ///
    /// - Parameters:
    ///   - view: An unparented measuring view.
    ///   - width: The width the view is shown at.
    /// - Returns: The settled fitting height.
    private static func settledHeight(of view: UIView, width: CGFloat) -> CGFloat {
        settle(view, width: width)
        return UKSelfSizing.fittingHeight(of: view, width: width)
    }

    private func headerHeight(at width: CGFloat) -> CGFloat {
        var measured: CGFloat = 22
        traitCollection.performAsCurrent {
            measured = FirstRunDemoPool.rivalDetailCategories.map {
                UKSelfSizing.fittingHeight(
                    of: UKSectionHeaderView($0.title, subtitle: $0.subtitle),
                    width: max(1, width - 8)
                )
            }.max() ?? 22
        }
        return measured
    }

    private func measuredDetailGroupHeight(rows: Int, width: CGFloat) -> CGFloat {
        let category = FirstRunDemoPool.rivalDetailCategories[phase % FirstRunDemoPool.rivalDetailCategories.count]
        let group = UKFirstRunRivalRowGroup.makeDetail(
            title: category.title,
            subtitle: showsSubtitle ? category.subtitle : nil,
            count: rows,
            showsAction: showsAction,
            identifierPrefix: "fst.first-run.demo.measure-detail"
        )
        for (index, slot) in group.slots.enumerated() {
            let sample = rotation?.pool.indices.contains(index) == true ? rotation!.pool[index] : nil
            let placeholder = sample ?? FirstRunDemoSongs.placeholders(count: 1)[0]
            let comparison = Self.comparison(
                song: placeholder,
                rank: category.ranks[index % category.ranks.count],
                redacted: sample == nil
            )
            slot.setComparison(
                comparison, song: sample, session: session, identifier: "",
                allowsArtwork: false
            )
        }
        Self.settle(group.section, width: width)
        return group.section.fittedHeight(at: width)
    }

    private func rebuildGroup() {
        guard fittedCount > 0 else { return }
        group?.section.removeFromSuperview()
        let category = FirstRunDemoPool.rivalDetailCategories[phase % FirstRunDemoPool.rivalDetailCategories.count]
        let next = UKFirstRunRivalRowGroup.makeDetail(
            title: category.title,
            subtitle: showsSubtitle ? category.subtitle : nil,
            count: fittedCount,
            showsAction: showsAction,
            identifierPrefix: "fst.first-run.demo.rivals-detail"
        )
        group = next
        gate.contentView.addSubview(next.section)
        next.section.accessibilityIdentifier = "fst.first-run.demo.rivals-detail"
        next.section.headerView?.accessibilityIdentifier =
            "fst.first-run.demo.rivals-detail.category"
        next.section.cardView.accessibilityIdentifier =
            "fst.first-run.demo.rivals-detail.group"
        for (index, slot) in next.slots.enumerated() {
            let sample = rotation?.rows.indices.contains(index) == true ? rotation!.rows[index] : nil
            let placeholder = sample ?? FirstRunDemoSongs.placeholders(count: 1)[0]
            let comparison = Self.comparison(
                song: placeholder, rank: category.ranks[index % category.ranks.count],
                redacted: sample == nil
            )
            slot.setComparison(
                comparison, song: sample, session: session,
                identifier: "fst.first-run.demo.rivals-detail.row.\(index)",
                allowsArtwork: mayLoadArtwork
            )
        }
        setNeedsLayout()
    }

    private static func comparison(
        song: Song, rank: FirstRunDemoPool.RivalComparison, redacted: Bool
    ) -> RivalSongComparison {
        RivalSongComparison(
            songId: song.songId,
            title: redacted ? nil : song.title,
            artist: redacted ? nil : song.artist,
            instrument: rank.instrument.rawValue,
            userRank: rank.userRank,
            rivalRank: rank.rivalRank,
            rankDelta: rank.rivalRank - rank.userRank,
            userScore: rank.userScore,
            rivalScore: rank.rivalScore
        )
    }

    private func animateReplacement(_ group: UKFirstRunRivalRowGroup) {
        if let header = group.section.headerView {
            header.alpha = 0
            header.transform = CGAffineTransform(
                translationX: 0, y: firstRunDemoEntranceRise(for: header)
            )
            UKFirstRunRivalGroupsPreview.animateEntrance(header, delay: 0, rise: 0)
        }
        group.section.cardView.alpha = 0
        group.section.cardView.transform = CGAffineTransform(
            translationX: 0, y: firstRunSwapTravel(for: group.section.cardView)
        )
        UKFirstRunRivalGroupsPreview.animateEntrance(
            group.section.cardView, delay: FirstRunMotion.detailStaggerSeconds, rise: 0
        )
        for (index, slot) in group.slots.enumerated() {
            slot.alpha = 0
            slot.transform = CGAffineTransform(translationX: 0, y: min(
                CGFloat(FirstRunMotion.entranceRise), max(0, bounds.maxY - slot.convert(slot.bounds, to: self).maxY)
            ))
            UKFirstRunRivalGroupsPreview.animateEntrance(
                slot, delay: Double(index + 1) * FirstRunMotion.detailStaggerSeconds, rise: 0
            )
        }
    }

    private func refreshArtwork() {
        let allowed = window?.windowScene?.activationState == .foregroundActive
            && !ArtworkNetworkStatus.shared.isConstrained
            && !UKAccessibility.cardIsOpaque
        guard allowed != mayLoadArtwork else { return }
        mayLoadArtwork = allowed
        rebuildGroup()
    }

    private func revealContent() {
        guard !hasRevealed else { return }
        hasRevealed = true
        group?.section.alpha = 1
    }

    private func updateSnapshot() {
        let category = FirstRunDemoPool.rivalDetailCategories[
            phase % FirstRunDemoPool.rivalDetailCategories.count
        ]
        let instruments = category.ranks.prefix(fittedCount).map(\.instrument.rawValue).joined(separator: ",")
        accessibilityValue =
            "\(phase % FirstRunDemoPool.rivalDetailCategories.count):\(category.title):"
            + "\(category.subtitle):\(fittedCount):\(instruments):"
            + "\(showsAction ? "action" : "compact"):\(rotation == nil ? "redacted" : "live")"
    }
}
#endif
