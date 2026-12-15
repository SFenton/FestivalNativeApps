#if os(iOS)
import UIKit

// MARK: - Pager scroll view

/// Native horizontal first-run pager with finger-following paging, momentum and
/// rubber-banding, while yielding to demo-owned pans and switch or slider drags.
///
/// The scroll view owns no presentation state. The containing carousel supplies
/// gesture claims, its committed offset and the VoiceOver action through closures.
@MainActor
final class UKFirstRunPagerScrollView: UKScrollView {
    /// Whether the active slide's interactive demo owns a horizontal pan in pager space.
    var claimsPan: (CGPoint) -> Bool = { _ in false }
    /// The resting offset for the committed page, or `nil` before layout.
    var restingOffset: () -> CGPoint? = { nil }
    /// Performs VoiceOver paging, returning `false` at a boundary.
    var onAccessibilityScroll: (UIAccessibilityScrollDirection) -> Bool = { _ in false }
    /// The target of an in-flight programmatic scroll; `nil` for user-owned motion.
    var programmaticTarget: CGPoint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isPagingEnabled = true
        isDirectionalLockEnabled = true
        alwaysBounceVertical = false
        contentInsetAdjustmentBehavior = .never
        scrollsToTop = false
        delaysContentTouches = false
        canCancelContentTouches = true
        isScrollEnabled = false
        accessibilityIdentifier = "fst.first-run.pager"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Whether a system or programmatic horizontal offset animation is in flight.
    var isAnimatingOffset: Bool {
        if programmaticTarget != nil { return true }
        if #available(iOS 17.4, *) { return isScrollAnimating }
        return false
    }

    // MARK: Gesture arbitration

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGestureRecognizer {
            let velocity = panGestureRecognizer.velocity(in: self)
            if abs(velocity.y) > abs(velocity.x) { return false }
            if claimsPan(panGestureRecognizer.location(in: self)) { return false }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// Allows controls to yield to page swipes except for a switch or slider thumb drag,
    /// including those hit-tested on an internal descendant.
    override func touchesShouldCancel(in view: UIView) -> Bool {
        !sequence(first: view, next: \.superview).contains {
            $0 is UISwitch || $0 is UISlider
        }
    }

    // MARK: Layout

    /// Re-pins a settled offset after geometry changes while the user or an animation
    /// does not own the scroll position.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard !isTracking, !isDragging, !isDecelerating, !isAnimatingOffset,
              let rest = restingOffset(), contentOffset != rest else { return }
        contentOffset = rest
    }

    // MARK: Accessibility

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        onAccessibilityScroll(direction)
    }
}
#endif
