#if os(iOS)
import FestivalDesign
import UIKit

// MARK: - Rim

/// A card's 1 pt rim: a (possibly solid) top-to-bottom gradient cut to the card's border
/// by a bordered mask layer, so the gradient is drawn by the render server (the
/// ``CardRim`` rule, issue #553). It takes no touches and is hidden from accessibility.
final class UKRimView: UIView {
    private let gradient = CAGradientLayer()
    private let ring = CALayer()
    private var topColor = UIColor.white.cgColor
    private var bottomColor = UIColor.white.cgColor
    /// Corner radius; ignored while ``isCapsule``.
    var cornerRadius: CGFloat = 16 { didSet { setNeedsLayout() } }
    /// Whether the radius is half the shorter side.
    var isCapsule = false { didSet { setNeedsLayout() } }
    /// How far the border extends past the top and bottom edges, so a group card's inner
    /// edges draw no line (`FestivalSegmentRim`).
    var overhang: (top: CGFloat, bottom: CGFloat) = (0, 0) { didSet { setNeedsLayout() } }
    /// The first row's height when this rim surrounds one multi-row group card.
    var topGradientHeight: CGFloat? { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        ring.borderWidth = 1
        ring.borderColor = UIColor.black.cgColor
        ring.cornerCurve = .continuous
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        gradient.mask = ring
        layer.addSublayer(gradient)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Sets the rim's colours, top to bottom (equal colours draw a solid rim).
    func setColors(top: UIColor, bottom: UIColor) {
        topColor = top.cgColor
        bottomColor = bottom.cgColor
        updateGradient()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        ring.frame = CGRect(
            x: 0, y: -overhang.top, width: bounds.width, height: bounds.height + overhang.top + overhang.bottom
        )
        ring.cornerRadius = isCapsule ? min(ring.bounds.width, ring.bounds.height) / 2 : cornerRadius
        updateGradient()
        CATransaction.commit()
    }

    private func updateGradient() {
        if let topGradientHeight, topGradientHeight > 0, topGradientHeight < bounds.height {
            gradient.colors = [topColor, bottomColor, bottomColor]
            gradient.locations = [0, NSNumber(value: Double(topGradientHeight / bounds.height)), 1]
        } else {
            gradient.colors = [topColor, bottomColor]
            gradient.locations = nil
        }
    }
}

// MARK: - Material card

/// The shared content card: a translucent tint and 1 pt rim, or the opaque
/// `cardBackground` + `borderSubtle` card under Reduce Transparency or the in-app
/// toggles. Put content in ``contentView``.
///
/// Group cards draw one row per card with a ``FestivalGroupSegment``: the fill takes the
/// segment's corners and the rim only its share (issue #543).
final class UKCardView: UIView {
    /// Where the card's content goes; sits above the fill and under the rim.
    let contentView = UIView()
    private let tint: UIView
    #if DEBUG
    private let blurDebugSurface: UKCardBlurDebugSurface?
    #endif
    private let rim = UKRimView()
    private var observer: UKAccessibilityObserver?

    /// Corner radius (the whole card's, for a segment).
    var cornerRadius: CGFloat { didSet { applyShape() } }
    /// The row's segment of a group card, or nil for a whole card.
    var segment: FestivalGroupSegment? { didSet { applyShape() } }
    /// A capsule card (floating controls and pills, ``View/festivalCardCapsule()``).
    var isCapsule: Bool { didSet { applyShape() } }
    /// Clips ``contentView`` to the card's corners (flush rows in a group card).
    var clipsContent = false { didSet { contentView.clipsToBounds = clipsContent; applyShape() } }
    /// Restrains the rim's top-light gradient to the first row of a multi-row group.
    var rimTopGradientHeight: CGFloat? {
        get { rim.topGradientHeight }
        set { rim.topGradientHeight = newValue }
    }
    private var fillView: UIView {
        #if DEBUG
        if let blurDebugSurface { return blurDebugSurface }
        #endif
        return tint
    }

