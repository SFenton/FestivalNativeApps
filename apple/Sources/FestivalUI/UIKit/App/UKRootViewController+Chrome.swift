#if os(iOS)
import FestivalCore
import FestivalDesign
import SwiftUI
import UIKit

#if DEBUG
@MainActor
private final class UKDrawerUITestActionGate {
    static let shared = UKDrawerUITestActionGate()
    static let releaseNotification = "com.festival.debug.drawer-action.release"

    private var pending: (() -> Void)?
    private var observesRelease = false

    /// Queues one real drawer action until the UI test has finished the native tap.
    func queue(_ action: @escaping () -> Void) {
        if !observesRelease {
            observesRelease = true
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            CFNotificationCenterAddObserver(center, nil, { _, _, _, _, _ in
                Task { @MainActor in UKDrawerUITestActionGate.shared.release() }
            }, Self.releaseNotification as CFString, nil, .deliverImmediately)
        }
        pending = action
    }

    /// Releases the action after a bounded lead that lets compositor capture start.
    private func release() {
        guard let action = pending else { return }
        pending = nil
        let raw = ProcessInfo.processInfo.environment["FST_UI_TEST_DRAWER_ACTION_DELAY"]
        guard let delay = raw.flatMap(Double.init), delay.isFinite, delay > 0 else {
            action()
            return
        }
        let nanoseconds = UInt64(min(delay, 2) * 1_000_000_000)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: nanoseconds)
            action()
        }
    }
}
#endif

// MARK: - Chrome actions

extension UKRootViewController: UKChromeActions {
    func chromeOpenDrawer() {
        performDrawerUIAction { [weak self] in self?.openDrawer() }
    }
    func chromeOpenNotifications() { presentNotifications(revealsRouteWithDismissal: !floatsPageTools) }
    func chromePressProfile() { pressProfileButton() }
    var chromeSession: FestivalSession { session }
    var chromeLayout: DeviceLayout { layout }
    /// Page tools float above a horizontal tab bar (never the iPad flyout).
    var chromeFloatsPageTools: Bool { floatsPageTools }
    var chromeIsSlabPhone: Bool { isSlabPhone }
}

// MARK: - Installing and refreshing

nonisolated(unsafe) private var accountOnlyKey: UInt8 = 0

extension UKRootViewController {
    /// Whether page tools float above the tab bar in this window.
    var floatsPageTools: Bool {
        UKFloatingPageToolsView.floats(in: layout, flyout: presentation.navigation == .flyout)
    }

    /// The device is a phone; hosted tests may simulate compact iPad chrome.
    var deviceIsPhone: Bool { deviceIsPhoneOverride ?? !FestivalLaunch.supportsSidebar }

    /// Whether this window is a standard-pose, single-screen iPhone.
    var isSlabPhone: Bool {
        SlabPhoneChrome.applies(
            floatsPageTools: floatsPageTools, pose: layout.pose, isPhone: deviceIsPhone
        )
    }

    /// Which edge hosts the unified reusable page-tools row in this window.
    var pageToolsRowEdge: PageToolsRowEdge {
        PageToolsRowPolicy.rowEdge(
            pose: layout.pose,
            hasBottomTabBar: !tabsHidden && !layout.sectionChrome.isVerticalBar
        )
    }

    /// Whether this window presents custom page tools in the reusable page-tools row.
    var pageToolsUseFloatingRow: Bool { true }

    /// The page on top of the selected section's frontmost pane.
    var frontPage: UIViewController? {
        guard !searchActive, let stack = stacks[selected] else { return nil }
        if stack.isDetailOpen, let top = stack.trailing?.topViewController { return top }
        return stack.leading.topViewController
    }

    /// The tools a page offers, in row order.
    func tools(of page: UIViewController?) -> [UKPageTool] {
        guard let provider = page as? UKPageToolsProviding,
              provider.ukChromeRevealGate?.isRevealed != false else { return [] }
        return provider.ukPageTools.sorted { $0.order < $1.order }
    }

