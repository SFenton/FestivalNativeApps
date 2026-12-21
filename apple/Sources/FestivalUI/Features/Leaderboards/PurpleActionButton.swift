import CoreGraphics
import FestivalAppSupport
import FestivalDesign

// MARK: - Spoken name

/// The label-first accessible name of a "View All" call to action (view-all-cta R4,
/// WCAG 2.5.3 label in name).
enum PurpleActionName {
    /// The visible label, then the card or list it opens.
    ///
    /// - Parameters:
    ///   - title: Visible label, e.g. "View full leaderboard".
    ///   - card: Card or chart the button belongs to ("Lead", "Closest Battles"); `nil`
    ///     or empty speaks the label alone.
    /// - Returns: "View full leaderboard, Lead", or the bare label.
    static func spoken(_ title: String, card: String?) -> String {
        guard let card, !card.isEmpty else { return title }
        return "\(title), \(card)"
    }
}

// MARK: - Purple action surface

/// Shared layout of the padded purple action label.
enum PurpleActionMetrics {
    static let minimumContentHeight: CGFloat = 44
    static let verticalPadding: CGFloat = 2
    static var minimumHeight: CGFloat { minimumContentHeight + 2 * verticalPadding }
}

/// Accent-purple surface for ``PurpleActionLabel``.
///
/// Inside a grouped card (the card-action policy) the card
/// is the backdrop, so the button is a flat, opaque accent-purple fill with no material
/// or rim of its own (surface-materials R6: one material per group; HIG Materials:
/// "Don't use Liquid Glass in the content layer"). Elsewhere it is the shared card's
/// `ultraThinMaterial` and rim (``FestivalCardModifier``) under an accent-purple tint
/// instead of tinted interactive Liquid Glass (HIG Materials: "Use Liquid Glass effects
/// sparingly on custom controls"). Press feedback comes from the enclosing button's
/// style (`.plain` dims the label while pressed).
enum PurpleActionSurface {
    static let cornerRadius: CGFloat = 12
    /// Accent purple over the dark material: white text stays above 4.5:1 even if the
    /// material passed a pure white backdrop through (about 4.8:1).
    static let tint = BrandColor(
        red: BrandTokens.accentPurple.red, green: BrandTokens.accentPurple.green,
        blue: BrandTokens.accentPurple.blue, alpha: 0.9
    )
}
