#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Shop status colours

extension ShopStatusTone {
    /// The tone's peak fill (``ShopStatusTone/target``) as a UIKit colour.
    var ukTarget: UIColor {
        switch self {
        case .inShop: BrandUIColors.statusGreenStroke
        case .new: BrandUIColors.goldStroke
        case .leaving: UIColor(red: 239 / 255, green: 68 / 255, blue: 68 / 255, alpha: 1)
        }
    }

    /// The web's resting fill, `rgb(18 24 38 / 96%)` (``ShopStatusTone/base``).
    static var ukBase: UIColor { UIColor(red: 18 / 255, green: 24 / 255, blue: 38 / 255, alpha: 0.96) }
}

// MARK: - Breathing glyph

/// The Item Shop action's breathing circle (``SongDetailShopGlyph``): a `bag` symbol on the
/// resting fill, with the status colour breathing over it (opacity 0 to 0.8 and back over
/// three seconds, rendered by Core Animation). Still, at the peak fill, under Reduce Motion
/// (system or in-app), in an inactive scene and with `FST_DEBUG_STILL_BACKGROUND`.
final class UKShopBreathingGlyphView: UIView {
    private static let fixedDiameter: CGFloat = 34
    private let status = ShopPulseView()
    private let icon = UIImageView(image: UIImage(systemName: "bag"))
    private let tone: ShopStatusTone
    private let limitsSymbolSize: Bool
    private var widthConstraint: NSLayoutConstraint?
    private var heightConstraint: NSLayoutConstraint?
    private var symbolPointSizeOverride: CGFloat?
    private var observer: UKAccessibilityObserver?
    nonisolated(unsafe) private var sceneObservers: [NSObjectProtocol] = []

    /// Whether the glyph is permitted to pulse while its window scene is active.
    var allowsMotion = true { didSet { if allowsMotion != oldValue { refresh() } } }

