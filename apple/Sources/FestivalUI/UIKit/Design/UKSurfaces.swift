#if os(iOS)
import FestivalDesign
import UIKit

// MARK: - Rim

/// A card's 1 pt rim: one bordered layer in one colour. It is decorative and
/// non-interactive.
///
/// Owner, 2026-11-27: the rim is a solid colour, not the top-lit gradient the SwiftUI
/// card draws. The gradient needed a mask, which costs the render server an off-screen
/// pass per card (6–8 points of GPU while scrolling Rankings and Profile on the iPhone
/// Duo); a plain border costs nothing extra.
final class UKRimView: UIView {
    private let ring = CALayer()
    /// Corner radius; ignored while ``isCapsule``.
    var cornerRadius: CGFloat = 16 { didSet { setNeedsLayout() } }
    /// Whether the radius is half the shorter side.
    var isCapsule = false { didSet { setNeedsLayout() } }
    /// How far the border extends past the top and bottom edges, so a group card's inner
    /// edges draw no line (`FestivalSegmentRim`).
    var overhang: (top: CGFloat, bottom: CGFloat) = (0, 0) { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        ring.borderWidth = 1
        ring.cornerCurve = .continuous
        layer.addSublayer(ring)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The rim's colour.
    var color: UIColor = .white {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ring.borderColor = color.cgColor
            CATransaction.commit()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frame = CGRect(
            x: 0, y: -overhang.top, width: bounds.width, height: bounds.height + overhang.top + overhang.bottom
        )
        let radius = isCapsule ? min(frame.width, frame.height) / 2 : cornerRadius
        guard ring.frame != frame || ring.cornerRadius != radius else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = frame
        ring.cornerRadius = radius
        CATransaction.commit()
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
    private let tint = UIView()
    private let rim = UKRimView()
    private var observer: UKAccessibilityObserver?
    nonisolated(unsafe) private var opacityObserver: NSObjectProtocol?
    #if DEBUG
    /// Layout passes observed by the UIKit performance test; absent in Release.
    private(set) var surfaceLayoutCount = 0
    #endif
    private lazy var tintFade = UKEdgeFadeMask(view: tint)
    private lazy var rimFade = UKEdgeFadeMask(view: rim)

    /// Corner radius (the whole card's, for a segment).
    var cornerRadius: CGFloat { didSet { applyShape() } }
    /// The row's segment of a group card, or nil for a whole card.
    var segment: FestivalGroupSegment? { didSet { applyShape() } }
    /// A capsule card (floating controls and pills, ``View/festivalCardCapsule()``).
    var isCapsule: Bool { didSet { applyShape() } }
    /// Clips ``contentView`` to the card's corners (flush rows in a group card).
    var clipsContent = false { didSet { contentView.clipsToBounds = clipsContent; applyShape() } }
    /// Fades only the card material and rim, leaving row entrances independently animated.
    var surfaceAlpha: CGFloat {
        get { tint.alpha }
        set {
            let alpha = min(1, max(0, newValue))
            tint.alpha = alpha
            rim.alpha = alpha
        }
    }
    /// Material-only entrance targets; changing their alpha never fades or moves card content.
    var materialEntranceViews: [UIView] { [tint, rim] }
    /// Fades only the card's fill and rim from clear at the top; content stays opaque.
    var surfaceTopFade: CGFloat? {
        didSet { updateSurfaceFade() }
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
        super.init(frame: .zero)
        tint.isUserInteractionEnabled = false
        tint.clipsToBounds = true
        tint.layer.cornerCurve = .continuous
        for view in [tint, contentView, rim] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        contentView.layer.cornerCurve = .continuous
        NSLayoutConstraint.activate(
            [tint, contentView, rim].flatMap { view in
                [view.leadingAnchor.constraint(equalTo: leadingAnchor), view.trailingAnchor.constraint(equalTo: trailingAnchor),
                 view.topAnchor.constraint(equalTo: topAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor)]
            }
        )
        observer = UKAccessibilityObserver { [weak self] in self?.applySurface() }
        opacityObserver = NotificationCenter.default.addObserver(
            forName: UKCardOpacity.liveDidChange, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.applySurface() } }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (self: UKCardView, _) in self.applySurface() }
        translatesAutoresizingMaskIntoConstraints = false
        applyShape()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { if let opacityObserver { NotificationCenter.default.removeObserver(opacityObserver) } }

    override func layoutSubviews() {
        super.layoutSubviews()
        #if DEBUG
        surfaceLayoutCount += 1
        #endif
        if isCapsule {
            let radius = min(bounds.width, bounds.height) / 2
            tint.layer.cornerRadius = radius
            contentView.layer.cornerRadius = radius
        }
        updateSurfaceFade()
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
        tint.layer.maskedCorners = corners
        contentView.layer.maskedCorners = corners
        if !isCapsule {
            tint.layer.cornerRadius = cornerRadius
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

    private func updateSurfaceFade() {
        guard let height = surfaceTopFade, height > 0, bounds.height > 0 else {
            tintFade.remove()
            rimFade.remove()
            return
        }
        tintFade.apply(stops: [(0, 0), (height, 1)])
        rimFade.apply(stops: [(0, 0), (height, 1)])
        tintFade.layout()
        rimFade.layout()
    }

    /// Applies the resolved translucent or opaque card state.
    ///
    /// - Parameter increasedContrast: System Increase Contrast is on; the card remains
    ///   translucent and strengthens its tint.
    func applySurface(increasedContrast: Bool) {
        let surface = Self.resolve(increasedContrast: increasedContrast, normalized: UKCardOpacity.effective)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tint.backgroundColor = Self.fill(surface)
        rim.color = Self.rim(surface.rim)
        CATransaction.commit()
    }

    /// The mounted card's resolved surface state for the given trait collection.
    static func resolvedSurface(_ traits: UITraitCollection) -> CardBackgroundOpacity.Surface {
        resolve(increasedContrast: UKAccessibility.systemIncreasedContrast(traits), normalized: UKCardOpacity.effective)
    }

    /// The mounted card's current fill, also used by a lifted reorder row.
    static func currentFill(_ traits: UITraitCollection) -> UIColor {
        fill(resolvedSurface(traits))
    }

    private static func resolve(increasedContrast: Bool, normalized: Double) -> CardBackgroundOpacity.Surface {
        CardBackgroundOpacity.resolve(
            normalized: normalized,
            systemReduceTransparency: UKAccessibility.systemReduceTransparency,
            lessTransparency: UKAccessibility.lessTransparency, moreContrast: UKAccessibility.moreContrast,
            systemIncreasedContrast: increasedContrast, glassAvailable: FestivalGlassSurface.glassAvailable
        )
    }

    private static func fill(_ surface: CardBackgroundOpacity.Surface) -> UIColor {
        switch surface.fill {
        case .cardBackground: return BrandUIColors.cardBackground
        case .glassTint:
            let rgb = RowCardStyle.tintRGB
            return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: surface.alpha)
        case .surfaceFrosted: return BrandUIColors.surfaceFrosted.withAlphaComponent(surface.alpha)
        }
    }

    private static func rim(_ rim: CardBackgroundOpacity.Rim) -> UIColor {
        switch rim {
        case .borderSubtle: return BrandUIColors.borderSubtle
        case .card: return rimColor
        case .glassBorder: return BrandUIColors.glassBorder
        }
    }

    /// The translucent card's rim: white midway between the SwiftUI gradient's top
    /// (``RowCardStyle/rimTopOpacity``) and bottom (``RowCardStyle/rimBottomOpacity``).
    /// One colour for whole cards and for every row of a group card.
    static let rimColor = UIColor.white.withAlphaComponent(
        (RowCardStyle.rimTopOpacity + RowCardStyle.rimBottomOpacity) / 2
    )

    /// The iOS translucent tint (``RowCardStyle/tint(increasedContrast:)``).
    ///
    /// - Parameter increasedContrast: System Increase Contrast is on.
    static func tint(increasedContrast: Bool) -> UIColor {
        let rgb = RowCardStyle.tintRGB
        let alpha = increasedContrast ? RowCardStyle.contrastTintOpacity : RowCardStyle.baseTintOpacity
        return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: alpha)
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
