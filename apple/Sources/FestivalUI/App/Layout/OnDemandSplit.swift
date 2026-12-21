import CoreGraphics
import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Environment

/// Which half of an on-demand split a page is in.
enum SplitPaneRole: Sendable, Equatable {
    /// The list page's half (or the whole width while nothing is open).
    case leading
    /// The open item's half.
    case trailing
}

/// Asks the leading pane's row for `route` to take assistive-technology focus: the
/// trailing pane just closed (Close, Escape, Back), so focus goes back to the item the
/// person opened rather than the top of the window. A new `token` asks again.
struct ListDetailFocusReturn: Equatable, Sendable {
    let route: AppRoute
    let token: Int
}

/// Opens a route in the trailing pane of the list page on top of the leading pane.
///
/// Equatable by section and list page only: the action always writes the same section
/// path, so a re-created closure must not count as a change (toolbar/rail churn).
struct ListDetailSelectAction: Equatable {
    let section: FestivalSection
    /// The list page whose detail routes this action opens; nil accepts every route
    /// (the shelved dual-source regions).
    let page: OnDemandSplitPolicy.ListPage?
    let action: (AppRoute) -> Void
    let closeAction: (() -> Void)?

    /// Create an action.
    ///
    /// - Parameters:
    ///   - section: Section whose path the action writes.
    ///   - page: List page on top, deciding which routes open in the trailing pane.
    ///   - close: Closes the trailing pane back to its placeholder, or nil where the
    ///     host has no placeholder to return to.
    ///   - action: Writes the route.
    init(
        section: FestivalSection, page: OnDemandSplitPolicy.ListPage? = nil,
        close: (() -> Void)? = nil, action: @escaping (AppRoute) -> Void
    ) {
        self.section = section
        self.page = page
        self.closeAction = close
        self.action = action
    }

    /// Whether a route opens in the trailing pane (else it is pushed full width).
    ///
    /// - Parameter route: A route a row on the list page opens.
    /// - Returns: True for the list page's detail routes.
    func accepts(_ route: AppRoute) -> Bool { page?.accepts(route) ?? true }

    /// Open a route in the trailing pane.
    ///
    /// - Parameter route: The detail route (for example `.rivalDetail`).
    func callAsFunction(_ route: AppRoute) { action(route) }

    /// Close the trailing pane (pattern `split-panes` R6: the open item's row left the
    /// list). Does nothing while no item is open.
    func close() { closeAction?() }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.section == rhs.section && lhs.page == rhs.page }
}

/// What every page of a split's stack needs: its pane width (for its own width class),
/// the open item and the select action (leading pane), its menu-bar role, and the
/// split's shared chrome (one backdrop, one top-scrim height; `SplitPaneChrome`).
struct SplitPaneContext: Equatable {
    /// The pane's width while the split is open, else nil (the window's layout applies).
    var paneWidth: CGFloat?
    /// The pane this stack is.
    var role: SplitPaneRole
    /// The open item (leading pane only).
    var selection: AppRoute?
    /// Opens a row's route in the trailing pane (leading pane only).
    var select: ListDetailSelectAction?
    /// The split's shared top-scrim height (iOS), or nil.
    var topScrim: SplitTopScrim?
    /// The row to refocus after the trailing pane closed (leading pane only).
    var focusReturn: ListDetailFocusReturn?
    /// The list page beside the pane (trailing pane's detail root only; pages pushed
    /// after it get nil through ``pushedPage``).
    var besideList: OnDemandSplitPolicy.ListPage?
    /// Whether the trailing pane covers the list page (a profile is open in it; issue
    /// #352), so its leading edge is the window's rather than the divider's.
    var coversList = false
    /// Whether this is the trailing pane's open item (its root), not a page pushed
    /// after it (``pushedPage``).
    var isOpenItem = true

    /// The context for a page pushed inside this pane: the same pane, but no longer the
    /// item opened beside the list page.
    var pushedPage: SplitPaneContext {
        var context = self
        context.besideList = nil
        context.isOpenItem = false
        return context
    }

    /// Whether a page with this context is a split's sub-page
    /// the trailing pane's open item,
    /// or a page pushed inside the trailing pane while it sits beside the list page.
    var isSubPage: Bool { role == .trailing && (isOpenItem || !coversList) }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.paneWidth == rhs.paneWidth && lhs.role == rhs.role && lhs.selection == rhs.selection
            && lhs.select == rhs.select && lhs.topScrim === rhs.topScrim && lhs.focusReturn == rhs.focusReturn
            && lhs.besideList == rhs.besideList && lhs.coversList == rhs.coversList
            && lhs.isOpenItem == rhs.isOpenItem
    }
}
