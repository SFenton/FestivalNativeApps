#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Actions

/// What the shell's bar buttons do; the shell implements it.
@MainActor
protocol UKChromeActions: AnyObject {
    /// The hamburger button.
    func chromeOpenDrawer()
    /// The bell.
    func chromeOpenNotifications()
    /// The profile avatar (``ProfileButtonAction``).
    func chromePressProfile()
    /// The session whose profile and notifications the bar shows.
    var chromeSession: FestivalSession { get }
    /// The window layout (vertical bar or horizontal bar).
    var chromeLayout: DeviceLayout { get }
    /// Page tools float above a horizontal tab bar (never the iPad flyout).
    var chromeFloatsPageTools: Bool { get }
    /// The window is an ordinary single-screen iPhone.
    var chromeIsSlabPhone: Bool { get }
}

extension UKChromeActions {
    var chromeIsSlabPhone: Bool { false }
}

// MARK: - Bar items

/// A retained split item that forwards live accessibility values to its source.
final class UKForwardedBarButtonItem: UIBarButtonItem {
    weak var sourceItem: UIBarButtonItem?

    override var accessibilityValue: String? {
        get { if let sourceItem { return sourceItem.accessibilityValue }; return super.accessibilityValue }
        set { super.accessibilityValue = newValue }
    }
}

/// Why a chrome install runs; only selection/badge observations may animate account chrome.
enum UKChromeAnimation: Equatable {
    case none
    case accountTransition
}

/// Selection-visible account chrome state for one installed navigation item.
struct UKAccountChromeSnapshot: Equatable {
    let playerId: String?
    let badgeText: String?
}

/// Account chrome transition between two snapshots on the same layout context.
enum UKAccountChromeTransition: Equatable {
    case none
    case appear
    case switchAccount
    case disappear
    case badge

    /// Classifies the change between consecutive snapshots.
    ///
    /// - Parameters:
    ///   - old: The previous snapshot, if the item has already been installed.
    ///   - new: The current account state.
    /// - Returns: The transition to apply, or `.none` for an initial or unchanged state.
    static func between(
        _ old: UKAccountChromeSnapshot?, _ new: UKAccountChromeSnapshot
    ) -> Self {
        guard let old, old != new else { return .none }
        switch (old.playerId, new.playerId) {
        case (nil, .some): return .appear
        case (.some, nil): return .disappear
        case let (a?, b?) where a != b: return .switchAccount
        default: return .badge
        }
    }
}

/// Builds the shell's bar items: Back or hamburger, the notifications bell and profile
/// button, then the page's contextual group. The UIKit counterpart of
/// `FestivalRootChrome`, `FestivalRootTrailingItems`, `DrawerButton`,
/// `NotificationsButton` and `RootProfileButton`; identifiers, labels and hints are the
/// SwiftUI ones.
@MainActor
enum UKRootChrome {
    private enum BadgePlan {
        case preserve, animate, snap
    }

    // MARK: Drawer button

    /// Updates a stable drawer item without replacing the object that owns an open menu.
    private static func configureDrawerItem(
        _ item: UIBarButtonItem, actions: any UKChromeActions
    ) -> UIBarButtonItem {
        let image = UIImage(systemName: "line.3.horizontal")
        let action = UIAction(title: "Menu", image: image) { [weak actions] _ in
            actions?.chromeOpenDrawer()
        }
        item.image = image
        item.primaryAction = action
        item.menuRepresentation = action
        item.tintColor = BrandUIColors.textPrimary
        item.accessibilityLabel = "Open Navigation"
        item.accessibilityIdentifier = "fst.shell.drawer.open"
        assignIdentifier("fst.shell.drawer.open", to: item)
        applyRailPlacement(highPriority: true, to: item, chrome: actions.chromeLayout.sectionChrome)
        return item
    }

    // MARK: Account group

    /// Resolves account membership identically for installation and horizontal publication.
    private static func accountMode(
        actions: any UKChromeActions, showsNotifications: Bool
    ) -> RootAccountChrome {
        RootAccountChrome.resolve(
            hasPlayer: actions.chromeSession.selectedPlayer != nil,
            showsNotifications: showsNotifications,
            floatsPageTools: actions.chromeFloatsPageTools,
            pose: actions.chromeLayout.pose
        )
    }

    /// The bell (with a selected player) and the profile button, bell first.
    ///
    /// - Parameters:
    ///   - actions: The shell.
    ///   - showsNotifications: Whether the page offers the bell.
    ///   - installation: The navigation item's retained bar objects.
    /// - Returns: The trailing items in bar order (leading to trailing).
    private static func accountItems(
        actions: any UKChromeActions, showsNotifications: Bool,
        installation: UKRootChromeInstallation
    ) -> [UIBarButtonItem] {
        let layout = actions.chromeLayout
        let mode = accountMode(actions: actions, showsNotifications: showsNotifications)
        var items: [UIBarButtonItem] = []
        if case .separate(bell: true, _) = mode {
            let bell = configureBellItem(installation.bell, actions: actions)
            items.append(bell)
        } else {
            resetBellItem(installation)
        }
        let profile = configureProfileItem(
            installation.profile, actions: actions, mode: mode, installation: installation
        )
        items.append(profile)
        for item in items {
            applyRailPlacement(highPriority: true, to: item, chrome: layout.sectionChrome)
        }
        // `rightBarButtonItems` lays out trailing-most first.
        return items
    }

