#if os(iOS)
import FestivalDesign
import UIKit

// MARK: - Glass corners

/// Per-corner physical floors for an iOS 26 container-concentric glass shape.
struct UKGlassCornerFloors: Equatable {
    /// Top-left radius floor in view coordinates.
    let topLeft: CGFloat
    /// Top-right radius floor in view coordinates.
    let topRight: CGFloat
    /// Bottom-left radius floor in view coordinates.
    let bottomLeft: CGFloat
    /// Bottom-right radius floor in view coordinates.
    let bottomRight: CGFloat
}

// MARK: - Glass

/// A Festival glass surface (``View/festivalGlass(_:cornerRadius:interactive:)``): system
/// Liquid Glass on iOS 26, the frosted material before it, and the opaque card under
/// Reduce Transparency or increased contrast, system or in-app (surface-materials R4).
/// Put content in ``contentView``.
final class UKGlassView: UIView {
    /// Where the surface's content goes.
    let contentView = UIView()
    private let effectView = UIVisualEffectView(effect: nil)
    private var observer: UKAccessibilityObserver?

    /// The surface role (tint and fallback opacity).
    var role: FestivalGlassRole { didSet { applySurface() } }
    /// Corner radius; ignored while ``isCapsule``.
    var cornerRadius: CGFloat { didSet { applyShape() } }
    /// A capsule surface (``View/festivalGlassCapsule(_:interactive:)``).
    var isCapsule: Bool { didSet { applyShape() } }
    /// Whether iOS 26 glass responds to touches.
    var isInteractive: Bool { didSet { applySurface() } }
    /// iOS 26: corners concentric with the window, never below this radius (the drawer
    /// panel's `ConcentricRectangle`); nil uses ``cornerRadius``. Earlier systems use
    /// ``cornerRadius``.
    var concentricMinimumRadius: CGFloat? { didSet { applyShape() } }
    /// Per-corner floors that override ``concentricMinimumRadius`` on iOS 26+.
    var concentricCornerFloors: UKGlassCornerFloors? {
        didSet {
            if oldValue != concentricCornerFloors { applyShape() }
        }
    }

    /// Creates a glass surface.
    ///
    /// - Parameters:
    ///   - role: Semantic role.
    ///   - cornerRadius: Continuous corner radius.
    ///   - capsule: Draw a capsule.
    ///   - interactive: Whether iOS 26 glass responds to touches.
    init(_ role: FestivalGlassRole = .card, cornerRadius: CGFloat = 16, capsule: Bool = false, interactive: Bool = false) {
        self.role = role
        self.cornerRadius = cornerRadius
        self.isCapsule = capsule
        self.isInteractive = interactive
        super.init(frame: .zero)
        effectView.isUserInteractionEnabled = true
        effectView.layer.cornerCurve = .continuous
        effectView.clipsToBounds = true
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView)
        contentView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentView)
        NSLayoutConstraint.activate([
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor), effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.topAnchor.constraint(equalTo: topAnchor), effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor), contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.topAnchor.constraint(equalTo: topAnchor), contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        observer = UKAccessibilityObserver { [weak self] in self?.applySurface() }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (self: UKGlassView, _) in self.applySurface() }
        translatesAutoresizingMaskIntoConstraints = false
        applyShape()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if isCapsule { effectView.layer.cornerRadius = bounds.height / 2 }
    }

    private func applyShape() {
        if !isCapsule { effectView.layer.cornerRadius = cornerRadius }
        if #available(iOS 26.0, *) {
            if let floors = concentricCornerFloors {
                effectView.cornerConfiguration = Self.concentricConfiguration(floors)
            } else if let minimum = concentricMinimumRadius {
                effectView.cornerConfiguration = .corners(radius: .containerConcentric(minimum: minimum))
            }
        }
        applySurface()
        setNeedsLayout()
    }

    /// - Parameter reduceTransparency: System preference, supplied directly by hosted accessibility tests.
    func applySurface(reduceTransparency: Bool = UKAccessibility.systemReduceTransparency) {
        effectView.layer.borderWidth = 0
        effectView.backgroundColor = nil
        effectView.contentView.backgroundColor = nil
        switch UKAccessibility.glassSurface(traitCollection, reduceTransparency: reduceTransparency) {
        case .opaque:
            effectView.effect = nil
            effectView.backgroundColor = BrandUIColors.cardBackground
            effectView.layer.borderColor = BrandUIColors.borderSubtle.cgColor
            effectView.layer.borderWidth = 1
        case .glass:
            if #available(iOS 26.0, *) {
                let glass = UIGlassEffect(style: .regular)
                glass.isInteractive = isInteractive
                if let opacity = role.glassTintOpacity {
                    glass.tintColor = BrandUIColors.cardBackground.withAlphaComponent(opacity)
                }
                effectView.effect = glass
                if let floors = concentricCornerFloors {
                    effectView.cornerConfiguration = Self.concentricConfiguration(floors)
                } else if let minimum = concentricMinimumRadius {
                    effectView.cornerConfiguration = .corners(radius: .containerConcentric(minimum: minimum))
                } else {
                    effectView.cornerConfiguration = isCapsule
                        ? .capsule() : .uniformCorners(radius: .fixed(Double(cornerRadius)))
                }
            }
        case .frosted:
            effectView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            let tint = role.frostedTint
            let base = tint.usesCardBackground ? BrandUIColors.cardBackground : BrandUIColors.surfaceFrosted
            effectView.contentView.backgroundColor = base.withAlphaComponent(base.ukAlpha * tint.opacity)
            effectView.layer.borderColor = BrandUIColors.glassBorder.cgColor
            effectView.layer.borderWidth = 1
        }
    }

    @available(iOS 26.0, *)
    private static func concentricConfiguration(_ floors: UKGlassCornerFloors) -> UICornerConfiguration {
        .corners(
            topLeftRadius: .containerConcentric(minimum: floors.topLeft),
            topRightRadius: .containerConcentric(minimum: floors.topRight),
            bottomLeftRadius: .containerConcentric(minimum: floors.bottomLeft),
            bottomRightRadius: .containerConcentric(minimum: floors.bottomRight)
        )
    }

    #if DEBUG
    /// The current resolved display-concentric radii, for Duo layout verification.
    func debugEffectiveCornerRadii() -> [CGFloat] {
        [
            effectView.effectiveRadius(corner: .topLeft),
            effectView.effectiveRadius(corner: .topRight),
            effectView.effectiveRadius(corner: .bottomLeft),
            effectView.effectiveRadius(corner: .bottomRight),
        ]
    }
    #endif
}

extension UIColor {
    /// The colour's alpha component.
    var ukAlpha: CGFloat {
        var alpha: CGFloat = 1
        getRed(nil, green: nil, blue: nil, alpha: &alpha)
        return alpha
    }
}
#endif
