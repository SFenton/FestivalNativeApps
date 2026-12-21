import CoreGraphics
import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Shell environment actions

/// Environment action that opens the profile selection sheet from anywhere
/// (e.g. an in-page "Choose Profile" empty-state button).
///
/// `FestivalRootView` installs the real handler; the default is a no-op so hosted
/// previews and tests can render screens without the shell.
///
/// Always equal: the root re-creates the closure on every body pass (for example when
/// a pop writes the path back) and closures never compare equal, so without this every
/// view reading the action is invalidated after each navigation. The handler only
/// flips root-owned `@State`, so any instance behaves identically.
struct OpenProfileAction: Equatable {
    let handler: @MainActor () -> Void

    /// Present profile selection.
    @MainActor func callAsFunction() { handler() }

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// Environment action that opens the leading navigation drawer.
///
/// Equatable for the same reason as ``OpenProfileAction``.
struct OpenDrawerAction: Equatable {
    let handler: @MainActor () -> Void

    /// Slide the drawer in.
    @MainActor func callAsFunction() { handler() }

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// Environment action that opens the root shell's notifications sheet.
///
/// The iPhone account pill's bell opens it (issue #632), so the floating page tools know
/// to hide while it is open; the iPad menu bar opens it too. Equatable for the same
/// reason as ``OpenProfileAction``.
struct OpenNotificationsAction: Equatable {
    let handler: @MainActor () -> Void

    /// Present the notifications sheet.
    @MainActor func callAsFunction() { handler() }

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// Environment action that pushes a route on the currently selected section's stack
/// (the root-owned path), for chrome presented above it such as the notifications sheet.
///
/// Equatable for the same reason as ``OpenProfileAction``.
struct PushRouteAction: Equatable {
    let handler: @MainActor (AppRoute) -> Void

    /// Push `route` on the current section's navigation stack.
    @MainActor func callAsFunction(_ route: AppRoute) { handler(route) }

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// Environment action that opens the app's Settings: the Settings section on iOS and
/// iPadOS, the Settings window's Paths pane (Filter Invalid Scores) on the Mac.
///
/// Equatable for the same reason as ``OpenProfileAction``.
struct OpenAppSettingsAction: Equatable {
    let handler: @MainActor () -> Void

    /// Show Settings.
    @MainActor func callAsFunction() { handler() }

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

// MARK: - Rail overflow ranking

/// Rail overflow ranking for the shared tab-root chrome (operator decision,
/// 2026-09-28): folded iPhone Duo with a profile selected only fits **two** root
/// toolbar items plus the system "…" overflow in the vertical bar (5 tabs leave
/// little room). Bell and Profile (``FestivalRootTrailingItems``) stay visible;
/// the hamburger drawer button (``DrawerButton``) overflows into "…" as "Menu".
/// Giving the hamburger `.high` priority too instead pushed the profile avatar
/// into "…" — the wrong tradeoff, since the selected profile's identity is the
/// more useful item to keep visible at a glance
/// (`.agents/design/apple/duo.md` "Toolbar rules"). Anonymous sessions (3 tabs)
/// have enough room that every item stays visible regardless of this ranking.
///
/// `FestivalRootChrome`/`FestivalRootTrailingItems` apply this as the real
/// `visibilityPriority`, so ``RootChromeRailPriorityTests`` pins the decision
/// against a regression, not just a comment.
///
/// Global search is the Search tab (issue #92), so it is no longer a rail item. The
/// separate Search tab leaves the folded rail room for only two items plus "…" with a
/// profile selected (measured 2026-10-04): with Quick Links at `.high` too, the profile
/// moved into "…". So Quick Links keeps the default priority, like Sort and Filter, and
/// the badged bell and the profile identity stay visible (HIG Designing for iPhone Duo:
/// "Set visibility priority by group ... to preserve frequent actions ... and
/// status/badged items"). Horizontal bars show Quick Links regardless.
///
/// A page's own rail action (``VerticalBarActionItem``) ranks by prominence: the page's
/// primary action (Player Select / Switch, drawn prominent) stays visible like the
/// bell and profile, so it renders blue in the rail instead of hiding in "…" (issue
/// #351; HIG Designing for iPhone Duo: "Place primary navigation (Back/Close) at the
/// top, then prominent actions (Done)"). Song Detail's own actions also outrank
/// ordinary page tools without adopting the prominent fill.
enum RootChromeRailItem: CaseIterable, Equatable {
    case drawer
    case quickLinks
    case bell
    case profile
    /// A plain page action mirrored into the rail.
    case pageAction
    /// The page's prominent primary action mirrored into the rail.
    case primaryPageAction
    /// Song Detail's Paths and Item Shop actions.
    case songDetailAction

