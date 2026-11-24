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
    /// The bell and profile share one glass pill (page tools float above the tab bar).
    var chromeInAccountPill: Bool { get }
}

// MARK: - Bar items

/// Builds the shell's bar items: the hamburger button (leading), then the notifications
/// bell and the profile button (trailing, avatar rightmost). The UIKit counterpart of
/// `FestivalRootChrome`, `FestivalRootTrailingItems`, `DrawerButton`,
/// `NotificationsButton` and `RootProfileButton`; identifiers, labels and hints are the
/// SwiftUI ones.
@MainActor
enum UKRootChrome {
    // MARK: Drawer button

    /// The hamburger button that opens the drawer.
    ///
    /// - Parameter actions: The shell.
    /// - Returns: The leading bar item.
    static func drawerItem(actions: any UKChromeActions) -> UIBarButtonItem {
        let item = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
        return configureDrawerItem(item, actions: actions)
    }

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
        applyRailPlacement(highPriority: false, to: item, chrome: actions.chromeLayout.sectionChrome)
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
        var items: [UIBarButtonItem] = []
        if showsNotifications, session.selectedPlayer != nil {
            let bell = configureBellItem(installation.bell, actions: actions)
            items.append(bell)
        }
        let profile = configureProfileItem(installation.profile, actions: actions)
        items.append(profile)
        for item in items {
            applyRailPlacement(highPriority: true, to: item, chrome: layout.sectionChrome)
        }
        // `rightBarButtonItems` lays out trailing-most first.
        return items
    }

    /// The notifications bell.
    ///
    /// - Parameter actions: The shell.
    /// - Returns: The bar item with its unread badge.
    static func bellItem(actions: any UKChromeActions) -> UIBarButtonItem {
        let item = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
        return configureBellItem(item, actions: actions)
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

    /// The profile button: the selected player's monogram, the add-profile glyph, or the
    /// titled symbol in a system vertical bar.
    ///
    /// - Parameter actions: The shell.
    /// - Returns: The bar item.
    static func profileItem(actions: any UKChromeActions) -> UIBarButtonItem {
        let item = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
        return configureProfileItem(item, actions: actions)
    }

    /// Updates a stable profile item as identity and rail presentation change.
    private static func configureProfileItem(
        _ item: UIBarButtonItem, actions: any UKChromeActions
    ) -> UIBarButtonItem {
        let session = actions.chromeSession
        let layout = actions.chromeLayout
        let scale = UIScreen.main.scale
        let presentation = RootProfileButton.Presentation.resolve(
            displayName: session.selectedPlayer?.displayName, chrome: layout.sectionChrome
        )
        let action = UIAction { [weak actions] _ in actions?.chromePressProfile() }
        switch presentation {
        case .choose:
            action.title = "Choose Profile"
            item.image = UIImage(systemName: "person.crop.circle")
        case let .monogram(name):
            let metrics = RootProfileButton.MonogramMetrics.current(inAccountPill: actions.chromeInAccountPill)
            action.title = "Profile: \(name)"
            item.image = UKMonogram.image(
                name: name, size: metrics.diameter, scale: scale, outlined: metrics.outlined,
                overhang: metrics.overhang
            )
        case let .symbol(title):
            action.title = title
            item.image = UIImage(systemName: "person.crop.circle.fill")
        }
        item.primaryAction = action
        item.tintColor = BrandUIColors.textPrimary
        if #available(iOS 26.0, *) {
            item.hidesSharedBackground = {
                if case .monogram = presentation, !actions.chromeInAccountPill { return true }
                return false
            }()
        }
        item.accessibilityLabel = session.selectedPlayer.map { "Profile: \($0.displayName)" } ?? "Choose Profile"
        item.accessibilityHint = RootProfileButton.accessibilityHint(hasPlayer: session.selectedPlayer != nil)
        item.accessibilityIdentifier = "fst.shell.profile"
        assignIdentifier("fst.shell.profile", to: item)
        item.largeContentSizeImage = UIImage(systemName: "person.crop.circle")
        // Without an explicit menu action, the Duo's More menu names the symbol "account".
        action.image = layout.sectionChrome.isVerticalBar ? item.image : item.largeContentSizeImage
        item.menuRepresentation = action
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

    // MARK: Installing

    /// Puts the shell's items on a page's navigation item.
    ///
    /// - Parameters:
    ///   - controller: The page (a section root, or any page that shows the account group).
    ///   - actions: The shell.
    ///   - drawer: Whether the page also gets the hamburger button (section roots).
    ///   - drawerSupplementsBack: Whether the drawer must preserve the display-edge
    ///     item's Back. It joins page actions on the vertical rail and leads beside
    ///     Back on a horizontal bar.
    ///   - pageItems: The page's own trailing actions, listed before the account group.
    ///   - forwardsPageItems: The actions may come from other pages in an active split.
    ///   - showsAccount: Whether this bar owns the window's account group.
    ///   - showsNotifications: Whether that group includes the bell.
    static func install(
        on controller: UIViewController, actions: any UKChromeActions, drawer: Bool,
        drawerSupplementsBack: Bool = false, pageItems: [UIBarButtonItem] = [],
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
        let drawerInPageGroup = drawer && drawerSupplementsBack && vertical
        if !drawer || !drawerSupplementsBack || drawerInPageGroup {
            removeSupplementalDrawer(from: item, installation: installation)
        }
        var supplementalDrawer: UIBarButtonItem?
        if drawer {
            let button = configureDrawerItem(installation.drawer, actions: actions)
            let layout = actions.chromeLayout
            if drawerSupplementsBack {
                if vertical {
                    // A custom split Back is not the navigation controller's system
                    // Back. A leading item group can therefore replace it in the
                    // Duo rail; keep Back as the leading item and put the root
                    // drawer in the independent page-action group instead.
                    if !item.centerItemGroups.isEmpty { item.centerItemGroups = [] }
                    supplementalDrawer = button
                } else {
                    if item.leftBarButtonItem === button { item.leftBarButtonItem = nil }
                    if !item.centerItemGroups.isEmpty { item.centerItemGroups = [] }
                    sync([button], in: installation.drawerGroup)
                    installation.drawerGroup.menuRepresentation = button.menuRepresentation
                    var groups = item.leadingItemGroups.filter { $0 !== installation.drawerGroup }
                    groups.append(installation.drawerGroup)
                    if !sameObjects(item.leadingItemGroups, groups) { item.leadingItemGroups = groups }
                    item.leftItemsSupplementBackButton = true
                }
            } else if layout.pose == .folded, layout.orientation == .portrait, layout.sectionChrome.isVerticalBar,
               showsAccount, showsNotifications, actions.chromeSession.selectedPlayer != nil {
                // UIKit reserves the leading slot before considering trailing priorities.
                item.leftBarButtonItem = nil
                sync([button], in: installation.drawerGroup)
                installation.drawerGroup.menuRepresentation = button.menuRepresentation
                if !sameObjects(item.centerItemGroups, [installation.drawerGroup]) {
                    item.centerItemGroups = [installation.drawerGroup]
                }
            } else {
                if !item.centerItemGroups.isEmpty { item.centerItemGroups = [] }
                if item.leftBarButtonItem !== button { item.leftBarButtonItem = button }
            }
        } else {
            clearDrawer(from: item, installation: installation)
        }
        let page = (supplementalDrawer.map { [$0] } ?? [])
            + installation.reconcile(pageItems, scope: forwardsPageItems ? "split" : "page")
        for pageItem in page {
            applyRailPlacement(highPriority: false, to: pageItem, chrome: chrome)
        }
        let account = showsAccount
            ? accountItems(actions: actions, showsNotifications: showsNotifications, installation: installation)
            : []
        if vertical {
            // Every page action has one rail group with a native representative. The
            // account group is independent and its items are the only high-priority ones,
            // so the tab rail and page group may compress without moving Profile away.
            sync(page, in: installation.pageGroup)
            sync(account, in: installation.accountGroup)
            var groups: [UIBarButtonItemGroup] = []
            if !page.isEmpty { groups.append(installation.pageGroup) }
            if !account.isEmpty { groups.append(installation.accountGroup) }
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
            ordered += account
            let trailing = Array(ordered.reversed())
            if !sameObjects(item.rightBarButtonItems ?? [], trailing) {
                item.rightBarButtonItems = trailing
            }
        }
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
        removeSupplementalDrawer(from: item, installation: installation)
        if item.trailingItemGroups.contains(where: {
            $0 === installation.pageGroup || $0 === installation.accountGroup
        }) {
            item.trailingItemGroups = []
        }
        if (item.rightBarButtonItems ?? []).contains(where: installation.owns) {
            item.rightBarButtonItems = []
        }
    }

    private static func clearDrawer(from item: UINavigationItem, installation: UKRootChromeInstallation) {
        if item.leftBarButtonItem === installation.drawer { item.leftBarButtonItem = nil }
        if sameObjects(item.centerItemGroups, [installation.drawerGroup]) { item.centerItemGroups = [] }
    }

    private static func removeSupplementalDrawer(
        from item: UINavigationItem, installation: UKRootChromeInstallation
    ) {
        guard item.leadingItemGroups.contains(where: { $0 === installation.drawerGroup }) else { return }
        item.leadingItemGroups.removeAll { $0 === installation.drawerGroup }
        if item.leadingItemGroups.isEmpty { item.leftItemsSupplementBackButton = false }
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
            applyRailPlacement(highPriority: false, to: pinned, chrome: .verticalBar(.leading))
        }
        sync(stable, in: installation.leadingGroup)
        var groups = stable.isEmpty ? [] : [installation.leadingGroup]
        if item.leadingItemGroups.contains(where: { $0 === installation.drawerGroup }) {
            groups.append(installation.drawerGroup)
        }
        if item.leftItemsSupplementBackButton != !groups.isEmpty {
            item.leftItemsSupplementBackButton = !groups.isEmpty
        }
        if !sameObjects(item.leadingItemGroups, groups) { item.leadingItemGroups = groups }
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
private final class UKRootChromeInstallation {
    let drawer = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
    let bell = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
    let profile = UIBarButtonItem(title: nil, image: nil, target: nil, action: nil)
    let fixedSpace: UIBarButtonItem
    let pageRepresentative: UIBarButtonItem
    let pageGroup: UIBarButtonItemGroup
    let accountGroup = UIBarButtonItemGroup(barButtonItems: [], representativeItem: nil)
    let leadingGroup = UIBarButtonItemGroup(barButtonItems: [], representativeItem: nil)
    let drawerGroup = UIBarButtonItemGroup(barButtonItems: [], representativeItem: nil)
    private var pageItems: [String: UIBarButtonItem] = [:]
    private var leadingItems: [String: UIBarButtonItem] = [:]

    init() {
        if #available(iOS 26.0, *) {
            fixedSpace = UIBarButtonItem.fixedSpace()
        } else {
            fixedSpace = UIBarButtonItem(barButtonSystemItem: .fixedSpace, target: nil, action: nil)
        }
        let representative = UIBarButtonItem(
            title: "More", image: UIImage(systemName: "ellipsis"), target: nil, action: nil
        )
        representative.accessibilityLabel = "More page actions"
        representative.accessibilityIdentifier = "fst.shell.rail.page-actions"
        if #available(iOS 26.0, *) { representative.identifier = "fst.shell.rail.page-actions" }
        if #available(iOS 27.0, *) { representative.visibilityPriority = .standard }
        if #available(iOS 27.1, *) { representative.axisBehavior = .verticalPreferred }
        pageRepresentative = representative
        pageGroup = UIBarButtonItemGroup(barButtonItems: [], representativeItem: representative)
        pageGroup.alwaysAvailable = true
        accountGroup.alwaysAvailable = true
    }

    /// Retains bar items by stable identifier. Split anchors never borrow a page's own
    /// item: another pane can supply a different action under the same identifier.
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
        if item === drawer || item === bell || item === profile || item === fixedSpace { return true }
        return pageItems.values.contains { $0 === item }
    }

    private func stableKey(for item: UIBarButtonItem, scope: String, index: Int) -> String {
        if let identifier = item.accessibilityIdentifier, !identifier.isEmpty { return "\(scope):\(identifier)" }
        if #available(iOS 26.0, *), let identifier = item.identifier { return "\(scope):\(identifier)" }
        if let title = item.title, !title.isEmpty { return "\(scope):\(title)" }
        return "\(scope):\(index)"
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
        if #available(iOS 26.0, *) {
            if target.identifier != source.identifier { target.identifier = source.identifier }
            target.badge = source.badge
            if target.hidesSharedBackground != source.hidesSharedBackground {
                target.hidesSharedBackground = source.hidesSharedBackground
            }
            if target.sharesBackground != source.sharesBackground { target.sharesBackground = source.sharesBackground }
        }
    }
}
#endif
