#if os(iOS)
import FestivalDesign
import UIKit

// MARK: - Page tool appearance

/// The app-drawn surface that presents a page tool.
enum UKPageToolSurface: Equatable {
    /// The individual page tool floating above a horizontal tab bar.
    case floating
    /// A page tool sharing the bottom row with Search or Filter.
    case bottomRow
}

/// The shared neutral/default and prominent/non-default appearance for page tools.
@MainActor
enum UKPageToolAppearance {
    private static let accessibilitySearchPointScale: CGFloat = 0.8

    /// Resolves the shared metrics and surface for page tools in this chrome.
    ///
    /// - Parameter chrome: The window's section chrome.
    /// - Returns: One row definition for shell tools and board pagers.
    static func rowStyle(
        for chrome: DeviceLayout.SectionChrome
    ) -> (metrics: PageToolMetrics.Row, surface: UKPageToolSurface) {
        let metrics = PageToolMetrics.row(for: chrome)
        return (metrics, metrics.sharesSearchRow ? .bottomRow : .floating)
    }

    /// Resolves the edge-aware metrics and surface for the unified reusable row.
    ///
    /// - Parameters:
    ///   - chrome: The window's section chrome.
    ///   - edge: The active page-tools row edge.
    ///   - pose: The window's device pose.
    /// - Returns: The row metrics and inactive material for that placement.
    static func rowStyle(
        for chrome: DeviceLayout.SectionChrome,
        edge: PageToolsRowEdge,
        pose: DeviceLayout.Pose
    ) -> (metrics: PageToolMetrics.Row, surface: UKPageToolSurface) {
        if chrome.isVerticalBar {
            return (PageToolMetrics.row(for: chrome), .bottomRow)
        }
        if edge == .top || (edge == .bottom && pose == .standard) {
            return (
                PageToolMetrics.Row(
                    controlHeight: 44,
                    spacing: 8,
                    sharesSearchRow: false
                ),
                .bottomRow
            )
        }
        return (
            PageToolMetrics.Row(
                controlHeight: 44,
                spacing: 10,
                sharesSearchRow: false
            ),
            .floating
        )
    }

