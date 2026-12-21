import CoreGraphics

// MARK: - Full-screen presentation

/// How much of the window a Festival modal covers.
enum FestivalModalCoverage: Sendable, Equatable {
    /// The system sheet (the default everywhere, modal-shell R1).
    case sheet
    /// The whole window: a `fullScreenCover` on iOS/iPadOS, a sheet the size of the
    /// window on macOS, which has no full-screen cover (HIG Sheets: "Consider
    /// alternatives for complex or prolonged flows: a full-screen modal … in iOS and
    /// iPadOS for media…"). Used by What's New on iPhone and Paths on the iPhone Duo
    /// inner display, iPad and Mac (owner, issue #368).
    case fullScreen
}

// MARK: - Pull down to dismiss

/// Dismiss when a scroll view is pulled down past its top by ``threshold`` points and
/// released, standing in for the swipe-down a sheet gets for free in a full-screen cover
/// (What's New on iPhone; Paths over the whole window, issue #368).
///
/// Uses iOS/macOS 18 scroll geometry and phase observation; a no-op before that, where Close
/// and Dismiss remain.
enum PullDownToDismiss {
    /// Overscroll distance that counts as a deliberate pull.
    static let threshold: CGFloat = 80
    /// Whether a released pull dismisses.
    ///
    /// - Parameter pull: Largest overscroll above the top during the drag, in points.
    /// - Returns: True at or past ``threshold``.
    static func shouldDismiss(pull: CGFloat) -> Bool {
        pull >= threshold
    }
}
