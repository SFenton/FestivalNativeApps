import CoreGraphics

// MARK: - Row toggle

/// A Settings switch whose whole card row is its touch target, like the web `ToggleRow`
/// (the row is the button): the title and description flip the switch too, and the
/// element is at least 44 pt tall (HIG Accessibility › Mobility: "iOS, iPadOS 44×44pt"
/// default; issue #496). It stays the system switch, so VoiceOver reads one switch with
/// the row's label, value and hint.
///
/// Applied on iOS and iPadOS only: Mac Settings rows keep the 28 pt control size.
/// Pattern `settings-toggle-row` (`.agents/patterns/settings-toggle-row.md`).
enum SettingsRowToggleStyle {
    /// The row's minimum touch height, the iOS default target size.
    static let minimumHeight: CGFloat = 44
}

/// A setting that may require confirmation before turning off.
enum ConfirmableSettingsToggle {
    /// Apply a requested switch value without changing an enabled setting until confirmed.
    static func guardedBinding(
        isOn: Bool, next: Bool, confirmOff: Bool, onRequestOff: () -> Void
    ) -> Bool {
        if next || !confirmOff { return next }
        onRequestOff()
        return isOn
    }
}
