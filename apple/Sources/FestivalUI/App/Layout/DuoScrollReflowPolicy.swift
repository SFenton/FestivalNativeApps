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
        return isInnerPose(from.pose) && isInnerPose(to.pose)
    }

    /// One reflow's page snapshots. Native layout callbacks can arrive in either order,
    /// or synchronously re-enter while a sibling is setting its content offset.
    @MainActor
    final class Pass<Snapshot> {
        private(set) var snapshots: [Snapshot]
        private var pending: IndexSet
        private var remaining: Int

        init(_ snapshots: [Snapshot]) {
            self.snapshots = snapshots
            pending = IndexSet(integersIn: snapshots.indices)
            remaining = snapshots.count
        }

        /// Claims the matching pane before running its correction. Returns true only
        /// to the callback that finishes the whole pass.
        func restore(
            where matches: (Snapshot) -> Bool, using apply: (inout Snapshot) -> Void
        ) -> Bool {
            guard let index = pending.first(where: { matches(snapshots[$0]) }) else { return false }
            pending.remove(index)
            var snapshot = snapshots[index]
            apply(&snapshot)
            snapshots[index] = snapshot
            remaining -= 1
            return remaining == 0
        }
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
