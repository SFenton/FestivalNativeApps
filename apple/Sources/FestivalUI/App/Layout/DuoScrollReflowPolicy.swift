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
        private var visiting: IndexSet
        private var remaining: Int

        init(_ snapshots: [Snapshot]) {
            self.snapshots = snapshots
            pending = IndexSet(integersIn: snapshots.indices)
            visiting = []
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

        /// Samples one pane without settling it, allowing an animated collection layout
        /// to keep its reader anchor corrected on every intermediate layout callback.
        ///
        /// - Parameters:
        ///   - matches: The pane represented by this callback.
        ///   - apply: The correction for this layout frame.
        /// - Returns: Whether a snapshot was sampled.
        @discardableResult
        func sample(
            where matches: (Snapshot) -> Bool,
            using apply: (inout Snapshot) -> Void
        ) -> Bool {
            guard let index = pending.first(where: {
                !visiting.contains($0) && matches(snapshots[$0])
            }) else { return false }
            visiting.insert(index)
            defer { visiting.remove(index) }
            var snapshot = snapshots[index]
            apply(&snapshot)
            snapshots[index] = snapshot
            return true
        }

        /// Settles a pane after an instantaneous layout or the final animated-layout
        /// callback. Returns true only for the callback that finishes the whole pass.
        func settle(where matches: (Snapshot) -> Bool) -> Bool {
            guard let index = pending.first(where: { matches(snapshots[$0]) }) else { return false }
            pending.remove(index)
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

    /// Additive layer deltas that move both painted edges without scaling text or changing Y.
    ///
    /// - Parameters:
    ///   - from: Presented frame in the destination parent's coordinates.
    ///   - to: Final frame in the same coordinates.
    ///   - anchorX: The layer's horizontal unit anchor point.
    /// - Returns: Position and bounds-width deltas, or `nil` for invalid or subpixel motion.
    static func horizontalTransition(
        from: CGRect, to: CGRect, anchorX: CGFloat
    ) -> (position: CGFloat, width: CGFloat)? {
        let width = from.width - to.width
        let position = from.minX - to.minX + width * anchorX
        guard from.width > 0, to.width > 0, position.isFinite, width.isFinite,
              abs(position) > 0.5 || abs(width) > 0.5 else { return nil }
        return (position, width)
    }

    private static func isInnerPose(_ pose: DeviceLayout.Pose) -> Bool {
        pose == .unfolded || pose == .partiallyFolded
    }
}