    /// Updates a stable bell item as unread state changes.
    private static func configureBellItem(
        _ item: UIBarButtonItem, actions: any UKChromeActions
    ) -> UIBarButtonItem {
        let session = actions.chromeSession
        let count = session.notificationsCenter.unreadBadgeCount(forAccount: session.selectedPlayer?.accountId)
        let image = UIImage(systemName: "bell")
        let action = UIAction(title: "Notifications", image: image) { [weak actions] _ in
            actions?.chromeOpenNotifications()
        }
        item.image = image
        item.primaryAction = action
        item.menuRepresentation = action
        item.tintColor = BrandUIColors.textPrimary
        item.accessibilityLabel = NotificationBadge.accessibilityLabel(unreadCount: count)
        item.accessibilityValue = ""
        item.accessibilityIdentifier = "fst.shell.notifications"
        assignIdentifier("fst.shell.notifications", to: item)
        return item
    }

    /// Clears retained bell state even when it is excluded from the account group.
    private static func resetBellItem(_ installation: UKRootChromeInstallation) {
        installation.bellBadge.snap(to: nil, invokeOnSettled: false)
        let item = installation.bell
        item.accessibilityLabel = NotificationBadge.accessibilityLabel(unreadCount: 0)
        item.accessibilityValue = ""
    }

    /// Updates a stable profile item as identity and rail presentation change.
    private static func configureProfileItem(
        _ item: UIBarButtonItem, actions: any UKChromeActions, mode: RootAccountChrome,
        installation: UKRootChromeInstallation
    ) -> UIBarButtonItem {
        let session = actions.chromeSession
        let layout = actions.chromeLayout
        let scale = UIScreen.main.scale
        let name = session.selectedPlayer?.displayName
        let isVertical = layout.sectionChrome.isVerticalBar
        let unread = session.notificationsCenter.unreadBadgeCount(forAccount: session.selectedPlayer?.accountId)
        let action = UIAction { [weak actions] _ in actions?.chromePressProfile() }
        if let name {
            action.title = "Profile: \(name)"
            // `.combinedMenu` owns its 44 pt glassless avatar + custom fading badge inside
            // `installation.profileBadge` so mid-fade frames are never clobbered.
            if case .combinedMenu = mode {
                // Image is written synchronously by `commitBadges()` immediately after.
            } else {
                let inPill = isVertical || !mode.avatarFillsItem
                let metrics = RootProfileButton.MonogramMetrics.current(inAccountPill: inPill)
                item.image = UKMonogram.image(
                    name: name, size: metrics.diameter, scale: scale, outlined: metrics.outlined,
                    overhang: metrics.overhang
                )
            }
        } else {
            action.title = "Choose Profile"
            item.image = UIImage(systemName: "person.crop.circle")
        }
        item.primaryAction = action
        item.tintColor = BrandUIColors.textPrimary
        if #available(iOS 26.0, *) {
            item.hidesSharedBackground = name != nil && !isVertical && mode.avatarFillsItem
        }
        item.accessibilityIdentifier = "fst.shell.profile"
        assignIdentifier("fst.shell.profile", to: item)
        item.largeContentSizeImage = UIImage(systemName: "person.crop.circle")

