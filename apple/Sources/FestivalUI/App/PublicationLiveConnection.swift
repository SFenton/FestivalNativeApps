import Foundation
import FestivalCore
import SwiftUI

// MARK: - Live connection owner

/// Owns the one live publication socket of a ``FestivalSession`` (issue #304), like the
/// web's single shared `useAppWebSocket` connection.
///
/// Windows hold **demand** with a token while their scene is active or inactive, and give
/// it back in the background or when they close, so iPad multiple windows share one socket
/// and a backgrounded app keeps none open. Coming back to the foreground re-reads the
/// publication at once (the loop's first round), like the web's resume recovery.
@MainActor
final class PublicationLiveConnection {
    private let socket: any SyncHintSocket
    private let legacySocket: any PublicationLiveSocket
    private let sleep: @Sendable (Duration) async throws -> Void
    private let randomUnit: @Sendable () -> Double
    private var legacyOnly = false
    private var demand: Set<UUID> = []
    private var task: Task<Void, Never>?
    private var syncHintsUnsupportedUntil: [URL: Date] = [:]
    private var v2UnsupportedUntil: [URL: Date] = [:]

    /// Create an idle connection owner.
    ///
    /// - Parameters:
    ///   - socket: Opens the public `/api/ws` socket.
    ///   - sleep: Waits between reconnect attempts (injectable for tests).
    init(
        socket: any SyncHintSocket = URLSessionSyncHintSocket(),
        legacySocket: any PublicationLiveSocket = URLSessionPublicationLiveSocket(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        randomUnit: @escaping @Sendable () -> Double = {
            Double.random(in: 0...1)
        }
    ) {
        self.socket = socket
        self.legacySocket = legacySocket
        self.sleep = sleep
        self.randomUnit = randomUnit
    }

    /// Legacy-loop compatibility for publication-only tests.
    convenience init(
        socket legacySocket: any PublicationLiveSocket,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.init(
            socket: UnsupportedSyncHintSocket(),
            legacySocket: legacySocket,
            sleep: sleep,
            randomUnit: { 0 }
        )
        self.legacyOnly = true
    }

    /// Whether the live loop is running.
    var isRunning: Bool { task != nil }

    /// Hold demand for one window; the first holder starts the loop.
    ///
    /// - Parameters:
    ///   - token: The window's stable token.
    ///   - session: The session whose publication the loop refreshes.
    func acquire(_ token: UUID, session: FestivalSession) {
        demand.insert(token)
        guard task == nil, (try? session.client()) != nil else { return }
        let socket = socket
        let legacySocket = legacySocket
        let sleep = sleep
        let randomUnit = randomUnit
        let legacyOnly = legacyOnly
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            await session.songsSyncEngine.waitForInitialAttempt(timeout: .seconds(2))
            guard !Task.isCancelled else { return }
            await self.run(
                session: session,
                socket: socket,
                legacySocket: legacySocket,
                sleep: sleep,
                randomUnit: randomUnit,
                legacyOnly: legacyOnly
            )
        }
    }

    /// Give back one window's demand; the last holder stops the loop and closes the socket.
    ///
    /// - Parameter token: The window's token.
    func release(_ token: UUID) {
        demand.remove(token)
        guard demand.isEmpty else { return }
        task?.cancel()
        task = nil
    }

    /// Whether this launch keeps a live publication socket.
    ///
    /// On by default for the public service. Loopback needs explicit sync-hint or
    /// publication-live opt-in so existing fixtures remain deterministic.
    ///
    /// - Parameter environment: Launch environment.
    /// - Returns: True when the root should create a live connection.
    nonisolated static func isEnabled(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        #if DEBUG
        if environment["FST_LIVE_SYNC_HINTS"] == "1" { return true }
        if let raw = environment["FST_LIVE_PUBLICATION_UPDATES"] { return raw == "1" }
        if let raw = environment["FST_API_BASE_URL"], let host = URL(string: raw)?.host,
           ["localhost", "127.0.0.1", "::1"].contains(host) {
            return false
        }
        #endif
        return true
    }

