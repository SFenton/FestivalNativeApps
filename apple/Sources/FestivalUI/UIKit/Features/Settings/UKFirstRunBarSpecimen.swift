#if os(iOS)
import FestivalCore
import UIKit

// MARK: - Production bar specimen

/// A read-only native toolbar specimen built from the real page-action factories.
@MainActor
final class UKFirstRunBarSpecimen: UIView, UKFirstRunDemoHosting {
    private enum Action {
        case shop(ShopStatusTone)
        case identity(ProfileIdentityAction)
    }

    private let slideID: String
    private let action: Action
    private let layout: () -> DeviceLayout
    private let circle: UIView
    private let shopGlyph: UKShopBreathingGlyphView?
    private let identityIcon: UIImageView?
    private var identityWidth: NSLayoutConstraint?
    private var identityHeight: NSLayoutConstraint?
    private var stageHeight: CGFloat = 260

    /// Resolves one production item for the represented slide.
    ///
    /// - Parameter traits: Traits used by the guide layout.
    /// - Returns: Reflow metrics with the standard 68 pt showcase height.
    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        FirstRunDemoMetrics(minimumHeight: 56, preferredHeight: 68, fit: .reflow)
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        Self.firstRunDemoMetrics(for: traitCollection)
    }

    /// Creates a production bar-item specimen.
    ///
    /// - Parameters:
    ///   - slideID: Catalogue slide that owns the item.
    ///   - layout: Current native shell layout and bar axis.
    init?(slideID: String, layout: @escaping () -> DeviceLayout) {
        guard let action = Self.action(for: slideID) else { return nil }
        self.slideID = slideID
        self.action = action
        self.layout = layout
        let circle: UIView
        let shopGlyph: UKShopBreathingGlyphView?
        let identityIcon: UIImageView?
        switch action {
        case let .shop(tone):
            let glyph = UKShopBreathingGlyphView(
                tone: tone, diameter: 68,
                symbolPointSizeOverride: 30
            )
            circle = glyph
            shopGlyph = glyph
            identityIcon = nil
        case let .identity(identity):
            let identityCircle = UIView()
            let icon = UIImageView(image: UIImage(systemName: identity.systemImage))
            identityCircle.backgroundColor = UKAccentText.prominentFill
            identityCircle.layer.masksToBounds = true
            identityCircle.addSubview(icon)
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.tintColor = .white
            icon.contentMode = .center
            icon.accessibilityIdentifier = identity.systemImage
            NSLayoutConstraint.activate([
                icon.centerXAnchor.constraint(equalTo: identityCircle.centerXAnchor),
                icon.centerYAnchor.constraint(equalTo: identityCircle.centerYAnchor),
            ])
            circle = identityCircle
            shopGlyph = nil
            identityIcon = icon
        }
        self.circle = circle
        self.shopGlyph = shopGlyph
        self.identityIcon = identityIcon
        super.init(frame: .zero)
        accessibilityIdentifier = "fst.first-run.demo.\(slideID)"
        accessibilityElementsHidden = true
        circle.accessibilityIdentifier = "fst.first-run.demo.\(slideID).circle"
        circle.accessibilityElementsHidden = true
        circle.translatesAutoresizingMaskIntoConstraints = false
        addSubview(circle)
        NSLayoutConstraint.activate([
            circle.centerXAnchor.constraint(equalTo: centerXAnchor),
            circle.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        if identityIcon != nil {
            identityWidth = circle.widthAnchor.constraint(equalToConstant: 68)
            identityHeight = circle.heightAnchor.constraint(equalToConstant: 68)
            identityWidth?.isActive = true
            identityHeight?.isActive = true
        }
        updateDiameter()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Applies the showcase's responsive diameter for the stage's available height.
    ///
    /// - Parameter stage: Current guide stage geometry and motion policy.
    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        stageHeight = stage.size.height
        updateDiameter()
    }

    /// Keeps mounted Shop badges synchronized on ``ShopPulseClock`` across page changes.
    ///
    /// - Parameters:
    ///   - active: Whether this First Run slide is visible.
    ///   - animated: Whether the hosting carousel is animating the transition.
    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        // Mounted Shop badges share the render-server ShopPulseClock rather than resetting per slide.
    }

    private static func action(for slideID: String) -> Action? {
        switch slideID {
        case "songinfo-shop-button": .shop(.inShop)
        case "songinfo-new-in-shop": .shop(.new)
        case "songinfo-leaving-tomorrow": .shop(.leaving)
        case "statistics-select-profile": .identity(.select)
        case "statistics-switch-profile": .identity(.switchTo)
        default: nil
        }
    }

    /// Updates the showcase's responsive diameter and symbol configuration.
    private func updateDiameter() {
        let diameter: CGFloat = stageHeight >= 220 ? 68 : 56
        let symbolSize = round(diameter * 0.44)
        if let shopGlyph {
            shopGlyph.setDiameter(diameter, symbolPointSize: symbolSize)
        } else {
            identityWidth?.constant = diameter
            identityHeight?.constant = diameter
            circle.layer.cornerRadius = diameter / 2
            identityIcon?.preferredSymbolConfiguration =
                UIImage.SymbolConfiguration(pointSize: symbolSize, weight: .semibold)
        }
        setNeedsLayout()
    }
}
#endif
