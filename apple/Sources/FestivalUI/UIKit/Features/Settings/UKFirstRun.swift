#if os(iOS)
import FestivalCore
import FestivalDesign
@preconcurrency import ObjectiveC
import UIKit

// MARK: - Carousel

/// The swipe-following UIKit first-run pager. A three-page mounting window keeps
/// the active page and its neighbours drawn while the chrome remains fixed.
@MainActor
final class UKFirstRunCarouselViewController: UIViewController {
    private let page: FirstRunPageKey
    private let slides: [FirstRunSlide]
    private let session: FestivalSession
    private let scoreHistoryEntries: [ScoreHistoryEntry]
    private let layoutOverride: (() -> DeviceLayout)?
    private let onFinish: () -> Void
    private let body = UIView()
    private let dots: UKFirstRunDots
    private let backButton: UKPagerArrowButton
    private let nextButton: UKPagerArrowButton
    private var backLeadingConstraint: NSLayoutConstraint?
    private var backTopConstraint: NSLayoutConstraint?
    private var nextLeadingConstraint: NSLayoutConstraint?
    private var nextTopConstraint: NSLayoutConstraint?
    private let metricsTable: FirstRunDemoMetricsTable
    private(set) var pager = UKFirstRunPagerScrollView()
    private var hosts: [UIView] = []
    private(set) var mounted: [Int: UKFirstRunSlideView] = [:]
    private var previewControllers: [Int: UIViewController] = [:]
    private(set) var state: FirstRunPagerState
    private var displayedIndex = 0
    private var announcesPageScroll = false
    private var activeSlide: UKFirstRunSlideView? { mounted[state.index] }
    private var accessibilityObserver: UKAccessibilityObserver?
    private var lastLayout = ""
    private var closeItem: UIBarButtonItem?
    private var installedChrome: (vertical: Bool, close: ObjectIdentifier?)?
    private enum EdgeButtonPresentation { case shown, hiding, hidden, showing }
    private var backPresentation: EdgeButtonPresentation = .hidden
    private var backGeneration = 0
    private var forwardPresentation: EdgeButtonPresentation = .shown
    private var forwardGeneration = 0
    private(set) var viewing: FirstRunViewing
    private(set) var appliedPlan: FirstRunModalLayout?

    /// Pages shown so far.
    var viewedSlides: [FirstRunSlide] { viewing.seenSlides(slides) }

