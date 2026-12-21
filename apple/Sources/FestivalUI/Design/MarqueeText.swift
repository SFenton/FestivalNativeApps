import Foundation
import CoreGraphics

// MARK: - Pure timing

/// Cycle math shared by native marquee renderers.
enum MarqueeTiming {
    /// Web keyframe dwell fraction at each end of the cycle (`0%–5%`, `95%–100%`).
    static let dwellFraction = 0.05

    /// Whether measured text is wider than its container (web: more than 1px wider).
    ///
    /// - Parameters:
    ///   - textWidth: Natural single-line width of the text.
    ///   - available: Container width.
    /// - Returns: True only once both are measured and the text does not fit.
    static func overflows(textWidth: CGFloat, available: CGFloat) -> Bool {
        available > 0 && textWidth > available + 1
    }

    /// Scroll distance per cycle: one copy plus the gap, or the sync group's
    /// shared distance when that is longer (web `syncDistance`).
    ///
    /// - Parameters:
    ///   - textWidth: Natural width of this text.
    ///   - gap: Minimum space between copies.
    ///   - syncDistance: Shared distance from the header's overflowing lines.
    /// - Returns: Whole-point distance (the web rounds it too).
    static func distance(textWidth: CGFloat, gap: CGFloat, syncDistance: CGFloat?) -> CGFloat {
        max(textWidth + gap, syncDistance ?? 0).rounded()
    }

    /// Shared distance for a sync group: widest overflowing text plus the gap,
    /// only when at least two members overflow (web `useMarqueeSync`).
    ///
    /// - Parameters:
    ///   - widths: Natural widths of the overflowing members.
    ///   - gap: Space between copies.
    /// - Returns: Shared distance, or nil when fewer than two overflow.
    static func syncDistance(widths: [CGFloat], gap: CGFloat) -> CGFloat? {
        let overflowing = widths.filter { $0 > 0 }
        guard overflowing.count >= 2, let widest = overflowing.max() else { return nil }
        return widest + gap
    }

    /// Seconds of linear scrolling per cycle (the 90% between the two dwells).
    ///
    /// - Parameter cycleDuration: Full cycle length.
    /// - Returns: Scroll seconds.
    static func scrollDuration(cycleDuration: Double) -> Double {
        max(0, cycleDuration) * (1 - 2 * dwellFraction)
    }

    /// Seconds held at each end of a cycle.
    ///
    /// - Parameter cycleDuration: Full cycle length.
    /// - Returns: Dwell seconds.
    static func dwellDuration(cycleDuration: Double) -> Double {
        max(0, cycleDuration) * dwellFraction
    }

    /// Position within a repeating cycle, given elapsed absolute time.
    ///
    /// - Parameters:
    ///   - elapsed: Seconds since any fixed epoch.
    ///   - cycleDuration: Seconds for one full cycle; non-positive returns `0`.
    /// - Returns: A value in `0..<1`.
    static func phase(elapsed: TimeInterval, cycleDuration: Double) -> Double {
        guard cycleDuration > 0 else { return 0 }
        let remainder = elapsed.truncatingRemainder(dividingBy: cycleDuration) / cycleDuration
        return remainder < 0 ? remainder + 1 : remainder
    }

    /// Normalized scroll progress for a phase, holding at each end for
    /// ``dwellFraction`` and scrolling linearly in between (the web keyframe has
    /// only two interior stops, so its interpolation between them is linear).
    ///
    /// - Parameter phase: Position within the cycle, `0..<1`.
    /// - Returns: Normalized scroll progress, `0...1`.
    static func progress(atPhase phase: Double) -> Double {
        if phase <= dwellFraction { return 0 }
        if phase >= 1 - dwellFraction { return 1 }
        return (phase - dwellFraction) / (1 - 2 * dwellFraction)
    }
}