    /// Creates a card.
    ///
    /// - Parameters:
    ///   - cornerRadius: Continuous corner radius.
    ///   - segment: The row's segment of a group card, or nil.
    ///   - capsule: Draw a capsule instead of a rounded rectangle.
    init(cornerRadius: CGFloat = 16, segment: FestivalGroupSegment? = nil, capsule: Bool = false) {
        self.cornerRadius = cornerRadius
        self.segment = segment
        self.isCapsule = capsule
        #if DEBUG
        let blurDebugSurface = DebugAnimationOverride.cardBlur ? UKCardBlurDebugSurface() : nil
        self.blurDebugSurface = blurDebugSurface
        tint = blurDebugSurface?.tint ?? UIView()
        #else
        tint = UIView()
        #endif
        super.init(frame: .zero)
        fillView.isUserInteractionEnabled = false
        fillView.clipsToBounds = true
        fillView.layer.cornerCurve = .continuous
        for view in [fillView, contentView, rim] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        contentView.layer.cornerCurve = .continuous
        NSLayoutConstraint.activate(
            [fillView, contentView, rim].flatMap { view in
                [view.leadingAnchor.constraint(equalTo: leadingAnchor), view.trailingAnchor.constraint(equalTo: trailingAnchor),
                 view.topAnchor.constraint(equalTo: topAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor)]
            }
        )
        observer = UKAccessibilityObserver { [weak self] in self?.applySurface() }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (self: UKCardView, _) in self.applySurface() }
        translatesAutoresizingMaskIntoConstraints = false
        applyShape()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if isCapsule {
            let radius = min(bounds.width, bounds.height) / 2
            fillView.layer.cornerRadius = radius
            contentView.layer.cornerRadius = radius
        }
    }

    // MARK: Look

    private func applyShape() {
        let corners: CACornerMask
        let first = segment?.isFirst ?? true
        let last = segment?.isLast ?? true
        var mask: CACornerMask = []
        if first { mask.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
        if last { mask.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
        corners = mask
        fillView.layer.maskedCorners = corners
        contentView.layer.maskedCorners = corners
        if !isCapsule {
            fillView.layer.cornerRadius = cornerRadius
            contentView.layer.cornerRadius = clipsContent ? cornerRadius : 0
        }
        rim.isCapsule = isCapsule
        rim.cornerRadius = cornerRadius
        if segment != nil {
            let overhang = cornerRadius + 2
            rim.overhang = (first ? 0 : overhang, last ? 0 : overhang)
        } else {
            rim.overhang = (0, 0)
        }
        applySurface()
        setNeedsLayout()
    }

    private func applySurface() {
        applySurface(increasedContrast: UKAccessibility.systemIncreasedContrast(traitCollection))
    }

    /// Applies the resolved translucent or opaque card state.
    ///
    /// - Parameter increasedContrast: System Increase Contrast is on; the card remains
    ///   translucent and strengthens its tint.
    func applySurface(increasedContrast: Bool) {
        let opaque = UKAccessibility.cardIsOpaque
        #if DEBUG
        blurDebugSurface?.setBlurEnabled(!opaque)
        #endif
        if opaque {
            tint.backgroundColor = BrandUIColors.cardBackground
            rim.setColors(top: BrandUIColors.borderSubtle, bottom: BrandUIColors.borderSubtle)
        } else if FestivalGlassSurface.glassAvailable {
            tint.backgroundColor = UKCardView.tint(increasedContrast: increasedContrast)
            if segment == nil || segment?.isFirst == true {
                rim.setColors(
                    top: UIColor.white.withAlphaComponent(RowCardStyle.rimTopOpacity),
                    bottom: UIColor.white.withAlphaComponent(RowCardStyle.rimBottomOpacity)
                )
            } else {
                let end = UIColor.white.withAlphaComponent(RowCardStyle.rimBottomOpacity)
                rim.setColors(top: end, bottom: end)
            }
        } else {
            tint.backgroundColor = BrandUIColors.surfaceFrosted
            rim.setColors(top: BrandUIColors.glassBorder, bottom: BrandUIColors.glassBorder)
        }
    }

    /// The iOS translucent tint (``RowCardStyle/tint(increasedContrast:)``).
    ///
    /// - Parameter increasedContrast: System Increase Contrast is on.
    static func tint(increasedContrast: Bool) -> UIColor {
        let rgb = RowCardStyle.tintRGB
        return UIColor(
            red: rgb.red, green: rgb.green, blue: rgb.blue,
            alpha: increasedContrast ? RowCardStyle.contrastTintOpacity : RowCardStyle.baseTintOpacity
        )
    }

    // MARK: Convenience

    /// Pins `view` inside ``contentView`` with insets.
    ///
    /// - Parameters:
    ///   - view: The content.
    ///   - insets: Padding on each side.
    func embed(_ view: UIView, insets: UIEdgeInsets = .zero) {
        view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: insets.left),
            view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -insets.right),
            view.topAnchor.constraint(equalTo: contentView.topAnchor, constant: insets.top),
            view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -insets.bottom),
        ])
    }
}
#endif