    /// Applies a stateful page tool's bar-item presentation.
    ///
    /// - Parameters:
    ///   - active: Whether the applied choice differs from the page's Reset/default.
    ///   - item: The item to style.
    static func apply(active: Bool, to item: UIBarButtonItem) {
        if #available(iOS 26.0, *) {
            item.style = active ? .prominent : .plain
            item.tintColor = active ? UKAccentText.prominentFill : nil
        } else {
            item.style = .plain
            item.tintColor = active ? UKAccentText.blue : nil
        }
        if active {
            item.accessibilityTraits.insert(.selected)
        } else {
            item.accessibilityTraits.subtract(.selected)
        }
    }

    /// Whether an item carries the shared active state.
    ///
    /// - Parameter item: The styled item.
    /// - Returns: True when the item is selected in the accessibility tree.
    static func isActive(_ item: UIBarButtonItem) -> Bool {
        item.accessibilityTraits.contains(.selected)
    }

    /// Whether a bar item is a non-selected primary action.
    ///
    /// - Parameter item: The item styled for the native bar.
    /// - Returns: True for an iOS 26+ prominent bar item.
    static func isProminent(_ item: UIBarButtonItem) -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        return item.style == .prominent
    }

    /// The system search field's Body-font symbol metric, shared with its companions.
    ///
    /// - Parameter traits: The field's current Dynamic Type traits.
    /// - Returns: A symbol configuration that follows the search text's Body font.
    static func searchGlyphConfiguration(
        for traits: UITraitCollection
    ) -> UIImage.SymbolConfiguration {
        let preferred = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let pointSize: CGFloat
        if traits.preferredContentSizeCategory.isAccessibilityCategory {
            let standard = UIFont.preferredFont(
                forTextStyle: .body,
                compatibleWith: UITraitCollection(
                    preferredContentSizeCategory: .large
                )
            )
            pointSize = standard.pointSize * Self.accessibilitySearchPointScale
        } else {
            pointSize = preferred.pointSize
        }
        let font = preferred.withSize(pointSize)
        return UIImage.SymbolConfiguration(font: font, scale: .medium)
    }

    /// Builds the capsule configuration for an app-drawn page tool.
    ///
    /// - Parameters:
    ///   - active: Whether the applied choice differs from Reset/default.
    ///   - surface: The floating or bottom-row placement.
    ///   - title: Visible title, or `nil` for an icon-only tool.
    ///   - image: The tool's glyph.
    ///   - symbolConfiguration: The glyph's preferred symbol metrics.
    ///   - traits: The button's current accessibility and material traits.
    ///   - prominent: Whether this is a non-selected primary action.
    ///   - enabled: Whether the control is currently available.
    /// - Returns: The correctly materialized button configuration.
    static func configuration(
        active: Bool,
        surface: UKPageToolSurface,
        title: String?,
        image: UIImage?,
        symbolConfiguration: UIImage.SymbolConfiguration?,
        traits: UITraitCollection,
        prominent: Bool = false,
        enabled: Bool = true
    ) -> UIButton.Configuration {
        let accented = active || prominent
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *), UKAccessibility.glassSurface(traits) == .glass {
            switch (surface, accented) {
            case (.bottomRow, false): configuration = .clearGlass()
            case (.floating, false): configuration = .glass()
            case (_, true):
                configuration = .prominentGlass()
                configuration.baseBackgroundColor = UKAccentText.prominentFill
            }
        } else {
            configuration = .filled()
            configuration.baseBackgroundColor = accented
                ? UKAccentText.prominentFill : BrandUIColors.cardBackground
            configuration.background.strokeColor = BrandUIColors.borderSubtle
            configuration.background.strokeWidth = 1
        }
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = enabled
            ? BrandUIColors.textPrimary
            : BrandUIColors.textDisabled
        configuration.image = image
        configuration.preferredSymbolConfigurationForImage = symbolConfiguration
        configuration.title = title
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.imagePadding = title == nil ? 0 : 6
        let inset: CGFloat = title == nil ? 0 : 8
        configuration.contentInsets = NSDirectionalEdgeInsets(
            top: 0, leading: inset, bottom: 0, trailing: inset
        )
        return configuration
    }

    /// Applies the visible and spoken selected state to an app-drawn button.
    ///
    /// - Parameters:
    ///   - active: Whether the tool differs from Reset/default.
    ///   - button: The button to mark.
    static func applyState(active: Bool, to button: UIButton) {
        button.isSelected = active
        if active {
            button.accessibilityTraits.insert(.selected)
        } else {
            button.accessibilityTraits.subtract(.selected)
        }
    }
}

/// The shared non-interactive background for grouped or textual page-tool chrome.
@MainActor
final class UKPageToolPlate: UIButton {
    /// The resolved floating or bottom-row material.
    var surface: UKPageToolSurface {
        didSet { refresh() }
    }

    private var appearanceObserver: UKAccessibilityObserver?

    /// Creates a plate with the supplied page-tool material.
    ///
    /// - Parameter surface: The floating or bottom-row placement.
    init(surface: UKPageToolSurface) {
        self.surface = surface
        super.init(frame: .zero)
        for axis in [NSLayoutConstraint.Axis.horizontal, .vertical] {
            setContentHuggingPriority(.fittingSizeLevel, for: axis)
            setContentCompressionResistancePriority(.fittingSizeLevel, for: axis)
        }
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        configuration = nil
        refresh()
        registerForTraitChanges([UITraitAccessibilityContrast.self]) {
            (plate: UKPageToolPlate, _) in plate.refresh()
        }
        appearanceObserver = UKAccessibilityObserver { [weak self] in self?.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func refresh() {
        var updated = UKPageToolAppearance.configuration(
            active: false,
            surface: surface,
            title: nil,
            image: nil,
            symbolConfiguration: nil,
            traits: traitCollection
        )
        updated.contentInsets = .zero
        configuration = updated
    }
}
#endif
