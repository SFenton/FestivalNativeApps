#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Root

/// Owns the shell: one ``UKSectionStack`` per section inside a `UITabBarController` (phone
/// tabs with the trailing Search tab; at regular iPad width the same controller with its bar
/// hidden and the drawer as the flyout), the hamburger drawer, the profile and notification
/// buttons, the Search tab, tab and section transitions (``RootTabTransition``), conditional
/// sections (``ShellPresentation``, ``FestivalTabPolicy``), launch overrides
/// (``FestivalLaunch``) and the published ``DeviceLayout`` / ``ShellPresentation`` in
/// ``UKShellState``. Pages reach it through ``UKNavigating``.
///
/// The class is split across extensions: ``UKRootViewController+Layout``,
/// ``UKRootViewController+Navigation``, ``UKRootViewController+Chrome`` and
/// ``UKRootViewController+Commands``.
final class UKRootViewController: UIViewController {
    // MARK: Inputs

    let launch: FestivalLaunch
    let shellState = UKShellState()
    let observations = UKObservationBag()
    private struct ChromeStateInput: Equatable {
        let selectionRevision: Int
        let accountId: String?
        let displayName: String?
        let selectedBandId: String?
        let notificationsState: NotificationsLoadState
        let unreadBadgeCount: Int
    }
    private struct NavigationSessionInput: Equatable {
        let accountId: String?
        let bandType: BandType?
        let bandTeamKey: String?
    }
    private struct SyncIndicatorInput: Equatable {
        let indicatorMode: SyncHeaderIndicatorMode
        let isBusy: Bool
        let indicatorVisible: Bool
        let indicatorHidesImmediately: Bool
        let isManualSyncInFlight: Bool
        let connectivity: SyncConnectivityState
        let headerAccessibilityLabel: String
    }
    private var pendingChromeStateInput: ChromeStateInput?
    private var pendingNavigationSessionInput: NavigationSessionInput?
    private var pendingSyncIndicatorInput: SyncIndicatorInput?
    private var lastChromeStateInput: ChromeStateInput?
    private var lastNavigationSessionInput: NavigationSessionInput?
    private var lastSyncIndicatorInput: SyncIndicatorInput?

    // MARK: Structure

    let tabs = UITabBarController()
    var stacks: [FestivalSection: UKSectionStack] = [:]
    var sections: [FestivalSection] = []
    var searchModel = GlobalSearchModel()
    var searchController: UKGlobalSearchViewController?
    var searchNavigation: UINavigationController?
    var drawer: UKDrawerViewController?
    var edgeSwipe: UIScreenEdgePanGestureRecognizer?

    // MARK: State

