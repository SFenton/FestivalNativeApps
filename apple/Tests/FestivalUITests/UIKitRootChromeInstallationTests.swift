#if os(iOS)
import CoreGraphics
import FestivalCore
import FestivalDesign
import SwiftUI
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalUI

@MainActor
private final class TestUKChromeActions: UKChromeActions {
    var chromeSession: FestivalSession
    var chromeLayout: DeviceLayout
    var chromeFloatsPageTools: Bool
    var chromeIsSlabPhone: Bool
    var pressedProfile = 0
    var openedNotifications = 0

    init(
        layout: DeviceLayout, floatsPageTools: Bool = false, slabPhone: Bool = false,
        session: FestivalSession? = nil
    ) {
        if let session {
            chromeSession = session
        } else {
            let suite = "fst.tests.uk-root-chrome.\(UUID().uuidString)"
            let storage = UserDefaults(suiteName: suite)!
            storage.set(
                Data("""
                {"accountId":"fixture-player-1","displayName":"Fixture Player 1"}
                """.utf8),
                forKey: SelectedPlayerIdentity.storageKey
            )
            chromeSession = FestivalSession(
                factory: { throw FestivalAPIError.invalidResource }, selectionStorage: storage
            )
        }
        chromeLayout = layout
        chromeFloatsPageTools = floatsPageTools
        chromeIsSlabPhone = slabPhone
    }

    func chromeOpenDrawer() {}
    func chromeOpenNotifications() { openedNotifications += 1 }
    func chromePressProfile() { pressedProfile += 1 }
}

@MainActor
private final class ChromeMembershipNavigationItem: UINavigationItem {
    var publications: [([String?], Bool)] = []

    override func setRightBarButtonItems(_ items: [UIBarButtonItem]?, animated: Bool) {
        publications.append(((items ?? []).map(\.accessibilityIdentifier), animated))
        super.setRightBarButtonItems(items, animated: animated)
    }
}

@MainActor
private final class ChromeMembershipController: UIViewController {
    let chromeItem = ChromeMembershipNavigationItem(title: "")
    override var navigationItem: UINavigationItem { chromeItem }
}

@MainActor
private final class HostedFloatingToolsPage: UIViewController, UKPageToolsProviding {
    lazy var revealGate = UKChromeRevealGate(owner: self)
    var ukChromeRevealGate: UKChromeRevealGate? { revealGate }
    var showsTools = true
    var extraTools: [UKPageTool] = []

    let tool = {
        let item = UIBarButtonItem(
            title: "Filter", image: UIImage(systemName: "line.3.horizontal.decrease"),
            target: nil, action: nil
        )
        item.accessibilityIdentifier = "fst.test.floating-tools.filter"
        item.accessibilityLabel = "Filter"
        return item
    }()

    var ukPageTools: [UKPageTool] {
        (showsTools ? [UKPageTool(order: 1, item: tool, verticalBarPlacement: .bottomRail)] : []) + extraTools
    }
}

@MainActor
private struct HostedFloatingToolsShell {
    let root: UKRootViewController
    let window: UIWindow
    let page: HostedFloatingToolsPage
    let stack: UKSectionStack

    static func make(
        visibleStack: Bool = false,
        section: FestivalSection? = nil,
        layout: DeviceLayout? = nil,
        size: CGSize = CGSize(width: 402, height: 874)
    ) -> HostedFloatingToolsShell {
        let root = UKRootViewController()
        root.deviceIsPhoneOverride = false
        if let layout {
            root.layoutOverride = layout
            root.layout = layout
        }
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        if visibleStack {
            window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        }
        window.rootViewController = root
        window.makeKeyAndVisible()
        root.loadViewIfNeeded()
        window.layoutIfNeeded()
        if let section { root.selected = section }

        let page = HostedFloatingToolsPage()
        let stack = UKSectionStack(section: root.selected, root: page, host: root)
        root.stacks[root.selected] = stack
        if visibleStack {
            root.tabs.setViewControllers([stack], animated: false)
            window.layoutIfNeeded()
        } else {
            root.tabs.addChild(stack)
            stack.view.frame = root.tabs.view.bounds
            stack.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            root.tabs.view.addSubview(stack.view)
            stack.didMove(toParent: root.tabs)
        }
        if layout != nil {
            stack.layoutDidChange()
            window.layoutIfNeeded()
        }
        root.updateFloatingTools()
        return HostedFloatingToolsShell(root: root, window: window, page: page, stack: stack)
    }

    func close() {
        if root.tabs.viewControllers?.contains(where: { $0 === stack }) == true {
            root.tabs.setViewControllers([], animated: false)
        } else {
            stack.willMove(toParent: nil)
            stack.view.removeFromSuperview()
            stack.removeFromParent()
        }
        window.rootViewController = nil
        window.isHidden = true
    }
}

@MainActor
private final class HostedNavigationObserver: NSObject, UINavigationControllerDelegate {
    let stack: UKSectionStack
    var willShowCount = 0
    var hadCoordinator = false

    init(stack: UKSectionStack) {
        self.stack = stack
    }

    func navigationController(
        _ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool
    ) {
        willShowCount += 1
        hadCoordinator = navigationController.transitionCoordinator != nil
        stack.navigationController(navigationController, willShow: viewController, animated: animated)
    }

    func navigationController(
        _ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool
    ) {
        stack.navigationController(navigationController, didShow: viewController, animated: animated)
    }
}

@MainActor
private final class HostedInteractivePop: NSObject, UINavigationControllerDelegate, UIViewControllerAnimatedTransitioning {
    let stack: UKSectionStack
    let interaction = UIPercentDrivenInteractiveTransition()

    init(stack: UKSectionStack) {
        self.stack = stack
    }

    func navigationController(
        _ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool
    ) {
        stack.navigationController(navigationController, willShow: viewController, animated: animated)
    }

    func navigationController(
        _ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool
    ) {
        stack.navigationController(navigationController, didShow: viewController, animated: animated)
    }

    func navigationController(
        _ navigationController: UINavigationController, animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController, to toVC: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        operation == .pop ? self : nil
    }

    func navigationController(
        _ navigationController: UINavigationController,
        interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning
    ) -> (any UIViewControllerInteractiveTransitioning)? {
        interaction
    }

    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        0.5
    }

    func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        guard let from = transitionContext.view(forKey: .from),
              let to = transitionContext.view(forKey: .to) else {
            transitionContext.completeTransition(false)
            return
        }
        let container = transitionContext.containerView
        container.insertSubview(to, belowSubview: from)
        UIView.animate(withDuration: transitionDuration(using: transitionContext)) {
            from.alpha = 0.5
        } completion: { _ in
            from.alpha = 1
            transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
        }
    }
}

/// Single owner for the selected-player account controls in each window layout.
@MainActor
@Suite("Root account chrome")
struct RootAccountChromeTests {
    @Test("Standard horizontal tab bars combine the selected account controls")
    func standardHorizontalBarsUseTheMenu() {
        let phone = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 402, height: 874), widthClass: .compact
        ))
        let compactIPad = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 375, height: 820), widthClass: .compact
        ))
        for layout in [phone, compactIPad] {
            #expect(RootAccountChrome.resolve(
                hasPlayer: true, showsNotifications: true, floatsPageTools: true,
                pose: layout.pose
            ) == .combinedMenu)
        }
    }

    @Test("Anonymous, Duo and flyout chrome keeps its existing separate controls")
    func otherLayoutsKeepSeparateControls() {
        let phone = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 402, height: 874), widthClass: .compact
        ))
        let folded = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 466, height: 678), widthClass: .compact,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            verticalBarEdge: .trailing, hinge: .closed
        ))
        let innerPortrait = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
        ))
        let flyout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 1180, height: 820), widthClass: .regular, usesSidebarShell: true
        ))

        #expect(RootAccountChrome.resolve(
            hasPlayer: false, showsNotifications: true, floatsPageTools: true,
            pose: phone.pose
        ) == .separate(bell: false, inAccountPill: true))
        #expect(RootAccountChrome.resolve(
            hasPlayer: true, showsNotifications: true, floatsPageTools: false,
            pose: folded.pose
        ) == .separate(bell: true, inAccountPill: false))
        #expect(RootAccountChrome.resolve(
            hasPlayer: true, showsNotifications: true, floatsPageTools: true,
            pose: innerPortrait.pose
        ) == .separate(bell: true, inAccountPill: true))
        #expect(RootAccountChrome.resolve(
            hasPlayer: true, showsNotifications: true, floatsPageTools: false,
            pose: flyout.pose
        ) == .separate(bell: true, inAccountPill: false))
        #expect(RootAccountChrome.resolve(
            hasPlayer: true, showsNotifications: false, floatsPageTools: true,
            pose: phone.pose
        ) == .separate(bell: false, inAccountPill: false))
    }

    @Test("Avatar fill follows the resolved account mode")
    func avatarFillUsesResolvedMode() {
        #expect(RootAccountChrome.combinedMenu.avatarFillsItem)
        #expect(!RootAccountChrome.separate(bell: true, inAccountPill: true).avatarFillsItem)
        #expect(RootAccountChrome.separate(bell: true, inAccountPill: false).avatarFillsItem)
    }
}