    /// Creates the carousel.
    init(
        page: FirstRunPageKey, slides: [FirstRunSlide], session: FestivalSession,
        layout: (() -> DeviceLayout)? = nil, onFinish: @escaping () -> Void
    ) {
        self.page = page
        self.slides = slides
        self.session = session
        layoutOverride = layout
        let calendar = Calendar.current
        let anchor = FirstRunDemoPool.scoreHistoryDemoAnchor(calendar: calendar)
        scoreHistoryEntries = FirstRunDemoPool.scoreHistoryDemo(now: anchor, calendar: calendar)
        self.onFinish = onFinish
        state = FirstRunPagerState(count: slides.count)
        viewing = FirstRunViewing(slides: slides)
        dots = UKFirstRunDots(count: slides.count)
        backButton = UKPagerArrowButton(
            symbol: "chevron.backward", label: "Previous",
            identifier: "fst.first-run.back", framed: true
        )
        nextButton = UKPagerArrowButton(
            symbol: "chevron.forward", label: "Next",
            identifier: "fst.first-run.next", framed: true
        )
        metricsTable = FirstRunDemoMetricsTable(
            page: page, slides: slides, session: session,
            scoreHistoryEntries: scoreHistoryEntries
        )
        super.init(nibName: nil, bundle: nil)
        title = page.guideTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        navigationItem.largeTitleDisplayMode = .never
        dots.translatesAutoresizingMaskIntoConstraints = true
        body.accessibilityIdentifier = "fst.first-run.body"
        body.insertSubview(pager, at: 0)
        pager.delegate = self
        for index in slides.indices {
            let host = UIView()
            host.accessibilityIdentifier = "fst.first-run.page.\(index)"
            pager.addSubview(host)
            hosts.append(host)
        }
        pager.alwaysBounceHorizontal = slides.count > 1
        pager.claimsPan = { [weak self] point in
            self?.activeSlideClaimsPan(at: point) ?? false
        }
        pager.restingOffset = { [weak self] in self?.restingOffset }
        pager.onAccessibilityScroll = { [weak self] in
            self?.accessibilityPage($0) ?? false
        }
        body.addSubview(backButton)
        body.addSubview(dots)
        body.addSubview(nextButton)
        let backLeading = backButton.leadingAnchor.constraint(equalTo: body.leadingAnchor)
        let backTop = backButton.topAnchor.constraint(equalTo: body.topAnchor)
        let nextLeading = nextButton.leadingAnchor.constraint(equalTo: body.leadingAnchor)
        let nextTop = nextButton.topAnchor.constraint(equalTo: body.topAnchor)
        NSLayoutConstraint.activate([backLeading, backTop, nextLeading, nextTop])
        backLeadingConstraint = backLeading
        backTopConstraint = backTop
        nextLeadingConstraint = nextLeading
        nextTopConstraint = nextTop
        view.addSubview(body)
        dots.isHidden = slides.count <= 1
        dots.onSelect = { [weak self] position in self?.go(to: position) }
        backButton.addAction(
            UIAction { [weak self] _ in self?.goBack() }, for: .touchUpInside
        )
        nextButton.addAction(
            UIAction { [weak self] _ in self?.goForward() }, for: .touchUpInside
        )

        registerForTraitChanges([
            UITraitPreferredContentSizeCategory.self,
            UITraitHorizontalSizeClass.self,
            UITraitVerticalSizeClass.self,
        ]) { (self: UKFirstRunCarouselViewController, _) in
            self.layoutForTraitChange()
        }
        if #available(iOS 27.1, *) {
            registerForTraitChanges(
                UITraitCollection.systemTraitsAffectingVerticalBarEdge
            ) {
                (self: UKFirstRunCarouselViewController, _) in self.layoutForTraitChange()
            }
        }
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            guard let self else { return }
            if UKAccessibility.reduceMotion || UKAccessibility.cardIsOpaque {
                self.cancelInFlightPaging()
                self.mounted.values.forEach { $0.cancelEntrance() }
            }
            self.applyLayout()
        }

        // The first slide stays at its entrance start until the sheet finishes presenting
        // (`presentationDidFinish`), so its settled state never flashes before the entrance.
        mount(at: 0, resting: false)
        updateControls(animated: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaLayoutGuide.layoutFrame
        body.frame = safe
        applyLayout()
    }

    override func viewWillTransition(
        to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator
    ) {
        cancelInFlightPaging()
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate { _ in self.applyLayout() }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        installBarItemsIfNeeded(vertical: usesVerticalRail)
    }

    // MARK: Lifecycle

    /// Starts the initial entrance in the presentation transition's completion.
    func presentationDidFinish(animated: Bool) {
        guard state.finishOpening() else { return }
        if view.bounds.width > 0, view.bounds.height > 0 {
            view.layoutIfNeeded()
            applyLayout()
        }
        let still = UKAccessibility.reduceMotion || DebugAnimationOverride.stillBackground
        activeSlide?.setActive(true, animated: animated && !still)
        pager.isScrollEnabled = slides.count > 1
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.state.phase != .dismissing else { return }
            self.ensureWindow(around: self.state.index)
        }
    }

    /// Cancels outstanding work exactly once before the owning sheet dismisses.
    @discardableResult
    func beginDismissal() -> Bool {
        guard state.dismiss() else { return false }
        pager.programmaticTarget = nil
        pager.isScrollEnabled = false
        pager.setContentOffset(pager.contentOffset, animated: false)
        mounted.values.forEach { $0.cancelEntrance() }
        return true
    }

    // MARK: Layout

    private func applyLayout() {
        guard body.bounds.width > 0, body.bounds.height > 0 else { return }
        let width = Double(body.bounds.width)
        let height = Double(body.bounds.height)
        var railLeading = false
        var railTrailing = false
        if currentLayout.pose == .folded,
           case let .verticalBar(edge) = currentLayout.sectionChrome {
            railLeading = edge == .leading
            railTrailing = edge == .trailing
        }
        let leading = railLeading ? 0.0 : 24.0
        let trailing = railTrailing ? 0.0 : 24.0
        let plan = metricsTable.resolve(
            containerSize: body.bounds.size,
            safeAreaInsets: view.safeAreaInsets,
            traits: traitCollection,
            layout: currentLayout,
            leadingMargin: leading,
            trailingMargin: trailing,
            minimumNarrationLineHeight: minimumNarrationLineHeight
        ).plan
        appliedPlan = plan
        let page = CGSize(width: body.bounds.width, height: CGFloat(plan.footer.y))
        pager.frame = CGRect(origin: .zero, size: page)
        pager.contentSize = CGSize(
            width: page.width * CGFloat(slides.count), height: page.height
        )
        for (index, host) in hosts.enumerated() {
            host.frame = CGRect(
                x: physicalX(index, width: page.width), y: 0,
                width: page.width, height: page.height
            )
        }
        for slide in mounted.values {
            slide.frame = slide.superview?.bounds ?? .zero
            slide.apply(plan)
        }
        if !pager.isTracking, !pager.isDecelerating, !pager.isAnimatingOffset,
           let rest = restingOffset, pager.contentOffset != rest {
            pager.contentOffset = rest
        }
        layoutFooter(plan)
        body.bringSubviewToFront(dots)
        body.bringSubviewToFront(backButton)
        body.bringSubviewToFront(nextButton)

        let signature = "\(Int(width.rounded()))|\(Int(height.rounded()))|\(traitCollection.preferredContentSizeCategory.rawValue)|\(plan)"
        if signature != lastLayout {
            lastLayout = signature
        }
    }

    private func layoutForTraitChange() {
        cancelInFlightPaging()
        view.setNeedsLayout()
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self else { return }
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
    }

    private func layoutFooter(_ plan: FirstRunModalLayout) {
        let footer = CGRect(plan.footer)
        let vertical = usesVerticalRail
        let single = slides.count <= 1
        backButton.isHidden = vertical || single || backPresentation == .hidden
        nextButton.isHidden = vertical || single || forwardPresentation == .hidden
        installBarItemsIfNeeded(vertical: vertical)
        if vertical {
            dots.frame = CGRect(
                x: footer.minX,
                y: footer.minY + (footer.height - 44) / 2,
                width: footer.width, height: 44
            )
        } else {
            let y = footer.minY + (footer.height - 44) / 2
            let backX = footer.minX
            let nextX = footer.maxX - 44
            let moved = backLeadingConstraint?.constant != backX
                || backTopConstraint?.constant != y
                || nextLeadingConstraint?.constant != nextX
                || nextTopConstraint?.constant != y
            backLeadingConstraint?.constant = backX
            backTopConstraint?.constant = y
            nextLeadingConstraint?.constant = nextX
            nextTopConstraint?.constant = y
            let dotsX = backX + 44 + 8
            dots.frame = CGRect(
                x: dotsX, y: y,
                width: max(0, nextX - 8 - dotsX),
                height: 44
            )
            if moved { body.layoutIfNeeded() }
        }
        dots.setNeedsLayout()
        refreshAccessibilityOrder()
    }

    private var minimumNarrationLineHeight: Double {
        Double(ceil(UKFont.font(.subheadline).lineHeight))
    }

    // MARK: Paging

    private var controls: FirstRunControls { FirstRunControls.forPage(state.index, of: slides.count) }

    private var isRTL: Bool {
        view.effectiveUserInterfaceLayoutDirection == .rightToLeft
    }

    /// Converts a logical page into its physical horizontal page position.
    private func physicalX(_ index: Int, width: CGFloat) -> CGFloat {
        CGFloat(isRTL ? slides.count - 1 - index : index) * width
    }

    /// Converts a physical offset into the nearest logical page.
    private func logicalIndex(forOffsetX x: CGFloat) -> Int {
        let width = pager.bounds.width
        guard width > 0, !slides.isEmpty else { return state.index }
        let physical = min(max(Int((x / width).rounded()), 0), slides.count - 1)
        return isRTL ? slides.count - 1 - physical : physical
    }

    /// The committed page's pixel position, if the pager has geometry.
    private var restingOffset: CGPoint? {
        pager.bounds.width > 0
            ? CGPoint(x: physicalX(state.index, width: pager.bounds.width), y: 0)
            : nil
    }

    /// Converts a pager-space point into the active slide's demo-local claim.
    private func activeSlideClaimsPan(at point: CGPoint) -> Bool {
        guard let slide = activeSlide else { return false }
        return slide.interactiveDemoClaimsPan(at: slide.convert(point, from: pager))
    }

    /// Moves the pager back by one logical page.
    private func goBack() { go(to: state.index - 1) }

    /// Moves the pager forward by one logical page.
    private func goForward() { go(to: state.index + 1) }

    /// Requests a pager move from a control, key, dot or accessibility action.
    private func go(to position: Int) {
        let previous = state.index
        guard state.requestPage(position), pager.bounds.width > 0 else { return }
        let target = CGPoint(
            x: physicalX(position, width: pager.bounds.width), y: 0
        )
        let still = UKAccessibility.reduceMotion || DebugAnimationOverride.stillBackground
        if still || pager.contentOffset == target {
            pager.setContentOffset(target, animated: false)
            settle()
            return
        }
        displayedIndex = position
        dots.setIndex(position, animated: true)
        updateControls(for: position, animated: true)
        if abs(position - previous) > 1 {
            ensureWindow(around: position, keeping: previous)
            UIView.transition(
                with: pager,
                duration: FirstRunMotion.exitSeconds,
                options: [.transitionCrossDissolve, .beginFromCurrentState]
            ) {
                self.pager.setContentOffset(target, animated: false)
            } completion: { [weak self] _ in
                self?.settle()
            }
            return
        }
        ensureWindow(around: previous)
        pager.programmaticTarget = target
        pager.setContentOffset(target, animated: true)
    }

    /// Ends a drag or programmatic move and commits the resting logical page.
    private func settle() {
        let previous = state.index
        guard let committed = state.settle(
            at: logicalIndex(forOffsetX: pager.contentOffset.x)
        ) else { return }
        commitSettle(from: previous, to: committed)
    }

    /// Commits a settled page, updating activity, the mounting window and VoiceOver.
    private func commitSettle(from previous: Int, to index: Int) {
        displayedIndex = index
        dots.setIndex(index, animated: true)
        updateControls(for: index, animated: true)
        guard previous != index else {
            announcesPageScroll = false
            return
        }
        mounted[previous]?.setActive(false, animated: false)
        ensureWindow(around: index)
        let slide = mounted[index]
        slide?.setActive(true, animated: false)
        viewing.view(index, of: slides)
        refreshAccessibilityOrder()
        if announcesPageScroll {
            announcesPageScroll = false
            UIAccessibility.post(
                notification: .pageScrolled,
                argument: "Page \(index + 1) of \(slides.count), \(slides[index].title)"
            )
        } else if let narration = slide?.narrationAccessibilityElement {
            UIAccessibility.post(notification: .layoutChanged, argument: narration)
        }
    }

    /// Lands a programmatic settle at once during reflow, trait change or cancellation.
    private func cancelInFlightPaging() {
        pager.programmaticTarget = nil
        guard case let .settling(target) = state.phase, pager.bounds.width > 0 else { return }
        pager.setContentOffset(
            CGPoint(x: physicalX(target, width: pager.bounds.width), y: 0),
            animated: false
        )
        settle()
    }

    /// Keeps the active page and its immediate neighbours mounted and fully drawn.
    private func ensureWindow(around index: Int, keeping extra: Int? = nil) {
        var wanted = Set(
            (index - 1 ... index + 1).filter(slides.indices.contains)
        )
        if let extra { wanted.insert(extra) }
        for key in mounted.keys where !wanted.contains(key) { unmount(at: key) }
        for key in wanted.sorted() where mounted[key] == nil {
            mount(at: key, resting: true)
        }
    }

    /// Mounts one page either behind the initial curtain or at resting neighbour visibility.
    private func mount(at index: Int, resting: Bool) {
        guard slides.indices.contains(index), mounted[index] == nil else { return }
        let preview = UKFirstRunControllerPreview.make(for: slides[index].id)
        if let controller = preview?.controller {
            addChild(controller)
            previewControllers[index] = controller
        }
        let slide = UKFirstRunSlideView(
            page: page, slide: slides[index], session: session,
            scoreHistoryEntries: scoreHistoryEntries, preview: preview
        ) { [weak self] in self?.currentLayout ?? .standardPhone }
        slide.translatesAutoresizingMaskIntoConstraints = true
        slide.frame = hosts[index].bounds
        slide.prepareForMount(resting: resting)
        hosts[index].addSubview(slide)
        mounted[index] = slide
        preview?.controller.didMove(toParent: self)
        slide.geometryDidChange = { [weak self, weak slide] in
            guard let self, let slide,
                  self.mounted.values.contains(where: { $0 === slide }) else { return }
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.view.setNeedsLayout()
                self?.view.layoutIfNeeded()
            }
        }
        if let plan = appliedPlan { slide.apply(plan) }
        refreshAccessibilityOrder()
    }

    /// Removes one page outside the retained mounting window.
    private func unmount(at index: Int) {
        guard let slide = mounted.removeValue(forKey: index) else { return }
        slide.setActive(false, animated: false)
        if let controller = previewControllers.removeValue(forKey: index) {
            controller.willMove(toParent: nil)
            controller.removeFromParent()
        }
        slide.removeFromSuperview()
    }

    /// Synchronizes footer and rail controls for a target or committed page.
    private func updateControls(for pageIndex: Int? = nil, animated: Bool) {
        let value = FirstRunControls.forPage(pageIndex ?? state.index, of: slides.count)
        setBackVisible(value.canGoBack, animated: animated)
        setForwardVisible(value.canGoForward, animated: animated)
        installBarItemsIfNeeded(vertical: usesVerticalRail)
        updateRailItems(
            canGoBack: value.canGoBack,
            canGoForward: value.canGoForward,
            animated: animated
        )
        refreshAccessibilityOrder()
    }

    /// Shows or hides Back without changing its reserved footer slot.
    private func setBackVisible(_ visible: Bool, animated: Bool) {
        setEdgeControlVisible(
            button: backButton,
            visible: visible,
            animated: animated,
            currentPresentation: { self.backPresentation },
            setPresentation: { [weak self] in self?.backPresentation = $0 },
            nextGeneration: {
                self.backGeneration += 1
                let generation = self.backGeneration
                return { [weak self] in self?.backGeneration == generation }
            }
        )
    }

    /// Shows or hides Forward without changing its reserved footer slot.
    private func setForwardVisible(_ visible: Bool, animated: Bool) {
        setEdgeControlVisible(
            button: nextButton,
            visible: visible,
            animated: animated,
            currentPresentation: { self.forwardPresentation },
            setPresentation: { [weak self] in self?.forwardPresentation = $0 },
            nextGeneration: {
                self.forwardGeneration += 1
                let generation = self.forwardGeneration
                return { [weak self] in self?.forwardGeneration == generation }
            }
        )
    }

    /// Applies symmetric spring show/hide transitions to either horizontal footer chevron.
    private func setEdgeControlVisible(
        button: UKPagerArrowButton,
        visible: Bool,
        animated: Bool,
        currentPresentation: () -> EdgeButtonPresentation,
        setPresentation: @escaping (EdgeButtonPresentation) -> Void,
        nextGeneration: () -> () -> Bool
    ) {
        let vertical = usesVerticalRail
        let still = !animated || vertical || button.window == nil
            || UKAccessibility.reduceMotion || DebugAnimationOverride.stillBackground
        let hiddenTransform = CGAffineTransform(scaleX: 0.8, y: 0.8)
        let presentation = currentPresentation()
        if still {
            _ = nextGeneration()
            button.layer.removeAllAnimations()
            button.isEnabled = visible
            button.isUserInteractionEnabled = visible
            button.accessibilityElementsHidden = !visible
            button.alpha = visible ? 1 : 0
            button.transform = visible ? .identity : hiddenTransform
            setPresentation(visible ? .shown : .hidden)
            button.isHidden = vertical || slides.count <= 1 || !visible
            return
        }
        if visible, presentation == .shown || presentation == .showing, !button.isHidden {
            button.isEnabled = true
            button.isUserInteractionEnabled = true
            button.accessibilityElementsHidden = false
            return
        }
        if !visible, presentation == .hidden || presentation == .hiding {
            button.isUserInteractionEnabled = false
            button.accessibilityElementsHidden = true
            return
        }
        let isCurrent = nextGeneration()
        button.accessibilityElementsHidden = !visible
        button.isUserInteractionEnabled = visible
        if visible {
            button.isEnabled = true
            if button.isHidden {
                UIView.performWithoutAnimation {
                    button.isHidden = false
                    button.alpha = 0
                    button.transform = hiddenTransform
                    button.updateConfiguration()
                    button.layoutIfNeeded()
                }
            }
        }
        setPresentation(visible ? .showing : .hiding)
        UIView.animate(
            springDuration: 0.35, bounce: 0, initialSpringVelocity: 0, delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            button.alpha = visible ? 1 : 0
            button.transform = visible ? .identity : hiddenTransform
        } completion: { [weak self] _ in
            guard let self, isCurrent() else { return }
            setPresentation(visible ? .shown : .hidden)
            button.isEnabled = visible
            button.isHidden = self.usesVerticalRail
                || self.slides.count <= 1 || !visible
            self.refreshAccessibilityOrder()
        }
    }

    /// Shows or hides folded Duo rail chevrons via `setRightBarButtonItems(_:animated:)`,
    /// which drives UIKit's native Liquid Glass transition on the vertical rail while keeping
    /// Close anchored at the top and each action in its own capsule (`sharesBackground = false`).
    private func updateRailItems(canGoBack: Bool, canGoForward: Bool, animated: Bool) {
        backItem.isEnabled = canGoBack
        nextItem.isEnabled = canGoForward
        guard usesVerticalRail else { return }
        captureCloseIfNeeded()
        // `rightBarButtonItems` lays out bottom-to-top on the vertical rail, so
        // `[next, back, close]` places Close at the top, Previous below it, and Next last.
        var items: [UIBarButtonItem] = []
        if slides.count > 1 {
            if canGoForward { items.append(nextItem) }
            if canGoBack { items.append(backItem) }
        }
        if let closeItem { items.append(closeItem) }
        let current = navigationItem.rightBarButtonItems ?? []
        guard current.count != items.count
            || zip(current, items).contains(where: { $0 !== $1 }) else { return }
        let shouldAnimate = animated && view.window != nil
            && !UKAccessibility.reduceMotion && !DebugAnimationOverride.stillBackground
        if !navigationItem.trailingItemGroups.isEmpty {
            navigationItem.trailingItemGroups = []
        }
        if !(navigationItem.leftBarButtonItems ?? []).isEmpty {
            navigationItem.leftBarButtonItems = []
        }
        navigationItem.setRightBarButtonItems(items, animated: shouldAnimate)
    }

    private lazy var backItem: UIBarButtonItem = {
        let item = UIBarButtonItem(
            title: "Previous", image: UIImage(systemName: "chevron.backward"),
            primaryAction: UIAction { [weak self] _ in self?.goBack() }
        )
        item.tintColor = BrandUIColors.accentBlue
        item.accessibilityIdentifier = "fst.first-run.back"
        item.accessibilityLabel = "Previous"
        if #available(iOS 26.0, *) {
            item.sharesBackground = false
            item.identifier = "fst.first-run.back"
        }
        return item
    }()

    private lazy var nextItem: UIBarButtonItem = {
        let item = UIBarButtonItem(
            title: "Next", image: UIImage(systemName: "chevron.forward"),
            primaryAction: UIAction { [weak self] _ in self?.goForward() }
        )
        item.tintColor = BrandUIColors.accentBlue
        item.accessibilityIdentifier = "fst.first-run.next"
        item.accessibilityLabel = "Next"
        if #available(iOS 26.0, *) {
            item.sharesBackground = false
            item.identifier = "fst.first-run.next"
        }
        return item
    }()

    /// Captures the system Close item installed by the sheet navigation controller.
    private func captureCloseIfNeeded() {
        guard closeItem == nil else { return }
        let candidates = (navigationItem.rightBarButtonItems ?? [])
            + navigationItem.trailingItemGroups.flatMap(\.barButtonItems)
        guard let close = candidates.first(where: {
            $0.accessibilityIdentifier == "fst.first-run.close"
        }) else { return }
        if #available(iOS 26.0, *) {
            close.sharesBackground = false
            close.identifier = "fst.first-run.close"
        }
        closeItem = close
    }

    /// Re-homes the captured Close and pager actions for the current bar axis.
    private func installBarItemsIfNeeded(vertical: Bool) {
        captureCloseIfNeeded()
        let signature = (vertical, closeItem.map(ObjectIdentifier.init))
        if let installed = installedChrome, installed == signature { return }
        installedChrome = signature
        let item = navigationItem
        if vertical {
            let value = FirstRunControls.forPage(displayedIndex, of: slides.count)
            updateRailItems(
                canGoBack: value.canGoBack,
                canGoForward: value.canGoForward,
                animated: false
            )
        } else {
            item.trailingItemGroups = []
            item.leftBarButtonItems = []
            item.rightBarButtonItems = closeItem.map { [$0] } ?? []
        }
    }

    /// Publishes the native slide and content-control order for VoiceOver.
    private func refreshAccessibilityOrder() {
        guard let slide = activeSlide else { return }
        var elements: [Any] = [slide]
        if usesVerticalRail {
            if !dots.isHidden { elements.append(dots) }
        } else {
            if backPresentation == .shown || backPresentation == .showing {
                elements.append(backButton)
            }
            if !dots.isHidden { elements.append(dots) }
            if forwardPresentation == .shown || forwardPresentation == .showing {
                elements.append(nextButton)
            }
        }
        body.accessibilityElements = elements
    }

    /// Whether UIKit hosts this sheet's chrome on a folded Duo vertical rail rather than a horizontal bar.
    private var usesVerticalRail: Bool {
        currentLayout.pose == .folded && currentLayout.sectionChrome.isVerticalBar
    }

    private var currentLayout: DeviceLayout {
        layoutOverride?() ?? ukWindowLayout
    }

    // MARK: Keys

    override var keyCommands: [UIKeyCommand]? {
        let left = UIKeyCommand(
            title: isRTL ? "Next guide page" : "Previous guide page",
            action: #selector(leftArrow), input: UIKeyCommand.inputLeftArrow
        )
        let right = UIKeyCommand(
            title: isRTL ? "Previous guide page" : "Next guide page",
            action: #selector(rightArrow), input: UIKeyCommand.inputRightArrow
        )
        left.wantsPriorityOverSystemBehavior = true
        right.wantsPriorityOverSystemBehavior = true
        return (super.keyCommands ?? []) + [left, right]
    }

    @objc private func leftArrow() {
        go(to: state.index + (isRTL ? 1 : -1))
    }

    @objc private func rightArrow() {
        go(to: state.index + (isRTL ? -1 : 1))
    }

    /// Handles VoiceOver's three-finger logical or directional page gestures.
    func accessibilityPage(_ direction: UIAccessibilityScrollDirection) -> Bool {
        let forward: Bool
        switch direction {
        case .next: forward = true
        case .previous: forward = false
        case .left: forward = !isRTL
        case .right: forward = isRTL
        default: return false
        }
        let target = state.index + (forward ? 1 : -1)
        guard slides.indices.contains(target), state.phase == .idle else { return false }
        announcesPageScroll = true
        go(to: target)
        return true
    }
}