        if case .combinedMenu = mode, let name {
            let count = unread
            let key = "\(name)|\(count)"
            if installation.profileMenuKey != key {
                let profileAction = UIAction(
                    title: "Profile",
                    image: UIImage(systemName: "person.crop.circle"),
                    identifier: UIAction.Identifier("fst.shell.account.profile")
                ) { [weak actions] _ in
                    actions?.chromePressProfile()
                }
                let notificationsAction = UIAction(
                    title: "Notifications",
                    image: UIImage(systemName: count > 0 ? "bell.badge" : "bell"),
                    identifier: UIAction.Identifier("fst.shell.account.notifications")
                ) { [weak actions] _ in
                    actions?.chromeOpenNotifications()
                }
                notificationsAction.subtitle = count > 0 ? "\(count) unread" : nil
                let menu = UIMenu(children: [profileAction, notificationsAction])
                item.menu = menu
                item.menuRepresentation = UIMenu(
                    title: "Profile: \(name)", children: [profileAction, notificationsAction]
                )
                installation.profileMenuKey = key
            }
            item.primaryAction = nil
            item.preferredMenuElementOrder = .fixed
            item.accessibilityLabel = NotificationBadge.accountAccessibilityLabel(
                displayName: name, unreadCount: count
            )
            item.accessibilityValue = ""
            item.accessibilityHint = RootProfileButton.menuAccessibilityHint
        } else {
            item.menu = nil
            installation.profileMenuKey = nil
            item.preferredMenuElementOrder = .automatic
            item.primaryAction = action
            item.accessibilityLabel = action.title
            item.accessibilityValue = nil
            item.accessibilityHint = RootProfileButton.accessibilityHint(hasPlayer: name != nil)
            // Without an explicit menu action, the Duo's More menu names the symbol "account".
            action.image = isVertical ? item.image : item.largeContentSizeImage
            item.menuRepresentation = action
        }
        return item
    }

    /// Preserves the account items ahead of standard-priority actions on the Duo rail.
    static func applyRailPriority(
        _ role: RootChromeRailItem, to item: UIBarButtonItem, chrome: DeviceLayout.SectionChrome
    ) {
        applyRailPlacement(highPriority: role.staysVisibleAheadOfOthers, to: item, chrome: chrome)
    }

    /// Keeps only account items at high priority and gives rail-capable items the native
    /// 27.1 vertical-axis preference.
    private static func applyRailPlacement(
        highPriority: Bool, to item: UIBarButtonItem,
        chrome: DeviceLayout.SectionChrome
    ) {
        if #available(iOS 27.0, *) {
            item.visibilityPriority = chrome.isVerticalBar && highPriority ? .high : .standard
        }
        if #available(iOS 27.1, *) {
            item.axisBehavior = chrome.isVerticalBar ? .verticalPreferred : .automatic
        }
    }

    /// Keeps the sync indicator in the top horizontal header in every pose. On a Duo
    /// vertical bar the account and page items move to the rail, while the 27.1
    /// `.horizontalOnly` axis keeps this status slot trailing-aligned in the horizontal
    /// navigation bar beside the title (page-tools-and-nav-chrome R46).
    ///
    /// - Parameters:
    ///   - item: The retained sync activity item.
    ///   - chrome: The window's section chrome.
    private static func applySyncPlacement(to item: UIBarButtonItem, chrome: DeviceLayout.SectionChrome) {
        if #available(iOS 27.0, *) {
            item.visibilityPriority = chrome.isVerticalBar ? .high : .standard
        }
        if #available(iOS 27.1, *) {
            item.axisBehavior = .horizontalOnly
        }
    }

    // MARK: Installing

    /// Whether an account change may animate on this visible, non-transitioning owner.
    ///
    /// - Parameters:
    ///   - requested: The reason the chrome is being installed.
    ///   - transition: The per-installation account change.
    ///   - controller: The owner whose visibility and navigation transition are checked.
    ///   - reduceMotion: Effective Reduce Motion setting (defaults to ``UKAccessibility/reduceMotion``).
    ///   - stillBackground: Debug still-background override (defaults to ``DebugAnimationOverride/stillBackground``).
    /// - Returns: Whether native account motion is allowed.
    static func allowsAccountAnimation(
        requested: UKChromeAnimation, transition: UKAccountChromeTransition, on controller: UIViewController,
        reduceMotion: Bool = UKAccessibility.reduceMotion,
        stillBackground: Bool = DebugAnimationOverride.stillBackground
    ) -> Bool {
        requested == .accountTransition
            && transition != .none
            && controller.viewIfLoaded?.window != nil
            && controller.transitionCoordinator == nil
            && !reduceMotion
            && !stillBackground
    }

    /// Puts the shell's items on a page's navigation item.
    ///
    /// - Parameters:
    ///   - controller: The page (a section root, or any page that shows the account group).
    ///   - actions: The shell.
    ///   - drawer: Whether the page also gets the hamburger button (section roots).
    ///   - pageItems: The page's own contextual actions.
    ///   - forwardsPageItems: The actions may come from other pages in an active split.
    ///   - showsAccount: Whether this bar owns the window's account group.
    ///   - showsNotifications: Whether that group includes the bell.
    ///   - animation: Whether a selection/badge observation may animate.
    static func install(
        on controller: UIViewController, actions: any UKChromeActions, drawer: Bool,
        pageItems: [UIBarButtonItem] = [],
        forwardsPageItems: Bool = false,
        showsAccount: Bool = true, showsNotifications: Bool = true, animation: UKChromeAnimation = .none
    ) {
        let item = controller.navigationItem
        let installation = installation(for: item)
        let chrome = actions.chromeLayout.sectionChrome
        let vertical = chrome.isVerticalBar
        let session = actions.chromeSession
        let count = session.notificationsCenter.unreadBadgeCount(forAccount: session.selectedPlayer?.accountId)
        let badgeText = NotificationBadge.text(unreadCount: count)
        let layoutContext = UKRootChromeInstallation.LayoutContext(
            sectionChrome: chrome, pose: actions.chromeLayout.pose,
            floatsPageTools: actions.chromeFloatsPageTools, showsAccount: showsAccount,
            showsNotifications: showsNotifications
        )
        let snapshot = UKAccountChromeSnapshot(
            playerId: session.selectedPlayer?.accountId, badgeText: badgeText
        )
        let sameLayout = installation.lastLayoutContext == layoutContext
        let transition = sameLayout
            ? UKAccountChromeTransition.between(installation.lastAccountSnapshot, snapshot) : .none
        let baseLiveMotion = sameLayout && controller.viewIfLoaded?.window != nil && controller.transitionCoordinator == nil
        let allowsBarMotion = sameLayout && allowsAccountAnimation(requested: animation, transition: transition, on: controller)
        let shouldAnimateBar = allowsBarMotion && (transition == .appear || transition == .disappear)
        let shouldAnimateAccountLayout = allowsBarMotion
        let mode = accountMode(actions: actions, showsNotifications: showsNotifications)
        if #available(iOS 27.1, *) {
            if item.verticalBarCompressionBehavior != (vertical ? .prefersBarItems : .automatic) {
                item.verticalBarCompressionBehavior = vertical ? .prefersBarItems : .automatic
            }
        }
        if drawer {
            let button = configureDrawerItem(installation.drawer, actions: actions)
            if !item.centerItemGroups.isEmpty { item.centerItemGroups = [] }
            if item.leftBarButtonItem !== button { item.leftBarButtonItem = button }
        } else {
            clearDrawer(from: item, installation: installation)
        }
        let page = installation.reconcile(pageItems, scope: forwardsPageItems ? "split" : "page")
        for pageItem in page {
            applyRailPlacement(highPriority: false, to: pageItem, chrome: chrome)
        }
        applySyncPlacement(to: installation.syncActivity, chrome: chrome)
        func buildHorizontalTrailing(_ account: [UIBarButtonItem]) -> [UIBarButtonItem] {
            var ordered = page
            if !page.isEmpty, !account.isEmpty, #available(iOS 26.0, *),
               RootChromeTrailingGroups.separatesAccount(chrome: chrome) {
                ordered.append(installation.fixedSpace)
            }
            if !page.isEmpty, account.isEmpty, #available(iOS 26.0, *) {
                ordered.append(installation.fixedSpace)
            }
            ordered.append(installation.syncActivity)
            if !account.isEmpty { ordered.append(installation.syncSpacer) }
            ordered += account
            return Array(ordered.reversed())
        }
        let expectedAccount: [UIBarButtonItem]
        if showsAccount {
            if case .separate(bell: true, _) = mode {
                expectedAccount = [installation.bell, installation.profile]
            } else {
                expectedAccount = [installation.profile]
            }
        } else {
            expectedAccount = []
        }
        let changesMembership = !sameObjects(item.rightBarButtonItems ?? [], buildHorizontalTrailing(expectedAccount))
        let itemInsertsWithBar = vertical ? shouldAnimateBar : shouldAnimateBar && changesMembership
        func badgePlan(for animator: UKBarBadgeAnimator, target: String?) -> BadgePlan {
            let animatorLiveMotion = baseLiveMotion && !animator.reduceMotion() && !animator.stillBackground()
            let animatorAllowsAccount = animatorLiveMotion && animation == .accountTransition && transition != .none
            let preserves = animatorLiveMotion && !itemInsertsWithBar
                && animator.isAnimating
                && target == animator.timeline.targetText
                && !(animator.timeline.isPresentingStaleText && animator.assistiveTechBlocksStaleBadge())
            if preserves { return .preserve }
            let starts = animatorAllowsAccount && !itemInsertsWithBar
                && target != animator.timeline.targetText
                && !(animator.assistiveTechBlocksStaleBadge()
                    && (target == nil || (animator.isPresentingBadge && animator.timeline.presentedText != target)))
            if starts { return .animate }
            return .snap
        }
        func configureAccount() -> [UIBarButtonItem] {
            guard showsAccount else {
                resetBellItem(installation)
                return []
            }
            return accountItems(
                actions: actions, showsNotifications: showsNotifications, installation: installation
            )
        }
        func commitBadges() {
            if !showsAccount {
                installation.bellBadge.snap(to: nil, owner: controller)
                installation.profileBadge.setPresentation(.nativeBadge, owner: controller)
                installation.profileBadge.snap(to: nil, owner: controller)
            } else if case .separate(bell: true, _) = mode {
                installation.profileBadge.setPresentation(.nativeBadge, owner: controller)
                installation.profileBadge.snap(to: nil, owner: controller)
                switch badgePlan(for: installation.bellBadge, target: badgeText) {
                case .preserve: installation.bellBadge.updateOwner(controller)
                case .animate: installation.bellBadge.setTarget(badgeText, animated: true, owner: controller)
                case .snap: installation.bellBadge.snap(to: badgeText, owner: controller)
                }
            } else if case .combinedMenu = mode, let name = session.selectedPlayer?.displayName {
                installation.bellBadge.snap(to: nil, owner: controller)
                let bareMetrics = RootProfileButton.MonogramMetrics.current(inAccountPill: false)
                let plan = badgePlan(for: installation.profileBadge, target: badgeText)
                installation.profileBadge.setPresentation(
                    .avatarOverlay(name: name, scale: UIScreen.main.scale, metrics: bareMetrics),
                    owner: controller
                )
                switch plan {
                case .preserve: installation.profileBadge.updateOwner(controller)
                case .animate: installation.profileBadge.setTarget(badgeText, animated: true, owner: controller)
                case .snap: installation.profileBadge.snap(to: badgeText, owner: controller)
                }
            } else {
                installation.bellBadge.snap(to: nil, owner: controller)
                installation.profileBadge.setPresentation(.nativeBadge, owner: controller)
                installation.profileBadge.snap(to: nil, owner: controller)
            }
        }
        if vertical {
            // Every page action has one rail group with a native representative. The
            // account group is independent and its items are the only high-priority ones,
            // so the tab rail and page group may compress without moving Profile away.
            installation.updatePageGroup(page)
            if !(item.rightBarButtonItems ?? []).isEmpty { item.rightBarButtonItems = [] }
            func applyVertical(commitBadgesInPlace: Bool = false) {
                let account = configureAccount()
                if commitBadgesInPlace { commitBadges() }
                installation.replaceAccountGroupIfNeeded(with: account)
                var groups: [UIBarButtonItemGroup] = []
                if !account.isEmpty { groups.append(installation.accountGroup) }
                groups.append(installation.syncGroup)
                if !page.isEmpty { groups.append(installation.pageGroup) }
                if !sameObjects(item.trailingItemGroups, groups) { item.trailingItemGroups = groups }
            }
            if shouldAnimateBar {
                let bar = controller.navigationController?.navigationBar
                bar?.layoutIfNeeded()
                UIView.animate(
                    springDuration: 0.35, bounce: 0, initialSpringVelocity: 0, delay: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction]
                ) {
                    applyVertical(commitBadgesInPlace: true)
                    bar?.setNeedsLayout()
                    bar?.layoutIfNeeded()
                }
            } else if shouldAnimateAccountLayout {
                UIView.animate(
                    springDuration: 0.35, bounce: 0, initialSpringVelocity: 0, delay: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction]
                ) { applyVertical() }
                commitBadges()
            } else {
                applyVertical()
                commitBadges()
            }
        } else {
            if !item.trailingItemGroups.isEmpty { item.trailingItemGroups = [] }
            // Bar order leading→trailing is [page tools][space][bell][profile]; UIKit's
            // `rightBarButtonItems` lists trailing-most first.
            if shouldAnimateBar && changesMembership {
                let account = configureAccount()
                let trailing = buildHorizontalTrailing(account)
                commitBadges()
                item.setRightBarButtonItems(trailing, animated: true)
            } else if shouldAnimateAccountLayout {
                let bar = controller.navigationController?.navigationBar
                bar?.layoutIfNeeded()
                UIView.animate(
                    springDuration: 0.35, bounce: 0, initialSpringVelocity: 0, delay: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction]
                ) {
                    let account = configureAccount()
                    let trailing = buildHorizontalTrailing(account)
                    commitBadges()
                    if !sameObjects(item.rightBarButtonItems ?? [], trailing) {
                        item.setRightBarButtonItems(trailing, animated: false)
                    }
                    bar?.layoutIfNeeded()
                }
            } else {
                let account = configureAccount()
                let trailing = buildHorizontalTrailing(account)
                commitBadges()
                if !sameObjects(item.rightBarButtonItems ?? [], trailing) {
                    item.setRightBarButtonItems(trailing, animated: false)
                }
            }
        }
        installation.lastLayoutContext = layoutContext
        installation.lastAccountSnapshot = snapshot
        installation.syncIndicator.setMode(actions.chromeSession.syncActivity.indicatorMode, animated: false)
    }

    /// Finds the shell-installed sync activity indicator regardless of bar placement.
    ///
    /// - Parameter item: Navigation item hosting shell chrome.
    /// - Returns: The retained sync activity indicator view, if installed.
    static func syncIndicator(in item: UINavigationItem) -> UKSyncActivityIndicator? {
        if let horizontal = item.rightBarButtonItems?.compactMap({ $0.customView as? UKSyncActivityIndicator }).first {
            return horizontal
        }
        return item.trailingItemGroups
            .flatMap(\.barButtonItems)
            .compactMap { $0.customView as? UKSyncActivityIndicator }
            .first
    }

    /// Removes shell-owned groups from a page while a split forwards its chrome to the
    /// display-edge navigation item. Route-local Back, title and pinned leading actions stay.
    ///
    /// - Parameter controller: The page that must no longer duplicate window chrome.
    static func clear(on controller: UIViewController) {
        let item = controller.navigationItem
        guard let installation = existingInstallation(for: item) else { return }
        resetBellItem(installation)
        installation.profileBadge.setPresentation(.nativeBadge)
        installation.profileBadge.snap(to: nil, invokeOnSettled: false)
        installation.lastLayoutContext = nil
        installation.lastAccountSnapshot = nil
        clearDrawer(from: item, installation: installation)
        if item.trailingItemGroups.contains(where: {
            $0 === installation.pageGroup || $0 === installation.accountGroup || $0 === installation.syncGroup
        }) {
            item.trailingItemGroups = []
        }
        if item.leadingItemGroups.contains(where: { $0 === installation.leadingGroup }) {
            item.leadingItemGroups.removeAll { $0 === installation.leadingGroup }
            if item.leadingItemGroups.isEmpty { item.leftItemsSupplementBackButton = false }
        }
        if (item.rightBarButtonItems ?? []).contains(where: installation.owns) {
            item.rightBarButtonItems = (item.rightBarButtonItems ?? []).filter { !installation.owns($0) }
        }
    }

    private static func clearDrawer(from item: UINavigationItem, installation: UKRootChromeInstallation) {
        if item.leftBarButtonItem === installation.drawer { item.leftBarButtonItem = nil }
        if !item.centerItemGroups.isEmpty { item.centerItemGroups = [] }
    }

    /// Installs pinned navigation actions as a stable leading group on a vertical bar.
    ///
    /// - Parameters:
    ///   - items: Page-owned actions that supplement Back.
    ///   - controller: The page that owns the navigation item.
    static func installLeadingRailItems(
        _ items: [UIBarButtonItem], on controller: UIViewController
    ) {
        let item = controller.navigationItem
        let installation = installation(for: item)
        let stable = installation.reconcile(items, scope: "leading")
        for pinned in stable {
            applyRailPlacement(
                highPriority: RootChromeRailItem.primaryPageAction.staysVisibleAheadOfOthers,
                to: pinned,
                chrome: .verticalBar(.leading)
            )
        }
        sync(stable, in: installation.leadingGroup)
        let groups = stable.isEmpty ? [] : [installation.leadingGroup]
        if !groups.isEmpty, item.leadingItemGroups.isEmpty, installation.stashedLeftBarButtonItems == nil {
            installation.stashedLeftBarButtonItems = item.leftBarButtonItems
        }
        if item.leftItemsSupplementBackButton != !groups.isEmpty {
            item.leftItemsSupplementBackButton = !groups.isEmpty
        }
        if !sameObjects(item.leadingItemGroups, groups) { item.leadingItemGroups = groups }
        if groups.isEmpty, let stashed = installation.stashedLeftBarButtonItems {
            installation.stashedLeftBarButtonItems = nil
            item.leftBarButtonItems = stashed
        }
    }

    /// Assigns the public 26+ transition identifier without changing a page's chosen
    /// accessibility identifier.
    private static func assignIdentifier(_ identifier: String, to item: UIBarButtonItem) {
        if #available(iOS 26.0, *) { item.identifier = identifier }
    }

    /// Replaces a group's members only when their object identities actually changed.
    private static func sync(_ items: [UIBarButtonItem], in group: UIBarButtonItemGroup) {
        guard !sameObjects(group.barButtonItems, items) else { return }
        group.barButtonItems = items
    }

    private static func sameObjects<T: AnyObject>(_ lhs: [T], _ rhs: [T]) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0 === $1 }
    }

    /// The one retained installation state for a navigation item.
    private static func installation(for item: UINavigationItem) -> UKRootChromeInstallation {
        if let current = existingInstallation(for: item) { return current }
        let current = UKRootChromeInstallation()
        objc_setAssociatedObject(item, &chromeInstallationKey, current, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return current
    }

    /// Returns the existing installation without creating one for a hosted inspection.
    static func existingInstallation(for item: UINavigationItem) -> UKRootChromeInstallation? {
        objc_getAssociatedObject(item, &chromeInstallationKey) as? UKRootChromeInstallation
    }
}

