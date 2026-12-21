import CoreGraphics
import Foundation
import Observation
import FestivalCore
import FestivalDesign

// MARK: - Order

/// Positions of a page's tools, leading to trailing (issues #92, #632).
///
/// The page's own actions come first in the page's order (Songs: Sort, then Filter),
/// then Quick Links, trailing-most. Notifications and Profile are not page tools: they
/// share the navigation bar's account pill (issue #632).
enum PageToolOrder {
    /// The page's first action (Songs Sort, Find Rival, Rank By…).
    static let primary = 10
    /// The page's second action (Songs Filter, Song Detail Paths…).
    static let secondary = 20
    /// The page's third action (Item Shop List/Grid).
    static let tertiary = 30
    /// The page's Quick Links menu, after its actions.
    static let quickLinks = 90
}

/// SF Symbols shared by Songs, Shop and Suggestions page tools.
enum PageToolSymbols {
    static let filter = "line.3.horizontal.decrease"
    static let sort = "arrow.up.arrow.down"
    static let sortAndFilter = "slider.horizontal.3"
}

// MARK: - Registry

/// The front page's tools for the iPhone floating page tools (issues #92, #632).
///
/// Pages register their tools while they are on screen (`onAppear` … `onDisappear`),
/// tagged with their ``PageToolsScope``; only the most recently appeared page's tools
/// show, so a push, pop or tab switch swaps them and two pages' tools never mix.
@MainActor @Observable
final class PageToolsRegistry {
    /// One registered page tool.
    struct Entry: Identifiable {
        let id: UUID
        /// The page (``PageToolsScope``) that registered it.
        var scope: UUID?
        /// Position in the row (``PageToolOrder``); equal orders keep registration order.
        var order: Int
    }

    private(set) var entries: [Entry] = []
    /// Pages on screen, in the order they appeared; the last is the front page.
    private(set) var pageScopes: [UUID] = []
    /// The tab view's measured width (0 before it is laid out), for
    /// ``FloatingPageToolsFit``.
    private(set) var windowWidth: CGFloat = 0
    /// Pages whose tools have appeared at least once: their tools cross-fade on a later
    /// visit instead of replaying the first reveal (web `hasVisitedPage`, issue #632).
    private(set) var revealedScopes: Set<UUID> = []
    /// A root sheet (Notifications, Profile, Search, a tool menu) covers the page, so
    /// the floating tools hide (web `showMobileFab = isMobile && !notificationsOpen`).
    private(set) var isCovered = false
    /// The selected tab's floating row's top edge in global (window) points, or `nil`
    /// while no tab's row is on screen. A page's own bottom chrome (the iPhone Duo
    /// Filter Songs field, ``BottomSearchField``) stacks above it (issue #633).
    private(set) var floatingRowTop: CGFloat?
    /// The row that made the current ``floatingRowTop`` report.
    @ObservationIgnored private var floatingRowOwner: UUID?
    /// A page-tool menu shown as a compact sheet from a floating tool
    /// (``PageToolMenu``); the host presents it.
    var inlineMenu: PageToolInlineMenu?
    /// The choice picked in ``inlineMenu``, run once its sheet has gone.
    private var pendingChoice: (() -> Void)?

    /// Add or replace a tool, keeping its position when replacing.
    ///
    /// - Parameters:
    ///   - id: Stable identity of the registering view instance.
    ///   - scope: The registering page's scope.
    ///   - order: Position in the row.
    func upsert(id: UUID, scope: UUID?, order: Int) {
        if let index = entries.firstIndex(where: { $0.id == id }) {
            entries[index].scope = scope
            entries[index].order = order
        } else {
            entries.append(Entry(id: id, scope: scope, order: order))
        }
    }

    /// Accepts a renderer's registration payload without storing a view in shared state.
    func upsert<Content>(id: UUID, scope: UUID?, order: Int, content: Content) {
        upsert(id: id, scope: scope, order: order)
    }