extension UKFirstRunCarouselViewController: UIScrollViewDelegate {
    /// Interrupts an animated scroll and gives the user's drag ownership.
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        pager.programmaticTarget = nil
        guard state.beginTracking() else { return }
        ensureWindow(around: state.index)
    }

    /// Keeps dots and edge chevrons synced with the nearest logical page while dragging.
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView.isTracking || scrollView.isDecelerating || state.phase == .tracking
        else { return }
        let index = logicalIndex(forOffsetX: scrollView.contentOffset.x)
        guard index != displayedIndex else { return }
        displayedIndex = index
        dots.setIndex(index, animated: true)
        updateControls(for: index, animated: true)
    }

    /// Commits immediately when a drag releases without deceleration.
    func scrollViewDidEndDragging(
        _ scrollView: UIScrollView, willDecelerate decelerate: Bool
    ) {
        if !decelerate { settle() }
    }

    /// Commits after native paging momentum comes to rest.
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settle()
    }

    /// Commits an ordinary programmatic pager animation after it finishes.
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        pager.programmaticTarget = nil
        settle()
    }
}

private extension CGRect {
    init(_ rect: FirstRunModalLayout.Rect) {
        self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }
}

// MARK: - Page dots

/// White page dots: the current page is solid and enlarged; others are translucent.
/// Direct taps are enabled only when every hit slot is at least 44 points wide.
@MainActor
final class UKFirstRunDots: UIView {
    private let count: Int
    private let dotViews: [UIView]
    private let slots: [UIView]
    private var directTaps = false
    /// Called with the tapped page.
    var onSelect: ((Int) -> Void)?
    /// The current page.
    private(set) var index = 0