@MainActor
@Suite("UIKit Duo rail installation", .serialized)
struct UIKitRootChromeInstallationTests {
    private static let folded = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 466, height: 678), widthClass: .compact,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
        verticalBarEdge: .trailing, hinge: .closed
    ))

    @Test("The shell's pure reserve follows root safe-area changes without moving the rail button")
    func pureBottomReserveTracksRootSafeArea() throws {
        let host = HostedFloatingToolsShell.make(visibleStack: false, layout: Self.folded, size: CGSize(width: 466, height: 678))
        defer { host.close() }
        let root = host.root
        host.stack.willMove(toParent: nil)
        host.stack.view.removeFromSuperview()
        host.stack.removeFromParent()
        root.addChild(host.stack)
        root.view.addSubview(host.stack.view)
        host.stack.didMove(toParent: root)
        host.page.revealGate.revealIfReady(true, animated: false)
        for safe: CGFloat in [0, 34, 21, 20, 34] {
            root.additionalSafeAreaInsets.bottom = safe
            root.viewSafeAreaInsetsDidChange()
            root.updateFloatingTools()
            root.positionFloatingTools()
            for _ in 0..<3 {
                host.stack.view.setNeedsLayout()
                host.stack.view.layoutIfNeeded()
                host.window.layoutIfNeeded()
            }
            let button = try #require(button(identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools))
            let frame = button.convert(button.bounds, to: host.window)
            let expected = BottomChromeSpacing.shellBottomReserve(
                hasBottomTools: true, isVerticalBar: true, controlHeight: 48, baseSafeAreaBottom: safe
            )
            #expect(abs(frame.minY - (host.window.bounds.maxY - 72)) <= 0.5)
            #expect(abs(host.stack.additionalSafeAreaInsets.bottom - expected) <= 0.5)
            let stackBottom = host.stack.view.convert(host.stack.view.safeAreaLayoutGuide.layoutFrame, to: host.window).maxY
            #expect(abs(stackBottom - frame.minY) <= 0.5, "safe=\(safe), stack safe=\(host.stack.view.safeAreaInsets.bottom), stack frame=\(host.stack.view.frame), stack bottom=\(stackBottom), button top=\(frame.minY)")
        }
    }

    @Test("Only an open trailing pane receives the bottom reserve; top-edge poses keep zero")
    func bottomReserveRoutesToOwningPane() throws {
        let host = HostedFloatingToolsShell.make(
            visibleStack: false, section: .rivals, layout: Self.unfoldedLandscape, size: CGSize(width: 951, height: 669)
        )
        defer { host.close() }
        let root = host.root
        root.additionalSafeAreaInsets.bottom = 34
        host.page.revealGate.revealIfReady(true, animated: false)
        let route = AppRoute.rivalDetail(rivalId: "r0", name: "Rival", scope: nil)
        let detail = HostedFloatingToolsPage()
        detail.ukRoute = route
        detail.revealGate.revealIfReady(true, animated: false)
        host.stack.leading.setViewControllers([host.page, detail], animated: false)
        host.stack.reshape(path: [route], animated: false)
        host.window.layoutIfNeeded()
        let trailing = try #require(host.stack.trailing)
        root.updateFloatingTools()
        #expect(host.stack.showsSideBySidePages)
        #expect(host.stack.additionalSafeAreaInsets.bottom == 0)
        #expect(trailing.additionalSafeAreaInsets.bottom == 38)

        let board = UKBoardView(
            gateKey: "leading-anchor", isLoading: false, spinnerLabel: "Rankings",
            spinnerIdentifier: nil, retainsFrame: false, shell: root.shellState
        )
        board.translatesAutoresizingMaskIntoConstraints = false
        host.page.view.addSubview(board)
        NSLayoutConstraint.activate([
            board.leadingAnchor.constraint(equalTo: host.page.view.leadingAnchor),
            board.trailingAnchor.constraint(equalTo: host.page.view.trailingAnchor),
            board.topAnchor.constraint(equalTo: host.page.view.topAnchor),
            board.bottomAnchor.constraint(equalTo: host.page.view.bottomAnchor),
        ])
        let pager = UKRankingsPagerView(idPrefix: "fst.leading-anchor", shell: root.shellState)
        pager.show(RankingsPagerState(page: 1, totalPages: 3))
        board.installPagerChrome(pager, top: 8).forEach { board.chrome.addArrangedSubview($0) }
        board.alignsToSearchRow = true
        host.window.layoutIfNeeded()
        let pagerFrame = pager.convert(pager.bounds, to: host.window)
        #expect(abs(pagerFrame.midY - BottomSearchFieldPlacement.railSearchButtonCenter(windowBottom: host.window.bounds.maxY)) <= 1)

        root.layout = .standardPhone
        root.tabsHidden = false
        root.updateFloatingTools()
        #expect(host.stack.additionalSafeAreaInsets.bottom == 0)
        #expect(trailing.additionalSafeAreaInsets.bottom == 0)
    }

    @Test("An open split offers both panes' tools once, and a shared tool acts on the detail")
    func splitRowOffersEveryVisiblePanesTools() throws {
        let host = HostedFloatingToolsShell.make(
            visibleStack: false, section: .rivals, layout: Self.unfoldedLandscape, size: CGSize(width: 951, height: 669)
        )
        defer { host.close() }
        let root = host.root
        func tool(_ id: String, _ name: String, order: Int, menu: UIMenu? = nil) -> UKPageTool {
            let item = UIBarButtonItem(title: name, image: UIImage(systemName: "map"), primaryAction: nil, menu: menu)
            item.accessibilityIdentifier = id
            item.accessibilityLabel = name
            return UKPageTool(order: order, item: item, verticalBarPlacement: .bottomRail)
        }
        // Equal rows on purpose: only the page tells the two menus apart.
        func menu() -> UIMenu { UIMenu(title: "Rank By", children: [UIAction(title: "Total") { _ in }]) }
        let listMenu = menu(), detailMenu = menu()
        host.page.showsTools = false
        host.page.extraTools = [
            tool("fst.test.rank", "Rank By", order: 10, menu: listMenu),
            tool("fst.test.paths", "Paths", order: 20),
            tool("fst.quick-links.open", "Quick Links", order: 90),
        ]
        host.page.revealGate.revealIfReady(true, animated: false)
        root.updateFloatingTools()
        #expect(button(identifiedBy: "fst.test.rank", in: root.floatingTools)?.menu?.identifier == listMenu.identifier)

        let route = AppRoute.rivalDetail(rivalId: "r0", name: "Rival", scope: nil)
        let detail = HostedFloatingToolsPage()
        detail.ukRoute = route
        detail.showsTools = false
        detail.extraTools = [
            tool("fst.test.band-size", "Band Size", order: 10),
            tool("fst.test.rank", "Rank By", order: 20, menu: detailMenu),
        ]
        detail.revealGate.revealIfReady(true, animated: false)
        host.stack.leading.setViewControllers([host.page, detail], animated: false)
        host.stack.reshape(path: [route], animated: false)
        host.window.layoutIfNeeded()
        root.updateFloatingTools()
        try #require(host.stack.showsSideBySidePages)
        #expect(root.visibleRowTools().map(\.item.accessibilityIdentifier) == [
            "fst.test.band-size", "fst.test.paths", "fst.test.rank", "fst.quick-links.open",
        ])
        #expect(button(identifiedBy: "fst.test.rank", in: root.floatingTools)?.menu?.identifier == detailMenu.identifier)
        #expect(button(identifiedBy: "fst.test.paths", in: root.floatingTools)?.accessibilityLabel == "Paths")

        // The same row on the detail alone, then an equal tool from the list page: a kept
        // button must still act on the page now offering it.
        detail.extraTools = [tool("fst.test.rank", "Rank By", order: 10, menu: detailMenu)]
        host.page.extraTools = [tool("fst.test.rank", "Rank By", order: 10, menu: listMenu)]
        root.updateFloatingTools()
        #expect(button(identifiedBy: "fst.test.rank", in: root.floatingTools)?.menu?.identifier == detailMenu.identifier)
        detail.extraTools = []
        root.updateFloatingTools()
        #expect(button(identifiedBy: "fst.test.rank", in: root.floatingTools)?.menu?.identifier == listMenu.identifier)
    }

    @Test("The Go menu numbers the visible destinations and lists hidden ones without a shortcut")
    func goMenuNumbersVisibleDestinations() throws {
        func digits(_ visible: [FestivalSection]) throws -> [String: String] {
            let list = try #require(UKMenuBar.goMenu(visible: visible).children.compactMap { $0 as? UIMenu }.first)
            #expect(list.children.count >= 7, "hidden destinations stay listed")
            return Dictionary(uniqueKeysWithValues: list.children.compactMap { $0 as? UIKeyCommand }.compactMap { command in
                (command.propertyList as? String).flatMap { raw in command.input.map { (raw, $0) } }
            })
        }
        #expect(try digits([.songs, .leaderboards, .settings]) == [
            FestivalSection.songs.rawValue: "1", FestivalSection.leaderboards.rawValue: "2",
            FestivalSection.settings.rawValue: "3",
        ])
        #expect(try digits([.songs, .suggestions, .statistics, .rivals, .leaderboards, .settings])[
            FestivalSection.leaderboards.rawValue] == "5")
    }

    @Test("Regular iPad flyout reserves 52 points and never publishes a vertical rail row")
    func flyoutBottomReserveUsesNonRailMetrics() {
        let layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 1180, height: 820), widthClass: .regular, usesSidebarShell: true
        ))
        let host = HostedFloatingToolsShell.make(visibleStack: false, layout: layout, size: CGSize(width: 1180, height: 820))
        defer { host.close() }
        let root = host.root
        root.tabsHidden = true
        root.presentation = ShellPresentation.resolve(layout: layout, usesSidebarShell: true, persistentSidebar: false)
        host.page.revealGate.revealIfReady(true, animated: false)
        root.updateFloatingTools()
        #expect(host.stack.additionalSafeAreaInsets.bottom == 52)
        #expect(root.shellState.hasBottomRowTools)
        #expect(!root.shellState.hasVerticalBottomTools)
    }

    @Test("Duo bottom-rail tools publish their presence and leave the native bar")
    func duoBottomToolsPublishPresence() throws {
        let host = HostedFloatingToolsShell.make()
        defer { host.close() }
        host.page.revealGate.revealIfReady(true, animated: false)
        host.root.layout = Self.folded
        host.root.updateFloatingTools()
        #expect(host.root.shellState.hasVerticalBottomTools)
        #expect(host.root.pageToolsRowEdge == .bottom)
        #expect(host.root.shellState.pageToolsRowEdge == .bottom)
        #expect(host.root.topReservedPage == nil)
        #expect(!host.root.floatingTools.isHidden)
        #expect(button(identifiedBy: "fst.test.floating-tools.filter", in: host.root.floatingTools) != nil)
        #expect(host.stack.additionalSafeAreaInsets.bottom > 0)

        host.root.searchActive = true
        host.root.updateFloatingTools()
        #expect(!host.root.shellState.hasVerticalBottomTools)
    }

    @Test("Standard phone and compact iPad row stays below navigation and reserves only its page",
          arguments: [true, false])
    func standardTopRow(phone: Bool) throws {
        guard #available(iOS 26.0, *) else { return }
        let host = HostedFloatingToolsShell.make()
        defer { host.close() }
        let root = host.root
        let scroll = UIScrollView(frame: host.page.view.bounds)
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.page.view.addSubview(scroll)
        host.page.setContentScrollView(scroll, for: .top)
        host.window.layoutIfNeeded()
        root.deviceIsPhoneOverride = phone
        root.layout = .standardPhone
        root.tabsHidden = false
        scroll.contentOffset.y = -scroll.adjustedContentInset.top
        host.page.revealGate.revealIfReady(true, animated: false)
        root.updateFloatingTools()
        root.positionFloatingTools()
        host.stack.view.layoutIfNeeded()

        #expect(root.pageToolsRowEdge == .top)
        #expect(root.shellState.pageToolsRowEdge == .top)
        #expect(root.pageToolsUseFloatingRow)
        #expect(root.topReservedPage === host.page)
        #expect(host.page.additionalSafeAreaInsets.top > 0)
        #expect(host.stack.additionalSafeAreaInsets.top == 0)
        #expect(host.stack.additionalSafeAreaInsets.bottom == 0)
        #expect(abs(scroll.contentOffset.y + scroll.adjustedContentInset.top) <= 1.5)
        let overlayHost = try #require(root.floatingTools.superview)
        let navBottom = host.stack.leading.navigationBar.convert(
            host.stack.leading.navigationBar.bounds, to: overlayHost
        ).maxY
        #expect(abs(root.floatingTools.frame.minY - navBottom) <= 1)
        let edge = try #require(root.floatingTools.interactions
            .compactMap { $0 as? UIScrollEdgeElementContainerInteraction }.first)
        #expect(edge.edge == .top)
        #expect(edge.scrollView === scroll)
        let button = try #require(button(
            identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools
        ))
        #expect(button.accessibilityLabel == "Filter")
        #expect(button.accessibilityTraits.contains(.button))
        #expect(button.bounds.width >= 44 && button.bounds.height >= 44)

        host.page.showsTools = false
        root.updateFloatingTools()
        #expect(host.page.additionalSafeAreaInsets.top == 0)
        #expect(root.topReservedPage == nil)
        #expect(root.floatingTools.interactions
            .compactMap { $0 as? UIScrollEdgeElementContainerInteraction }.isEmpty)

        host.page.showsTools = true
        root.updateFloatingTools()
        let next = HostedFloatingToolsPage()
        next.revealGate.revealIfReady(true, animated: false)
        host.stack.leading.pushViewController(next, animated: false)
        root.updateFloatingTools()
        #expect(host.page.additionalSafeAreaInsets.top == 0)
        #expect(root.topReservedPage === next)
        host.stack.leading.popViewController(animated: false)
        root.updateFloatingTools()
        #expect(next.additionalSafeAreaInsets.top == 0)
        #expect(root.topReservedPage === host.page)
    }

    @Test("A regular iPad flyout uses a bottom overlay and releases any top reserve")
    func regularIPadBottomRow() throws {
        guard #available(iOS 26.0, *) else { return }
        let host = HostedFloatingToolsShell.make()
        defer { host.close() }
        let root = host.root
        let scroll = UIScrollView()
        host.page.view.addSubview(scroll)
        host.page.setContentScrollView(scroll, for: .top)
        host.page.revealGate.revealIfReady(true, animated: false)
        root.layout = .standardPhone
        root.tabsHidden = false
        root.updateFloatingTools()
        #expect(root.topReservedPage === host.page)

        let layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 1180, height: 820), widthClass: .regular, usesSidebarShell: true
        ))
        root.layout = layout
        root.presentation = ShellPresentation.resolve(
            layout: layout, usesSidebarShell: true, persistentSidebar: false
        )
        root.tabsHidden = true
        root.updateFloatingTools()
        root.positionFloatingTools()
        host.stack.view.layoutIfNeeded()
        #expect(root.presentation.navigation == .flyout)
        #expect(root.pageToolsRowEdge == .bottom)
        #expect(root.shellState.pageToolsRowEdge == .bottom)
        #expect(root.topReservedPage == nil)
        #expect(host.page.additionalSafeAreaInsets.top == 0)
        #expect(host.stack.additionalSafeAreaInsets.bottom > 0)
        #expect(root.floatingBottom?.isActive == true)
        #expect(root.floatingTop?.isActive == false)
        let edge = try #require(root.floatingTools.interactions
            .compactMap { $0 as? UIScrollEdgeElementContainerInteraction }.first)
        #expect(edge.edge == .bottom)
        #expect(edge.scrollView === scroll)
        #expect(!root.shellState.hasVerticalBottomTools)
    }

    @Test("Duo unfolded portrait moves page tools to the top row like slab iPhone, and landscape returns to bottom")
    func duoUnfoldedPortraitTopRow() throws {
        guard #available(iOS 26.0, *) else { return }
        let host = HostedFloatingToolsShell.make()
        defer { host.close() }
        let root = host.root
        let scroll = UIScrollView(frame: host.page.view.bounds)
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.page.view.addSubview(scroll)
        host.page.setContentScrollView(scroll, for: .top)
        host.window.layoutIfNeeded()

        root.layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
        ))
        root.tabsHidden = false
        host.page.revealGate.revealIfReady(true, animated: false)
        root.updateFloatingTools()
        root.positionFloatingTools()
        host.stack.view.layoutIfNeeded()

        #expect(root.layout.pose == .unfolded)
        #expect(root.layout.sectionChrome == .tabBar)
        #expect(root.pageToolsRowEdge == .top)
        #expect(root.shellState.pageToolsRowEdge == .top)
        #expect(!root.shellState.hasVerticalBottomTools)
        #expect(root.topReservedPage === host.page)
        #expect(host.page.additionalSafeAreaInsets.top > 0)
        #expect(host.stack.additionalSafeAreaInsets.bottom == 0)
        #expect(root.floatingTop?.isActive == true)
        #expect(root.floatingBottom?.isActive == false)
        let overlayHost = try #require(root.floatingTools.superview)
        let navBottom = host.stack.leading.navigationBar.convert(
            host.stack.leading.navigationBar.bounds, to: overlayHost
        ).maxY
        #expect(abs(root.floatingTools.frame.minY - navBottom) <= 1)
        let topEdge = try #require(root.floatingTools.interactions
            .compactMap { $0 as? UIScrollEdgeElementContainerInteraction }.first)
        #expect(topEdge.edge == .top)
        #expect(topEdge.scrollView === scroll)
        let filterButton = try #require(button(
            identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools
        ))
        #expect(filterButton.accessibilityLabel == "Filter")
        #expect(filterButton.accessibilityTraits.contains(.button))
        #expect(filterButton.bounds.width >= 44 && filterButton.bounds.height >= 44)
        let edgeAnchor = try #require(root.floatingTools.subviews.compactMap { $0 as? UIImageView }.first)
        #expect(abs(edgeAnchor.frame.width - root.floatingTools.bounds.width) <= 0.5)
        #expect(abs(edgeAnchor.frame.height - root.floatingTools.bounds.height) <= 0.5)
        #expect(!edgeAnchor.isUserInteractionEnabled)
        #expect(!edgeAnchor.isAccessibilityElement)
        #expect(edgeAnchor.accessibilityElementsHidden)
        // Empty leading space remains pass-through for scrolling (scroll-edge R11).
        #expect(!root.floatingTools.point(inside: CGPoint(x: 4, y: root.floatingTools.bounds.midY), with: nil))

        // Rotating to Duo unfolded landscape (vertical rail) returns the row to the bottom.
        root.layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        root.updateFloatingTools()
        root.positionFloatingTools()
        host.stack.view.layoutIfNeeded()
        #expect(root.pageToolsRowEdge == .bottom)
        #expect(root.shellState.pageToolsRowEdge == .bottom)
        #expect(root.shellState.hasVerticalBottomTools)
        #expect(root.topReservedPage == nil)
        #expect(host.page.additionalSafeAreaInsets.top == 0)
        #expect(host.stack.additionalSafeAreaInsets.bottom > 0)
        #expect(root.floatingTop?.isActive == false)
        #expect(root.floatingBottom?.isActive == true)
        let bottomEdge = try #require(root.floatingTools.interactions
            .compactMap { $0 as? UIScrollEdgeElementContainerInteraction }.first)
        #expect(bottomEdge.edge == .bottom)
        #expect(bottomEdge.scrollView === scroll)
    }

    @Test("Duo unfolded portrait Songs uses top filter row and switches cleanly to bottom in landscape")
    func duoUnfoldedPortraitSongsUsesTopFilterRow() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let shell = UKShellState()
        let portrait = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
        ))
        shell.layout = portrait
        shell.pageToolsRowEdge = PageToolsRowPolicy.rowEdge(
            pose: portrait.pose, hasBottomTabBar: !portrait.sectionChrome.isVerticalBar
        )
        var context = UKContext(session: session)
        context.shell = shell
        let songs = UKSongsViewController(context: context)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 669, height: 951))
        let nav = UINavigationController(rootViewController: songs)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        songs.loadViewIfNeeded()
        songs.chromeGate.revealIfReady(true, animated: false)
        songs.installFilterPlacement()
        window.layoutIfNeeded()

        let topRow = try #require(songs.topFilterRow)
        #expect(!topRow.isHidden)
        #expect(songs.bottomField == nil || songs.bottomField?.isHidden == true)
        #expect(songs.navigationItem.searchController == nil)
        #expect(songs.pageTools().isEmpty)
        #expect(songs.topSearchBar.searchTextField.accessibilityIdentifier == "fst.songs.filter-field")
        #expect(songs.topSearchBar.searchTextField.accessibilityLabel == "Search Songs")
        #expect(topRow.actions.orderedAccessibilityElements.first?.accessibilityIdentifier == "fst.songs.sort")
        #expect(topRow.frame.midY < window.bounds.midY)

        // Rotating to Duo unfolded landscape switches to the bottom row and carries search text.
        songs.searchText = "Pulse"
        let landscape = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        shell.layout = landscape
        shell.pageToolsRowEdge = PageToolsRowPolicy.rowEdge(
            pose: landscape.pose, hasBottomTabBar: !landscape.sectionChrome.isVerticalBar
        )
        songs.installFilterPlacement()
        window.layoutIfNeeded()

        #expect(topRow.isHidden)
        let bottomField = try #require(songs.bottomField)
        #expect(!bottomField.isHidden)
        #expect(bottomField.text == "Pulse")
        #expect(songs.bottomFilterActions?.isHidden == false)
    }

    @Test("The reusable bottom page-tools row binds and releases the native bottom scroll edge")
    func duoBottomToolsBindNativeBottomScrollEdge() throws {
        guard #available(iOS 26.0, *) else { return }
        let host = HostedFloatingToolsShell.make()
        defer { host.close() }
        let scroll = UIScrollView()
        host.page.view.addSubview(scroll)
        host.page.setContentScrollView(scroll, for: .top)
        host.page.revealGate.revealIfReady(true, animated: false)
        host.root.layout = Self.folded
        host.root.updateFloatingTools()
        host.stack.view.layoutIfNeeded()

        let interactions = host.root.floatingTools.interactions.compactMap {
            $0 as? UIScrollEdgeElementContainerInteraction
        }
        let edge = try #require(interactions.first)
        #expect(interactions.count == 1)
        #expect(edge.edge == .bottom)
        #expect(edge.scrollView === scroll)
        #expect(host.root.floatingTools.bounds.width > 200)
        #expect(!host.root.floatingTools.point(inside: CGPoint(x: 4, y: host.root.floatingTools.bounds.midY), with: nil))

        let replacement = UIScrollView()
        host.page.view.addSubview(replacement)
        host.page.setContentScrollView(replacement, for: .top)
        host.page.ukPageScrollViewDidChange()
        let rebound = host.root.floatingTools.interactions.compactMap {
            $0 as? UIScrollEdgeElementContainerInteraction
        }
        #expect(rebound.count == 1)
        #expect(rebound.first?.scrollView === replacement)

        host.root.searchActive = true
        host.root.updateFloatingTools()
        let cleared = host.root.floatingTools.interactions.compactMap {
            $0 as? UIScrollEdgeElementContainerInteraction
        }
        #expect(cleared.isEmpty)
    }

    @Test("Quick Links opts into the titled Duo bottom row")
    func quickLinksOptsIntoBottomRow() throws {
        let controller = QuickLinksController()
        let links = UKQuickLinks(controller: controller, title: "Sections", sections: [
            QuickLinkSection(id: "first", title: "First"),
            QuickLinkSection(id: "second", title: "Second"),
        ])
        let scroll = UIScrollView()
        links.attach(to: scroll, rect: { _ in .zero })
        let tool = try #require(links.tool)
        #expect(tool.verticalBarPlacement == .bottomRail)
        #expect(tool.showsTitleInBottomRow)
        #expect(tool.item.accessibilityIdentifier == "fst.quick-links.open")
    }

    @Test("A first content reveal installs floating tools once in the selected stack")
    func firstContentRevealInstallsFloatingTools() throws {
        let host = HostedFloatingToolsShell.make()
        defer { host.close() }
        let root = host.root

        #expect(root.tools(of: host.page).isEmpty)
        root.updateFloatingTools()
        #expect(root.floatingTools.isHidden)

        host.page.revealGate.revealIfReady(true, animated: false)

        #expect(root.tools(of: host.page).count == 1)
        #expect(!root.floatingTools.isHidden)
        #expect(root.floatingTools.alpha == 1)
        #expect(root.floatingTools.superview === host.stack.view)
        #expect(root.floatingTools.isUserInteractionEnabled)
        #expect(!root.floatingTools.accessibilityElementsHidden)
    }

    private static let unfoldedLandscape = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 951, height: 669), widthClass: .regular,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
        verticalBarEdge: .trailing, hinge: .fullyOpen
    ))

    @Test("Animated pop clears departing tools and the bottom reserve at willShow")
    func animatedPopClearsToolsImmediately() async throws {
        let host = HostedFloatingToolsShell.make(visibleStack: true, layout: Self.folded)
        defer { host.close() }
        let root = host.root
        let detail = HostedFloatingToolsPage()
        detail.revealGate.revealIfReady(true, animated: false)
        host.stack.leading.pushViewController(detail, animated: false)
        host.window.layoutIfNeeded()
        try #require(await FrameTicker.wait(timeout: 5) { host.stack.leading.transitionCoordinator == nil } != nil)
        root.updateFloatingTools()
        #expect(host.stack.additionalSafeAreaInsets.bottom > 0)
        #expect(button(identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools) != nil)
        try #require(root.selected == host.stack.section)
        try #require(root.stacks[host.stack.section] === host.stack)
        try #require(host.stack.leading.delegate === host.stack)
        try #require(host.stack.leading.topViewController === detail)
        try #require(host.stack.leading.viewControllers.count == 2)
        try #require(host.stack.leading.view.window != nil)
        try #require(host.stack.leading.visibleViewController === detail)
        let observer = HostedNavigationObserver(stack: host.stack)
        host.stack.leading.delegate = observer
        defer { host.stack.leading.delegate = host.stack }

        let popped = host.stack.leading.popViewController(animated: true)
        try #require(popped === detail)
        try #require(host.stack.leading.transitionCoordinator != nil)
        try #require(await FrameTicker.wait(timeout: 3) { observer.willShowCount > 0 } != nil)
        try #require(observer.hadCoordinator)
        try #require(await FrameTicker.wait(timeout: 2) { root.isFloatingToolsTransitioning } != nil)
        #expect(root.floatingTools.isHidden)
        #expect(button(identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools) == nil)
        #expect(root.floatingTools.accessibilityElementsHidden)
        #expect(!root.floatingTools.isUserInteractionEnabled)
        #expect(host.stack.additionalSafeAreaInsets.bottom == 0)
        let parent = root.floatingTools.superview
        root.viewDidLayoutSubviews()
        #expect(root.floatingTools.superview === parent)
        #expect(root.floatingTools.isHidden)
        #expect(button(identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools) == nil)

        try #require(await FrameTicker.wait(timeout: 3) { !root.isFloatingToolsTransitioning } != nil)
        #expect(root.floatingTools.isHidden)
        #expect(root.floatingTools.accessibilityElementsHidden)
        #expect(host.stack.additionalSafeAreaInsets.bottom == 0)
    }

    @Test("Animated pop swaps tools immediately, including when identifiers match",
          arguments: [true, false])
    func animatedPopSwapsTools(sameIdentifier: Bool) async throws {
        let host = HostedFloatingToolsShell.make(visibleStack: true, layout: Self.folded)
        defer { host.close() }
        let root = host.root
        host.page.revealGate.revealIfReady(true, animated: false)
        let detail = HostedFloatingToolsPage()
        if !sameIdentifier {
            detail.tool.accessibilityIdentifier = "fst.test.floating-tools.outgoing"
        }
        detail.tool.accessibilityLabel = "Outgoing"
        detail.revealGate.revealIfReady(true, animated: false)
        host.stack.leading.pushViewController(detail, animated: false)
        host.window.layoutIfNeeded()
        try #require(await FrameTicker.wait(timeout: 5) { host.stack.leading.transitionCoordinator == nil } != nil)
        root.updateFloatingTools()

        host.stack.leading.popViewController(animated: true)
        try #require(host.stack.leading.transitionCoordinator != nil)
        try #require(await FrameTicker.wait(timeout: 3) { root.isFloatingToolsTransitioning } != nil)
        let incoming = try #require(button(
            identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools
        ))
        #expect(incoming.accessibilityLabel == "Filter")
        #expect(button(identifiedBy: "fst.test.floating-tools.outgoing", in: root.floatingTools) == nil)
        #expect(!root.floatingTools.isHidden)
        #expect(!root.floatingTools.isUserInteractionEnabled)
        #expect(root.floatingTools.accessibilityElementsHidden)
        let parent = root.floatingTools.superview
        root.viewDidLayoutSubviews()
        #expect(root.floatingTools.superview === parent)
        #expect(button(identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools) === incoming)
        #expect(!root.floatingTools.isUserInteractionEnabled)

        try #require(await FrameTicker.wait(timeout: 3) { !root.isFloatingToolsTransitioning } != nil)
        assertVisible(root.floatingTools)
        #expect(button(identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools)?.accessibilityLabel == "Filter")
    }

    @Test("Animated top-row navigation retains the outgoing page reserve until completion")
    func animatedNavigationDefersTopReserve() async throws {
        guard #available(iOS 26.0, *) else { return }
        let host = HostedFloatingToolsShell.make(visibleStack: true, layout: .standardPhone)
        defer { host.close() }
        let root = host.root
        root.tabsHidden = false
        try #require(await FrameTicker.wait(timeout: 5) { host.stack.leading.transitionCoordinator == nil } != nil)
        root.tabsHidden = false
        host.page.revealGate.revealIfReady(true, animated: false)
        root.updateFloatingTools()
        let reserve = host.page.additionalSafeAreaInsets.top
        #expect(reserve > 0)

        let detail = HostedFloatingToolsPage()
        detail.revealGate.revealIfReady(true, animated: false)
        host.stack.leading.pushViewController(detail, animated: true)
        try #require(host.stack.leading.transitionCoordinator != nil)
        #expect(host.page.additionalSafeAreaInsets.top == reserve)
        root.stackDidChangePath(host.stack)
        #expect(host.page.additionalSafeAreaInsets.top == reserve)
        try #require(await FrameTicker.wait(timeout: 3) { root.isFloatingToolsTransitioning } != nil)
        #expect(host.page.additionalSafeAreaInsets.top == reserve)
        #expect(detail.additionalSafeAreaInsets.top > 0)
        try #require(await FrameTicker.wait(timeout: 3) { !root.isFloatingToolsTransitioning } != nil)
        #expect(host.page.additionalSafeAreaInsets.top == 0)
        #expect(detail.additionalSafeAreaInsets.top > 0)

        host.stack.leading.popViewController(animated: true)
        try #require(host.stack.leading.transitionCoordinator != nil)
        try #require(await FrameTicker.wait(timeout: 3) { root.isFloatingToolsTransitioning } != nil)
        #expect(detail.additionalSafeAreaInsets.top > 0)
        #expect(host.page.additionalSafeAreaInsets.top > 0)
        try #require(await FrameTicker.wait(timeout: 3) { !root.isFloatingToolsTransitioning } != nil)
        #expect(detail.additionalSafeAreaInsets.top == 0)
        #expect(host.page.additionalSafeAreaInsets.top > 0)
    }

    @Test("Cancelled interactive pop restores outgoing tools and keeps its top reserve")
    func cancelledPopRestoresToolsAndReserve() async throws {
        guard #available(iOS 26.0, *) else { return }
        let host = HostedFloatingToolsShell.make(visibleStack: true, layout: .standardPhone)
        defer { host.close() }
        let root = host.root
        root.tabsHidden = false
        let detail = HostedFloatingToolsPage()
        detail.revealGate.revealIfReady(true, animated: false)
        host.stack.leading.pushViewController(detail, animated: false)
        host.window.layoutIfNeeded()
        try #require(await FrameTicker.wait(timeout: 5) { host.stack.leading.transitionCoordinator == nil } != nil)
        root.tabsHidden = false
        root.updateFloatingTools()
        let reserve = detail.additionalSafeAreaInsets.top
        #expect(reserve > 0)
        let driver = HostedInteractivePop(stack: host.stack)
        host.stack.leading.delegate = driver
        defer { host.stack.leading.delegate = host.stack }

        host.stack.leading.popViewController(animated: true)
        try #require(host.stack.leading.transitionCoordinator != nil)
        try #require(await FrameTicker.wait(timeout: 3) { root.isFloatingToolsTransitioning } != nil)
        driver.interaction.update(0.25)
        #expect(root.floatingTools.isHidden)
        #expect(detail.additionalSafeAreaInsets.top == reserve)
        driver.interaction.cancel()
        try #require(await FrameTicker.wait(timeout: 3) { !root.isFloatingToolsTransitioning } != nil)
        #expect(host.stack.leading.topViewController === detail)
        #expect(detail.additionalSafeAreaInsets.top == reserve)
        assertVisible(root.floatingTools)
        #expect(button(identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools) != nil)
    }

    @Test("An outgoing section's transition does not lock the selected section")
    func transitionLockIsScopedToSelectedSection() async throws {
        let host = HostedFloatingToolsShell.make(visibleStack: true, layout: Self.folded)
        defer { host.close() }
        let root = host.root
        let otherSection: FestivalSection = root.selected == .settings ? .songs : .settings
        let otherPage = HostedFloatingToolsPage()
        otherPage.revealGate.revealIfReady(true, animated: false)
        let otherStack = UKSectionStack(section: otherSection, root: otherPage, host: root)
        root.stacks[otherSection] = otherStack
        defer { root.stacks.removeValue(forKey: otherSection) }
        let detail = HostedFloatingToolsPage()
        detail.revealGate.revealIfReady(true, animated: false)
        host.stack.leading.pushViewController(detail, animated: false)
        host.window.layoutIfNeeded()
        try #require(await FrameTicker.wait(timeout: 5) { host.stack.leading.transitionCoordinator == nil } != nil)
        root.updateFloatingTools()

        host.stack.leading.popViewController(animated: true)
        try #require(host.stack.leading.transitionCoordinator != nil)
        try #require(await FrameTicker.wait(timeout: 3) { root.isFloatingToolsTransitioning } != nil)
        root.selected = otherSection
        root.updateFloatingTools()
        #expect(root.hasAnyFloatingToolsTransition)
        #expect(!root.isFloatingToolsTransitioning)
        assertVisible(root.floatingTools)
        #expect(button(identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools) != nil)
        try #require(await FrameTicker.wait(timeout: 3) { !root.hasAnyFloatingToolsTransition } != nil)
        assertVisible(root.floatingTools)
    }

    @Test("Top reserve preserves the scroll position for a page without a window")
    func topReserveAdjustsUnattachedScroller() {
        guard #available(iOS 26.0, *) else { return }
        let host = HostedFloatingToolsShell.make(layout: .standardPhone)
        defer { host.close() }
        let root = host.root
        root.tabsHidden = false
        let page = HostedFloatingToolsPage()
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        page.view.addSubview(scroll)
        page.setContentScrollView(scroll, for: .top)
        page.revealGate.revealIfReady(true, animated: false)
        let section: FestivalSection = root.selected == .settings ? .songs : .settings
        let stack = UKSectionStack(section: section, root: page, host: root)
        root.stacks[section] = stack
        defer { root.stacks.removeValue(forKey: section) }
        root.selected = section
        #expect(page.view.window == nil)
        let before = scroll.contentOffset.y
        root.updateFloatingTools()
        let reserve = page.additionalSafeAreaInsets.top
        #expect(reserve > 0)
        #expect(abs(scroll.contentOffset.y - (before - reserve)) <= 0.5)
    }

    @Test("Split trailing-pane animated pop clears departing tools immediately at willShow")
    func trailingSplitPaneAnimatedPopClearsToolsImmediately() async throws {
        let host = HostedFloatingToolsShell.make(
            visibleStack: true,
            section: .rivals,
            layout: Self.unfoldedLandscape,
            size: CGSize(width: 951, height: 669)
        )
        defer { host.close() }
        let root = host.root
        let rootDetailRoute = AppRoute.rivalDetail(rivalId: "r0", name: "Root Rival", scope: nil)
        let detailRoute = AppRoute.rivalDetail(rivalId: "r1", name: "Rival", scope: nil)
        let trailingRoot = HostedFloatingToolsPage()
        trailingRoot.showsTools = false
        trailingRoot.ukRoute = rootDetailRoute
        trailingRoot.revealGate.revealIfReady(true, animated: false)
        let detailPage = HostedFloatingToolsPage()
        detailPage.ukRoute = detailRoute
        detailPage.revealGate.revealIfReady(true, animated: false)
        host.stack.leading.setViewControllers([host.page, trailingRoot], animated: false)
        host.stack.reshape(path: [rootDetailRoute], animated: false)
        host.window.layoutIfNeeded()
        #expect(!root.isFloatingToolsTransitioning)
        let trailing = try #require(host.stack.trailing)
        trailing.pushViewController(detailPage, animated: false)
        host.window.layoutIfNeeded()
        try #require(trailing.viewControllers == [trailingRoot, detailPage])
        try #require(await FrameTicker.wait(timeout: 5) { trailing.transitionCoordinator == nil } != nil)
        root.updateFloatingTools()
        #expect(button(identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools) != nil)
        #expect(trailing.additionalSafeAreaInsets.bottom > 0)

        let popped = trailing.popViewController(animated: true)
        try #require(popped === detailPage)
        try #require(trailing.transitionCoordinator != nil)
        try #require(await FrameTicker.wait(timeout: 3) { root.isFloatingToolsTransitioning } != nil)
        #expect(root.floatingTools.isHidden)
        #expect(button(identifiedBy: "fst.test.floating-tools.filter", in: root.floatingTools) == nil)
        #expect(root.floatingTools.accessibilityElementsHidden)
        #expect(!root.floatingTools.isUserInteractionEnabled)
        #expect(trailing.additionalSafeAreaInsets.bottom == 0)

        try #require(await FrameTicker.wait(timeout: 3) { !root.isFloatingToolsTransitioning } != nil)
        #expect(root.floatingTools.isHidden)
        #expect(trailing.topViewController === trailingRoot)
        #expect(trailing.additionalSafeAreaInsets.bottom == 0)
    }

    @Test("Split leading-pane animated pop locks detail tools until didShow reshapes the split")
    func leadingSplitPanePopKeepsDetailToolsLockedUntilDidShowReshape() async throws {
        let host = HostedFloatingToolsShell.make(
            visibleStack: true,
            section: .rivals,
            layout: Self.unfoldedLandscape,
            size: CGSize(width: 951, height: 669)
        )
        defer { host.close() }
        let root = host.root
        host.page.tool.accessibilityIdentifier = "fst.test.floating-tools.hub"
        host.page.tool.accessibilityLabel = "Hub Tools"
        host.page.revealGate.revealIfReady(true, animated: false)
        let leadRoute = AppRoute.allRivals(scope: .song(instruments: ["guitar"]))
        let detailRoute = AppRoute.rivalDetail(rivalId: "r1", name: "Rival", scope: nil)
        let leadPage = HostedFloatingToolsPage()
        leadPage.showsTools = false
        leadPage.ukRoute = leadRoute
        leadPage.revealGate.revealIfReady(true, animated: false)
        let detailPage = HostedFloatingToolsPage()
        detailPage.tool.accessibilityIdentifier = "fst.test.floating-tools.detail"
        detailPage.tool.accessibilityLabel = "Detail Tools"
        detailPage.ukRoute = detailRoute
        detailPage.revealGate.revealIfReady(true, animated: false)
        host.stack.leading.setViewControllers([host.page, leadPage, detailPage], animated: false)
        host.stack.reshape(path: [leadRoute, detailRoute], animated: false)
        host.window.layoutIfNeeded()
        #expect(!root.isFloatingToolsTransitioning)
        try #require(host.stack.leading.viewControllers == [host.page, leadPage])
        let trailing = try #require(host.stack.trailing)
        try #require(trailing.viewControllers == [detailPage])
        try #require(await FrameTicker.wait(timeout: 5) { host.stack.leading.transitionCoordinator == nil } != nil)
        root.updateFloatingTools()
        #expect(button(identifiedBy: "fst.test.floating-tools.detail", in: root.floatingTools) != nil)

        let popped = host.stack.leading.popViewController(animated: true)
        try #require(popped === leadPage)
        try #require(host.stack.leading.transitionCoordinator != nil)
        try #require(await FrameTicker.wait(timeout: 3) { root.isFloatingToolsTransitioning } != nil)
        // Detail remains mounted in the trailing pane until didShow reshapes the split,
        // so its tools stay in place but locked non-interactive and hidden from VoiceOver.
        #expect(button(identifiedBy: "fst.test.floating-tools.detail", in: root.floatingTools) != nil)
        #expect(button(identifiedBy: "fst.test.floating-tools.hub", in: root.floatingTools) == nil)
        #expect(!root.floatingTools.isUserInteractionEnabled)
        #expect(root.floatingTools.accessibilityElementsHidden)

        try #require(await FrameTicker.wait(timeout: 3) {
            !root.isFloatingToolsTransitioning && host.stack.trailing == nil
        } != nil)
        assertVisible(root.floatingTools)
        #expect(button(identifiedBy: "fst.test.floating-tools.hub", in: root.floatingTools) != nil)
        #expect(button(identifiedBy: "fst.test.floating-tools.detail", in: root.floatingTools) == nil)
    }

    @Test("A modal sheet keeps hosted floating tools visible and refreshes them in place")
    func modalSheetKeepsHostedFloatingToolsVisible() async throws {
        let host = HostedFloatingToolsShell.make()
        defer { host.close() }
        host.page.revealGate.revealIfReady(true, animated: false)
        let root = host.root
        assertVisible(root.floatingTools)

        let sheet = UKSheet.make(
            UIViewController(),
            title: "Test Sheet",
            closeIdentifier: "fst.test.sheet.close"
        )
        root.present(sheet, animated: false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(root.presentedViewController === sheet)
        assertVisible(root.floatingTools)

        let originalButton = try #require(
            button(
                identifiedBy: "fst.test.floating-tools.filter",
                in: root.floatingTools
            )
        )
        UKPageToolAppearance.apply(active: true, to: host.page.tool)
        host.page.ukPageToolsDidChange()
        let refreshedButton = try #require(
            button(
                identifiedBy: "fst.test.floating-tools.filter",
                in: root.floatingTools
            )
        )
        #expect(refreshedButton === originalButton)
        #expect(refreshedButton.accessibilityTraits.contains(.selected))
        #expect(root.floatingTools.layer.animation(forKey: "opacity") == nil)
        assertVisible(root.floatingTools)

        var dismissed = false
        root.dismiss(animated: true) { dismissed = true }
        assertVisible(root.floatingTools)
        try #require(await FrameTicker.wait(timeout: 3) { dismissed } != nil)
        #expect(root.presentedViewController == nil)
        assertVisible(root.floatingTools)
    }

    @Test("Drawer and Search apply the hosted overlay accessibility policy")
    func drawerAndSearchApplyHostedOverlayPolicy() async throws {
        let host = HostedFloatingToolsShell.make()
        defer { host.close() }
        host.page.revealGate.revealIfReady(true, animated: false)
        let root = host.root
        assertVisible(root.floatingTools)
        #expect(root.floatingTools.superview === host.stack.view)

        root.openDrawer(animated: false)
        #expect(root.drawer != nil)
        #expect(root.tabs.view.accessibilityElementsHidden)
        #expect(!root.floatingTools.accessibilityElementsHidden)
        assertVisible(root.floatingTools)

        root.dismissDrawer()
        #expect(!root.tabs.view.accessibilityElementsHidden)
        assertVisible(root.floatingTools)
        try #require(await FrameTicker.wait(timeout: 3) { root.drawer == nil } != nil)
        assertVisible(root.floatingTools)

        root.searchActive = true
        root.updateFloatingTools()
        #expect(root.floatingTools.isHidden)
        #expect(root.floatingTools.accessibilityElementsHidden)
    }

    @Test("Slab iPhone page tools share one header group before the account spacer")
    func slabPhoneSongDetailToolsShareHeaderGroup() throws {
        let phone = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 402, height: 874), widthClass: .compact
        ))
        let actions = TestUKChromeActions(
            layout: phone, floatsPageTools: true, slabPhone: true
        )
        let controller = UIViewController()
        let shop = pageItem(identifier: "fst.song-detail.shop", label: "Item Shop")
        let paths = pageItem(identifier: "fst.song-detail.paths", label: "Paths")
        let quick = pageItem(identifier: "fst.quick-links.open", label: "Quick Links")

        UKRootChrome.install(
            on: controller, actions: actions, drawer: false,
            pageItems: [shop, paths, quick], showsNotifications: true
        )

        let ordered = Array(
            (try #require(controller.navigationItem.rightBarButtonItems)).reversed()
        )
        #expect(ordered.map(\.accessibilityIdentifier) == [
            "fst.song-detail.shop", "fst.song-detail.paths", "fst.quick-links.open",
            nil, nil, nil, "fst.shell.profile",
        ])
        #expect(ordered[4].customView is UKSyncActivityIndicator)
    }

    @Test("Slab iPhone profile identity and Quick Links precede the account spacer")
    func slabPhoneProfileIdentitySharesHeaderBeforeAccount() throws {
        let phone = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 402, height: 874), widthClass: .compact
        ))
        let actions = TestUKChromeActions(
            layout: phone, floatsPageTools: true, slabPhone: true
        )
        let controller = UIViewController()
        let identity = pageItem(identifier: "fst.player.select", label: "Switch Profile")
        let quick = pageItem(identifier: "fst.quick-links.open", label: "Quick Links")

        UKRootChrome.install(
            on: controller, actions: actions, drawer: false,
            pageItems: [identity, quick], showsNotifications: true
        )

        let ordered = Array(
            (try #require(controller.navigationItem.rightBarButtonItems)).reversed()
        )
        #expect(ordered.map(\.accessibilityIdentifier) == [
            "fst.player.select", "fst.quick-links.open", nil, nil, nil, "fst.shell.profile",
        ])
        #expect(ordered[3].customView is UKSyncActivityIndicator)
    }

    @Test("Page controls and account retain independent stable rail groups")
    func pageAndAccountGroupsStayIndependent() throws {
        let controller = UIViewController()
        let actions = TestUKChromeActions(layout: Self.folded)
        let quickLinks = pageItem(identifier: "fst.quick-links.open", label: "Quick Links")

        UKRootChrome.install(
            on: controller, actions: actions, drawer: true,
            pageItems: [quickLinks], showsNotifications: true
        )

        let groups = controller.navigationItem.trailingItemGroups
        try #require(groups.count == 3)
        let account = groups[0]
        let sync = groups[1]
        let page = groups[2]
        #expect(!account.alwaysAvailable)
        #expect(!sync.alwaysAvailable)
        #expect(!page.alwaysAvailable)
        #expect(account.barButtonItems.map(\.accessibilityIdentifier) ==
                ["fst.shell.notifications", "fst.shell.profile"])
        try #require(sync.barButtonItems.count == 1)
        #expect(sync.barButtonItems[0].customView is UKSyncActivityIndicator)
        #expect(page.representativeItem == nil)
        try #require(page.barButtonItems.count == 1)
        #expect(page.barButtonItems[0] === quickLinks)
        #expect(page.barButtonItems.allSatisfy {
            !["fst.shell.notifications", "fst.shell.profile"].contains($0.accessibilityIdentifier ?? "")
        })
        if #available(iOS 27.1, *) {
            #expect(controller.navigationItem.verticalBarCompressionBehavior == .prefersBarItems)
        }
        if #available(iOS 27.0, *) {
            #expect(page.barButtonItems.allSatisfy { $0.visibilityPriority == .standard })
            #expect(account.barButtonItems.allSatisfy { $0.visibilityPriority == .high })
            #expect(sync.barButtonItems.allSatisfy { $0.visibilityPriority == .high })
        }
        #expect(controller.navigationItem.centerItemGroups.isEmpty)
        #expect(controller.navigationItem.leftBarButtonItem?.accessibilityIdentifier == "fst.shell.drawer.open")

        let paths = pageItem(identifier: "fst.song-detail.paths", label: "Paths")
        UKRootChrome.install(
            on: controller, actions: actions, drawer: true,
            pageItems: [quickLinks, paths], showsNotifications: true
        )
        let expanded = try #require(controller.navigationItem.trailingItemGroups.last)
        #expect(expanded === page)
        #expect(expanded.alwaysAvailable)
        #expect(expanded.representativeItem?.accessibilityIdentifier == "fst.shell.rail.page-actions")

        UKRootChrome.install(
            on: controller, actions: actions, drawer: true,
            pageItems: [quickLinks], showsNotifications: true
        )
        let collapsed = try #require(controller.navigationItem.trailingItemGroups.last)
        #expect(collapsed === page)
        #expect(!collapsed.alwaysAvailable)
        #expect(collapsed.representativeItem == nil)
    }

    @Test("Vertical Duo chrome mounts the reserved sync indicator and updates it")
    func verticalChromeMountsAndUpdatesSyncIndicator() throws {
        let controller = UIViewController()
        let actions = TestUKChromeActions(layout: Self.folded)
        UKRootChrome.install(on: controller, actions: actions, drawer: true, pageItems: [])

        let indicator = try #require(UKRootChrome.syncIndicator(in: controller.navigationItem))
        #expect(indicator.intrinsicContentSize == CGSize(width: 24, height: 24))
        #expect(indicator.alpha == 0)

        indicator.setVisible(true, animated: false)
        #expect(indicator.alpha == 1)

        UKRootChrome.clear(on: controller)
        #expect(UKRootChrome.syncIndicator(in: controller.navigationItem) == nil)
    }

    @Test("Duo vertical-bar poses keep sync right-aligned in the top header, not the rail",
          arguments: [false, true])
    func verticalChromeKeepsSyncInHorizontalHeader(unfolded: Bool) throws {
        let controller = UIViewController()
        let layout = unfolded ? Self.unfoldedLandscape : Self.folded
        try #require(layout.sectionChrome.isVerticalBar)
        let actions = TestUKChromeActions(layout: layout)
        let quickLinks = pageItem(identifier: "fst.quick-links.open", label: "Quick Links")
        UKRootChrome.install(
            on: controller, actions: actions, drawer: true,
            pageItems: [quickLinks], showsNotifications: true
        )

        let item = controller.navigationItem
        #expect(item.leadingItemGroups.isEmpty)
        #expect(item.centerItemGroups.isEmpty)
        let syncGroups = item.trailingItemGroups.filter { group in
            group.barButtonItems.contains { $0.customView is UKSyncActivityIndicator }
        }
        try #require(syncGroups.count == 1)
        let group = syncGroups[0]
        #expect(group.representativeItem == nil)
        #expect(!group.alwaysAvailable)
        try #require(group.barButtonItems.count == 1)
        let sync = group.barButtonItems[0]
        let railItems = item.trailingItemGroups.filter { $0 !== group }.flatMap(\.barButtonItems)
        #expect(railItems.map(\.accessibilityIdentifier) ==
                ["fst.shell.notifications", "fst.shell.profile", "fst.quick-links.open"])
        #expect(!railItems.contains { $0 === sync })
        if #available(iOS 27.1, *) {
            // The only horizontal-only trailing item, so the top header lays it out trailing-most.
            #expect(sync.axisBehavior == .horizontalOnly)
            #expect(railItems.allSatisfy { $0.axisBehavior == .verticalPreferred })
            #expect(item.leftBarButtonItem?.axisBehavior == .verticalPreferred)
        }
        if #available(iOS 27.0, *) {
            #expect(sync.visibilityPriority == .high)
        }
        if #available(iOS 26.0, *) {
            #expect(sync.hidesSharedBackground)
            #expect(!sync.sharesBackground)
            #expect(sync.identifier == "fst.shell.sync-activity")
        }
        #expect(sync.width == 24)
    }

    @Test("Folding and unfolding keeps the same horizontal-only sync slot")
    func poseChangesKeepHorizontalOnlySyncSlot() throws {
        let controller = UIViewController()
        let actions = TestUKChromeActions(layout: Self.folded)
        UKRootChrome.install(on: controller, actions: actions, drawer: true, showsNotifications: true)
        let indicator = try #require(UKRootChrome.syncIndicator(in: controller.navigationItem))

        actions.chromeLayout = .standardPhone
        UKRootChrome.install(on: controller, actions: actions, drawer: true, showsNotifications: true)
        let item = controller.navigationItem
        let horizontal = try #require(item.rightBarButtonItems?.first { $0.customView === indicator })
        if #available(iOS 27.1, *) { #expect(horizontal.axisBehavior == .horizontalOnly) }
        if #available(iOS 27.0, *) { #expect(horizontal.visibilityPriority == .standard) }

        actions.chromeLayout = Self.folded
        UKRootChrome.install(on: controller, actions: actions, drawer: true, showsNotifications: true)
        #expect(UKRootChrome.syncIndicator(in: item) === indicator)
        if #available(iOS 27.1, *) {
            let vertical = try #require(item.trailingItemGroups.flatMap(\.barButtonItems)
                .first { $0.customView === indicator })
            #expect(vertical.axisBehavior == .horizontalOnly)
        }
    }

    @Test("Standard phone and iPad bars keep sync just left of the account items without glass",
          arguments: [false, true])
    func horizontalBarsKeepSyncBesideAccount(pad: Bool) throws {
        let layout = pad
            ? DeviceLayout.resolve(LayoutSignals(
                size: CGSize(width: 1180, height: 820), widthClass: .regular, usesSidebarShell: true
            ))
            : DeviceLayout.standardPhone
        try #require(!layout.sectionChrome.isVerticalBar)
        let controller = UIViewController()
        let actions = TestUKChromeActions(layout: layout)
        UKRootChrome.install(on: controller, actions: actions, drawer: true, showsNotifications: true)

        let item = controller.navigationItem
        let ordered = Array((try #require(item.rightBarButtonItems)).reversed())
        let syncIndex = try #require(ordered.firstIndex { $0.customView is UKSyncActivityIndicator })
        let accountIndex = try #require(ordered.firstIndex {
            ["fst.shell.notifications", "fst.shell.profile"].contains($0.accessibilityIdentifier ?? "")
        })
        // Leading→trailing: [sync][8 pt spacer][account…].
        #expect(accountIndex == syncIndex + 2)
        #expect(ordered[syncIndex + 1].customView == nil)
        #expect(ordered[syncIndex + 1].accessibilityIdentifier == nil)
        let sync = ordered[syncIndex]
        if #available(iOS 26.0, *) {
            #expect(sync.hidesSharedBackground)
            #expect(!sync.sharesBackground)
        }
        if #available(iOS 27.1, *) { #expect(sync.axisBehavior == .horizontalOnly) }
    }

    @Test("Sync indicator draws the standard small arc inside its reserved slot without shifting")
    func syncIndicatorUsesStandardSmallArc() throws {
        let indicator = UKSyncActivityIndicator()
        indicator.layoutIfNeeded()
        let composite = try #require(indicator.subviews.compactMap { $0 as? UKSyncDownloadArcView }.first)
        let arc = composite.arc
        #expect(FestivalArcMetrics.small == .init(diameter: 24, lineWidth: 3))
        #expect(abs(arc.frame.width - FestivalArcMetrics.small.diameter) < 0.01)
        #expect(abs(arc.frame.height - FestivalArcMetrics.small.diameter) < 0.01)
        let strokes = (arc.layer.sublayers ?? []).compactMap { $0 as? CAShapeLayer }.filter { $0.path != nil }
        try #require(strokes.count == 2)
        for stroke in strokes {
            #expect(stroke.lineWidth == FestivalArcMetrics.small.lineWidth)
            let path = try #require(stroke.path)
            let inked = path.boundingBox.insetBy(dx: -stroke.lineWidth / 2, dy: -stroke.lineWidth / 2)
            #expect(indicator.bounds.insetBy(dx: -0.01, dy: -0.01).contains(arc.convert(inked, to: indicator)))
        }
        // The owner-chosen download glyph (2026-12-23, R46): the named symbol at the named
        // configuration, tinted textPrimary, strictly decorative, and it fades with the
        // composite instead of adding motion or its own accessibility element.
        #expect(UKSyncDownloadArcView.glyphSymbolName == "arrow.down")
        let glyph = try #require(composite.subviews.compactMap { $0 as? UIImageView }.first)
        #expect(glyph.image?.pngData() == UIImage(
            systemName: UKSyncDownloadArcView.glyphSymbolName,
            withConfiguration: UKSyncDownloadArcView.glyphConfiguration
        )?.pngData())
        #expect(glyph.tintColor == BrandUIColors.textPrimary)
        #expect(!glyph.isAccessibilityElement)
        #expect(composite.alpha == 0)

        let hiddenFrame = indicator.frame
        #expect(indicator.alpha == 0)
        #expect(!indicator.isHidden)
        #expect(indicator.intrinsicContentSize == CGSize(width: 24, height: 24))
        indicator.setVisible(true, animated: false)
        indicator.layoutIfNeeded()
        #expect(indicator.alpha == 1)
        #expect(composite.alpha == 1)
        #expect(indicator.frame == hiddenFrame)
        #expect(indicator.intrinsicContentSize == CGSize(width: 24, height: 24))
        #expect(abs(arc.frame.width - FestivalArcMetrics.small.diameter) < 0.01)
        // Offline keeps the cloud icon and drops the arc composite (glyph absent with it).
        indicator.setMode(.offline, animated: false)
        #expect(composite.alpha == 0)
    }

    @Test("Sync indicator is a busy indicator only while visible")
    func syncIndicatorAccessibilityFollowsVisibility() throws {
        let controller = UIViewController()
        let actions = TestUKChromeActions(layout: Self.folded)
        UKRootChrome.install(on: controller, actions: actions, drawer: true)
        let indicator = try #require(UKRootChrome.syncIndicator(in: controller.navigationItem))
        let composite = try #require(indicator.subviews.compactMap { $0 as? UKSyncDownloadArcView }.first)
        let spoken = try #require(composite.activityIndicator)
        #expect(spoken.accessibilityIdentifier == "fst.shell.sync-activity")
        #expect(!spoken.isAccessibilityElement)
        #expect((indicator.accessibilityElements ?? []).isEmpty)

        indicator.setVisible(true, animated: false)
        #expect(spoken.isAccessibilityElement)
        #expect(spoken.accessibilityLabel == "Syncing")
        #expect(spoken.accessibilityTraits.contains(.updatesFrequently))
        #expect((indicator.accessibilityElements as? [UIView])?.first === spoken)

        indicator.setVisible(false, animated: false)
        #expect(!spoken.isAccessibilityElement)
        #expect((indicator.accessibilityElements ?? []).isEmpty)
    }

    @Test("Regenerating a page item updates its retained menu anchor")
    func regeneratedPageItemKeepsItsInstalledObject() throws {
        let controller = UIViewController()
        let actions = TestUKChromeActions(layout: Self.folded)
        let identifier = "fst.quick-links.open"
        let original = pageItem(identifier: identifier, label: "Quick Links")
        UKRootChrome.install(on: controller, actions: actions, drawer: false, pageItems: [original])
        let originalGroups = controller.navigationItem.trailingItemGroups
        try #require(originalGroups.count == 3)
        let originalAccount = originalGroups[0]
        let originalSync = originalGroups[1]
        let originalPage = originalGroups[2]
        let originalAccountItems = originalAccount.barButtonItems
        let replacement = pageItem(identifier: identifier, label: "Quick Links, Drums")
        var invoked = false
        let replacementAction = UIAction(title: "Open replacement") { _ in invoked = true }
        replacement.primaryAction = replacementAction

        UKRootChrome.install(on: controller, actions: actions, drawer: false, pageItems: [replacement])

        let refreshed = controller.navigationItem.trailingItemGroups
        try #require(refreshed.count == 3)
        #expect(refreshed[0] === originalAccount)
        #expect(refreshed[1] === originalSync)
        #expect(refreshed[2] === originalPage)
        try #require(refreshed[2].barButtonItems.count == 1)
        #expect(refreshed[2].barButtonItems[0] === original)
        #expect(original.accessibilityLabel == "Quick Links, Drums")
        let installedAction = try #require(original.primaryAction)
        installedAction.performWithSender(original, target: nil)
        #expect(invoked)
        #expect(refreshed[0].barButtonItems.count == originalAccountItems.count)
        #expect(zip(refreshed[0].barButtonItems, originalAccountItems).allSatisfy { $0 === $1 })
    }

    @Test("Vertical account membership publishes a fresh group and resets the retained bell")
    func verticalRailReplacesAccountGroupOnSelectAndDeselect() throws {
        let anonymous = try chromeSession(account: nil)
        let selected = try chromeSession(account: "fixture-1")
        let actions = TestUKChromeActions(layout: Self.folded, session: anonymous)
        let controller = UIViewController()
        let page = pageItem(identifier: "fst.quick-links.open", label: "Quick Links")
        UKRootChrome.install(on: controller, actions: actions, drawer: true, pageItems: [page])
        let initial = try #require(controller.navigationItem.trailingItemGroups.first)
        let indicator = try #require(UKRootChrome.syncIndicator(in: controller.navigationItem))
        let profile = try #require(initial.barButtonItems.first)
        let pageGroup = try #require(controller.navigationItem.trailingItemGroups.last)

        actions.chromeSession = selected
        UKRootChrome.install(on: controller, actions: actions, drawer: true, pageItems: [page], animation: .accountTransition)
        let withBell = try #require(controller.navigationItem.trailingItemGroups.first)
        #expect(withBell !== initial)
        #expect(initial.barButtonItems.isEmpty)
        #expect(withBell.barButtonItems.map(\.accessibilityIdentifier) == ["fst.shell.notifications", "fst.shell.profile"])
        let bell = try #require(withBell.barButtonItems.first)
        #expect(withBell.barButtonItems.last === profile)
        #expect(bell.buttonGroup === withBell)
        #expect(profile.buttonGroup === withBell)
        if #available(iOS 26.0, *) {
            #expect(bell.identifier == "fst.shell.notifications")
            #expect(profile.identifier == "fst.shell.profile")
        }
        if #available(iOS 27.0, *) {
            #expect(bell.visibilityPriority == .high)
            #expect(profile.visibilityPriority == .high)
        }
        #expect(controller.navigationItem.trailingItemGroups.last === pageGroup)
        #expect(UKRootChrome.syncIndicator(in: controller.navigationItem) === indicator)
        UKRootChrome.install(on: controller, actions: actions, drawer: true, pageItems: [page])
        #expect(controller.navigationItem.trailingItemGroups.first === withBell)

        selected.deselectPlayer()
        UKRootChrome.install(on: controller, actions: actions, drawer: true, pageItems: [page], animation: .accountTransition)
        let deselected = try #require(controller.navigationItem.trailingItemGroups.first)
        #expect(deselected !== withBell)
        #expect(deselected.barButtonItems.count == 1)
        #expect(deselected.barButtonItems.first === profile)
        #expect(bell.buttonGroup == nil)
        #expect(profile.buttonGroup === deselected)
        if #available(iOS 26.0, *) { #expect(bell.badge == nil) }
        #expect(bell.accessibilityLabel == "Notifications")
        #expect(bell.accessibilityValue == "")
        #expect(controller.navigationItem.trailingItemGroups.last === pageGroup)
        #expect(UKRootChrome.syncIndicator(in: controller.navigationItem) === indicator)
    }

    @Test("Player switches clear the prior badge while loading in separate and combined chrome")
    func playerSwitchClearsBadgeSynchronouslyWhileLoadingThenShowsNewCount() async throws {
        let portrait = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
        ))
        let regular = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 1180, height: 820), widthClass: .regular, usesSidebarShell: true
        ))
        let counts = ["fixture-1": 3, "fixture-2": 2, "fixture-3": 0]
        for (layout, floats, slab) in [
            (Self.folded, false, false), (portrait, true, false), (regular, false, false),
            (DeviceLayout.standardPhone, true, true),
        ] {
            let session = try chromeSession(account: "fixture-1", countsByAccount: counts)
            let center = session.notificationsCenter
            let controller = UIViewController()
            let actions = TestUKChromeActions(layout: layout, floatsPageTools: floats, slabPhone: slab, session: session)
            await center.refresh(session: session)
            UKRootChrome.install(on: controller, actions: actions, drawer: false)
            let installation = try #require(UKRootChrome.existingInstallation(for: controller.navigationItem))
            let original = try #require(chromeItem(controller, identifier: slab ? "fst.shell.profile" : "fst.shell.notifications"))
            #expect(original.accessibilityLabel == (slab ? "Profile: Fixture Player 1, 3 unread notifications" : "Notifications, 3 unread"))
            if slab {
                if #available(iOS 26.0, *) { #expect(original.badge == nil && original.hidesSharedBackground) }
                #expect(installation.profileBadge.lastAppliedSample.text == "3")
            } else if #available(iOS 26.0, *) {
                #expect(original.badge == .string("3"))
            }

            let bResult = PlayerSearchResult(accountId: "fixture-2", displayName: "Second")
            let b = try SelectedPlayerIdentity(searchResult: bResult)
            try session.selectPlayer(bResult, from: await session.viewPlayer(bResult))
            center.prepareForSelection(b)
            #expect(center.unreadBadgeCount(forAccount: "fixture-1") == 0)
            #expect(center.unreadBadgeCount(forAccount: b.accountId) == 0)
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            let whileLoadingB = try #require(chromeItem(controller, identifier: slab ? "fst.shell.profile" : "fst.shell.notifications"))
            #expect(whileLoadingB === original)
            #expect(whileLoadingB.accessibilityLabel == (slab ? "Profile: Second" : "Notifications"))
            if #available(iOS 26.0, *) { #expect(whileLoadingB.badge == nil) }
            if slab { #expect(installation.profileBadge.lastAppliedSample.text == nil) }

            await center.refresh(session: session)
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            let afterB = try #require(chromeItem(controller, identifier: slab ? "fst.shell.profile" : "fst.shell.notifications"))
            #expect(afterB === original)
            #expect(afterB.accessibilityLabel == (slab ? "Profile: Second, 2 unread notifications" : "Notifications, 2 unread"))
            if slab {
                if #available(iOS 26.0, *) { #expect(afterB.badge == nil && afterB.hidesSharedBackground) }
                #expect(installation.profileBadge.lastAppliedSample.text == "2")
            } else if #available(iOS 26.0, *) {
                #expect(afterB.badge == .string("2"))
            }

            let cResult = PlayerSearchResult(accountId: "fixture-3", displayName: "Third")
            let c = try SelectedPlayerIdentity(searchResult: cResult)
            try session.selectPlayer(cResult, from: await session.viewPlayer(cResult))
            center.prepareForSelection(c)
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            #expect(afterB.accessibilityLabel == (slab ? "Profile: Third" : "Notifications"))
            if #available(iOS 26.0, *) { #expect(afterB.badge == nil) }
            if slab { #expect(installation.profileBadge.lastAppliedSample.text == nil) }
            await center.refresh(session: session)
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            let afterC = try #require(chromeItem(controller, identifier: slab ? "fst.shell.profile" : "fst.shell.notifications"))
            #expect(afterC === original)
            #expect(afterC.accessibilityLabel == (slab ? "Profile: Third" : "Notifications"))
            if #available(iOS 26.0, *) { #expect(afterC.badge == nil) }
            if slab { #expect(installation.profileBadge.lastAppliedSample.text == nil) }
        }
    }

    @Test("Badge fades, count dips and queued phases settle deterministically")
    func badgeTimelineCurvesAndQueuedPhases() {
        var timeline = UKBadgeTimeline()
        timeline.snap(to: "2")
        let out = timeline.retarget(nil, at: 10)
        #expect(out.text == "2" && out.backgroundAlpha == 1 && out.foregroundAlpha == 1)
        var previous = out
        for step in 1...11 {
            let sample = timeline.sample(at: 10 + Double(step) * 0.20 / 12)
            #expect(sample.text == "2" && !sample.settled)
            #expect(sample.backgroundAlpha < previous.backgroundAlpha)
            #expect(sample.foregroundAlpha < previous.foregroundAlpha)
            #expect(sample.backgroundAlpha == sample.foregroundAlpha)
            previous = sample
        }
        #expect(timeline.sample(at: 10.20) == UKBadgeSample(text: nil, backgroundAlpha: 0, foregroundAlpha: 0, settled: true))
        let incoming = timeline.retarget("9+", at: 11)
        #expect(incoming.text == "9+" && incoming.backgroundAlpha == 0 && incoming.foregroundAlpha == 0)
        previous = incoming
        for step in 1...15 {
            let sample = timeline.sample(at: 11 + Double(step) * 0.28 / 16)
            #expect(sample.text == "9+" && !sample.settled)
            #expect(sample.backgroundAlpha > previous.backgroundAlpha)
            #expect(sample.foregroundAlpha > previous.foregroundAlpha)
            previous = sample
        }
        #expect(timeline.sample(at: 11.28) == UKBadgeSample(text: "9+", backgroundAlpha: 1, foregroundAlpha: 1, settled: true))

        timeline.snap(to: "2")
        _ = timeline.retarget("3", at: 12)
        #expect(timeline.sample(at: 12.06).text == "2")
        #expect(timeline.sample(at: 12.06).foregroundAlpha < 1)
        let dip = timeline.sample(at: 12.12)
        #expect(dip.text == "3" && dip.backgroundAlpha == 1 && dip.foregroundAlpha == 0 && !dip.settled)
        #expect(timeline.sample(at: 12.19).backgroundAlpha == 1)
        #expect(timeline.sample(at: 12.19).foregroundAlpha > 0)
        #expect(timeline.sample(at: 12.26) == UKBadgeSample(text: "3", backgroundAlpha: 1, foregroundAlpha: 1, settled: true))

        timeline.snap(to: "2")
        _ = timeline.retarget(nil, at: 13)
        _ = timeline.retarget("9+", at: 13.08)
        #expect(timeline.sample(at: 14) == UKBadgeSample(text: "9+", backgroundAlpha: 1, foregroundAlpha: 1, settled: true))
        #expect(!timeline.isAnimating)
        timeline.snap(to: "2")
        _ = timeline.retarget("3", at: 15)
        #expect(timeline.sample(at: 16) == UKBadgeSample(text: "3", backgroundAlpha: 1, foregroundAlpha: 1, settled: true))
        #expect(!timeline.isAnimating)
    }

    @Test("Badge reversals, zero opacity and accessibility retargets do not pop or stall")
    func badgeTimelineReentrancyAndGates() {
        var timeline = UKBadgeTimeline()
        #expect(timeline.retarget(nil, at: 0).settled && !timeline.isAnimating)
        timeline.snap(to: "2")
        #expect(timeline.retarget("2", at: 0).settled && !timeline.isAnimating)

        _ = timeline.retarget(nil, at: 0)
        let fading = timeline.sample(at: 0.10)
        let reversed = timeline.retarget("2", at: 0.10)
        #expect(reversed.backgroundAlpha == fading.backgroundAlpha && reversed.foregroundAlpha == fading.foregroundAlpha)
        #expect(timeline.sample(at: 0.11).foregroundAlpha > reversed.foregroundAlpha)
        #expect(timeline.sample(at: 1).settled)

        timeline.snap(to: "2")
        _ = timeline.retarget(nil, at: 0)
        _ = timeline.retarget("9+", at: 0.08)
        #expect(timeline.sample(at: 0.19).text == "2")
        #expect(timeline.sample(at: 0.20).text == "9+")
        #expect(timeline.sample(at: 0.20).backgroundAlpha == 0)
        #expect(timeline.sample(at: 0.20 + UKBadgeTimeline.fadeInDuration).settled)

        timeline.snap(to: "2")
        _ = timeline.retarget("3", at: 0)
        let dipped = timeline.sample(at: 0.06)
        let cleared = timeline.retarget(nil, at: 0.06)
        #expect(dipped.foregroundAlpha < 1 && cleared.foregroundAlpha == dipped.foregroundAlpha)
        #expect(cleared.backgroundAlpha == 1)
        if case let .fadingOut(_, _, fromBackground, fromForeground, _) = timeline.phase {
            #expect(fromBackground == 1 && fromForeground == dipped.foregroundAlpha)
        } else { Issue.record("Expected fading out from the dipped foreground") }

        timeline.snap(to: nil)
        _ = timeline.retarget("2", at: 0)
        #expect(timeline.retarget(nil, at: 0) == UKBadgeSample(text: nil, backgroundAlpha: 0, foregroundAlpha: 0, settled: true))
        _ = timeline.retarget("2", at: 0)
        #expect(timeline.retarget("3", at: 0).text == "3")
        #expect(timeline.isAnimating)

        timeline.snap(to: "2")
        _ = timeline.retarget(nil, at: 10)
        #expect(timeline.retarget(nil, at: 10.05, allowStaleOut: false).text == nil)
        #expect(!timeline.isAnimating)
        timeline.snap(to: "2")
        _ = timeline.retarget("3", at: 10)
        #expect(timeline.retarget("3", at: 10.05, allowStaleOut: false).text == "3")
        #expect(!timeline.isAnimating)
        timeline.snap(to: nil)
        #expect(!timeline.retarget("2", at: 10, allowStaleOut: false).settled)
        #expect(timeline.sample(at: 10.28).settled)
        #expect(timeline.retarget(nil, at: .nan).settled)
        #expect(timeline.sample(at: .infinity).settled)
        timeline.snap(to: "2")
        _ = timeline.retarget(nil, at: 10)
        #expect(timeline.sample(at: -1).backgroundAlpha == 1)
        #expect(timeline.sample(at: -1).foregroundAlpha == 1)
    }

    @Test("Hosted account switch fades retained items and preserves unchanged mid-fade installs")
    func hostedSwitchFadesRetainedItemsAndPreservesMidFadeInstalls() async throws {
        guard #available(iOS 26.0, *) else { return }
        let portrait = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
        ))
        for (layout, floats, slab) in [
            (Self.folded, false, false), (portrait, true, false), (DeviceLayout.standardPhone, true, true),
        ] {
            let session = try chromeSession(account: "fixture-1", countsByAccount: ["fixture-1": 3, "fixture-2": 2])
            let actions = TestUKChromeActions(layout: layout, floatsPageTools: floats, slabPhone: slab, session: session)
            let controller = UIViewController()
            let navigation = UINavigationController(rootViewController: controller)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            window.rootViewController = navigation
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            navigation.view.layoutIfNeeded()
            await session.notificationsCenter.refresh(session: session)
            UKRootChrome.install(on: controller, actions: actions, drawer: false)
            let installation = try #require(UKRootChrome.existingInstallation(for: controller.navigationItem))
            let animator = slab ? installation.profileBadge : installation.bellBadge
            let item = slab ? installation.profile : installation.bell
            let bell = installation.bell
            let profile = installation.profile
            let group = installation.accountGroup
            let menu = profile.menu
            let gates = BadgeTestGates(now: 10)
            animator.clock = { gates.now }
            animator.reduceMotion = { false }
            animator.stillBackground = { false }
            animator.assistiveTechBlocksStaleBadge = { false }
            if slab {
                #expect(profile.badge == nil && profile.hidesSharedBackground)
                #expect(animator.lastAppliedSample == UKBadgeSample(text: "3", backgroundAlpha: 1, foregroundAlpha: 1, settled: true))
            } else {
                #expect(item.badge == .string("3"))
            }

            let bResult = PlayerSearchResult(accountId: "fixture-2", displayName: "Second")
            let b = try SelectedPlayerIdentity(searchResult: bResult)
            try session.selectPlayer(bResult, from: await session.viewPlayer(bResult))
            session.notificationsCenter.prepareForSelection(b)
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            #expect(animator.isAnimating)
            #expect(animator.lastAppliedSample.text == "3")
            #expect(installation.bell === bell && installation.profile === profile)
            if layout.sectionChrome.isVerticalBar { #expect(installation.accountGroup === group) }
            if slab {
                #expect(profile.menu != nil && profile.hidesSharedBackground && profile.badge == nil)
            } else {
                #expect(item.badge?.stringValue == "3")
            }
            let switchedMenu = profile.menu
            gates.now = 10.10
            animator.tick()
            let alpha: CGFloat
            if slab {
                alpha = animator.lastAppliedSample.backgroundAlpha
                #expect(profile.badge == nil && profile.hidesSharedBackground)
            } else {
                alpha = try #require(item.badge?.backgroundColor?.cgColor.alpha)
            }
            #expect(alpha > 0 && alpha < 1)
            UKRootChrome.install(on: controller, actions: actions, drawer: false)
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            #expect(animator.isAnimating)
            #expect(animator.lastAppliedSample.backgroundAlpha == alpha)
            if slab {
                #expect(profile.hidesSharedBackground && profile.badge == nil
                        && profile.menu === switchedMenu && menu?.children.map(\.title) == ["Profile", "Notifications"])
            } else {
                #expect(item.badge?.backgroundColor?.cgColor.alpha == alpha)
            }
            gates.now = 10.15
            animator.tick()
            #expect(animator.lastAppliedSample.backgroundAlpha < alpha)
            gates.now = 10.25
            animator.tick()
            #expect(animator.lastAppliedSample.text == nil && !animator.isAnimating)
            if slab {
                #expect(profile.hidesSharedBackground && profile.badge == nil && profile.menu === switchedMenu)
                #expect(profile.image?.size == CGSize(width: 44, height: 44))
            } else {
                #expect(item.badge == nil)
            }

            await session.notificationsCenter.refresh(session: session)
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            let loadedMenu = profile.menu
            #expect(animator.isAnimating)
            gates.now = 10.35
            animator.tick()
            #expect(animator.lastAppliedSample.backgroundAlpha < 1 && animator.lastAppliedSample.backgroundAlpha > 0)
            if slab {
                #expect(profile.hidesSharedBackground && profile.badge == nil)
            } else {
                #expect(try #require(item.badge?.backgroundColor?.cgColor.alpha) < 1)
                #expect(try #require(item.badge?.backgroundColor?.cgColor.alpha) > 0)
            }
            gates.now = 10.60
            animator.tick()
            #expect(!animator.isAnimating)
            #expect(animator.lastAppliedSample == UKBadgeSample(text: "2", backgroundAlpha: 1, foregroundAlpha: 1, settled: true))
            #expect(installation.profile === profile)
            if layout.sectionChrome.isVerticalBar { #expect(installation.accountGroup === group) }
            if slab {
                #expect(profile.menu === loadedMenu && profile.menu != nil && profile.hidesSharedBackground && profile.badge == nil)
                let badgedImage = try #require(profile.image)
                let insets = badgedImage.alignmentRectInsets
                #expect(badgedImage.size.width - insets.left - insets.right == 24)
                #expect(badgedImage.size.height - insets.top - insets.bottom == 44)
            } else {
                #expect(item.badge == .string("2") && item.badge?.backgroundColor == nil && item.badge?.foregroundColor == nil)
            }
        }
    }

    @Test("Slab Select animates a cached custom badge on the full 44 pt avatar; live gates snap")
    func slabSelectAndLiveBadgeGates() async throws {
        guard #available(iOS 26.0, *) else { return }
        let anonymous = try chromeSession(account: nil)
        let account = "badge-slab-\(UUID().uuidString)"
        let selected = try chromeSession(account: account, count: 3)
        defer { restoreUnread(account) }
        let actions = TestUKChromeActions(layout: .standardPhone, floatsPageTools: true, slabPhone: true, session: anonymous)
        let controller = ChromeMembershipController()
        let navigation = UINavigationController(rootViewController: controller)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        navigation.view.layoutIfNeeded()
        UKRootChrome.install(on: controller, actions: actions, drawer: false)
        let installation = try #require(UKRootChrome.existingInstallation(for: controller.navigationItem))
        let animator = installation.profileBadge
        let profile = installation.profile
        let gates = BadgeTestGates(now: 20)
        animator.clock = { gates.now }
        animator.reduceMotion = { gates.reduce }
        animator.stillBackground = { false }
        animator.assistiveTechBlocksStaleBadge = { gates.assistive }
        await selected.notificationsCenter.refresh(session: selected)
        actions.chromeSession = selected
        controller.chromeItem.publications.removeAll()
        UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
        #expect(controller.chromeItem.publications.isEmpty)
        #expect(animator.isAnimating && animator.lastAppliedSample.text == "3")
        #expect(animator.lastAppliedSample.backgroundAlpha == 0)
        #expect(profile.hidesSharedBackground && profile.badge == nil)
        gates.now = 20.10
        animator.tick()
        #expect(animator.lastAppliedSample.backgroundAlpha > 0 && profile.hidesSharedBackground && profile.badge == nil)
        gates.now = 20.30
        animator.tick()
        #expect(animator.lastAppliedSample == UKBadgeSample(text: "3", backgroundAlpha: 1, foregroundAlpha: 1, settled: true))
        #expect(profile.hidesSharedBackground && profile.badge == nil)

        selected.notificationsCenter.markSeen(["s2-guid-0", "s2-guid-1", "s2-guid-2"])
        UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
        #expect(animator.isAnimating && profile.hidesSharedBackground && profile.badge == nil)
        gates.now = 20.40
        animator.tick()
        #expect(animator.lastAppliedSample.backgroundAlpha < 1)
        gates.reduce = true
        animator.tick()
        #expect(animator.lastAppliedSample.text == nil && profile.hidesSharedBackground && profile.badge == nil && !animator.isAnimating)
        gates.reduce = false
        #expect(installation.profile === profile)

        restoreUnread(account)
        await selected.notificationsCenter.refresh(session: selected)
        UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
        let menu = profile.menu
        #expect(animator.isAnimating && profile.hidesSharedBackground && profile.badge == nil)
        gates.now = 20.75
        animator.tick()
        #expect(animator.lastAppliedSample.text == "3" && !animator.isAnimating && profile.menu === menu)
        selected.notificationsCenter.markSeen(["s2-guid-0", "s2-guid-1", "s2-guid-2"])
        UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
        #expect(animator.isAnimating)
        gates.assistive = true
        animator.tick()
        #expect(animator.lastAppliedSample.text == nil && profile.hidesSharedBackground && profile.badge == nil && !animator.isAnimating)
        gates.assistive = false

        restoreUnread(account)
        await selected.notificationsCenter.refresh(session: selected)
        UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
        UKRootChrome.clear(on: controller)
        #expect(profile.badge == nil && animator.lastAppliedSample.text == nil && !animator.isAnimating)
    }

    @Test("Combined avatar badge renderer preserves exact 24×44 alignment rect and caches settled badges")
    func combinedAvatarBadgeRendererPreservesAlignmentRect() {
        let metrics = RootProfileButton.MonogramMetrics.resolve(liquidGlassBar: true, inAccountPill: false)
        let bare = UKAvatarBadgeRenderer.image(
            name: "SFentonX", metrics: metrics, scale: 3,
            sample: UKBadgeSample(text: nil, backgroundAlpha: 0, foregroundAlpha: 0, settled: true)
        )
        let zeroAlpha = UKAvatarBadgeRenderer.image(
            name: "SFentonX", metrics: metrics, scale: 3,
            sample: UKBadgeSample(text: "2", backgroundAlpha: 0, foregroundAlpha: 0, settled: false)
        )
        let settledA = UKAvatarBadgeRenderer.image(
            name: "SFentonX", metrics: metrics, scale: 3,
            sample: UKBadgeSample(text: "9+", backgroundAlpha: 1, foregroundAlpha: 1, settled: true)
        )
        let settledB = UKAvatarBadgeRenderer.image(
            name: "SFentonX", metrics: metrics, scale: 3,
            sample: UKBadgeSample(text: "9+", backgroundAlpha: 1, foregroundAlpha: 1, settled: true)
        )
        let midFade = UKAvatarBadgeRenderer.image(
            name: "SFentonX", metrics: metrics, scale: 3,
            sample: UKBadgeSample(text: "9+", backgroundAlpha: 0.45, foregroundAlpha: 0.45, settled: false)
        )
        let rtlTraits = UITraitCollection(layoutDirection: .rightToLeft)
        let rtlSettled = UKAvatarBadgeRenderer.image(
            name: "SFentonX", metrics: metrics, scale: 3,
            sample: UKBadgeSample(text: "9+", backgroundAlpha: 1, foregroundAlpha: 1, settled: true),
            traits: rtlTraits
        )
        let standardTraits = UITraitCollection { traits in
            traits.userInterfaceStyle = .light
            traits.accessibilityContrast = .normal
            traits.layoutDirection = .leftToRight
            traits.preferredContentSizeCategory = .large
        }
        let highContrastTraits = standardTraits.modifyingTraits { traits in
            traits.accessibilityContrast = .high
        }
        let ax5Traits = standardTraits.modifyingTraits { traits in
            traits.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        }
        let standardImage = UKAvatarBadgeRenderer.image(
            name: "SFentonX", metrics: metrics, scale: 3,
            sample: UKBadgeSample(text: "9+", backgroundAlpha: 1, foregroundAlpha: 1, settled: true),
            traits: standardTraits
        )
        let highContrastImage = UKAvatarBadgeRenderer.image(
            name: "SFentonX", metrics: metrics, scale: 3,
            sample: UKBadgeSample(text: "9+", backgroundAlpha: 1, foregroundAlpha: 1, settled: true),
            traits: highContrastTraits
        )
        let ax5Image = UKAvatarBadgeRenderer.image(
            name: "SFentonX", metrics: metrics, scale: 3,
            sample: UKBadgeSample(text: "9+", backgroundAlpha: 1, foregroundAlpha: 1, settled: true),
            traits: ax5Traits
        )
        #expect(bare === zeroAlpha)
        #expect(settledA === settledB)
        #expect(settledA !== midFade)
        #expect(settledA !== rtlSettled)
        #expect(standardImage !== highContrastImage)
        #expect(standardImage !== ax5Image)
        #expect(bare.size == CGSize(width: 44, height: 44))
        for image in [settledA, midFade, rtlSettled, standardImage, highContrastImage, ax5Image] {
            #expect(image.size == CGSize(width: 44 + UKAvatarBadgeRenderer.horizontalOutset * 2, height: 44))
        }
        for image in [bare, settledA, midFade, rtlSettled, standardImage, highContrastImage, ax5Image] {
            let insets = image.alignmentRectInsets
            #expect(image.size.width - insets.left - insets.right == 24)
            #expect(image.size.height - insets.top - insets.bottom == 44)
        }
        // Snapped initial install must use the owning controller's traits (e.g., RTL)
        // and settled badges must refresh when traits change (contrast, Dynamic Type, style).
        let rtlController = UIViewController()
        rtlController.traitOverrides.layoutDirection = .rightToLeft
        let ltrItem = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
        let rtlItem = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
        let ltrAnimator = UKBarBadgeAnimator(item: ltrItem)
        let rtlAnimator = UKBarBadgeAnimator(item: rtlItem)
        let ltrController = UIViewController()
        ltrController.traitOverrides.layoutDirection = .leftToRight
        ltrController.traitOverrides.userInterfaceStyle = .light
        ltrController.traitOverrides.accessibilityContrast = .normal
        ltrController.traitOverrides.preferredContentSizeCategory = .large
        ltrAnimator.setPresentation(.avatarOverlay(name: "SFentonX", scale: 3, metrics: metrics), owner: ltrController)
        ltrAnimator.snap(to: "9+", owner: ltrController)
        rtlAnimator.setPresentation(.avatarOverlay(name: "SFentonX", scale: 3, metrics: metrics), owner: rtlController)
        rtlAnimator.snap(to: "9+", owner: rtlController)
        #expect(ltrItem.image !== rtlItem.image)

        let beforeContrast = ltrItem.image
        ltrController.traitOverrides.accessibilityContrast = .high
        ltrAnimator.updateOwner(ltrController)
        let afterContrast = ltrItem.image
        #expect(afterContrast !== beforeContrast)

        ltrController.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        ltrAnimator.setPresentation(.avatarOverlay(name: "SFentonX", scale: 3, metrics: metrics), owner: ltrController)
        #expect(ltrItem.image !== afterContrast)
    }

    @Test("Changed badge targets snap under motion, visibility and layout gates")
    func changedBadgeTargetsSnapUnderGates() async throws {
        guard #available(iOS 26.0, *) else { return }
        let account = "badge-gates-\(UUID().uuidString)"
        let session = try chromeSession(account: account, count: 3)
        defer { restoreUnread(account) }
        let actions = TestUKChromeActions(layout: Self.folded, session: session)
        let controller = UIViewController()
        let navigation = UINavigationController(rootViewController: controller)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        navigation.view.layoutIfNeeded()
        await session.notificationsCenter.refresh(session: session)
        UKRootChrome.install(on: controller, actions: actions, drawer: false)
        let installation = try #require(UKRootChrome.existingInstallation(for: controller.navigationItem))
        let animator = installation.bellBadge
        let bell = installation.bell
        let gates = BadgeTestGates(now: 30)
        animator.clock = { gates.now }
        animator.reduceMotion = { gates.reduce }
        animator.stillBackground = { gates.still }
        animator.assistiveTechBlocksStaleBadge = { false }
        session.notificationsCenter.markSeen(["s2-guid-0"])
        UKRootChrome.install(on: controller, actions: actions, drawer: false)
        #expect(bell.badge == .string("2") && !animator.isAnimating)
        session.notificationsCenter.markSeen(["s2-guid-1"])
        gates.reduce = true
        UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
        #expect(bell.badge == .string("1") && !animator.isAnimating)
        gates.reduce = false
        gates.still = true
        session.notificationsCenter.markSeen(["s2-guid-2"])
        UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
        #expect(bell.badge == nil && !animator.isAnimating)
        gates.still = false
        let restored = try chromeSession(account: "badge-restored-\(UUID().uuidString)", count: 1)
        actions.chromeSession = restored
        await restored.notificationsCenter.refresh(session: restored)
        UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
        #expect(animator.isAnimating)
        window.rootViewController = nil
        animator.tick()
        #expect(bell.badge == .string("1") && !animator.isAnimating)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        let next = try chromeSession(account: "badge-next-\(UUID().uuidString)", count: 2)
        actions.chromeSession = next
        await next.notificationsCenter.refresh(session: next)
        UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
        #expect(animator.isAnimating)
        actions.chromeLayout = .standardPhone
        actions.chromeFloatsPageTools = true
        UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
        #expect(!animator.isAnimating)
        UKRootChrome.clear(on: controller)
        #expect(bell.badge == nil && !animator.isAnimating)
    }

    @MainActor
    private final class BadgeTestGates {
        var now: TimeInterval
        var reduce = false
        var still = false
        var assistive = false
        init(now: TimeInterval) { self.now = now }
    }

    private func restoreUnread(_ account: String) {
        let key = "fst.notifications.seen"
        var store = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        store.removeValue(forKey: account)
        UserDefaults.standard.set(store, forKey: key)
    }

    @Test("Band selection never shows a bell, including after a selected player")
    func bandSelectionShowsNoBellAndPlayerToBandRemovesBell() async throws {
        let band = SelectedBandIdentity(bandType: .duets, teamKey: "fixture-1:fixture-2", displayName: "Band")
        let anonymous = try chromeSession(account: nil)
        let selected = try chromeSession(account: "fixture-1", count: 3)
        let bandSession = try chromeSession(account: nil, band: band)
        let actions = TestUKChromeActions(layout: Self.folded, session: anonymous)
        let controller = UIViewController()
        UKRootChrome.install(on: controller, actions: actions, drawer: true)
        let profile = try #require(chromeItem(controller, identifier: "fst.shell.profile"))
        actions.chromeSession = bandSession
        UKRootChrome.install(on: controller, actions: actions, drawer: true, animation: .accountTransition)
        #expect(chromeItem(controller, identifier: "fst.shell.notifications") == nil)
        #expect(chromeItem(controller, identifier: "fst.shell.profile") === profile)
        actions.chromeSession = selected
        await selected.notificationsCenter.refresh(session: selected)
        UKRootChrome.install(on: controller, actions: actions, drawer: true)
        let bell = try #require(chromeItem(controller, identifier: "fst.shell.notifications"))
        if #available(iOS 26.0, *) { #expect(bell.badge == .string("3")) }
        selected.notificationsCenter.prepareForSelection(nil)
        actions.chromeSession = bandSession
        UKRootChrome.install(on: controller, actions: actions, drawer: true, animation: .accountTransition)
        #expect(chromeItem(controller, identifier: "fst.shell.notifications") == nil)
        #expect(bell.accessibilityLabel == "Notifications")
        #expect(bell.accessibilityValue == "")
        if #available(iOS 26.0, *) { #expect(bell.badge == nil) }
    }

    @Test("Account transitions classify all identity and badge changes")
    func accountTransitionClassification() {
        let none = UKAccountChromeSnapshot(playerId: nil, badgeText: nil)
        let a = UKAccountChromeSnapshot(playerId: "a", badgeText: nil)
        let aBadge = UKAccountChromeSnapshot(playerId: "a", badgeText: "2")
        let b = UKAccountChromeSnapshot(playerId: "b", badgeText: nil)
        #expect(UKAccountChromeTransition.between(nil, none) == .none)
        #expect(UKAccountChromeTransition.between(nil, a) == .none)
        #expect(UKAccountChromeTransition.between(a, a) == .none)
        #expect(UKAccountChromeTransition.between(none, a) == .appear)
        #expect(UKAccountChromeTransition.between(a, none) == .disappear)
        #expect(UKAccountChromeTransition.between(a, b) == .switchAccount)
        #expect(UKAccountChromeTransition.between(a, aBadge) == .badge)
    }

    @Test("Account animation is gated by request, visibility, layout and accessibility")
    func animationPolicySuppressesInitialInstallLayoutChangeOffscreenTransitionReduceMotionAndStillBackground() throws {
        let controller = UIViewController()
        #expect(!UKRootChrome.allowsAccountAnimation(requested: .accountTransition, transition: .appear, on: controller, reduceMotion: false, stillBackground: false))
        #expect(!UKRootChrome.allowsAccountAnimation(requested: .none, transition: .appear, on: controller, reduceMotion: false, stillBackground: false))
        #expect(!UKRootChrome.allowsAccountAnimation(requested: .accountTransition, transition: .none, on: controller, reduceMotion: false, stillBackground: false))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "fst.accessibility.reduceMotion")
        defer {
            if let previous { defaults.set(previous, forKey: "fst.accessibility.reduceMotion") }
            else { defaults.removeObject(forKey: "fst.accessibility.reduceMotion") }
        }
        defaults.set(false, forKey: "fst.accessibility.reduceMotion")
        #expect(UKRootChrome.allowsAccountAnimation(requested: .accountTransition, transition: .appear, on: controller)
                == (!UIAccessibility.isReduceMotionEnabled && !DebugAnimationOverride.stillBackground))
        #expect(UKRootChrome.allowsAccountAnimation(requested: .accountTransition, transition: .appear, on: controller, reduceMotion: false, stillBackground: false))
        #expect(!UKRootChrome.allowsAccountAnimation(requested: .accountTransition, transition: .appear, on: controller, reduceMotion: true, stillBackground: false))
        #expect(!UKRootChrome.allowsAccountAnimation(requested: .accountTransition, transition: .appear, on: controller, reduceMotion: false, stillBackground: true))
        defaults.set(true, forKey: "fst.accessibility.reduceMotion")
        #expect(!UKRootChrome.allowsAccountAnimation(requested: .accountTransition, transition: .appear, on: controller))
        defaults.set(false, forKey: "fst.accessibility.reduceMotion")
        let context = UKRootChromeInstallation.LayoutContext(
            sectionChrome: .tabBar, pose: .standard, floatsPageTools: true, showsAccount: true, showsNotifications: true
        )
        #expect(context != UKRootChromeInstallation.LayoutContext(
            sectionChrome: .verticalBar(.trailing), pose: .folded, floatsPageTools: true, showsAccount: true, showsNotifications: true
        ))
        let root = UIViewController()
        let navigation = UINavigationController(rootViewController: root)
        let navWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        navWindow.rootViewController = navigation
        navWindow.makeKeyAndVisible()
        defer { navWindow.isHidden = true }
        navigation.view.layoutIfNeeded()
        #expect(root.viewIfLoaded?.window != nil)
        #expect(root.transitionCoordinator == nil)
        let pushed = UIViewController()
        navigation.pushViewController(pushed, animated: true)
        #expect(root.viewIfLoaded?.window != nil)
        #expect(root.transitionCoordinator != nil)
        #expect(!UKRootChrome.allowsAccountAnimation(
            requested: .accountTransition, transition: .appear, on: root, reduceMotion: false, stillBackground: false
        ))
    }

    @Test("Horizontal bars use UIKit item animation only for visible membership transitions")
    func horizontalBarsAnimateBellMembershipOnSelectAndDeselect() throws {
        let portrait = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 669, height: 951), widthClass: .regular, hinge: .fullyOpen
        ))
        let regular = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 1180, height: 820), widthClass: .regular, usesSidebarShell: true
        ))
        for (layout, floats) in [(portrait, true), (regular, false)] {
            let anonymous = try chromeSession(account: nil)
            let selected = try chromeSession(account: "fixture-1")
            let actions = TestUKChromeActions(layout: layout, floatsPageTools: floats, session: anonymous)
            let controller = ChromeMembershipController()
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            window.rootViewController = controller
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            #expect(controller.chromeItem.publications.map(\.1) == [false])
            controller.chromeItem.publications.removeAll()
            let previous = UserDefaults.standard.object(forKey: "fst.accessibility.reduceMotion")
            UserDefaults.standard.set(false, forKey: "fst.accessibility.reduceMotion")
            defer {
                if let previous { UserDefaults.standard.set(previous, forKey: "fst.accessibility.reduceMotion") }
                else { UserDefaults.standard.removeObject(forKey: "fst.accessibility.reduceMotion") }
            }
            actions.chromeSession = selected
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            #expect(controller.chromeItem.publications.map(\.1) == [!UIAccessibility.isReduceMotionEnabled && !DebugAnimationOverride.stillBackground])
            selected.deselectPlayer()
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            #expect(controller.chromeItem.publications.map(\.1).last == (!UIAccessibility.isReduceMotionEnabled && !DebugAnimationOverride.stillBackground))
            let oldCount = controller.chromeItem.publications.count
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            #expect(controller.chromeItem.publications.count == oldCount)

            let offscreen = ChromeMembershipController()
            let offscreenActions = TestUKChromeActions(layout: layout, floatsPageTools: floats, session: anonymous)
            UKRootChrome.install(on: offscreen, actions: offscreenActions, drawer: false)
            offscreen.chromeItem.publications.removeAll()
            offscreenActions.chromeSession = try chromeSession(account: "fixture-1")
            UKRootChrome.install(on: offscreen, actions: offscreenActions, drawer: false, animation: .accountTransition)
            #expect(offscreen.chromeItem.publications.map(\.1) == [false])

            actions.chromeLayout = layout == portrait ? regular : portrait
            actions.chromeFloatsPageTools = layout == portrait ? false : true
            actions.chromeSession = try chromeSession(account: "fixture-1")
            controller.chromeItem.publications.removeAll()
            UKRootChrome.install(on: controller, actions: actions, drawer: false, animation: .accountTransition)
            #expect(controller.chromeItem.publications.map(\.1) == [false])

            let reduced = ChromeMembershipController()
            let reducedWindow = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
            reducedWindow.rootViewController = reduced
            reducedWindow.makeKeyAndVisible()
            defer { reducedWindow.isHidden = true }
            let reducedActions = TestUKChromeActions(layout: layout, floatsPageTools: floats, session: anonymous)
            UKRootChrome.install(on: reduced, actions: reducedActions, drawer: false)
            reduced.chromeItem.publications.removeAll()
            UserDefaults.standard.set(true, forKey: "fst.accessibility.reduceMotion")
            reducedActions.chromeSession = try chromeSession(account: "fixture-1")
            UKRootChrome.install(on: reduced, actions: reducedActions, drawer: false, animation: .accountTransition)
            #expect(reduced.chromeItem.publications.map(\.1) == [false])
            UserDefaults.standard.set(false, forKey: "fst.accessibility.reduceMotion")
        }
    }

    @Test("Bell transitions preserve identifiers, exact labels and reading order at AX5")
    func accessibilityAfterBellTransitions() async throws {
        let session = try chromeSession(account: "fixture-1", count: 12)
        let actions = TestUKChromeActions(layout: Self.folded, session: session)
        let controller = UIViewController()
        let navigation = UINavigationController(rootViewController: controller)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) }
            ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        navigation.view.layoutIfNeeded()
        #expect(controller.traitCollection.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge)

        await session.notificationsCenter.refresh(session: session)
        UKRootChrome.install(on: controller, actions: actions, drawer: true)
        navigation.navigationBar.setNeedsLayout()
        navigation.navigationBar.layoutIfNeeded()
        let group = try #require(controller.navigationItem.trailingItemGroups.first)
        let bell = try #require(group.barButtonItems.first)
        let profile = try #require(group.barButtonItems.last)
        #expect(group.barButtonItems.map(\.accessibilityIdentifier) == ["fst.shell.notifications", "fst.shell.profile"])
        #expect(bell.accessibilityLabel == "Notifications, 12 unread")
        #expect(bell.accessibilityValue == "")
        #expect(bell.accessibilityHint == nil)
        #expect(profile.accessibilityLabel == "Profile: Fixture Player 1")
        #expect(profile.accessibilityHint == RootProfileButton.accessibilityHint(hasPlayer: true))
        if #available(iOS 26.0, *) { #expect(bell.badge == .string("9+")) }
        let renderedBefore = renderedIdentifiers(
            in: navigation.navigationBar, matching: ["fst.shell.notifications", "fst.shell.profile"]
        )
        if !renderedBefore.isEmpty {
            #expect(renderedBefore.map(\.identifier) == ["fst.shell.notifications", "fst.shell.profile"])
            #expect(renderedBefore.first?.label == "Notifications, 12 unread")
            #expect(renderedBefore.last?.label == "Profile: Fixture Player 1")
        }

        session.deselectPlayer()
        UKRootChrome.install(on: controller, actions: actions, drawer: true)
        navigation.navigationBar.setNeedsLayout()
        navigation.navigationBar.layoutIfNeeded()
        #expect(controller.navigationItem.trailingItemGroups.first?.barButtonItems.map(\.accessibilityIdentifier) == ["fst.shell.profile"])
        #expect(bell.accessibilityLabel == "Notifications")
        #expect(bell.accessibilityValue == "")
        #expect(profile.accessibilityLabel == "Choose Profile")
        let renderedAfter = renderedIdentifiers(
            in: navigation.navigationBar, matching: ["fst.shell.notifications", "fst.shell.profile"]
        )
        #expect(!renderedAfter.contains(where: { $0.identifier == "fst.shell.notifications" }))
        if let renderedProfile = renderedAfter.first {
            #expect(renderedProfile.identifier == "fst.shell.profile")
            #expect(renderedProfile.label == "Choose Profile")
        }
    }

    private func renderedIdentifiers(
        in root: UIView, matching identifiers: Set<String>
    ) -> [(identifier: String, label: String?)] {
        var found: [(identifier: String, label: String?)] = []
        func visit(_ object: Any) {
            if let view = object as? UIView {
                guard !view.isHidden, view.alpha > 0.01 else { return }
                if let id = view.accessibilityIdentifier, identifiers.contains(id) {
                    found.append((id, view.accessibilityLabel))
                }
                if let elements = view.accessibilityElements {
                    for element in elements { visit(element) }
                }
                for child in view.subviews { visit(child) }
            } else if let element = object as? UIAccessibilityElement,
                      let id = element.accessibilityIdentifier, identifiers.contains(id) {
                found.append((id, element.accessibilityLabel))
            }
        }
        visit(root)
        return found
    }

    private func chromeItem(_ controller: UIViewController, identifier: String) -> UIBarButtonItem? {
        let item = controller.navigationItem
        return (item.trailingItemGroups.flatMap(\.barButtonItems) + (item.rightBarButtonItems ?? [])).first {
            $0.accessibilityIdentifier == identifier
        }
    }

    private func chromeSession(
        account: String?, count: Int = 0, countsByAccount: [String: Int] = [:], band: SelectedBandIdentity? = nil
    ) throws -> FestivalSession {
        let client = try FestivalAPI(
            baseURL: URL(string: "http://localhost")!,
            transport: S2NotificationsTransport(rowCount: count, countsByAccount: countsByAccount)
        )
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.chrome.\(UUID().uuidString)"))
        if let account {
            restoreUnread(account)
            defaults.set(Data("""
            {"accountId":"\(account)","displayName":"Fixture Player 1"}
            """.utf8), forKey: SelectedPlayerIdentity.storageKey)
        }
        return FestivalSession(factory: { client }, selectionStorage: defaults, debugSelectedBand: band)
    }

    @Test("Forwarded split tools keep Back and do not add a drawer")
    func forwardedSplitToolsHaveOneOwner() throws {
        let leading = UIViewController()
        let displayEdge = UIViewController()
        let actions = TestUKChromeActions(layout: Self.folded)
        let paths = pageItem(identifier: "fst.song-detail.paths", label: "Paths")
        let quickLinks = pageItem(identifier: "fst.quick-links.open", label: "Quick Links")
        let listMenu = UIMenu(title: "List sections", children: [])
        quickLinks.menu = listMenu
        let back = UIBarButtonItem(
            image: UIImage(systemName: "chevron.backward"), style: .plain, target: nil, action: nil
        )
        back.accessibilityIdentifier = "fst.split.close"
        displayEdge.navigationItem.leftBarButtonItem = back

        UKRootChrome.install(on: leading, actions: actions, drawer: true, pageItems: [paths, quickLinks])
        UKRootChrome.clear(on: leading)
        UKRootChrome.install(
            on: displayEdge, actions: actions, drawer: false,
            pageItems: [paths, quickLinks], forwardsPageItems: true
        )

        #expect(leading.navigationItem.leftBarButtonItem == nil)
        #expect(leading.navigationItem.trailingItemGroups.isEmpty)
        #expect((leading.navigationItem.rightBarButtonItems ?? []).isEmpty)
        #expect(displayEdge.navigationItem.leftBarButtonItem === back)
        #expect(displayEdge.navigationItem.leadingItemGroups.isEmpty)
        #expect(displayEdge.navigationItem.centerItemGroups.isEmpty)
        #expect(displayEdge.navigationItem.trailingItemGroups.count == 3)
        #expect(displayEdge.navigationItem.trailingItemGroups[0].barButtonItems.map(\.accessibilityIdentifier) ==
                ["fst.shell.notifications", "fst.shell.profile"])
        #expect(displayEdge.navigationItem.trailingItemGroups[1].barButtonItems.first?.customView is UKSyncActivityIndicator)
        #expect(displayEdge.navigationItem.trailingItemGroups[2].barButtonItems.map(\.accessibilityIdentifier) ==
                ["fst.song-detail.paths", "fst.quick-links.open"])
        #expect(displayEdge.navigationItem.trailingItemGroups
            .flatMap(\.barButtonItems)
            .allSatisfy { $0.accessibilityIdentifier != "fst.shell.drawer.open" })

        let pinned = pageItem(identifier: "fst.detail.pinned", label: "Pinned")
        UKRootChrome.installLeadingRailItems([pinned], on: displayEdge)
        #expect(displayEdge.navigationItem.leadingItemGroups.count == 1)
        #expect(displayEdge.navigationItem.leadingItemGroups[0].barButtonItems.first === pinned)
        UKRootChrome.installLeadingRailItems([], on: displayEdge)
        #expect(displayEdge.navigationItem.leadingItemGroups.isEmpty)
        #expect(displayEdge.navigationItem.leftBarButtonItem === back)

        let installedQuickLinks = try #require(displayEdge.navigationItem.trailingItemGroups[2].barButtonItems.last)
        let detailLinks = pageItem(identifier: "fst.quick-links.open", label: "Quick Links")
        let detailMenu = UIMenu(title: "Detail sections", children: [])
        detailLinks.menu = detailMenu
        UKRootChrome.install(
            on: displayEdge, actions: actions, drawer: false, pageItems: [paths, detailLinks], forwardsPageItems: true
        )
        #expect(displayEdge.navigationItem.trailingItemGroups[2].barButtonItems.last === installedQuickLinks)
        #expect(displayEdge.navigationItem.trailingItemGroups[2].barButtonItems.map(\.accessibilityIdentifier) ==
                ["fst.song-detail.paths", "fst.quick-links.open"])
        #expect(installedQuickLinks.menu?.title == "Detail sections")
        #expect(quickLinks.menu?.title == "List sections")
        #expect(displayEdge.navigationItem.leadingItemGroups.isEmpty)
        #expect(displayEdge.navigationItem.leftBarButtonItem === back)
    }

    @Test("The vertical bar keeps its compact native page title while horizontal chrome keeps its presentation")
    func titlePolicyKeepsOneNativeTitle() {
        for chrome in [DeviceLayout.SectionChrome.verticalBar(.leading), .verticalBar(.trailing)] {
            for mode in [FestivalTitlePlacement.PageMode.automatic, .inline, .large] {
                #expect(UKPageTitlePolicy.displayMode(
                    mode, floatsPageTools: false, keepsNativeMode: false, chrome: chrome
                ) == .inline)
                #expect(UKPageTitlePolicy.displayMode(
                    mode, floatsPageTools: true, keepsNativeMode: true, chrome: chrome
                ) == .inline)
                #expect(UKPageTitlePolicy.keepsNavigationBarVisible(
                    requested: false, chrome: chrome
                ))
            }
        }
        #expect(UKPageTitlePolicy.displayMode(
            .large, floatsPageTools: true, keepsNativeMode: false, chrome: .tabBar
        ) == .inline)
        #expect(UKPageTitlePolicy.displayMode(
            .large, floatsPageTools: true, keepsNativeMode: true, chrome: .tabBar
        ) == .large)
        #expect(!UKPageTitlePolicy.keepsNavigationBarVisible(
            requested: false, chrome: .tabBar
        ))
        #expect(UKPageTitlePolicy.keepsNavigationBarVisible(
            requested: true, chrome: .tabBar
        ))
    }

    @Test("Only Statistics resets after the new section is selected")
    func sectionSelectionKeepsThePathResetPolicy() {
        #expect(UKSectionSelection(previous: .statistics, next: .songs).resetAfterSelection == .statistics)
        #expect(UKSectionSelection(previous: .songs, next: .statistics).resetAfterSelection == nil)
        #expect(UKSectionSelection(previous: .songs, next: .songs).resetAfterSelection == nil)
    }

    @Test("Pinned page actions occupy their own high-priority leading group")
    func pinnedActionsUseLeadingGroup() {
        let controller = UIViewController()
        let pinned = pageItem(identifier: "fst.player.select", label: "Select Player")
        UKRootChrome.installLeadingRailItems([pinned], on: controller)
        let group = controller.navigationItem.leadingItemGroups.first
        #expect(controller.navigationItem.leadingItemGroups.count == 1)
        #expect(group?.representativeItem == nil)
        #expect(group?.barButtonItems.first === pinned)
        if #available(iOS 27.0, *) {
            #expect(pinned.visibilityPriority == .high)
        }
        #expect(controller.navigationItem.leftItemsSupplementBackButton)

        UKRootChrome.installLeadingRailItems([], on: controller)
        #expect(controller.navigationItem.leadingItemGroups.isEmpty)
        #expect(!controller.navigationItem.leftItemsSupplementBackButton)
    }

    private func pageItem(identifier: String, label: String) -> UIBarButtonItem {
        let item = UIBarButtonItem(title: label, image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: []))
        item.accessibilityIdentifier = identifier
        item.accessibilityLabel = label
        return item
    }

    private func assertVisible(_ tools: UKFloatingPageToolsView) {
        #expect(tools.alpha == 1)
        #expect(!tools.isHidden)
        #expect(tools.isUserInteractionEnabled)
        #expect(!tools.accessibilityElementsHidden)
    }

    private func button(identifiedBy identifier: String, in view: UIView) -> UIButton? {
        if let button = view as? UIButton, button.accessibilityIdentifier == identifier {
            return button
        }
        for subview in view.subviews {
            if let match = button(identifiedBy: identifier, in: subview) { return match }
        }
        return nil
    }
}

