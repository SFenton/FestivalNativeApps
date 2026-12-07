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
    let chromeSession: FestivalSession
    var chromeLayout: DeviceLayout
    let chromeInAccountPill = false

    init(layout: DeviceLayout) {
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
        chromeLayout = layout
    }

    func chromeOpenDrawer() {}
    func chromeOpenNotifications() {}
    func chromePressProfile() {}
}

@MainActor
@Suite("UIKit Duo rail installation")
struct UIKitRootChromeInstallationTests {
    private static let folded = DeviceLayout.resolve(LayoutSignals(
        size: CGSize(width: 466, height: 678), widthClass: .compact,
        safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84),
        verticalBarEdge: .trailing, hinge: .closed
    ))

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
        try #require(groups.count == 2)
        let account = groups[0]
        let page = groups[1]
        #expect(!account.alwaysAvailable)
        #expect(!page.alwaysAvailable)
        #expect(account.barButtonItems.map(\.accessibilityIdentifier) ==
                ["fst.shell.notifications", "fst.shell.profile"])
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

    @Test("Regenerating a page item updates its retained menu anchor")
    func regeneratedPageItemKeepsItsInstalledObject() throws {
        let controller = UIViewController()
        let actions = TestUKChromeActions(layout: Self.folded)
        let identifier = "fst.quick-links.open"
        let original = pageItem(identifier: identifier, label: "Quick Links")
        UKRootChrome.install(on: controller, actions: actions, drawer: false, pageItems: [original])
        let originalGroups = controller.navigationItem.trailingItemGroups
        try #require(originalGroups.count == 2)
        let originalAccount = originalGroups[0]
        let originalPage = originalGroups[1]
        let originalAccountItems = originalAccount.barButtonItems
        let replacement = pageItem(identifier: identifier, label: "Quick Links, Drums")
        let replacementAction = UIAction(title: "Open replacement") { _ in }
        replacement.primaryAction = replacementAction

        UKRootChrome.install(on: controller, actions: actions, drawer: false, pageItems: [replacement])

        let refreshed = controller.navigationItem.trailingItemGroups
        try #require(refreshed.count == 2)
        #expect(refreshed[0] === originalAccount)
        #expect(refreshed[1] === originalPage)
        try #require(refreshed[1].barButtonItems.count == 1)
        #expect(refreshed[1].barButtonItems[0] === original)
        #expect(original.accessibilityLabel == "Quick Links, Drums")
        #expect(original.primaryAction === replacementAction)
        #expect(refreshed[0].barButtonItems.count == originalAccountItems.count)
        #expect(zip(refreshed[0].barButtonItems, originalAccountItems).allSatisfy { $0 === $1 })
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
        #expect(displayEdge.navigationItem.trailingItemGroups.count == 2)
        #expect(displayEdge.navigationItem.trailingItemGroups[0].barButtonItems.map(\.accessibilityIdentifier) ==
                ["fst.shell.notifications", "fst.shell.profile"])
        #expect(displayEdge.navigationItem.trailingItemGroups[1].barButtonItems.map(\.accessibilityIdentifier) ==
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

        let installedQuickLinks = try #require(displayEdge.navigationItem.trailingItemGroups[1].barButtonItems.last)
        let detailLinks = pageItem(identifier: "fst.quick-links.open", label: "Quick Links")
        let detailMenu = UIMenu(title: "Detail sections", children: [])
        detailLinks.menu = detailMenu
        UKRootChrome.install(
            on: displayEdge, actions: actions, drawer: false, pageItems: [paths, detailLinks], forwardsPageItems: true
        )
        #expect(displayEdge.navigationItem.trailingItemGroups[1].barButtonItems.last === installedQuickLinks)
        #expect(displayEdge.navigationItem.trailingItemGroups[1].barButtonItems.map(\.accessibilityIdentifier) ==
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

    @Test("Pinned page actions occupy their own leading group at standard priority")
    func pinnedActionsUseLeadingGroup() {
        let controller = UIViewController()
        let pinned = pageItem(identifier: "fst.player.select", label: "Select Player")
        UKRootChrome.installLeadingRailItems([pinned], on: controller)
        let group = controller.navigationItem.leadingItemGroups.first
        #expect(controller.navigationItem.leadingItemGroups.count == 1)
        #expect(group?.representativeItem == nil)
        #expect(group?.barButtonItems.first === pinned)
        if #available(iOS 27.0, *) {
            #expect(pinned.visibilityPriority == .standard)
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
