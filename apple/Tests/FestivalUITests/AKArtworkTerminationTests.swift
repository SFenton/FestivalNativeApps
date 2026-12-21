#if os(macOS)
import AppKit
import Foundation
import os
import Testing
@testable import FestivalUI

// MARK: - Termination fixtures

@MainActor
private struct AKTerminationDelivery {
    let outcome: AKTerminationFlush
    let onMain: Bool
    let elapsed: Duration
}

/// Spins the modal run loop until the condition is satisfied or the ceiling expires.
/// - Parameters:
///   - predicate: The condition to observe on the main actor.
///   - limit: The maximum time to wait.
@MainActor
private func akTerminationSpin(until predicate: () -> Bool, limit: Duration = .seconds(3)) {
    let end = ContinuousClock.now + limit
    while !predicate(), ContinuousClock.now < end {
        _ = RunLoop.main.run(mode: .modalPanel, before: Date(timeIntervalSinceNow: 0.02))
    }
}

/// Keeps the modal run loop active while observing for an unwanted later delivery.
/// - Parameter duration: The observation interval.
@MainActor
private func akTerminationObserve(for duration: Duration) {
    let end = ContinuousClock.now + duration
    while ContinuousClock.now < end {
        _ = RunLoop.main.run(mode: .modalPanel, before: Date(timeIntervalSinceNow: 0.02))
    }
}

@MainActor
@Suite(.serialized)
struct AKArtworkTerminationTests {
    @Test(.timeLimit(.minutes(2)))
    func completingFlushWinsOverUncancelledTimer() throws {
        var deliveries: [AKTerminationDelivery] = []
        let start = ContinuousClock.now
        AKApplicationDelegate.flushBeforeTermination(flush: {}, deadline: .milliseconds(200)) {
            deliveries.append(.init(outcome: $0, onMain: Thread.isMainThread,
                                    elapsed: ContinuousClock.now - start))
        }
        akTerminationSpin { !deliveries.isEmpty }
        let result = try #require(deliveries.first)
        #expect(result.outcome == .flushed)
        #expect(result.onMain)
        #expect(result.elapsed <= .milliseconds(450))
        akTerminationObserve(for: .milliseconds(500))
        #expect(deliveries.count == 1)
    }

    @Test(.timeLimit(.minutes(2)))
    func cancellationIgnoringFlushTimesOutOnlyOnce() throws {
        let released = OSAllocatedUnfairLock(initialState: false)
        let exited = OSAllocatedUnfairLock(initialState: false)
        defer {
            released.withLock { $0 = true }
            akTerminationSpin(until: { exited.withLock { $0 } })
            #expect(exited.withLock { $0 })
        }
        var deliveries: [AKTerminationDelivery] = []
        let start = ContinuousClock.now
        AKApplicationDelegate.flushBeforeTermination(flush: {
            while !released.withLock({ $0 }) {
                try? await Task.sleep(for: .milliseconds(10))
            }
            exited.withLock { $0 = true }
        }, deadline: .milliseconds(200)) {
            deliveries.append(.init(outcome: $0, onMain: Thread.isMainThread,
                                    elapsed: ContinuousClock.now - start))
        }
        akTerminationSpin { !deliveries.isEmpty }
        let result = try #require(deliveries.first)
        #expect(result.outcome == .timedOut)
        #expect(result.onMain)
        #expect(result.elapsed >= .milliseconds(200))
        #expect(result.elapsed <= .milliseconds(450))
        released.withLock { $0 = true }
        akTerminationSpin { exited.withLock { $0 } }
        #expect(exited.withLock { $0 })
        akTerminationObserve(for: .milliseconds(500))
        #expect(deliveries.count == 1)
    }

