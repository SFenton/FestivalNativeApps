import CoreGraphics
import Foundation
import FestivalDesign
#if os(iOS)
import UIKit
#endif

// MARK: - Glass surface policy

/// How strongly a content surface should read as glass.
///
/// iOS/macOS 26+ render every role with system Liquid Glass. Earlier systems
/// fall back to a dark frosted material so the Fluent "frosted card" look of
/// the web app is preserved without Liquid Glass. See
/// `.agents/design/apple/liquid-glass.md` for which surfaces use which role.
///
/// Content cards and custom floating controls no longer use glass (issue #291): they
/// draw the native material card. Glass ships on the drawer (``overlay``), the
/// iPhone Duo bottom search field (``control``, owner-approved variant, issue #358) and
/// the backing of the system navigation-bar drawer search field
/// (``SearchFieldBacking``, issue #559); ``card`` remains for the Debug A/B comparison
/// and hosted-capture canaries.
public enum FestivalGlassRole: Sendable {
    /// The Liquid Glass card the material card replaced (Debug A/B comparison only).
    case card
    /// Regular Liquid Glass for a floating control: the iPhone Duo bottom search field
    /// (issue #358) and the Debug A/B comparison of the material capsule.
    case control
    /// Modal and drawer backgrounds that must stay dark enough for contrast.
    case overlay
}

extension FestivalGlassRole {
    /// Opacity of the `cardBackground` tint on this role's Liquid Glass; nil for untinted
    /// regular glass. Shared with the UIKit port's `UKGlassView`.
    nonisolated var glassTintOpacity: Double? {
        switch self {
        case .card: 0.35
        case .control: nil
        case .overlay: 0.7
        }
    }

    /// The pre-26 frosted tint: `cardBackground` or `surfaceFrosted`, at an opacity.
    nonisolated var frostedTint: (usesCardBackground: Bool, opacity: Double) {
        switch self {
        case .card: (false, 1)
        case .control: (false, 0.6)
        case .overlay: (true, 0.85)
        }
    }
}

// MARK: - Surface policy

/// Which native glass surface to draw for the current accessibility settings and OS.
///
/// surface-materials R4: Reduce Transparency or increased contrast yields an opaque
/// surface with a visible border. Both the system settings and the app's own
/// Reduce Transparency and Increase Contrast toggles count (issue #358: system
/// Increase Contrast had left the Duo bottom search field on Liquid Glass).
enum FestivalGlassSurface: Equatable, Sendable {
    /// Opaque `cardBackground` with a `borderSubtle` stroke.
    case opaque
    /// System Liquid Glass (iOS/macOS 26+).
    case glass
    /// The pre-26 frosted material with the glass rim.
    case frosted

    /// Resolve the surface from plain accessibility flags.
    ///
    /// - Parameters:
    ///   - reduceTransparency: System Reduce Transparency.
    ///   - increasedContrast: System Increase Contrast.
    ///   - lessTransparency: The app's Reduce Transparency toggle.
    ///   - moreContrast: The app's Increase Contrast toggle.
    ///   - glassAvailable: Whether the OS draws Liquid Glass.
    /// - Returns: Opaque when any accessibility setting asks for it; otherwise glass
    ///   when available or the pre-26 frosted material.
    nonisolated static func resolve(
        reduceTransparency: Bool, increasedContrast: Bool,
        lessTransparency: Bool, moreContrast: Bool, glassAvailable: Bool
    ) -> Self {
        if reduceTransparency || increasedContrast || lessTransparency || moreContrast {
            return .opaque
        }
        return glassAvailable ? .glass : .frosted
    }

    /// Whether this OS draws Liquid Glass (iOS/macOS 26+).
    nonisolated static var glassAvailable: Bool {
        if #available(iOS 26.0, macOS 26.0, *) { return true }
        return false
    }
}

// MARK: - System search field backing

/// What a system search field in the navigation-bar drawer draws behind its glyph and
/// text (issue #559).
///
/// On iOS 26/27 UIKit gives a drawer search field a flat `tertiarySystemFill` while the
/// list sits at its top edge and turns it into Liquid Glass only once content scrolls
/// under the bar, so the field changed material as the page scrolled. The backing gives
/// the field the regular Liquid Glass of the iPhone Duo bottom search field (#358) at
/// every scroll position, and the same opaque `cardBackground` + `borderSubtle` capsule
/// under Reduce Transparency or Increase Contrast, system or in-app (R4). Earlier
/// systems keep the classic system field.
enum SearchFieldBacking: Equatable, Sendable {
    /// No backing: the system field as UIKit draws it.
    case none
    /// Regular Liquid Glass.
    case glass
    /// Opaque `cardBackground` with a 1 pt `borderSubtle` stroke.
    case opaque

    /// The backing for a resolved surface.
    ///
    /// - Parameters:
    ///   - surface: The ``FestivalGlassSurface`` for the current settings.
    ///   - glassAvailable: Whether the OS draws Liquid Glass.
    /// - Returns: ``none`` before iOS 26, whose system field never switches to glass.
    nonisolated static func resolve(_ surface: FestivalGlassSurface, glassAvailable: Bool) -> Self {
        guard glassAvailable else { return .none }
        switch surface {
        case .glass: return .glass
        case .opaque: return .opaque
        case .frosted: return .none
        }
    }

    /// Whether a push or pop of the field's page needs the system search-field fill.
    ///
    /// A navigation transition slides a portal of the search bar that draws neither the
    /// system glass nor this glass backing (issue #544), so the fill stands in for them.
    /// An opaque backing draws in the portal and needs none.
    ///
    /// - Parameter contentUnderBar: Whether content is scrolled under the bar, when the
    ///   system field draws its own glass.
    /// - Returns: True while either glass is showing.
    nonisolated func needsTransitionFill(contentUnderBar: Bool) -> Bool {
        switch self {
        case .glass: true
        case .opaque: false
        case .none: contentUnderBar
        }
    }

