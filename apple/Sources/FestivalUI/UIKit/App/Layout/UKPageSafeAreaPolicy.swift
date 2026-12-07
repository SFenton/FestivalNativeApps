#if os(iOS)
import UIKit

/// Horizontal safe-area correction a section-stack pane applies to each of its pages.
struct UKPageSafeAreaPolicy: Sendable {
    /// Computes the page's additional insets at a pane divider.
    ///
    /// - Parameters:
    ///   - isSideBySide: Both panes are visible.
    ///   - dividerAtRight: This pane's divider edge is its right edge.
    ///   - windowInsets: Window and rail insets.
    ///   - observed: The laid-out top page's safe area.
    ///   - current: The top page's current additional insets.
    ///   - pane: The pane navigation view's safe area.
    /// - Returns: The left and right additional insets for every page in the pane.
    static func correction(
        isSideBySide: Bool, dividerAtRight: Bool, windowInsets: UIEdgeInsets,
        observed: UIEdgeInsets, current: UIEdgeInsets, pane: UIEdgeInsets
    ) -> (left: CGFloat, right: CGFloat) {
        guard isSideBySide else { return (0, 0) }
        return (
            left: dividerAtRight ? 0
                : -min(windowInsets.left, max(0, observed.left - current.left - pane.left)),
            right: dividerAtRight
                ? -min(windowInsets.right, max(0, observed.right - current.right - pane.right))
                : 0
        )
    }
}
#endif