    var selected: FestivalSection
    var searchActive = false
    var layout: DeviceLayout = .standardPhone
    /// Hosted tests override the device idiom to keep compact-iPad chrome coverage on a
    /// phone simulator.
    var deviceIsPhoneOverride: Bool?
    /// Hosted tests override the resolved layout so top-edge, vertical-bar and split-pane
    /// transition tests stay deterministic across iPhone, iPad and Duo simulators.
    var layoutOverride: DeviceLayout?
    var hingeState: HingeState?
    var appliedRegularSet: Bool?
    var presentation = ShellPresentation.resolve(layout: .standardPhone, usesSidebarShell: false)
    var applyingTabSelection = false
    var didApplyLaunch = false
    var windowRoute: FestivalWindowRoute?
    var windowRouteApplied = false
    var liveToken = UUID()
    var chromeControllers = NSHashTable<UIViewController>.weakObjects()
    let chromeOwners = NSMapTable<UKSectionStack, UIViewController>.weakToWeakObjects()
    var accessoryFocusToken = 0
    weak var layoutWindow: UIWindow?
    /// The simulated Duo window readout (`UKDebugDuoWindowReadout`), Debug only.
    var duoReadout: UIView?
    var splitOpenSections: Set<FestivalSection> = []
    var refreshTask: Task<Void, Never>?
    private var needsNotificationRefreshOnForeground = false
    var openingApplied = false
    let focusAnchor = AccessibilityFocusAnchor.AnchorView()
    var tabsHidden = false
    var searchTabRef: AnyObject?
    /// Each section's `UITab` (iOS 18+), kept across tab-set rebuilds: `UITab` caches the
    /// controller its provider returned, and handing a section's live stack to a second tab
    /// asserts in `-[UITab viewController]` (selecting a player rebuilt the set and crashed).
    var sectionTabs: [FestivalSection: AnyObject] = [:]
    let floatingTools = UKFloatingPageToolsView()
    var floatingToolsBottomEdge: UKScrollEdge?
    weak var floatingToolsScrollView: UIScrollView?
    let scrollReflow = UKScrollReflowCoordinator()
    var floatingConstraints: [NSLayoutConstraint] = []
    var floatingTop: NSLayoutConstraint?
    var floatingBottom: NSLayoutConstraint?
    var floatingToolsScrollEdge: PageToolsRowEdge?
    weak var topReservedPage: UIViewController?
    /// The active navigation transitions that temporarily own each section's page tools.
    var pageToolsTransitionDepth: [FestivalSection: Int] = [:]
    /// Outgoing top-reserved pages released only after every active tools transition settles.
    let deferredTopReserveRelease = NSHashTable<UIViewController>.weakObjects()
    /// Whether the selected section's page tools are moving with native navigation.
    var isFloatingToolsTransitioning: Bool { (pageToolsTransitionDepth[selected] ?? 0) > 0 }
    /// Whether any section still owns an active floating-tools navigation transition.
    var hasAnyFloatingToolsTransition: Bool { pageToolsTransitionDepth.values.contains { $0 > 0 } }
    var floatingLeading: NSLayoutConstraint?
    var floatingTrailing: NSLayoutConstraint?
    var expandedBarInset: CGFloat = 0
    var tabsSearchAsTab = false
    #if DEBUG
    lazy var pageMenuMirror = UKPageMenuMirror.install(on: self)
    /// Opt-in accessibility JSON probe for layout-parity journeys.
    var layoutParityProbe: UKLayoutParityProbe?
    #endif

    // MARK: Background lane

    /// The shared artwork backdrop, installed once under the shell (``UKBackgroundView``).
    lazy var background = UKBackgroundView(session: session)
    /// The window's sole registration with the shared artwork coordinator.
    lazy var backgroundRegistration = UKBackgroundRegistration(session: session, mode: .carousel)

