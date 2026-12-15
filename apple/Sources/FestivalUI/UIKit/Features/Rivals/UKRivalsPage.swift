#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Rivals page base

/// What every Rivals, Compete and Suggestions page shares: a transparent page over the
/// shared artwork background, a vertical column in a scroll view, full-page states
/// (spinner, status, empty) swapped in place of it, the "no player selected" state, Quick
/// Links over the column's sections, the pinned bar title for pages that lead with an
/// in-list title, and a rebuild when the selected account changes (the SwiftUI pages key
/// their state by account).
///
/// Subclasses build their content in ``build()`` and call ``reloadPage()`` to start over.
class UKRivalsPageViewController:
    UIViewController, UKPageToolsProviding, UIScrollViewDelegate, UKScrollReflowSource {
    /// The context the page was created in.
    let context: UKContext
    /// The page's scroll view; hidden while a full-page state shows.
    let scrollView: UIScrollView
    /// The page's vertical content column.
    let column = UIStackView()
    /// Observations that end with the page.
    let observations = UKObservationBag()
    /// Quick Links over the column's sections, once ``makeQuickLinks(title:)`` ran.
    private(set) var quickLinks: UKQuickLinks?
    /// Tasks that end with the page's current content (cancelled on a rebuild).
    var tasks: [Task<Void, Never>] = []

    private var stateView: UIView?
    private weak var stateScrollView: UIScrollView?
    private var shownAccountId: String??
    private var accountChromeInstalled = false
    private var quickLinkEntries: [(section: QuickLinkSection, view: UIView)] = []
    private var pinnedTitle: UKInstrumentPageTitleView?
    private var inListTitle: UIView?
    private var titleHidden = false
    private var hasInListTitle = false
    private var scrollReflowAnchors: [(String, UIView)] = []
    /// Set when the column was rebuilt: the next layout scrolls to the top under the bars.
    var needsInitialOffset = true
    private var shownSignature: AnyHashable?
    private nonisolated(unsafe) var settingsObserver: NSObjectProtocol?
    private weak var registeredContentScrollView: UIScrollView?
    private var pageTopScrollEdge: UKScrollEdge?
    private var pairedCardGrids: [UKProfileColumnGrid] = []

    /// The session the page reads.
    var session: FestivalSession { context.session }

    /// Creates the page.
    ///
    /// - Parameter context: The context it was created in.
    init(context: UKContext) {
        self.context = context
        self.scrollView = UKScrollView()
        super.init(nibName: nil, bundle: nil)
    }

    init(context: UKContext, scrollView: UIScrollView) {
        self.context = context
        self.scrollView = scrollView
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        tasks.forEach { $0.cancel() }
        settingsObserver.map(NotificationCenter.default.removeObserver)
    }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        scrollView.backgroundColor = .clear
        scrollView.ukScrollsOnlyWhenOverflowing()
        scrollView.accessibilityIdentifier = "fst.rivals.page.scroll"
        scrollView.delegate = self
        scrollView.contentInsetAdjustmentBehavior = .automatic
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        placeScrollView(in: view)
        if !(scrollView is UICollectionView) {
            column.axis = .vertical
            column.spacing = columnSpacing
            column.translatesAutoresizingMaskIntoConstraints = false
            scrollView.addSubview(column)
            let content = scrollView.contentLayoutGuide
            NSLayoutConstraint.activate([
                column.leadingAnchor.constraint(equalTo: content.leadingAnchor), column.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                column.topAnchor.constraint(equalTo: content.topAnchor, constant: columnInsets.top),
                column.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -columnInsets.bottom),
                column.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            ])
        }
        observations.observe { [weak self] in
            guard let self else { return }
            let id = self.session.selectedPlayer?.accountId
            if let shown = self.shownAccountId, shown != id {
                self.shownAccountId = .some(id)
                DispatchQueue.main.async { [weak self] in self?.reloadPage() }
            } else if self.shownAccountId == nil {
                self.shownAccountId = .some(id)
            }
        }
        settingsObserver = NotificationCenter.default.addObserver(forName: UKSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.shownSignature != self.settingsSignature else { return }
                self.reloadPage()
            }
        }
        reloadPage()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        quickLinks?.didAppear()
        refreshSheetTools()
        // A pushed page shows the bell and profile (`.pageTrailingItems()`); a section root
        // gets them from the shell.
        if ukRoute != nil, context.surface == .page, !accountChromeInstalled {
            accountChromeInstalled = true
            ukInstallAccountItems()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        quickLinks?.willDisappear()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        refreshContentScrollView()
        if needsInitialOffset, let registeredContentScrollView,
           !registeredContentScrollView.ukScrollReflowIsActive,
           UKPageScrollViewport.placeAtInitialTop(registeredContentScrollView) {
            needsInitialOffset = false
        }
        quickLinks?.scrollViewDidScroll()
        updateTitleHidden()
        updatePairedCardGrids()
        registeredContentScrollView?.ukScrollReflowLayoutDidFinish()
    }

    // MARK: Subclass hooks

    /// Spacing between the column's arranged subviews.
    var columnSpacing: CGFloat { 20 }
    /// Padding above and below the column.
    var columnInsets: (top: CGFloat, bottom: CGFloat) { (8, 24) }

    /// The safe width the page assigns its scroll view, including the first
    /// layout of a resized pane before its nested content column has refitted.
    var pageColumnWidth: CGFloat { view.safeAreaLayoutGuide.layoutFrame.width }

    /// Places individually materialized cards in one or two hinge-aware columns.
    ///
    /// - Parameters:
    ///   - cells: Cards in reading order.
    ///   - rowSpacing: Vertical gap between rows.
    /// - Returns: The shared grid, ready to be inserted as a full-width page section.
    func pairedCardGrid(_ cells: [UIView], rowSpacing: CGFloat = 12) -> UKProfileColumnGrid {
        let grid = UKProfileColumnGrid(
            columns: .fixed(pairedCardColumns), spacing: WideColumns.spacing,
            rowSpacing: rowSpacing
        )
        grid.layoutProvider = { [weak self] in self?.ukLayout ?? .standardPhone }
        grid.setCells(cells)
        pairedCardGrids.append(grid)
        return grid
    }

    /// The count for paired card sections; split panes and accessibility text always stack.
    private var pairedCardColumns: Int {
        guard !ukIsNarrowedBySplit,
              !traitCollection.preferredContentSizeCategory.isAccessibilityCategory else { return 1 }
        return WideColumns.count(layout: ukLayout, width: pageColumnWidth)
    }

    /// Replans each retained paired grid after a width, pose or Dynamic Type change.
    private func updatePairedCardGrids() {
        let columns = pairedCardColumns
        for grid in pairedCardGrids {
            if grid.columns != .fixed(columns) { grid.columns = .fixed(columns) }
            if grid.bounds.width > 0 { grid.prepare(width: grid.bounds.width) }
        }
    }

    /// Rebuilds the page's content for the current state. Called on load and after an
    /// account change; the base has already cancelled ``tasks`` and emptied the column.
    func build() {}

    /// What the page's content depends on in Settings; a change rebuilds the page.
    var settingsSignature: AnyHashable { 0 }

    /// Whether the page's tools stay in the navigation bar instead of floating (``UKPageToolsProviding``).
    var ukToolsStayInBar: Bool { false }
    /// The first-content gate, overridden by data-backed Rivals pages.
    var ukChromeRevealGate: UKChromeRevealGate? { nil }

    /// Extra tools besides Quick Links, in any order.
    var pageTools: [UKPageTool] { [] }

    // MARK: Page tools

    /// Inside a sheet there is no shell to place the page's tools (the SwiftUI sheet shows
    /// them in its navigation bar, where no tool floats), so they go in the bar's trailing items.
    func refreshSheetTools() {
        guard context.surface == .sheet else { return }
        let tools = ukChromeRevealGate?.isRevealed == false ? [] : ukPageTools
        navigationItem.rightBarButtonItems = tools.sorted { $0.order < $1.order }.map(\.item).reversed()
    }

    var ukPageTools: [UKPageTool] { pageTools + (quickLinks?.tool.map { [$0] } ?? []) }

    // MARK: Rebuild

    /// Cancels the page's work, empties the column and builds again.
    func reloadPage() {
        tasks.forEach { $0.cancel() }
        tasks = []
        shownSignature = settingsSignature
        needsInitialOffset = true
        registeredContentScrollView?.ukScrollReflowIntentDidChange()
        clearScrollReflowAnchors()
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        quickLinkEntries = []
        quickLinks?.discover([])
        pairedCardGrids = []
        hasInListTitle = false
        inListTitle = nil
        titleHidden = false
        updatePinnedTitle()
        showScroll()
        build()
    }

    /// Runs `work` for the page's current content; a rebuild cancels it.
    ///
    /// - Parameter work: The async work.
    final func runTask(_ work: @escaping @MainActor () async -> Void) {
        tasks.append(Task { @MainActor in await work() })
    }

    // MARK: Full-page states

    /// Mounts the column below the bars vertically but clear of the horizontal safe area,
    /// including the Duo rail. The Compete load gate uses the same placement.
    ///
    /// - Parameter container: The page or its load gate's content view.
    final func placeScrollView(in container: UIView) {
        container.insertSubview(scrollView, at: 0)
        pinPageViewport(scrollView, in: container)
    }

    /// Keeps interactive content beside the system rail without cutting off vertical scroll edges.
    ///
    /// - Parameters:
    ///   - viewport: The scrolling result or its replacement state.
    ///   - container: The page or reload gate whose safe area follows the system bars.
    final func pinPageViewport(_ viewport: UIView, in container: UIView) {
        viewport.translatesAutoresizingMaskIntoConstraints = false
        let guide = container.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            viewport.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            viewport.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            viewport.topAnchor.constraint(equalTo: container.topAnchor),
            viewport.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    /// Shows a state view over the whole page in place of the column.
    ///
    /// - Parameter state: The spinner, status or empty state.
    func showFill(_ state: UIView, edgeToEdge: Bool = false) {
        stateScrollView = nil
        stateView?.removeFromSuperview()
        scrollView.isHidden = true
        if scrollView.superview !== view {
            // A gate that held the scroll view is going away with its state.
            placeScrollView(in: view)
        }
        state.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(state)
        if edgeToEdge {
            state.ukPin(to: view)
            stateView = state
            hasInListTitle = false
            updatePinnedTitle()
            return
        }
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            state.leadingAnchor.constraint(equalTo: guide.leadingAnchor), state.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            state.topAnchor.constraint(equalTo: guide.topAnchor), state.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
        ])
        stateView = state
        hasInListTitle = false
        updatePinnedTitle()
    }

    /// Shows the column again.
    func showScroll() {
        stateScrollView = nil
        if scrollView.superview !== view {
            placeScrollView(in: view)
        }
        stateView?.removeFromSuperview()
        stateView = nil
        scrollView.isHidden = false
    }

    /// The centred spinner state.
    ///
    /// - Parameter label: Spoken label.
    func showLoading(_ label: String) {
        let loading = UKLoadingView(accessibilityLabel: label, placement: .fill)
        loading.hingeProvider = { [weak self] in self?.ukLayout.splitHinge }
        showFill(loading)
    }

    /// The full-page service status with Retry.
    ///
    /// - Parameters:
    ///   - issue: The failure.
    ///   - title: Heading when the issue has none.
    ///   - scope: Backoff scope.
    ///   - retry: Called by Retry and when the countdown ends.
    func showStatus(_ issue: ServiceIssue, title: String, scope: String? = nil, retry: @escaping () -> Void) {
        showFill(UKServiceStatusView(issue, title: title, scope: scope, retry: retry))
    }

    /// A centred empty state.
    ///
    /// - Parameters:
    ///   - title: Title Case title.
    ///   - systemImage: Symbol.
    ///   - subtitle: Supporting line.
    ///   - identifier: Accessibility identifier.
    ///   - actions: Buttons under the text.
    func showEmpty(_ title: String, systemImage: String, subtitle: String, identifier: String? = nil, actions: [UIView] = []) {
        let empty = UKEmptyStateView(title, systemImage: systemImage, subtitle: subtitle, identifier: identifier, actions: actions)
        empty.hingeProvider = { [weak self] in self?.ukLayout.splitHinge }
        showFill(empty)
    }

    /// The "No Player Selected" state every player-only Rivals and Compete page shows.
    func showChooseProfile() {
        showEmpty(
            "No Player Selected", systemImage: "person.crop.circle.badge.questionmark",
            subtitle: "Choose a profile to see your rivals.", identifier: "fst.rivals.chooseProfile",
            actions: [UKProminentButton(title: "Choose Profile") { [weak self] in self?.context.navigator?.presentProfile() }]
        )
    }

    // MARK: Column

    /// Adds a view to the column.
    ///
    /// - Parameters:
    ///   - view: The view.
    ///   - fadeIndex: Its place in the entrance stagger; nil shows it at once.
    func add(_ view: UIView, fadeIndex: Int? = nil) {
        column.addArrangedSubview(view)
        if let fadeIndex { UKFadeIn.fadeIn(view, staggerIndex: fadeIndex) }
    }

    /// Registers a retained semantic card/section as a possible reader anchor.
    ///
    /// - Parameters:
    ///   - identifier: Stable accessibility identity, not an index path.
    ///   - view: The retained content object in this page's stack.
    func registerScrollReflowAnchor(_ identifier: String, view: UIView) {
        scrollReflowAnchors.removeAll { $0.0 == identifier || $0.1 === view }
        scrollReflowAnchors.append((identifier, view))
    }

    /// Clears owned semantic candidates before a real content rebuild.
    func clearScrollReflowAnchors() {
        scrollReflowAnchors.removeAll()
    }

    // MARK: Quick Links

    /// Creates the Quick Links binding over the scroll view and the registered sections.
    ///
    /// - Parameters:
    ///   - title: Menu and rotor title.
    ///   - activationOffset: Distance below the visible top where a section lands.
    func makeQuickLinks(
        title: String = "Quick Links",
        activationOffset: Double = QuickLinks.defaultActivationOffset
    ) {
        guard quickLinks == nil else { return }
        let links = UKQuickLinks(
            controller: QuickLinksController(),
            title: title,
            activationOffset: activationOffset
        )
        links.onToolChange = { [weak self] in
            self?.ukPageToolsDidChange()
            self?.refreshSheetTools()
        }
        links.attach(
            to: scrollView,
            rect: { [weak self] id in
                guard let self,
                      let entry = self.quickLinkEntries.first(where: { $0.section.id == id })
                else { return nil }
                return self.quickLinkFrame(for: entry.section, view: entry.view)
            },
            element: { [weak self] id in self?.quickLinkEntries.first(where: { $0.section.id == id })?.view }
        )
        quickLinks = links
        ukPageToolsDidChange()
    }

    /// Returns a registered section's frame in scroll-content coordinates.
    ///
    /// Collection pages override this to resolve retained, offscreen sections through
    /// layout attributes instead of requiring a mounted view.
    ///
    /// - Parameters:
    ///   - section: Quick Link metadata for the target.
    ///   - view: The retained section container.
    /// - Returns: The target frame, or nil until its layout is available.
    func quickLinkFrame(for section: QuickLinkSection, view: UIView) -> CGRect? {
        guard view.window != nil else { return nil }
        return scrollView.convert(view.bounds, from: view)
    }

    /// Registers (or replaces) a section for the Quick Links menu.
    ///
    /// - Parameters:
    ///   - section: The menu entry.
    ///   - view: The section's view in the column.
    func registerQuickLink(_ section: QuickLinkSection, view: UIView) {
        quickLinkEntries.removeAll { $0.section.id == section.id }
        quickLinkEntries.append((section, view))
        view.isAccessibilityElement = false
        publishQuickLinks()
    }

    /// Forgets every registered section (the page is rebuilding them).
    func clearQuickLinks() {
        quickLinkEntries = []
        quickLinks?.discover([])
    }

    private func publishQuickLinks() {
        guard let quickLinks else { return }
        let ordered = scrollView is UICollectionView
            ? quickLinkEntries
            : quickLinkEntries.sorted { precedes(order(of: $0.view), order(of: $1.view)) }
        quickLinks.discover(ordered.map(\.section))
    }

    /// Declares the result's scroll owner at mount, before a load gate reveals its pixels.
    /// Pass nil when an empty or error state replaces that result.
    final func setStateScrollView(_ scrollView: UIScrollView?) {
        guard scrollView !== stateScrollView else { return }
        stateScrollView = scrollView
        refreshContentScrollView()
    }

    /// Keep the system bar, edge style and fold anchors attached to the same scroll view.
    private func refreshContentScrollView() {
        let active: UIScrollView?
        if let stateScrollView {
            active = stateScrollView
        } else if !scrollView.isHidden, !scrollView.bounds.isEmpty {
            active = scrollView
        } else if let stateView {
            active = UKPageScrollViewport.scrollingDescendant(in: stateView)
        } else {
            active = nil
        }
        guard active !== registeredContentScrollView || (active == nil && pageTopScrollEdge != nil) else { return }
        registeredContentScrollView = active
        needsInitialOffset = true
        pageTopScrollEdge = nil
        setContentScrollView(active)
        ukRegisterScrollReflow(active, source: self)
        if let active {
            pageTopScrollEdge = UKScrollEdge(scrollView: active)
        }
        ukPageScrollViewDidChange()
    }

    /// The view's place in the column as a path of indexes, so nested stacks sort in page order.
    private func order(of view: UIView) -> [Int] {
        var path: [Int] = []
        var current: UIView? = view
        while let candidate = current, candidate !== column, let parent = candidate.superview {
            let siblings = (parent as? UIStackView)?.arrangedSubviews ?? parent.subviews
            path.append(siblings.firstIndex(of: candidate) ?? Int.max)
            current = parent
        }
        return path.reversed()
    }

    private func precedes(_ lhs: [Int], _ rhs: [Int]) -> Bool {
        for (a, b) in zip(lhs, rhs) where a != b { return a < b }
        return lhs.count < rhs.count
    }

    // MARK: Scroll reflow

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        let sections: [(String, UIView)] = if !scrollReflowAnchors.isEmpty {
            scrollReflowAnchors
        } else if quickLinkEntries.isEmpty {
            column.arrangedSubviews.enumerated().map {
                ($0.element.accessibilityIdentifier ?? "rivals-section:\($0.offset)", $0.element)
            }
        } else {
            quickLinkEntries.map { ($0.section.id, $0.view) }
        }
        return UKScrollReflowStack.position(in: scrollView, sections: sections)
    }

    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        UKScrollReflowStack.frame(for: anchor, in: scrollView)
    }

    // MARK: Pinned title

    /// Leads the page with an in-list title that pins to the bar once it scrolls away
    /// (`InstrumentPageTitle` + `InstrumentPageTitleToolbarItem`).
    ///
    /// - Parameters:
    ///   - instrument: The leading icon.
    ///   - title: Title text.
    ///   - subtitle: Supporting line.
    ///   - subtitleInstrument: Icon before the subtitle.
    ///   - identifier: Header identifier.
    ///   - pinnedIdentifier: Pinned bar title identifier.
    /// - Returns: The in-list title to add to the column.
    func makeHeroTitle(
        instrument: Instrument?, title: String, subtitle: String? = nil, subtitleInstrument: Instrument? = nil,
        identifier: String, pinnedIdentifier: String
    ) -> UIView {
        let hero = UKInstrumentPageTitleView(
            instrument: instrument, title: title, subtitle: subtitle, subtitleInstrument: subtitleInstrument,
            style: .header, identifier: identifier
        )
        pinnedTitle = UKInstrumentPageTitleView(
            instrument: instrument, title: title, subtitle: subtitle, subtitleInstrument: subtitleInstrument,
            style: .pinned, identifier: pinnedIdentifier
        )
        inListTitle = hero
        hasInListTitle = true
        titleHidden = false
        updatePinnedTitle()
        return hero.ukPadded()
    }

    /// Sets the pinned title's identity for a state without an in-list title (always shown).
    ///
    /// - Parameters:
    ///   - instrument: Leading icon.
    ///   - title: Title text.
    ///   - subtitle: Supporting line.
    ///   - subtitleInstrument: Icon before the subtitle.
    ///   - pinnedIdentifier: Identifier.
    func setPinnedTitle(
        instrument: Instrument?, title: String, subtitle: String? = nil, subtitleInstrument: Instrument? = nil,
        pinnedIdentifier: String
    ) {
        pinnedTitle = UKInstrumentPageTitleView(
            instrument: instrument, title: title, subtitle: subtitle, subtitleInstrument: subtitleInstrument,
            style: .pinned, identifier: pinnedIdentifier
        )
        updatePinnedTitle()
    }

    private func updateTitleHidden() {
        guard hasInListTitle, let inListTitle, inListTitle.window != nil else { return }
        let frame = inListTitle.convert(inListTitle.bounds, to: view)
        let hidden = SongDetailPinnedTitlePolicy.isHeroHidden(titleMaxY: frame.maxY - view.safeAreaInsets.top)
        guard hidden != titleHidden else { return }
        titleHidden = hidden
        updatePinnedTitle()
    }

    private func updatePinnedTitle() {
        guard let pinnedTitle, InstrumentPageTitleToolbarItem.pinsTitle(in: ukLayout.sectionChrome) else {
            navigationItem.titleView = nil
            return
        }
        let shown = !hasInListTitle || titleHidden
        let target: UIView
        if shown {
            target = pinnedTitle
        } else {
            // Holds the slot so the bar does not fall back to the navigation title above the
            // in-list title (issue #93).
            let placeholder = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            placeholder.isAccessibilityElement = false
            target = placeholder
        }
        guard navigationItem.titleView !== target else { return }
        if UKAccessibility.reduceMotion || !isViewLoaded || view.window == nil {
            navigationItem.titleView = target
        } else {
            UIView.transition(with: navigationController?.navigationBar ?? view, duration: 0.2, options: .transitionCrossDissolve) {
                self.navigationItem.titleView = target
            }
        }
    }

    // MARK: Scrolling

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        quickLinks?.scrollViewDidScroll()
        updateTitleHidden()
    }
}

// MARK: - Page tool helper

extension UKRivalsPageViewController {
    /// A tool-bar button with a symbol, title and identifier.
    ///
    /// - Parameters:
    ///   - title: Spoken name.
    ///   - symbol: SF Symbol.
    ///   - identifier: Accessibility identifier.
    ///   - order: Position in the tool row.
    ///   - action: Called when pressed.
    /// - Returns: The tool.
    static func tool(title: String, symbol: String, identifier: String, order: Int = PageToolOrder.primary, action: @escaping () -> Void) -> UKPageTool {
        let item = UIBarButtonItem(title: title, image: UIImage(systemName: symbol), primaryAction: UIAction { _ in action() })
        item.accessibilityLabel = title
        item.accessibilityIdentifier = identifier
        item.tintColor = BrandUIColors.textPrimary
        return UKPageTool(order: order, item: item)
    }
}
#endif
