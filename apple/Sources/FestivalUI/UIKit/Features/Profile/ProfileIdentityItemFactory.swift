#if os(iOS)
import FestivalDesign
import UIKit

// MARK: - Identity item

/// Builds the profile identity action for horizontal bars and the iPhone Duo rail.
@MainActor
enum ProfileIdentityItemFactory {
    /// Builds a native bar item for the current section chrome.
    ///
    /// - Parameters:
    ///   - action: Profile identity action to display.
    ///   - enabled: Whether the pending identity read permits activation.
    ///   - chrome: Current section chrome and native bar axis.
    ///   - perform: Runs the action after native activation.
    /// - Returns: A styled identity item with the production identifier and accessibility name.
    static func make(
        action: ProfileIdentityAction,
        enabled: Bool,
        chrome: DeviceLayout.SectionChrome,
        perform: @escaping () -> Void
    ) -> UIBarButtonItem {
        let item: UIBarButtonItem
        if chrome.isVerticalBar {
            item = UIBarButtonItem(
                image: UIImage(systemName: action.systemImage),
                primaryAction: UIAction(title: action.title) { _ in perform() }
            )
            item.accessibilityLabel = action.title
            item.accessibilityIdentifier = action.railAccessibilityIdentifier
            item.tintColor = action.isDestructive ? BrandUIColors.statusRed : UKAccentText.prominentFill
            if #available(iOS 26.0, *) { item.style = .prominent }
            UKRootChrome.applyRailPriority(.primaryPageAction, to: item, chrome: chrome)
        } else {
            item = UIBarButtonItem(
                title: action.shortTitle,
                image: nil,
                primaryAction: UIAction(title: action.shortTitle) { _ in perform() }
            )
            if #available(iOS 26.0, *) {
                item.style = .prominent
            } else {
                item.style = .done
            }
            item.tintColor = action.isDestructive ? BrandUIColors.statusRed : UKAccentText.prominentFill
            item.setTitleTextAttributes(
                [
                    .font: UKFont.font(.body, weight: .semibold),
                    .foregroundColor: enabled ? UIColor.white : BrandUIColors.textDisabled,
                ],
                for: .normal
            )
            item.setTitleTextAttributes(
                [.font: UKFont.font(.body, weight: .semibold), .foregroundColor: BrandUIColors.textDisabled],
                for: .disabled
            )
            item.accessibilityLabel = action.title
            item.accessibilityIdentifier = enabled
                ? action.accessibilityIdentifier
                : action.accessibilityIdentifier + ".pending"
        }
        item.accessibilityTraits = .button
        item.isEnabled = enabled
        return item
    }
}
#endif