    /// Creates the dots.
    ///
    /// - Parameter count: Number of pages.
    init(count: Int) {
        self.count = count
        dotViews = (0..<count).map { _ in
            let dot = UIView()
            dot.layer.cornerRadius = 4
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
            return dot
        }
        slots = dotViews.enumerated().map { position, dot in
            let slot = UIView()
            slot.translatesAutoresizingMaskIntoConstraints = true
            slot.tag = position
            return slot
        }
        super.init(frame: .zero)
        for (slot, dot) in zip(slots, dotViews) {
            slot.addSubview(dot)
            NSLayoutConstraint.activate([
                dot.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                dot.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
            ])
            slot.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
            addSubview(slot)
        }
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
        accessibilityLabel = "Page"
        accessibilityIdentifier = "fst.first-run.dots"
        setIndex(0, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard count > 0 else { return }
        let availablePitch = bounds.width / CGFloat(count)
        let spacing = min(44, CGFloat(count) * 20 > bounds.width ? 14 : max(20, availablePitch))
        directTaps = spacing >= 44
        let groupWidth = spacing * CGFloat(count)
        let start = (bounds.width - groupWidth) / 2
        for (position, slot) in slots.enumerated() {
            slot.frame = CGRect(
                x: start + CGFloat(position) * spacing,
                y: directTaps ? 0 : 8,
                width: spacing,
                height: directTaps ? 44 : 28
            )
            slot.isUserInteractionEnabled = directTaps
        }
    }

    /// Sets the page and optionally animates colour and scale with the web's CSS ease.
    func setIndex(_ value: Int, animated: Bool) {
        guard (0..<count).contains(value) else { return }
        let old = index
        index = value
        accessibilityValue = "\(index + 1) of \(count)"
        let animations = {
            for (position, dot) in self.dotViews.enumerated() {
                dot.backgroundColor = UIColor.white.withAlphaComponent(position == value ? 1 : 0.35)
                dot.transform = position == value
                    ? CGAffineTransform(scaleX: FirstRunMotion.activeDotScale, y: FirstRunMotion.activeDotScale)
                    : .identity
            }
        }
        if !animated || old == value {
            animations()
        } else {
            UIViewPropertyAnimator(
                duration: FirstRunMotion.dotSeconds,
                controlPoint1: CGPoint(x: 0.25, y: 0.1),
                controlPoint2: CGPoint(x: 0.25, y: 1),
                animations: animations
            ).startAnimation()
        }
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard directTaps, let tag = recognizer.view?.tag else { return }
        onSelect?(tag)
    }

    override func accessibilityIncrement() {
        onSelect?(min(count - 1, index + 1))
    }

    override func accessibilityDecrement() {
        onSelect?(max(0, index - 1))
    }
}

// MARK: - One slide

/// One active slide. Its measured demo receives the stage publication, while one
/// static-text narration combines the title and description for VoiceOver.
@MainActor
final class UKFirstRunSlideView: UIView {
    private enum EntrancePhase {
        case pending
        case entered
    }

