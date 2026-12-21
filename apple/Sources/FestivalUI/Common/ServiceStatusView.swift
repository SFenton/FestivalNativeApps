import FestivalCore
import Foundation
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Shared retry backoff

/// Process-wide automatic-retry history so consecutive freezes on one screen back off
/// even though each failure recreates the status view.
@MainActor
enum ServiceRetryScheduler {
    private static var backoff = ServiceRetryBackoff()

    /// Record a failure and return the countdown length for the next automatic retry.
    ///
    /// - Parameters:
    ///   - scope: Stable screen identifier.
    ///   - retryAfter: Server-suggested delay in seconds.
    /// - Returns: Seconds to count down.
    static func nextDelay(scope: String, retryAfter: Int?) -> Int {
        backoff.nextDelay(scope: scope, retryAfter: retryAfter)
    }

    /// Drive one status view: optionally announce, then count down and retry
    /// when the issue retries automatically. Returns early when cancelled.
    ///
    /// - Parameters:
    ///   - issue: Failure being shown.
    ///   - scope: Backoff identifier.
    ///   - heading: Spoken heading, or nil to stay silent (inline sections).
    ///   - clock: Paces the one-second ticks.
    ///   - update: Receives the remaining seconds, or nil when not counting down.
    ///   - retry: Called when the countdown reaches zero.
    static func countdown(
        issue: ServiceIssue, scope: String, announcing heading: String?,
        clock: any Clock<Duration>, update: (Int?) -> Void, retry: () -> Void
    ) async {
        guard issue.retriesAutomatically else {
            update(nil)
            if let heading {
                announce("\(heading). \(issue.message)")
            }
            return
        }
        let delay = nextDelay(scope: scope, retryAfter: issue.retryAfter)
        update(delay)
        if let heading {
            announce("\(heading). Trying again automatically in \(delay) seconds.")
        }
        for tick in stride(from: delay - 1, through: 0, by: -1) {
            do {
                try await clock.sleep(for: .seconds(1))
            } catch {
                return
            }
            update(tick)
        }
        retry()
    }

    private static func announce(_ message: String) {
        #if canImport(UIKit)
        UIAccessibility.post(notification: .announcement, argument: message)
        #elseif canImport(AppKit)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                              userInfo: [.announcement: message])
        #endif
    }
}

// MARK: - Status view

/// The one full-page status for a failed public read: scrape freeze ("Scores are
/// updating" with an automatic countdown), generic outage, offline, syncing, not
/// found and other errors.
///
/// Built from scalable native text rather than `ContentUnavailableView`, which
/// failed iOS 26.5 Dynamic Type audits. Announces its state to VoiceOver on
/// appearance and honours system and in-app Reduce Motion.
enum ServiceStatusView {

    // MARK: - Parts

    /// Whether the symbol pulses.
    ///
    /// - Parameters:
    ///   - retriesAutomatically: The issue counts down to an automatic retry.
    ///   - reduceMotion: System or in-app Reduce Motion.
    ///   - still: The Debug UI-test still override (`DebugAnimationOverride.stillBackground`).
    /// - Returns: True only for an automatic retry with motion allowed and no still override.
    nonisolated static func pulses(retriesAutomatically: Bool, reduceMotion: Bool, still: Bool) -> Bool {
        retriesAutomatically && !reduceMotion && !still
    }

    // MARK: - Behavior

    /// SF Symbol for each issue family.
    ///
    /// - Parameter issue: Classified failure.
    /// - Returns: System symbol name.
    nonisolated static func symbolName(for issue: ServiceIssue) -> String {
        switch issue {
        case .scrapeInProgress: "arrow.triangle.2.circlepath"
        case .unavailable: "exclamationmark.icloud"
        case .syncing: "hourglass"
        case .notFound: "questionmark.folder"
        case .appUpdateRequired: "arrow.down.app"
        case .unexpected: "exclamationmark.triangle"
        case .offline: "wifi.slash"
        case .other: "exclamationmark.triangle"
        }
    }

    /// Format a countdown as `m:ss`.
    ///
    /// - Parameter seconds: Remaining seconds.
    /// - Returns: For example `0:27` or `2:00`.
    nonisolated static func clock(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        return "\(clamped / 60):" + String(format: "%02d", clamped % 60)
    }
}
