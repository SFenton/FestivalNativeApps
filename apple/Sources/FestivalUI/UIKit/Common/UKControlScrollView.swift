#if os(iOS)
import UIKit

/// A scroll view whose drags always scroll, even one that starts on a `UIControl` row or
/// button and is held past the content-touch delay. UIKit's default refuses to cancel a
/// control's touches, so such a drag would not scroll; SwiftUI's scroll views scroll from
/// any button, and a held-then-dragged finger (assistive touch, XCUITest's slow drags) must
/// too. Use it for any page whose rows are `UIControl`s.
///
/// It also owns the reader's place while a split opens and closes beside it (owner,
/// 2026-12-28):
/// - Opening, or reflowing while open, keeps the control whose detail is open on screen
///   (``UKSplitSelection``): at AX5 the narrower page otherwise pushed Song Detail's selected
///   band link thousands of points below the viewport (#710).
/// - Closing keeps what the person is reading if they moved the page after it settled beside
///   the pane. Otherwise the page returns to where it was before the pane opened.
final class UKControlScrollView: UKScrollView {
    /// The page before the pane opened, and whether the person has moved it since.
    private struct PlaceBeforeSplit {
        let width: CGFloat
        let offset: CGFloat
        let wasAtTop: Bool
        /// The offset the page settled at beside the pane.
        var settledOffset: CGFloat?
        var moved = false
    }

    /// What a closing split restores.
    private enum ClosingPlace {
        case top
        case offset(CGFloat, width: CGFloat)
        case content(WeakView, viewportY: CGFloat)
    }

    private final class WeakView {
        weak var value: UIView?
        init(_ value: UIView) { self.value = value }
    }

    private var laidOutWidth: CGFloat = 0
    private var holdUntil: Date?
    private var placeBeforeSplit: PlaceBeforeSplit?
    private var closingPlace: ClosingPlace?

    private var topOffset: CGFloat { -adjustedContentInset.top }
    private var isAtTop: Bool { contentOffset.y <= topOffset + 1.5 }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        var current: UIView? = view
        while let view = current {
            if view is UISlider { return false }
            current = view.superview
        }
        return true
    }

    // MARK: - Split place

    /// Keeps the selected split control on screen through the layouts of the next second
    /// (the split's slide and the page's reflow), until the person drags.
    func keepSelectionVisible() {
        hold()
        setNeedsLayout()
    }

    /// Remembers the reader's place. Call before the pane changes this page's geometry.
    func splitWillOpen() {
        closingPlace = nil
        placeBeforeSplit = PlaceBeforeSplit(
            width: bounds.width, offset: contentOffset.y, wasAtTop: isAtTop
        )
    }

    /// Chooses the place to keep. Call before the closing pane changes this page's geometry.
    func splitWillClose() {
        noteMovement()
        let before = placeBeforeSplit
        placeBeforeSplit = nil
        if let before, !before.moved {
            closingPlace = before.wasAtTop ? .top : .offset(before.offset, width: before.width)
        } else if isAtTop {
            closingPlace = .top
        } else {
            closingPlace = readingPlace()
        }
        hold()
    }

    /// Applies the held place to the current layout: the closing split's, or the selected
    /// control's while a pane is open.
    func applySplitPlace() {
        guard let closingPlace else {
            UKSplitSelection.revealSelected(in: self)
            placeBeforeSplit?.settledOffset = contentOffset.y
            return
        }
        switch closingPlace {
        case .top:
            move(to: topOffset)
        case let .offset(offset, width):
            // Another window width laid the page out differently, so its offset means nothing.
            if abs(bounds.width - width) <= 0.5 { move(to: offset) }
            else { UKSplitSelection.revealSelected(in: self) }
        case let .content(view, viewportY):
            guard let view = view.value, view.isDescendant(of: self) else { return }
            move(to: view.convert(view.bounds, to: self).minY - viewportY)
        }
    }

    private func hold() { holdUntil = Date.now.addingTimeInterval(1) }

    private func move(to offset: CGFloat) {
        let bottom = max(topOffset, contentSize.height + adjustedContentInset.bottom - bounds.height)
        let target = min(max(offset, topOffset), bottom)
        guard abs(target - contentOffset.y) > 0.5 else { return }
        setContentOffset(CGPoint(x: contentOffset.x, y: target), animated: false)
    }

    /// Notices any move beside the open pane: a drag, a Quick Link, VoiceOver or a status-bar tap.
    private func noteMovement() {
        guard let settled = placeBeforeSplit?.settledOffset else { return }
        if abs(contentOffset.y - settled) > 1.5 { placeBeforeSplit?.moved = true }
    }

    /// The first element that starts inside the visible page. Whole sections are too coarse: a
    /// card grid changes its column count, and with it every card's distance from its top.
    private func readingPlace() -> ClosingPlace? {
        let visible = bounds.inset(by: adjustedContentInset)
        var best: (view: UIView, y: CGFloat)?
        func search(_ parent: UIView) {
            for view in parent.subviews where !view.isHidden && view.alpha > 0.01 {
                let frame = view.convert(view.bounds, to: self)
                guard frame.intersects(visible) else { continue }
                if view.isAccessibilityElement || view is UIControl {
                    if frame.minY >= visible.minY, frame.minY < best?.y ?? visible.maxY {
                        best = (view, frame.minY)
                    }
                } else {
                    search(view)
                }
            }
        }
        search(self)
        return best.map { .content(WeakView($0.view), viewportY: $0.y - contentOffset.y) }
    }

    // MARK: - Layout

    override func layoutSubviews() {
        let width = bounds.width
        let reflows = laidOutWidth > 0 && abs(width - laidOutWidth) > 0.5
        let holds = holdUntil.map { Date.now < $0 } ?? false
        if !holds {
            closingPlace = nil
            if !reflows { noteMovement() }
        }
        super.layoutSubviews()
        if reflows { hold() }
        laidOutWidth = width
        guard let until = holdUntil else { return }
        guard !isTracking, !isDragging, Date.now < until else {
            holdUntil = nil
            closingPlace = nil
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.holdUntil != nil else { return }
            self.applySplitPlace()
        }
    }
}
#endif
