import Foundation

// MARK: - Page scroll stress pass (Debug)

/// Debug-only in-app scroll stress pass for card pages (Leaderboards, Profile,
/// Settings), the counterpart of ``SongsScrollStress`` (issue #291).
///
/// With `FST_DEBUG_PAGE_SCROLL_STRESS=1` the page's vertical scroll view replays
/// ``plan()`` once, ``initialDelay`` seconds after it appears (live data has loaded by
/// then): animated scrolls to the bottom and back to the top. It records the same
/// ``MainThreadStallMonitor`` marks as the Songs pass, so
/// the Mac Debug stall log records the pass's main-thread CPU and stalls. This
/// synthetic workload is not a presented-frame measurement or a qualification run.
enum PageScrollStress {
    /// Environment key that starts the pass.
    static let environmentKey = "FST_DEBUG_PAGE_SCROLL_STRESS"
    /// Start mark; shared with the Songs pass because `apple_perf.py` reads it.
    static let startCounter = SongsScrollStress.startCounter
    /// End mark; shared with the Songs pass because `apple_perf.py` waits for it.
    static let endCounter = SongsScrollStress.endCounter
    /// Seconds between the page appearing and the first scroll.
    static let initialDelay: Double = 8
    /// Passes through the pattern.
    static let rounds = 6

    /// One animated scroll.
    struct Step: Equatable {
        /// Edge to scroll to.
        let edge: FestivalEdge
        /// Seconds the animated scroll lasts.
        let duration: Double
        /// Seconds to wait after the scroll ends.
        let pause: Double
    }

    /// True when the launch environment asks for a pass.
    static var isRequested: Bool {
        ProcessInfo.processInfo.environment[environmentKey] == "1"
    }

    /// The scrolls: each round goes to the bottom and back to the top, a little
    /// faster each time.
    ///
    /// - Returns: ``rounds`` × 2 steps, alternating bottom and top.
    static func plan() -> [Step] {
        (0..<rounds).flatMap { round -> [Step] in
            let duration = Double(max(6, 16 - round * 2)) / 10
            return [
                Step(edge: .bottom, duration: duration, pause: 0.5),
                Step(edge: .top, duration: duration, pause: 0.5),
            ]
        }
    }
}
