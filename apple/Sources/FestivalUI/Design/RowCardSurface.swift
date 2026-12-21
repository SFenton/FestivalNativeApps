import CoreGraphics
import Foundation
import Observation
import FestivalDesign

// MARK: - Tuned colours

/// Tint and rim of the material card, fitted per platform to the Liquid Glass
/// card (`Glass.regular.tint(cardBackground.opacity(0.35))`) it replaced.
enum RowCardStyle {
    #if os(macOS)
    /// macOS glass over the dimmed artwork reads lighter than its backdrop; a 17%
    /// neutral veil over the dark ultra-thin material matches its brightness. System
    /// Increase Contrast keeps it (not measured: the system setting stays untouched).
    private static let baseTint = BrandColor(red: 138.0 / 255, green: 135.0 / 255, blue: 138.0 / 255, alpha: 0.17)
    private static let contrastTint = baseTint
    /// macOS glass shows almost no edge; a faint top highlight only.
    static let rimTopOpacity = 0.06
    static let rimBottomOpacity = 0.0
    #else
    /// iOS/iPadOS glass stays dark over the dimmed artwork; a 68% near-neutral navy
    /// over the dark ultra-thin material matches it (`cardBackground` reads too blue).
    /// Under system Increase Contrast the glass darkens by 6–8 levels; 88% matches it.
    static let tintRGB = (red: 15.0 / 255, green: 17.0 / 255, blue: 23.0 / 255)
    /// Opacity of the tint over the material (shared with the UIKit port's `UKCardView`).
    static let baseTintOpacity = 0.68
    /// Opacity of the tint under system Increase Contrast.
    static let contrastTintOpacity = 0.88
    /// Rim opacity at the card's top edge.
    static let rimTopOpacity = 0.14
    /// Rim opacity at the card's bottom edge (and the sides of rows below a group's first).
    static let rimBottomOpacity = 0.03
    private static let baseTint = BrandColor(
        red: tintRGB.red, green: tintRGB.green, blue: tintRGB.blue, alpha: baseTintOpacity
    )
    private static let contrastTint = BrandColor(
        red: tintRGB.red, green: tintRGB.green, blue: tintRGB.blue, alpha: contrastTintOpacity
    )
    #endif

    /// The tint layer above the material.
    ///
    /// - Parameter increasedContrast: System Increase Contrast is on.
    /// - Returns: The platform's fitted tint.
    static func tint(increasedContrast: Bool) -> BrandColor {
        increasedContrast ? contrastTint : baseTint
    }
}

// MARK: - Debug A/B

#if DEBUG
/// Debug-only A/B switch for tuning and measuring the material card against the
/// Liquid Glass card over an identical backdrop.
///
/// With `FST_DEBUG_ROW_CARD_AB=<path>`, every ``FestivalCardModifier`` surface draws
/// the old glass card (``FestivalGlassRole/card`` for cards, ``FestivalGlassRole/control``
/// for capsules) while that file contains `glass` and the shipping card otherwise; the file is polled every
/// 0.3 s, so a capture script can flip it between two window captures
/// (`FST_DEBUG_STILL_BACKGROUND=1` keeps the backdrop still).
@MainActor @Observable
final class RowCardComparison {
    /// The switch file, when the override is set.
    nonisolated static let path = ProcessInfo.processInfo.environment["FST_DEBUG_ROW_CARD_AB"]
    /// Whether any comparison is active (cards never touch ``shared`` otherwise).
    nonisolated static let enabled = path != nil
    /// The process-wide switch.
    static let shared = RowCardComparison()
    /// Whether cards currently draw the Liquid Glass card.
    private(set) var showsGlass = false

    private init() {
        guard let path = Self.path else { return }
        Task { @MainActor in
            while !Task.isCancelled {
                let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
                let glass = text.trimmingCharacters(in: .whitespacesAndNewlines) == "glass"
                if glass != showsGlass { showsGlass = glass }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }
}
#endif
