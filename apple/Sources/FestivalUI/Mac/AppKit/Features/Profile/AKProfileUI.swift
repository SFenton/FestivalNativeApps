#if os(macOS)
import AppKit

// MARK: - Profile accessibility

extension AKProfileUI {
    /// Keeps the native preview or table row as the sole stop for members and shared songs.
    /// - Parameter view: Visual contents of the band row, excluding its action.
    static func hideBandContents(_ view: NSView) {
        view.setAccessibilityElement(false)
        view.setAccessibilityChildren([])
        view.setAccessibilityChildrenInNavigationOrder([])
        if let field = view as? NSTextField { field.cell?.setAccessibilityElement(false) }
        view.subviews.forEach(hideBandContents)
    }
}
#endif
