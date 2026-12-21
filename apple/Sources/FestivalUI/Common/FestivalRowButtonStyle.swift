import CoreGraphics

// MARK: - Hover tint

/// Pure hover/press tint rules for Mac rows and cards.
enum MacRowInteraction {
    /// White overlay opacity: none at rest, a light tint under the pointer, a stronger
    /// one while pressed.
    ///
    /// - Parameters:
    ///   - hovered: The pointer is over the row.
    ///   - pressed: The row is being clicked.
    /// - Returns: The overlay opacity.
    static func tint(hovered: Bool, pressed: Bool) -> Double {
        pressed ? 0.14 : hovered ? 0.07 : 0
    }

    /// Focus-ring corner radius for a row inside a group card.
    static let groupedCornerRadius: CGFloat = 8
    /// How far a grouped row's focus ring sits inside the row, clear of the group card's
    /// clipped corners and the neighbouring hairlines.
    static let groupedFocusInset: CGFloat = 2
}
