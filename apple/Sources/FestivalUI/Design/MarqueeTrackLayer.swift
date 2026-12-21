import CoreGraphics

/// Keyframes shared by the UIKit/AppKit marquee tracks.
enum MarqueeTrackLayer {
    /// One cycle: hold, scroll, hold, jump back.
    static var keyTimes: [Double] {
        [0, MarqueeTiming.dwellFraction, 1 - MarqueeTiming.dwellFraction, 1]
    }

    /// Horizontal offsets at the keyframe times.
    ///
    /// - Parameter distance: Points scrolled per cycle.
    /// - Returns: Offsets from the resting position.
    static func offsets(distance: CGFloat) -> [Double] {
        [0, 0, -Double(distance), -Double(distance)]
    }
}