    /// Remove a tool (its page disappeared or no longer offers it).
    ///
    /// - Parameter id: Identity passed to ``upsert(id:scope:order:)``.
    func remove(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    /// A page started appearing (a push, a pop revealing it, or a tab switch).
    ///
    /// SwiftUI calls `onAppear` for the incoming page when a transition starts and
    /// `onDisappear` for the outgoing one when it ends, so the most recently appeared
    /// page still on screen is the front one.
    ///
    /// - Parameter scope: The page's scope.
    func pageAppeared(_ scope: UUID) {
        pageScopes.removeAll { $0 == scope }
        pageScopes.append(scope)
    }

    /// A page finished disappearing.
    ///
    /// - Parameter scope: The page's scope.
    func pageDisappeared(_ scope: UUID) {
        pageScopes.removeAll { $0 == scope }
    }

    /// A page's visibility changed: it appeared or disappeared, or its tab was selected
    /// or left.
    ///
    /// Only a page on screen in the selected tab can be the front page. SwiftUI can call
    /// `onAppear` on an unselected tab's root when the tab set changes (a deselect drops
    /// the profile tabs, issue #487); counting that as an appearance put Settings' Quick
    /// Links in place of Songs' Sort and Filter until the user left the page.
    ///
    /// - Parameters:
    ///   - scope: The page's scope.
    ///   - onScreen: Between the page's `onAppear` and `onDisappear`.
    ///   - inSelectedTab: The page's tab is the selected one.
    func pageVisibilityChanged(_ scope: UUID, onScreen: Bool, inSelectedTab: Bool) {
        if onScreen && inSelectedTab {
            pageAppeared(scope)
        } else {
            pageDisappeared(scope)
        }
    }

    /// Forget every page and tool: the window stopped floating page tools (an iPhone Duo
    /// inner window rotated from the tab bar to the vertical bar, #633).
    ///
    /// Pages keep their identity across that change, so while the registry is withdrawn
    /// a page popped or pushed cannot report it; when tools float again, every page on
    /// screen reports itself and its tools afresh (``PageToolsScopeModifier``,
    /// ``PageToolRegistration``). Revealed scopes are kept, so returning tools don't
    /// replay their first-appearance motion.
    func resetPages() {
        entries.removeAll()
        pageScopes.removeAll()
        floatingRowTop = nil
        floatingRowOwner = nil
    }

    /// Whether a page has registered any floating tools (issue #678): only such a page
    /// reserves the floating row's height (``FloatingPageToolsFit/pageBottomReserve(pageBottom:floatingRowTop:)``).
    ///
    /// - Parameter scope: The page's scope.
    /// - Returns: True once one of its tools is registered.
    func hasTools(in scope: UUID) -> Bool {
        entries.contains { $0.scope == scope }
    }

    /// The front page: the most recently appeared page on screen in the selected tab.
    var frontScope: UUID? { pageScopes.last }

    /// The front page's tools in row order; empty when no page is on screen.
    var frontItems: [Entry] {
        guard let front = pageScopes.last else { return [] }
        return entries.enumerated()
            .filter { $0.element.scope == front }
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element)
    }

    /// Whether a page's tools have appeared before (``revealedScopes``).
    ///
    /// - Parameter scope: The page's scope.
    /// - Returns: True after ``markRevealed(_:)``.
    func hasRevealed(_ scope: UUID) -> Bool {
        revealedScopes.contains(scope)
    }

    /// Remember that a page's tools have appeared, so a later visit does not replay the
    /// first reveal.
    ///
    /// - Parameter scope: The page's scope.
    func markRevealed(_ scope: UUID) {
        if !revealedScopes.contains(scope) { revealedScopes.insert(scope) }
    }

    /// Hide or show the floating tools for a covering root sheet, skipping identical
    /// reports.
    ///
    /// - Parameter covered: A root sheet covers the page.
    func setCovered(_ covered: Bool) {
        if isCovered != covered { isCovered = covered }
    }

    /// Record the tab view's width, skipping identical reports so observers are not
    /// invalidated on every layout pass.
    ///
    /// - Parameter width: Its width in points.
    func reportWindow(width: CGFloat) {
        if windowWidth != width { windowWidth = width }
    }

    /// Record the selected tab's floating row's top edge, skipping identical reports.
    ///
    /// A row clears only its own report, so a tab switch never loses the new tab's row
    /// to the old one's late clear.
    ///
    /// - Parameters:
    ///   - top: Its top in global points (whole points), or `nil` once it is off screen
    ///     or no longer selected.
    ///   - owner: The reporting row's identity.
    func reportFloatingRow(top: CGFloat?, from owner: UUID) {
        if top == nil, floatingRowOwner != owner { return }
        floatingRowOwner = top == nil ? nil : owner
        if floatingRowTop != top { floatingRowTop = top }
    }