    private let slide: FirstRunSlide
    private let layoutProvider: () -> DeviceLayout
    private let contentScroll = UKScrollView()
    private let narrationScroll = UKScrollView()
    private let demoSlot: UKFirstRunDemoSlot
    private let songsPreview: UKFirstRunSongsPreview?
    private let cataloguePreview: UKFirstRunSongListPreview?
    private let rankingsPreview: UKFirstRunRankingsPreview?
    private let songScoresPreview: UKFirstRunSongScoresPreview?
    private let rivalsPreview: UKFirstRunRivalPlaybackView?
    private let competitionPreview: UKFirstRunCompetitionPreview?
    private let statisticsPreview: UKFirstRunStatisticsPreview?
    private let topSongsPreview: UKFirstRunTopSongsPreview?
    private let songChartPreview: UKFirstRunSongChartPreview?
    private let pathsPreview: UKFirstRunPathsPreview?
    private let barSpecimen: UKFirstRunBarSpecimen?
    private let titleLabel: UKLabel
    private let descriptionLabel: UKLabel
    private var narrationHeight: CGFloat = 0
    private var entrancePhase = EntrancePhase.pending

    /// Enables or disables touch in an opted-in interactive demo during a fade.
    var allowsInteraction = true {
        didSet {
            isUserInteractionEnabled = allowsInteraction
            demoSlot.setInteractionAllowed(allowsInteraction)
            demoSlot.pausePlayback(!allowsInteraction)
        }
    }

    /// The one narration accessibility stop.
    var narrationAccessibilityElement: UIView {
        demoSlot.isInteractive ? narrationScroll : self
    }

    /// Stage metrics for the mounted demo.
    var demoMetrics: FirstRunDemoMetrics { demoSlot.metrics }
    /// The mounted demo changed a stage-size requirement after trait reflow.
    var geometryDidChange: (() -> Void)?
    /// Body-mode height measured at the actual stage width.
    func demoBodyHeight(width: CGFloat) -> CGFloat? {
        demoSlot.bodyHeight(width: width)
    }

    /// Whether this slide is the page on screen.
    private(set) var isActiveSlide = false

    /// Creates the slide.
    ///
    /// - Parameters:
    ///   - page: The guide's page.
    ///   - slide: The slide.
    ///   - session: The session supplying catalogue songs for previews.
    ///   - scoreHistoryEntries: The presentation's frozen Score History samples.
    ///   - preview: An optional read-only preview with its child already attached.
    ///   - layout: The window layout provider (compact height shortens the demo).
    init(
        page: FirstRunPageKey, slide: FirstRunSlide, session: FestivalSession,
        scoreHistoryEntries: [ScoreHistoryEntry],
        preview: UKFirstRunControllerPreview?, layout: @escaping () -> DeviceLayout
    ) {
        self.slide = slide
        songsPreview = switch slide.id {
        case "songs-song-list": UKFirstRunSongsPreview(session: session, kind: .songList)
        case "songs-icons": UKFirstRunSongsPreview(session: session, kind: .instrumentIcons)
        case "songs-metadata": UKFirstRunSongsPreview(session: session, kind: .metadata)
        case "songs-shop-highlight": UKFirstRunSongsPreview(session: session, kind: .shop(.highlights))
        case "songs-new-in-shop": UKFirstRunSongsPreview(session: session, kind: .shop(.new))
        case "songs-leaving-tomorrow": UKFirstRunSongsPreview(session: session, kind: .shop(.leaving))
        case "shop-highlighting": UKFirstRunSongsPreview(session: session, kind: .itemShopRows(nil))
        case "shop-new-items": UKFirstRunSongsPreview(session: session, kind: .itemShopRows(.new))
        case "shop-leaving-tomorrow": UKFirstRunSongsPreview(session: session, kind: .itemShopRows(.leavingTomorrow))
        case "suggestions-category-card":
            UKFirstRunSongsPreview(session: session, kind: .suggestions(.category))
        case "suggestions-infinite-scroll":
            UKFirstRunSongsPreview(session: session, kind: .suggestions(.scrolling))
        default: nil
        }
        cataloguePreview = switch slide.id {
        case "shop-overview": UKFirstRunSongListPreview(session: session, kind: .itemShopOverview)
        default: nil
        }
        rankingsPreview = UKFirstRunRankingsPreview(slideID: slide.id)
        songScoresPreview = UKFirstRunSongScoresPreview(slideID: slide.id)
        rivalsPreview = switch slide.id {
        case "compete-rivals": UKFirstRunRivalGroupsPreview(slideID: "compete-rivals")
        case "rivals-overview": UKFirstRunRivalGroupsPreview()
        case "rivals-instruments": UKFirstRunRivalInstrumentsPreview()
        case "rivals-detail": UKFirstRunRivalsDetailPreview(session: session)
        default: nil
        }
        competitionPreview = slide.id == "compete-hub"
            ? UKFirstRunCompetitionPreview(frame: .zero) : nil
        statisticsPreview = UKFirstRunStatisticsPreview(slideID: slide.id, layout: layout)
        topSongsPreview = slide.id == "statistics-top-songs"
            ? UKFirstRunTopSongsPreview(session: session) : nil
        songChartPreview = UKFirstRunSongChartPreview(slideID: slide.id)
        pathsPreview = slide.id == "songinfo-paths" ? UKFirstRunPathsPreview(layout: layout) : nil
        barSpecimen = UKFirstRunBarSpecimen(slideID: slide.id, layout: layout)
        layoutProvider = layout
        let description = FirstRunCopy.touch(slideID: slide.id, catalogue: slide.description)
        titleLabel = UKLabel(slide.title, style: .title2, weight: .bold, alignment: .center)
        descriptionLabel = UKLabel(description, style: .subheadline, alignment: .center)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 2
        descriptionLabel.attributedText = NSAttributedString(string: description, attributes: [.paragraphStyle: paragraph])
        let demo: UIView
        if let songsPreview {
            demo = songsPreview
        } else if slide.id == "songs-sort" {
            demo = UKFirstRunSortDemo(session: session)
        } else if slide.id == "songs-navigation" {
            demo = UKFirstRunNavigationDemo(session: session, layout: layout)
        } else if slide.id == "songs-filter" {
            demo = UKFirstRunInstrumentFilterDemo()
        } else if slide.id == "suggestions-global-filter" {
            demo = UKFirstRunSuggestionTypesDemo()
        } else if slide.id == "suggestions-instrument-filter" {
            demo = UKFirstRunInstrumentFilterDemo(lesson: .suggestions)
        } else if slide.id == "leaderboards-experimental-metrics" {
            demo = UKFirstRunRankByPreview()
        } else if let rivalsPreview {
            demo = rivalsPreview
        } else if let cataloguePreview {
            demo = cataloguePreview
        } else if let rankingsPreview {
            demo = rankingsPreview
        } else if let songScoresPreview {
            demo = songScoresPreview
        } else if let competitionPreview {
            demo = competitionPreview
        } else if let statisticsPreview {
            demo = statisticsPreview
        } else if let topSongsPreview {
            demo = topSongsPreview
        } else if let songChartPreview {
            demo = songChartPreview
        } else if let pathsPreview {
            demo = pathsPreview
        } else if slide.id == "playerhistory-score-list" {
            demo = UKFirstRunScoreListDemo(entries: scoreHistoryEntries)
        } else if slide.id == "playerhistory-sort" {
            demo = UKFirstRunSortDemo(configuration: .playerHistory)
        } else if let barSpecimen {
            demo = barSpecimen
        } else if let preview {
            demo = preview
        } else {
            let card = UKCardView(cornerRadius: 20)
            let icon = UIImageView(image: UIImage(systemName: page.firstRunSymbolName))
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 64, weight: .semibold)
            icon.tintColor = BrandUIColors.accentBlue
            icon.contentMode = .center
            card.embed(icon)
            demo = card
        }
        demoSlot = UKFirstRunDemoSlot(demo: demo)
        super.init(frame: .zero)
        demoSlot.geometryDidChange = { [weak self] in self?.geometryDidChange?() }
        translatesAutoresizingMaskIntoConstraints = true
        contentScroll.contentInsetAdjustmentBehavior = .never
        contentScroll.alwaysBounceVertical = false
        narrationScroll.contentInsetAdjustmentBehavior = .never
        narrationScroll.alwaysBounceVertical = false
        addSubview(contentScroll)
        contentScroll.addSubview(demoSlot)
        contentScroll.addSubview(narrationScroll)
        narrationScroll.addSubview(titleLabel)
        narrationScroll.addSubview(descriptionLabel)
        titleLabel.translatesAutoresizingMaskIntoConstraints = true
        descriptionLabel.translatesAutoresizingMaskIntoConstraints = true
        isAccessibilityElement = true
        accessibilityTraits = [.staticText, .header]
        accessibilityIdentifier = "fst.first-run.narration"
        accessibilityLabel = "\(slide.title). \(description)"
        titleLabel.isAccessibilityElement = false
        descriptionLabel.isAccessibilityElement = false
        narrationScroll.isAccessibilityElement = true
        narrationScroll.accessibilityTraits = [.staticText, .header]
        narrationScroll.accessibilityIdentifier = "fst.first-run.narration"
        narrationScroll.accessibilityLabel = "\(slide.title). \(description)"
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func updateAccessibility() {
        if demoSlot.isInteractive {
            isAccessibilityElement = false
            narrationScroll.isAccessibilityElement = true
            accessibilityElements = [narrationScroll, demoSlot.accessibilityRoot]
        } else {
            isAccessibilityElement = true
            narrationScroll.isAccessibilityElement = false
            accessibilityElements = nil
        }
    }