@MainActor
@Suite("UIKit root chrome reconciliation")
struct UKRootChromeReconcileTests {
    @Test func forwardedQuickLinksValuesStayLiveWithoutChromeChanges() async throws {
        let controller = QuickLinksController()
        let links = UKQuickLinks(controller: controller, title: "Sections", sections: [
            QuickLinkSection(id: "a", title: "A"), QuickLinkSection(id: "b", title: "B")
        ])
        var chrome = 0
        var active = 0
        links.onToolChange = { chrome += 1 }
        links.onActiveSectionChange = { active += 1 }
        let source = try #require(links.tool?.item)
        let installation = UKRootChromeInstallation()
        let retained = try #require(installation.reconcile([source], scope: "split").first as? UKForwardedBarButtonItem)
        let floating = UKFloatingPageToolsView()
        floating.update(tools: [try #require(links.tool)], scope: nil, covered: false)
        let button = try #require(floating.subviews.flatMap(\.subviews).first { $0 is UIButton } as? UIButton)
        controller.jump(to: "b")
        for _ in 0..<8 {
            await Task.yield()
            try await Task.sleep(for: .milliseconds(10))
            if source.accessibilityValue == "B" { break }
        }
        #expect(source.accessibilityValue == "B")
        #expect(retained.accessibilityValue == "B")
        #expect(button.accessibilityValue == "B")
        #expect(chrome == 0)
        #expect(active == 1)
        let replacement = try #require(installation.reconcile([source], scope: "split").first)
        #expect(replacement === retained)
        #expect(replacement.accessibilityValue == "B")
        for index in 0..<20 {
            controller.jump(to: index.isMultiple(of: 2) ? "a" : "b")
            for _ in 0..<8 {
                await Task.yield()
                try await Task.sleep(for: .milliseconds(10))
                if source.accessibilityValue == (index.isMultiple(of: 2) ? "A" : "B") { break }
            }
            #expect(retained.accessibilityValue == source.accessibilityValue)
            #expect(button.accessibilityValue == source.accessibilityValue)
        }
        #expect(chrome == 0)
        #expect(active == 21)

        // Title change updates ToolButton's sheet and fires onToolChange.
        controller.configure(title: "Updated Sections", explicit: [
            QuickLinkSection(id: "a", title: "A"), QuickLinkSection(id: "b", title: "B")
        ])
        for _ in 0..<8 {
            await Task.yield()
            try await Task.sleep(for: .milliseconds(10))
            if chrome == 1 { break }
        }
        #expect(chrome == 1)
        let updatedTool = try #require(links.tool)
        #expect(updatedTool.sheet?.title == "Updated Sections")
        floating.update(tools: [updatedTool], scope: nil, covered: false)
        #expect(button.accessibilityValue == source.accessibilityValue)
    }

    @Test("Songs filter actions and Rivals sheet Quick Links update active values without chrome churn")
    func quickLinksConsumerActiveSectionCallbacksStayLive() async throws {
        // 1. Songs filter actions quickLinks button updates accessibilityValue directly via setQuickLinksValue.
        let actions = UKSongsFilterActions()
        actions.setQuickLinksValue("B")
        let songsQuickLinksButton = try #require(
            actions.subviews.flatMap { [$0] + $0.subviews }.compactMap { $0 as? UIButton }
                .first { $0.accessibilityIdentifier == "fst.quick-links.open" }
        )
        #expect(songsQuickLinksButton.accessibilityValue == "B")

        // 2. Rivals sheet page wires onActiveSectionChange via makeQuickLinks and keeps sheet bar item live.
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let page = UKRivalsPageViewController(context: UKContext(session: session).with { $0.surface = .sheet })
        page.makeQuickLinks(title: "Rivals")
        let links = try #require(page.quickLinks)
        links.controller.configure(title: "Rivals", explicit: [
            QuickLinkSection(id: "a", title: "A"), QuickLinkSection(id: "b", title: "B"),
        ])
        for _ in 0..<8 {
            await Task.yield()
            try await Task.sleep(for: .milliseconds(10))
            if links.tool != nil { break }
        }
        page.refreshSheetTools()
        let initialItem = try #require(page.navigationItem.rightBarButtonItems?.first)
        links.controller.jump(to: "b")
        for _ in 0..<8 {
            await Task.yield()
            try await Task.sleep(for: .milliseconds(10))
            if initialItem.accessibilityValue == "B" { break }
        }
        #expect(page.navigationItem.rightBarButtonItems?.first === initialItem)
        #expect(initialItem.accessibilityValue == "B")

        // 3. Real account/sync update on session does not invalidate split retained Quick Links anchor.
        session.setPublicationForTesting(publicationId: 7)
        let installation = UKRootChromeInstallation()
        let source = try #require(links.tool?.item)
        let retained = try #require(installation.reconcile([source], scope: "split").first)
        let player = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
        {"accountId":"44444444444444444444444444444444","displayName":"Chrome Test Player"}
        """.utf8))
        let profile = try JSONDecoder().decode(PlayerProfileResponse.self, from: Data("""
        {"accountId":"44444444444444444444444444444444","displayName":"Chrome Test Player","totalScores":0,"scores":[]}
        """.utf8))
        try session.selectPlayer(player, from: PlayerProfilePayload(
            profile: profile, state: .available, publicationId: 7, observedPublicationId: 7, isStale: false
        ))
        session.bumpSyncRevisions([.publication, .selectedPlayerScores])
        await Task.yield()
        let afterSync = try #require(installation.reconcile([source], scope: "split").first)
        #expect(afterSync === retained)
        #expect(afterSync.accessibilityValue == "B")
    }

    private static let states: [UIControl.State] = [
        .normal, .highlighted, .disabled, .selected, .focused,
    ]

    @Test("Split anchors retain every title-state attribute")
    func splitScopeCopiesTitleAttributes() throws {
        let source = styledItem(scope: "split")
        let retained = UKRootChromeInstallation().reconcile([source], scope: "split")
        let item = try #require(retained.first)
        #expect(item !== source)
        for state in Self.states {
            let color = item.titleTextAttributes(for: state)?[.foregroundColor] as? UIColor
            let sourceColor =
                source.titleTextAttributes(for: state)?[.foregroundColor] as? UIColor
            #expect(color == sourceColor)
        }
    }

    @Test("Leading anchors retain style, priority, axis and platter separation")
    func leadingScopeRetainsNativeBarState() throws {
        let installation = UKRootChromeInstallation()
        let original = styledItem(scope: "leading")
        let retained = try #require(
            installation.reconcile([original], scope: "leading").first
        )
        let replacement = styledItem(scope: "replacement")
        replacement.accessibilityIdentifier = original.accessibilityIdentifier
        let refreshed = try #require(
            installation.reconcile([replacement], scope: "leading").first
        )
        #expect(refreshed === retained)
        #expect(refreshed.style == replacement.style)
        #expect(refreshed.accessibilityLabel == replacement.accessibilityLabel)
        if #available(iOS 26.0, *) {
            #expect(refreshed.sharesBackground == replacement.sharesBackground)
        }
        if #available(iOS 27.0, *) {
            #expect(refreshed.visibilityPriority == replacement.visibilityPriority)
        }
        if #available(iOS 27.1, *) {
            #expect(refreshed.axisBehavior == replacement.axisBehavior)
        }
    }

    private func styledItem(scope: String) -> UIBarButtonItem {
        let item = UIBarButtonItem(title: "Item Shop")
        item.accessibilityIdentifier = "fst.song-detail.shop"
        item.accessibilityLabel = "Item Shop \(scope)"
        item.style = .done
        for (index, state) in Self.states.enumerated() {
            item.setTitleTextAttributes(
                [.foregroundColor: UIColor(
                    white: CGFloat(index + 1) / 10, alpha: 1
                )],
                for: state
            )
        }
        if #available(iOS 26.0, *) { item.sharesBackground = false }
        if #available(iOS 27.0, *) { item.visibilityPriority = .high }
        if #available(iOS 27.1, *) { item.axisBehavior = .verticalPreferred }
        return item
    }
}

/// Rendering coverage for the two native UIKit Close surfaces.
@MainActor
@Suite("UKSystemClose rendering")
struct UKSystemCloseRenderTests {
    @Test("Flyout Close is primary text while sheet Close stays prominent")
    func flyoutAndSheetHaveDistinctRenderedStyles() throws {
        let flyout = render(.navigationFlyout)
        let sheet = render(.sheet)

        #expect(flyout.bounds.width >= 44)
        #expect(flyout.bounds.height >= 44)
        #expect(sheet.bounds.width >= 44)
        #expect(sheet.bounds.height >= 44)
        if #available(iOS 26.0, *) {
            #expect(flyout.configuration?.baseForegroundColor == BrandUIColors.textPrimary)
            #expect(sheet.configuration?.baseForegroundColor != BrandUIColors.textPrimary)
            #expect(flyout.configuration?.cornerStyle == .capsule)
            #expect(sheet.configuration?.cornerStyle == .capsule)
        }
    }

    private func render(_ surface: UKSystemClose.Surface) -> UIButton {
        let button = UKSystemClose.button(
            label: "Close", identifier: "fst.test.close", surface: surface
        ) {}
        let host = UIViewController()
        host.view.backgroundColor = .black
        button.translatesAutoresizingMaskIntoConstraints = false
        host.view.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: host.view.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: host.view.centerYAnchor)
        ])
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        window.tintColor = BrandUIColors.accentBlue
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        defer { window.isHidden = true }
        return button
    }
}

/// Visibility geometry shared with the Notifications sheet.
@MainActor
@Suite("Notification seen visibility")
struct NotificationSeenVisibilityTests {
    @Test("The threshold is inclusive, tall rows use the viewport, and candidates are strict")
    func visibilityRules() {
        let viewport = CGRect(x: 0, y: 40, width: 100, height: 160)
        #expect(NotificationSeenVisibility.visibleRatio(
            row: CGRect(x: 0, y: 60, width: 100, height: 100), viewport: CGRect(x: 0, y: 50, width: 100, height: 100)
        ) >= NotificationSeenVisibility.threshold)
        #expect(NotificationSeenVisibility.visibleRatio(
            row: CGRect(x: 0, y: 60.1, width: 100, height: 100), viewport: CGRect(x: 0, y: 50, width: 100, height: 100)
        ) < NotificationSeenVisibility.threshold)
        #expect(NotificationSeenVisibility.visibleRatio(
            row: CGRect(x: 0, y: 0, width: 100, height: 0), viewport: viewport
        ) == 0)
        #expect(NotificationSeenVisibility.visibleRatio(
            row: CGRect(x: 0, y: 40, width: 100, height: 300), viewport: viewport
        ) == 1)
        #expect(NotificationSeenVisibility.observed(
            rows: [
                (id: "header", frame: CGRect(x: 0, y: 30, width: 100, height: 20)),
                (id: "visible", frame: CGRect(x: 0, y: 40, width: 100, height: 40)),
                (id: "other", frame: CGRect(x: 0, y: 80, width: 100, height: 40))
            ],
            viewport: viewport, candidates: ["header", "visible"]
        ) == ["visible"])
    }
}

/// Keyless notifications fixture for the hosted iOS visibility test.
private actor S2NotificationsTransport: HTTPTransport {
    private let rowCount: Int
    private let countsByAccount: [String: Int]

    init(rowCount: Int = 24, countsByAccount: [String: Int] = [:]) {
        self.rowCount = rowCount
        self.countsByAccount = countsByAccount
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET" else {
            throw FestivalAPIError.invalidResponse
        }
        let headers = ["X-FST-Publication-Id": "7"]
        switch url.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            return HTTPResult(status: 200, data: Data("""
            {"count":1,"currentSeason":40,"songs":[
              {"songId":"fixture-song","title":"Fixture Anthem","artist":"The Fixtures",
               "album":null,"year":2024,"durationSeconds":180,"albumArt":null,
               "difficulty":null,"pathArtifactGenerationId":null}
            ]}
            """.utf8), headers: headers)
        case let path where path.hasPrefix("/api/player/") && path.hasSuffix("/notifications"):
            let accountId = path.split(separator: "/").dropFirst(2).first.map(String.init) ?? "fixture-1"
            let count = countsByAccount[accountId] ?? rowCount
            let rows = (0..<count).map { index in
                """
                {"eventId":\(index + 1),"notificationGuid":"s2-guid-\(index)",
                 "accountId":"\(accountId)","eventKind":"player_fc_achieved",
                 "songId":"fixture-song","instrument":"Solo_Bass",
                 "detectedAt":"2024-01-04T00:00:00Z",
                 "expiresAt":"2024-02-04T00:00:00Z"}
                """
            }
            return HTTPResult(status: 200, data: Data("""
            {"generatedAt":"2024-01-05T00:00:00Z","expiresAfterHours":72,
             "sourceRunId":1,"sourceCompletedAt":"2024-01-05T00:00:00Z",
             "notificationsGenerated":true,"items":[\(rows.joined(separator: ","))]}
            """.utf8), headers: headers)
        case let path where path.hasPrefix("/api/player/"):
            let accountId = path.split(separator: "/").dropFirst(2).first.map(String.init) ?? "fixture-1"
            return HTTPResult(status: 200, data: Data("""
            {"accountId":"\(accountId)","displayName":null,"totalScores":0,"scores":[]}
            """.utf8), headers: headers)
        default:
            throw FestivalAPIError.httpStatus(404)
        }
    }
}

/// Hosted iOS coverage for visibility collection and no-op seen persistence.
@MainActor
@Suite("UIKit notification seen visibility")
struct UIKitNotificationSeenTests {
    @Test("Observed rows flush at idle and the open snapshot stays stable")
    func observedRowsFlushAtIdle() async throws {
        let (session, defaults, suite) = try makeSession()
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = session.notificationsCenter
        await center.refresh(session: session)
        #expect(center.unreadCount == 24)

        let controller = UKNotificationsViewController(session: session) { _, _ in }
        let navigation = UINavigationController(rootViewController: controller)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 520))
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        navigation.view.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        controller.view.setNeedsLayout()
        navigation.view.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        controller.viewDidAppear(false)
        controller.collectObservedRowsForTesting()

        let initiallyObserved = controller.pendingSeenForTesting
        #expect(!initiallyObserved.isEmpty)
        #expect(initiallyObserved.count < 24)
        #expect(center.unreadCount == 24)
        let originalItems = controller.renderedItemIDsForTesting
        controller.flushPendingSeenForTesting()
        #expect(center.unreadCount == 24 - initiallyObserved.count)
        #expect(controller.renderedItemIDsForTesting == originalItems)

        let collection = try #require(controller.ukModalScrollView as? UICollectionView)
        collection.setContentOffset(
            CGPoint(x: 0, y: collection.contentOffset.y + collection.bounds.height), animated: false
        )
        collection.layoutIfNeeded()
        controller.collectObservedRowsForTesting()
        let afterScroll = controller.pendingSeenForTesting
        #expect(!afterScroll.isEmpty)
        #expect(center.unreadCount == 24 - initiallyObserved.count)
        controller.flushPendingSeenForTesting()
        #expect(center.unreadCount == 24 - initiallyObserved.union(afterScroll).count)
    }

    /// The retained slab-iPhone avatar is the one system account menu.
    @MainActor
    @Suite("UIKit account menu")
    struct UIKitAccountMenuTests {
        @Test("The combined account label retains exact unread counts", arguments: [0, 1, 24])
        func combinedAccountLabelKeepsExactUnreadCount(_ count: Int) async throws {
            let client = try FestivalAPI(
                baseURL: URL(string: "http://localhost")!,
                transport: S2NotificationsTransport(rowCount: count)
            )
            let suite = "fst.tests.s2-count.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(
                Data(#"{"accountId":"fixture-1","displayName":"Fixture Player 1"}"#.utf8),
                forKey: SelectedPlayerIdentity.storageKey
            )
            let session = FestivalSession(factory: { client }, selectionStorage: defaults)
            await session.notificationsCenter.refresh(session: session)
            let phone = DeviceLayout.resolve(LayoutSignals(
                size: CGSize(width: 402, height: 874), widthClass: .compact
            ))
            let controller = UIViewController()

            UKRootChrome.install(
                on: controller,
                actions: TestUKChromeActions(
                    layout: phone, floatsPageTools: true, slabPhone: true, session: session
                ),
                drawer: true
            )

            let installation = try #require(UKRootChrome.existingInstallation(for: controller.navigationItem))
            let profile = try #require(controller.navigationItem.rightBarButtonItems?.first)
            let suffix = count == 0 ? "" : count == 1 ? ", 1 unread notification" : ", \(count) unread notifications"
            #expect(profile.accessibilityLabel == "Profile: Fixture Player 1\(suffix)")
            #expect(profile.accessibilityValue == "")
            #expect((profile.menu?.children.last as? UIAction)?.subtitle
                    == (count == 0 ? nil : "\(count) unread"))
            if #available(iOS 26.0, *) {
                #expect(profile.badge == nil)
                #expect(profile.hidesSharedBackground)
            }
            #expect(installation.profileBadge.lastAppliedSample.text == NotificationBadge.text(unreadCount: count))
        }

        @Test("The selected avatar carries its badge and fixed Profile/Notifications menu")
        func selectedAvatarInstallsMenu() async throws {
            let client = try FestivalAPI(
                baseURL: URL(string: "http://localhost")!,
                transport: S2NotificationsTransport(rowCount: 3)
            )
            let suite = "fst.tests.s2-menu.\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(
                Data(#"{"accountId":"fixture-1","displayName":"Fixture Player 1"}"#.utf8),
                forKey: SelectedPlayerIdentity.storageKey
            )
            let session = FestivalSession(factory: { client }, selectionStorage: defaults)
            await session.notificationsCenter.refresh(session: session)
            let phone = DeviceLayout.resolve(LayoutSignals(
                size: CGSize(width: 402, height: 874), widthClass: .compact
            ))
            let actions = TestUKChromeActions(
                layout: phone, floatsPageTools: true, slabPhone: true, session: session
            )
            let controller = UIViewController()

            UKRootChrome.install(on: controller, actions: actions, drawer: true)

            let installation = try #require(UKRootChrome.existingInstallation(for: controller.navigationItem))
            let items = try #require(controller.navigationItem.rightBarButtonItems)
            #expect(items.count == 3)
            let profile = try #require(items.first)
            #expect(items.last?.customView is UKSyncActivityIndicator)
            #expect(profile.accessibilityIdentifier == "fst.shell.profile")
            #expect(profile.menu?.children.map(\.title) == ["Profile", "Notifications"])
            #expect((profile.menu?.children.last as? UIAction)?.subtitle == "3 unread")
            #expect(profile.primaryAction == nil)
            #expect(profile.preferredMenuElementOrder == .fixed)
            #expect(profile.accessibilityLabel ==
                    "Profile: Fixture Player 1, 3 unread notifications")
            #expect(profile.accessibilityValue == "")
            #expect(profile.accessibilityHint == "Shows Profile and Notifications")
            let image = try #require(profile.image)
            let insets = image.alignmentRectInsets
            let metrics = RootProfileButton.MonogramMetrics.current(inAccountPill: false)
            #expect(image.size == CGSize(
                width: metrics.diameter + UKAvatarBadgeRenderer.horizontalOutset * 2,
                height: metrics.diameter
            ))
            #expect(image.size.width - insets.left - insets.right == metrics.diameter - metrics.overhang * 2)
            #expect(image.size.height - insets.top - insets.bottom == metrics.diameter)
            #expect(installation.profileBadge.lastAppliedSample.text == "3")
            if #available(iOS 26.0, *) {
                #expect(metrics.diameter == 44)
                #expect(image.size.width - insets.left - insets.right == 24)
                #expect(profile.badge == nil)
                #expect(profile.hidesSharedBackground)
            } else {
                #expect(metrics.diameter == 30)
                #expect(image.size.width - insets.left - insets.right == 30)
            }

            let originalMenu = try #require(profile.menu)
            (profile.menu?.children.first as? UIAction)?.performWithSender(nil, target: nil)
            (profile.menu?.children.last as? UIAction)?.performWithSender(nil, target: nil)
            #expect(actions.pressedProfile == 1)
            #expect(actions.openedNotifications == 1)
            UKRootChrome.install(on: controller, actions: actions, drawer: true)
            #expect(profile.menu === originalMenu)

            session.notificationsCenter.markSeen(["s2-guid-0"])
            UKRootChrome.install(on: controller, actions: actions, drawer: true)
            #expect(profile.menu !== originalMenu)
            #expect((profile.menu?.children.last as? UIAction)?.subtitle == "2 unread")

            session.deselectPlayer()
            UKRootChrome.install(on: controller, actions: actions, drawer: true)
            #expect(profile.menu == nil)
            #expect(profile.primaryAction != nil)
            #expect(profile.accessibilityLabel == "Choose Profile")
            if #available(iOS 26.0, *) { #expect(profile.badge == nil) }
        }
    }

    private func makeSession() throws -> (FestivalSession, UserDefaults, String) {
        let client = try FestivalAPI(
            baseURL: URL(string: "http://localhost")!,
            transport: S2NotificationsTransport()
        )
        let suite = "fst.tests.s2-seen.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(
            Data(#"{"accountId":"fixture-1","displayName":"Fixture Player"}"#.utf8),
            forKey: SelectedPlayerIdentity.storageKey
        )
        return (
            FestivalSession(factory: { client }, selectionStorage: defaults),
            defaults,
            suite
        )
    }
}

@MainActor
@Suite("UIKit drawer gesture policy")
struct UIKitDrawerMotionPolicyTests {
    @Test("Sheet and flyout Close use one factory with per-surface styles")
    func closeUsesSharedFactoryWithSurfaceStyle() throws {
        let sheet = UKSystemClose.barButton(identifier: "fst.test.sheet.close") {}
        let flyout = UKSystemClose.barButton(
            identifier: "fst.test.flyout.close", surface: .navigationFlyout
        ) {}
        if #available(iOS 26.0, *) {
            #expect(sheet.style == .prominent)
            #expect(flyout.style == .plain)
            #expect(flyout.tintColor == BrandUIColors.textPrimary)
        } else {
            #expect(sheet.style == .done)
            #expect(flyout.style == .plain)
            #expect(flyout.tintColor == BrandUIColors.textPrimary)
        }
        let actions = TestUKChromeActions(layout: .standardPhone)
        let drawer = UKDrawerViewController(
            session: actions.chromeSession, layout: { actions.chromeLayout }, visibleSections: [.songs],
            hideShop: false, selected: .songs, topRoute: nil, showsSearch: false, searchActive: false,
            closesOnEscape: false, footerScrolls: false, slides: false,
            onIntent: { _ in }, onClose: {}, onReopen: {}, onDismissed: {}
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = drawer
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        drawer.view.layoutIfNeeded()
        let button = try #require(descendants(of: drawer.view)
            .compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == "fst.shell.drawer.close" })

        #expect(button.accessibilityLabel == "Close Navigation")
        #expect(button.accessibilityTraits.contains(.button))
        #expect(button.bounds.width >= 44)
        #expect(button.bounds.height >= 44)
        if #available(iOS 26.0, *) {
            #expect(button.configuration?.cornerStyle == .capsule)
            #expect(button.configuration?.baseForegroundColor == BrandUIColors.textPrimary)
        }
    }

    @Test("Deselect is a smaller neutral pill inside an unchanged 44 pt target")
    func deselectIsSecondaryWithFullHitTarget() throws {
        let actions = TestUKChromeActions(layout: .standardPhone)
        let drawer = UKDrawerViewController(
            session: actions.chromeSession, layout: { actions.chromeLayout }, visibleSections: [.songs],
            hideShop: false, selected: .songs, topRoute: nil, showsSearch: false, searchActive: false,
            closesOnEscape: false, footerScrolls: false, slides: false,
            onIntent: { _ in }, onClose: {}, onReopen: {}, onDismissed: {}
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = drawer
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        drawer.view.layoutIfNeeded()
        let deselect = try #require(descendants(of: drawer.view)
            .compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == "fst.shell.drawer.deselect-profile" })
        let profile = try #require(descendants(of: drawer.view)
            .first { $0.accessibilityIdentifier == "fst.shell.drawer.view-profile" })
        let configuration = try #require(deselect.configuration)
        let visibleHeight = deselect.bounds.height
            - configuration.background.backgroundInsets.top
            - configuration.background.backgroundInsets.bottom

        #expect(deselect.accessibilityLabel == "Deselect Profile")
        #expect(deselect.bounds.width >= 44 && deselect.bounds.height >= 44)
        #expect(visibleHeight < deselect.bounds.height)
        #expect(visibleHeight <= profile.bounds.height)
        #expect(configuration.baseBackgroundColor != BrandUIColors.statusRed)
        #expect(deselect.titleLabel?.adjustsFontForContentSizeCategory == true)
    }

    @Test("An opening layout pass cannot reveal the panel before the scrim", arguments: [true, false])
    func initialLayoutPreservesClosedPanel(slides: Bool) throws {
        let actions = TestUKChromeActions(layout: .standardPhone)
        let drawer = UKDrawerViewController(
            session: actions.chromeSession, layout: { actions.chromeLayout }, visibleSections: [.songs],
            hideShop: false, selected: .songs, topRoute: nil, showsSearch: false, searchActive: false,
            closesOnEscape: false, footerScrolls: false, slides: slides,
            onIntent: { _ in }, onClose: {}, onReopen: {}, onDismissed: {}
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = drawer
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func containsDrawerContent(_ view: UIView) -> Bool {
            view.accessibilityIdentifier == "fst.shell.drawer" || view.subviews.contains(where: containsDrawerContent)
        }
        let panel = try #require(drawer.view.subviews.first(where: containsDrawerContent))

        drawer.view.setNeedsLayout()
        drawer.animateIn()

        if slides {
            #expect(drawer.view.convert(panel.bounds, from: panel).maxX <= drawer.view.bounds.minX)
        } else {
            #expect(panel.alpha == 0)
        }
    }

    @Test("R16 runs scrim then panel on open, and panel then scrim on close")
    func stagesFollowOwnerApprovedOrder() {
        #expect(UKDrawerMotion.nextPhase(
            towardOpen: true, scrimOpen: false, panelOpen: false
        ) == .scrim)
        #expect(UKDrawerMotion.nextPhase(
            towardOpen: true, scrimOpen: true, panelOpen: false
        ) == .panel)
        #expect(UKDrawerMotion.nextPhase(
            towardOpen: true, scrimOpen: true, panelOpen: true
        ) == nil)

        #expect(UKDrawerMotion.nextPhase(
            towardOpen: false, scrimOpen: true, panelOpen: true
        ) == .panel)
        #expect(UKDrawerMotion.nextPhase(
            towardOpen: false, scrimOpen: true, panelOpen: false
        ) == .scrim)
        #expect(UKDrawerMotion.nextPhase(
            towardOpen: false, scrimOpen: false, panelOpen: false
        ) == nil)
    }

    @Test("Reversal resumes the remaining stage in the same ordered choreography")
    func reversalUsesOnlyTheCurrentStageThenContinues() {
        #expect(UKDrawerMotion.nextPhase(
            towardOpen: false, scrimOpen: false, panelOpen: false
        ) == nil)
        #expect(UKDrawerMotion.nextPhase(
            towardOpen: true, scrimOpen: true, panelOpen: false
        ) == .panel)
        #expect(UKDrawerMotion.nextPhase(
            towardOpen: false, scrimOpen: true, panelOpen: false
        ) == .scrim)
    }

    @Test("Drawer dismissal follows leading-edge direction in LTR and RTL")
    func dismissalUsesLayoutDirection() {
        let width: CGFloat = 340
        #expect(UKDrawerMotion.closingOffset(translation: -100, direction: -1, width: width) == -100)
        #expect(UKDrawerMotion.closingOffset(translation: 100, direction: -1, width: width) == 0)
        #expect(UKDrawerMotion.closingOffset(translation: 100, direction: 1, width: width) == 100)
        #expect(UKDrawerMotion.dismisses(translation: -120, predicted: -120, direction: -1, width: width))
        #expect(UKDrawerMotion.dismisses(translation: 120, predicted: 120, direction: 1, width: width))
    }

    @Test("A short swipe can still complete on a closing flick")
    func predictedFlickCompletes() {
        #expect(UKDrawerMotion.dismisses(
            translation: -60, predicted: -180, direction: -1, width: 340
        ))
        #expect(!UKDrawerMotion.dismisses(
            translation: -40, predicted: -80, direction: -1, width: 340
        ))
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants(of:))
    }
}
#endif
