import Foundation
import FestivalCore
import Network
import Observation
import OSLog
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Always-on, single-flight Songs catalogue synchronization.
@MainActor
@Observable
final class SongsSyncEngine {
    nonisolated private static let log = Logger(
        subsystem: "com.sfenton.festivalscoretracker", category: "songs-sync"
    )

    enum Trigger: Equatable, Sendable {
        case launch
        case foreground
        case hint
        case publication
        case connectivity
        case pull
        case clearAll
        case poll
    }

    private enum Mode: Equatable {
        case sync
        case legacySongs(lastProbe: Date)
    }

    @ObservationIgnored
    private weak var session: FestivalSession?
    @ObservationIgnored
    private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored
    private let randomUnit: @Sendable () -> Double
    @ObservationIgnored
    nonisolated(unsafe) private var observations: [NSObjectProtocol] = []
    @ObservationIgnored
    private var pathMonitor: NWPathMonitor?
    @ObservationIgnored
    private var runTask: Task<Void, Never>?
    @ObservationIgnored
    private var coalescingTask: Task<Void, Never>?
    @ObservationIgnored
    private var retryTask: Task<Void, Never>?
    @ObservationIgnored
    private var pendingTrigger: Trigger?
    @ObservationIgnored
    private var runGeneration = 0
    @ObservationIgnored
    private var lastRun: Date = .distantPast
    @ObservationIgnored
    private var mode = Mode.sync
    @ObservationIgnored
    private var lastPathSatisfied = false
    @ObservationIgnored
    private var fixtureScenario: Bool
    @ObservationIgnored
    private var behindTarget: SyncPosition?
    @ObservationIgnored
    private var behindTargetAttempt = 0

    init(
        session: FestivalSession,
        sleep: @escaping @Sendable (Duration) async throws -> Void = {
            try await Task.sleep(for: $0)
        },
        randomUnit: @escaping @Sendable () -> Double = {
            Double.random(in: 0...1)
        }
    ) {
        self.session = session
        self.sleep = sleep
        self.randomUnit = randomUnit
        fixtureScenario = ProcessInfo.processInfo.environment[
            "FST_FIXTURE_SCENARIO"
        ] != nil
    }

    deinit {
        observations.forEach(NotificationCenter.default.removeObserver)
        pathMonitor?.cancel()
        runTask?.cancel()
        coalescingTask?.cancel()
        retryTask?.cancel()
    }

    /// Load the cold durable snapshot and start always-on observation.
    func start() {
        guard !fixtureScenario else { return }
        guard pathMonitor == nil else { return }
        Task { @MainActor [weak self] in
            await self?.session?.loadSongsFromDisk()
            self?.sync(.launch)
        }
        observeLifecycle()
        observeConnectivity()
    }

    /// Trigger a coalesced sync, without consulting any artwork network gate.
    func sync(_ trigger: Trigger) {
        guard !fixtureScenario, session?.isClearingSongs != true else { return }
        if trigger == .foreground {
            let elapsed = Date().timeIntervalSince(lastRun)
            guard elapsed >= 15 else { return }
        }
        if runTask != nil {
            pendingTrigger = Self.priority(pendingTrigger ?? trigger)
            return
        }
        coalescingTask?.cancel()
        coalescingTask = Task { @MainActor [weak self] in
            if trigger != .launch, trigger != .clearAll, trigger != .pull {
                try? await self?.sleep(.milliseconds(250))
            }
            guard !Task.isCancelled, let self,
                  self.session?.isClearingSongs != true else { return }
            self.beginRun(trigger)
        }
    }

    /// Dispatch one behind-target hint with deterministic coalescing and jitter.
    func hint(_ hint: SyncHint) {
        guard !fixtureScenario, session?.isClearingSongs != true else { return }
        Task { @MainActor [weak self] in
            guard let self, self.session?.isClearingSongs != true,
                  let target = hint.positions["songs"] else { return }
            let current = await self.session?.songsStore.snapshot().position
                .flatMap { try? SyncPosition(rawValue: $0) }
            guard current?.isBehind(target) ?? true else { return }
            self.behindTarget = target
            self.behindTargetAttempt = 0
            let base = self.sleep
            self.coalescingTask?.cancel()
            self.coalescingTask = Task { @MainActor [weak self] in
                try? await base(.milliseconds(250))
                let spread = SongsSyncEngine.hintJitterDelay(
                    spreadMs: hint.spreadMs,
                    randomUnit: self?.randomUnit() ?? 0
                )
                try? await base(.milliseconds(spread))
                guard !Task.isCancelled, let self,
                      self.session?.isClearingSongs != true else { return }
                self.beginRun(.hint)
            }
        }
    }