    /// True when the system should keep this item visible ahead of same-bar
    /// items with standard priority once the vertical bar runs out of room.
    var staysVisibleAheadOfOthers: Bool {
        switch self {
        case .quickLinks, .pageAction: false
        case .drawer, .bell, .profile, .primaryPageAction, .songDetailAction: true
        }
    }
}

/// Presentation shape for a vertical-rail item group.
enum RailGroupShape: Equatable {
    /// No item, so the group is omitted.
    case none
    /// One item, presented directly without an overflow representative.
    case inline
    /// Two or more items, presented through the native More representative.
    case collapsible

    /// Resolves the group shape from its current item count.
    nonisolated static func forItemCount(_ count: Int) -> RailGroupShape {
        count <= 0 ? .none : count == 1 ? .inline : .collapsible
    }
}

/// Rules for menus whose child count does not justify a menu.
enum MenuFlattening {
    /// A one-child menu is its child.
    nonisolated static func flattens(childCount: Int) -> Bool { childCount == 1 }
}

// MARK: - Trailing glass groups

/// A trailing item in the persistent top bar (issue #92), leading to trailing.
enum RootChromeTrailingItem: Equatable {
    /// A page action (Songs Sort, Filter; Song Detail Item Shop, Paths…).
    case pageAction
    /// The page's Quick Links menu.
    case quickLinks
    /// The notifications bell (a profile is selected).
    case bell
    /// The profile button, always the trailing-most item.
    case profile
}

/// How the persistent top bar's trailing items split into Liquid Glass groups (iOS 26+).
///
/// Issue #92: two groups, page tools (page actions, then Quick Links) and account
/// (Notifications, Profile), separated by a toolbar spacer. HIG Toolbars "Item
/// groupings": "Trailing: important always-available items" and "generally use no more
/// than three groups". SwiftUI merges adjacent bar items into one capsule, so the page
/// tools share one capsule and the bell and profile share the other.
///
/// The iPhone Duo vertical bar gets no fixed spacer: HIG Designing for iPhone Duo, "Group
/// related items with `ToolbarItemGroup`/`UIBarButtonItemGroup`; system spacing adapts,
/// so don't add fixed spacing."
enum RootChromeTrailingGroups {
    /// Whether the account group (bell, profile) is separated from the page tools by a
    /// `ToolbarSpacer(.fixed)`.
    ///
    /// - Parameter chrome: Current section chrome.
    /// - Returns: False only in the system vertical bar.
    static func separatesAccount(chrome: DeviceLayout.SectionChrome) -> Bool {
        !chrome.isVerticalBar
    }

    /// The glass groups the trailing items form, leading to trailing.
    ///
    /// - Parameters:
    ///   - pageActions: Number of page actions (0 when the page has none or they are
    ///     folded into one menu, which then counts as one).
    ///   - showsQuickLinks: The page offers Quick Links.
    ///   - showsBell: The bell shows (a profile is selected and the page allows it).
    ///   - chrome: Current section chrome.
    /// - Returns: One array per glass group, in bar order. Never more than two groups.
    static func resolve(
        pageActions: Int, showsQuickLinks: Bool, showsBell: Bool,
        chrome: DeviceLayout.SectionChrome
    ) -> [[RootChromeTrailingItem]] {
        let tools = Array(repeating: RootChromeTrailingItem.pageAction, count: max(0, pageActions))
            + (showsQuickLinks ? [.quickLinks] : [])
        let account: [RootChromeTrailingItem] = (showsBell ? [.bell] : []) + [.profile]
        guard separatesAccount(chrome: chrome), !tools.isEmpty else {
            return tools.isEmpty ? [account] : [tools + account]
        }
        return [tools, account]
    }
}

/// Account controls shown by the shell for the current form factor.
enum RootAccountChrome: Equatable {
    /// Bell followed by Profile, optionally sharing one system glass pill.
    case separate(bell: Bool, inAccountPill: Bool)
    /// One avatar carrying the unread badge and a Profile/Notifications menu.
    case combinedMenu

