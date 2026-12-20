import SwiftUI
import FestivalAppSupport
import FestivalDesign

// MARK: - Purple action link

/// The shared "View All …" push that ends a card of preview rows (view-all-cta R1–R4),
/// passed as the card's ``FestivalGlassSection`` `action` so it sits inside the card
/// (#382): a `NavigationLink` drawing ``PurpleActionLabel`` with the row button style,
/// so consumers set only the label, destination, spoken name and test ID (#321).
struct PurpleActionLink: View {
    /// Visible Title Case label, e.g. "View All" or "View All Rivals".
    let title: String
    /// Full list to push.
    let route: AppRoute
    /// Per-card `…view-all` accessibility identifier.
    let identifier: String
    /// Card or list the button opens, spoken after the label ("View All, Closest
    /// Battles"; WCAG 2.5.3 label in name). `nil` speaks the label alone.
    var card: String? = nil

    var body: some View {
        NavigationLink(value: route) {
            PurpleActionLabel(title: title)
        }
        .festivalRowButtonStyle()
        .accessibilityLabel(PurpleActionName.spoken(title, card: card))
        .accessibilityIdentifier(identifier)
    }
}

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

/// The one purple "View Full Leaderboard" / "View All …" button look used everywhere
/// (operator batch 6.29): full-width, 48 pt minimum including padding, white semibold text. Inside a group card
/// (the usual place, #382) it is a flat purple fill; below separate cards it is the
/// accent-purple material card (issue #291), with an opaque purple fill under Reduce
/// Transparency, the app's contrast/transparency overrides, or before iOS/macOS 26
/// (white stays ≥ 4.5:1 in every case).
struct PurpleActionLabel: View {
    let title: String
    var iconSystemName: String? = nil
    var isEnabled: Bool = true

    var body: some View {
        HStack(spacing: 8) {
            if let iconSystemName { Image(systemName: iconSystemName).accessibilityHidden(true) }
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(FestivalText.primary)
                .multilineTextAlignment(.center)
        }
            .foregroundStyle(FestivalText.primary)
            .frame(maxWidth: .infinity, minHeight: PurpleActionMetrics.minimumContentHeight)
            .padding(.horizontal, 12)
            .padding(.vertical, PurpleActionMetrics.verticalPadding)
            .modifier(PurpleActionSurface(isEnabled: isEnabled))
            .contentShape(RoundedRectangle(cornerRadius: PurpleActionSurface.cornerRadius, style: .continuous))
    }
}

/// Accent-purple surface for ``PurpleActionLabel``.
///
/// Inside a ``FestivalGlassSection`` (``EnvironmentValues/festivalCardAction``) the card
/// is the backdrop, so the button is a flat, opaque accent-purple fill with no material
/// or rim of its own (surface-materials R6: one material per group; HIG Materials:
/// "Don't use Liquid Glass in the content layer"). Elsewhere it is the shared card's
/// `ultraThinMaterial` and rim (``FestivalCardModifier``) under an accent-purple tint
/// instead of tinted interactive Liquid Glass (HIG Materials: "Use Liquid Glass effects
/// sparingly on custom controls"). Press feedback comes from the enclosing button's
/// style (`.plain` dims the label while pressed).
struct PurpleActionSurface: ViewModifier {
    static let cornerRadius: CGFloat = 12
    var isEnabled = true
    /// Accent purple over the dark material: white text stays above 4.5:1 even if the
    /// material passed a pure white backdrop through (about 4.8:1).
    static let tint = BrandTokens.accentPurple.opacity(0.9)
    @Environment(\.festivalCardAction) private var inCard
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("fst.accessibility.moreContrast") private var moreContrast = false
    @AppStorage("fst.accessibility.lessTransparency") private var lessTransparency = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        if !isEnabled {
            content.background(Color(red: 0x4B / 255.0, green: 0x2E / 255.0, blue: 0x7A / 255.0), in: shape)
        } else if inCard || reduceTransparency || lessTransparency || moreContrast {
            content.background(BrandTokens.accentPurple, in: shape)
        } else if #available(iOS 26.0, macOS 26.0, *) {
            content
                .background(Self.tint, in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay { CardRim(shape: shape) }
        } else {
            content.background(BrandTokens.accentPurple, in: shape)
        }
    }
}
