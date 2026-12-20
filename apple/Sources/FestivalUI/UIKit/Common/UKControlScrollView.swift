#if os(iOS)
import UIKit

/// A scroll view whose drags always scroll, even one that starts on a `UIControl` row or
/// button and is held past the content-touch delay. UIKit's default refuses to cancel a
/// control's touches, so such a drag would not scroll; SwiftUI's scroll views scroll from
/// any button, and a held-then-dragged finger (assistive touch, XCUITest's slow drags) must
/// too. Use it for any page whose rows are `UIControl`s.
///
/// When its width changes (a split opening or closing beside it reflows the page), it keeps
/// the control whose detail is open in the split on screen (``UKSplitSelection``), as a
/// list keeps its selected row: at AX5 the narrower reflow otherwise pushed Song Detail's
/// selected band link thousands of points below the viewport (#710).
final class UKControlScrollView: UKScrollView {
    private var laidOutWidth: CGFloat = 0
    private var revealUntil: Date?

    override func touchesShouldCancel(in view: UIView) -> Bool {
        var current: UIView? = view
        while let view = current {
            if view is UISlider { return false }
            current = view.superview
        }
        return true
    }

    /// Keeps the selected split control on screen through the layouts of the next second
    /// (the split's slide and the page's reflow), until the person drags.
    func keepSelectionVisible() {
        revealUntil = Date.now.addingTimeInterval(1)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        if laidOutWidth > 0, abs(width - laidOutWidth) > 0.5 { revealUntil = Date.now.addingTimeInterval(1) }
        laidOutWidth = width
        guard let until = revealUntil else { return }
        guard !isTracking, !isDragging, Date.now < until else {
            revealUntil = nil
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.revealUntil != nil else { return }
            UKSplitSelection.revealSelected(in: self)
        }
    }
}
#endif
