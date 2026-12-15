#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

/// Interactive Navigation lesson following the UIKit shell's current tabs, rail or flyout.
@MainActor
final class UKFirstRunNavigationDemo:
    UIView, UKFirstRunDemoHosting, UITabBarDelegate, UIGestureRecognizerDelegate {
    enum Variant: String, CaseIterable {
        case bottom, edgeBar, flyout

        /// Temporary source compatibility for the locked pre-Round-4 test.
        @available(*, deprecated, message: "Use edgeBar")
        static var rail: Self { .edgeBar }
    }

    struct Item: Identifiable, Equatable {
        let id: String
        let title: String
        let symbol: String
    }

    private let session: FestivalSession
    private let layout: () -> DeviceLayout
    private let sessionObservation = UKObservationBag()
    private let glass = UKGlassView(.control, capsule: false, interactive: true)
    private let tabBar = UITabBar()
    private let figure = UIView()
    private let scroll = UKScrollView()
    private var variant = Variant.bottom
    private var items: [Item] = []
    private var selectedID = "songs"
    private var buttons: [String: UIControl] = [:]
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var isActive = false
    private var playbackPaused = false
    private var playbackStoppedByUser = false
    private var playbackTask: Task<Void, Never>?
    private var playbackDeadline = FirstRunDemoPausableDeadline(
        interval: FirstRunDemoTiming.barSelectInterval
    )
    private var playbackRunStarted: ContinuousClock.Instant?
    private var accessibilityObserver: UKAccessibilityObserver?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// Creates a local-only shell navigation specimen.
    init(session: FestivalSession, layout: @escaping () -> DeviceLayout) {
        self.session = session
        self.layout = layout
        super.init(frame: .zero)
        accessibilityIdentifier = "fst.first-run.demo.songs-navigation"
        scroll.alwaysBounceVertical = false
        figure.accessibilityContainerType = .semanticGroup
        glass.translatesAutoresizingMaskIntoConstraints = true
        glass.isHidden = true
        addSubview(glass)
        addSubview(scroll)
        tabBar.delegate = self
        tabBar.tintColor = BrandUIColors.accentBlue
        tabBar.accessibilityIdentifier = "fst.first-run.demo.songs-navigation.tab-bar"
        // Keep the specimen tab bar in stacked icon-above-label layout even when
        // hosted on a regular-width landscape phone (e.g. Pro Max landscape) where
        // UIKit would otherwise switch UITabBar to inline side-by-side labels and
        // truncate 5 tabs inside the split demo stage.
        tabBar.traitOverrides.horizontalSizeClass = .compact
        tabBar.traitOverrides.verticalSizeClass = .regular
        let tabTap = UITapGestureRecognizer(
            target: self, action: #selector(tabBarWasTapped)
        )
        tabTap.cancelsTouchesInView = false
        tabTap.delegate = self
        tabBar.addGestureRecognizer(tabTap)
        refreshItems()
        sessionObservation.observe { [weak self] in
            _ = session.selectedPlayer
            _ = session.selectedBand
            self?.refreshItems()
        }
        registerForTraitChanges([
            UITraitPreferredContentSizeCategory.self,
            UITraitLegibilityWeight.self,
        ]) { (self: UKFirstRunNavigationDemo, _) in
            self.rebuild()
            self.setNeedsLayout()
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            self?.refreshPlayback()
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let scene = notification.object as? UIScene else { return }
                MainActor.assumeIsolated {
                    guard self?.window?.windowScene === scene else { return }
                    self?.refreshPlayback(
                        sceneActive: name == UIScene.didActivateNotification
                    )
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        playbackTask?.cancel()
        sceneObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(
            minimumHeight: 120, minimumWidth: 80,
            preferredHeight: 260, fit: .reflow, interactive: true
        )
    }

    /// Publishes the minimum that keeps every native tab title readable.
    var firstRunDemoMetrics: FirstRunDemoMetrics {
        let minimumWidth: CGFloat = switch variant(for: layout()) {
        case .bottom, .edgeBar:
            resolvedItems().count >= 5 ? 356 : 320
        case .flyout: 240
        }
        return FirstRunDemoMetrics(
            minimumHeight: 120, minimumWidth: minimumWidth,
            preferredHeight: 260, fit: .reflow, interactive: true
        )
    }

    /// Rebuilds the native specimen for a newly measured first-run stage.
    ///
    /// - Parameter stage: Stage geometry, split state and motion policy.
    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        variant = variant(for: layout())
        accessibilityValue = variant.rawValue
        rebuild()
        setNeedsLayout()
    }

    /// Returns the chrome view that participates in the slide's entrance.
    var firstRunDemoEntranceItems: [(view: UIView, delay: TimeInterval)] {
        [(variant != .flyout ? tabBar : glass, 0.3)]
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        isActive = active
        refreshPlayback()
    }

    func firstRunDemoPausePlayback(_ paused: Bool) {
        playbackPaused = paused
        refreshPlayback()
    }

    /// Resolves the chrome-specific Navigation narration while retaining the catalogue seam.
    ///
    /// - Parameters:
    ///   - variant: The native navigation chrome represented by the demo.
    ///   - catalogue: The platform-shared catalogue description.
    /// - Returns: Narration for the selected navigation variant.
    static func narration(for variant: Variant, catalogue: String) -> String {
        switch variant {
        case .bottom:
            "Use the bottom tabs to navigate the app. Select a player or band to enable even more options."
        case .edgeBar:
            "Use the tabs along the edge of the screen to navigate the app. Select a player or band to enable even more options."
        case .flyout:
            "Use the sidebar to navigate the app. Select a player or band to enable even more options."
        }
    }

    /// Resolves narration from a catalogue slide definition.
    ///
    /// - Parameters:
    ///   - variant: The native navigation chrome represented by the demo.
    ///   - catalogue: The catalogue slide supplying the shared description.
    /// - Returns: Narration for the selected navigation variant.
    static func narration(for variant: Variant, catalogue: FirstRunSlide) -> String {
        narration(for: variant, catalogue: catalogue.description)
    }

    /// Resolves narration from the live layout before a stage has been applied.
    var firstRunDemoNarrationDescription: String? {
        Self.narration(for: variant(for: layout()), catalogue: "")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        variant = variant(for: layout())
        rebuildIfNeeded()
        layoutFigure()
        refreshPlayback()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPlayback()
    }

    private var profileKind: FestivalProfileKind {
        if session.selectedBand != nil { return .band }
        if session.selectedPlayer != nil { return .player }
        return .none
    }

    /// Maps shell chrome to the demo's three native rendering variants.
    ///
    /// - Parameter layout: Current device and shell layout.
    /// - Returns: The matching specimen variant.
    private func variant(for layout: DeviceLayout) -> Variant {
        switch layout.sectionChrome {
        case .sidebar: .flyout
        case .verticalBar: .edgeBar
        case .tabBar: .bottom
        }
    }

    private func refreshItems() {
        let next = resolvedItems()
        guard next != items else { return }
        items = next
        if !items.contains(where: { $0.id == selectedID }) { selectedID = "songs" }
        rebuild()
    }

    /// Resolves the canonical destinations for the current profile and chrome.
    ///
    /// - Returns: Ordered tab or flyout rows.
    private func resolvedItems() -> [Item] {
        switch variant(for: layout()) {
        case .bottom, .edgeBar:
            let sections = FestivalTabPolicy.fittingSearchTab(
                FestivalTabPolicy.sections(profile: profileKind, regularWidth: false)
            )
            return sections.map { Item(id: $0.rawValue, title: $0.title, symbol: $0.symbol) }
                + [Item(id: "search", title: "Search", symbol: "magnifyingglass")]
        case .flyout:
            let regular = FestivalTabPolicy.sections(profile: profileKind, regularWidth: true)
            let visible = regular.filter { $0 != .shop }
            let hideShop = UKSettings.bool("fst.settings.hideShop", default: false)
            let rows = [DrawerMenu.search]
                + DrawerMenu.browse(
                    profile: profileKind, visibleSections: visible, hideShop: hideShop
                )
                + DrawerMenu.more
            return rows.map { Item(id: $0.id, title: $0.title, symbol: $0.symbol) }
        }
    }

    private func rebuildIfNeeded() {
        if items != resolvedItems() { refreshItems() }
    }

    /// Rebuilds the tab bar or flyout while preserving the selected example destination.
    private func rebuild() {
        figure.subviews.forEach { $0.removeFromSuperview() }
        buttons = [:]
        glass.isCapsule = false
        glass.isHidden = variant != .flyout
        tabBar.isHidden = variant == .flyout
        if variant != .flyout {
            tabBar.items = items.enumerated().map { index, item in
                let barItem = UITabBarItem(
                    title: item.title, image: UIImage(systemName: item.symbol), tag: index
                )
                barItem.accessibilityIdentifier =
                    "fst.first-run.demo.songs-navigation.\(item.id)"
                barItem.accessibilityLabel = item.title
                barItem.accessibilityHint = "Selects this example destination."
                return barItem
            }
            figure.addSubview(tabBar)
            isAccessibilityElement = false
            accessibilityElements = [tabBar]
            updateSelection()
            return
        }
        for item in items {
            let control = UKDrawerRow(
                title: item.title, symbol: item.symbol,
                isCurrent: item.id == selectedID
            )
            control.accessibilityIdentifier = "fst.first-run.demo.songs-navigation.\(item.id)"
            control.accessibilityHint = "Selects this example destination."
            control.setFirstRunDecorativeIdentifier(
                "fst.first-run.demo.songs-navigation.\(item.id)"
            )
            control.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.stopPlaybackForUserInteraction()
                guard self.selectedID != item.id else { return }
                self.selectedID = item.id
                self.updateSelection()
            }, for: .touchUpInside)
            figure.addSubview(control)
            buttons[item.id] = control
        }
        isAccessibilityElement = false
        accessibilityElements = items.compactMap { buttons[$0.id] }
        updateSelection()
    }

    /// Mirrors the local selection into native tab or row accessibility state.
    private func updateSelection() {
        if variant != .flyout {
            tabBar.selectedItem = tabBar.items?.first {
                $0.tag == items.firstIndex(where: { $0.id == selectedID })
            }
            for item in tabBar.items ?? [] {
                let selected = item === tabBar.selectedItem
                item.accessibilityTraits = selected ? [.button, .selected] : .button
                item.accessibilityValue = selected ? "selected" : "unselected"
            }
            return
        }
        for (id, control) in buttons {
            let selected = id == selectedID
            control.isSelected = selected
            control.accessibilityValue = selected ? "selected" : "unselected"
            if let row = control as? UKDrawerRow {
                row.setCurrent(selected)
            }
            control.accessibilityTraits = selected ? [.button, .selected] : .button
        }
    }

    /// Lays out the active chrome inside the resolved stage without inventing rail rows.
    private func layoutFigure() {
        guard stage.size.width > 0, !items.isEmpty else { return }
        let labelled = variant == .flyout
        let width: CGFloat
        let rowHeight: CGFloat
        let stackHeight: CGFloat
        let gap: CGFloat
        switch variant {
        case .bottom, .edgeBar:
            width = min(stage.size.width, 472)
            rowHeight = max(
                56,
                ceil(tabBar.sizeThatFits(CGSize(width: width, height: 0)).height)
            )
            stackHeight = rowHeight
            gap = 0
        case .flyout:
            width = min(stage.size.width, 260)
            rowHeight = stage.size.height < 300 ? 44 : 48
            stackHeight = rowHeight * CGFloat(items.count) + 2 * CGFloat(max(0, items.count - 1))
            gap = 2
        }
        let horizontal = variant != .flyout && !labelled
        let figureWidth = horizontal ? width : min(width, stage.size.width)
        let rowHeights = items.map { item -> CGFloat in
            guard labelled, let control = buttons[item.id] else { return rowHeight }
            return max(rowHeight, UKSelfSizing.fittingHeight(of: control, width: figureWidth))
        }
        let figureHeight = labelled
            ? rowHeights.reduce(0, +) + gap * CGFloat(max(0, items.count - 1))
            : stackHeight
        let y = max(0, (bounds.height - min(figureHeight, bounds.height)) / 2)
        scroll.isHidden = figureHeight <= bounds.height
        let x = (bounds.width - figureWidth) / 2
        figure.removeFromSuperview()
        tabBar.removeFromSuperview()
        glass.removeFromSuperview()
        if figureHeight > bounds.height {
            scroll.frame = CGRect(x: x, y: 0, width: figureWidth, height: bounds.height)
            scroll.contentSize = CGSize(width: figureWidth, height: figureHeight)
            if variant != .flyout {
                scroll.addSubview(tabBar)
                tabBar.frame = CGRect(
                    x: 0, y: y, width: figureWidth, height: figureHeight
                )
            } else {
                scroll.addSubview(glass)
                glass.frame = CGRect(
                    x: 0, y: 0, width: figureWidth, height: figureHeight
                )
                glass.contentView.addSubview(figure)
            }
        } else {
            scroll.frame = bounds
            if variant != .flyout {
                addSubview(tabBar)
            } else {
                addSubview(glass)
                glass.contentView.addSubview(figure)
            }
        }
        if variant != .flyout {
            tabBar.frame = CGRect(
                x: figureHeight > bounds.height ? 0 : x,
                y: figureHeight > bounds.height ? 0 : y,
                width: figureWidth,
                height: figureHeight
            )
        } else {
            if figureHeight <= bounds.height {
                glass.frame = CGRect(
                    x: x, y: y, width: figureWidth, height: figureHeight
                )
            }
            glass.layoutIfNeeded()
            figure.frame = glass.contentView.bounds
        }
        if horizontal { return }
        var rowY: CGFloat = 0
        for (item, height) in zip(items, rowHeights) {
            buttons[item.id]?.frame = CGRect(
                x: 0, y: rowY, width: figureWidth, height: height
            )
            rowY += height + gap
        }
    }

    func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
        guard tabBar === self.tabBar, items.indices.contains(item.tag) else { return }
        stopPlaybackForUserInteraction()
        selectedID = items[item.tag].id
        updateSelection()
    }

    private func refreshPlayback(sceneActive: Bool? = nil) {
        let foreground = sceneActive ?? (
            window?.windowScene?.activationState == .foregroundActive
                || (window != nil && window?.windowScene == nil)
        )
        let canRun = isActive
            && !playbackPaused
            && !playbackStoppedByUser
            && !(stage.reduceMotion || UKAccessibility.reduceMotion)
            && !UIAccessibility.isVoiceOverRunning
            && !UIAccessibility.isSwitchControlRunning
            && !DebugAnimationOverride.stillBackground
            && !UKAccessibility.cardIsOpaque
            && foreground
            && items.count > 1
        if canRun {
            startPlaybackIfNeeded()
        } else {
            pausePlayback()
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
                do {
                    try await Task.sleep(
                        until: target, tolerance: .milliseconds(8), clock: .continuous
                    )
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                self.playbackRunStarted = target
                self.playbackDeadline.rearm()
                target = target.advanced(by: FirstRunDemoTiming.barSelectInterval)
                guard let current = self.items.firstIndex(where: {
                    $0.id == self.selectedID
                }) else { continue }
                self.selectedID = self.items[(current + 1) % self.items.count].id
                UIView.animate(
                    withDuration: 0.3, delay: 0,
                    usingSpringWithDamping: 0.82, initialSpringVelocity: 0.4,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    self.updateSelection()
                }
            }
        }
    }

    private func pausePlayback() {
        if let started = playbackRunStarted {
            playbackDeadline.pause(after: ContinuousClock.now - started)
        }
        playbackTask?.cancel()
        playbackTask = nil
        playbackRunStarted = nil
    }

    private func stopPlaybackForUserInteraction() {
        playbackStoppedByUser = true
        pausePlayback()
    }

    @objc private func tabBarWasTapped() {
        stopPlaybackForUserInteraction()
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    #if DEBUG
    var debugSelectedID: String { selectedID }
    var debugPlaybackStoppedByUser: Bool { playbackStoppedByUser }
    var debugTabBar: UITabBar { tabBar }
    var debugGlass: UKGlassView { glass }
    #endif
}
#endif