    private func barToolItems(of page: UIViewController) -> [UIBarButtonItem] {
        let provider = page as? UKPageToolsProviding
        return tools(of: page).filter {
            PageToolsRowPolicy.destination(
                floatsAboveTabBar: floatsPageTools,
                verticalBar: layout.sectionChrome.isVerticalBar,
                staysInBar: provider?.ukToolsStayInBar ?? false,
                prefersBottomRail: $0.verticalBarPlacement == .bottomRail,
                slabPhone: isSlabPhone,
                flyout: presentation.navigation == .flyout
            ) == .bar
        }.map(\.item)
    }

    /// The reusable row's tools: every visible pane's, once each (page-tools-and-nav-chrome
    /// R30, split-panes R8). When both panes offer a tool, by identifier or spoken name, the
    /// frontmost page's instance wins.
    func visibleRowTools() -> [UKPageTool] {
        guard let front = frontPage else { return [] }
        guard let stack = stacks[selected], stack.isDetailOpen, stack.showsSideBySidePages else {
            return rowTools(of: front)
        }
        // A list pane that is changing pages adds its new page's tools once it settles.
        let leadingMoves = isFloatingToolsTransitioning && stack.leading.transitionCoordinator != nil
        let pages = stack.chromePages.filter { !leadingMoves || $0.navigationController !== stack.leading }
        var seen: Set<String> = []
        let merged = pages.flatMap { rowTools(of: $0) }.reversed().filter { tool in
            let names = [
                tool.item.accessibilityIdentifier.map { "id:\($0)" },
                (tool.item.accessibilityLabel ?? tool.item.title).map { "name:\($0)" },
            ].compactMap { $0 }.filter { !$0.hasSuffix(":") }
            guard seen.isDisjoint(with: names) else { return false }
            seen.formUnion(names)
            return true
        }
        return merged.reversed().enumerated()
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element)
    }

    private func rowTools(of page: UIViewController?) -> [UKPageTool] {
        guard let page else { return [] }
        let provider = page as? UKPageToolsProviding
        return tools(of: page).filter {
            PageToolsRowPolicy.destination(
                floatsAboveTabBar: floatsPageTools,
                verticalBar: layout.sectionChrome.isVerticalBar,
                staysInBar: provider?.ukToolsStayInBar ?? false,
                prefersBottomRail: $0.verticalBarPlacement == .bottomRail,
                slabPhone: isSlabPhone,
                flyout: presentation.navigation == .flyout
            ) == .floatingRow
        }.map { tool in
            var tool = tool
            tool.owner = ObjectIdentifier(page)
            return tool
        }
    }

    private func barTools(of page: UIViewController) -> [UIBarButtonItem] {
        let provider = page as? UKPageToolsProviding
        let pinned = provider?.ukPinnedBarItems ?? []
        let vertical = layout.sectionChrome.isVerticalBar
        return (vertical ? [] : pinned) + barToolItems(of: page)
    }

    /// Rail actions supplement native Back or follow an explicit split Back/Close.
    private func placeLeadingRailItems(_ items: [UIBarButtonItem], on page: UIViewController) {
        UKRootChrome.installLeadingRailItems(items, on: page)
    }

    /// The one action group for the visible pages. When both panes offer the same
    /// tool, its frontmost instance acts on the detail rather than the list behind it.
    private func chromeItems(for stack: UKSectionStack) -> [UIBarButtonItem] {
        var identifiers: Set<String> = []
        let visible = stack.chromePages.flatMap { barTools(of: $0) }
        let unique = visible.reversed().filter { item in
            let key: String
            if let identifier = item.accessibilityIdentifier, !identifier.isEmpty {
                key = "accessibility:\(identifier)"
            } else if #available(iOS 26.0, *), let identifier = item.identifier {
                key = "system:\(identifier)"
            } else {
                key = "object:\(ObjectIdentifier(item))"
            }
            return identifiers.insert(key).inserted
        }
        return Array(unique.reversed())
    }

    /// The one leading group for the display-edge item. Split close transitions keep the
    /// outgoing detail owner long enough to adopt this same final plan.
    private func leadingRailItems(for stack: UKSectionStack) -> [UIBarButtonItem] {
        guard layout.sectionChrome.isVerticalBar else { return [] }
        var identifiers: Set<String> = []
        let visible = stack.chromePages.flatMap { page in
            (page as? UKPageToolsProviding)?.ukPinnedBarItems ?? []
        }
        return Array(visible.reversed().filter { item in
            let key = item.accessibilityIdentifier ?? item.title ?? "\(ObjectIdentifier(item))"
            return identifiers.insert(key).inserted
        }.reversed())
    }

    /// Installs one window-chrome plan for a section stack. During a side-by-side split,
    /// the trailing page is the native display-edge owner; the placeholder can own Settings.
    func refreshChrome(for stack: UKSectionStack) {
        refreshChrome(for: stack, animation: .none)
    }

    /// Installs chrome for one stack, animating only when that stack owns the visible account.
    ///
    /// - Parameters:
    ///   - stack: The stack whose chrome changed.
    ///   - animation: The reason for this install.
    func refreshChrome(for stack: UKSectionStack, animation: UKChromeAnimation) {
        guard let owner = stack.chromeOwner, let windowPage = stack.chromeWindowPage else { return }
        stack.clearChrome(except: owner)
        placeLeadingRailItems(leadingRailItems(for: stack), on: owner)
        let provider = windowPage as? UKPageToolsProviding
        UKRootChrome.install(
            on: owner, actions: self, drawer: stack.chromeShowsDrawer,
            pageItems: chromeItems(for: stack),
            forwardsPageItems: stack.showsSideBySidePages,
            showsNotifications: provider?.ukShowsNotifications ?? true, animation: animation
        )
        chromeOwners.setObject(owner, forKey: stack)
        chromeControllers.add(owner)
    }

    /// The stack that contains a controller, including before a child has entered the
    /// UIKit parent hierarchy.
    private func stack(containing controller: UIViewController) -> UKSectionStack? {
        if let stack = controller.ukSectionStack { return stack }
        return stacks.values.first { $0.owns(controller) }
    }

    /// Publishes and positions the visible pages' reusable tools, or clears the row.
    func updateFloatingTools() {
        guard isViewLoaded else { return }
        #if DEBUG
        if let mirror = pageMenuMirror {
            if drawer == nil { view.bringSubviewToFront(mirror) }
            mirror.update(self)
        }
        #endif
        let edge = pageToolsRowEdge
        shellState.pageToolsRowEdge = edge
        let page = frontPage
        let tools = visibleRowTools()
        let style = UKPageToolAppearance.rowStyle(
            for: layout.sectionChrome,
            edge: edge,
            pose: layout.pose
        )
        let controlHeight = style.metrics.controlHeight
        floatingTools.configure(
            controlHeight: controlHeight,
            surface: style.surface,
            spacing: style.metrics.spacing,
            allowsTitles: !traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        )
        shellState.hasVerticalBottomTools = layout.sectionChrome.isVerticalBar
            && !tools.isEmpty
            && !searchActive
        shellState.hasBottomRowTools = edge == .bottom && !tools.isEmpty && !searchActive
        placeFloatingToolsInSelectedStack()
        let hostedOutsideTabs = floatingTools.superview === view
        let covered = searchActive || (drawer != nil && hostedOutsideTabs)
        floatingTools.update(tools: tools, scope: page, covered: covered)
        floatingTools.isHidden = tools.isEmpty
        let locked = covered || isFloatingToolsTransitioning
        floatingTools.isUserInteractionEnabled = !locked
        floatingTools.accessibilityElementsHidden = locked || tools.isEmpty
        if edge == .top {
            for stack in stacks.values {
                setBottomReserve(0, on: stack)
                setBottomReserve(0, on: stack.trailing)
            }
            applyTopReserve(!tools.isEmpty ? FloatingPageToolsFit.topRowReserve(controlHeight: controlHeight) : 0, to: page)
        } else {
            applyTopReserve(0, to: nil)
            updateBottomToolsReserve()
        }
        refreshFloatingToolsScrollEdge()
    }

    /// Routes the selected page's pure occlusion boundary to its owning pane.
    func updateBottomToolsReserve() {
        guard isViewLoaded, pageToolsRowEdge == .bottom else { return }
        let style = UKPageToolAppearance.rowStyle(for: layout.sectionChrome, edge: .bottom, pose: layout.pose)
        let reserve = BottomChromeSpacing.shellBottomReserve(
            hasBottomTools: shellState.hasBottomRowTools,
            isVerticalBar: layout.sectionChrome.isVerticalBar,
            controlHeight: style.metrics.controlHeight,
            baseSafeAreaBottom: view.safeAreaInsets.bottom
        )
        for (section, stack) in stacks {
            let stackReserve = section == selected ? reserve : 0
            let sideBySide = stack.showsSideBySidePages
            setBottomReserve(sideBySide ? 0 : stackReserve, on: stack)
            setBottomReserve(sideBySide ? stackReserve : 0, on: stack.trailing)
        }
    }

    /// Keeps the canonical native scroll-edge fade bound to the front page's active
    /// scroller whenever the reusable page-tools row is visible (scroll-edge R1/R6).
    func refreshFloatingToolsScrollEdge() {
        let edge = pageToolsRowEdge
        let page = frontPage
        let tools = visibleRowTools()
        let activeScrollView: UIScrollView? = if !tools.isEmpty, !searchActive, let page {
            page.contentScrollView(for: .top) ?? page.contentScrollView(for: .bottom)
        } else {
            nil
        }
        guard activeScrollView !== floatingToolsScrollView
            || (activeScrollView != nil
                && (floatingToolsBottomEdge == nil || floatingToolsScrollEdge != edge)) else {
            return
        }
        floatingToolsBottomEdge = nil
        floatingToolsScrollView = activeScrollView
        if let activeScrollView {
            if edge == .top {
                floatingToolsBottomEdge = UKScrollEdge(
                    scrollView: activeScrollView,
                    topOverlays: floatingTools
                )
            } else {
                floatingToolsBottomEdge = UKScrollEdge(
                    scrollView: activeScrollView,
                    bottomOverlays: floatingTools
                )
            }
        }
        floatingToolsScrollEdge = activeScrollView == nil ? nil : edge
    }

    /// Keeps the reusable tools in the active tab's content at its resolved accessibility
    /// edge. UIKit can temporarily detach the tab during an identity change, so constraints
    /// must live with the tool's host, not span to the shell.
    func placeFloatingToolsInSelectedStack() {
        let root: UIView = view
        let stack = !visibleRowTools().isEmpty && !searchActive
            ? stacks[selected]?.viewIfLoaded : nil
        let host = stack.flatMap { $0.isDescendant(of: root) ? $0 : nil } ?? root
        guard floatingTools.superview !== host else {
            positionFloatingTools()
            return
        }
        NSLayoutConstraint.deactivate(floatingConstraints)
        if let drawerView = drawer?.view, host === root, drawerView.superview === root {
            host.insertSubview(floatingTools, belowSubview: drawerView)
        } else {
            host.addSubview(floatingTools)
        }
        let top = floatingTools.topAnchor.constraint(equalTo: host.topAnchor)
        let bottom = floatingTools.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        floatingTop = top
        floatingBottom = bottom
        // Span the active column so the native scroll-edge interaction covers the
        // full scrolling width, while `UKFloatingPageToolsView.point(inside:with:)` keeps
        // empty space to the left of the buttons pass-through for scrolling (scroll-edge R11).
        let leading = floatingTools.leadingAnchor.constraint(
            equalTo: host.safeAreaLayoutGuide.leadingAnchor,
            constant: FloatingPageToolsFit.margin
        )
        leading.priority = UILayoutPriority(999)
        let trailing = floatingTools.trailingAnchor.constraint(
            equalTo: host.safeAreaLayoutGuide.trailingAnchor,
            constant: -FloatingPageToolsFit.margin
        )
        floatingLeading = leading
        floatingTrailing = trailing
        floatingConstraints = [trailing, leading, top, bottom]
        NSLayoutConstraint.activate([trailing, leading])
        positionFloatingTools()
    }

    /// Positions the row beneath navigation chrome or above the active bottom controls. The
    /// Duo vertical rail keeps its Search-button alignment, while a horizontal tab bar never
    /// minimizes and retains its expanded measurement through tab-switch transitions (#710).
    func positionFloatingTools() {
        guard let host = floatingTools.superview else { return }
        let edge = pageToolsRowEdge
        floatingTop?.isActive = edge == .top
        floatingBottom?.isActive = edge == .bottom
        let column = frontPage?.ukResolvedContentColumn ?? .standard
        let hostSafeFrame = host.safeAreaLayoutGuide.layoutFrame
        let direction: LayoutDirection =
            host.effectiveUserInterfaceLayoutDirection == .rightToLeft
            ? .rightToLeft : .leftToRight
        var padding = (leading: column.leading, trailing: column.trailing)
        var availableWidth = max(
            0,
            hostSafeFrame.width - padding.leading - padding.trailing
        )

        // A pane that is sliding out no longer overlaps the page: `intersection` is then
        // `CGRect.null`, whose infinite edges Auto Layout rejects with an exception.
        var paneFrame = CGRect.null
        if let stack = stacks[selected],
           stack.showsSideBySidePages,
           let trailing = stack.trailing?.viewIfLoaded {
            paneFrame = trailing.convert(trailing.bounds, to: host)
                .intersection(hostSafeFrame)
        }

        if !paneFrame.isNull {
            if direction == .leftToRight {
                padding.leading = paneFrame.minX - hostSafeFrame.minX + column.leading
                padding.trailing = hostSafeFrame.maxX - paneFrame.maxX + column.trailing
            } else {
                padding.leading = hostSafeFrame.maxX - paneFrame.maxX + column.leading
                padding.trailing = paneFrame.minX - hostSafeFrame.minX + column.trailing
            }
            availableWidth = max(
                0,
                paneFrame.width - column.leading - column.trailing
            )
        } else if let hinge = BottomSearchFieldPlacement.pageHinge(for: layout),
                  let window = host.window {
            let safeWindowFrame = host.convert(hostSafeFrame, to: window)
            let container = column.container(
                safeWindowFrame,
                layoutDirection: direction
            )
            padding = column.safeAreaPadding(
                from: BottomSearchFieldPlacement.horizontalPadding(
                    container: container,
                    hinge: hinge,
                    layoutDirection: direction
                )
            )
            availableWidth = max(
                0,
                hostSafeFrame.width - padding.leading - padding.trailing
            )
        }

        floatingTools.availableRowWidth = availableWidth
        if floatingLeading?.constant != padding.leading {
            floatingLeading?.constant = padding.leading
        }
        if floatingTrailing?.constant != -padding.trailing {
            floatingTrailing?.constant = -padding.trailing
        }

        if edge == .top {
            let stack = stacks[selected]
            let nav = frontPage?.navigationController
                ?? (stack?.isDetailOpen == true ? stack?.trailing : stack?.leading)
            let navBarMaxY: CGFloat
            if let nav, nav.isViewLoaded, nav.navigationBar.superview != nil {
                navBarMaxY = nav.navigationBar.convert(nav.navigationBar.bounds, to: host).maxY
            } else {
                navBarMaxY = host.safeAreaInsets.top
            }
            if floatingTop?.constant != navBarMaxY {
                floatingTop?.constant = navBarMaxY
            }
            return
        }

        if layout.sectionChrome.isVerticalBar {
            let controlHeight = UKPageToolAppearance.rowStyle(
                for: layout.sectionChrome
            ).metrics.controlHeight
            let controlTop = BottomChromeSpacing.railRowControlTop(
                windowBottom: view.bounds.maxY, controlHeight: controlHeight
            )
            let rowBottom = controlTop + controlHeight + FloatingPageToolsFit.verticalPadding
            let hostY = view.convert(
                CGPoint(x: view.bounds.midX, y: rowBottom), to: host
            ).y
            let constant = hostY - host.bounds.maxY
            if floatingBottom?.constant != constant { floatingBottom?.constant = constant }
            updateBottomToolsReserve()
            return
        }
        let y: CGFloat
        if !tabsHidden {
            let barFrame = tabs.tabBar.frame
            let bar = barFrame.width > barFrame.height ? max(barFrame.height, 0) : 0
            let inset = tabs.selectedViewController?.view.safeAreaInsets.bottom ?? 0
            expandedBarInset = max(
                expandedBarInset,
                inset - (stacks[selected]?.additionalSafeAreaInsets.bottom ?? 0)
            )
            let height = max(bar, expandedBarInset)
            y = view.bounds.maxY - max(height, view.safeAreaInsets.bottom)
        } else {
            y = view.bounds.maxY - view.safeAreaInsets.bottom
        }
        let constant = view.convert(CGPoint(x: view.bounds.midX, y: y), to: host).y - host.bounds.maxY
        if floatingBottom?.constant != constant { floatingBottom?.constant = constant }
        updateBottomToolsReserve()
    }

    /// Applies the reusable top-row reserve without moving the navigation bar.
    ///
    /// - Parameters:
    ///   - reserve: Extra safe-area space required by the row.
    ///   - page: The front page that should reserve the space.
    private func applyTopReserve(_ reserve: CGFloat, to page: UIViewController?) {
        if let previous = topReservedPage, previous !== page {
            let coordinator = previous.navigationController?.transitionCoordinator
            if hasAnyFloatingToolsTransition || coordinator != nil {
                deferredTopReserveRelease.add(previous)
                if !hasAnyFloatingToolsTransition, let coordinator {
                    coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                        guard let self, !self.hasAnyFloatingToolsTransition else { return }
                        self.releaseDeferredTopReserves()
                    }
                }
            } else {
                previous.additionalSafeAreaInsets.top = 0
            }
            topReservedPage = nil
        }
        guard let page else { return }
        let oldReserve = page.additionalSafeAreaInsets.top
        if abs(oldReserve - reserve) > 0.5 {
            let scroller = page.contentScrollView(for: .top)
                ?? page.contentScrollView(for: .bottom)
            let wasAtTop = scroller.map {
                abs($0.contentOffset.y + $0.adjustedContentInset.top) <= 1.5
            } ?? false
            page.additionalSafeAreaInsets.top = reserve
            if wasAtTop, let scroller {
                if page.isViewLoaded, page.view.window != nil {
                    page.view.layoutIfNeeded()
                    scroller.contentOffset.y = -scroller.adjustedContentInset.top
                } else {
                    scroller.contentOffset.y -= reserve - oldReserve
                }
            }
        }
        topReservedPage = reserve > 0 ? page : nil
    }

    /// Releases outgoing pages retained to avoid changing their top safe area mid-slide.
    func releaseDeferredTopReserves() {
        for page in deferredTopReserveRelease.allObjects where page !== topReservedPage {
            page.additionalSafeAreaInsets.top = 0
        }
        deferredTopReserveRelease.removeAllObjects()
    }

    /// Updates only the vertical reserve on a shell stack or pane.
    private func setBottomReserve(_ reserve: CGFloat, on controller: UIViewController?) {
        guard let controller else { return }
        guard abs(controller.additionalSafeAreaInsets.bottom - reserve) > 0.5 else { return }
        controller.additionalSafeAreaInsets.bottom = reserve
    }

    /// The drawer button, page tools and account group on a section root.
    ///
    /// - Parameters:
    ///   - controller: The section root screen.
    ///   - animation: The reason for this install.
    func installRootChrome(on controller: UIViewController, animation: UKChromeAnimation = .none) {
        chromeControllers.add(controller)
        if let stack = stack(containing: controller) {
            refreshChrome(for: stack, animation: animation)
            return
        }
        let provider = controller as? UKPageToolsProviding
        placeLeadingRailItems(
            layout.sectionChrome.isVerticalBar ? provider?.ukPinnedBarItems ?? [] : [],
            on: controller
        )
        UKRootChrome.install(
            on: controller, actions: self, drawer: true,
            pageItems: barTools(of: controller),
            showsNotifications: provider?.ukShowsNotifications ?? true, animation: animation
        )
    }

    /// The account group (and the page's tools) on a pushed page.
    ///
    /// - Parameters:
    ///   - controller: The page.
    ///   - animation: The reason for this install.
    func installAccountChrome(on controller: UIViewController, animation: UKChromeAnimation = .none) {
        chromeControllers.add(controller)
        if let stack = stack(containing: controller) {
            refreshChrome(for: stack, animation: animation)
            return
        }
        let provider = controller as? UKPageToolsProviding
        placeLeadingRailItems(
            layout.sectionChrome.isVerticalBar ? provider?.ukPinnedBarItems ?? [] : [],
            on: controller
        )
        UKRootChrome.install(
            on: controller, actions: self, drawer: false,
            pageItems: barTools(of: controller),
            showsNotifications: provider?.ukShowsNotifications ?? true, animation: animation
        )
        objc_setAssociatedObject(controller, &accountOnlyKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    /// Rebuilds every installed bar (a profile change, a fold, a new unread count).
    ///
    /// - Parameter animation: The reason for this refresh; only the visible owner may animate.
    func refreshChrome(animation: UKChromeAnimation = .none) {
        let selectedStack = searchActive ? nil : stacks[selected]
        for stack in stacks.values where stack.isViewLoaded {
            refreshChrome(for: stack, animation: stack === selectedStack ? animation : .none)
        }
        for controller in chromeControllers.allObjects {
            guard stack(containing: controller) == nil else { continue }
            if objc_getAssociatedObject(controller, &accountOnlyKey) as? Bool == true {
                installAccountChrome(on: controller, animation: .none)
            } else if controller === searchController, !tabsSearchAsTab {
                UKRootChrome.install(on: controller, actions: self, drawer: true, animation: searchActive ? animation : .none)
            } else {
                installRootChrome(on: controller, animation: .none)
            }
        }
        updateFloatingTools()
    }

    /// Observation hook: re-installs bars when the selected identity or unread state changes.
    func refreshChromeFromState() {
        let player = session.selectedPlayer
        _ = session.selectionRevision
        _ = player?.accountId
        _ = player?.displayName
        _ = session.selectedBand?.id
        _ = session.notificationsCenter.state
        _ = session.notificationsCenter.unreadBadgeCount(forAccount: player?.accountId)
        guard isViewLoaded else { return }
        refreshChrome(animation: .accountTransition)
    }

    /// Refresh the bell on selection, a new publication, or a return from the background.
    func refreshNotifications() {
        let enabled = UserDefaults.standard.object(forKey: ExperimentalRanks.storageKey) as? Bool
            ?? ExperimentalRanks.defaultValue
        let center = session.notificationsCenter
        let session = session
        center.prepareForSelection(session.selectedPlayer)
        refreshTask?.cancel()
        refreshTask = Task { @MainActor in
            center.setExperimentalRanks(enabled)
            await center.refresh(session: session)
        }
    }

    // MARK: Drawer

    /// Lets a rendered journey gate a real drawer action until its native tap returns;
    /// normal launches run immediately.
    private func performDrawerUIAction(_ action: @escaping () -> Void) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["FST_UI_TEST_DRAWER_ACTION_GATE"] == "1" {
            UKDrawerUITestActionGate.shared.queue(action)
            return
        }
        if let raw = ProcessInfo.processInfo.environment["FST_UI_TEST_DRAWER_ACTION_DELAY"],
           let delay = Double(raw), delay.isFinite, delay > 0 {
            let nanoseconds = UInt64(min(delay, 2) * 1_000_000_000)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: nanoseconds)
                action()
            }
            return
        }
        #endif
        action()
    }

    /// Opens the drawer (iPhone) or flyout (iPad regular width, Duo).
    ///
    /// - Parameter animated: Whether the open sequence runs.
    func openDrawer(animated: Bool) {
        if let closing = drawer {
            // Tapped again while it slides shut: reverse the close, as SwiftUI's drawer does.
            guard closing.isClosing else { return }
            closing.reopen()
            shellState.drawerPresented = true
            tabs.view.accessibilityElementsHidden = true
            edgeSwipe?.isEnabled = false
            return
        }
        let flyout = presentation.navigation == .flyout
        let reduce = UIAccessibility.isReduceMotionEnabled || UKSettings.bool("fst.accessibility.reduceMotion", default: false)
        let panel = UKDrawerViewController(
            session: session, layout: { [weak self] in self?.layout ?? .standardPhone }, visibleSections: sections,
            hideShop: UKSettings.bool("fst.settings.hideShop", default: false), selected: selected,
            topRoute: stacks[selected]?.topRoute, showsSearch: flyout, searchActive: searchActive,
            closesOnEscape: flyout || layout.pose != .standard,
            footerScrolls: flyout || layout.pose != .standard, slides: !reduce,
            onIntent: { [weak self] intent in self?.handleDrawer(intent) },
            onClose: { [weak self] in
                self?.performDrawerUIAction { [weak self] in self?.dismissDrawer() }
            },
            onReopen: { [weak self] in self?.openDrawer() },
            onDismissed: { [weak self] in self?.drawerDismissed() }
        )
        addChild(panel)
        panel.view.frame = view.bounds
        panel.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(panel.view)
        panel.didMove(toParent: self)
        drawer = panel
        shellState.drawerPresented = true
        // The page behind the open drawer leaves the accessibility tree.
        tabs.view.accessibilityElementsHidden = true
        updateFloatingTools()
        edgeSwipe?.isEnabled = false
        if animated { panel.animateIn() } else { panel.skipToOpen() }
    }

    /// Closes the drawer without choosing a destination (Close, scrim, Escape, VoiceOver
    /// escape): focus returns to the button that opened it.
    func dismissDrawer() {
        guard let panel = drawer, !panel.isClosing else { return }
        panel.animateOut()
        shellState.drawerPresented = false
        tabs.view.accessibilityElementsHidden = false
    }

    private func drawerDismissed() {
        guard let panel = drawer else { return }
        panel.willMove(toParent: nil)
        panel.view.removeFromSuperview()
        panel.removeFromParent()
        drawer = nil
        updateFloatingTools()
        updateEdgeSwipe()
        accessoryFocusToken += 1
        let request = AccessibilityFocusRequest(
            target: .identifier("fst.shell.drawer.open", fallbackLabel: "More"), screenChanged: false,
            token: accessoryFocusToken
        )
        focusAnchor.handled = request
        focusAnchor.schedule(request, attempt: 0)
    }

    /// The drawer follows the selection while it is open.
    func drawerReload() {
        drawer?.update(
            selected: selected, topRoute: stacks[selected]?.topRoute, searchActive: searchActive,
            visibleSections: sections, hideShop: UKSettings.bool("fst.settings.hideShop", default: false)
        )
    }

    /// Carries out a drawer intent on the root-owned navigation state.
    ///
    /// - Parameter intent: Row chosen in the drawer.
    func handleDrawer(_ intent: DrawerIntent) {
        dismissDrawer()
        switch intent {
        case let .push(route):
            if searchActive { perform(.closeSearch) }
            openRoute(route)
        case let .select(section):
            if searchActive { perform(.closeSearch) }
            if section == .shop {
                openRoute(.shop)
            } else {
                if selected != section {
                    let selection = selectSection(section)
                    syncAfterSelect(resetDeparting: selection)
                }
                stacks[section]?.popToRoot(animated: false)
            }
        case .chooseProfile:
            presentProfile()
        case .deselectProfile:
            session.deselectPlayer()
        case .openSearch:
            perform(.openSearch)
        }
    }

    private func syncAfterSelect(resetDeparting selection: UKSectionSelection? = nil) {
        shellState.selectedSection = selected
        syncTabSelection()
        if let departing = selection?.resetAfterSelection {
            stacks[departing]?.popToRoot(animated: false)
        }
    }
}
#endif