    override var accessibilityFrame: CGRect {
        get {
            guard !demoSlot.isInteractive else { return super.accessibilityFrame }
            let union = demoSlot.frame.union(narrationScroll.frame)
            let visible = union.intersection(contentScroll.bounds)
            return UIAccessibility.convertToScreenCoordinates(visible, in: contentScroll)
        }
        set { super.accessibilityFrame = newValue }
    }

    /// Applies a pure body plan, then publishes the resulting stage.
    func apply(_ plan: FirstRunModalLayout) {
        if let description = demoSlot.narrationDescription {
            updateNarrationDescription(description)
        }
        if let superview {
            frame = CGRect(
                x: 0, y: 0, width: superview.bounds.width, height: CGFloat(plan.footer.y)
            )
        }
        contentScroll.frame = CGRect(
            x: 0, y: 0, width: bounds.width, height: bounds.height
        )
        let bodyMode = plan.scrollMode == .body
        contentScroll.isScrollEnabled = bodyMode
        if bodyMode {
            let width = bounds.width - 32
            let naturalDemoHeight = demoBodyHeight(width: width)
            let stageHeight = max(
                demoMetrics.minimumHeight,
                naturalDemoHeight ?? max(CGFloat(180), demoMetrics.preferredHeight)
            )
            let narrationHeight = measuredNarrationHeight(width: max(0, width - 48))
            let totalHeight = 8 + stageHeight + 16 + narrationHeight + 8
            let topY = max(8, floor((bounds.height - totalHeight) / 2))
            demoSlot.frame = CGRect(x: 16, y: topY, width: width, height: stageHeight)
            narrationScroll.frame = CGRect(
                x: 16, y: demoSlot.frame.maxY + 16, width: width,
                height: narrationHeight
            )
            contentScroll.contentSize = CGSize(
                width: bounds.width,
                height: max(bounds.height, narrationScroll.frame.maxY + 8)
            )
        } else {
            demoSlot.frame = CGRect(plan.stage)
            narrationScroll.frame = CGRect(plan.narration)
            contentScroll.contentSize = contentScroll.bounds.size
            contentScroll.contentOffset = .zero
        }
        layoutNarration(allowsScrolling: plan.scrollMode == .narration)
        let measuredHeight = demoBodyHeight(width: CGFloat(plan.stage.width)) ?? 0
        let scrollsStage = !bodyMode
            && demoMetrics.fit == .reflow
            && measuredHeight > CGFloat(plan.stage.height)
        demoSlot.apply(.init(
            size: demoSlot.bounds.size,
            isSplit: plan.arrangement == .split,
            reduceMotion: UKAccessibility.reduceMotion
        ), scrollsVertically: scrollsStage)
        narrationScroll.accessibilityValue = demoSlot.narrationValue
        accessibilityValue = demoSlot.narrationValue
        updateAccessibility()
        if entrancePhase == .pending {
            applyPendingEntranceVisibility()
        }
    }

    private func layoutNarration(allowsScrolling: Bool) {
        let width = max(0, narrationScroll.bounds.width - 48)
        let titleSize = titleLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let descriptionSize = descriptionLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let titleHeight = ceil(titleSize.height)
        let descriptionHeight = ceil(descriptionSize.height)
        let content = titleHeight + 10 + descriptionHeight
        let band = narrationScroll.bounds.height
        let scale = max(1, traitCollection.displayScale)
        let top = allowsScrolling || content >= band
            ? 0
            : floor((band - content) / 2 * scale) / scale
        setUntransformedFrame(
            titleLabel,
            CGRect(x: 24, y: top, width: width, height: titleHeight)
        )
        setUntransformedFrame(
            descriptionLabel,
            CGRect(
                x: 24, y: top + titleHeight + 10,
                width: width, height: descriptionHeight
            )
        )
        narrationHeight = top + content
        narrationScroll.contentSize = CGSize(
            width: narrationScroll.bounds.width,
            height: max(narrationScroll.bounds.height, narrationHeight)
        )
        narrationScroll.isScrollEnabled = allowsScrolling
        if !allowsScrolling {
            narrationScroll.setContentOffset(.zero, animated: false)
        }
    }

