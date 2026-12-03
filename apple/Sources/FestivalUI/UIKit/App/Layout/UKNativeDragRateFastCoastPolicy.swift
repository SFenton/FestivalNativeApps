import Foundation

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
    static func shouldRemainArmed(_ context: Context) -> Bool {
        guard !context.touching, !context.atBoundary,
              context.elapsed.isFinite, context.elapsed >= 0,
              context.elapsed < maximumDuration,
              context.speedPointsPerSecond.isFinite,
              context.speedPointsPerSecond >= 0 else {
            return false
        }
        return context.elapsed < minimumGrace || context.speedPointsPerSecond >= minimumSpeed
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
