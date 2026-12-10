#if os(iOS)
import FestivalCore
import FestivalDesign
import SwiftUI
import UIKit

/// One guide-local capsule tone. Shop cases map to the production Shop status tokens;
/// profile selection is deliberately not a new Shop state.
enum PillSpecimenTone: Equatable, Sendable {
    case inShop
    case new
    case leaving
    case selectProfile

    var label: String {
        self == .selectProfile ? ProfileIdentityAction.select.shortTitle : "Item Shop"
    }

    var systemImage: String {
        self == .selectProfile ? ProfileIdentityAction.select.systemImage : "bag"
    }

    var target: Color {
        switch self {
        case .inShop: ShopStatusTone.inShop.target
        case .new: ShopStatusTone.new.target
        case .leaving: ShopStatusTone.leaving.target
        case .selectProfile: Color(BrandUIColors.accentPurple)
        }
    }

    var ukTarget: UIColor {
        switch self {
        case .inShop: ShopStatusTone.inShop.ukTarget
        case .new: ShopStatusTone.new.ukTarget
        case .leaving: ShopStatusTone.leaving.ukTarget
        case .selectProfile: BrandUIColors.accentPurple
        }
    }

    var hasWidePreset: Bool { self != .selectProfile }
}

/// Measured capsule variants used by the Song Info Item Shop specimens.
enum PillSpecimenVariant: Equatable {
    case wide
    case small
    case smallWrapped
    case smallStacked
}

/// Intrinsic capsule fit rules shared by all three Song Info Shop lessons.
enum PillSpecimenGeometry {
    /// Scaled square reserved for the specimen's symbol at one Dynamic Type category.
    static func glyphSize(
        variant: PillSpecimenVariant, traits: UITraitCollection,
        tone: PillSpecimenTone = .inShop
    ) -> CGFloat {
        let wide = variant == .wide && tone.hasWidePreset
        return UKFont.scaled(wide ? 28 : 16, relativeTo: wide ? .title1 : .caption1, traits: traits)
    }

    /// Chooses wide, small or wrapped specimens with four-point stage clearance.
    static func variant(
        stage: CGSize, wideOneLine: CGSize, smallOneLine: CGSize, smallWrapped: CGSize
    ) -> PillSpecimenVariant {
        let clearance: CGFloat = 8
        if fits(wideOneLine, in: stage, clearance: clearance) { return .wide }
        if fits(smallOneLine, in: stage, clearance: clearance) { return .small }
        if fits(smallWrapped, in: stage, clearance: clearance) { return .smallWrapped }
        return .smallStacked
    }

    /// Measures the capsule at a candidate width without applying a transform.
    static func size(
        variant: PillSpecimenVariant, availableWidth: CGFloat, text: String,
        traits: UITraitCollection = .current, tone: PillSpecimenTone = .inShop
    ) -> CGSize {
        var result = CGSize.zero
        traits.performAsCurrent {
            let wide = variant == .wide && tone.hasWidePreset
            let font = UKFont.font(wide ? .title1 : .caption1, weight: .semibold)
            let glyph = glyphSize(variant: variant, traits: traits, tone: tone)
            let gap: CGFloat = wide ? 10 : tone == .selectProfile ? 8 : 4
            let leading: CGFloat = wide ? 36 : 10
            let trailing: CGFloat = wide ? 48 : tone == .selectProfile ? 12 : 10
            let minimumHeight: CGFloat = wide ? 72 : 48
            let natural = ceil((text as NSString).size(withAttributes: [.font: font]).width)
            let stacked = variant == .smallStacked
            if stacked {
                let width = min(max(48, availableWidth), leading + trailing + natural)
                let labelHeight = ceil(
                    (text as NSString).boundingRect(
                        with: CGSize(width: max(1, width - leading - trailing), height: .greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: [.font: font], context: nil
                    ).height
                )
                result = CGSize(width: width, height: max(minimumHeight, 8 + glyph + gap + labelHeight + 8))
                return
            }
            if variant == .smallWrapped {
                let width = max(48, availableWidth)
                let labelWidth = max(1, width - leading - trailing - glyph - gap)
                let labelHeight = ceil(
                    (text as NSString).boundingRect(
                        with: CGSize(width: labelWidth, height: .greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: [.font: font], context: nil
                    ).height
                )
                result = CGSize(width: width, height: max(minimumHeight, max(glyph, labelHeight) + 16))
                return
            }
            result = CGSize(
                width: ceil(leading + glyph + gap + natural + trailing),
                height: max(minimumHeight, ceil(font.lineHeight) + (wide ? 20 : 16))
            )
        }
        return result
    }

    private static func fits(_ size: CGSize, in stage: CGSize, clearance: CGFloat) -> Bool {
        size.width + clearance <= stage.width && size.height + clearance <= stage.height
    }
}

/// White/black foreground choice for the composited specimen fill.
enum PillSpecimenForeground {
    static let crossoverLuminance = 0.1791

    /// Whether the foreground uses black at one sample of the 0...0.8 tone overlay.
    static func usesDark(_ tone: PillSpecimenTone, overlayAlpha alpha: Double) -> Bool {
        luminance(composite(tone: tone, alpha: min(ShopStatusTone.peakOpacity, max(0, alpha))))
            > crossoverLuminance
    }

    /// Maximum WCAG contrast of the black/white label against one sample.
    static func contrast(_ tone: PillSpecimenTone, overlayAlpha alpha: Double) -> Double {
        let value = luminance(composite(tone: tone, alpha: min(ShopStatusTone.peakOpacity, max(0, alpha))))
        return max(1.05 / (value + 0.05), (value + 0.05) / 0.05)
    }

    private static func composite(tone: PillSpecimenTone, alpha: Double) -> (Double, Double, Double) {
        let base = ShopStatusTone.ukBase.rgb
        let target = tone.ukTarget.rgb
        return (
            base.0 * (1 - alpha) + target.0 * alpha,
            base.1 * (1 - alpha) + target.1 * alpha,
            base.2 * (1 - alpha) + target.2 * alpha
        )
    }

    private static func luminance(_ rgb: (Double, Double, Double)) -> Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.0) + 0.7152 * linear(rgb.1) + 0.0722 * linear(rgb.2)
    }
}

