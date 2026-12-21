#if os(macOS)
import AppKit

// MARK: - Ranked-count header

/// The full and band boards' first content line below their heading.
@MainActor
final class AKRankingsCountHeader: NSTextField {
    /// - Parameter identifier: The board's stable native accessibility identifier.
    init(identifier: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBezeled = false
        drawsBackground = false
        isEditable = false
        isSelectable = false
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .semibold)
        textColor = .labelColor
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setAccessibilityIdentifier(identifier)
        setAccessibilityRole(.staticText)
        setAccessibilityElement(true)
        setAccessibilityChildren([])
        setAccessibilityChildrenInNavigationOrder([])
        cell?.setAccessibilityElement(false)
        show(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    /// - Parameter text: The current board's formatted count, or nil while unavailable.
    func show(_ text: String?) {
        stringValue = text ?? ""
        setAccessibilityLabel(text)
        isHidden = text == nil
    }
}
#endif
