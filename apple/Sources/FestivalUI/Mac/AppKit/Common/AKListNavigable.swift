#if os(macOS)
import AppKit

// MARK: - Keyboard and selection

/// One native list focus target; a selection is never an implicit activation.
@MainActor
protocol AKListNavigable: AnyObject {
    var selectionCount: Int { get }
    var selectedIndex: Int? { get set }
    func activateSelection()
    func scrollSelectionToVisible()
    func nextSection(_ forward: Bool)
    func copySelection()
}

extension AKListNavigable {
    /// Copies only when the list itself supplies a selection; text fields keep precedence.
    func copySelection() {}
}

/// A native toolbar/menu pair. Core owns validation and invokes the very same action.
struct AKToolbarAction {
    let identifier: NSToolbarItem.Identifier
    let title: String
    let symbol: String?
    let action: Selector
    let isEnabled: Bool
    let accessibilityValue: String?

    /// - Parameters:
    ///   - identifier: The stable toolbar item identifier.
    ///   - title: The VoiceOver and menu label.
    ///   - symbol: An SF Symbol, when available.
    ///   - action: The validated shell selector.
    ///   - isEnabled: Whether the action can run.
    ///   - accessibilityValue: The current selection for a stateful control.
    init(
        _ identifier: NSToolbarItem.Identifier, title: String, symbol: String? = nil,
        action: Selector, isEnabled: Bool = true, accessibilityValue: String? = nil
    ) {
        self.identifier = identifier
        self.title = title
        self.symbol = symbol
        self.action = action
        self.isEnabled = isEnabled
        self.accessibilityValue = accessibilityValue
    }
}
#endif
