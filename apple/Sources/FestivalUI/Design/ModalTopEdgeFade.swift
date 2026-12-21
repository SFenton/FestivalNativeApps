import FestivalCore
import CoreGraphics

// MARK: - Modal top-edge fade

/// Geometry of the fade that hides modal content before it reaches the header (issue #94).
///
/// A modal's header (inline title, Close and any toolbar items) is its navigation bar. Like
/// the web modal's scroll mask (`FortniteFestivalWeb/src/hooks/ui/useScrollMask.ts` with
/// `selfScroll`, from `components/modals/Modal.tsx`), content is never drawn under the
/// header: it is fully transparent up to the header's bottom edge and, once scrolled, fades
/// back in over ``rampHeight`` points below it. At rest (scrolled to the top) nothing below
/// the header is dimmed; the fade grows with the first ``rampHeight`` points of scrolling
/// instead of the web's on/off switch.
enum ModalTopEdgeFade {
    /// Height of the fade below the header: ``ScrollEdgeFade/topDistance``, the web
    /// mask's `DEFAULT_SIZE` (40 px).
    static let rampHeight = CGFloat(ScrollEdgeFade.topDistance)

    /// Header height from the content's two readings.
    ///
    /// A full-bleed `List` (Notifications) reaches under the bar, so the header is its top
    /// safe-area inset and the container offset is 0. Content that sits below the bar while
    /// its scroll view draws upward (Paths) is offset from the container's top by the
    /// header, yet still reports the same inset (measured on iOS 26.5), so the two must not
    /// be added: the larger one is the header in both layouts.
    ///
    /// - Parameters:
    ///   - safeAreaInset: The content's top safe-area inset.
    ///   - containerOffset: How far the content's top sits below the modal container's top.
    /// - Returns: The header height; 0 for negative or non-finite readings.
    static func headerHeight(safeAreaInset: CGFloat, containerOffset: CGFloat) -> CGFloat {
        let readings = [safeAreaInset, containerOffset].filter(\.isFinite)
        return max(0, readings.max() ?? 0)
    }

    /// How far the fade below the header has grown.
    ///
    /// - Parameters:
    ///   - scrollOffset: Distance scrolled from the content's resting top (content offset
    ///     plus top inset); negative while pulled down past the top.
    ///   - rampHeight: The ramp's height; 0 (content that fades itself, issue #301) is a
    ///     hard edge as soon as the content scrolls.
    /// - Returns: 0 at rest or when pulled down (no fade), rising linearly to 1 (full fade)
    ///   after `rampHeight` points; 0 for a non-finite reading.
    static func progress(scrollOffset: CGFloat, rampHeight: CGFloat = ModalTopEdgeFade.rampHeight) -> CGFloat {
        guard scrollOffset.isFinite else { return 0 }
        guard rampHeight > 0 else { return scrollOffset > 0 ? 1 : 0 }
        return min(max(scrollOffset / rampHeight, 0), 1)
    }

    /// Mask opacity at the header's bottom edge, where the fade below the header starts.
    ///
    /// The mask is always clear above this edge, so content never shows under the header;
    /// below it the mask ramps to opaque over ``rampHeight``.
    ///
    /// - Parameter progress: The fade's growth from ``progress(scrollOffset:)``.
    /// - Returns: 1 at rest (content right below the header fully drawn), 0 once scrolled
    ///   (content fully transparent at the header edge).
    static func edgeOpacity(progress: CGFloat) -> CGFloat {
        guard progress.isFinite else { return 1 }
        return 1 - min(max(progress, 0), 1)
    }
}
