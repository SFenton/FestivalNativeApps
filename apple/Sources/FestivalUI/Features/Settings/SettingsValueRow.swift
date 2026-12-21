import CoreGraphics

// MARK: - Layout

/// Places a value row's title, optional supporting text and value: inline when the title
/// and value fit side by side at their natural widths, stacked otherwise (R1). Subviews are
/// title, then supporting text when present, then the value (last).
enum SettingsValueRowLayout {
    /// Gap between the title column and an inline value (R2).
    static let inlineGap: CGFloat = 12

    /// Spacing between title, supporting text and a stacked value (R2).
    static let stackSpacing: CGFloat = 4

    /// Whether the value stays beside the title. Supporting text never counts: it wraps
    /// under the title.
    ///
    /// - Parameters:
    ///   - titleWidth: The title's natural (unwrapped) width.
    ///   - valueWidth: The value's natural width.
    ///   - available: The row's content width, or nil when unconstrained.
    /// - Returns: True when title + gap + value fit the row.
    static func fitsInline(titleWidth: CGFloat, valueWidth: CGFloat, available: CGFloat?) -> Bool {
        guard let available, available.isFinite else { return true }
        return titleWidth + inlineGap + valueWidth <= available
    }

    /// The row's accessibility label: the title, then its supporting text (R3).
    ///
    /// - Parameters:
    ///   - title: Row title.
    ///   - detail: Optional supporting text.
    /// - Returns: `"Title"` or `"Title, supporting text"`.
    static func spokenLabel(title: String, detail: String?) -> String {
        guard let detail, !detail.isEmpty else { return title }
        return "\(title), \(detail)"
    }
}