    /// Resolves the account controls from layout policy rather than device names.
    ///
    /// - Parameters:
    ///   - hasPlayer: A player is selected.
    ///   - showsNotifications: The page offers Notifications.
    ///   - floatsPageTools: Page tools float above a horizontal tab bar.
    ///   - pose: The resolved window pose.
    /// - Returns: The account controls to install.
    static func resolve(
        hasPlayer: Bool, showsNotifications: Bool, floatsPageTools: Bool,
        pose: DeviceLayout.Pose
    ) -> RootAccountChrome {
        guard hasPlayer else {
            return .separate(bell: false, inAccountPill: floatsPageTools)
        }
        if floatsPageTools, pose == .standard {
            return showsNotifications
                ? .combinedMenu
                : .separate(bell: false, inAccountPill: false)
        }
        return .separate(bell: showsNotifications, inAccountPill: floatsPageTools)
    }

    /// Whether the selected-player avatar fills its standard system item.
    var avatarFillsItem: Bool {
        if case .separate(_, true) = self { return false }
        return true
    }
}

// MARK: - Bar item spoken state

/// What VoiceOver reads for a page tool that names its current choice (Sort order,
/// active filters, Quick Links section, chosen instrument).
///
/// A SwiftUI toolbar item in an iOS system navigation bar is bridged with its label and
/// identifier but not its `.accessibilityValue`, on a `Button` or its `Label` alike:
/// measured on the folded iPhone Duo's vertical bar (iOS 27.1) and the iPad's horizontal
/// bar (iOS 27.0, apple-ci), where Sort and Filter Songs read only their names (#432).
/// So in a system bar the state joins the label, as the bell's unread count does
/// (``NotificationBadge``); VoiceOver still reads "Filter Songs, No filters". The rule
/// follows the bar, not an OS version (iPad on iOS 26.5 kept the value), so every iOS
/// navigation-bar tool reads the same way. The iPhone floating page tools (SwiftUI views,
/// ``EnvironmentValues/pageToolsFloating``) and the Mac toolbar keep a separate value.
/// HIG Accessibility: "Describe the element's current state (selected, disabled, value)".
enum BarItemSpokenState {
    /// Where the tool is drawn.
    enum Placement: Sendable, Equatable {
        /// An iOS system navigation bar (iPad, the iPhone Duo vertical bar, the Duo inner
        /// display, iOS before 26.1): drops the value.
        case systemBar
        /// The iPhone floating page tools, SwiftUI views: keep the value.
        case floating
        /// The Mac toolbar: keeps the value.
        case mac
    }

    /// The label and value to publish.
    ///
    /// - Parameters:
    ///   - label: The tool's name ("Filter Songs").
    ///   - value: Its current state ("No filters"); empty when it has none.
    ///   - placement: Where the tool is drawn.
    /// - Returns: `label` and `value` unchanged, or in a system bar the label
    ///   "label, value" and an empty value.
    static func resolve(label: String, value: String, placement: Placement) -> (label: String, value: String) {
        guard placement == .systemBar, !value.isEmpty else { return (label, value) }
        return ("\(label), \(value)", "")
    }

    /// The placement on this platform.
    ///
    /// - Parameter floating: The tool is one of the iPhone floating page tools.
    /// - Returns: ``Placement/mac`` on macOS, else floating or a system bar.
    static func placement(floating: Bool) -> Placement {
        #if os(macOS)
        .mac
        #else
        floating ? .floating : .systemBar
        #endif
    }
}

/// Bell badge copy for the unread-notification count (web `HeaderActions.tsx:68`).
enum NotificationBadge {
    /// Largest count shown verbatim; higher counts read "9+" like the web bell.
    static let cap = 9

    /// Badge text for the bell.
    ///
    /// - Parameter unreadCount: Rows in the sheet's "New" section.
    /// - Returns: The count, "9+" above ``cap``, or nil (no badge) when nothing is unread.
    static func text(unreadCount: Int) -> String? {
        guard unreadCount > 0 else { return nil }
        return unreadCount > cap ? "\(cap)+" : String(unreadCount)
    }