    /// Creates the glyph.
    ///
    /// - Parameters:
    ///   - tone: The song's Shop status.
    ///   - limitsSymbolSize: Match the reusable page-tool row's Dynamic Type cap.
    ///   - diameter: Circle diameter in points when not filling a host button; production uses 34 pt.
    ///   - symbolPointSizeOverride: Fixed symbol size for a showcase, or nil for production Dynamic Type.
    ///   - fillsContainer: When true, stretches to fill its host button instead of pinning
    ///     to a fixed diameter.
    init(
        tone: ShopStatusTone,
        limitsSymbolSize: Bool = false,
        diameter: CGFloat = 34,
        symbolPointSizeOverride: CGFloat? = nil,
        fillsContainer: Bool = false
    ) {
        self.tone = tone
        self.limitsSymbolSize = limitsSymbolSize
        self.symbolPointSizeOverride = symbolPointSizeOverride
        let initialDiameter = fillsContainer ? 0 : diameter
        super.init(frame: CGRect(x: 0, y: 0, width: initialDiameter, height: initialDiameter))
        translatesAutoresizingMaskIntoConstraints = false
        isUserInteractionEnabled = false
        backgroundColor = ShopStatusTone.ukBase
        layer.cornerRadius = initialDiameter / 2
        layer.masksToBounds = true
        ukPin(status)
        icon.tintColor = BrandUIColors.textPrimary
        icon.contentMode = .center
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        var constraints = [
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ]
        if !fillsContainer {
            let width = widthAnchor.constraint(equalToConstant: diameter)
            let height = heightAnchor.constraint(equalToConstant: diameter)
            widthConstraint = width
            heightConstraint = height
            constraints.append(contentsOf: [width, height])
        }
        NSLayoutConstraint.activate(constraints)
        isAccessibilityElement = false
        updateSymbolSize()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (glyph: UKShopBreathingGlyphView, _) in
            glyph.updateSymbolSize()
        }
        observer = UKAccessibilityObserver { [weak self] in self?.refresh() }
        let center = NotificationCenter.default
        sceneObservers = [UIScene.didActivateNotification, UIScene.willDeactivateNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let scene = notification.object as? UIScene else { return }
                let sceneID = ObjectIdentifier(scene)
                MainActor.assumeIsolated {
                    guard let self, let scene = self.window?.windowScene,
                          ObjectIdentifier(scene) == sceneID else { return }
                    self.refresh(sceneActive: name == UIScene.didActivateNotification)
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { sceneObservers.forEach(NotificationCenter.default.removeObserver) }

    /// Resizes a showcase glyph while preserving production Dynamic Type defaults when no symbol size is supplied.
    ///
    /// - Parameters:
    ///   - diameter: New circle diameter in points.
    ///   - symbolPointSize: Fixed showcase symbol size, or nil to restore the production sizing rule.
    func setDiameter(_ diameter: CGFloat, symbolPointSize: CGFloat?) {
        widthConstraint?.constant = diameter
        heightConstraint?.constant = diameter
        layer.cornerRadius = diameter / 2
        symbolPointSizeOverride = symbolPointSize
        updateSymbolSize()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = min(bounds.width, bounds.height) / 2
        if abs(layer.cornerRadius - radius) > 0.01 {
            layer.cornerRadius = radius
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refresh()
    }

    private func updateSymbolSize() {
        let size = symbolPointSizeOverride ?? (
            limitsSymbolSize
                ? UKFloatingPageToolsView.symbolPointSize(for: traitCollection)
                : UIFont.preferredFont(forTextStyle: .body, compatibleWith: traitCollection).pointSize
        )
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: size, weight: .semibold)
    }

    private func refresh(sceneActive: Bool? = nil) {
        let foreground = sceneActive ?? (window?.windowScene?.activationState == .foregroundActive)
        let running = ShopStatusBreathe.animates(
            reduceMotion: UKAccessibility.reduceMotion, sceneActive: allowsMotion && foreground,
            still: DebugAnimationOverride.stillBackground
        )
        let pulse = ShopPulseLayer(
            shape: .disc, color: tone.target, period: ShopStatusTone.period,
            restingOpacity: ShopStatusTone.peakOpacity, running: running
        ) { ShopStatusBreathe.intensity(at: $0, animating: true) * ShopStatusTone.peakOpacity }
        status.apply(pulse, color: tone.ukTarget.cgColor)
    }
}

// MARK: - Shop action

/// Builds Song Detail's Item Shop page tool (``SongDetailScreen/shopAction(_:fillsSlot:)``):
/// an external link to the official Shop page with a spoken status.
@MainActor
enum UKSongDetailShopAction {
    /// The Shop link and its optional live page-tool row glyph.
    ///
    /// - Parameters:
    ///   - tone: Shop status tone, nil when highlighting is off.
    ///   - chrome: The section chrome; a vertical bar routes the tool to the bottom row.
    ///   - floating: Whether the item is hosted in the floating page-tool row.
    ///   - openShop: Presents the current offer.
    /// - Returns: The page tool for the current chrome.
    static func tool(
        tone: ShopStatusTone?, chrome: DeviceLayout.SectionChrome, floating: Bool, openShop: @escaping () -> Void
    ) -> UKPageTool {
        let identifier = "fst.song-detail.shop"
        let image = UIImage(systemName: "bag")
        let open = UIAction(title: "Item Shop", image: image) { _ in openShop() }
        open.accessibilityIdentifier = identifier
        let item: UIBarButtonItem
        let floatingGlyph: UIView?
        if chrome.isVerticalBar || floating {
            item = UIBarButtonItem(title: "Item Shop", image: image, primaryAction: open)
            item.accessibilityLabel = tone.map { "Item Shop, \($0.spokenStatus)" } ?? "Item Shop"
            floatingGlyph = tone.map {
                UKShopBreathingGlyphView(tone: $0, limitsSymbolSize: true, fillsContainer: true)
            }
            item.tintColor = BrandUIColors.textPrimary
        } else {
            item = UKSongDetailShopItemFactory.make(
                tone: tone, chrome: chrome, perform: openShop
            )
            floatingGlyph = nil
        }
        item.menuRepresentation = open
        item.accessibilityTraits = .link
        item.accessibilityIdentifier = identifier
        return UKPageTool(
            order: PageToolOrder.primary, item: item, floatingGlyph: floatingGlyph,
            verticalBarPlacement: .bottomRail, showsTitleInBottomRow: true
        )
    }
}

// MARK: - Shop item

/// Adapts Song Detail's Shop action for a native horizontal or vertical bar.
@MainActor
enum UKSongDetailShopItemFactory {
    /// Builds the installed Shop bar item while retaining the production action's link semantics.
    ///
    /// - Parameters:
    ///   - tone: Shop status tone, nil when highlighting is off.
    ///   - chrome: Current section chrome and native bar axis.
    ///   - perform: Opens the current Shop offer.
    /// - Returns: The non-floating `UIBarButtonItem` for a native root-chrome group.
    static func make(
        tone: ShopStatusTone?,
        chrome: DeviceLayout.SectionChrome,
        perform: @escaping () -> Void
    ) -> UIBarButtonItem {
        let identifier = "fst.song-detail.shop"
        let foreground = tone.map(Self.foreground) ?? BrandUIColors.textPrimary
        let baseImage = UIImage(systemName: "bag")
        let image: UIImage?
        if #available(iOS 26.0, *) {
            image = baseImage?.withTintColor(
                foreground, renderingMode: .alwaysOriginal
            )
        } else {
            image = baseImage
        }
        let action = UIAction(title: "Item Shop", image: chrome.isVerticalBar ? image : nil) { _ in perform() }
        action.accessibilityIdentifier = identifier
        let menuAction = UIAction(title: "Item Shop", image: baseImage) { _ in perform() }
        menuAction.accessibilityIdentifier = identifier
        let item = UIBarButtonItem(
            title: chrome.isVerticalBar ? nil : "Item Shop",
            image: chrome.isVerticalBar ? image : nil,
            primaryAction: action
        )
        item.menuRepresentation = menuAction
        item.accessibilityLabel = tone.map {
            "Item Shop, \($0.spokenStatus)"
        } ?? "Item Shop"
        item.accessibilityTraits = .link
        item.accessibilityIdentifier = identifier
        if #available(iOS 26.0, *) {
            item.sharesBackground = chrome.isVerticalBar
            if let tone {
                item.style = .prominent
                item.tintColor = Self.fill(for: tone)
            } else {
                item.style = .plain
                item.tintColor = BrandUIColors.textPrimary
            }
            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: UKFont.font(.body, weight: .semibold),
                .foregroundColor: foreground,
            ]
            for state in [
                UIControl.State.normal, .highlighted, .disabled, .selected, .focused,
            ] {
                item.setTitleTextAttributes(titleAttributes, for: state)
            }
        } else {
            item.style = .plain
            item.tintColor = tone?.ukBarTint ?? BrandUIColors.textPrimary
        }
        UKRootChrome.applyRailPriority(.songDetailAction, to: item, chrome: chrome)
        return item
    }

    private static func fill(for tone: ShopStatusTone) -> UIColor {
        switch tone {
        case .inShop: BrandUIColors.statusGreenStroke
        case .new: BrandUIColors.goldStroke
        case .leaving: BrandUIColors.statusRed
        }
    }

    private static func foreground(for tone: ShopStatusTone) -> UIColor {
        switch tone {
        case .inShop, .new, .leaving: .white
        }
    }
}

private extension ShopStatusTone {
    var ukBarTint: UIColor {
        switch self {
        case .inShop: BrandUIColors.statusGreen
        case .new: BrandUIColors.gold
        case .leaving: UIColor(red: 239 / 255, green: 68 / 255, blue: 68 / 255, alpha: 1)
        }
    }
}
#endif
