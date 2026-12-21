import CoreGraphics
import Foundation

// MARK: - Visible loading region

/// Resolves a page or result spinner's usable viewport without subtracting chrome twice.
/// `usable` and `fold` use window coordinates; the result uses the viewport's local
/// coordinate space.
enum LoadingRegionPolicy {
    /// - Parameters:
    ///   - viewport: The actual viewport supplied by the parent.
    ///   - usable: A safe-area or chrome-clipped rectangle in window coordinates. Nil
    ///     means the parent already supplied the usable viewport.
    ///   - fold: The active separating fold in window coordinates, if one crosses the
    ///     viewport.
    /// - Returns: The fold-safe region, in viewport coordinates.
    static func region(viewport: CGRect, usable: CGRect? = nil, fold: CGRect?) -> CGRect {
        let candidate = viewport.intersection(usable ?? viewport)
        let visible = candidate.isNull || candidate.isEmpty ? viewport : candidate
        let foldSafe = FoldAvoidingPlacement.region(container: visible, fold: fold)
        return foldSafe.offsetBy(
            dx: visible.minX - viewport.minX,
            dy: visible.minY - viewport.minY
        )
    }
}

// MARK: - FestivalLoadingView

/// The app's one loading spinner (operator, 2026-09-28: "Any loading spinner should be
/// white, with no subtitle"). An indeterminate `ProgressView` drawn by
/// ``FestivalArcProgressStyle`` as a white arc spinning on a faint track (#635: the web
/// `ArcSpinner`, Android `FestivalLoading` and the Windows `ProgressRing` style), with no
/// visible title or subtitle text — only an accessibility label so VoiceOver still
/// announces what is loading.
///
/// Use this in place of every `ProgressView("…")`/`ProgressView()` across `Features/**`
/// (see `.agents/design/apple/liquid-glass.md` — spinners are content, not glass, so they
/// need no container of their own). Page/result regions opt into ``Placement/fill``
/// (web `SpinnerSize.LG`); rows, cards and footers keep the default intrinsic
/// ``Placement/inline`` sizing, chosen with `controlSize` (``FestivalArcMetrics``). A
/// status row whose text says what is in progress passes `status`, the one case with
/// visible text (Android's feedback status row).
///
/// The label goes on the progress view itself, so assistive technology meets one
/// element with the busy-indicator role and this name (#431). Wrapping it with
/// `accessibilityElement(children: .ignore)` left a role-less named element (`AXUnknown`
/// on the Mac) with no busy indicator reachable beneath it.
enum FestivalLoadingView {
    /// Whether the indicator occupies a bounded result region or stays intrinsic.
    enum Placement: Sendable {
        /// Keep the arc's intrinsic size for a row, card or footer.
        case inline
        /// Fill the parent's visible region and centre outside an active fold.
        case fill
    }

}

// MARK: - Arc metrics

/// Web `@festival/theme` `Spinner` tokens: the arc's diameter and stroke per size, its
/// track opacity and one rotation's duration.
enum FestivalArcMetrics {
    /// Diameter and stroke width, in points.
    struct Size: Equatable, Sendable {
        let diameter: CGFloat
        let lineWidth: CGFloat
    }

    /// Web `SpinnerSize.SM`: status rows, artwork tiles and other small rows.
    static let small = Size(diameter: 24, lineWidth: 3)
    /// Navigation subtitle status: one line-height-scaled inline arc.
    static let inlineSubtitle = Size(diameter: 13, lineWidth: 1.75)
    /// Web `SpinnerSize.MD`: cards, rows and footers (Android's default).
    static let medium = Size(diameter: 36, lineWidth: 3)
    /// Web `SpinnerSize.LG`: page and result gates (web `LoadGate`, `Page`).
    static let large = Size(diameter: 48, lineWidth: 4)
    /// Web `Spinner.duration`: one full turn, in seconds.
    static let period: TimeInterval = 0.8
    /// The arc's sweep, a quarter turn like the web's coloured top border.
    static let sweep: Double = 0.25

    /// The track opacity from a plain accessibility flag.
    ///
    /// - Parameter increasedContrast: System Increase Contrast is on.
    /// - Returns: The track ring's white opacity.
    static func trackOpacity(increasedContrast: Bool) -> Double {
        increasedContrast ? 0.25 : 0.10
    }

    /// The arc's rotation at `time`, synced to the wall clock so every spinner on screen
    /// turns in phase (the web's negative `animationDelay`).
    ///
    /// - Parameter time: Seconds since the reference date.
    /// - Returns: Degrees in `0..<360`, clockwise.
    static func angle(at time: TimeInterval) -> Double {
        let phase = time.truncatingRemainder(dividingBy: period) / period
        return (phase < 0 ? phase + 1 : phase) * 360
    }

    /// Whether the arc turns. It keeps turning under Reduce Motion, like the system
    /// indicator (#635), and holds still only under the Debug UI-test still override:
    /// a per-frame timeline keeps the app from idling, and an XCUITest query that starts
    /// during a slow load on a cold simulator then stalls ("Timed out while evaluating UI
    /// query", #690).
    ///
    /// - Parameter still: `DebugAnimationOverride.stillBackground`.
    /// - Returns: False only when the still override is on.
    static func turns(still: Bool) -> Bool {
        !still
    }
}