    /// Whether a fill UIKit just gave the backed field must be cleared again.
    ///
    /// UIKit re-applies its own search-field fill whenever it restyles the field: when a
    /// search ends (the flat `tertiarySystemFill`) and as the scroll edge changes. Under a
    /// glass or opaque backing that fill tints the capsule and flattens the glass, so the
    /// field turned flat after the first Cancel (#559 design review). Only the #544
    /// transition fill, set on purpose for a push or pop, may stay.
    ///
    /// - Parameters:
    ///   - fillAlpha: The alpha of the field's new fill (0 for none or clear).
    ///   - holdsTransitionFill: Whether a push or pop is drawing the transition fill.
    /// - Returns: True when a backed field shows a visible fill it should not have.
    nonisolated func clearsSystemFill(fillAlpha: CGFloat, holdsTransitionFill: Bool) -> Bool {
        self != .none && !holdsTransitionFill && fillAlpha > 0
    }
}

#if os(iOS)
/// The capsule that draws a ``SearchFieldBacking`` inside a system `UISearchTextField`,
/// below its glyph, prompt and text.
///
/// It is decoration only: it takes no touches and is hidden from accessibility, so the
/// field keeps its system focus, clear button, keyboard and VoiceOver search-field role.
@available(iOS 26.0, *)
final class SearchFieldBackingView: UIView {
    private(set) var backing: SearchFieldBacking = .none
    private var glassView: UIVisualEffectView?
    /// Whether a push or pop is drawing the #544 transition fill on the field.
    private(set) var holdsTransitionFill = false
    /// Watches the field's fill so UIKit's restyling can't flatten the backing.
    private var fillObservation: NSKeyValueObservation?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cornerConfiguration = .capsule()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Draw a backing.
    ///
    /// - Parameter backing: Glass or the opaque fallback (``SearchFieldBacking/none``
    ///   clears it).
    func render(_ backing: SearchFieldBacking) {
        guard backing != self.backing else { return }
        self.backing = backing
        glassView?.removeFromSuperview()
        glassView = nil
        backgroundColor = nil
        layer.borderWidth = 0
        switch backing {
        case .glass:
            let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
            glass.frame = bounds
            glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            glass.cornerConfiguration = .capsule()
            glass.isUserInteractionEnabled = false
            addSubview(glass)
            glassView = glass
        case .opaque:
            backgroundColor = BrandTokens.cardBackground.uiColor
            layer.borderColor = BrandTokens.borderSubtle.cgColor
            layer.borderWidth = 1
        case .none:
            break
        }
    }

    /// Install, update or remove the backing of a system search field.
    ///
    /// The backing becomes the field's bottom subview, and the field's own fill is cleared
    /// so the flat `tertiarySystemFill` no longer tints the capsule at the top edge.
    ///
    /// - Parameters:
    ///   - backing: The backing to draw.
    ///   - field: The search bar's text field.
    static func apply(_ backing: SearchFieldBacking, to field: UISearchTextField) {
        let existing = field.subviews.lazy.compactMap { $0 as? SearchFieldBackingView }.first
        guard backing != .none else {
            if let existing {
                existing.fillObservation = nil
                existing.removeFromSuperview()
                field.backgroundColor = nil
            }
            return
        }
        let view = existing ?? SearchFieldBackingView(frame: field.bounds)
        if view.superview !== field || field.subviews.first !== view {
            field.insertSubview(view, at: 0)
        }
        view.frame = field.bounds
        view.render(backing)
        view.guardFill(of: field)
        if !view.holdsTransitionFill {
            field.backgroundColor = .clear
        }
    }

    /// Give a field the #544 transition fill for a push or pop, or take it away.
    ///
    /// - Parameters:
    ///   - filled: True while the transition runs.
    ///   - field: The search bar's text field.
    static func setTransitionFill(_ filled: Bool, on field: UISearchTextField) {
        let view = field.subviews.lazy.compactMap { $0 as? SearchFieldBackingView }.first
        view?.holdsTransitionFill = filled
        if filled {
            field.backgroundColor = .tertiarySystemFill
        } else {
            // A backed field keeps its fill cleared; an unbacked one gets UIKit's back.
            field.backgroundColor = view == nil || view?.backing == SearchFieldBacking.none ? nil : .clear
        }
    }

    /// Clear any fill UIKit gives the field while it is backed (when a search ends, or
    /// as the scroll edge changes), except the transition fill.
    ///
    /// - Parameter field: The search bar's text field.
    private func guardFill(of field: UISearchTextField) {
        guard fillObservation == nil else { return }
        fillObservation = field.layer.observe(\.backgroundColor, options: [.new]) { [weak self, weak field] layer, _ in
            let alpha = layer.backgroundColor?.alpha ?? 0
            MainActor.assumeIsolated {
                guard let self, let field, field.subviews.first === self,
                      self.backing.clearsSystemFill(fillAlpha: alpha, holdsTransitionFill: self.holdsTransitionFill)
                else { return }
                field.backgroundColor = .clear
            }
        }
    }

    /// The backing a field draws now.
    ///
    /// - Parameter field: The search bar's text field.
    /// - Returns: ``SearchFieldBacking/none`` when it has no backing.
    static func backing(of field: UISearchTextField) -> SearchFieldBacking {
        field.subviews.lazy.compactMap { $0 as? SearchFieldBackingView }.first?.backing ?? .none
    }
}
#endif