/// The web's eased 3 s guide pulse, distinct from the production raised cosine.
enum PillSpecimenCurve {
    /// Alpha at one guide-cycle sample.
    static func alpha(at seconds: Double) -> Double {
        let period = ShopStatusTone.period
        let phase = seconds.truncatingRemainder(dividingBy: period)
        let normalized = phase < 0 ? phase + period : phase
        let half = period / 2
        let progress = normalized <= half ? normalized / half : (period - normalized) / half
        return cssEaseInOut(progress) * ShopStatusTone.peakOpacity
    }

    private static func cssEaseInOut(_ x: Double) -> Double {
        guard x > 0, x < 1 else { return min(1, max(0, x)) }
        var low = 0.0
        var high = 1.0
        for _ in 0..<16 {
            let mid = (low + high) / 2
            if bezier(mid).x < x { low = mid } else { high = mid }
        }
        return bezier((low + high) / 2).y
    }

    private static func bezier(_ time: Double) -> (x: Double, y: Double) {
        let inverse = 1 - time
        let x1 = 0.42
        let y1 = 0.0
        let x2 = 0.58
        let y2 = 1.0
        let x = 3 * inverse * inverse * time * x1 + 3 * inverse * time * time * x2 + time * time * time
        let y = 3 * inverse * inverse * time * y1 + 3 * inverse * time * time * y2 + time * time * time
        return (x, y)
    }
}