nonisolated(unsafe) private var chromeInstallationKey: UInt8 = 0

/// Stable UIKit objects per navigation item. Pages may regenerate a bar item while
/// refreshing state; matching transition/accessibility identifiers update the retained
/// object instead of removing the menu's anchor from the rail.
@MainActor
final class UKRootChromeInstallation {
    /// Layout inputs that must match before an account change can animate.
    struct LayoutContext: Equatable {
        let sectionChrome: DeviceLayout.SectionChrome
        let pose: DeviceLayout.Pose
        let floatsPageTools: Bool
        let showsAccount: Bool
        let showsNotifications: Bool
    }

    let drawer = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
    let bell = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
    let profile = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
    let bellBadge: UKBarBadgeAnimator
    let profileBadge: UKBarBadgeAnimator
    var stashedLeftBarButtonItems: [UIBarButtonItem]?
    let fixedSpace: UIBarButtonItem
    let syncSpacer: UIBarButtonItem
    let syncIndicator: UKSyncActivityIndicator
    let syncActivity: UIBarButtonItem
    let syncGroup: UIBarButtonItemGroup
    let pageRepresentative: UIBarButtonItem
    let pageGroup: UIBarButtonItemGroup
    private(set) var accountGroup = UIBarButtonItemGroup(barButtonItems: [], representativeItem: nil)
    let leadingGroup = UIBarButtonItemGroup(barButtonItems: [], representativeItem: nil)
    var profileMenuKey: String?
    var lastLayoutContext: LayoutContext?
    var lastAccountSnapshot: UKAccountChromeSnapshot?
    private var pageItems: [String: UIBarButtonItem] = [:]
    private var leadingItems: [String: UIBarButtonItem] = [:]