    private func run(
        session: FestivalSession,
        socket: any SyncHintSocket,
        legacySocket: any PublicationLiveSocket,
        sleep: @escaping @Sendable (Duration) async throws -> Void,
        randomUnit: @escaping @Sendable () -> Double,
        legacyOnly: Bool
    ) async {
        var backoff = SyncHintReconnectBackoff()
        let dispatcher = SyncHintDispatcher(session: session)
        let client: FestivalAPI
        do { client = try session.client() } catch { return }
        if legacyOnly {
            await PublicationLiveUpdates.run(
                refresh: { try await session.refreshPublication().publicationId },
                url: { try client.liveUpdatesURL(publicationId: $0) },
                connect: { legacySocket.connect(to: $0) },
                sleep: sleep
            )
            return
        }
        let mayTryHints = !client.usesLoopbackOrigin
            || ProcessInfo.processInfo.environment["FST_LIVE_SYNC_HINTS"] == "1"
        if !mayTryHints {
            await Self.runLegacyFallback(
                session: session, socket: legacySocket, client: client,
                sleep: sleep, duration: .seconds(21_600)
            )
            return
        }
        while !Task.isCancelled {
            if let unsupportedUntil = syncHintsUnsupportedUntil[client.serviceOrigin] {
                let remaining = unsupportedUntil.timeIntervalSinceNow
                if remaining > 0 {
                    await Self.runLegacyFallback(
                        session: session, socket: legacySocket, client: client,
                        sleep: sleep, duration: .seconds(remaining)
                    )
                    continue
                }
                syncHintsUnsupportedUntil[client.serviceOrigin] = nil
            }
            var sawHello = false
            var openStarted: ContinuousClock.Instant?
            var fallback: Fallback?
            let v2 = (v2UnsupportedUntil[client.serviceOrigin]?.timeIntervalSinceNow ?? 0) <= 0
            let v1OfflinePoll: Task<Void, Never>? = v2 ? nil : Task { @MainActor in
                while !Task.isCancelled {
                    let interval = Self.fallbackPollInterval(session: session)
                    do {
                        try await sleep(interval)
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    session.offlineGlobalSyncEngine.syncIfNotBackedOff()
                    session.offlineSubjectSyncEngine.syncIfNotBackedOff()
                }
            }
            defer { v1OfflinePoll?.cancel() }
            do {
                for try await event in socket.connect(to: try client.syncHintsURL(version: v2 ? 2 : 1)) {
                    switch event {
                    case .opened:
                        openStarted = .now
                    case let .hint(hint):
                        if hint.isHello {
                            sawHello = true
                            openStarted = openStarted ?? .now
                        }
                        await dispatcher.dispatch(hint)
                    case .unsupported:
                        if v2 {
                            v2UnsupportedUntil[client.serviceOrigin] = Date().addingTimeInterval(21_600)
                            fallback = .v1
                        } else {
                            fallback = .legacy
                            syncHintsUnsupportedUntil[client.serviceOrigin] = Date().addingTimeInterval(21_600)
                        }
                        break
                    }
                    if fallback != nil { break }
                }
            } catch {
                if Task.isCancelled { return }
                if let busy = error as? SyncHintSocketHTTPError {
                    fallback = .poll(.seconds(busy.retryAfter ?? 60))
                }
            }
            if sawHello, let openStarted,
               ContinuousClock.now - openStarted >= .seconds(60) {
                backoff.reset()
            }
            if let fallback {
                switch fallback {
                case .v1: continue
                case .legacy:
                    await Self.runLegacyFallback(
                        session: session, socket: legacySocket, client: client,
                        sleep: sleep, duration: .seconds(21_600)
                    )
                case let .poll(duration):
                    await Self.runPollFallback(
                        session: session, sleep: sleep, duration: duration
                    )
                }
                continue
            }
            do {
                try await sleep(backoff.next(randomUnit: randomUnit()))
            } catch {
                return
            }
        }
    }

    private enum Fallback {
        case legacy
        case v1
        case poll(Duration)
    }

    private static func runLegacyFallback(
        session: FestivalSession,
        socket: any PublicationLiveSocket,
        client: FestivalAPI,
        sleep: @escaping @Sendable (Duration) async throws -> Void,
        duration: Duration
    ) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await PublicationLiveUpdates.run(
                    refresh: { try await session.refreshPublication().publicationId },
                    url: { try client.liveUpdatesURL(publicationId: $0) },
                    connect: { socket.connect(to: $0) },
                    sleep: sleep
                )
            }
            group.addTask {
                try? await sleep(duration)
            }
            group.addTask {
                let interval = await MainActor.run { Self.fallbackPollInterval(session: session) }
                try? await sleep(interval)
                guard !Task.isCancelled else { return }
                await poll(session: session, sleep: sleep)
            }
            await group.next()
            group.cancelAll()
        }
    }

    private static func runPollFallback(
        session: FestivalSession,
        sleep: @escaping @Sendable (Duration) async throws -> Void,
        duration: Duration
    ) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { try? await sleep(duration) }
            group.addTask { await poll(session: session, sleep: sleep) }
            await group.next()
            group.cancelAll()
        }
    }

    /// Fallback poll interval honoring server-advertised offline `minIntervalSec` when present.
    @MainActor
    static func fallbackPollInterval(session: FestivalSession) -> Duration {
        let candidates = [
            session.offlineGlobalSyncEngine.minIntervalSec,
            session.offlineSubjectSyncEngine.minIntervalSec,
        ].compactMap { $0 }.filter { $0 > 0 }
        return .seconds(candidates.max() ?? 600)
    }

    private static func poll(
        session: FestivalSession,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) async {
        while !Task.isCancelled {
            let previous = await MainActor.run { session.publicationId }
            _ = try? await session.refreshPublication()
            let changed = await MainActor.run {
                previous != session.publicationId
            }
            await MainActor.run {
                session.songsSyncEngine.sync(.poll)
                session.offlineGlobalSyncEngine.syncIfNotBackedOff()
                session.offlineSubjectSyncEngine.syncIfNotBackedOff()
                if changed {
                    session.artworkSyncEngine.requestRerun()
                }
            }
            let interval = await MainActor.run { Self.fallbackPollInterval(session: session) }
            do { try await sleep(interval) } catch { return }
        }
    }
}

