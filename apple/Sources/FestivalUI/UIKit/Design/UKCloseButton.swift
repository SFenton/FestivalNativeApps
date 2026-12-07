#if os(iOS)
import FestivalDesign
import UIKit

// MARK: - System Close

/// The shared Close appearance for modal sheets and the non-modal navigation flyout.
@MainActor
enum UKSystemClose {
    /// Where a Close control sits; each surface has one system appearance.
    enum Surface: Equatable {
        /// A modal sheet bar, where Close is the prominent confirmation action.
        case sheet
        /// The non-modal navigation flyout header, matching its plain Menu control.
        case navigationFlyout

        /// Whether this surface uses the prominent system treatment.
        var isProminent: Bool { self == .sheet }
    }

    /// Creates a navigation-bar Close item with the same style as a ``UKSheet``.
    ///
    /// - Parameters:
    ///   - label: Spoken accessibility label.
    ///   - identifier: Stable accessibility identifier.
    ///   - surface: The owning shell surface.
    ///   - action: Runs when Close is pressed.
    /// - Returns: The platform Close item.
    static func barButton(
        label: String = "Close", identifier: String, surface: Surface = .sheet,
        action: @escaping () -> Void
    ) -> UIBarButtonItem {
        let item: UIBarButtonItem
        if #available(iOS 26.0, *) {
            item = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { _ in action() })
            item.style = surface.isProminent ? .prominent : .plain
            if !surface.isProminent { item.tintColor = BrandUIColors.textPrimary }
        } else {
            item = UIBarButtonItem(title: "Close", primaryAction: UIAction { _ in action() })
            item.style = surface.isProminent ? .done : .plain
            if !surface.isProminent { item.tintColor = BrandUIColors.textPrimary }
        }
        item.accessibilityLabel = label
        item.accessibilityIdentifier = identifier
        return item
    }

    /// Creates a circular button with the modal Close appearance for custom chrome.
    ///
    /// - Parameters:
    ///   - label: Spoken accessibility label.
    ///   - identifier: Stable accessibility identifier.
    ///   - surface: The owning shell surface.
    ///   - action: Runs when Close is pressed.
    /// - Returns: A Close button whose target remains at least 44 by 44 points.
    static func button(
        label: String = "Close", identifier: String, surface: Surface = .sheet,
        action: @escaping () -> Void
    ) -> UIButton {
        let button = UIButton(configuration: buttonConfiguration(surface: surface))
        button.accessibilityLabel = label
        button.accessibilityIdentifier = identifier
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    private static func buttonConfiguration(surface: Surface) -> UIButton.Configuration {
        if #available(iOS 26.0, *) {
            var configuration = surface.isProminent
                ? UIButton.Configuration.prominentGlass()
                : UIButton.Configuration.glass()
            if !surface.isProminent {
                configuration.baseForegroundColor = BrandUIColors.textPrimary
            }
            configuration.image = UIImage(
                systemName: "xmark",
                withConfiguration: UIImage.SymbolConfiguration(textStyle: .body)
            )
            configuration.contentInsets = .zero
            configuration.cornerStyle = .capsule
            return configuration
        }
        var configuration = UIButton.Configuration.plain()
        configuration.title = "Close"
        if !surface.isProminent {
            configuration.baseForegroundColor = BrandUIColors.textPrimary
        }
        return configuration
    }
}
#endif
