import Foundation
import CoreGraphics
import FestivalCore
import FestivalDesign

// MARK: - Shop status tone

/// Item Shop status of one song, for the Song Detail shop action's breathing fill
/// (web `anim.shopBreathe` / `shopBreatheGold` / `shopBreatheRed`,
/// `FortniteFestivalWeb/src/styles/animations.module.css:104-132,197-208`).
enum ShopStatusTone: Equatable, Sendable {
    /// In the shop (green).
    case inShop
    /// New in the shop (gold).
    case new
    /// Leaving the shop tomorrow (red).
    case leaving

    /// The web's resting fill, `rgb(18 24 38 / 96%)`.
    static let base = BrandColor(red: 18 / 255, green: 24 / 255, blue: 38 / 255, alpha: 0.96)
    /// One full breathe cycle (web: `3s ease-in-out infinite`).
    static let period: Double = 3
    /// Highest opacity of the status colour over the base (no bloom on EDR displays).
    static let peakOpacity: Double = 0.8

    /// Resolve the tone the web would pulse with (`useShopState.isShopHighlighted`).
    ///
    /// - Parameters:
    ///   - offer: Validated current Shop row for this song, if any.
    ///   - hidden: Hide Item Shop setting.
    ///   - highlightingDisabled: Disable Shop highlighting setting.
    /// - Returns: Leaving, then New, then In Shop; nil when not in the shop or when
    ///   highlighting is hidden/disabled (the action then stays a plain button).
    static func tone(
        for offer: ShopSong?, hidden: Bool, highlightingDisabled: Bool
    ) -> ShopStatusTone? {
        guard let offer, !hidden, !highlightingDisabled else { return nil }
        switch ShopPresentationPolicy.highlight(
            for: offer, hidden: false, highlightingDisabled: false
        ) {
        case .leavingTomorrow: return .leaving
        case .new: return .new
        case nil: return .inShop
        }
    }

    /// Peak fill: `--color-status-green-stroke` #1E7F46, `--color-gold-stroke` #CFA500,
    /// `--color-leaving-red` #EF4444 (no brand token for the last yet).
    var target: BrandColor {
        switch self {
        case .inShop: BrandTokens.statusGreenStroke
        case .new: BrandTokens.goldStroke
        case .leaving: BrandColor(red: 239 / 255, green: 68 / 255, blue: 68 / 255)
        }
    }

    /// Status appended to the action's spoken label; colour is never the only cue.
    var spokenStatus: String {
        switch self {
        case .inShop: "In the Item Shop"
        case .new: "New in the Item Shop"
        case .leaving: "Leaving the Item Shop tomorrow"
        }
    }
}

// MARK: - Breathing fill

/// Circular fill that breathes between ``ShopStatusTone/base`` and the tone's colour
/// (capped at ``ShopStatusTone/peakOpacity``), without a glow.
///
/// Driven by a Core Animation layer on the shared ``ShopPulseClock`` rather than a
/// `repeatForever` state animation (toolbar items are re-hosted by the navigation
/// bar, which dropped the implicit repeating animation and left a static fill,
/// operator report; the layer re-joins the clock whenever it re-enters a window) or
/// a per-view timer updating every frame. Reduce Motion (system
/// or the app's override), an inactive scene or `FST_DEBUG_STILL_BACKGROUND` (UI tests)
/// hold a static tint at the tone's colour.
enum ShopStatusBreathe {

    /// Whether the breathe should run in the current environment.
    ///
    /// - Parameters:
    ///   - reduceMotion: System or app Reduce Motion.
    ///   - sceneActive: Whether the scene is active.
    ///   - still: The UI-test still-animation override.
    /// - Returns: True when the fill should animate.
    static func animates(reduceMotion: Bool, sceneActive: Bool, still: Bool) -> Bool {
        !reduceMotion && sceneActive && !still
    }

    /// Breathe intensity (0 = resting base, 1 = full status colour) at a time.
    ///
    /// A raised cosine over ``ShopStatusTone/period``: 0 at the cycle start, 1 at the
    /// half-period, easing in and out like the web's `ease-in-out` keyframes.
    ///
    /// - Parameters:
    ///   - time: Seconds since any fixed reference.
    ///   - animating: False returns the static tint (1).
    /// - Returns: Intensity in 0...1.
    static func intensity(at time: TimeInterval, animating: Bool) -> Double {
        guard animating else { return 1 }
        let phase = time.truncatingRemainder(dividingBy: ShopStatusTone.period)
            / ShopStatusTone.period
        return (1 - cos(2 * .pi * phase)) / 2
    }
}

// MARK: - Row border pulse

extension ShopStatusTone {
    /// Tone for a Songs row already known to be in the Shop.
    ///
    /// - Parameter highlight: New / Leaving Tomorrow, or nil for a plain offer.
    init(highlight: ShopHighlight?) {
        switch highlight {
        case .leavingTomorrow: self = .leaving
        case .new: self = .new
        case nil: self = .inShop
        }
    }

    /// Border colour of the web's row pulse (`shopPulse*`: #2ECC71, gold, red).
    var borderColor: BrandColor {
        switch self {
        case .inShop: BrandTokens.diffPillEasy
        case .new: BrandTokens.gold
        case .leaving: BrandColor(red: 239 / 255, green: 68 / 255, blue: 68 / 255)
        }
    }
}

/// The web's `shopPulse` row border: 2pt, opacity 0 → 0.7 → 0 over 2 s (ease-in-out).
/// Reduce Motion, an inactive scene or the UI-test still override hold it at 0.7.
///
/// Every row follows the one shared ``ShopPulseClock`` on the render server, so a
/// screen of Shop rows costs no app work per frame (each row formerly ran its own
/// 30 fps timer).
enum ShopRowPulseBorder {

    /// Web keyframe peak.
    static let peak: Double = 0.7
    /// Web cycle length.
    static let period: Double = 2

    /// Border opacity at a time.
    ///
    /// - Parameters:
    ///   - time: Seconds since any fixed reference.
    ///   - animating: False holds the peak.
    /// - Returns: 0…``peak``.
    static func opacity(at time: TimeInterval, animating: Bool) -> Double {
        guard animating else { return peak }
        let phase = time.truncatingRemainder(dividingBy: period) / period
        return peak * (1 - cos(2 * .pi * phase)) / 2
    }
}
