#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

/// A profile-family page body with full-width header and footer rows around paired cards.
struct UKProfilePageBody {
    /// Full-width rows above the cards.
    var header: [UIView]
    /// Card groups in reading order.
    var cards: [UIView]
    /// Whether a card fits a proposed column width at the current text size.
    var cardFits: (Int, CGFloat, UITraitCollection) -> Bool = { _, _, _ in true }
    /// Full-width rows after the cards.
    var footer: [UIView] = []
}

// MARK: - Scrolling page

/// The shared body of the lane's scrolling pages (Player profile, Statistics, Band Detail,
/// Bands): a scroll view holding one 20 pt-spaced column of sections inside 16 pt padding
/// (`ScrollView { VStack(spacing: 20) { ... }.padding(16) }`), a full-page state placeholder
/// (loading, empty, error) that replaces it, the Quick Links binding and the page-tools hook.
///
/// A section that depends on its width conforms to ``UKWidthDependent``; the page passes the
/// column width to every section before Auto Layout sizes it and again when width or pose changes.
@MainActor
class UKProfileScrollViewController: UIViewController, UIScrollViewDelegate, UKPageToolsProviding, UKScrollReflowSource {
    /// The screen's context.
    let context: UKContext
    /// The scrolling surface.
    let scrollView = UKScrollView()
    /// The 20 pt-spaced column.
    let column = UKProfileColumnStack()
    /// The page's Quick Links binding, once installed.
    private(set) var quickLinks: UKQuickLinks?
    /// Quick-link anchors by section id, in page order.
    private(set) var quickLinkViews: [(section: QuickLinkSection, view: UIView)] = []
    private var quickLinkViewsByID: [String: UIView] = [:]
    /// Window layout and observation helpers.
    let observations = UKObservationBag()
    private var pageTopScrollEdge: UKScrollEdge?
    private var stateView: UIView?
    private var centreOffset: NSLayoutConstraint?
    private var widthConstraint: NSLayoutConstraint?
    private var cappedConstraint: NSLayoutConstraint?
    /// The retained card grid owned by the profile-family body.
    private(set) weak var profileCardGrid: UKProfileColumnGrid?
    /// Caps the column at this width, centred (``ReadableWidthContainer``), while the window is regular width.
    var readableWidth: CGFloat?
    private var preparedWidth: CGFloat = -1
    private var preparedLayout: DeviceLayout?
    private var bodySections = UKInPlaceStackReconciler<String>()
    private var bodyCards = UKInPlaceStackReconciler<String>()
    private var bodyIDs: [String] = []
    private var bodyCardIDs: [String] = []

    /// Reconciles mounted profile-family sections/cards without replaying entrances.
    @discardableResult
    func reconcileProfileBody(_ body: UKProfilePageBody, headerIDs: [String], cardIDs: [String],
                              footerIDs: [String], motion: InPlaceRefreshMotion) -> UKProfileColumnGrid {
        hideState()
        let ids = headerIDs + ["cards"] + footerIDs
        let views = body.header + [profileCardGrid ?? UKProfileColumnGrid(columns: .readablePair, spacing: UKProfileMetrics.sectionSpacing)] + body.footer
        for (id, view) in zip(ids, views) where bodySections.view(for: id) == nil {
            bodySections.remember(id, view: view)
        }
        bodySections.reconcile(ids, in: column, make: { id in views[ids.firstIndex(of: id)!] },
                               update: { _, _ in }, motion: motion)
        let grid = profileCardGrid ?? (bodySections.view(for: "cards") as! UKProfileColumnGrid)
        if profileCardGrid == nil { profileCardGrid = grid }
        grid.layoutProvider = { [weak self] in self?.layout ?? .standardPhone }
        grid.cellFits = body.cardFits
        for (id, view) in zip(cardIDs, body.cards) where bodyCards.view(for: id) == nil {
            bodyCards.remember(id, view: view)
        }
        bodyCards.reconcile(cardIDs, in: grid.reconcileStack, make: { id in body.cards[cardIDs.firstIndex(of: id)!] },
                            update: { _, _ in }, motion: motion)
        grid.setCells(cardIDs.compactMap { bodyCards.view(for: $0) })
        bodyIDs = ids
        bodyCardIDs = cardIDs
        preparedWidth = -1
        if column.bounds.width > 0 { prepareSections(width: column.bounds.width) }
        view.setNeedsLayout()
        return grid
    }

    /// Whether the currently mounted body uses these stable identities.
    func hasProfileBody(headers: [String], cards: [String], footers: [String]) -> Bool {
        bodyIDs == headers + ["cards"] + footers && bodyCardIDs == cards && profileCardGrid != nil
    }

    /// Drops a structurally different card so its successor can use the same logical ID.
    func forgetProfileCard(_ id: String) { bodyCards.forget(id) }

    /// Resets per-entity body identities when a route changes account.
    func resetProfileBody() {
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        bodySections = UKInPlaceStackReconciler()
        bodyCards = UKInPlaceStackReconciler()
        bodyIDs = []
        bodyCardIDs = []
        profileCardGrid = nil
        setQuickLinks([])
    }

