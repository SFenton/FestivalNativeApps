#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalCore
@testable import FestivalUI

// MARK: - Presentation helpers

@Test func serviceStatusSymbolsAreDistinctPerIssueFamily() {
    let issues: [ServiceIssue] = [
        .scrapeInProgress(retryAfter: 30), .unavailable(retryAfter: nil), .syncing,
        .notFound, .offline, .other(message: "x"),
    ]
    let symbols = issues.map(ServiceStatusView.symbolName(for:))
    #expect(Set(symbols).count == issues.count)
}

@Test func serviceStatusCountdownClockFormatsMinutesAndSeconds() {
    #expect(ServiceStatusView.clock(27) == "0:27")
    #expect(ServiceStatusView.clock(120) == "2:00")
    #expect(ServiceStatusView.clock(-4) == "0:00")
}

/// The freeze's perpetual pulse holds still under Reduce Motion and the Debug UI-test
/// still override, so XCUITest can idle on the retry state (#699, `empty-error-states`).
@Test func serviceStatusPulseHoldsStillForReduceMotionAndUITests() {
    #expect(ServiceStatusView.pulses(retriesAutomatically: true, reduceMotion: false, still: false))
    #expect(!ServiceStatusView.pulses(retriesAutomatically: true, reduceMotion: false, still: true))
    #expect(!ServiceStatusView.pulses(retriesAutomatically: true, reduceMotion: true, still: false))
    #expect(!ServiceStatusView.pulses(retriesAutomatically: false, reduceMotion: false, still: false))
}

// MARK: - Hosted behavior

@MainActor
private final class RetryCounter {
    var count = 0
}

/// A scrape freeze counts down from `Retry-After` and retries on its own; a
/// generic outage renders differently and never retries without the person.
///
/// The countdowns run on a `ManualTestClock`: hosted snapshot tests share the one
/// main actor, and a busy suite once delayed the real one-second tick past this
/// test's old eight-second wall-clock deadline. Now the test waits for events
/// (both countdowns asleep, both retries fired) with no wall-clock deadline;
/// `.timeLimit` is a hang guard, not a pacing bound.

/// `/duo` Stage 5 Dynamic Type check: at accessibility sizes Retry moves under the
/// message instead of squeezing it to a hyphenated column beside the button (folded
/// iPhone Duo Rivals at AX5). macOS does not scale fonts, so the switch shows as height.

#endif
