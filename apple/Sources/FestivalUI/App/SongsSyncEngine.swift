import Foundation
import FestivalCore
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
final class SongsSyncEngine: SyncDomainEngine {
    var domain: SyncDomainID { .songs }
    private(set) var activity: SyncDomainActivity = .idle(lastCompleted: nil)
    private(set) var lastCompleted: Date?
    private(set) var isColdOrBulk = false
    @ObservationIgnored private var connectivityObservation = false
    @ObservationIgnored private var manualSyncPending = false
    @ObservationIgnored private var pendingSavedSnapshot = false
    var syncConnectivity: SyncConnectivityState { session?.syncActivity.connectivity ?? .unknown }
    func syncNow() {
        guard !fixtureScenario, session?.isClearingSongs != true else { return }
        manualSyncPending = true
        activity = .syncing(nil)
        sync(.pull)
        session?.shopSyncEngine.sync(.pull)
    }
    func clear() async -> SyncClearResult { await session?.songsStore.clear() == true ? .cleared : .failed("Couldn’t clear the song list.") }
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

    enum CatalogMode: Equatable {
        case unknown
        case live
        case legacySongs
    }

    private enum Mode: Equatable {
        case unknown
        case sync
        case legacySongs(lastProbe: Date)
    }

    private struct StagingWaiter {
        let token: UUID
        let target: Int
        let continuation: CheckedContinuation<CatalogPayload?, Never>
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
    @ObservationIgnored
    private var runTask: Task<Void, Never>?
    @ObservationIgnored
    private var coalescingTask: Task<Void, Never>?
    @ObservationIgnored
    private var retryTask: Task<Void, Never>?
    @ObservationIgnored
    private var pendingTrigger: Trigger?
    @ObservationIgnored
    private var coalescingTrigger: Trigger?
    @ObservationIgnored
    private var runGeneration = 0
    @ObservationIgnored
    private var lastRun: Date = .distantPast
    @ObservationIgnored
    private var mode = Mode.unknown
    @ObservationIgnored
    private var stagingWaiter: StagingWaiter?
    @ObservationIgnored
    private var stagingTimeoutTask: Task<Void, Never>?
    @ObservationIgnored
    private var lastPathSatisfied: Bool? = nil
    @ObservationIgnored
    private var fixtureScenario: Bool
    @ObservationIgnored
    private var behindTarget: SyncPosition?
    @ObservationIgnored
    private var behindTargetAttempt = 0
    @ObservationIgnored
    private var diskSeed: Task<Void, Never>?
    @ObservationIgnored
    private var initialAttemptStarted = false
    @ObservationIgnored
    private var initialAttemptSettled = false
    @ObservationIgnored
    var initialAttemptTimeoutOverride: Duration?
    @ObservationIgnored
    var stagingTimeoutOverride: Duration?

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
        runTask?.cancel()
        coalescingTask?.cancel()
        retryTask?.cancel()
        stagingWaiter?.continuation.resume(returning: nil)
        stagingWaiter = nil
        stagingTimeoutTask?.cancel()
    }

    /// Which catalogue source the engine has established for publication staging.
    var catalogMode: CatalogMode {
        switch mode {
        case .unknown: .unknown
        case .sync: .live
        case .legacySongs: .legacySongs
        }
    }

    /// Load the cold durable snapshot and start always-on observation.
    func start() {
        guard !fixtureScenario else { return }
        guard !connectivityObservation else { return }
        initialAttemptStarted = true
        if let store = session?.songsStore {
            // The main actor is busy building the first screen; the file read runs beside it.
            Task.detached(priority: .userInitiated) { _ = await store.snapshot() }
        }
        let seed = Task { @MainActor [weak self] () -> Void in
            await self?.session?.loadSongsFromDisk()
        }
        diskSeed = seed
        Task { @MainActor [weak self] in
            await seed.value
            self?.diskSeed = nil
            await self?.session?.refreshSongsStorage()
            self?.sync(.launch)
        }
        observeLifecycle()
        observeConnectivity()
    }