    private func setUntransformedFrame(_ view: UIView, _ frame: CGRect) {
        view.bounds = CGRect(origin: .zero, size: frame.size)
        view.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    func measuredNarrationHeight(width: CGFloat) -> CGFloat {
        let titleSize = titleLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let descriptionSize = descriptionLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return ceil(titleSize.height + 10 + descriptionSize.height)
    }

    /// Updates the active demo's narration text without relayout churn for the same copy.
    private func updateNarrationDescription(_ description: String) {
        guard descriptionLabel.attributedText?.string != description else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 2
        descriptionLabel.attributedText = NSAttributedString(
            string: description, attributes: [.paragraphStyle: paragraph]
        )
        accessibilityLabel = "\(slide.title). \(description)"
        narrationScroll.accessibilityLabel = accessibilityLabel
        setNeedsLayout()
    }

    /// Mounts a slide either behind the presentation curtain or fully drawn at rest.
    ///
    /// - Parameter resting: Whether a neighbour should mount with its entrance complete.
    func prepareForMount(resting: Bool = false) {
        isActiveSlide = false
        accessibilityElementsHidden = true
        allowsInteraction = false
        demoSlot.setInteractionAllowed(false)
        if resting {
            entrancePhase = .entered
            positionEntrance(visible: true, animated: false)
        } else {
            entrancePhase = .pending
            applyPendingEntranceVisibility()
        }
    }

    /// Marks the slide as the page on screen: it plays its entrance (title and description
    /// fade in after the demo cascade) and is exposed to VoiceOver.
    ///
    /// - Parameters:
    ///   - active: Whether the slide is on screen.
    ///   - animated: Whether to play the entrance.
    ///   - keepsEntrance: Whether movement has already started this slide's entrance.
    func setActive(_ active: Bool, animated: Bool, keepsEntrance: Bool = false) {
        isActiveSlide = active
        accessibilityElementsHidden = !active
        cataloguePreview?.setActive(active)
        allowsInteraction = active
        demoSlot.setInteractionAllowed(active)
        let firstActivation = active && entrancePhase == .pending
        demoSlot.setActive(active, animated: firstActivation && animated)
        guard active else { return }
        entrancePhase = .entered
        guard !keepsEntrance else { return }
        positionEntrance(visible: true, animated: firstActivation && animated)
    }

    /// Whether a pan in slide coordinates starts inside a demo-owned horizontal control.
    func interactiveDemoClaimsPan(at point: CGPoint) -> Bool {
        Self.interactiveDemoClaimsPan(
            at: point, from: self, demoSlot: demoSlot
        )
    }

    /// Converts one point from slide space into a demo slot and asks its demo.
    static func interactiveDemoClaimsPan(
        at point: CGPoint, from coordinateSpace: UICoordinateSpace,
        demoSlot: UKFirstRunDemoSlot
    ) -> Bool {
        let local = demoSlot.convert(point, from: coordinateSpace)
        return demoSlot.isInteractive && demoSlot.bounds.contains(local)
            && demoSlot.claimsHorizontalPan(at: local)
    }

    /// Cancels all entrance work and settles the committed page at rest.
    func cancelEntrance() {
        entrancePhase = .entered
        layer.removeAnimation(forKey: Self.entranceFadeKey)
        alpha = 1
        for view in entranceViews {
            view.layer.removeAllAnimations()
            view.alpha = 1
            view.transform = .identity
        }
    }

    private var entranceMotionEnabled: Bool {
        FirstRunMotion.entranceAnimates(
            reduceMotion: UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground
        ) && !UKAccessibility.cardIsOpaque
    }

    private func applyPendingEntranceVisibility() {
        let motionEnabled = entranceMotionEnabled
        layer.removeAnimation(forKey: Self.entranceFadeKey)
        alpha = motionEnabled ? 0 : 1
        positionEntrance(visible: !motionEnabled, animated: false)
    }

    private func positionEntrance(visible: Bool, animated: Bool) {
        let motionEnabled = entranceMotionEnabled
        layer.removeAnimation(forKey: Self.entranceFadeKey)
        demoSlot.alpha = 1
        demoSlot.transform = .identity
        for view in entranceViews {
            view.alpha = 1
            view.transform = .identity
        }
        alpha = visible || !motionEnabled ? 1 : 0
        guard visible, animated, motionEnabled else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = FirstRunMotion.exitSeconds
        fade.timingFunction = CAMediaTimingFunction(
            controlPoints: 0, 0, 0.58, 1
        )
        fade.fillMode = .backwards
        layer.add(fade, forKey: Self.entranceFadeKey)
    }

    private var entranceViews: [UIView] {
        var views = cataloguePreview?.entrances.map(\.view) ?? []
        views += demoSlot.entranceItems.map(\.view)
        views += [titleLabel, descriptionLabel]
        return views
    }

    /// Positions an illustration before or after the carousel's staggered entrance.
    ///
    /// The rise and fade live only on the presentation layer (backwards-filled, so the view
    /// holds its start state through `delay`). The model transform stays identity, so a demo
    /// or the narration that sets a frame mid-entrance lands where it asked rather than
    /// `rise` points higher once the entrance ends.
    ///
    /// - Parameters:
    ///   - view: The entrance item.
    ///   - delay: Seconds before this item starts.
    ///   - visible: Whether the item rests shown when not animated.
    ///   - animated: Whether to play the staggered rise and fade.
    ///   - rise: The start offset below the resting position.
    static func enter(
        _ view: UIView, delay: Double, visible: Bool, animated: Bool,
        rise: CGFloat = CGFloat(FirstRunMotion.entranceRise)
    ) {
        view.layer.removeAllAnimations()
        view.transform = .identity
        view.alpha = animated || visible ? 1 : 0
        guard animated else { return }
        let begin = view.layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        let timing = CAMediaTimingFunction(controlPoints: 0, 0, 0.58, 1)
        let lift = CABasicAnimation(keyPath: "transform.translation.y")
        lift.fromValue = rise
        lift.toValue = 0
        lift.isAdditive = true
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        for (animation, key) in [(lift, entranceRiseKey), (fade, entranceFadeKey)] {
            animation.beginTime = begin
            animation.duration = FirstRunMotion.entranceSeconds
            animation.timingFunction = timing
            animation.fillMode = .backwards
            view.layer.add(animation, forKey: key)
        }
    }

    /// Removes demo-owned motion while preserving the carousel's entrance layers.
    static func removeDemoAnimations(from view: UIView) {
        guard let keys = view.layer.animationKeys() else { return }
        for key in keys where key != entranceRiseKey && key != entranceFadeKey {
            view.layer.removeAnimation(forKey: key)
        }
    }

    static let entranceFadeKey = "fst.first-run.entrance.fade"
    static let entranceRiseKey = "fst.first-run.entrance.rise"
}

// MARK: - Embedded previews

/// An inert preview of a native form or tab bar, fitted in full rather than cropped.
@MainActor
final class UKFirstRunControllerPreview: UIView, UKFirstRunDemoHosting {
    let controller: UIViewController
    private let previewHeight: CGFloat
    private var previewView: UIView?

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(interactive: false)
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        guard let previewView else { return }
        let design = CGSize(width: 520, height: previewHeight)
        previewView.transform = .identity
        previewView.frame = CGRect(origin: .zero, size: design)
        let fit = FirstRunDemoFit.fittedRect(
            availableWidth: stage.size.width, availableHeight: stage.size.height,
            designWidth: design.width, designHeight: design.height
        )
        previewView.center = CGPoint(
            x: fit.x + fit.width / 2,
            y: fit.y + fit.height / 2
        )
        let scale = fit.width / design.width
        previewView.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    /// Returns a read-only child controller preview with its fixed design height.
    ///
    /// - Parameter slideID: The guide slide's catalogue identifier.
    static func make(for slideID: String) -> UKFirstRunControllerPreview? {
        switch slideID {
        default: nil
        }
    }

    private init(_ controller: UIViewController, height: CGFloat) {
        self.controller = controller
        previewHeight = height
        super.init(frame: .zero)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Embeds the preview after its controller joins the carousel's containment hierarchy.
    override func didMoveToSuperview() {
        super.didMoveToSuperview()
        guard superview != nil, let preview = controller.view, preview.superview == nil else { return }
        if let scroll = (controller as? any UKModalScrollProviding)?.ukModalScrollView {
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.isScrollEnabled = false
        }
        preview.layer.cornerRadius = 22
        preview.layer.cornerCurve = .continuous
        preview.layer.borderWidth = 1
        preview.layer.borderColor = BrandUIColors.glassBorder.cgColor
        preview.clipsToBounds = true
        preview.translatesAutoresizingMaskIntoConstraints = true
        addSubview(preview)
        previewView = preview
        firstRunDemoAvailableSizeDidChange(.init(
            size: bounds.size, isSplit: false, reduceMotion: UKAccessibility.reduceMotion
        ))
    }
}

// MARK: - Presentation

/// One carousel presentation: the slides offered, the pages actually viewed, and the
/// bookkeeping when it closes by any route (Done, Close or swipe).
@MainActor
final class UKFirstRunPresentation: NSObject, UISheetPresentationControllerDelegate {
    private let carousel: UKFirstRunCarouselViewController
    private let navigation: UKSheetNavigationController
    private let slides: [FirstRunSlide]
    private var finished = false
    private let onClosed: ([FirstRunSlide]) -> Void
    private let onRefused: () -> Void

