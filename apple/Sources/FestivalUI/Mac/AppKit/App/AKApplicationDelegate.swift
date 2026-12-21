#if os(macOS)
import AppKit
import CoreFoundation
import os

// MARK: - Termination

/// Outcome of the bounded terminate-time artwork flush.
enum AKTerminationFlush: Equatable, Sendable { case flushed, timedOut }

/// Single-claim state for the detached flush and its deadline.
private struct FlushGate: Sendable {
    var done = false
    var task: Task<Void, Never>?
}

// MARK: - Application

/// One native application delegate; it retains the only primary window and menu bar.
@MainActor
public final class AKApplicationDelegate: NSObject, NSApplicationDelegate {
    private var main: AKMainWindowController?
    var terminationFlush: (@Sendable () async -> Void)?
    var replyToTermination: @MainActor (Bool) -> Void = {
        NSApplication.shared.reply(toApplicationShouldTerminate: $0)
    }
    var terminationFlushDeadline: Duration = .seconds(1)
    private var terminationPending = false

    /// Create the production shell only after AppKit finishes launching.
    public override init() { super.init() }

    /// - Parameter main: A retained primary window backed by an isolated session.
    init(main: AKMainWindowController) {
        self.main = main
        super.init()
    }

    /// Installs the native shell and shared process model once.
    public func applicationDidFinishLaunching(_ notification: Notification) {
        let main = self.main ?? AKMainWindowController(model: MacAppModel())
        self.main = main
        NSApplication.shared.mainMenu = AKMainMenu.build(owner: main)
        main.show()
    }

    /// Reopens the same primary window instead of allocating another shell.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let main, main.window?.isVisible != true else { return true }
        main.show()
        return false
    }

    /// File > Close preserves the session for Dock reopen. Quit remains explicit.
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Flushes artwork once without denying Quit or blocking its modal run loop.
    /// - Parameter sender: The application requesting termination.
    /// - Returns: Later for a bounded flush, or now when there is no session.
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminationPending { return .terminateCancel }
        guard let flush = terminationFlush ?? main.map({ Self.artworkFlush(for: $0.model.session) })
        else { return .terminateNow }
        terminationPending = true
        let reply = replyToTermination
        Self.flushBeforeTermination(flush: flush, deadline: terminationFlushDeadline) { [weak self] _ in
            self?.terminationPending = false
            reply(true)
        }
        return .terminateLater
    }

    /// Captures both persistence actors without requiring a later MainActor hop.
    /// - Parameter session: The primary window's shared artwork and sync stores.
    /// - Returns: A detached-safe flush followed by sync-store temporary-file maintenance.
    static func artworkFlush(for session: FestivalSession) -> @Sendable () async -> Void {
        let artwork = session.artwork, store = session.syncStateStore
        return { await artwork.flushPersistence(); await store.sweepTemporaryFiles() }
    }

    /// Starts a detached flush and delivers exactly one bounded outcome on the main run loop.
    /// - Parameters:
    ///   - flush: The persistence work; timeout cancellation is best effort.
    ///   - deadline: The maximum wait, clamped to zero through ten seconds.
    ///   - deliver: The once-only outcome delivered in default, modal and event-tracking modes.
    nonisolated static func flushBeforeTermination(
        flush: @escaping @Sendable () async -> Void, deadline: Duration,
        deliver: @escaping @MainActor (AKTerminationFlush) -> Void
    ) {
        let gate = OSAllocatedUnfairLock(initialState: FlushGate())
        let fire: @Sendable (AKTerminationFlush) -> Void = { outcome in
            let result: (Bool, Task<Void, Never>?) = gate.withLock { state in
                guard !state.done else { return (false, nil) }
                state.done = true
                let task = state.task
                state.task = nil
                return (true, task)
            }
            guard result.0 else { return }
            if outcome == .timedOut { result.1?.cancel() }
            CFRunLoopPerformBlock(
                CFRunLoopGetMain(),
                [RunLoop.Mode.default, .modalPanel, .eventTracking].map(\.rawValue) as CFArray
            ) {
                MainActor.assumeIsolated { deliver(outcome) }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        let timer = DispatchWorkItem { fire(.timedOut) }
        let task = Task.detached(priority: .userInitiated) {
            await flush()
            fire(.flushed)
        }
        gate.withLock { state in
            if !state.done { state.task = task }
        }
        let d = min(max(deadline, .zero), .seconds(10))
        let (s, a) = d.components
        let ns = Int(s) * 1_000_000_000 + Int(a / 1_000_000_000)
        DispatchQueue.global(qos: .userInitiated).asyncAfter(
            deadline: .now() + .nanoseconds(ns), execute: timer
        )
    }

    /// The window frame and sidebar persist; AppKit state restoration stays off.
    public func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
#endif