    /// VoiceOver label for the bell; it carries the exact count, not the capped badge.
    ///
    /// - Parameter unreadCount: Rows in the sheet's "New" section.
    /// - Returns: "Notifications, N unread", or "Notifications" when nothing is unread.
    static func accessibilityLabel(unreadCount: Int) -> String {
        unreadCount > 0 ? "Notifications, \(unreadCount) unread" : "Notifications"
    }

    /// VoiceOver label for an avatar that also carries the unread count.
    ///
    /// - Parameters:
    ///   - displayName: The selected player's display name.
    ///   - unreadCount: The exact unread count, not the capped badge text.
    /// - Returns: The selected Profile label, including unread notifications when present.
    static func accountAccessibilityLabel(displayName: String, unreadCount: Int) -> String {
        unreadCount > 0
            ? "Profile: \(displayName), \(unreadCount) unread notifications"
            : "Profile: \(displayName)"
    }
}

/// Top-right profile action: the selected player's initial, or an add-profile glyph.
///
/// In a system vertical bar (iPhone Duo) the selected player shows as the symbol
/// `person.crop.circle.fill` titled "Profile: <name>" instead of the monogram: a
/// custom-view item cannot go vertical, so the system would keep a horizontal top bar
/// just for it (`.agents/design/apple/duo.md`, B1). Horizontal bars keep the monogram.
///
/// Callers pass `\.profileButtonAction` (``ProfileButtonAction``): with a selected
/// player the button opens their Statistics page, not profile search (issue #290).
enum RootProfileButton {
    /// VoiceOver hint describing where the button goes.
    ///
    /// - Parameter hasPlayer: Whether a player is selected.
    /// - Returns: "Opens your statistics" with a selection, else "Opens profile selection".
    static func accessibilityHint(hasPlayer: Bool) -> String {
        hasPlayer ? "Opens your statistics" : "Opens profile selection"
    }

    /// VoiceOver hint for the selected-player account menu.
    static let menuAccessibilityHint = "Shows Profile and Notifications"

    /// How the profile action is drawn for a player and section chrome.
    enum Presentation: Equatable {
        /// Add-profile symbol (no selection).
        case choose
        /// Monogram avatar (horizontal bars).
        case monogram(String)
        /// Titled symbol item (system vertical bar).
        case symbol(title: String)

        /// Resolve the presentation.
        ///
        /// - Parameters:
        ///   - displayName: Selected player's name, or nil when anonymous.
        ///   - chrome: Current section chrome.
        /// - Returns: The presentation.
        static func resolve(displayName: String?, chrome: DeviceLayout.SectionChrome) -> Presentation {
            guard let displayName else { return .choose }
            if case .verticalBar = chrome { return .symbol(title: "Profile: \(displayName)") }
            return .monogram(displayName)
        }

        /// The toolbar item's shared Liquid Glass background (iOS 26+) for this
        /// presentation.
        ///
        /// The monogram is its own filled circle, so it hides the system glass that
        /// would otherwise show as a ring around it (issue #311; web `HeaderActions`
        /// profile button: `background: 'none'`, `border: 'none'`). The add-profile and
        /// vertical-bar symbols keep the system glass like every other bar glyph.
        var sharedBackground: Bool { sharedBackground(inAccountPill: false) }

        /// The shared background, also in the iPhone account pill (issue #632), where the
        /// smaller monogram sits inside the glass it shares with the bell.
        ///
        /// - Parameter inAccountPill: The bell and profile share one glass pill.
        /// - Returns: False when the monogram hides the shared background.
        func sharedBackground(inAccountPill: Bool) -> Bool {
            if !inAccountPill, case .monogram = self { return false }
            return true
        }
    }

    /// How the monogram avatar is drawn in a horizontal bar.
    struct MonogramMetrics: Equatable {
        /// Avatar diameter in points.
        let diameter: CGFloat
        /// Whether the avatar keeps its 1 pt `glassBorder` rim.
        let outlined: Bool
        /// Points the circle draws past its layout (alignment) rect on each side.
        let overhang: CGFloat

        /// Create metrics.
        ///
        /// - Parameters:
        ///   - diameter: Avatar diameter in points.
        ///   - outlined: Whether the avatar keeps its rim.
        ///   - overhang: Overhang past the layout rect on each side, in points.
        init(diameter: CGFloat, outlined: Bool, overhang: CGFloat = 0) {
            self.diameter = diameter
            self.outlined = outlined
            self.overhang = overhang
        }