    /// Cancel in-flight work before a clear; the explicit clear caller starts again.
    func cancelForClear() {
        runGeneration += 1
        runTask?.cancel()
        runTask = nil
        coalescingTask?.cancel()
        coalescingTask = nil
        retryTask?.cancel()
        retryTask = nil
        pendingTrigger = nil
        behindTarget = nil
        behindTargetAttempt = 0
    }

    private func beginRun(_ trigger: Trigger) {
        guard runTask == nil else {
            pendingTrigger = Self.priority(pendingTrigger ?? trigger)
            return
        }
        let generation = runGeneration
        lastRun = .now
        runTask = Task { @MainActor [weak self] in
            await self?.run(trigger, generation: generation)
            guard let self, generation == self.runGeneration else { return }
            self.runTask = nil
            if let pending = self.pendingTrigger {
                self.pendingTrigger = nil
                self.sync(pending)
            }
        }
    }

    private func run(_ trigger: Trigger, generation: Int) async {
        guard let session, generation == runGeneration, !fixtureScenario else { return }
        if case let .legacySongs(lastProbe) = mode,
           Date().timeIntervalSince(lastProbe) < 21_600,
           trigger != .pull, trigger != .clearAll, trigger != .publication {
            await loadLegacySongs(
                session: session, enterLegacyMode: false, persist: true
            )
            return
        }
        do {
            let client = try session.client()
            let saved = await session.songsStore.snapshot()
            let result = try await client.syncManifest(
                appVersion: Self.currentAppVersion,
                cursor: saved.cursor,
                etag: saved.etag,
                domains: ["songs"],
                policy: .songs
            )
            guard generation == runGeneration else { return }
            switch result {
            case .notModified:
                mode = .sync
                if session.committedCatalogPayload == nil
                    || session.committedCatalogPayload?.isStale == true,
                   let payload = try await session.songsStore.catalogPayload() {
                    _ = await acceptWithLedgerLagRetries(
                        payload, session: session, generation: generation
                    )
                }
                await evaluateBehindTarget(session: session)
            case let .changed(manifest, etag, _):
                guard let domain = manifest.domains.songs else {
                    await enterLegacyMode(session: session)
                    return
                }
                guard domain.status == .ready else {
                    mode = .sync
                    await loadLegacySongs(
                        session: session,
                        enterLegacyMode: false,
                        persist: saved.cursor == nil
                    )
                    scheduleFailureRetry(attempt: 0)
                    return
                }
                do {
                    let payload = try await session.songsStore.apply(
                        domain, cursor: manifest.cursor, etag: etag
                    )
                    if await acceptWithLedgerLagRetries(
                        payload, session: session, generation: generation
                    ) {
                        mode = .sync
                        await evaluateBehindTarget(session: session)
                    }
                } catch SongsSyncStoreError.diverged {
                    guard generation == runGeneration else { return }
                    await session.songsStore.clear()
                    let retry = try await client.syncManifest(
                        appVersion: Self.currentAppVersion,
                        cursor: nil,
                        etag: nil,
                        domains: ["songs"],
                        policy: .songs
                    )
                    guard generation == runGeneration,
                          case let .changed(clean, cleanETag, _) = retry,
                          let cleanDomain = clean.domains.songs,
                          cleanDomain.status == .ready else { return }
                    let payload = try await session.songsStore.apply(
                        cleanDomain, cursor: clean.cursor, etag: cleanETag
                    )
                    _ = await acceptWithLedgerLagRetries(
                        payload, session: session, generation: generation
                    )
                    await evaluateBehindTarget(session: session)
                }
            }
        } catch let error as FestivalAPIError {
            guard !Task.isCancelled, generation == runGeneration,
                  !session.isClearingSongs else { return }
            if case let .httpStatus(status) = error, status == 400 || status == 404 {
                await enterLegacyMode(session: session)
                return
            }
            scheduleFailureRetry(attempt: 0)
        } catch {
            guard !Task.isCancelled, generation == runGeneration,
                  !session.isClearingSongs else { return }
            scheduleFailureRetry(attempt: 0)
        }
    }

    private func acceptWithLedgerLagRetries(
        _ initial: CatalogPayload, session: FestivalSession, generation: Int
    ) async -> Bool {
        let delays = Self.ledgerLagDelays
        var candidate = initial
        for (index, delay) in delays.enumerated() {
            guard generation == runGeneration else { return false }
            if index > 0 {
                if delay > 0 {
                    do { try await sleep(.seconds(delay)) } catch { return false }
                }
                guard generation == runGeneration else { return false }
                if let refreshed = await refreshSongsForLedgerLag(
                    session: session, generation: generation
                ) {
                    candidate = refreshed
                }
            }
            if await session.acceptSyncedCatalog(candidate) { return true }
            guard index < delays.count - 1 else { break }
        }
        do {
            let fallback = try await session.client().catalog()
            return await session.applyLegacySongsPayload(fallback)
        } catch {
            return false
        }
    }