    /// Creates a window's root.
    ///
    /// - Parameter windowRoute: The content an "Open in New Window" request opened this
    ///   window with, if any.
    init(windowRoute: FestivalWindowRoute? = nil) {
        launch = FestivalLaunch.resolve(windowRoute: windowRoute)
        selected = launch.selected
        self.windowRoute = windowRoute
        searchActive = launch.opensSearch
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The session every screen of this window reads.
    var session: FestivalSession { launch.session }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = BackdropPresentation.baseUIColor
        scrollReflow.installDebugTrace(in: view)
        addChild(tabs)
        tabs.view.frame = view.bounds
        tabs.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tabs.view.backgroundColor = .clear
        tabs.delegate = self
        focusAnchor.isUserInteractionEnabled = false
        focusAnchor.frame = .zero
        view.addSubview(focusAnchor)
        view.addSubview(tabs.view)
        background.install(in: view) // Background lane: the one shared backdrop, beneath the tabs.
        tabs.didMove(toParent: self)
        installFocusTrace()
        // The tab bar never minimizes on scroll (page-tools-and-nav-chrome R40).
        if #available(iOS 26.0, *) { tabs.tabBarMinimizeBehavior = .never }
        floatingTools.translatesAutoresizingMaskIntoConstraints = false
        placeFloatingToolsInSelectedStack()
        installEdgeSwipe()
        shellState.selectedSection = selected
        shellState.searchActive = searchActive
        refreshLayout(initial: true)
        rebuildSections()
        applyLaunchState()
        observations.observe(
            track: { [weak self] in
                guard let self else { return }
                _ = self.session.selectionRevision
                _ = self.session.publicationRevision
                _ = self.session.offlineDataSyncRevision
            },
            apply: { [weak self] in self?.refreshNotifications() }
        )
        observations.observe(
            track: { [weak self] in
                guard let self else { return }
                let player = self.session.selectedPlayer
                self.pendingChromeStateInput = ChromeStateInput(
                    selectionRevision: self.session.selectionRevision, accountId: player?.accountId, displayName: player?.displayName,
                    selectedBandId: self.session.selectedBand?.id, notificationsState: self.session.notificationsCenter.state,
                    unreadBadgeCount: self.session.notificationsCenter.unreadBadgeCount(forAccount: player?.accountId))
            },
            apply: { [weak self] in
                guard let self, self.isViewLoaded, let input = self.pendingChromeStateInput,
                      input != self.lastChromeStateInput else { return }
                self.lastChromeStateInput = input
                self.refreshChrome(animation: .accountTransition)
            }
        )
        observations.observe(
            track: { [weak self] in
                guard let self else { return }
                self.pendingNavigationSessionInput = NavigationSessionInput(accountId: self.session.selectedPlayer?.accountId,
                    bandType: self.session.selectedBand?.bandType, bandTeamKey: self.session.selectedBand?.teamKey)
            },
            apply: { [weak self] in
                guard let self, self.isViewLoaded, let input = self.pendingNavigationSessionInput,
                      input != self.lastNavigationSessionInput else { return }
                self.lastNavigationSessionInput = input
                self.sessionChanged()
            }
        )
        observations.observe(
            track: { [weak self] in
                guard let self else { return }
                let activity = self.session.syncActivity
                self.pendingSyncIndicatorInput = SyncIndicatorInput(
                    indicatorMode: activity.indicatorMode, isBusy: activity.isBusy, indicatorVisible: activity.indicatorVisible,
                    indicatorHidesImmediately: activity.indicatorHidesImmediately, isManualSyncInFlight: activity.isManualSyncInFlight,
                    connectivity: activity.connectivity, headerAccessibilityLabel: activity.headerAccessibilityLabel)
            },
            apply: { [weak self] in
                guard let self, self.isViewLoaded, let input = self.pendingSyncIndicatorInput,
                      input != self.lastSyncIndicatorInput else { return }
                self.lastSyncIndicatorInput = input
                for controller in self.chromeControllers.allObjects {
                    if let indicator = UKRootChrome.syncIndicator(in: controller.navigationItem) {
                        indicator.setMode(input.indicatorMode, animated: input.indicatorMode != .hidden || !input.indicatorHidesImmediately)
                    }
                }
            }
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsChanged), name: UKSettings.didChange, object: nil
        )
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sceneForeground(_:)), name: UIScene.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneBackground(_:)), name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneForeground(_:)), name: UIScene.didActivateNotification, object: nil)
        center.addObserver(self, selector: #selector(windowBecameKey(_:)), name: UIWindow.didBecomeKeyNotification, object: nil)
        session.acquireLiveUpdates(liveToken)
        #if DEBUG
        installDebugDuoWindow()
        layoutParityProbe = UKLayoutParityProbe.install(on: self)
        #endif
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyOpeningSheets()
        Task { await applyWindowRoute() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshBackground()
        backgroundRegistration.viewWillAppear()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateBottomToolsReserve()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        backgroundRegistration.viewDidDisappear()
    }

    deinit {
        let token = liveToken
        let session = launch.session
        Task { @MainActor in session.releaseLiveUpdates(token) }
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func sceneForeground(_ notification: Notification) {
        session.acquireLiveUpdates(liveToken)
        guard let scene = notification.object as? UIWindowScene,
              scene === view.window?.windowScene else { return }
        session.syncActivity.sceneBackgrounded(false)
        publishMenuSections()
        backgroundRegistration.reclaim()
        guard needsNotificationRefreshOnForeground else { return }
        needsNotificationRefreshOnForeground = false
        refreshNotifications()
    }

    @objc private func windowBecameKey(_ notification: Notification) {
        guard let window = viewIfLoaded?.window, notification.object as? UIWindow === window else { return }
        publishMenuSections()
    }

    @objc private func sceneBackground(_ notification: Notification) {
        session.releaseLiveUpdates(liveToken)
        guard let scene = notification.object as? UIWindowScene, scene === view.window?.windowScene else { return }
        session.syncActivity.sceneBackgrounded(true)
        needsNotificationRefreshOnForeground = true
    }

    /// The Debug focus-trace element (`FST_DEBUG_A11Y_FOCUS_TRACE=1`) at the window's top
    /// trailing corner, above every page, so a journey reads the last focus move on any
    /// page or pane (the SwiftUI shell's root overlay did the same).
    private func installFocusTrace() {
        guard let trace = UKFocusTraceView.makeIfEnabled() else { return }
        trace.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(trace)
        NSLayoutConstraint.activate([
            trace.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            trace.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            trace.widthAnchor.constraint(equalToConstant: 1), trace.heightAnchor.constraint(equalToConstant: 1),
        ])
    }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        installHingeInteraction()
        placeFloatingToolsInSelectedStack()
        refreshLayout(initial: false)
        positionFloatingTools()
        #if DEBUG
        layoutParityProbe?.refresh()
        #endif
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        refreshLayout(initial: false)
        if let previousTraitCollection,
           previousTraitCollection.userInterfaceStyle != traitCollection.userInterfaceStyle
            || previousTraitCollection.accessibilityContrast != traitCollection.accessibilityContrast
            || previousTraitCollection.layoutDirection != traitCollection.layoutDirection
            || previousTraitCollection.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            refreshChrome()
        }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.refreshLayout(initial: false) }
    }

    // MARK: Launch

    /// Applies the launch overrides (`FST_DEBUG_TAB/ROUTE`): the selected section and each
    /// section's initial path.
    private func applyLaunchState() {
        guard !didApplyLaunch else { return }
        didApplyLaunch = true
        for (section, routes) in launch.paths {
            stackFor(section)?.setPath(routes, animated: false)
        }
        syncTabSelection()
    }

    /// The sheets and drawer a launch asks to start with, once the window is on screen.
    private func applyOpeningSheets() {
        guard didApplyLaunch, !openingApplied else { return }
        openingApplied = true
        if launch.opensDrawer { openDrawer(animated: false) }
        #if DEBUG
        guard let sheet = launch.sheet else { return }
        switch sheet {
        case .profile:
            presentProfile()
        case .songsFilter:
            Task { [weak self] in await self?.presentDebugSongsSheet(filter: true) }
        case let .songsFilterSubpage(identifier):
            Task { [weak self] in
                await self?.presentDebugSongsSheet(
                    filter: true, subpageIdentifier: identifier
                )
            }
        case .songsSort:
            Task { [weak self] in await self?.presentDebugSongsSheet(filter: false) }
        case .suggestionsFilter:
            Task { [weak self] in await self?.presentDebugSuggestionsFilter() }
        }
        #endif
    }

    #if DEBUG
    @MainActor
    private func presentDebugSongsSheet(
        filter: Bool, subpageIdentifier: String? = nil
    ) async {
        select(.songs)
        let deadline = CACurrentMediaTime() + 45
        while CACurrentMediaTime() < deadline {
            if let songs = frontPage as? UKSongsViewController,
               debugHasPopulatedSongsViewport(in: songs) {
                break
            }
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
        }
        guard let songs = frontPage as? UKSongsViewController else { return }
        guard debugHasPopulatedSongsViewport(in: songs) else { return }
        if filter { songs.presentFilter() } else { songs.presentSort() }
        guard let subpageIdentifier else { return }
        while CACurrentMediaTime() < deadline {
            if let navigation = presentedViewController as? UINavigationController,
               navigation.viewControllers.count == 1,
               let sheet = navigation.topViewController
                as? UKSongsFilterSheetController,
               sheet.ukPerfActivateNavigationRow(
                   identifier: "fst.songs.filter.\(subpageIdentifier)"
               ) {
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
        }
    }

    @MainActor
    private func presentDebugSuggestionsFilter() async {
        openRoute(.suggestions)
        let deadline = CACurrentMediaTime() + 45
        while frontPage is UKSuggestionsViewController == false, CACurrentMediaTime() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
        }
        while let suggestions = frontPage as? UKSuggestionsViewController,
              !suggestions.ukDebugCanPresentFilter,
              CACurrentMediaTime() < deadline {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
        }
        (frontPage as? UKSuggestionsViewController)?.ukDebugPresentFilter()
    }

    private func debugHasPopulatedSongsViewport(in songs: UKSongsViewController) -> Bool {
        var pending = [songs.viewIfLoaded].compactMap { $0 }
        var index = 0
        while index < pending.count, pending.count < 4_096 {
            let candidate = pending[index]
            index += 1
            if let scroll = candidate as? UIScrollView,
               UKObservedScrollPage.songs.hasProof(scroll, in: songs) {
                return true
            }
            pending.append(contentsOf: candidate.subviews)
        }
        return false
    }
    #endif
}

#endif
