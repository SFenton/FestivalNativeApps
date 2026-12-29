#if os(iOS)
import UIKit

// MARK: - Page tools

/// Where a tool renders beside a vertical system bar.
enum UKPageToolRailPlacement: Equatable {
    /// Keep the tool in the native bar or its overflow.
    case systemRail
    /// Put list-local Filter/Sort/View tools in the shell's bottom page-tools row.
    case bottomRail
}

/// One of a page's tools (Sort, Filter, Find Rival, Quick Links …).
///
/// Pages vend their tools; the shell places them: in the navigation bar before the account
/// group, or (iPhone tab bar) as floating glass buttons above the tab bar
/// (`festivalFloatingPageTools`, issue #632).
struct UKPageTool {
    /// Position in the row (``PageToolOrder``); equal orders keep array order.
    var order: Int
    /// The bar button (an action or a menu), already carrying its identifier and labels.
    var item: UIBarButtonItem
    /// A compact choice sheet the iPhone floating tool opens instead of the item's menu
    /// (``PageToolMenu``); bar placements keep the menu.
    var sheet: UKPageToolSheet?
    /// Decorative glyph to show instead of the item's image when the tool floats.
    let floatingGlyph: UIView?
    /// Opt-in placement beside an iPhone Duo vertical bar.
    var verticalBarPlacement: UKPageToolRailPlacement
    /// Whether the Duo bottom row may draw the tool's title beside its glyph.
    var showsTitleInBottomRow: Bool
    /// The page offering the tool, set by the shell: a kept button must adopt a new page's menu.
    var owner: ObjectIdentifier?

    /// Creates a tool.
    ///
    /// - Parameters:
    ///   - order: Position (``PageToolOrder``).
    ///   - item: The bar button.
    ///   - sheet: The floating tool's choice sheet, if it has one.
    ///   - floatingGlyph: A sized, decorative view for the floating button.
    ///   - verticalBarPlacement: Where the tool goes beside a Duo vertical bar.
    ///   - showsTitleInBottomRow: Whether the title may accompany the glyph in the Duo row.
    init(
        order: Int, item: UIBarButtonItem, sheet: UKPageToolSheet? = nil,
        floatingGlyph: UIView? = nil,
        verticalBarPlacement: UKPageToolRailPlacement = .systemRail,
        showsTitleInBottomRow: Bool = false
    ) {
        self.order = order
        self.item = item
        self.sheet = sheet
        self.floatingGlyph = floatingGlyph
        self.verticalBarPlacement = verticalBarPlacement
        self.showsTitleInBottomRow = showsTitleInBottomRow
    }

    /// Returns a copy that opts into the reusable iPhone Duo bottom row.
    ///
    /// - Parameter titled: Whether the row may accompany the glyph with the tool's title.
    /// - Returns: The same tool, placed in the Duo bottom row.
    func duoBottomRow(titled: Bool = true) -> UKPageTool {
        var copy = self
        copy.verticalBarPlacement = .bottomRail
        copy.showsTitleInBottomRow = titled
        return copy
    }
}

/// A page that offers tools. Implement it on a section root or a pushed page; call
/// ``UIKit/UIViewController/ukPageToolsDidChange()`` when ``ukPageTools`` changes.
@MainActor
protocol UKPageToolsProviding: UIViewController {
    /// The page's tools, any order.
    var ukPageTools: [UKPageTool] { get }
    /// The first-content gate for tools, menus and managed overlays.
    var ukChromeRevealGate: UKChromeRevealGate? { get }
    /// Prominent actions before the account group in the header or after Back/Close in the rail.
    var ukPinnedBarItems: [UIBarButtonItem] { get }
    /// Whether the page shows the notifications bell (some pages hide it).
    var ukShowsNotifications: Bool { get }
    /// Whether the page's tools stay in the navigation bar even where tools float above the
    /// tab bar or opt into a Duo bottom rail.
    var ukToolsStayInBar: Bool { get }
}

extension UKPageToolsProviding {
    var ukChromeRevealGate: UKChromeRevealGate? { nil }
    var ukPinnedBarItems: [UIBarButtonItem] { [] }
    var ukShowsNotifications: Bool { true }
    var ukToolsStayInBar: Bool { false }
}

extension UIViewController {
    /// The shell that owns this page, found through the controller hierarchy.
    var ukShell: UKRootViewController? {
        var current: UIViewController? = self
        while let controller = current {
            if let root = controller as? UKRootViewController { return root }
            current = controller.parent ?? controller.presentingViewController
        }
        return nil
    }

    /// Whether this page's tools draw in the floating row rather than the header.
    var ukPageToolsFloat: Bool { ukShell?.pageToolsUseFloatingRow ?? false }

    /// Tells the shell the page's tools changed.
    func ukPageToolsDidChange() { ukShell?.refreshChrome(animation: .accountTransition) }

    /// Tells the shell the page's primary scrolling viewport changed so bottom scroll-edge
    /// fades rebind automatically.
    func ukPageScrollViewDidChange() { ukShell?.refreshFloatingToolsScrollEdge() }

    /// Puts the notifications bell and the profile button on this (pushed) page's
    /// navigation bar, before the page's own tools: the UIKit `pageTrailingItems()`.
    func ukInstallAccountItems() { ukShell?.installAccountChrome(on: self) }
}
#endif