    init() {
        let indicator = UKSyncActivityIndicator()
        syncIndicator = indicator
        bellBadge = UKBarBadgeAnimator(item: bell)
        profileBadge = UKBarBadgeAnimator(item: profile)
        if #available(iOS 26.0, *) {
            fixedSpace = UIBarButtonItem.fixedSpace()
            syncSpacer = UIBarButtonItem.fixedSpace(8)
        } else {
            fixedSpace = UIBarButtonItem(barButtonSystemItem: .fixedSpace, target: nil, action: nil)
            let spacer = UIBarButtonItem(barButtonSystemItem: .fixedSpace, target: nil, action: nil)
            spacer.width = 8
            syncSpacer = spacer
        }
        let activity = UIBarButtonItem(customView: indicator)
        syncActivity = activity
        activity.width = 24
        if #available(iOS 26.0, *) {
            activity.hidesSharedBackground = true
            activity.sharesBackground = false
            activity.identifier = "fst.shell.sync-activity"
        }
        syncGroup = UIBarButtonItemGroup(barButtonItems: [activity], representativeItem: nil)
        let representative = UIBarButtonItem(
            title: "More", image: UIImage(systemName: "ellipsis"), target: nil, action: nil
        )
        representative.accessibilityLabel = "More page actions"
        representative.accessibilityIdentifier = "fst.shell.rail.page-actions"
        if #available(iOS 26.0, *) { representative.identifier = "fst.shell.rail.page-actions" }
        if #available(iOS 27.0, *) { representative.visibilityPriority = .standard }
        if #available(iOS 27.1, *) { representative.axisBehavior = .verticalPreferred }
        pageRepresentative = representative
        pageGroup = Self.makePageGroup([], representative: representative)
    }

    /// Publishes a new member list without replacing the retained bar items. The
    /// vertical bar can keep rendering the old list after an in-place group edit.
    ///
    /// - Parameter items: Contextual actions in their displayed order.
    func updatePageGroup(_ items: [UIBarButtonItem]) {
        if pageGroup.barButtonItems.count != items.count
            || !zip(pageGroup.barButtonItems, items).allSatisfy({ $0 === $1 }) {
            pageGroup.barButtonItems = items
        }
        switch RailGroupShape.forItemCount(items.count) {
        case .none, .inline:
            pageGroup.representativeItem = nil
            pageGroup.alwaysAvailable = false
        case .collapsible:
            pageGroup.representativeItem = pageRepresentative
            pageGroup.alwaysAvailable = true
        }
    }

    /// Publishes fresh vertical-rail account membership while retaining its items.
    ///
    /// - Parameter items: The new account items in their displayed order.
    func replaceAccountGroupIfNeeded(with items: [UIBarButtonItem]) {
        guard accountGroup.barButtonItems.count != items.count
            || !zip(accountGroup.barButtonItems, items).allSatisfy({ $0 === $1 }) else {
            return
        }
        accountGroup.barButtonItems = []
        accountGroup = UIBarButtonItemGroup(barButtonItems: items, representativeItem: nil)
    }

    private static func makePageGroup(
        _ items: [UIBarButtonItem], representative: UIBarButtonItem
    ) -> UIBarButtonItemGroup {
        let group = UIBarButtonItemGroup(barButtonItems: items, representativeItem: representative)
        group.alwaysAvailable = RailGroupShape.forItemCount(items.count) == .collapsible
        if group.alwaysAvailable == false, items.count < 2 {
            group.representativeItem = nil
        }
        return group
    }

    /// Retains bar items by stable identifier across a page install and the same
    /// action's split forwarding. A new split-only anchor is copied so its source
    /// pane can keep its own installed item.
    func reconcile(_ incoming: [UIBarButtonItem], scope: String) -> [UIBarButtonItem] {
        var retained = scope == "leading" ? leadingItems : pageItems
        let result = incoming.enumerated().map { index, source in
            let key = stableKey(for: source, scope: scope, index: index)
            if #available(iOS 26.0, *), source.identifier == nil { source.identifier = key }
            if let target = retained[key] {
                if target !== source {
                    copy(source, to: target)
                    (target as? UKForwardedBarButtonItem)?.sourceItem = source
                } else {
                    (target as? UKForwardedBarButtonItem)?.sourceItem = nil
                }
                return target
            }
            let target = scope == "split" ? UKForwardedBarButtonItem() : source
            if target !== source { copy(source, to: target) }
            if let forwarded = target as? UKForwardedBarButtonItem, target !== source { forwarded.sourceItem = source }
            retained[key] = target
            return target
        }
        if scope == "leading" { leadingItems = retained } else { pageItems = retained }
        return result
    }

    /// Whether an item is retained by this shell installation.
    ///
    /// - Parameter item: The possible shell-owned item.
    /// - Returns: True for page, account, drawer or separating items installed here.
    func owns(_ item: UIBarButtonItem) -> Bool {
        if item === drawer || item === bell || item === profile || item === fixedSpace
            || item === syncActivity || item === syncSpacer {
            return true
        }
        return pageItems.values.contains { $0 === item }
    }

    private func stableKey(for item: UIBarButtonItem, scope: String, index: Int) -> String {
        let prefix = scope == "leading" ? "leading" : "page"
        if let identifier = item.accessibilityIdentifier, !identifier.isEmpty { return "\(prefix):\(identifier)" }
        if #available(iOS 26.0, *), let identifier = item.identifier { return "\(prefix):\(identifier)" }
        if let title = item.title, !title.isEmpty { return "\(prefix):\(title)" }
        return "\(prefix):\(index)"
    }

    /// Copies the mutable presentation of a page-generated item onto its retained anchor.
    private func copy(_ source: UIBarButtonItem, to target: UIBarButtonItem) {
        if target.title != source.title { target.title = source.title }
        if target.image != source.image { target.image = source.image }
        if target.target !== source.target { target.target = source.target }
        if target.action != source.action { target.action = source.action }
        if target.primaryAction !== source.primaryAction { target.primaryAction = source.primaryAction }
        if target.menu !== source.menu { target.menu = source.menu }
        if target.menuRepresentation !== source.menuRepresentation { target.menuRepresentation = source.menuRepresentation }
        if target.preferredMenuElementOrder != source.preferredMenuElementOrder {
            target.preferredMenuElementOrder = source.preferredMenuElementOrder
        }
        if target.style != source.style { target.style = source.style }
        if target.tintColor != source.tintColor { target.tintColor = source.tintColor }
        if target.width != source.width { target.width = source.width }
        if target.isEnabled != source.isEnabled { target.isEnabled = source.isEnabled }
        if target.isHidden != source.isHidden { target.isHidden = source.isHidden }
        if target.isSelected != source.isSelected { target.isSelected = source.isSelected }
        if target.changesSelectionAsPrimaryAction != source.changesSelectionAsPrimaryAction {
            target.changesSelectionAsPrimaryAction = source.changesSelectionAsPrimaryAction
        }
        if target.possibleTitles != source.possibleTitles { target.possibleTitles = source.possibleTitles }
        if target.customView !== source.customView { target.customView = source.customView }
        if target.accessibilityIdentifier != source.accessibilityIdentifier {
            target.accessibilityIdentifier = source.accessibilityIdentifier
        }
        if target.accessibilityLabel != source.accessibilityLabel { target.accessibilityLabel = source.accessibilityLabel }
        if target.accessibilityValue != source.accessibilityValue { target.accessibilityValue = source.accessibilityValue }
        if target.accessibilityHint != source.accessibilityHint { target.accessibilityHint = source.accessibilityHint }
        if target.accessibilityTraits != source.accessibilityTraits { target.accessibilityTraits = source.accessibilityTraits }
        if target.largeContentSizeImage != source.largeContentSizeImage {
            target.largeContentSizeImage = source.largeContentSizeImage
        }
        for state in [
            UIControl.State.normal, .highlighted, .disabled, .selected, .focused,
        ] {
            let sourceAttributes = source.titleTextAttributes(for: state)
            let targetAttributes = target.titleTextAttributes(for: state)
            if sourceAttributes != nil || targetAttributes != nil {
                target.setTitleTextAttributes(sourceAttributes, for: state)
            }
        }
        if #available(iOS 26.0, *) {
            if target.identifier != source.identifier { target.identifier = source.identifier }
            target.badge = source.badge
            if target.hidesSharedBackground != source.hidesSharedBackground {
                target.hidesSharedBackground = source.hidesSharedBackground
            }
            if target.sharesBackground != source.sharesBackground { target.sharesBackground = source.sharesBackground }
        }
        if #available(iOS 27.0, *) {
            if target.visibilityPriority != source.visibilityPriority {
                target.visibilityPriority = source.visibilityPriority
            }
        }
        if #available(iOS 27.1, *) {
            if target.axisBehavior != source.axisBehavior {
                target.axisBehavior = source.axisBehavior
            }
        }
    }
}