    /// Presents a carousel.
    ///
    /// - Parameters:
    ///   - page: The guide's page.
    ///   - slides: Slides offered.
    ///   - session: The shared session used by live previews.
    ///   - presenter: The controller to present from.
    ///   - onClosed: Runs once with the slides actually viewed, however the sheet closed.
    ///   - onRefused: Runs once when UIKit cannot accept the presentation.
    init(
        page: FirstRunPageKey,
        slides: [FirstRunSlide],
        session: FestivalSession,
        presenter: UIViewController,
        onClosed: @escaping ([FirstRunSlide]) -> Void,
        onRefused: @escaping () -> Void = {}
    ) {
        self.slides = slides
        self.onClosed = onClosed
        self.onRefused = onRefused
        var finish: () -> Void = {}
        carousel = UKFirstRunCarouselViewController(page: page, slides: slides, session: session) { finish() }
        navigation = UKSheet.make(
            carousel, title: page.guideTitle, closeIdentifier: "fst.first-run.close", size: .large,
            sizing: .automatic,
            regularWidth: presenter.traitCollection.horizontalSizeClass == .regular, onClose: { finish() }
        )
        super.init()
        finish = { [weak self] in self?.dismiss() }
        navigation.isModalInPresentation = false
        if let sheet = navigation.sheetPresentationController {
            sheet.delegate = self
        }
        let presenting = presenter.presentedViewController ?? presenter
        if presenter.view.window == nil
            || presenting.presentedViewController != nil
            || presenting.isBeingDismissed
            || presenting.isBeingPresented {
            refused(deferred: true)
            return
        }
        objc_setAssociatedObject(navigation, &presentationKey, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        let animated = !(UKAccessibility.appReduceMotion || DebugAnimationOverride.stillBackground)
        presenting.present(navigation, animated: animated) { [weak self] in
            self?.carousel.presentationDidFinish(animated: animated)
        }
        DispatchQueue.main.async { [weak self, weak navigation] in
            guard let self, !self.finished, let navigation,
                  navigation.presentingViewController == nil else { return }
            self.refused()
        }
    }

    private func dismiss() {
        guard carousel.beginDismissal() else { return }
        let animated = !(UKAccessibility.appReduceMotion || DebugAnimationOverride.stillBackground)
        navigation.dismiss(animated: animated) { [weak self] in self?.closed() }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        carousel.beginDismissal()
        closed()
    }

    private func closed() {
        guard !finished else { return }
        finished = true
        onClosed(carousel.viewedSlides)
    }

    private func refused(deferred: Bool = false) {
        guard !finished else { return }
        finished = true
        if deferred {
            DispatchQueue.main.async { [onRefused] in onRefused() }
        } else {
            onRefused()
        }
    }
}

nonisolated(unsafe) private var presentationKey: UInt8 = 0

// MARK: - Settings section

/// The Settings "First Run Guides" section (``FirstRunSettingsSection``): one "Show" row per
/// registered page that replays its entire slide catalog, ignoring gates and seen-state.
@MainActor
final class UKFirstRunSettingsSection: UIView {
    private let session: FestivalSession
    private var presentation: UKFirstRunPresentation?

    /// Creates the section.
    ///
    /// - Parameters:
    ///   - session: Shared session (first-run coordinator and seen-state store).
    ///   - titled: Show the section title (false on its own page).
    init(session: FestivalSession, titled: Bool = true) {
        self.session = session
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let section = UKSettingsSection("First Run Guides", titled: titled)
        section.setRows(FirstRunSettingsSection.settingsOrder.map(row))
        section.translatesAutoresizingMaskIntoConstraints = false
        addSubview(section)
        NSLayoutConstraint.activate([
            section.leadingAnchor.constraint(equalTo: leadingAnchor), section.trailingAnchor.constraint(equalTo: trailingAnchor),
            section.topAnchor.constraint(equalTo: topAnchor), section.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func row(_ page: FirstRunPageKey) -> UIView {
        let label = UKSettingLabel(FirstRunSettingsSection.rowLabel(page))
        let button = UKSettingsButtons.prominent(
            "Show", font: UKFont.font(.subheadline, weight: .semibold),
            identifier: "fst.settings.first-run.\(page.rawValue)", compactCapsule: true
        ) { [weak self] in self?.replay(page) }
        // The sheet already dims its backdrop. Keep the branded fill, as SwiftUI's explicit tint does.
        button.tintAdjustmentMode = .normal
        button.accessibilityLabel = "Show \(FirstRunSettingsSection.rowLabel(page)) guide"
        button.accessibilityHint = "Shows every first-run guide slide for \(FirstRunSettingsSection.rowLabel(page))"
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [label, button])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        return row
    }

    /// Claim the shared slot and present the page's full, ungated slide catalog without clearing
    /// earlier seen-state.
    private func replay(_ page: FirstRunPageKey) {
        let center = session.firstRunCenter
        guard let presenter = nearestViewController(),
              let replay = center.beginReplay(page) else { return }
        presentation = UKFirstRunPresentation(
            page: page, slides: replay, session: session, presenter: presenter,
            onClosed: { [weak self] viewed in
                center.close(page: page, offered: replay, viewed: viewed)
                self?.presentation = nil
            },
            onRefused: { [weak self] in
                center.release(page.rawValue)
                self?.presentation = nil
            }
        )
    }
}

extension UIView {
    /// The view controller whose view contains this view.
    func nearestViewController() -> UIViewController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }
}

// MARK: - Page watcher

/// Shows a page's first-run carousel when the page appears and has unseen, gate-passing slides
/// (``FirstRunPageModifier``), re-evaluating when the selected player or an app setting a gate
/// depends on changes, and releasing the shared "one carousel at a time" slot when the page goes.
@MainActor
final class UKFirstRunPageWatcher {
    private let page: FirstRunPageKey
    private let session: FestivalSession
    private let center: FirstRunCenter
    private weak var host: UIViewController?
    private var presentation: UKFirstRunPresentation?
    private var shown: [FirstRunSlide] = []
    private let observations = UKObservationBag()
    nonisolated(unsafe) private var defaultsObserver: NSObjectProtocol?
    private var lastGate: [Bool]?
    private var visible = false

    /// Creates the watcher.
    ///
    /// - Parameters:
    ///   - page: The page whose catalogue to evaluate.
    ///   - session: Shared session.
    ///   - host: The page's controller, which presents the carousel.
    ///   - center: Injectable coordinator; defaults to the session-owned coordinator.
    init(
        page: FirstRunPageKey,
        session: FestivalSession,
        host: UIViewController,
        center: FirstRunCenter? = nil
    ) {
        self.page = page
        self.session = session
        self.center = center ?? session.firstRunCenter
        self.host = host
        observations.observe { [weak self] in
            _ = self?.session.selectedPlayer
            self?.evaluate()
        }
        defaultsObserver = NotificationCenter.default.addObserver(forName: UKSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let gate = self.gateFlags()
                guard gate != self.lastGate else { return }
                self.evaluate()
            }
        }
    }

    deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
    }

    private func gateFlags() -> [Bool] {
        [
            UKSettings.bool("fst.settings.hideShop", default: false),
            UKSettings.bool("fst.settings.disableShopHighlighting", default: false),
            UKSettings.bool(ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue),
        ]
    }

    /// The page appeared.
    func appeared() {
        visible = true
        evaluate()
    }

    /// The page went away: free the slot.
    func disappeared() {
        visible = false
        if presentation == nil {
            center.release(page.rawValue)
        }
    }

    /// Recompute which slides (if any) should show, and claim the shared slot if so.
    func evaluate() {
        lastGate = gateFlags()
        guard visible, center.debugMode != .off, presentation == nil, let host, host.view.window != nil else { return }
        let flags = gateFlags()
        let context = FirstRunPresentationPolicy.gateContext(
            for: page, hasPlayer: session.selectedPlayer != nil, hideShop: flags[0], disableShopHighlighting: flags[1],
            experimentalRanks: flags[2], alwaysShow: center.debugMode == .force
        )
        let slides = center.pendingSlides(for: page, context: context)
        guard !slides.isEmpty, center.claim(page.rawValue) else { return }
        shown = slides
        let center = self.center
        let page = self.page
        presentation = UKFirstRunPresentation(
            page: page, slides: slides, session: session, presenter: host,
            onClosed: { [weak self] viewed in
                center.close(page: page, offered: slides, viewed: viewed)
                self?.shown = []
                self?.presentation = nil
            },
            onRefused: { [weak self] in
                center.release(page.rawValue)
                self?.shown = []
                self?.presentation = nil
            }
        )
    }
}
#endif
