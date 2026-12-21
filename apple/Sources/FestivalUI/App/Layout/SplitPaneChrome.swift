import CoreGraphics
import Observation
#if os(iOS)
import UIKit
#endif

// MARK: - Shared split chrome

/// What both panes of an on-demand split share so they read as one page
/// (operator 2026-10-05, `.agents/design/apple/split-view.md` "One background"):
///
/// - **One backdrop.** The split container draws the session's backdrop once, behind
///   both panes and the divider band; pages inside the panes draw none and their
///   navigation containers are clear. The leading (parent) page alone registers its
///   artwork with the coordinator, so opening or closing an item never swaps or
///   crossfades the image. HIG Layout: "Extend full-screen backgrounds beneath
///   sidebars, toolbars, and tab bars to window/screen edges."
/// - **One top scrim height.** The trailing pane's top-edge gradient takes the leading
///   page's height (``SplitTopScrim``), and the divider band carries the same gradient,
///   so the darkening is level across the whole width.
/// - **Full-page insets.** UIKit reports a zero minimum layout margin at a mid-window
///   edge, so the trailing pane's large title sat flush against the divider: each pane's
///   bar gets a window edge's margins (``SplitPaneBarMargins``, iOS). UIKit also gives
///   every stack the iPhone Duo vertical bar's safe area, which left 84 pt of dead space
///   beside the hinge in the leading pane: each pane ignores the safe area at the edge
///   facing the divider (``edgesFacingDivider(role:isOpen:)``). HIG Layout: "Respect
///   system safe areas, margins, and guides".
enum SplitPaneChrome {
    /// Whether the split can draw one backdrop behind clear navigation containers
    /// (iOS: `containerBackground(_:for: .navigation)`, iOS 18; a macOS stack draws no
    /// fill). Earlier iOS keeps each page's own backdrop copy.
    static var sharesBackdrop: Bool {
        #if os(iOS)
        if #available(iOS 18.0, *) { true } else { false }
        #else
        true
        #endif
    }

    /// Whether a page registers its background with the coordinator: every page except
    /// those in the trailing pane, whose parent page decides the shared backdrop.
    ///
    /// - Parameter pane: The page's split pane, or nil outside a split.
    /// - Returns: False in the trailing pane.
    static func registersBackground(pane: SplitPaneRole?) -> Bool { pane != .trailing }

    /// Whether a page draws its own backdrop copy.
    ///
    /// - Parameter sharedBySplit: Whether a split container draws the backdrop behind it.
    /// - Returns: False inside a split that shares one backdrop.
    static func drawsOwnBackdrop(sharedBySplit: Bool) -> Bool { !sharedBySplit }

    /// The trailing pane's top scrim height: the leading page's, so both halves darken
    /// to the same depth even where the trailing bar moved into the iPhone Duo vertical
    /// bar (a shorter top inset).
    ///
    /// - Parameters:
    ///   - pane: The page's split pane, or nil outside a split.
    ///   - own: The height from the page's own top inset.
    ///   - leading: The leading page's height, once measured.
    /// - Returns: The height to draw.
    static func topScrimHeight(pane: SplitPaneRole?, own: CGFloat, leading: CGFloat?) -> CGFloat {
        pane == .trailing ? (leading ?? own) : own
    }

    /// The horizontal edges of a pane that face the divider while the split is open:
    /// its safe area there is ignored, because any inset at a mid-window edge belongs to
    /// the window's far edge (the iPhone Duo vertical bar, applied by UIKit to every
    /// stack in the window). The pane's own page margins then apply from the band, as a
    /// full page's apply from a window edge.
    ///
    /// A trailing pane widened over the list page (a profile, issue #352) has no
    /// divider: its leading edge is the window's, whose safe area applies.
    ///
    /// - Parameters:
    ///   - role: The pane, or nil outside a split.
    ///   - isOpen: Whether the panes sit side by side: for the leading pane, the
    ///     trailing pane is open (the leading pane is half width); for the trailing pane,
    ///     it does not cover the list page.
    /// - Returns: The edge set to ignore.
    static func edgesFacingDivider(role: SplitPaneRole?, isOpen: Bool) -> FestivalEdgeSet {
        switch role {
        case .leading: isOpen ? .trailing : []
        case .trailing: isOpen ? .leading : []
        case nil: []
        }
    }

    /// Horizontal bar margins for a pane: at least a window edge's standard margin on
    /// both edges, as a full page gets, never less than the margins it already has.
    /// UIKit reports a zero system minimum at an edge inside the window (the trailing
    /// pane's leading edge), which put its large title flush against the divider.
    ///
    /// - Parameters:
    ///   - current: The bar's own leading/trailing margins.
    ///   - windowEdge: The window root's system minimum margin (20 pt on iPad).
    /// - Returns: The leading and trailing margins to set.
    static func barMargins(
        current: (leading: CGFloat, trailing: CGFloat), windowEdge: CGFloat
    ) -> (leading: CGFloat, trailing: CGFloat) {
        (max(current.leading, windowEdge), max(current.trailing, windowEdge))
    }
}

// MARK: - Top scrim

/// The leading page's top-edge scrim height, shared with the trailing pane and the
/// divider band so the split darkens evenly.
@MainActor
@Observable
final class SplitTopScrim {
    /// The leading page's scrim height, once measured.
    var height: CGFloat?
}
