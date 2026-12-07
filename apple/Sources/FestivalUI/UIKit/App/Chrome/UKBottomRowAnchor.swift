#if os(iOS)
import UIKit

/// Aligns page-owned bottom chrome with the iPhone Duo rail's Search button.
@MainActor
final class UKBottomRowAnchor {
    private let bottom: NSLayoutConstraint
    private let slotBottomPadding: CGFloat

    /// The current downward correction from the page safe-area bottom.
    private(set) var offset: CGFloat = 0

    /// Creates an anchor for one bottom chrome constraint.
    ///
    /// - Parameters:
    ///   - bottom: The chrome-to-safe-area bottom constraint.
    ///   - slotBottomPadding: Padding beneath the control inside the chrome slot.
    init(bottom: NSLayoutConstraint, slotBottomPadding: CGFloat) {
        self.bottom = bottom
        self.slotBottomPadding = slotBottomPadding
    }

    /// Updates the constraint without feeding chrome height into the placement policy.
    ///
    /// - Parameters:
    ///   - view: The page view supplying the safe-area frame.
    ///   - chrome: The window's section chrome.
    ///   - controlHeight: The pager control height.
    /// - Returns: Whether the bottom constant changed.
    @discardableResult
    func update(
        in view: UIView,
        chrome: DeviceLayout.SectionChrome,
        controlHeight: CGFloat
    ) -> Bool {
        guard let window = view.window else { return false }
        let safeBottom = view.convert(
            view.safeAreaLayoutGuide.layoutFrame,
            to: window
        ).maxY
        let resolved = BottomSearchFieldPlacement.railAlignedChromeOffset(
            chrome: chrome,
            safeBottom: safeBottom,
            windowBottom: window.bounds.maxY,
            controlHeight: controlHeight,
            slotBottomPadding: slotBottomPadding
        ) ?? 0
        return setOffset(resolved.rounded())
    }

    /// Restores the chrome to the safe-area bottom.
    ///
    /// - Returns: Whether the bottom constant changed.
    @discardableResult
    func reset() -> Bool {
        setOffset(0)
    }

    private func setOffset(_ value: CGFloat) -> Bool {
        guard abs(offset - value) > 0.5 else { return false }
        offset = value
        bottom.constant = value
        return true
    }
}
#endif
