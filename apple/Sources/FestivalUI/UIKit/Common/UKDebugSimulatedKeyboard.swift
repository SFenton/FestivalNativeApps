#if os(iOS)
import UIKit

// MARK: - Debug simulated keyboard

/// A debug-only synthetic keyboard top for hosts whose simulator never shows the software
/// keyboard.
///
/// Headless `simctl` hosts carry no Simulator app, so there is no "Connect Hardware
/// Keyboard" menu to turn the software keyboard on and a focused text field never opens
/// one: keyboard-open geometry (the bottom Filter Songs row lifting above the keyboard and
/// a fill spinner centre staying clear of it) cannot be reproduced, captured or tested
/// there. `FST_DEBUG_SIMULATED_KEYBOARD` mirrors the `FST_DEBUG_DUO_WINDOW` device-geometry
/// simulation: set to a fraction of the window height in `0.1...0.95`, keyboard-aware
/// layout behaves as if the keyboard's top edge rested at that fraction of the window.
///
/// The seam changes nothing unless the environment variable is set, so release builds and
/// ordinary runs keep the native `UIKeyboardLayoutGuide` geometry as the only source of
/// truth. It replaces the keyboard's top edge, not its keys: captures on a simulated
/// keyboard show the lifted row and the spinner centre but no keyboard glyph, and scroll
/// viewports keep ending at the window bottom.
enum UKDebugSimulatedKeyboard {
    /// The configured keyboard-top fraction of the window height, or nil when the
    /// environment variable is unset or outside `0.1...0.95`.
    static let heightFraction: Double? = {
        guard let text = ProcessInfo.processInfo.environment["FST_DEBUG_SIMULATED_KEYBOARD"],
              let fraction = Double(text), (0.1...0.95).contains(fraction)
        else { return nil }
        return fraction
    }()

    /// The synthetic keyboard top in window coordinates while simulating, else nil.
    ///
    /// - Parameter window: The window keyboard-aware layout resolves against, or nil
    ///   before the view joins one.
    /// - Returns: The keyboard's top edge in window points, or nil when not simulating.
    static func top(in window: UIWindow?) -> CGFloat? {
        guard let fraction = heightFraction, let window else { return nil }
        return window.bounds.minY + CGFloat(fraction) * window.bounds.height
    }
}
#endif
