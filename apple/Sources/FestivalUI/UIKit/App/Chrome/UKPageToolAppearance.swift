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

    /// Builds the capsule configuration for an app-drawn page tool.
    ///
    /// - Parameters:
    ///   - active: Whether the applied choice differs from Reset/default.
    ///   - surface: The floating or bottom-row placement.
    ///   - title: Visible title, or `nil` for an icon-only tool.
    ///   - image: The tool's glyph.
    ///   - symbolConfiguration: The glyph's preferred symbol metrics.
    ///   - traits: The button's current accessibility and material traits.
    /// - Returns: The correctly materialized button configuration.
    static func configuration(
        active: Bool,
        surface: UKPageToolSurface,
        title: String?,
        image: UIImage?,
        symbolConfiguration: UIImage.SymbolConfiguration?,
        traits: UITraitCollection
    ) -> UIButton.Configuration {
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *), UKAccessibility.glassSurface(traits) == .glass {
            switch (surface, active) {
            case (.bottomRow, false): configuration = .clearGlass()
            case (.floating, false): configuration = .glass()
            case (_, true):
                configuration = .prominentGlass()
                configuration.baseBackgroundColor = UKAccentText.prominentFill
            }
        } else {
            configuration = .filled()
            configuration.baseBackgroundColor = active
                ? UKAccentText.prominentFill : BrandUIColors.cardBackground
            configuration.background.strokeColor = BrandUIColors.borderSubtle
            configuration.background.strokeWidth = 1
        }
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = BrandUIColors.textPrimary
        configuration.image = image
        configuration.preferredSymbolConfigurationForImage = symbolConfiguration
        configuration.title = title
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
#endif
