#if os(iOS)
import FestivalDesign
import UIKit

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

    /// The resolved top-leading corner radius: concentric corners resolve against the
    /// window, so a caller that cuts a matching hole (the drawer scrim) reads it here.
    var effectiveCornerRadius: CGFloat {
        if #available(iOS 26.0, *), concentricMinimumRadius != nil {
            return effectView.effectiveRadius(corner: .topLeft)
        }
        return isCapsule ? bounds.height / 2 : cornerRadius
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
        if #available(iOS 26.0, *), let minimum = concentricMinimumRadius {
            effectView.cornerConfiguration = .corners(radius: .containerConcentric(minimum: minimum))
        }
        applySurface()
        setNeedsLayout()
    }

    private func applySurface() {
        effectView.layer.borderWidth = 0
        effectView.backgroundColor = nil
        effectView.contentView.backgroundColor = nil
        switch UKAccessibility.glassSurface(traitCollection) {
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
                if let minimum = concentricMinimumRadius {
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
}

/// Groups adjacent glass surfaces so iOS 26 blends and morphs them
/// (``FestivalGlassGroup``); a plain container before iOS 26.
final class UKGlassGroupView: UIView {
    /// Where the glass-decorated children go.
    let contentView = UIView()

    /// Creates a group.
    ///
    /// - Parameter spacing: Distance at which neighbouring glass shapes start to merge.
    init(spacing: CGFloat? = nil) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let host: UIView
        if #available(iOS 26.0, *) {
            let container = UIGlassContainerEffect()
            if let spacing { container.spacing = spacing }
            let view = UIVisualEffectView(effect: container)
            host = view
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor), view.trailingAnchor.constraint(equalTo: trailingAnchor),
                view.topAnchor.constraint(equalTo: topAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            view.contentView.addSubview(contentView)
        } else {
            host = self
            addSubview(contentView)
        }
        _ = host
        contentView.translatesAutoresizingMaskIntoConstraints = false
        guard let parent = contentView.superview else { return }
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: parent.leadingAnchor), contentView.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            contentView.topAnchor.constraint(equalTo: parent.topAnchor), contentView.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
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
