import CoreGraphics
import Foundation

// MARK: - Layout

/// How Suggestions lays out its category cards (`/duo` G1, operator 2026-10-02).
enum SuggestionsLayout {
    /// Two flexible card columns (``HingeGrid`` top-aligns them).
    static let gridColumns: [CGFloat] = [20, 20]

    /// Whether the cards form the two-column grid.
    ///
    /// - Parameter layout: Current `\.deviceLayout`.
    /// - Returns: True at regular width (iPhone Duo inner display, a wide iPad column),
    ///   false on iPhone and the folded Duo (one column).
    static func usesGrid(_ layout: DeviceLayout) -> Bool {
        layout.widthClass == .regular
    }
}