        /// The padding a bar puts on each side of an item whose shared glass is hidden
        /// (measured on iOS/iPadOS 26.5: a background-less 44 pt image sat 10 pt in from
        /// where its glass circle had been, and 22 pt instead of the 12 pt group gap from
        /// the bell's glass beside it).
        static let hiddenGlassPadding: CGFloat = 10

        /// Resolve the metrics for the bar the avatar sits in.
        ///
        /// - Parameter liquidGlassBar: The bar draws a glass circle per item (iOS 26+).
        /// - Returns: With Liquid Glass, the 44 pt diameter of a bar item's glass circle
        ///   (the Back button and drawer) with no rim, overhanging the hidden-glass padding so
        ///   the avatar fills exactly the circle the glass drew (issue #311); before that,
        ///   the 30 pt outlined avatar of a classic bar and the macOS toolbar.
        static func resolve(liquidGlassBar: Bool) -> MonogramMetrics {
            resolve(liquidGlassBar: liquidGlassBar, inAccountPill: false)
        }

        /// The diameter of the monogram inside the iPhone account pill (issue #632): the
        /// size of a bar glyph's artwork, so it sits inside the pill's 44 pt glass with
        /// the same clear space as the bell beside it.
        static let pillDiameter: CGFloat = 30

        /// Resolve the metrics for the bar the avatar sits in.
        ///
        /// - Parameters:
        ///   - liquidGlassBar: The bar draws a glass circle per item (iOS 26+).
        ///   - inAccountPill: The avatar shares one glass pill with the bell (iPhone,
        ///     issue #632).
        /// - Returns: In the pill, a ``pillDiameter`` avatar with no rim inside the
        ///   shared glass; otherwise ``resolve(liquidGlassBar:)``'s full-circle avatar.
        static func resolve(liquidGlassBar: Bool, inAccountPill: Bool) -> MonogramMetrics {
            if liquidGlassBar && inAccountPill {
                return MonogramMetrics(diameter: pillDiameter, outlined: false)
            }
            return liquidGlassBar
                ? MonogramMetrics(diameter: 44, outlined: false, overhang: hiddenGlassPadding)
                : MonogramMetrics(diameter: 30, outlined: true)
        }

        /// Metrics for the running system.
        ///
        /// - Parameter inAccountPill: The avatar shares one glass pill with the bell.
        /// - Returns: The metrics.
        static func current(inAccountPill: Bool = false) -> MonogramMetrics {
            #if os(iOS)
            if #available(iOS 26.0, *) { return resolve(liquidGlassBar: true, inAccountPill: inAccountPill) }
            #endif
            return resolve(liquidGlassBar: false, inAccountPill: inAccountPill)
        }
    }

}

// MARK: - Avatar

/// Circular monogram for a selected profile (players have no public avatar image).
enum ProfileAvatar {
    /// First letter or digit of the display name, upper-cased.
    nonisolated static func initial(for name: String) -> String {
        guard let first = name.first(where: { $0.isLetter || $0.isNumber }) else { return "?" }
        return String(first).uppercased()
    }

}

// MARK: - Monogram bar item

/// Everything that changes a rendered monogram's pixels.
///
/// The image depends only on the initial (``ProfileAvatar/initial(for:)``), so names
/// sharing an initial share one image and the cache stays tiny.
struct MonogramImageKey: Hashable {
    let initial: String
    let size: CGFloat
    let scale: CGFloat
    let outlined: Bool
    let overhang: CGFloat

    /// Create the key for a player.
    ///
    /// - Parameters:
    ///   - name: Player display name.
    ///   - size: Avatar diameter in points.
    ///   - scale: Display scale; values below 1 (an unset environment) render at 1x.
    ///   - outlined: Whether the avatar draws its 1 pt rim.
    ///   - overhang: Points the circle draws past its alignment rect on each side.
    init(
        name: String, size: CGFloat, scale: CGFloat, outlined: Bool = true, overhang: CGFloat = 0
    ) {
        initial = ProfileAvatar.initial(for: name)
        self.size = size
        self.scale = max(scale, 1)
        self.outlined = outlined
        self.overhang = max(overhang, 0)
    }
}
