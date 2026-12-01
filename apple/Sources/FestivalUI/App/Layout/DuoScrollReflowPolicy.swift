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
        from != to && isInnerPose(from.pose) && isInnerPose(to.pose)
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

    /// Whether an anchor remains valid for a correction after the transition began.
    ///
    /// - Parameters:
    ///   - preserve: Diagnostic opt-out is disabled.
    ///   - wasDeep: The scroller was beyond its top before reflow.
    ///   - gestureInterrupted: The reader has dragged or continued decelerating.
    ///   - dataUnchanged: The observed publication still matches.
    ///   - hasAnchor: The same stable logical item remains mounted.
    /// - Returns: `true` only when correcting cannot replace a newer scroll or data intent.
    static func permitsCorrection(
        preserve: Bool, wasDeep: Bool, gestureInterrupted: Bool,
        dataUnchanged: Bool, hasAnchor: Bool
    ) -> Bool {
        preserve && wasDeep && !gestureInterrupted && dataUnchanged && hasAnchor
    }

    private static func isInnerPose(_ pose: DeviceLayout.Pose) -> Bool {
        pose == .unfolded || pose == .partiallyFolded
    }
}