    /// Creates the page.
    ///
    /// - Parameter context: The screen's context.
    init(context: UKContext) {
        self.context = context
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The session.
    var session: FestivalSession { context.session }

    /// The window layout this page adapts to.
    var layout: DeviceLayout { ukShell != nil ? ukLayout : (context.shell?.layout ?? ukLayout) }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        scrollView.delegate = self
        scrollView.ukScrollsOnlyWhenOverflowing()
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .automatic
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        setContentScrollView(scrollView, for: .top)
        pageTopScrollEdge = UKScrollEdge(scrollView: scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        column.onLayout = { [weak self] in self?.columnDidLayout() }
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = UKProfileMetrics.sectionSpacing
        column.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(column)
        let content = scrollView.contentLayoutGuide
        let frame = scrollView.frameLayoutGuide
        let pad = UKProfileMetrics.pagePadding
        let centre = column.centerXAnchor.constraint(equalTo: frame.centerXAnchor)
        let width = column.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -2 * pad)
        let capped = column.widthAnchor.constraint(equalToConstant: 680)
        centreOffset = centre
        widthConstraint = width
        cappedConstraint = capped
        NSLayoutConstraint.activate([
            centre, width,
            column.topAnchor.constraint(equalTo: content.topAnchor, constant: pad),
            column.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -BottomChromeSpacing.pageEndGap),
        ])
        observations.observe { [weak self] in
            guard let self else { return }
            _ = context.shell?.layout
            view.setNeedsLayout()
        }
        ukRegisterScrollReflow(scrollView, source: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        quickLinks?.didAppear()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        quickLinks?.willDisappear()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateMargins()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateMargins()
        columnDidLayout()
        quickLinks?.invalidateSectionFrames()
        scrollView.ukScrollReflowLayoutDidFinish()
    }

    private func columnDidLayout() {
        let columnWidth = column.bounds.width
        if columnWidth > 0, abs(columnWidth - preparedWidth) > 0.5 || preparedLayout != layout {
            prepareSections(width: columnWidth)
        }
    }

    /// Horizontal safe-area insets (a Duo hinge cut-out, landscape notch) keep the column clear.
    private func updateMargins() {
        let insets = view.safeAreaInsets
        let pad = UKProfileMetrics.pagePadding
        let centredOffset = (insets.left - insets.right) / 2
        centreOffset?.constant = centredOffset
        widthConstraint?.constant = -(2 * pad + insets.left + insets.right)
        let available = view.bounds.width - (2 * pad + insets.left + insets.right)
        let contentFrame = CGRect(
            x: pad + insets.left, y: view.bounds.minY,
            width: max(0, available), height: view.bounds.height
        )
        let reserve = UKHinge.trailingReserve(in: view, layout: layout, contentFrame: contentFrame)
        if let cap = layout.widthClass == .regular ? readableWidth : nil,
           cap < available || reserve > 0 {
            let clearance = reserve > 0 ? HingeColumns.titleClearance : 0
            let cappedWidth = min(cap, max(0, available - reserve - clearance))
            let rtl = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
            let centre = reserve > 0
                ? (rtl ? contentFrame.maxX - cappedWidth / 2 : contentFrame.minX + cappedWidth / 2)
                : contentFrame.midX
            cappedConstraint?.constant = cappedWidth
            centreOffset?.constant = centre - view.bounds.midX
            widthConstraint?.isActive = false
            cappedConstraint?.isActive = true
        } else {
            cappedConstraint?.isActive = false
            widthConstraint?.isActive = true
        }
    }

    private func prepareSections(width: CGFloat) {
        preparedWidth = width
        preparedLayout = layout
        column.arrangedSubviews.forEach { $0.ukPrepare(width: width) }
    }

    // MARK: Sections

    /// Replaces the page's sections and shows the scrolling column.
    ///
    /// - Parameters:
    ///   - sections: The sections, top to bottom.
    ///   - fadeIn: Stagger the sections in (new content as it loads); false updates silently.
    ///   - staggeredSections: The entrance order when a section contains individually animated views.
    func setSections(_ sections: [UIView], fadeIn: Bool, staggeredSections: [UIView]? = nil) {
        hideState()
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        sections.forEach(column.addArrangedSubview)
        preparedWidth = -1
        let width = column.bounds.width
        if width > 0 { prepareSections(width: width) }
        view.setNeedsLayout()
        if fadeIn {
            for (index, section) in (staggeredSections ?? sections).enumerated() { UKFadeIn.fadeIn(section, staggerIndex: index) }
        }
    }

    /// Lays out a profile-family page and returns its paired card grid.
    ///
    /// - Parameters:
    ///   - body: Header, paired cards and footer in reading order.
    ///   - fadeIn: Whether new content staggers in.
    /// - Returns: The card grid; invalidate it when a fitted card's content changes.
    @discardableResult
    func setProfileBody(_ body: UKProfilePageBody, fadeIn: Bool) -> UKProfileColumnGrid {
        let grid = UKProfileColumnGrid(columns: .readablePair, spacing: UKProfileMetrics.sectionSpacing)
        grid.layoutProvider = { [weak self] in self?.layout ?? .standardPhone }
        grid.cellFits = body.cardFits
        grid.setCells(body.cards)
        profileCardGrid = grid
        let staggered = (layout.widthClass == .regular ? body.header + [grid] : body.header + body.cards) + body.footer
        setSections(body.header + [grid] + body.footer, fadeIn: fadeIn, staggeredSections: staggered)
        return grid
    }