    /// Trigger a coalesced sync, without consulting any artwork network gate.
    func sync(_ trigger: Trigger) {
        guard !fixtureScenario, session?.isClearingSongs != true else { return }
        if trigger == .launch { initialAttemptStarted = true }
        if trigger == .foreground {
            let elapsed = Date().timeIntervalSince(lastRun)
            guard elapsed >= 15 else { return }
        }
        if runTask != nil {
            pendingTrigger = Self.priority(pendingTrigger, trigger)
            return
        }
        if let coalescingTrigger {
            let selected = Self.priority(coalescingTrigger, trigger)
            guard selected != coalescingTrigger else { return }
            self.coalescingTrigger = selected
        } else {
            coalescingTrigger = trigger
        }
        coalescingTask?.cancel()
        let scheduledTrigger = coalescingTrigger ?? trigger
        coalescingTask = Task { @MainActor [weak self] in
            if scheduledTrigger != .launch,
               scheduledTrigger != .clearAll,
               scheduledTrigger != .pull {
                try? await self?.sleep(.milliseconds(250))
            }
            guard !Task.isCancelled, let self,
                  self.session?.isClearingSongs != true else { return }
            self.coalescingTrigger = nil
            self.beginRun(scheduledTrigger)
        }
    }

    /// Wait for the launch's local snapshot read, never for the network. Returns at once when none is running.
    ///
    /// Pages ask for the catalogue in the same main-actor turn that starts the read, so without this they always
    /// miss the saved songs and wait for the first sync instead.
    func waitForDiskSeed() async {
        await diskSeed?.value
    }

    /// Wait for the launch attempt without gating sessions that never started it.
    func waitForInitialAttempt(timeout: Duration) async {
        guard initialAttemptStarted, !initialAttemptSettled else { return }
        let deadline = ContinuousClock.now.advanced(
            by: initialAttemptTimeoutOverride ?? timeout
        )
        while initialAttemptStarted, !initialAttemptSettled,
              ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(10))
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
            if let coalescingTrigger = self.coalescingTrigger {
                self.coalescingTrigger = Self.priority(coalescingTrigger, .hint)
                return
            }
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

    /// Wait for a live Songs delta to supply the catalogue for one publication stage.
    ///
    /// - Parameter target: Minimum observed publication required by the stage.
    /// - Returns: The delta payload, or nil when the engine fails or times out.
    func catalogForStaging(_ target: Int) async -> CatalogPayload? {
        stagingWaiter?.continuation.resume(returning: nil)
        stagingTimeoutTask?.cancel()
        let token = UUID()
        let base = sleep
        let timeout = stagingTimeoutOverride ?? .seconds(10)
        return await withCheckedContinuation { continuation in
            stagingWaiter = StagingWaiter(
                token: token, target: target, continuation: continuation
            )
            stagingTimeoutTask = Task { @MainActor [weak self] in
                try? await base(timeout)
                self?.finishStagingWaiter(token: token, payload: nil)
            }
            sync(.publication)
        }
    }

    /// Deliver the catalogue accepted from a v6 run to the publication stage waiting for it.
    @discardableResult
    func deliverCatalogForStaging(_ payload: CatalogPayload) -> Bool {
        guard let stagingWaiter,
              payload.observedPublicationId >= stagingWaiter.target else {
            return false
        }
        finishStagingWaiter(
            token: stagingWaiter.token, payload: payload
        )
        return true
    }

    private func finishStagingWaiter(token: UUID, payload: CatalogPayload?) {
        guard stagingWaiter?.token == token, let waiter = stagingWaiter else { return }
        stagingWaiter = nil
        stagingTimeoutTask?.cancel()
        stagingTimeoutTask = nil
        waiter.continuation.resume(returning: payload)
    }

    /// Cancel in-flight work before a clear; the explicit clear caller starts again.
    func cancelForClear() {
        manualSyncPending = false
        pendingSavedSnapshot = false
        activity = .idle(lastCompleted: lastCompleted)
        runGeneration += 1
        runTask?.cancel()
        runTask = nil
        coalescingTask?.cancel()
        coalescingTask = nil
        coalescingTrigger = nil
        retryTask?.cancel()
        retryTask = nil
        pendingTrigger = nil
        behindTarget = nil
        behindTargetAttempt = 0
        stagingWaiter?.continuation.resume(returning: nil)
        stagingWaiter = nil
        stagingTimeoutTask?.cancel()
        stagingTimeoutTask = nil
    }

