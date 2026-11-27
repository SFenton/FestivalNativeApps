import Foundation

// MARK: - Debug animation override

/// Launch-time switches that make UI automation deterministic.
enum DebugAnimationOverride {
    /// True when `FST_DEBUG_STILL_BACKGROUND=1` (Debug only).
    ///
    /// XCUITest waits for the app to go idle before every action; the
    /// continuously animating album carousel never idles, so each step would
    /// hit XCTest's idle timeout. `tools/ios_sim.py drive` sets this by default
    /// (`--animate` opts out). Release builds always return false.
    static let stillBackground: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["FST_DEBUG_STILL_BACKGROUND"] == "1"
        #else
        false
        #endif
    }()

    /// True when `FST_DEBUG_KEEP_FADES=1` (Debug only): keep the finite load-in fades
    /// on while the background is still, so a `drive --record` can show which content
    /// fades (issue #30) without `--animate`'s never-idle carousel. Release: false.
    static let keepFades: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["FST_DEBUG_KEEP_FADES"] == "1"
        #else
        false
        #endif
    }()

    /// True when `FST_DEBUG_NO_BACKDROP=1` (Debug only): pages draw the plain brand
    /// surface instead of mirroring the shared backdrop, to bisect frame-pacing costs.
    static let noBackdrop: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["FST_DEBUG_NO_BACKDROP"] == "1"
        #else
        false
        #endif
    }()

    /// True when `FST_DEBUG_CARD_BLUR=1` (Debug only): temporarily restores the
    /// pre-comparison backdrop blur for one-binary device tracing. The shipping card is
    /// tint + rim only. Remove this switch after the device comparison. Release: false.
    static let cardBlur: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["FST_DEBUG_CARD_BLUR"] == "1"
        #else
        false
        #endif
    }()

    /// True when `FST_DEBUG_FLAT_BACKDROP=1` (Debug only): the backdrop is a flat
    /// mid-gray field, dimmed like artwork, so window captures can compare the darkening
    /// layered over it (scrims, materials) region by region, e.g. both panes of a split.
    static let flatBackdrop: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["FST_DEBUG_FLAT_BACKDROP"] == "1"
        #else
        false
        #endif
    }()

    /// True when `FST_DEBUG_LEGACY_SCROLL_GEOMETRY=1` (Debug only): every scroll-edge fade
    /// (sheet header, pinned section titles, bottom chrome) and the Songs large-title rest
    /// watch (``LargeTitleRestWatch``, #560) read their scroll position the iOS 17 /
    /// macOS 14 way (``PlatformScrollObserver``), so a newer simulator can show that path
    /// (#308).
    static let legacyScrollGeometry: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.environment["FST_DEBUG_LEGACY_SCROLL_GEOMETRY"] == "1"
        #else
        false
        #endif
    }()
}