/// One inert, session-free capsule shared by Song Info and Statistics profile selection.
final class UKFirstRunPillSpecimen: UIView, UKFirstRunDemoHosting {
    private let tone: PillSpecimenTone
    private let slideID: String
    private let canvas = UIView()
    private let card = UKCardView(cornerRadius: 36, capsule: true)
    private let pulse = ShopPulseView()
    private let pulseAlias = UIView()
    private let lightStack = UIStackView()
    private let darkStack = UIStackView()
    private let lightLabel: UKLabel
    private let darkLabel: UKLabel
    private let lightIcon: UIImageView
    private let darkIcon: UIImageView
    private var iconSizeConstraints: [NSLayoutConstraint] = []
    private var stage = FirstRunStage(size: .zero, isSplit: false, reduceMotion: false)
    private var variant = PillSpecimenVariant.wide
    private var active = false
    private var origin: CFTimeInterval?
    private var accessibilityObserver: UKAccessibilityObserver?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// Creates a tone-specific lesson specimen.
    init(tone: PillSpecimenTone, slideID: String) {
        self.tone = tone
        self.slideID = slideID
        lightLabel = UKLabel(tone.label, style: .caption1, weight: .semibold, alignment: .center)
        darkLabel = UKLabel(tone.label, style: .caption1, weight: .semibold, alignment: .center)
        lightIcon = UIImageView(image: UIImage(systemName: tone.systemImage))
        darkIcon = UIImageView(image: UIImage(systemName: tone.systemImage))
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "fst.first-run.demo.\(slideID)"
        canvas.accessibilityIdentifier = "fst.first-run.demo.\(slideID).canvas"
        canvas.isUserInteractionEnabled = false
        canvas.isAccessibilityElement = false
        canvas.translatesAutoresizingMaskIntoConstraints = false
        card.clipsContent = true
        card.translatesAutoresizingMaskIntoConstraints = true
        card.contentView.backgroundColor = ShopStatusTone.ukBase
        card.accessibilityIdentifier = "fst.first-run.demo.\(slideID).pill"
        pulse.accessibilityIdentifier = "fst.first-run.demo.\(slideID).pill.fill"
        pulseAlias.accessibilityIdentifier = "fst.first-run.demo.\(slideID).pill.pulse"
        pulseAlias.isUserInteractionEnabled = false
        pulseAlias.isAccessibilityElement = false
        pulseAlias.translatesAutoresizingMaskIntoConstraints = false
        addSubview(canvas)
        canvas.addSubview(card)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: trailingAnchor),
            canvas.topAnchor.constraint(equalTo: topAnchor),
            canvas.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        card.contentView.addSubview(pulse)
        pulse.addSubview(pulseAlias)
        pulse.translatesAutoresizingMaskIntoConstraints = false
        pulse.ukPin(to: card.contentView)
        pulseAlias.ukPin(to: pulse)
        configureForeground(lightStack, label: lightLabel, icon: lightIcon, color: .white)
        configureForeground(darkStack, label: darkLabel, icon: darkIcon, color: .black)
        lightLabel.accessibilityIdentifier = "fst.first-run.demo.\(slideID).pill.label"
        darkStack.accessibilityIdentifier = "fst.first-run.demo.\(slideID).pill.fg-dark"
        card.contentView.addSubview(lightStack)
        card.contentView.addSubview(darkStack)
        for stack in [lightStack, darkStack] {
            stack.translatesAutoresizingMaskIntoConstraints = true
            stack.alignment = .center
            stack.distribution = .fill
        }
        lightLabel.isAccessibilityElement = false
        darkLabel.isAccessibilityElement = false
        accessibilityObserver = UKAccessibilityObserver { [weak self] in self?.refreshPulse() }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: UKFirstRunPillSpecimen, _) in
            self.applyVariant()
        }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let scene = notification.object as? UIScene else { return }
                MainActor.assumeIsolated {
                    guard let self, let ownScene = self.window?.windowScene,
                          ObjectIdentifier(scene) == ObjectIdentifier(ownScene) else { return }
                    self.refreshPulse(sceneActive: name == UIScene.didActivateNotification)
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { sceneObservers.forEach(NotificationCenter.default.removeObserver) }

    static func firstRunDemoMetrics(for traits: UITraitCollection) -> FirstRunDemoMetrics {
        let size = PillSpecimenGeometry.size(
            variant: .small, availableWidth: 320, text: "Item Shop", traits: traits
        )
        return FirstRunDemoMetrics(
            minimumHeight: size.height + 8, preferredHeight: 300, fit: .reflow
        )
    }

    var firstRunDemoMetrics: FirstRunDemoMetrics {
        Self.firstRunDemoMetrics(for: traitCollection)
    }

    func firstRunDemoAvailableSizeDidChange(_ stage: FirstRunStage) {
        self.stage = stage
        if origin == nil { origin = CACurrentMediaTime() }
        applyVariant()
        refreshPulse()
    }

    func firstRunDemoSetActive(_ active: Bool, animated: Bool) {
        if !active, self.active {
            let opacity = darkStack.layer.presentation()?.opacity ?? darkStack.layer.opacity
            darkStack.layer.removeAnimation(forKey: "foreground")
            darkStack.layer.opacity = opacity
            pulse.freezePresentation()
        }
        self.active = active
        if active { refreshPulse() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshPulse()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyVariant()
    }

    private func configureForeground(
        _ stack: UIStackView, label: UKLabel, icon: UIImageView, color: UIColor
    ) {
        icon.tintColor = color
        icon.contentMode = .center
        icon.translatesAutoresizingMaskIntoConstraints = false
        let width = icon.widthAnchor.constraint(equalToConstant: 28)
        let height = icon.heightAnchor.constraint(equalToConstant: 28)
        NSLayoutConstraint.activate([width, height])
        iconSizeConstraints.append(contentsOf: [width, height])
        label.textColor = color
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(label)
        icon.isAccessibilityElement = false
        label.isAccessibilityElement = false
        stack.isAccessibilityElement = false
    }

    private func applyVariant() {
        guard stage.size.width > 0, stage.size.height > 0 else { return }
        let wide = PillSpecimenGeometry.size(
            variant: .wide, availableWidth: stage.size.width - 8, text: tone.label,
            traits: traitCollection, tone: tone
        )
        let small = PillSpecimenGeometry.size(
            variant: .small, availableWidth: stage.size.width - 8, text: tone.label,
            traits: traitCollection, tone: tone
        )
        let wrapped = PillSpecimenGeometry.size(
            variant: .smallWrapped, availableWidth: stage.size.width - 8, text: tone.label,
            traits: traitCollection, tone: tone
        )
        variant = PillSpecimenGeometry.variant(
            stage: stage.size, wideOneLine: wide, smallOneLine: small, smallWrapped: wrapped
        )
        let size = PillSpecimenGeometry.size(
            variant: variant, availableWidth: stage.size.width - 8, text: tone.label,
            traits: traitCollection, tone: tone
        )
        let origin = CGPoint(
            x: round((stage.size.width - size.width) * UIScreen.main.scale / 2) / UIScreen.main.scale,
            y: round((stage.size.height - size.height) * UIScreen.main.scale / 2) / UIScreen.main.scale
        )
        card.frame = CGRect(origin: origin, size: size)
        card.layoutIfNeeded()
        for stack in [lightStack, darkStack] { stack.frame = card.contentView.bounds }
        let usesWide = variant == .wide && tone.hasWidePreset
        let textStyle: UIFont.TextStyle = usesWide ? .title1 : .caption1
        let glyphSize = PillSpecimenGeometry.glyphSize(
            variant: variant, traits: traitCollection, tone: tone
        )
        let stackGap: CGFloat = usesWide ? 10 : tone == .selectProfile ? 8 : 4
        let isStacked = variant == .smallStacked
        for icon in [lightIcon, darkIcon] {
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(
                font: UKFont.font(textStyle, weight: .semibold), scale: .medium
            )
        }
        iconSizeConstraints.forEach { $0.constant = glyphSize }
        for label in [lightLabel, darkLabel] {
            label.font = UKFont.font(textStyle, weight: .semibold)
        }
        for stack in [lightStack, darkStack] {
            stack.axis = isStacked ? .vertical : .horizontal
            stack.spacing = stackGap
            stack.layoutMargins = UIEdgeInsets(
                top: usesWide ? 10 : 8, left: usesWide ? 36 : 10,
                bottom: usesWide ? 10 : 8,
                right: usesWide ? 48 : tone == .selectProfile ? 12 : 10
            )
            stack.isLayoutMarginsRelativeArrangement = true
            stack.layoutIfNeeded()
        }
        pulse.accessibilityValue = isPulsing ? "live" : "still"
        card.setNeedsLayout()
        pulse.setNeedsLayout()
    }

    private var isPulsing: Bool {
        active && window?.windowScene?.activationState == .foregroundActive
            && !stage.reduceMotion && !UKAccessibility.reduceMotion
            && !DebugAnimationOverride.stillBackground && !UKAccessibility.cardIsOpaque
    }

    private func refreshPulse(sceneActive: Bool? = nil) {
        guard origin != nil else { return }
        let foreground = sceneActive ?? (window?.windowScene?.activationState == .foregroundActive)
        let running = active && foreground && !stage.reduceMotion && !UKAccessibility.reduceMotion
            && !DebugAnimationOverride.stillBackground && !UKAccessibility.cardIsOpaque
        let pulseLayer = ShopPulseLayer(
            shape: .capsuleFill, color: tone.target, period: ShopStatusTone.period,
            restingOpacity: ShopStatusTone.peakOpacity, running: running,
            origin: origin
        ) { PillSpecimenCurve.alpha(at: $0) }
        pulse.apply(pulseLayer, color: tone.ukTarget.cgColor)
        let darkAtPeak = PillSpecimenForeground.usesDark(tone, overlayAlpha: ShopStatusTone.peakOpacity)
        darkStack.layer.removeAnimation(forKey: "foreground")
        if running, let origin {
            let frames = ShopPulseClock.keyframes(period: ShopStatusTone.period) {
                PillSpecimenForeground.usesDark(tone, overlayAlpha: PillSpecimenCurve.alpha(at: $0)) ? 1 : 0
            }
            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = frames.map { NSNumber(value: $0) }
            animation.calculationMode = .discrete
            animation.duration = ShopStatusTone.period
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.beginTime = origin
            animation.preferredFrameRateRange = CAFrameRateRange(
                minimum: 10, maximum: ShopPulseClock.framesPerSecond,
                preferred: ShopPulseClock.framesPerSecond
            )
            darkStack.layer.opacity = Float(frames[0])
            darkStack.layer.add(animation, forKey: "foreground")
        } else {
            darkStack.layer.opacity = darkAtPeak ? 1 : 0
        }
        pulse.accessibilityValue = running ? "live" : "still"
    }
}

private extension UIColor {
    var rgb: (Double, Double, Double) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (red, green, blue)
    }
}

#endif
