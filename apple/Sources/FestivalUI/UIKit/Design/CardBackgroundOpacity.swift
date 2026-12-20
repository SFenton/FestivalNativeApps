import Foundation

// MARK: - Card opacity policy

/// The UIKit card's user opacity and its accessibility overrides, independent of rendering.
enum CardBackgroundOpacity: Sendable {
    /// The registered `UserDefaults` key.
    static let storageKey = "fst.settings.cardBackgroundOpacity"
    /// The platform's minimum/default opacity.
    static let defaultValue = 0.0
    /// The default iOS 26+ card tint alpha.
    static let baseTintOpacity = 0.68
    /// The system Increase Contrast floor (also used before iOS 26).
    static let contrastTintOpacity = 0.88
    /// The pre-iOS 26 frosted card's default alpha.
    static let frostedOpacity = 199.0 / 255.0
    /// Normalized values at or above this threshold resolve to the solid opaque card fill.
    static let opaqueThreshold = 0.9995

    /// The semantic fill and rim selected by the policy.
    enum Fill: Equatable, Sendable { case cardBackground, glassTint, surfaceFrosted }
    /// The semantic rim selected by the policy.
    enum Rim: Equatable, Sendable { case borderSubtle, card, glassBorder }

    /// The fill, its alpha and whether accessibility owns the opaque state.
    struct Surface: Equatable, Sendable {
        let fill: Fill
        let rim: Rim
        let alpha: Double
        let isOverriddenByAccessibility: Bool

        /// Whether the selected fill is fully opaque.
        var isOpaque: Bool { fill == .cardBackground }
    }

    /// Clamps a stored or interactive value to a finite unit interval.
    ///
    /// - Parameter value: A user or stored value.
    /// - Returns: The finite value in `0...1`; invalid numbers become the default.
    static func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return defaultValue }
        return min(1, max(0, value))
    }

    /// Resolves the canonical card surface without changing the card's view alpha.
    ///
    /// - Parameters:
    ///   - normalized: The normalized user opacity.
    ///   - systemReduceTransparency: System Reduce Transparency.
    ///   - lessTransparency: The app's Reduce Transparency preference.
    ///   - moreContrast: The app's Increase Contrast preference.
    ///   - systemIncreasedContrast: System Increase Contrast (a tint floor, not opaque).
    ///   - glassAvailable: Whether iOS 26+ glass is available.
    /// - Returns: The opaque or translucent fill and rim.
    static func resolve(
        normalized: Double, systemReduceTransparency: Bool, lessTransparency: Bool,
        moreContrast: Bool, systemIncreasedContrast: Bool, glassAvailable: Bool
    ) -> Surface {
        if UKBoardMaterialPolicy.cardIsOpaque(
            systemReduceTransparency: systemReduceTransparency,
            lessTransparency: lessTransparency, moreContrast: moreContrast
        ) {
            return Surface(fill: .cardBackground, rim: .borderSubtle, alpha: 1, isOverriddenByAccessibility: true)
        }
        let value = Self.normalized(normalized)
        if value >= opaqueThreshold {
            return Surface(fill: .cardBackground, rim: .borderSubtle, alpha: 1, isOverriddenByAccessibility: false)
        }
        let minimum = glassAvailable ? baseTintOpacity : frostedOpacity
        let base = minimum + value * (1 - minimum)
        let alpha = systemIncreasedContrast ? max(base, contrastTintOpacity) : base
        return Surface(
            fill: glassAvailable ? .glassTint : .surfaceFrosted,
            rim: glassAvailable ? .card : .glassBorder, alpha: alpha, isOverriddenByAccessibility: false
        )
    }

    /// The visible and spoken slider value.
    ///
    /// - Parameter normalized: The normalized slider value.
    /// - Returns: `Default`, `Opaque`, or a rounded whole percentage.
    static func formattedValue(_ normalized: Double) -> String {
        let value = Self.normalized(normalized)
        if value <= 0.005 { return "Default" }
        if value >= 0.995 { return "Opaque" }
        return "\(Int((value * 100).rounded()))%"
    }
}
