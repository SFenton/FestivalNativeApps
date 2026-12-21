import CoreGraphics
import FestivalCore
import FestivalDesign
#if os(iOS)
import UIKit
#endif

// MARK: - Top edge legibility

/// Shared top gradient bounds, including the Duo's leading or trailing bar.
enum TopEdgeScrim {
    static let maxHeight: CGFloat = 150
    static let extendedEdges: FestivalEdgeSet = [.top, .horizontal]

    /// - Parameter topInset: Measured top inset, or nil before the first layout.
    /// - Returns: A gradient ending no lower than the Quick Links landing line.
    static func height(topInset: CGFloat?) -> CGFloat {
        guard let topInset, topInset.isFinite, topInset > 0 else { return maxHeight }
        return min(maxHeight, topInset + CGFloat(QuickLinks.defaultActivationOffset))
    }
}

/// The system top scroll-edge style a page asks for (`.agents/patterns/scroll-edge.md`
/// R6, R7).
enum PageTopScrollEdge: Equatable {
    /// The soft variable blur (R6's approved variant).
    case soft
    /// The hard style: an opaque edge, so nothing reads through behind the bar.
    case hard

    /// The style for the merged accessibility settings.
    ///
    /// System Reduce Transparency and Increase Contrast already make the system edge
    /// opaque, but the app's own Less Transparency and Increase Contrast do not reach
    /// the system, so with only those on a soft edge still showed rows behind the
    /// title (#393). HIG Scroll views: a hard style is an "opaque blur, defined edge".
    ///
    /// - Parameter hardEdge: `ScrollEdgeHardEdge`'s decision.
    /// - Returns: ``hard`` when the page's edge must not show content, else ``soft``.
    static func resolve(hardEdge: Bool) -> PageTopScrollEdge {
        hardEdge ? .hard : .soft
    }
}

/// The first resolved page style, retained for pure policy tests.
struct PageTopScrollEdgeKey {
    static let defaultValue: PageTopScrollEdge? = nil

    static func reduce(value: inout PageTopScrollEdge?, nextValue: () -> PageTopScrollEdge?) {
        value = value ?? nextValue()
    }
}

// MARK: - Inline title size

/// Navigation bar title styling applied once at launch.
enum NavigationTitleStyle {
    /// Make the collapsed inline title 20 pt semibold (Dynamic Type scaled) so it holds
    /// its own beside the glass toolbar buttons (operator, 2026-09-28).
    @MainActor static func apply() {
        #if os(iOS)
        let font = UIFontMetrics(forTextStyle: .title3)
            .scaledFont(for: .systemFont(ofSize: 20, weight: .semibold))
        UINavigationBar.appearance().titleTextAttributes = [.font: font]
        #endif
    }
}
