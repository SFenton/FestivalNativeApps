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

/// Builds the shell's bar items: Back or hamburger, the notifications bell and profile
/// button, then the page's contextual group. The UIKit counterpart of
/// `FestivalRootChrome`, `FestivalRootTrailingItems`, `DrawerButton`,
/// `NotificationsButton` and `RootProfileButton`; identifiers, labels and hints are the
/// SwiftUI ones.
@MainActor
enum UKRootChrome {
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
        let session = actions.chromeSession
        let layout = actions.chromeLayout
        let mode = RootAccountChrome.resolve(
            hasPlayer: session.selectedPlayer != nil,
            showsNotifications: showsNotifications,
            floatsPageTools: actions.chromeFloatsPageTools,
            pose: layout.pose
        )
        var items: [UIBarButtonItem] = []
        if case .separate(bell: true, _) = mode {
            let bell = configureBellItem(installation.bell, actions: actions)
            items.append(bell)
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
        let count = actions.chromeSession.notificationsCenter.unreadCount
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
        let text = NotificationBadge.text(unreadCount: count)
        if #available(iOS 26.0, *) {
            item.badge = text.map { UIBarButtonItem.Badge.string($0) }
        }
        return item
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
        let unread = session.notificationsCenter.unreadCount
        let usesSlabBadgedPill: Bool
        if actions.chromeIsSlabPhone, case .combinedMenu = mode, unread > 0 {
            usesSlabBadgedPill = true
        } else {
            usesSlabBadgedPill = false
        }
        let action = UIAction { [weak actions] _ in actions?.chromePressProfile() }
        if let name {
            let metrics = RootProfileButton.MonogramMetrics.current(
                inAccountPill: isVertical || !mode.avatarFillsItem || usesSlabBadgedPill
            )
            action.title = "Profile: \(name)"
            let image = UKMonogram.image(
                name: name, size: metrics.diameter, scale: scale, outlined: metrics.outlined,
                overhang: metrics.overhang
            )
            item.image = image
        } else {
            action.title = "Choose Profile"
            item.image = UIImage(systemName: "person.crop.circle")
        }
        item.primaryAction = action
        item.tintColor = BrandUIColors.textPrimary
        if #available(iOS 26.0, *) {
            item.hidesSharedBackground = name != nil && !isVertical
                && mode.avatarFillsItem && !usesSlabBadgedPill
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
            if #available(iOS 26.0, *) {
                item.badge = NotificationBadge.text(unreadCount: count)
                    .map { UIBarButtonItem.Badge.string($0) }
            }
            item.accessibilityLabel = NotificationBadge.accountAccessibilityLabel(
                displayName: name, unreadCount: count
            )
            item.accessibilityValue = ""
            item.accessibilityHint = RootProfileButton.menuAccessibilityHint
        } else {
            item.menu = nil
            if #available(iOS 26.0, *) { item.badge = nil }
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
    /// navigation bar beside the title (page-tools-and-nav-chrome R44).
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
    static func install(
        on controller: UIViewController, actions: any UKChromeActions, drawer: Bool,
        pageItems: [UIBarButtonItem] = [],
        forwardsPageItems: Bool = false,
        showsAccount: Bool = true, showsNotifications: Bool = true
    ) {
        let item = controller.navigationItem
        let installation = installation(for: item)
        let chrome = actions.chromeLayout.sectionChrome
        let vertical = chrome.isVerticalBar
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
        let account = showsAccount
            ? accountItems(actions: actions, showsNotifications: showsNotifications, installation: installation)
            : []
        applySyncPlacement(to: installation.syncActivity, chrome: chrome)
        if vertical {
            // Every page action has one rail group with a native representative. The
            // account group is independent and its items are high-priority, so the tab
            // rail and page group may compress without moving Profile away. The sync
            // group is horizontal-only: it stays right-aligned in the top header.
            installation.updatePageGroup(page)
            sync(account, in: installation.accountGroup)
            var groups: [UIBarButtonItemGroup] = []
            if !account.isEmpty { groups.append(installation.accountGroup) }
            groups.append(installation.syncGroup)
            if !page.isEmpty { groups.append(installation.pageGroup) }
            if !(item.rightBarButtonItems ?? []).isEmpty { item.rightBarButtonItems = [] }
            if !sameObjects(item.trailingItemGroups, groups) { item.trailingItemGroups = groups }
        } else {
            if !item.trailingItemGroups.isEmpty { item.trailingItemGroups = [] }
            // Bar order leading→trailing is [page tools][space][bell][profile]; UIKit's
            // `rightBarButtonItems` lists trailing-most first.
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
            let trailing = Array(ordered.reversed())
            if !sameObjects(item.rightBarButtonItems ?? [], trailing) {
                item.rightBarButtonItems = trailing
            }
        }
        installation.syncIndicator.setMode(actions.chromeSession.syncActivity.indicatorMode, animated: false)
    }

    /// Finds the shell-installed sync activity indicator regardless of horizontal or vertical bar placement.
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
        guard let installation = objc_getAssociatedObject(
            item, &chromeInstallationKey
        ) as? UKRootChromeInstallation else {
            return
        }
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
        if let current = objc_getAssociatedObject(item, &chromeInstallationKey) as? UKRootChromeInstallation {
            return current
        }
        let current = UKRootChromeInstallation()
        objc_setAssociatedObject(item, &chromeInstallationKey, current, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return current
    }
}

nonisolated(unsafe) private var chromeInstallationKey: UInt8 = 0

/// Stable UIKit objects per navigation item. Pages may regenerate a bar item while
/// refreshing state; matching transition/accessibility identifiers update the retained
/// object instead of removing the menu's anchor from the rail.
@MainActor
final class UKRootChromeInstallation {
    let drawer = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
    let bell = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
    let profile = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
    var stashedLeftBarButtonItems: [UIBarButtonItem]?
    let fixedSpace: UIBarButtonItem
    let syncSpacer: UIBarButtonItem
    let syncIndicator: UKSyncActivityIndicator
    let syncActivity: UIBarButtonItem
    let syncGroup: UIBarButtonItemGroup
    let pageRepresentative: UIBarButtonItem
    let pageGroup: UIBarButtonItemGroup
    let accountGroup = UIBarButtonItemGroup(barButtonItems: [], representativeItem: nil)
    let leadingGroup = UIBarButtonItemGroup(barButtonItems: [], representativeItem: nil)
    var profileMenuKey: String?
    private var pageItems: [String: UIBarButtonItem] = [:]
    private var leadingItems: [String: UIBarButtonItem] = [:]

    init() {
        let indicator = UKSyncActivityIndicator()
        syncIndicator = indicator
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
                if target !== source { copy(source, to: target) }
                return target
            }
            let target = scope == "split" ? UIBarButtonItem() : source
            if target !== source { copy(source, to: target) }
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
/// (24 pt, 3 pt stroke) or an offline cloud icon filling its reserved 24 pt slot.
@MainActor
final class UKSyncActivityIndicator: UIView {
    private let arc = UKArcView(size: .small)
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
        activity = arc.subviews.compactMap { $0 as? UIActivityIndicatorView }.first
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
