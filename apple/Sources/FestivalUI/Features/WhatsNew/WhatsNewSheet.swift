import FestivalCore

// MARK: - Sheet

/// The native "What's New" changelog, ported from the web's `ChangelogModal`
/// (`components/modals/ChangelogModal.tsx`): a titled, scrolling list of sections with bullet
/// items and a full-width Dismiss button.
///
/// Presentation (operator, 2026-09-28): the launch presentation is a full-height cover on
/// iPhone (`whatsNewPresentation(isPresented:)`), so no rounded sheet corner exposes the page
/// behind it, and the background is opaque. Dismiss sits in an opaque bottom bar
/// (`safeAreaInset(.bottom)` over `cardBackground` with a hairline), so the list scrolls
/// **above** it and never shows beneath it. Close is the shared ``FestivalModal``'s system Close, top-right (issue #23).
/// A full-screen cover has no system swipe-to-dismiss, so pulling the list down past its top
/// and letting go dismisses it too (operator batch 6, item 6.14; iOS 18+).
enum WhatsNewSheet {
    /// Whether the bottom Dismiss bar shows (`/duo` M1).
    ///
    /// - Parameter layout: Current `\.deviceLayout`.
    /// - Returns: False while the section chrome is the iPhone Duo vertical bar.
    static func showsDismissBar(_ layout: DeviceLayout) -> Bool {
        !layout.sectionChrome.isVerticalBar
    }

    /// Sheet title, e.g. "What's New · 1.0".
    ///
    /// - Parameter version: App version; omitted when empty.
    /// - Returns: Title text.
    static func title(version: String) -> String {
        version.isEmpty ? "What's New" : "What's New · \(version)"
    }
}

/// Which presentation What's New uses on iOS.
enum WhatsNewPresentationStyle {
    /// Whether to use a centered sheet: the iPhone Duo inner display (a hinged pose at
    /// regular width). iPhone, the folded Duo and iPad keep the full-screen cover.
    ///
    /// - Parameter layout: The window's published layout.
    /// - Returns: True on the Duo inner display.
    nonisolated static func usesSheet(_ layout: DeviceLayout) -> Bool {
        layout.pose != .standard && layout.windowWidthClass == .regular
    }
}