    /// Show a page-tool menu as a compact sheet (``PageToolMenu``).
    ///
    /// - Parameters:
    ///   - title: The sheet's title.
    ///   - choices: The menu's choices, in menu order.
    func presentInlineMenu(title: String, choices: [PageToolMenuChoice]) {
        pendingChoice = nil
        inlineMenu = PageToolInlineMenu(title: title, choices: choices)
    }

    /// Pick a choice: close the sheet, then run it from ``inlineMenuDismissed()`` so a
    /// sheet it presents (Songs Sort, Filter) never collides with the closing one.
    ///
    /// - Parameter choice: The picked choice.
    func choose(_ choice: PageToolMenuChoice) {
        pendingChoice = choice.action
        inlineMenu = nil
    }

    /// The inline menu's sheet finished closing; run the picked choice, if any.
    func inlineMenuDismissed() {
        let choice = pendingChoice
        pendingChoice = nil
        inlineMenu = nil
        choice?()
    }
}

// MARK: - Menus

/// One choice of a page-tool menu, as the inline fallback sheet lists it (issue #92).
struct PageToolMenuChoice: Identifiable {
    /// Accessibility identifier, matching the `Menu` item's.
    let id: String
    /// Checked (the current Rank By, Band Size or Quick Links section).
    var isSelected = false
    /// What picking it does.
    let action: () -> Void

    /// Creates a renderer-independent menu choice.
    init(id: String, isSelected: Bool = false, action: @escaping () -> Void) {
        self.id = id
        self.isSelected = isSelected
        self.action = action
    }

    /// A renderer may supply its own label without storing it in shared choice state.
    init<Label>(id: String, label: Label, isSelected: Bool = false, action: @escaping () -> Void) {
        self.id = id
        self.isSelected = isSelected
        self.action = action
    }
}

/// A page-tool menu presented as a sheet from a floating page tool (issues #92, #632).
struct PageToolInlineMenu: Identifiable {
    let id = UUID()
    /// The sheet's title (the menu's name).
    let title: String
    /// The choices, in menu order.
    let choices: [PageToolMenuChoice]
}

// MARK: - Fit

/// Fixed slot layout and fold rule for the iPhone floating page tools (pure,
/// unit-tested; issues #92, #300, #632).
///
/// Every tool is its own 44 pt Liquid Glass circle (HIG Buttons: "Minimum hit region:
/// 44x44 pt"), laid out from the trailing edge with ``spacing`` between circles, like
/// the web's mobile floating action buttons (`MobileFloatingActionButton`). Slots never
/// stretch, so a push, pop or tab switch only swaps the tools. Notifications is not a
/// floating tool: it shares the navigation bar's account pill with Profile (#632).
///
/// The row floats above the tab bar in the page's bottom safe area
/// (``FloatingPageToolsInset``), which does not change when scrolling minimizes the
/// tab bar, so the buttons stay put (no inline morph as the old accessory had). A page
/// folds its secondary actions (Songs: Sort and Filter into "Sort and Filter") only when
/// its tools would not fit the row's width; the circles do not grow with text size, so
/// accessibility sizes no longer fold (the Large Content Viewer shows each tool's
/// name, HIG Accessibility).
enum FloatingPageToolsFit {
    /// Diameter of one tool's glass circle, which is also its hit target.
    static let slot: CGFloat = 44
    /// Space between neighbouring circles (web `Gap.sm`).
    static let spacing: CGFloat = 10
    /// Distance from the window's trailing edge to the trailing-most circle (the
    /// system's standard 16 pt content margin on iPhone).
    static let margin: CGFloat = 16
    /// Clear space above and below the row, between the content and the tab bar.
    static let verticalPadding: CGFloat = 8
    /// The bottom safe-area height the row reserves on each page that has tools, so the
    /// last content row scrolls clear of the buttons (issue #678).
    static var reservedHeight: CGFloat { slot + verticalPadding * 2 }

