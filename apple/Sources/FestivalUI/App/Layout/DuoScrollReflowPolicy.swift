import Foundation

// MARK: - Duo scroll reflow

/// Pure policy for retaining a reader's semantic place while iPhone Duo's reserved
/// regions change without assuming that hinge status is a progress clock.
enum DuoScrollReflowPolicy {
    /// Whether a published geometry change belongs to one continuously mounted inner
    /// iPhone Duo scene.
    ///
    /// - Parameters:
    ///   - from: Previously published layout.
    ///   - to: Next published layout.
    /// - Returns: `true` for unfolded or partially folded inner-display reflows.
    static func tracks(from: DeviceLayout, to: DeviceLayout) -> Bool {
        guard from != to else { return false }
        if isInnerPose(from.pose), isInnerPose(to.pose) { return true }
        return from.pose == .standard && to.pose == .standard && from.size != to.size
    }

    /// The next scroll offset that places the same logical anchor at its previous
    /// viewport position. Invalid or clamped moves still return a finite signed delta.
    ///
    /// - Parameters:
    ///   - capturedViewportY: Anchor's viewport position before reflow.
    ///   - currentViewportY: Anchor's current position after reflow.
    ///   - offset: Current raw scroll offset.
    ///   - minimumOffset: First valid raw offset.
    ///   - maximumOffset: Last valid raw offset.
    /// - Returns: A clamped offset and signed correction, or `nil` for non-finite input.
    static func correction(
        capturedViewportY: CGFloat, currentViewportY: CGFloat, offset: CGFloat,
        minimumOffset: CGFloat, maximumOffset: CGFloat
    ) -> (offset: CGFloat, delta: CGFloat)? {
        let values = [capturedViewportY, currentViewportY, offset, minimumOffset, maximumOffset]
        guard values.allSatisfy(\.isFinite), minimumOffset <= maximumOffset else { return nil }
        let wanted = offset + currentViewportY - capturedViewportY
        let target = min(max(minimumOffset, wanted), maximumOffset)
        return (target, target - offset)
    }

    private static func isInnerPose(_ pose: DeviceLayout.Pose) -> Bool {
        pose == .unfolded || pose == .partiallyFolded
    }
}
