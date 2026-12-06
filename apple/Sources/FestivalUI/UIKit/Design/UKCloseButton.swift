#if os(iOS)
import UIKit

// MARK: - System Close

/// The shared Close appearance for modal sheets and the non-modal navigation flyout.
@MainActor
enum UKSystemClose {
    /// Whether modal and flyout Close controls use the prominent system treatment.
    static let usesProminentStyle = true

    /// Creates a navigation-bar Close item with the same style as a ``UKSheet``.
    ///
    /// - Parameters:
    ///   - label: Spoken accessibility label.
    ///   - identifier: Stable accessibility identifier.
    ///   - action: Runs when Close is pressed.
    /// - Returns: The platform Close item.
    static func barButton(
        label: String = "Close", identifier: String, action: @escaping () -> Void
    ) -> UIBarButtonItem {
        let item: UIBarButtonItem
        if #available(iOS 26.0, *) {
            item = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { _ in action() })
            item.style = usesProminentStyle ? .prominent : .plain
        } else {
            item = UIBarButtonItem(title: "Close", primaryAction: UIAction { _ in action() })
            item.style = .done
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
    ///   - action: Runs when Close is pressed.
    /// - Returns: A Close button whose target remains at least 44 by 44 points.
    static func button(
        label: String = "Close", identifier: String, action: @escaping () -> Void
    ) -> UIButton {
        let button = UIButton(configuration: buttonConfiguration())
        button.accessibilityLabel = label
        button.accessibilityIdentifier = identifier
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }

    private static func buttonConfiguration() -> UIButton.Configuration {
        if #available(iOS 26.0, *) {
            var configuration = usesProminentStyle
                ? UIButton.Configuration.prominentGlass()
                : UIButton.Configuration.glass()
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
        return configuration
    }
}
#endif
