import Foundation

// MARK: - Window visibility

/// One rule for every continuous decoration (artwork carousel, Shop pulses): it runs
/// only in an active scene whose window is visible, as the Windows app pauses when
/// occluded or minimized.
enum AnimationActivity {
    /// Whether continuous decoration may run.
    ///
    /// - Parameters:
    ///   - active: Whether the native scene is active.
    ///   - windowVisible: Whether the native window is visible.
    /// - Returns: True only for an active, visible scene.
    static func sceneActive(_ active: Bool, windowVisible: Bool) -> Bool {
        active && windowVisible
    }
}
