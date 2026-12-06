#if os(iOS)
import UIKit

// MARK: - Overflow-only scrolling

/// The shared rule for vertical UIKit scroll views that do not need to move on a fitting page.
@MainActor
enum UKScrollOverflow {
    /// Whether a scroll view must bounce even when its content fits.
    ///
    /// - Parameters:
    ///   - hasRefreshControl: A `UIRefreshControl` is installed.
    ///   - keepsPullGesture: Another pull gesture, such as `UKPullDownToDismiss`, is owned by the view.
    /// - Returns: `true` only when a pull gesture must start on fitting content.
    static func forcesBounce(hasRefreshControl: Bool, keepsPullGesture: Bool) -> Bool {
        hasRefreshControl || keepsPullGesture
    }
}

extension UIScrollView {
    /// Uses vertical drag and bounce only when content overflows the adjusted frame.
    ///
    /// UIKit re-evaluates overflow when `contentSize`, bounds, adjusted insets, Dynamic
    /// Type or the device pose changes; this helper does not add a per-layout observer.
    /// Re-call it after installing or removing a refresh control.
    ///
    /// - Parameter keepsPullGesture: The view owns a pull gesture that must start from fitting content.
    func ukScrollsOnlyWhenOverflowing(keepsPullGesture: Bool = false) {
        bounces = true
        alwaysBounceVertical = UKScrollOverflow.forcesBounce(
            hasRefreshControl: refreshControl != nil,
            keepsPullGesture: keepsPullGesture
        )
    }
}
#endif
