import Foundation

// MARK: - Fast-coast policy

/// Stable reasons reported by the driver-only `NativeDragRateHold` interval.
enum UKNativeDragRateFastCoastDisarmReason: Int32 {
    case speedBelowThreshold = 1
    case contentBoundary = 2
    case touchDown = 3
    case decelerationEnd = 4
    case visibilityOrLifecycle = 5
    case powerThermalOrReduceMotion = 6
    case maximumDuration = 7
}

/// Pure lifecycle inputs for the passive UIKit fast-coast preference.
struct UKPassiveNativeDragRateFastCoastPolicy {
    static let minimumGrace: TimeInterval = 0.1
    static let minimumSpeed: Double = 300
    static let maximumDuration: TimeInterval = 3
    static let modeledDecelerationRatePerMillisecond = 0.998

    struct Context {
        let speedPointsPerSecond: Double
        let atBoundary: Bool
        let elapsed: TimeInterval
        let touching: Bool
    }

    /// Returns whether a decelerating release should retain its passive rate preference.
    ///
    /// - Parameter context: Current scalar coast state.
    /// - Returns: `true` only while the fast coast remains eligible.
    static func shouldRemainArmed(_ context: Context) -> Bool {
        disarmReason(context) == nil
    }

    /// Resolves the first policy reason that should end an active fast coast.
    ///
    /// - Parameter context: Current scalar coast state.
    /// - Returns: The disarm reason, or `nil` while the preference should remain armed.
    static func disarmReason(
        _ context: Context
    ) -> UKNativeDragRateFastCoastDisarmReason? {
        if context.touching {
            return .touchDown
        }
        if context.atBoundary {
            return .contentBoundary
        }
        guard context.elapsed.isFinite,
              context.elapsed >= 0,
              context.elapsed < maximumDuration else {
            return .maximumDuration
        }
        guard context.speedPointsPerSecond.isFinite,
              context.speedPointsPerSecond >= 0 else {
            return .speedBelowThreshold
        }
        if context.elapsed < minimumGrace
            || context.speedPointsPerSecond >= minimumSpeed {
            return nil
        }
        return .speedBelowThreshold
    }

    /// Determines whether tracking resumes after the release contact stopped tracking.
    ///
    /// UIKit can report `isTracking == true` throughout
    /// `scrollViewDidEndDragging`. A contact counts as new only after tracking has
    /// observed the post-release `false` state.
    ///
    /// - Parameters:
    ///   - tracking: UIKit's current scroll-view tracking state.
    ///   - trackingReleasedSinceRelease: Whether tracking cleared after release.
    /// - Returns: `true` only for contact that begins after the release latch drops.
    static func isNewContact(
        tracking: Bool,
        trackingReleasedSinceRelease: Bool
    ) -> Bool {
        tracking && trackingReleasedSinceRelease
    }

    /// Models UIKit's fast-coast speed when a measured offset sample is unavailable.
    ///
    /// - Parameters:
    ///   - releaseVelocityPointsPerSecond: The signed release velocity.
    ///   - elapsed: Elapsed monotonic time since release.
    /// - Returns: The modeled absolute speed, or `nil` for invalid input.
    static func modeledSpeed(
        releaseVelocityPointsPerSecond: Double,
        elapsed: TimeInterval
    ) -> Double? {
        guard releaseVelocityPointsPerSecond.isFinite, elapsed.isFinite, elapsed >= 0 else {
            return nil
        }
        return abs(releaseVelocityPointsPerSecond)
            * pow(modeledDecelerationRatePerMillisecond, elapsed * 1_000)
    }
}