/// Non-interactive, zero-layout-shift header activity: the app's standard small white arc
/// with the decorative download glyph (``UKSyncDownloadArcView``, 24 pt, 3 pt stroke) or
/// an offline cloud icon filling its reserved 24 pt slot.
@MainActor
final class UKSyncActivityIndicator: UIView {
    private let arc = UKSyncDownloadArcView()
    private let offlineIcon = UIImageView()
    private var activity: UIActivityIndicatorView?
    private(set) var mode: SyncHeaderIndicatorMode = .hidden
    private var transitionToken = UUID()
    override var intrinsicContentSize: CGSize { CGSize(width: 24, height: 24) }
    override init(frame: CGRect) {
        let resolved = frame.size == .zero ? CGRect(x: 0, y: 0, width: 24, height: 24) : frame
        super.init(frame: resolved)
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        offlineIcon.translatesAutoresizingMaskIntoConstraints = false
        offlineIcon.image = UIImage(
            systemName: "icloud.slash",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        offlineIcon.tintColor = BrandUIColors.textPrimary
        offlineIcon.contentMode = .scaleAspectFit
        offlineIcon.isAccessibilityElement = false
        offlineIcon.accessibilityLabel = "Offline"
        offlineIcon.accessibilityIdentifier = "fst.shell.sync-activity"
        offlineIcon.accessibilityTraits = .staticText
        offlineIcon.alpha = 0
        addSubview(arc)
        addSubview(offlineIcon)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 24), heightAnchor.constraint(equalToConstant: 24),
            arc.centerXAnchor.constraint(equalTo: centerXAnchor), arc.centerYAnchor.constraint(equalTo: centerYAnchor),
            offlineIcon.centerXAnchor.constraint(equalTo: centerXAnchor),
            offlineIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            offlineIcon.widthAnchor.constraint(lessThanOrEqualToConstant: 22),
            offlineIcon.heightAnchor.constraint(lessThanOrEqualToConstant: 22),
        ])
        arc.isAccessibilityElement = false
        arc.exposeAsActivityIndicator(label: "Syncing", identifier: "fst.shell.sync-activity")
        arc.isAccessibilityElement = false
        arc.alpha = 0
        activity = arc.activityIndicator
        activity?.isAccessibilityElement = false
        accessibilityElements = []
        alpha = 0
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setVisible(_ next: Bool, animated: Bool) {
        setMode(next ? .syncing : .hidden, animated: animated)
    }

    func setMode(_ next: SyncHeaderIndicatorMode, animated: Bool) {
        if next == .syncing {
            arc.refreshAnimation()
        }
        if next == .hidden && !animated {
            transitionToken = UUID()
            layer.removeAllAnimations()
            mode = .hidden
            activity?.isAccessibilityElement = false
            offlineIcon.isAccessibilityElement = false
            accessibilityElements = []
            UIView.performWithoutAnimation {
                alpha = 0
                arc.alpha = 0
                offlineIcon.alpha = 0
            }
            return
        }
        guard mode != next else { return }
        transitionToken = UUID()
        let token = transitionToken
        mode = next
        switch next {
        case .syncing:
            activity?.isAccessibilityElement = true
            offlineIcon.isAccessibilityElement = false
            accessibilityElements = activity.map { [$0] } ?? []
        case .offline:
            activity?.isAccessibilityElement = false
            offlineIcon.isAccessibilityElement = true
            accessibilityElements = [offlineIcon]
        case .hidden:
            activity?.isAccessibilityElement = false
            offlineIcon.isAccessibilityElement = false
            accessibilityElements = []
        }
        let apply = {
            self.alpha = next == .hidden ? 0 : 1
            self.arc.alpha = next == .syncing ? 1 : 0
            self.offlineIcon.alpha = next == .offline ? 1 : 0
        }
        if animated && !UKAccessibility.reduceMotion {
            UIView.animate(
                withDuration: next == .hidden ? SyncActivityIndicatorTransition.fadeOutDuration
                    : SyncActivityIndicatorTransition.fadeInDuration,
                delay: 0,
                options: [.beginFromCurrentState],
                animations: apply
            ) { [weak self] finished in
                guard let self, finished, self.transitionToken == token else { return }
                apply()
            }
        } else {
            layer.removeAllAnimations()
            UIView.performWithoutAnimation(apply)
        }
    }
}
typealias UKSyncActivityView = UKSyncActivityIndicator
#endif