    private func refreshSongsForLedgerLag(
        session: FestivalSession, generation: Int
    ) async -> CatalogPayload? {
        do {
            let client = try session.client()
            let saved = await session.songsStore.snapshot()
            let result = try await client.syncManifest(
                appVersion: Self.currentAppVersion,
                cursor: saved.cursor,
                etag: saved.etag,
                domains: ["songs"],
                policy: .songs
            )
            guard generation == runGeneration else { return nil }
            switch result {
            case .notModified:
                return try await session.songsStore.catalogPayload()
            case let .changed(manifest, etag, _):
                guard let domain = manifest.domains.songs,
                      domain.status == .ready else { return nil }
                return try await session.songsStore.apply(
                    domain, cursor: manifest.cursor, etag: etag
                )
            }
        } catch {
            Self.log.debug(
                "Songs ledger-lag refresh failed: \(error.localizedDescription)"
            )
            return nil
        }
    }

    private func enterLegacyMode(session: FestivalSession) async {
        mode = .legacySongs(lastProbe: .now)
        await loadLegacySongs(
            session: session, enterLegacyMode: true, persist: true
        )
    }

    private func loadLegacySongs(
        session: FestivalSession, enterLegacyMode: Bool, persist: Bool
    ) async {
        do {
            let (payload, rawData) = try await session.client().catalogWithRawJSON()
            if persist {
                do {
                    try await session.songsStore.persistLegacy(
                        rawData: rawData, payload: payload
                    )
                } catch {
                    Self.log.error(
                        "Legacy songs snapshot persistence failed: \(error.localizedDescription)"
                    )
                }
            }
            _ = await session.applyLegacySongsPayload(payload)
            if enterLegacyMode {
                mode = .legacySongs(lastProbe: .now)
            }
        } catch {
            guard !Task.isCancelled, !session.isClearingSongs else { return }
            scheduleFailureRetry(attempt: 0)
        }
    }

    private func scheduleFailureRetry(attempt: Int) {
        guard session?.isClearingSongs != true else { return }
        retryTask?.cancel()
        let delay = Self.behindTargetRetryDelays[min(attempt, 2)]
        retryTask = Task { @MainActor [weak self] in
            try? await self?.sleep(.seconds(delay))
            guard !Task.isCancelled else { return }
            self?.sync(.hint)
        }
    }

    private func evaluateBehindTarget(session: FestivalSession) async {
        guard let target = behindTarget else { return }
        let current = await session.songsStore.snapshot().position
            .flatMap { try? SyncPosition(rawValue: $0) }
        if current?.isBehind(target) == false {
            behindTarget = nil
            behindTargetAttempt = 0
            retryTask?.cancel()
            retryTask = nil
            return
        }
        guard behindTargetAttempt < Self.behindTargetRetryDelays.count else { return }
        let delay = Self.behindTargetRetryDelays[behindTargetAttempt]
        behindTargetAttempt += 1
        retryTask?.cancel()
        retryTask = Task { @MainActor [weak self] in
            try? await self?.sleep(.seconds(delay))
            guard !Task.isCancelled else { return }
            self?.sync(.hint)
        }
    }

    private func observeLifecycle() {
        let center = NotificationCenter.default
        var names: [Notification.Name] = []
        #if os(iOS)
        names = [
            UIScene.didActivateNotification,
            UIScene.willEnterForegroundNotification,
        ]
        #elseif os(macOS)
        names = [NSApplication.didBecomeActiveNotification]
        #endif
        for name in names {
            observations.append(center.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.sync(.foreground) }
            })
        }
    }

    private func observeConnectivity() {
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "SongsSyncEngine.Path")
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let recovered = satisfied && !self.lastPathSatisfied
                self.lastPathSatisfied = satisfied
                if recovered { self.sync(.connectivity) }
            }
        }
        monitor.start(queue: queue)
        pathMonitor = monitor
    }

    private static func priority(
        _ trigger: Trigger?
    ) -> Trigger {
        guard let trigger else { return .hint }
        return trigger
    }

    static var currentAppVersion: String {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment[
            "FST_DEBUG_SYNC_APP_VERSION"
        ], !override.isEmpty {
            return override
        }
        #endif
        return Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "0.1.0"
    }

    nonisolated static let ledgerLagDelays: [Double] = [0, 2, 3, 5]
    nonisolated static let behindTargetRetryDelays = [5, 15, 30]

    nonisolated static func hintJitterDelay(
        spreadMs: Int, randomUnit: Double
    ) -> Int {
        let bounded = min(30_000, max(0, spreadMs))
        return Int(Double(bounded) * min(1, max(0, randomUnit)))
    }
}
