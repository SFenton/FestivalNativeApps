import CoreGraphics
import FestivalCore
import FestivalDesign

// MARK: - Reduce-motion aware pulse

/// The outline a demo's pulse follows (the shape of the surface it decorates).
enum FirstRunGlowShape: Equatable {
    /// A continuous rounded rectangle (cards, the purple "View all" surface, stat tiles).
    case roundedRect(cornerRadius: CGFloat)
    /// A capsule (pills and prominent buttons).
    case capsule

    /// The canonical pulse layer's shape for this outline: the web's 2 px pulse border.
    var pulseShape: ShopPulseShape {
        switch self {
        case let .roundedRect(cornerRadius):
            .roundedStroke(cornerRadius: cornerRadius, lineWidth: FirstRunPulse.lineWidth)
        case .capsule:
            .capsuleStroke(lineWidth: FirstRunPulse.lineWidth)
        }
    }
}

/// The shared pulse geometry of the native first-run demos.
enum FirstRunPulse {
    /// Border width (web `border: 2px solid`).
    static let lineWidth: CGFloat = 2
}

/// When a first-run demo's looping pulse may run.
enum FirstRunPulsePolicy {
    /// Whether the pulse loops.
    ///
    /// - Parameters:
    ///   - slideActive: Whether the demo's slide is the one on screen.
    ///   - reduceMotion: System or app Reduce Motion.
    ///   - stillBackground: Debug override freezing decorative motion.
    /// - Returns: True only on the visible slide with motion allowed.
    static func runs(slideActive: Bool, reduceMotion: Bool, stillBackground: Bool) -> Bool {
        slideActive && !reduceMotion && !stillBackground
    }
}

/// Accuracy-to-color ramp approximating the web's `accuracyColor` gradient: red at the low end,
/// through blue, to green near 100%; full combo always reads gold.
///
/// - Parameters:
///   - accuracy: Percent accuracy, 0...100.
///   - isFullCombo: Whether this score was a full combo.
/// - Returns: The tint this score's bar/badge should use.
func firstRunAccuracyTint(_ accuracy: Double, isFullCombo: Bool) -> BrandColor {
    if isFullCombo && accuracy >= 100 { return BrandTokens.gold }
    let t = max(0, min(1, accuracy / 100))
    func mix(_ lhs: BrandColor, _ rhs: BrandColor, by amount: Double) -> BrandColor {
        let a = min(max(amount, 0), 1)
        return BrandColor(red: lhs.red + (rhs.red - lhs.red) * a,
                          green: lhs.green + (rhs.green - lhs.green) * a,
                          blue: lhs.blue + (rhs.blue - lhs.blue) * a,
                          alpha: lhs.alpha + (rhs.alpha - lhs.alpha) * a)
    }
    if t < 0.5 {
        return mix(BrandTokens.statusRed, BrandTokens.accentBlue, by: t * 2)
    }
    return mix(BrandTokens.accentBlue, BrandTokens.statusGreen, by: (t - 0.5) * 2)
}

#if canImport(UIKit)
import UIKit
#endif

#if os(iOS)
/// The shared first-run accuracy tint as a UIKit color for the native chart.
func firstRunAccuracyUIColor(_ accuracy: Double, isFullCombo: Bool) -> UIColor {
    firstRunAccuracyTint(accuracy, isFullCombo: isFullCombo).uiColor
}
#endif