    @Test(.timeLimit(.minutes(2)))
    func mainActorBlockedFlushStillTimesOutInModalMode() async {
        let entered = OSAllocatedUnfairLock(initialState: false)
        var deliveries: [AKTerminationDelivery] = []
        let start = ContinuousClock.now
        AKApplicationDelegate.flushBeforeTermination(flush: {
            await MainActor.run { entered.withLock { $0 = true } }
        }, deadline: .milliseconds(200)) {
            deliveries.append(.init(outcome: $0, onMain: Thread.isMainThread,
                                    elapsed: ContinuousClock.now - start))
        }
        akTerminationSpin { !deliveries.isEmpty }
        if let result = deliveries.first {
            #expect(result.outcome == .timedOut)
            #expect(result.onMain)
            #expect(result.elapsed >= .milliseconds(200))
            #expect(result.elapsed <= .milliseconds(450))
        } else {
            Issue.record("No termination delivery within the hard ceiling")
        }
        #expect(!entered.withLock { $0 })
        akTerminationObserve(for: .milliseconds(500))
        #expect(deliveries.count == 1)
        let end = ContinuousClock.now + .seconds(3)
        while !entered.withLock({ $0 }), ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(entered.withLock { $0 })
        try? await Task.sleep(for: .milliseconds(500))
        #expect(deliveries.count == 1)
    }

    @Test(.timeLimit(.minutes(2)))
    func delegateRejectsDuplicatesAndRepliesOnceForEachRequest() throws {
        for hangs in [false, true] {
            let delegate = AKApplicationDelegate()
            let released = OSAllocatedUnfairLock(initialState: false)
            let starts = OSAllocatedUnfairLock(initialState: 0)
            let finishes = OSAllocatedUnfairLock(initialState: 0)
            defer {
                released.withLock { $0 = true }
                akTerminationSpin(until: {
                    finishes.withLock { $0 } == starts.withLock { $0 }
                })
                #expect(finishes.withLock { $0 } == starts.withLock { $0 })
            }
            var replies: [Bool] = []
            let sink: (@MainActor (Bool) -> Void)? = { replies.append($0) }
            delegate.replyToTermination = try #require(sink)
            delegate.terminationFlushDeadline = .milliseconds(200)
            delegate.terminationFlush = {
                starts.withLock { $0 += 1 }
                if hangs {
                    while !released.withLock({ $0 }) {
                        try? await Task.sleep(for: .milliseconds(10))
                    }
                }
                finishes.withLock { $0 += 1 }
            }
            #expect(delegate.applicationShouldTerminate(.shared) == .terminateLater)
            #expect(delegate.applicationShouldTerminate(.shared) == .terminateCancel)
            akTerminationSpin { starts.withLock { $0 } == 1 }
            #expect(starts.withLock { $0 } == 1)
            akTerminationSpin { !replies.isEmpty }
            #expect(replies == [true])
            #expect(starts.withLock { $0 } == 1)
            #expect(delegate.applicationShouldTerminate(.shared) == .terminateLater)
            akTerminationSpin { replies.count >= 2 }
            #expect(replies == [true, true])
            #expect(starts.withLock { $0 } == 2)
            released.withLock { $0 = true }
            akTerminationSpin { finishes.withLock { $0 } == 2 }
            #expect(finishes.withLock { $0 } == 2)
            akTerminationObserve(for: .milliseconds(500))
            #expect(replies == [true, true])
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func delegateWithoutFlushTerminatesImmediatelyWithoutReply() throws {
        let delegate = AKApplicationDelegate()
        var replies: [Bool] = []
        let sink: (@MainActor (Bool) -> Void)? = { replies.append($0) }
        delegate.replyToTermination = try #require(sink)
        #expect(delegate.applicationShouldTerminate(.shared) == .terminateNow)
        akTerminationObserve(for: .milliseconds(250))
        #expect(replies.isEmpty)
    }

    @Test(.timeLimit(.minutes(2)))
    func delegateReleaseDoesNotDropPendingReply() throws {
        var replies: [Bool] = []
        let sink: (@MainActor (Bool) -> Void)? = { replies.append($0) }
        weak var releasedDelegate: AKApplicationDelegate?
        do {
            let delegate = AKApplicationDelegate()
            releasedDelegate = delegate
            delegate.replyToTermination = try #require(sink)
            delegate.terminationFlush = {}
            delegate.terminationFlushDeadline = .milliseconds(200)
            #expect(delegate.applicationShouldTerminate(.shared) == .terminateLater)
        }
        #expect(releasedDelegate == nil)
        akTerminationSpin { !replies.isEmpty }
        #expect(replies == [true])
        akTerminationObserve(for: .milliseconds(500))
        #expect(replies == [true])
    }
}
#endif
