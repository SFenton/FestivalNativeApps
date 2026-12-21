import Foundation
import FestivalCore

// MARK: - Ticker

/// When a demo's swap clock may tick.
enum FirstRunDemoTickerPolicy {
    /// Whether the ticker runs.
    ///
    /// - Parameters:
    ///   - active: The demo's slide is the visible page in an active scene.
    ///   - enabled: The demo has something to rotate.
    ///   - constrained: The demo loads album art and Low Data Mode is on.
    ///   - reduceMotion: System or app Reduce Motion; the demo then rests on its first state,
    ///     as HIG Accessibility asks ("reduce automatic and repetitive animation").
    ///   - stillBackground: Debug override freezing decorative motion.
    ///   - opaque: Opaque accessibility presentation, which holds automatic samples still.
    /// - Returns: True only when nothing holds the demo still.
    static func runs(
        active: Bool, enabled: Bool, constrained: Bool, reduceMotion: Bool,
        stillBackground: Bool, opaque: Bool = false
    ) -> Bool {
        active && enabled && !constrained && !reduceMotion && !stillBackground && !opaque
    }
}

// MARK: - Swap

/// The web demos' swap sequence: fade the changing rows out, replace their data while
/// invisible, fade them back in.
@MainActor
enum FirstRunDemoSwap {
    /// Perform one swap.
    ///
    /// The ticker never runs under Reduce Motion, so demos rest on their first state; should a
    /// swap still be asked for then, the data changes at once with no fade or rise.
    ///
    /// - Parameters:
    ///   - reduceMotion: System or app Reduce Motion (``FirstRunReduceMotion``).
    ///   - seconds: Each fade's duration; the web's 400 ms by default.
    ///   - fadeOut: Marks the changing rows faded (animated).
    ///   - update: Changes the data (not animated, except as the Reduce Motion cross-fade).
    ///   - fadeIn: Clears the faded rows (animated).
    static func run(
        reduceMotion: Bool, seconds: Double = FirstRunDemoTiming.fadeSeconds,
        fadeOut: () -> Void, update: () -> Void, fadeIn: () -> Void
    ) async {
        if reduceMotion {
            update()
            return
        }
        fadeOut()
        // A cancelled sleep (the page left mid-fade) still completes the swap, so rows are
        // never left hidden.
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1_000)))
        update()
        fadeIn()
    }
}