    /// Bottom padding that ends a tool-bearing page's content at the floating row's top
    /// (issue #678).
    ///
    /// The row sits in the tab stack's bottom safe-area inset, but on iOS 26.5 and 27 a
    /// page's scroll view inside the `NavigationStack` still ends at the tab bar: the
    /// page's frame stops there and its scroll content insets only for the tab bar, so
    /// the last row (a failed section's Retry) scrolled under the buttons. (The page's
    /// geometry reports the stack's inset in its safe area, but the scroll view ignores
    /// it.) Measured from the page's frame rather than fixed, it falls to zero wherever
    /// a page already ends above the row, so content is never lifted twice. A page with
    /// no tools passes `nil` and keeps the room down to the tab bar: nothing floats over
    /// it, and at AX5 a leaderboard's rows need that height.
    ///
    /// - Parameters:
    ///   - pageBottom: The page's bottom edge, in window (global) points, before this
    ///     padding.
    ///   - floatingRowTop: The floating row's top in the same space, or `nil` where no
    ///     row floats (``PageToolsRegistry/floatingRowTop``).
    /// - Returns: The overlap to reserve, in whole points (never negative).
    static func pageBottomReserve(pageBottom: CGFloat, floatingRowTop: CGFloat?) -> CGFloat {
        guard let floatingRowTop, pageBottom > 0 else { return 0 }
        return max(0, pageBottom - floatingRowTop).rounded(.up)
    }

    /// Width the row needs for some tools.
    ///
    /// - Parameter pageTools: Page actions plus Quick Links.
    /// - Returns: The row's minimum width in points, excluding ``margin``.
    static func requiredWidth(pageTools: Int) -> CGFloat {
        let count = CGFloat(max(0, pageTools))
        guard count > 0 else { return 0 }
        return count * slot + (count - 1) * spacing
    }

    /// The row's available width in a window: the window less a ``margin`` each side.
    ///
    /// - Parameter windowWidth: The tab view's width.
    /// - Returns: The available width in points, never negative.
    static func availableWidth(windowWidth: CGFloat) -> CGFloat {
        max(0, windowWidth - margin * 2)
    }

    /// Whether the page folds its secondary actions into one menu.
    ///
    /// - Parameters:
    ///   - windowWidth: The tab view's width; zero (not yet measured) never folds.
    ///   - pageTools: Unfolded page actions plus Quick Links.
    /// - Returns: True to fold.
    static func folds(windowWidth: CGFloat, pageTools: Int) -> Bool {
        guard windowWidth > 0 else { return false }
        return availableWidth(windowWidth: windowWidth) < requiredWidth(pageTools: pageTools)
    }
}

/// The pure width policy for the Duo bottom row's title-or-glyph presentation.
enum BottomRowTitleFit {
    /// Whether every opted-in tool can retain its title in the row.
    ///
    /// - Parameters:
    ///   - allowsTitles: The chrome permits titled capsules in this pose.
    ///   - isAccessibilityCategory: Dynamic Type is at an accessibility size.
    ///   - availableWidth: The row's usable width.
    ///   - controlHeight: The minimum icon-only width and button height.
    ///   - spacing: The gap between adjacent tools.
    ///   - items: Each tool's title opt-in and measured titled width.
    /// - Returns: True when at least one title is requested and the complete row fits.
    nonisolated static func shouldRenderTitles(
        allowsTitles: Bool,
        isAccessibilityCategory: Bool,
        availableWidth: CGFloat,
        controlHeight: CGFloat,
        spacing: CGFloat,
        items: [(wantsTitle: Bool, titledWidth: CGFloat)]
    ) -> Bool {
        guard allowsTitles,
              !isAccessibilityCategory,
              availableWidth > 0,
              !items.isEmpty,
              items.contains(where: \.wantsTitle) else {
            return false
        }
        let itemWidth = items.reduce(CGFloat.zero) { total, item in
            total + (item.wantsTitle ? max(controlHeight, item.titledWidth) : controlHeight)
        }
        let totalWidth = itemWidth
            + CGFloat(max(0, items.count - 1)) * spacing
        return totalWidth <= availableWidth + 0.5
    }
}

// MARK: - Placement policy

// MARK: - Slab iPhone

/// Which edge hosts the reusable page-tools row.
enum PageToolsRowEdge: Equatable, Sendable {
    /// Pinned directly beneath the navigation bar (horizontal bottom tab-bar windows:
    /// slab iPhone, compact iPad, iPhone Duo unfolded portrait).
    case top
    /// Pinned at the bottom of the active pane (regular iPad flyout, iPhone Duo
    /// vertical-bar poses).
    case bottom
}

