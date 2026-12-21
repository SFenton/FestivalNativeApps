import Foundation

// MARK: - Accessibility

/// Spoken value of a ``SettingsChoiceRow`` header.
enum SettingsChoiceAccessibility {
    /// The current choice followed by the disclosure state, e.g. "Image, Collapsed".
    ///
    /// The state is the one the person asked for, spoken at once
    /// (``FestivalAccordionAccessibility``, pattern `accordion` R4).
    ///
    /// - Parameters:
    ///   - selected: Visible name of the current choice.
    ///   - isExpanded: Whether the options are shown.
    /// - Returns: The accessibility value.
    static func value(selected: String, isExpanded: Bool) -> String {
        "\(selected), \(FestivalAccordionAccessibility.value(isExpanded: isExpanded))"
    }
}