private struct UnsupportedSyncHintSocket: SyncHintSocket {
    func connect(
        to url: URL
    ) -> AsyncThrowingStream<SyncHintSocketEvent, any Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(.unsupported)
            continuation.finish()
        }
    }
}

// MARK: - Window demand

/// Holds a window's live-update demand while its scene is not in the background.
private struct PublicationLiveUpdatesModifier: ViewModifier {
    let session: FestivalSession
    @Environment(\.scenePhase) private var scenePhase
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { update(scenePhase) }
            .onChange(of: scenePhase) { _, phase in update(phase) }
            .onDisappear { session.releaseLiveUpdates(token) }
    }

    /// Hold demand unless the scene is in the background.
    ///
    /// - Parameter phase: The window's scene phase.
    private func update(_ phase: ScenePhase) {
        if phase == .background {
            session.releaseLiveUpdates(token)
        } else {
            session.acquireLiveUpdates(token)
        }
    }
}

extension View {
    /// Keep the session's live publication socket open while this window is in the
    /// foreground (issue #304). Apply once per window root.
    ///
    /// - Parameter session: Shared app session.
    /// - Returns: The view, holding live-update demand.
    func publicationLiveUpdates(session: FestivalSession) -> some View {
        modifier(PublicationLiveUpdatesModifier(session: session))
    }
}
