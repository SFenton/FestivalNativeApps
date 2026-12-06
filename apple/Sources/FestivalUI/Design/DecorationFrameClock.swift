import Foundation
import QuartzCore

// MARK: - Decorative frame grid

/// The common 30 fps step used by discrete decoration on the render server.
enum DecorationFrameClock {
    /// One step on the common Core Animation media-time grid.
    static let framesPerSecond: Double = 30
    /// Duration between adjacent decoration steps.
    static var frameDuration: CFTimeInterval { 1 / framesPerSecond }

    /// Snaps a planned animation start to the nearest common 30 fps boundary.
    ///
    /// - Parameter plannedBeginTime: Wall-clock-derived Core Animation start time.
    /// - Returns: The nearest grid point, or the input for a non-finite value.
    static func beginTime(_ plannedBeginTime: CFTimeInterval) -> CFTimeInterval {
        guard plannedBeginTime.isFinite else { return plannedBeginTime }
        return (plannedBeginTime / frameDuration).rounded() * frameDuration
    }
}