    private func beginRun(_ trigger: Trigger) {
        guard runTask == nil else {
            pendingTrigger = Self.priority(pendingTrigger, trigger)
            return
        }
        isColdOrBulk = false
        if trigger == .pull || trigger == .clearAll || trigger == .publication {
            manualSyncPending = false
        }
        let generation = runGeneration
        lastRun = .now
        runTask = Task { @MainActor [weak self] in
            await self?.run(trigger, generation: generation)
            guard let self, generation == self.runGeneration else { return }
            self.runTask = nil
            if case .syncing = self.activity, !self.manualSyncPending {
                self.activity = .idle(lastCompleted: self.lastCompleted)
            }
            if trigger == .launch {
                self.initialAttemptSettled = true
                LaunchTimeline.mark("songs.sync.settled")
            }
            if let pending = self.pendingTrigger {
                self.pendingTrigger = nil
                if self.manualSyncPending { self.activity = .syncing(nil) }
                self.sync(pending)
            }
        }
    }

    private func run(_ trigger: Trigger, generation: Int) async {
        guard let session, generation == runGeneration, !fixtureScenario else { return }
        defer {
            if generation == runGeneration, !manualSyncPending, case .syncing = activity {
                activity = .idle(lastCompleted: lastCompleted)
            }
            if generation == runGeneration, !manualSyncPending,
               case .paused(.offline) = activity,
               syncConnectivity == .online {
                activity = .failed
            }
        }
        if syncConnectivity == .offline {
            activity = .paused(.offline)
            return
        }
        let saved = await session.songsStore.snapshot()
        guard !Task.isCancelled, generation == runGeneration,
              !session.isClearingSongs else { return }
        let committedSnapshot = session.committedCatalogPayload
        let hasPendingDiskSnapshot = pendingSavedSnapshot
            || (saved.publicationId > 0
                && (committedSnapshot == nil
                    || committedSnapshot?.isStale == true
                    || saved.publicationId > (committedSnapshot?.observedPublicationId ?? 0)))
        if !hasPendingDiskSnapshot,
           case let .legacySongs(lastProbe) = mode,
           Date().timeIntervalSince(lastProbe) < 21_600,
           trigger != .pull, trigger != .clearAll, trigger != .publication {
            if let committed = committedSnapshot, !committed.isStale {
                do {
                    let publication = try await session.client().publication(force: true)
                    if publication.publicationId == committed.observedPublicationId {
                        settle()
                        return
                    }
                } catch {
                    // The bounded legacy read below is the recovery path.
                }
            }
            if await loadLegacySongs(
                session: session, enterLegacyMode: false, persist: true, generation: generation
            ) {
                guard !Task.isCancelled, generation == runGeneration,
                      !session.isClearingSongs else { return }
                settle()
            } else {
                guard !Task.isCancelled, generation == runGeneration,
                      !session.isClearingSongs else { return }
                markFailed()
            }
            return
        }
        if !hasPendingDiskSnapshot,
           case let .legacySongs(lastProbe) = mode,
           trigger == .pull,
           Date().timeIntervalSince(lastProbe) < 600 {
            if await loadLegacySongs(
                session: session, enterLegacyMode: false, persist: true, generation: generation
            ) {
                guard !Task.isCancelled, generation == runGeneration,
                      !session.isClearingSongs else { return }
                settle()
            } else {
                guard !Task.isCancelled, generation == runGeneration,
                      !session.isClearingSongs else { return }
                markFailed()
            }
            return
        }
        do {
            let client = try session.client()
            if saved.totalCount == 0 {
                isColdOrBulk = true
                if case .syncing = activity {} else { activity = .syncing(nil) }
            }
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
                let committed = session.committedCatalogPayload
                let needsCommit = committed == nil
                    || committed?.isStale == true
                    || pendingSavedSnapshot
                    || (saved.publicationId > 0
                        && saved.publicationId > (committed?.observedPublicationId ?? 0))
                if needsCommit {
                    if let payload = try await session.songsStore.catalogPayload() {
                        let accepted = await acceptWithLedgerLagRetries(
                            payload, session: session, generation: generation
                        )
                        guard !Task.isCancelled, generation == runGeneration,
                              !session.isClearingSongs else { return }
                        if !accepted {
                            pendingSavedSnapshot = true
                            markFailed()
                            scheduleFailureRetry(attempt: 0)
                            return
                        }
                    }
                    pendingSavedSnapshot = false
                }
                settle()
                await session.refreshSongsStorage()
                await evaluateBehindTarget(session: session)
            case let .changed(manifest, etag, _):
                guard let domain = manifest.domains.songs else {
                    await enterLegacyMode(session: session, generation: generation)
                    return
                }
                guard domain.status == .ready else {
                    mode = .sync
                    let accepted = await loadLegacySongs(
                        session: session,
                        enterLegacyMode: false,
                        persist: saved.cursor == nil,
                        generation: generation
                    )
                    guard !Task.isCancelled, generation == runGeneration,
                          !session.isClearingSongs else { return }
                    if accepted {
                        pendingSavedSnapshot = false
                        settle()
                    } else {
                        markFailed()
                    }
                    scheduleFailureRetry(attempt: 0)
                    return
                }
                mode = .sync
                if !domain.items.isEmpty || domain.reset || !domain.removed.isEmpty {
                    if domain.reset { isColdOrBulk = true }
                    if case .syncing = activity {} else { activity = .syncing(nil) }
                }
                do {
                    let payload = try await session.songsStore.apply(
                        domain, cursor: manifest.cursor, etag: etag
                    )
                    let accepted = await acceptWithLedgerLagRetries(
                        payload, session: session, generation: generation
                    )
                    guard !Task.isCancelled, generation == runGeneration,
                          !session.isClearingSongs else { return }
                    if accepted {
                        pendingSavedSnapshot = false
                        settle()
                        await session.refreshSongsStorage()
                        mode = .sync
                        await evaluateBehindTarget(session: session)
                    } else {
                        pendingSavedSnapshot = true
                        markFailed()
                        await session.refreshSongsStorage()
                        scheduleFailureRetry(attempt: 0)
                    }
                } catch SongsSyncStoreError.diverged {
                    guard generation == runGeneration else { return }
                    pendingSavedSnapshot = false
                    await session.songsStore.clear()
                    let retry: SyncManifestResult
                    do {
                        retry = try await client.syncManifest(
                            appVersion: Self.currentAppVersion,
                            cursor: nil,
                            etag: nil,
                            domains: ["songs"],
                            policy: .songs
                        )
                    } catch {
                        await session.refreshSongsStorage()
                        throw error
                    }
                    guard generation == runGeneration else { return }
                    guard case let .changed(clean, cleanETag, _) = retry,
                          let cleanDomain = clean.domains.songs,
                          cleanDomain.status == .ready else {
                        await session.refreshSongsStorage()
                        markFailed()
                        scheduleFailureRetry(attempt: 0)
                        return
                    }
                    isColdOrBulk = true
                    let payload: CatalogPayload
                    do {
                        payload = try await session.songsStore.apply(
                            cleanDomain, cursor: clean.cursor, etag: cleanETag
                        )
                    } catch {
                        await session.refreshSongsStorage()
                        throw error
                    }
                    let accepted = await acceptWithLedgerLagRetries(
                        payload, session: session, generation: generation
                    )
                    guard !Task.isCancelled, generation == runGeneration,
                          !session.isClearingSongs else { return }
                    if accepted {
                        pendingSavedSnapshot = false
                        settle()
                        await session.refreshSongsStorage()
                        mode = .sync
                        await evaluateBehindTarget(session: session)
                    } else {
                        pendingSavedSnapshot = true
                        markFailed()
                        await session.refreshSongsStorage()
                        scheduleFailureRetry(attempt: 0)
                    }
                }
            }
        } catch let error as FestivalAPIError {
            guard !Task.isCancelled, generation == runGeneration,
                  !session.isClearingSongs else { return }
            if case let .httpStatus(status) = error, status == 400 || status == 404 {
                await enterLegacyMode(session: session, generation: generation)
                return
            }
            markFailed()
            scheduleFailureRetry(attempt: 0)
        } catch {
            guard !Task.isCancelled, generation == runGeneration,
                  !session.isClearingSongs else { return }
            scheduleFailureRetry(attempt: 0)
            markFailed()
        }
    }

    private func markFailed() {
        guard !manualSyncPending else { return }
        if syncConnectivity == .offline {
            activity = .paused(.offline)
            return
        }
        switch activity {
        case .idle, .syncing, .paused(.offline), .failed: activity = .failed
        default: break
        }
    }

    private func settle() {
        lastCompleted = .now
        guard !manualSyncPending else { return }
        switch activity {
        case .idle, .syncing, .paused(.offline), .failed: activity = .idle(lastCompleted: lastCompleted)
        default: break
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
            let fallback = try await session.legacyCatalogRead()
            let applied = await session.applyLegacySongsPayload(fallback.payload)
            guard applied else { return false }
            let coversCandidate =
                fallback.payload.observedPublicationId >= candidate.observedPublicationId
            if coversCandidate, catalogMode == .legacySongs {
                try await session.songsStore.persistLegacy(
                    rawData: fallback.rawData, payload: fallback.payload
                )
            }
            return coversCandidate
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

    private func enterLegacyMode(session: FestivalSession, generation: Int) async {
        let accepted = await loadLegacySongs(
            session: session, enterLegacyMode: true, persist: true, generation: generation
        )
        guard !Task.isCancelled, generation == runGeneration,
              !session.isClearingSongs else { return }
        if accepted {
            pendingSavedSnapshot = false
            settle()
        } else {
            markFailed()
        }
    }

    @discardableResult
    private func loadLegacySongs(
        session: FestivalSession, enterLegacyMode: Bool, persist: Bool, generation: Int
    ) async -> Bool {
        do {
            let (payload, rawData) = try await session.legacyCatalogRead()
            let accepted = await session.applyLegacySongsPayload(payload)
            guard !Task.isCancelled, generation == runGeneration,
                  !session.isClearingSongs else { return false }
            guard accepted else {
                scheduleFailureRetry(attempt: 0)
                return false
            }
            let savedPublicationId = await session.songsStore.snapshot().publicationId
            let coversSaved = savedPublicationId <= 0
                || payload.observedPublicationId >= savedPublicationId
            if persist, coversSaved {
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
            if enterLegacyMode, coversSaved {
                mode = .legacySongs(lastProbe: .now)
            }
            await session.refreshSongsStorage()
            if !coversSaved {
                pendingSavedSnapshot = true
                scheduleFailureRetry(attempt: 0)
                return false
            }
            return true
        } catch {
            guard !Task.isCancelled, generation == runGeneration,
                  !session.isClearingSongs else { return false }
            scheduleFailureRetry(attempt: 0)
            return false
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
        guard let center = session?.syncActivity else { return }
        connectivityObservation = true
        if lastPathSatisfied == nil { lastPathSatisfied = center.connectivity == .online }
        withObservationTracking {
            _ = center.connectivity
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let state = self.syncConnectivity
                let satisfied = state == .online
                let recovered = satisfied && self.lastPathSatisfied != true
                guard state != .unknown else { self.observeConnectivity(); return }
                self.lastPathSatisfied = satisfied
                if recovered { self.sync(.connectivity) }
                self.observeConnectivity()
            }
        }
    }

    nonisolated static func priority(
        _ pending: Trigger?, _ incoming: Trigger
    ) -> Trigger {
        guard let pending else { return incoming }
        func rank(_ trigger: Trigger) -> Int {
            switch trigger {
            case .clearAll: 8
            case .pull: 7
            case .publication: 6
            case .launch: 5
            case .hint: 4
            case .connectivity: 3
            case .poll: 2
            case .foreground: 1
            }
        }
        return rank(incoming) > rank(pending) ? incoming : pending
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