    /// Replaces the scrolling column with a full-page state (loading, empty, error).
    ///
    /// - Parameter state: The placeholder, filling the page's visible safe area.
    func showState(_ state: UIView) {
        stateView?.removeFromSuperview()
        scrollView.isHidden = true
        state.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(state)
        let region = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            state.leadingAnchor.constraint(equalTo: region.leadingAnchor),
            state.trailingAnchor.constraint(equalTo: region.trailingAnchor),
            state.topAnchor.constraint(equalTo: region.topAnchor),
            state.bottomAnchor.constraint(equalTo: region.bottomAnchor),
        ])
        stateView = state
    }

    /// Removes the state placeholder and shows the column.
    func hideState() {
        stateView?.removeFromSuperview()
        stateView = nil
        scrollView.isHidden = false
    }

    /// The hinge (window coordinates) a full-page state centres itself away from.
    var hingeProvider: () -> CGRect? { { [weak self] in self?.layout.splitHinge } }

    // MARK: Quick Links

    /// Installs the Quick Links binding once.
    ///
    /// - Parameter title: Menu title (`Quick Links`).
    func installQuickLinks(title: String = "Quick Links") {
        guard quickLinks == nil else { return }
        let links = UKQuickLinks(controller: QuickLinksController(), title: title)
        links.attach(
            to: scrollView,
            rect: { [weak self] id in
                guard let view = self?.quickLinkViewsByID[id], view.window != nil,
                      let scroll = self?.scrollView else { return nil }
                return view.convert(view.bounds, to: scroll)
            },
            element: { [weak self] id in self?.quickLinkViewsByID[id] }
        )
        links.onToolChange = { [weak self] in self?.pageToolsChanged() }
        quickLinks = links
    }

    /// Replaces the page's Quick Link anchors (call after the sections are built).
    ///
    /// - Parameter anchors: Sections with the view each one scrolls to, in page order.
    func setQuickLinks(_ anchors: [(QuickLinkSection, UIView)]) {
        quickLinkViews = anchors.map { (section: $0.0, view: $0.1) }
        var byID: [String: UIView] = [:]
        byID.reserveCapacity(anchors.count)
        for (section, view) in anchors { byID[section.id] = view }
        quickLinkViewsByID = byID
        quickLinks?.discover(anchors.map(\.0))
        // A section added just now has no frame yet, and nothing re-measures until the next scroll.
        if view.window != nil { scrollView.layoutIfNeeded() }
        quickLinks?.invalidateSectionFrames()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        quickLinks?.scrollViewDidScroll()
    }

    // MARK: Scroll reflow

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        let sections = column.arrangedSubviews.enumerated().flatMap { offset, view -> [(String, UIView)] in
            if view === profileCardGrid, let grid = profileCardGrid {
                return grid.cellViews.enumerated().map {
                    ($0.element.accessibilityIdentifier ?? "profile-card:\($0.offset)", $0.element)
                }
            }
            return [(view.accessibilityIdentifier ?? "profile-section:\(offset)", view)]
        }
        return UKScrollReflowStack.position(
            in: scrollView,
            sections: sections
        )
    }

    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        UKScrollReflowStack.frame(for: anchor, in: scrollView)
    }

    // MARK: Page tools

    var ukChromeRevealGate: UKChromeRevealGate? { nil }
    var ukPageTools: [UKPageTool] { quickLinks?.tool.map { [$0] } ?? [] }

    /// Whether the shell installs this page's bar and combines its tools with the account group.
    var usesShellBarItems: Bool { false }

    /// Extra bar items before the page tools (the identity button), leading to trailing.
    var ukPinnedBarItems: [UIBarButtonItem] { [] }

    /// Tells the shell the page's tools changed and re-places the bar items.
    func pageToolsChanged() {
        if !usesShellBarItems {
            let floats = ukPageToolsFloat
            var items = ukPinnedBarItems
            if !floats { items += ukPageTools.sorted { $0.order < $1.order }.map(\.item) }
            navigationItem.rightBarButtonItems = items.reversed()
        }
        ukPageToolsDidChange()
    }
}

/// The page's column: reports each layout so sections learn width changes at once.
final class UKProfileColumnStack: UIStackView {
    /// Called after every layout pass.
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

#if DEBUG
extension UKProfileScrollViewController: UKLayoutParityReporting {
    /// Reports the profile-family body's actual readable-pair plan and measured full-width elements.
    var ukLayoutParityReport: UKLayoutParityReport {
        UKLayoutParityPageReport.make(
            for: self,
            activeColumns: profileCardGrid?.ukLayoutParityColumnCount ?? 1
        )
    }
}
#endif
#endif