/// The page-tool chrome policy for an ordinary, single-screen iPhone.
enum SlabPhoneChrome {
    /// Whether the window is a slab iPhone.
    ///
    /// - Parameters:
    ///   - floatsPageTools: The window has a horizontal tab bar that would normally float
    ///     page tools.
    ///   - pose: The window's ``DeviceLayout/pose``.
    ///   - isPhone: The device idiom is phone.
    /// - Returns: True only for a standard-pose phone with horizontal tab chrome.
    nonisolated static func applies(
        floatsPageTools: Bool, pose: DeviceLayout.Pose, isPhone: Bool
    ) -> Bool {
        floatsPageTools && pose == .standard && isPhone
    }
}

/// Chooses a page tool's system bar or floating-row destination.
enum PageToolsRowPolicy {
    /// The shared row or the native bar.
    enum Destination: Equatable {
        case bar
        case floatingRow
    }

    /// Resolves whether the unified page-tools row sits at the top or bottom edge.
    ///
    /// - Parameters:
    ///   - pose: The window's physical/device layout pose.
    ///   - hasBottomTabBar: The window presents a horizontal bottom tab bar.
    /// - Returns: The reusable row's active viewport edge.
    nonisolated static func rowEdge(
        pose: DeviceLayout.Pose,
        hasBottomTabBar: Bool
    ) -> PageToolsRowEdge {
        guard pose != .folded else { return .bottom }
        return hasBottomTabBar ? .top : .bottom
    }

    /// Resolves one tool's destination from window and page policy.
    nonisolated static func destination(
        floatsAboveTabBar: Bool,
        verticalBar: Bool,
        staysInBar: Bool,
        prefersBottomRail: Bool,
        slabPhone: Bool = false,
        flyout: Bool = false
    ) -> Destination {
        if staysInBar { return .bar }
        if floatsAboveTabBar { return .floatingRow }
        if flyout { return prefersBottomRail ? .floatingRow : .bar }
        return verticalBar && prefersBottomRail ? .floatingRow : .bar
    }
}

// MARK: - Motion

/// How the floating page tools appear and leave (pure, unit-tested; issue #632).
///
/// Web `MobileFloatingActionButton`: the first time a page's tools appear they fade up
/// right to left, `STAGGER_INTERVAL` 125 ms apart, each over `FADE_DURATION` 400 ms
/// ease-out from 12 px below; returning to a page does not replay that (`hasVisitedPage`)
/// and its tools only cross-fade (`QUICK_FADE_MS` 150 ms), as do tools leaving on a push,
/// pop or tab switch and the whole row hiding while Notifications or another sheet covers
/// it. Reduce Motion (system or the app's setting) removes every fade.
enum FloatingPageToolsMotion: Equatable {
    /// Right-to-left fade-up stagger: a page's first reveal.
    case staggered
    /// A short cross-fade: a revisited page, a tool added later, a tool leaving.
    case quick
    /// No animation (Reduce Motion).
    case none

    /// Delay between neighbouring tools' first fade-up (web `STAGGER_INTERVAL`).
    static let staggerInterval: Double = 0.125
    /// One tool's first fade-up (web `FADE_DURATION`).
    static let fadeDuration: Double = 0.4
    /// The cross-fade for every other change (web `QUICK_FADE_MS`).
    static let quickFade: Double = 0.15
    /// How far a tool rises while it first fades up (web `fadeInUp`, 12 px).
    static let rise: CGFloat = 12

    /// Resolve the motion for the front page's tools.
    ///
    /// - Parameters:
    ///   - reduceMotion: System or in-app Reduce Motion.
    ///   - revealed: The page's tools have appeared before.
    /// - Returns: The motion to use.
    static func resolve(reduceMotion: Bool, revealed: Bool) -> Self {
        if reduceMotion { return .none }
        return revealed ? .quick : .staggered
    }

    /// The delay before a tool fades up in a ``staggered`` reveal: the trailing-most
    /// tool first, then each one to its left (web reveals right to left).
    ///
    /// - Parameters:
    ///   - index: The tool's position, leading to trailing.
    ///   - count: Tools in the row.
    /// - Returns: The delay in seconds; zero for a tool outside the row.
    static func staggerDelay(index: Int, count: Int) -> Double {
        guard index >= 0, index < count else { return 0 }
        return Double(count - 1 - index) * staggerInterval
    }
}

/// The page-tool host's pure layout decision, shared by native shells.
enum FloatingPageToolsHost {
    /// Whether a horizontal tab bar should float page tools.
    nonisolated static func floatsPageTools(in layout: DeviceLayout) -> Bool {
        layout.sectionChrome == .tabBar
    }
}
