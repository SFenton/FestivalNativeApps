import Foundation
import Observation
import FestivalCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum SyncFailureKind: Equatable, Sendable {
    case cancelled
    case blocked
    case signInRequired
    case unreachable
    case timedOut
    case serviceBusy(String?)
    case server
    case corrupt
}

/// Bounded, foreground-only bulk synchronization over the user-controlled disk cache.
@MainActor
@Observable
final class SyncCoordinator: SyncDomainEngine {
    var domain: SyncDomainID { .albumArt }
    var activity: SyncDomainActivity {
        if manualActivity {
            if case .syncing = progress.phase, progress.total > 0 {
                return .syncing(.init(completed: progress.cached, total: progress.total))
            }
            return .syncing(nil)
        }
        switch progress.phase {
        case .disabled: return .disabled
        case .idle: return .idle(lastCompleted: nil)
        case .complete: return .idle(lastCompleted: completionDate)
        case .syncing: return .syncing(progress.total == 0 ? nil : .init(completed: progress.cached, total: progress.total))
        case let .paused(reason):
            return .paused(SyncPauseReason(rawValue: reason.rawValue) ?? .unreachable)
        }
    }
    var isColdOrBulk: Bool {
        if manualActivity { return true }
        guard case .syncing = progress.phase else { return false }
        return progress.total > 0 && (progress.cached == 0 || progress.total - progress.cached >= 10)
    }
    var lastCompleted: Date? { progress.phase == .complete ? completionDate : nil }
    @ObservationIgnored private var manualActivity = false
    @ObservationIgnored private var manualSyncPending = false
    func syncNow() {
        backoffTask?.cancel(); backoffTask = nil; backoffUntil = nil
        probedSyncThisLaunch = false
        manualActivity = true
        if activePassTask != nil {
            manualSyncPending = true
            rerunRequested = true
            publish(.init(phase: .syncing), force: true)
        } else {
            manualSyncPending = false
            publish(.init(phase: .syncing), force: true)
            refresh()
        }
    }
    func clear() async -> SyncClearResult { await session?.clearSyncedArtwork() == true ? .cleared : .failed("Couldn’t clear album art.") }
    nonisolated static let maxConcurrentWorkers = 4
    struct Inputs: Equatable, Sendable {
        let sceneActive: Bool
        let pathKnown: Bool
        let pathSatisfied: Bool
        let constrained: Bool
        let expensive: Bool
        let lowPower: Bool
        let syncOnCellular: Bool

        init(
            sceneActive: Bool, pathKnown: Bool, pathSatisfied: Bool,
            constrained: Bool, expensive: Bool, lowPower: Bool,
            syncOnCellular: Bool = false
        ) {
            self.sceneActive = sceneActive
            self.pathKnown = pathKnown
            self.pathSatisfied = pathSatisfied
            self.constrained = constrained
            self.expensive = expensive
            self.lowPower = lowPower
            self.syncOnCellular = syncOnCellular
        }
    }

    private struct Result: Sendable {
        let item: ArtworkSyncReference
        let error: (any Error)?
    }

    private struct SyncObjectResult: Sendable {
        let item: SyncArtworkItem
        let error: (any Error)?
        let quarantine: Bool
        let recoveredAfterRetry: Bool
    }

    @ObservationIgnored
    private weak var session: FestivalSession?
    @ObservationIgnored
    private var activePassTask: Task<Void, Never>?
    @ObservationIgnored
    private(set) var rerunRequested = false
    @ObservationIgnored
    private var backoffTask: Task<Void, Never>?
    @ObservationIgnored
    nonisolated(unsafe) private var observations: [NSObjectProtocol] = []
    @ObservationIgnored
    private var defaultsCoalescing: Task<Void, Never>?
    @ObservationIgnored
    private var pool: [ArtworkSyncReference] = []
    @ObservationIgnored
    private var failures: [URL: Int] = [:]
    @ObservationIgnored
    private var skipped: Set<URL> = []
    @ObservationIgnored
    private var backoffUntil: Date?
    @ObservationIgnored
    private var consecutiveFailures = 0
    @ObservationIgnored
    private var lastProgressUpdate: Date = .distantPast
    @ObservationIgnored
    private var observing = false
    @ObservationIgnored
    private let inputProvider: @MainActor () -> Inputs
    @ObservationIgnored
    private let preferenceProvider: @MainActor () -> Bool
    @ObservationIgnored
    var partialPollAttempts = 0
    @ObservationIgnored
    private var probedSyncThisLaunch = false
    @ObservationIgnored
    private var probedCatalogueRevision = -1
    @ObservationIgnored
    var syncTotalCount = 0
    @ObservationIgnored
    private var quarantinedShas: Set<String> = []
    @ObservationIgnored
    private var consecutiveTimeouts = 0
    @ObservationIgnored
    private(set) var passHasWork = false
    @ObservationIgnored
    private(set) var passGeneration = 0
    @ObservationIgnored
    private var observedSyncEnabled = ArtworkSettingsKey.bool(
        .syncEnabled, default: true
    )
    @ObservationIgnored
    private var observedSyncOnCellular = ArtworkSettingsKey.bool(
        .syncOnCellular, default: false
    )
    @ObservationIgnored
    private var observedImageArtOnCellular = ArtworkSettingsKey.bool(
        .imageArtOnCellular, default: true
    )
    private(set) var syncStartedAt: ContinuousClock.Instant?
    private(set) var progress = ArtworkSyncProgress(phase: .disabled)
    @ObservationIgnored private var completionDate: Date?
    var hasScheduledRetry: Bool { backoffTask != nil }
    /// Debug journeys can seed a stable Settings snapshot without a live sync pass.
    var settingsProgress: ArtworkSyncProgress {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        return Self.debugProgress(
            environment["FST_DEBUG_SYNC_PROGRESS"]
                ?? environment["FST_DEBUG_ARTWORK_SYNC_PROGRESS"]
        ) ?? progress
        #else
        progress
        #endif
    }

    /// Create a sync owner for one app session.
    ///
    /// - Parameters:
    ///   - session: Catalogue and cache owner.
    ///   - inputProvider: Test-injectable OS/network policy input.
    ///   - preferenceProvider: Test-injectable user preference.
    init(
        session: FestivalSession,
        inputProvider: (@MainActor () -> Inputs)? = nil,
        preferenceProvider: (@MainActor () -> Bool)? = nil
    ) {
        self.session = session
        self.inputProvider = inputProvider ?? {
            #if os(iOS)
            let sceneActive = UIApplication.shared.connectedScenes.contains {
                $0.activationState == .foregroundActive
            }
            #elseif os(macOS)
            let sceneActive = NSApp?.isActive == true
            #endif
            return Inputs(
                sceneActive: sceneActive,
                pathKnown: ArtworkNetworkStatus.shared.pathKnown,
                pathSatisfied: ArtworkNetworkStatus.shared.pathSatisfied,
                constrained: ArtworkNetworkStatus.shared.isConstrained,
                expensive: ArtworkNetworkStatus.shared.isExpensive,
                lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                syncOnCellular:
                    ArtworkSettingsKey.bool(
                        .syncOnCellular, default: false
                    )
            )
        }
        self.preferenceProvider = preferenceProvider ?? {
            ArtworkSettingsKey.bool(.syncEnabled, default: true)
        }
    }

    deinit {
        observations.forEach(NotificationCenter.default.removeObserver)
        activePassTask?.cancel()
        backoffTask?.cancel()
    }

    /// Start coalesced catalog/network/settings observation; no work runs in bare tests.
    func start() {
        guard observations.isEmpty else { return }
        let center = NotificationCenter.default
        var names: [Notification.Name] = [
            UserDefaults.didChangeNotification,
            .NSProcessInfoPowerStateDidChange,
        ]
        #if os(iOS)
        names += [
            UIScene.didActivateNotification,
            UIScene.didEnterBackgroundNotification,
        ]
        #elseif os(macOS)
        names += [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
        ]
        #endif
        for name in names {
            observations.append(center.addObserver(
                forName: name,
                object: name == UserDefaults.didChangeNotification ? UserDefaults.standard : nil,
                queue: .main
            ) { [weak self] note in
                let noteName = note.name
                MainActor.assumeIsolated {
                    guard let self else { return }
                    #if os(iOS)
                    let backgroundEvent =
                        noteName == UIScene.didEnterBackgroundNotification
                    #elseif os(macOS)
                    let backgroundEvent =
                        noteName == NSApplication.didResignActiveNotification
                    #endif
                    if noteName == UserDefaults.didChangeNotification {
                        let syncEnabled = ArtworkSettingsKey.bool(
                            .syncEnabled, default: true
                        )
                        let syncOnCellular = ArtworkSettingsKey.bool(
                            .syncOnCellular, default: false
                        )
                        let imageArtOnCellular = ArtworkSettingsKey.bool(
                            .imageArtOnCellular, default: true
                        )
                        guard syncEnabled != self.observedSyncEnabled
                            || syncOnCellular != self.observedSyncOnCellular
                            || imageArtOnCellular != self.observedImageArtOnCellular else {
                            return
                        }
                        self.observedSyncEnabled = syncEnabled
                        self.observedSyncOnCellular = syncOnCellular
                        self.observedImageArtOnCellular = imageArtOnCellular
                        if !syncEnabled { self.session?.stopArtworkSync() }
                        self.cancelActivePassForPolicyChange()
                        self.scheduleEvaluation()
                    } else if backgroundEvent {
                        #if os(iOS)
                        if Self.shouldCancelForBackground(
                            sceneActive: self.inputProvider().sceneActive
                        ) {
                            self.cancelForBackground()
                        }
                        #else
                        self.cancelForBackground()
                        #endif
                    } else {
                        self.scheduleEvaluation()
                    }
                }
            })
        }
        observeInputs()
        scheduleEvaluation()
    }

    /// Replace the validated catalog/Shop pool without touching the carousel.
    ///
    /// - Parameter references: Canonical URL/raw pairs.
    func update(pool references: [ArtworkSyncReference]) {
        pool = references.reduce(into: []) { result, item in
            if !result.contains(where: { $0.url == item.url }) {
                result.append(item)
            }
        }
        scheduleEvaluation()
    }

    /// Resolve the first pause reason using the same precedence on iOS and macOS.
    nonisolated static func pauseReason(
        enabled: Bool, inputs: Inputs, backoffActive: Bool
    ) -> ArtworkSyncPauseReason? {
        if !inputs.sceneActive { return .backgrounded }
        if !inputs.pathSatisfied || (!inputs.pathKnown && !inputs.pathSatisfied) {
            return .offline
        }
        if inputs.expensive && !inputs.syncOnCellular { return .waitingForWiFi }
        if inputs.constrained { return .lowDataMode }
        if inputs.lowPower { return .lowPowerMode }
        if backoffActive { return .backoff }
        return enabled ? nil : nil
    }

    /// Retry delay with a five-minute Retry-After ceiling and exponential fallback.
    ///
    /// - Parameters:
    ///   - retryAfter: HTTP delay supplied by 429/503.
    ///   - failureCount: Consecutive failure count for transient backoff.
    /// - Returns: Delay in seconds.
    nonisolated static func retryDelay(
        retryAfter: String?, failureCount: Int
    ) -> TimeInterval {
        if let retryAfter {
            return TimeInterval(RetryAfter.seconds(retryAfter))
        }
        let exponent = min(6, max(0, failureCount - 1))
        return TimeInterval(2 << exponent)
    }

    nonisolated static func failureClassification(_ error: any Error) -> SyncFailureKind {
        if error is CancellationError { return .cancelled }
        if let http = error as? ArtworkHTTPError {
            if http.status == 429 || http.status == 503 { return .serviceBusy(http.retryAfter) }
            if (500...599).contains(http.status) { return .server }
            if http.status == 404 { return .corrupt }
        }
        if let apiError = error as? FestivalAPIError {
            switch apiError {
            case let .httpStatus(status):
                if status == 429 || status == 503 { return .serviceBusy(nil) }
                if (500...599).contains(status) { return .server }
                if status == 404 { return .corrupt }
            case .invalidArtwork, .invalidResponse:
                return .corrupt
            case .captivePortalOrUnreachable:
                return .signInRequired
            case .artworkNetworkBlocked:
                return .blocked
            default:
                break
            }
        }
        if let urlError = error as? URLError {
            if urlError.code == .timedOut { return .timedOut }
            if urlError.code == .networkConnectionLost { return .server }
            return .unreachable
        }
        return .server
    }

    nonisolated static func shouldSkip(urlFailureCount: Int) -> Bool {
        urlFailureCount >= 3
    }

    /// Cancel on background entry only when no app scene remains foreground-active.
    nonisolated static func shouldCancelForBackground(sceneActive: Bool) -> Bool {
        !sceneActive
    }

    /// Exponential partial-poll delay (`30 s` to `300 s`), capped without stopping.
    nonisolated static func partialPollDelay(attempt: Int) -> TimeInterval {
        let exponent = max(0, min(attempt - 1, 4))
        return min(300, 30 * pow(2, Double(exponent)))
    }

    nonisolated static func shouldPauseAfter(consecutiveFailures: Int) -> Bool {
        consecutiveFailures >= 5
    }

    #if DEBUG
    /// Parse deterministic Settings journey progress without production network work.
    ///
    /// Format: `syncing:<cached>:<total>` or `paused:<reason>:<cached>:<total>`.
    nonisolated static func debugProgress(_ raw: String?) -> ArtworkSyncProgress? {
        guard let raw else { return nil }
        let parts = raw.split(separator: ":").map(String.init)
        if parts.count == 3, parts[0] == "syncing",
           let cached = Int(parts[1]), let total = Int(parts[2]) {
            return ArtworkSyncProgress(
                phase: .syncing, cached: cached, total: total
            )
        }
        if parts.count == 4, parts[0] == "paused",
           let reason = ArtworkSyncPauseReason(rawValue: parts[1]),
           let cached = Int(parts[2]), let total = Int(parts[3]) {
            return ArtworkSyncProgress(
                phase: .paused(reason), cached: cached, total: total
            )
        }
        return nil
    }
    #endif

    /// Test-observable refresh entry point.
    func refresh() {
        requestRerun()
    }

    /// Request one follow-up pass while preserving the current pass as the owner.
    func requestRerun() {
        scheduleEvaluation()
    }

    /// React to an artwork hint only while the saved position is behind and the bulk gate allows requests.
    func hint(_ hint: SyncHint, spreadMs: Int) {
        guard preferenceProvider(), let target = hint.positions["artwork"] else { return }
        Task { @MainActor [weak self] in
            guard let self, let session = self.session else { return }
            let current = await session.syncSnapshot().position
                .flatMap { try? SyncPosition(rawValue: $0) }
            guard current?.isBehind(target) ?? true else { return }
            let delay = min(30_000, max(0, spreadMs))
            if delay > 0 {
                try? await Task.sleep(for: .milliseconds(
                    Int(Double(delay) * Double.random(in: 0...1))
                ))
            }
            guard !Task.isCancelled, self.preferenceProvider() else { return }
            let latest = await session.syncSnapshot().position
                .flatMap { try? SyncPosition(rawValue: $0) }
            guard latest?.isBehind(target) ?? true else { return }
            let inputs = self.inputProvider()
            guard Self.pauseReason(
                enabled: true, inputs: inputs, backoffActive: false
            ) == nil else { return }
            self.probedSyncThisLaunch = false
            self.refresh()
        }
    }

    /// Invalidate every in-flight pass before an explicit synced-data clear.
    func cancelForClear() {
        manualActivity = false
        manualSyncPending = false
        passGeneration &+= 1
        rerunRequested = false
        defaultsCoalescing?.cancel()
        defaultsCoalescing = nil
        activePassTask?.cancel()
        activePassTask = nil
        backoffTask?.cancel()
        backoffTask = nil
        pool = []
        failures = [:]
        skipped = []
        backoffUntil = nil
        consecutiveFailures = 0
        partialPollAttempts = 0
        consecutiveTimeouts = 0
        probedSyncThisLaunch = false
        probedCatalogueRevision = -1
        syncTotalCount = 0
        quarantinedShas = []
        lastProgressUpdate = .distantPast
        publish(.init(phase: preferenceProvider() ? .idle : .disabled), force: true)
    }
}

// MARK: - Evaluation

extension ArtworkSyncEngine {
    func observeInputs() {
        guard let session, !observing else { return }
        observing = true
        withObservationTracking {
            _ = session.artworkCatalogRevision
            _ = session.currentShop
            _ = session.artworkSyncWritesEnabled
            _ = ArtworkNetworkStatus.shared.pathKnown
            _ = ArtworkNetworkStatus.shared.pathSatisfied
            _ = ArtworkNetworkStatus.shared.isConstrained
            _ = ArtworkNetworkStatus.shared.isExpensive
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.observing = false
                let inputs = self.inputProvider()
                if inputs.sceneActive == false || !inputs.pathSatisfied
                    || (inputs.expensive && !inputs.syncOnCellular)
                    || inputs.constrained || inputs.lowPower {
                    self.cancelActivePassForPolicyChange()
                }
                self.scheduleEvaluation()
                self.observeInputs()
            }
        }
    }

    func scheduleEvaluation() {
        if activePassTask != nil {
            rerunRequested = true
            return
        }
        defaultsCoalescing?.cancel()
        defaultsCoalescing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(25))
            guard !Task.isCancelled, let self else { return }
            self.beginPass()
        }
    }

    func beginPass() {
        guard activePassTask == nil else {
            rerunRequested = true
            return
        }
        if manualSyncPending {
            backoffTask?.cancel()
            backoffTask = nil
            backoffUntil = nil
            probedSyncThisLaunch = false
            manualSyncPending = false
        }
        defaultsCoalescing = nil
        passGeneration &+= 1
        let generation = passGeneration
        activePassTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.evaluate(generation: generation)
            guard generation == self.passGeneration else { return }
            self.activePassTask = nil
            if self.rerunRequested {
                self.rerunRequested = false
                self.beginPass()
            }
        }
    }

    func cancelActivePassForPolicyChange() {
        manualActivity = false
        manualSyncPending = false
        passGeneration &+= 1
        activePassTask?.cancel()
        activePassTask = nil
        rerunRequested = false
        if let session {
            session.cancelSyncObjectLoads()
            Task { await session.artwork.cancelBulkDownloads() }
        }
    }

    func evaluate(generation gen: Int) async {
        guard let session else { return }
        let enabled = preferenceProvider()
        guard !session.isClearingSyncedArtwork else { return }
        await session.setArtworkSyncWritesEnabled(enabled)
        guard gen == passGeneration, !session.isClearingSyncedArtwork else { return }
        guard enabled else {
            backoffTask?.cancel()
            partialPollAttempts = 0
            publish(.init(phase: .disabled), force: true, generation: gen)
            return
        }
        #if DEBUG
        if let debug = Self.debugProgress(
            ProcessInfo.processInfo.environment["FST_DEBUG_SYNC_PROGRESS"]
                ?? ProcessInfo.processInfo.environment["FST_DEBUG_ARTWORK_SYNC_PROGRESS"]
        ) {
            publish(debug, force: true, generation: gen)
            return
        }
        #endif
        let references = await session.artworkSyncReferences()
        guard gen == passGeneration, !session.isClearingSyncedArtwork else { return }
        updatePoolWithoutEvaluation(references)
        var promotedThisPass = false
        if inputProvider().sceneActive {
            let report = await session.promoteMemoryArtwork(references: references)
            promotedThisPass = report.promoted > 0
            guard gen == passGeneration, !Task.isCancelled,
                  !session.isClearingSyncedArtwork else {
                return
            }
            if promotedThisPass {
                await session.flushArtworkPersistence()
            }
        }
        passHasWork = false
        let storage = await session.artwork.storageSnapshot()
        let estimate = storage.count == 0
            ? (cached: 0, total: pool.count)
            : await estimateWork(storageCount: storage.count)
        passHasWork = estimate != nil
        var inputs = inputProvider()
        if !inputs.pathKnown {
            if progress.phase == .disabled {
                publish(.init(phase: .idle), force: true, generation: gen)
            }
            _ = await ArtworkNetworkGate.shared.waitForInitialPath()
            guard gen == passGeneration, !session.isClearingSyncedArtwork else { return }
            inputs = inputProvider()
        }
        let currentBackoff = backoffUntil.map { $0 > .now } ?? false
        if let reason = Self.pauseReason(
            enabled: enabled, inputs: inputs, backoffActive: currentBackoff
        ) {
            if let estimate {
                publish(.init(
                    phase: .paused(reason),
                    cached: estimate.cached,
                    total: estimate.total
                ), force: true, generation: gen)
            } else {
                await publishNoWorkProgress(generation: gen)
                scheduleRetry(in: 5)
            }
            scheduleBackoffResume()
            return
        }
        if let estimate {
            publish(.init(
                phase: .syncing,
                cached: estimate.cached,
                total: estimate.total
            ), force: true, generation: gen)
        } else if case .paused = progress.phase {
            await publishNoWorkProgress(generation: gen)
        }
        guard gen == passGeneration else { return }
        await runPrimarySync(
            session: session, promotedThisPass: promotedThisPass
        )
    }

    func updatePoolWithoutEvaluation(_ references: [ArtworkSyncReference]) {
        pool = references.reduce(into: []) { result, item in
            if !result.contains(where: { $0.url == item.url }) {
                result.append(item)
            }
        }
    }

    func runPrimarySync(
        session: FestivalSession, promotedThisPass: Bool
    ) async {
            let gen = passGeneration
            let appVersion = Self.currentAppVersion
            let client: FestivalAPI
            do {
                client = try session.client()
            } catch {
                await pauseForSyncFailure(
                    error, session: session, generation: gen
                )
                return
            }
            await session.prepareSyncState(
                origin: client.serviceOrigin, appVersion: appVersion
            )
            guard gen == passGeneration, !session.isClearingSyncedArtwork else { return }
            let saved = await session.syncSnapshot()
            let catalogueChanged = probedCatalogueRevision != session.artworkCatalogRevision
            probedCatalogueRevision = session.artworkCatalogRevision
            if saved.mode == .legacyDirect && probedSyncThisLaunch,
               !catalogueChanged,
               let last = saved.lastSyncProbe,
               Date().timeIntervalSince(last) < 21_600 {
                await runLegacySync(session: session, generation: gen)
                return
            }
            probedSyncThisLaunch = true
            let allowsCellular = ArtworkSettingsKey.bool(
                .syncOnCellular, default: false
            )
            do {
                let result = try await client.syncManifest(
                    appVersion: appVersion, cursor: saved.cursor, etag: saved.etag,
                    allowsCellular: allowsCellular
                )
                guard gen == passGeneration,
                      !session.isClearingSyncedArtwork else {
                    return
                }
                if case .paused = progress.phase {
                    ArtworkNetworkGate.shared.notifyConnectivityRecovered()
                }
                let state: SyncState
                let artworkDomain: SyncArtworkDomain?
                var didMutateDisk = promotedThisPass
                switch result {
                case .notModified:
                    state = await session.syncSnapshot()
                    artworkDomain = nil
                case let .changed(manifest, etag, _):
                    if let domain = manifest.domains.artwork,
                       domain.status != .unavailable {
                        guard gen == passGeneration,
                              !session.isClearingSyncedArtwork else {
                            return
                        }
                        didMutateDisk = await session.applySyncDomain(
                            domain, cursor: manifest.cursor, etag: etag
                        )
                        guard gen == passGeneration,
                              !session.isClearingSyncedArtwork else {
                            return
                        }
                        artworkDomain = domain
                        syncTotalCount = domain.status == .partial
                            ? domain.totalCount : domain.items.count
                        state = await session.syncSnapshot()
                    } else {
                        guard gen == passGeneration,
                              !session.isClearingSyncedArtwork else {
                            return
                        }
                        await session.enterLegacySyncMode()
                        await runLegacySync(session: session, generation: gen)
                        return
                    }
                }
                if state.mode == .legacyDirect {
                    await runLegacySync(session: session, generation: gen)
                    return
                }
                let items = state.itemsBySongId.values.sorted { $0.songId < $1.songId }
                let missing = await missingSyncItems(items, session: session)
                let isPartial = artworkDomain?.status == .partial
                    || (artworkDomain == nil && partialPollAttempts > 0)
                let total = isPartial
                    ? max(syncTotalCount, items.count) : items.count
                let cached = items.count - missing.count
                if !missing.isEmpty || (isPartial && cached < total) {
                    passHasWork = true
                }
                if passHasWork {
                    publish(
                        .init(
                            phase: .syncing,
                            cached: cached, total: total
                        ),
                        force: true,
                        generation: gen
                    )
                    let succeeded = await downloadSyncItems(
                        missing, all: total, cachedInitially: cached,
                        partial: isPartial, session: session,
                        allowsCellular: allowsCellular
                    )
                    guard succeeded else { return }
                }
                if passHasWork || didMutateDisk {
                    await session.flushArtworkPersistence()
                    await session.syncStorage.refresh(artwork: session.artwork)
                    session.artwork.networkGate.flushLocalCacheUpdates()
                }
                if artworkDomain?.status == .ready {
                    partialPollAttempts = 0
                } else if isPartial {
                    schedulePartialPoll()
                    return
                }
                let remaining = await missingSyncItems(items, session: session)
                guard gen == passGeneration, !Task.isCancelled,
                      !session.isClearingSyncedArtwork,
                      remaining.isEmpty,
                      quarantinedShas.isEmpty else {
                    return
                }
                publish(
                    .init(phase: .complete, cached: items.count, total: total),
                    force: true,
                    generation: gen
                )
            } catch FestivalAPIError.httpStatus(404) {
                guard gen == passGeneration,
                      !session.isClearingSyncedArtwork else { return }
                await session.enterLegacySyncMode()
                await runLegacySync(session: session, generation: gen)
            } catch {
                guard gen == passGeneration,
                      !session.isClearingSyncedArtwork else { return }
                await pauseForSyncFailure(
                    error, session: session, generation: gen
                )
            }
        }

        func runLegacySync(session: FestivalSession, generation: Int) async {
            guard generation == passGeneration,
                  !session.isClearingSyncedArtwork else { return }
            if backoffUntil.map({ $0 <= .now }) == true {
                skipped.removeAll()
            }
            guard !pool.isEmpty else {
                publish(.init(phase: .idle), force: true, generation: generation)
                return
            }
            let pending = await pendingReferences()
            guard generation == passGeneration,
                  !session.isClearingSyncedArtwork else { return }
            let cached = await cachedCount()
            guard generation == passGeneration,
                  !session.isClearingSyncedArtwork else { return }
            guard !pending.isEmpty else {
                await finishLegacyCompletion(session: session, generation: generation)
                return
            }
            passHasWork = true
            publish(.init(
                phase: .syncing, cached: cached, total: pool.count
            ), force: true, generation: generation)
            await run(
                pending: pending, cached: cached, generation: generation
            )
        }

        func missingSyncItems(
            _ items: [SyncArtworkItem], session: FestivalSession
        ) async -> [SyncArtworkItem] {
            let cached = await session.artwork.cachedSHAs(
                in: Set(items.map(\.sha256))
            )
            return items.filter { !cached.contains($0.sha256) }
        }

        func downloadSyncItems(
            _ pending: [SyncArtworkItem], all total: Int, cachedInitially: Int,
            partial: Bool, session: FestivalSession, allowsCellular: Bool
        ) async -> Bool {
            let gen = passGeneration
            guard !pending.isEmpty else { return true }
            let queue = pending
            var next = 0
            var completed = cachedInitially
            var active = 0
            var failedError: (any Error)?
            var retryableFailures = 0
            await withTaskGroup(of: SyncObjectResult.self) { group in
                func add() {
                    while next < queue.count, active < Self.maxConcurrentWorkers {
                        let item = queue[next]
                        next += 1
                        active += 1
                        group.addTask(priority: .utility) {
                            var corruptAttempts = 0
                            var serverAttempts = 0
                            var timeoutAttempts = 0
                            while !Task.isCancelled {
                                do {
                                    try await session.ensureSyncObject(
                                        item, allowsCellular: allowsCellular
                                    )
                                    return SyncObjectResult(
                                        item: item, error: nil, quarantine: false,
                                        recoveredAfterRetry:
                                            corruptAttempts + serverAttempts + timeoutAttempts > 0
                                    )
                                } catch {
                                    let kind = Self.failureClassification(error)
                                    switch kind {
                                    case .corrupt where corruptAttempts < 2:
                                        corruptAttempts += 1
                                    case .server where serverAttempts < 3:
                                        serverAttempts += 1
                                    case .timedOut where timeoutAttempts < 2:
                                        timeoutAttempts += 1
                                    case .corrupt:
                                        return SyncObjectResult(
                                            item: item, error: error, quarantine: true,
                                            recoveredAfterRetry: false
                                        )
                                    case .cancelled:
                                        return SyncObjectResult(
                                            item: item, error: CancellationError(),
                                            quarantine: false, recoveredAfterRetry: false
                                        )
                                    default:
                                        return SyncObjectResult(
                                            item: item, error: error, quarantine: false,
                                            recoveredAfterRetry: false
                                        )
                                    }
                                    try? await Task.sleep(for: .milliseconds(
                                        100 * (corruptAttempts + serverAttempts + timeoutAttempts)
                                    ))
                                }
                            }
                            return SyncObjectResult(
                                item: item, error: CancellationError(), quarantine: false,
                                recoveredAfterRetry: false
                            )
                        }
                    }
                }
                add()
                for await result in group {
                    active -= 1
                    guard gen == passGeneration, !session.isClearingSyncedArtwork else {
                        group.cancelAll()
                        return
                    }
                    guard !Task.isCancelled else { group.cancelAll(); return }
                    if let error = result.error {
                        if error is CancellationError {
                            group.cancelAll()
                            return
                        }
                        if result.quarantine {
                            quarantinedShas.insert(result.item.sha256)
                            consecutiveFailures = 0
                            consecutiveTimeouts = 0
                            add()
                            continue
                        }
                        let kind = Self.failureClassification(error)
                        switch kind {
                        case .server:
                            consecutiveFailures += 1
                            retryableFailures += 1
                            consecutiveTimeouts = 0
                            if Self.shouldPauseAfter(
                                consecutiveFailures: consecutiveFailures
                            ) {
                                failedError = error
                                group.cancelAll()
                                return
                            }
                        case .timedOut:
                            consecutiveTimeouts += 1
                            consecutiveFailures += 1
                            retryableFailures += 1
                            if consecutiveTimeouts >= 3 {
                                failedError = error
                                group.cancelAll()
                                return
                            }
                        case .cancelled:
                            group.cancelAll()
                            return
                        case .blocked, .signInRequired, .unreachable, .serviceBusy:
                            failedError = error
                            group.cancelAll()
                            return
                        case .corrupt:
                            quarantinedShas.insert(result.item.sha256)
                            consecutiveFailures = 0
                            consecutiveTimeouts = 0
                            add()
                            continue
                        }
                        add()
                        continue
                    }
                    if result.recoveredAfterRetry {
                        ArtworkNetworkGate.shared.notifyConnectivityRecovered()
                    }
                    quarantinedShas.remove(result.item.sha256)
                    consecutiveFailures = 0
                    consecutiveTimeouts = 0
                    if progress.phase != .syncing {
                        ArtworkNetworkGate.shared.notifyConnectivityRecovered()
                    }
                    completed += 1
                    publish(.init(
                        phase: .syncing, cached: completed, total: total
                    ), generation: gen)
                    add()
                }
            }
            guard !Task.isCancelled, gen == passGeneration,
                  !session.isClearingSyncedArtwork else {
                return false
            }
            if let error = failedError {
                await pauseForSyncFailure(
                    error, session: session, generation: gen
                )
                return false
            }
            if retryableFailures > 0 {
                passHasWork = true
                publish(.init(
                    phase: .paused(.backoff), cached: completed, total: total
                ), force: true, generation: gen)
                backoffUntil = .now.addingTimeInterval(Self.retryDelay(
                    retryAfter: nil, failureCount: retryableFailures
                ))
                scheduleBackoffResume()
                return false
            }
            if pending.contains(where: { quarantinedShas.contains($0.sha256) }) {
                passHasWork = true
                publish(.init(
                    phase: .paused(.itemsUnavailable),
                    cached: completed, total: total
                ), force: true, generation: gen)
                scheduleRetry(in: 300)
                return false
            }

            backoffUntil = nil
            consecutiveFailures = 0
            return true
        }

    func pauseForSyncFailure(
        _ error: any Error, session: FestivalSession, generation: Int
    ) async {
        guard generation == passGeneration,
              !session.isClearingSyncedArtwork else { return }
        let estimate = await estimateWork()
        let policy = session.artwork.networkGate.snapshot
        let kind = Self.failureClassification(error)
        let reason: ArtworkSyncPauseReason
        let delay: TimeInterval
        switch kind {
        case .blocked:
            reason = !policy.sceneActive
                ? .backgrounded
                : policy.isLowPower
                    ? .lowPowerMode
                    : !policy.pathSatisfied
                        ? .offline
                        : policy.isExpensive && !policy.syncOnCellular
                            ? .waitingForWiFi
                            : policy.isConstrained ? .lowDataMode : .offline
            delay = 5
        case .signInRequired:
            reason = .signInRequired
            consecutiveFailures += 1
            delay = min(300, 5 * pow(2, Double(min(5, consecutiveFailures - 1))))
        case .unreachable:
            reason = .unreachable
            consecutiveFailures += 1
            delay = min(300, 5 * pow(2, Double(min(5, consecutiveFailures - 1))))
        case .timedOut:
            reason = .timedOut
            consecutiveTimeouts = max(1, consecutiveTimeouts)
            delay = Self.retryDelay(retryAfter: nil, failureCount: consecutiveTimeouts)
        case let .serviceBusy(retryAfter):
            backoffUntil = nil
            let busyDelay = TimeInterval(RetryAfter.seconds(retryAfter))
            if let estimate {
                passHasWork = true
                publish(.init(
                    phase: .syncing,
                    cached: estimate.cached,
                    total: estimate.total
                ), force: true, generation: generation)
            } else if !passHasWork {
                await publishNoWorkProgress(generation: generation)
            } else {
                publish(.init(
                    phase: .syncing,
                    cached: progress.cached,
                    total: progress.total
                ), force: true, generation: generation)
            }
            if generation == passGeneration { scheduleRetry(in: busyDelay) }
            return
        case .server, .corrupt:
            reason = .backoff
            consecutiveFailures += 1
            delay = Self.retryDelay(
                retryAfter: nil, failureCount: consecutiveFailures
            )
            backoffUntil = .now.addingTimeInterval(delay)
        case .cancelled:
            return
        }
        if reason != .backoff { backoffUntil = nil }
        if let estimate {
            passHasWork = true
            publish(.init(
                phase: .paused(reason),
                cached: estimate.cached,
                total: estimate.total
            ), force: true, generation: generation)
        } else if !passHasWork {
            await publishNoWorkProgress(generation: generation)
        } else {
            publish(.init(
                phase: .paused(reason),
                cached: progress.cached,
                total: progress.total
            ), force: true, generation: generation)
        }
        if generation == passGeneration { scheduleRetry(in: delay) }
    }

    func scheduleRetry(in delay: TimeInterval) {
        backoffTask?.cancel()
        backoffTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.scheduleEvaluation()
        }
    }

    func schedulePartialPoll() {
            partialPollAttempts += 1
            let delay = Self.partialPollDelay(attempt: partialPollAttempts)
            backoffTask?.cancel()
            backoffTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.scheduleEvaluation()
            }
        }

    static var currentAppVersion: String {
            #if DEBUG
            if let override = ProcessInfo.processInfo.environment["FST_DEBUG_SYNC_APP_VERSION"],
               !override.isEmpty {
                return override
            }
            #endif
            return Bundle.main.object(
                forInfoDictionaryKey: "CFBundleShortVersionString"
            ) as? String ?? "0.1.0"
    }

    func pendingReferences() async -> [ArtworkSyncReference] {
        guard let session else { return [] }
        let cached = await session.artwork.cachedReferences(in: pool)
        return pool.filter { !skipped.contains($0.url) && !cached.contains($0.url) }
    }

    func cachedCount() async -> Int {
        guard let session else { return 0 }
        return await session.artwork.cachedReferences(in: pool).count
    }

    /// Estimate confirmed work from the authoritative sync manifest or legacy pool.
    func estimateWork(
        storageCount: Int? = nil
    ) async -> (cached: Int, total: Int)? {
        guard let session else { return nil }
        let storage: Int
        if let storageCount {
            storage = storageCount
        } else {
            storage = (await session.artwork.storageSnapshot()).count
        }
        if storage == 0 { return (0, pool.count) }
        let state = await session.syncSnapshot()
        if state.mode == .sync {
            let items = Array(state.itemsBySongId.values)
            if !items.isEmpty {
                let missing = await missingSyncItems(items, session: session)
                let cached = items.count - missing.count
                let total = partialPollAttempts > 0
                    ? max(syncTotalCount, items.count)
                    : items.count
                return cached >= total ? nil : (cached, total)
            }
        }
        let cached = await session.artwork.cachedReferences(in: pool).count
        return cached >= pool.count ? nil : (cached, pool.count)
    }

    /// Retire a stale pause or establish authoritative completion without opening work UI.
    func publishNoWorkProgress(generation: Int) async {
        guard let session, generation == passGeneration,
              !session.isClearingSyncedArtwork else { return }
        if progress.phase == .complete { return }
        let state = await session.syncSnapshot()
        guard generation == passGeneration,
              !session.isClearingSyncedArtwork else { return }
        if state.mode == .sync, !state.itemsBySongId.isEmpty {
            let items = Array(state.itemsBySongId.values)
            let missing = await missingSyncItems(items, session: session)
            if missing.isEmpty {
                let total = partialPollAttempts > 0
                    ? max(syncTotalCount, items.count)
                    : items.count
                publish(.init(
                    phase: .complete, cached: items.count, total: total
                ), force: true, generation: generation)
                return
            }
        } else if !pool.isEmpty {
            let cached = await session.artwork.cachedReferences(in: pool).count
            if cached == pool.count {
                publish(.init(
                    phase: .complete, cached: cached, total: pool.count
                ), force: true, generation: generation)
                return
            }
        }
        publish(.init(phase: .idle), force: true, generation: generation)
    }
}

// MARK: - Workers

private extension ArtworkSyncEngine {
    func run(
        pending initial: [ArtworkSyncReference], cached initialCached: Int,
        generation: Int
    ) async {
        guard let session, generation == passGeneration,
              !session.isClearingSyncedArtwork else { return }
        let queue = initial
        var index = 0
        var cached = initialCached
        var activeWorkers = 0
        let workerLimit = Self.maxConcurrentWorkers
        await withTaskGroup(of: Result.self) { group in
            func addWorkers() {
                while index < queue.count, activeWorkers < workerLimit {
                    let item = queue[index]
                    index += 1
                    activeWorkers += 1
                    group.addTask(priority: .utility) {
                        do {
                            try await session.artwork.ensureCached(item.url, raw: item.raw)
                            return Result(item: item, error: nil)
                        } catch {
                            return Result(item: item, error: error)
                        }
                    }
                }
            }
            addWorkers()
            for await result in group {
                activeWorkers -= 1
                guard generation == passGeneration,
                      !session.isClearingSyncedArtwork else {
                    group.cancelAll()
                    return
                }
                if Task.isCancelled { group.cancelAll(); return }
                if let error = result.error {
                    failures[result.item.url, default: 0] += 1
                    consecutiveFailures += 1
                    if Self.shouldSkip(
                        urlFailureCount: failures[result.item.url, default: 0]
                    ) {
                        skipped.insert(result.item.url)
                    }
                    if let http = error as? ArtworkHTTPError,
                       http.status == 429 || http.status == 503 {
                        backoffUntil = Date().addingTimeInterval(
                            Self.retryDelay(retryAfter: http.retryAfter, failureCount: 0)
                        )
                    } else {
                        backoffUntil = Date().addingTimeInterval(
                            Self.retryDelay(
                                retryAfter: nil, failureCount: consecutiveFailures
                            )
                        )
                    }
                    passHasWork = true
                    publish(.init(
                        phase: .paused(.backoff), cached: cached, total: pool.count
                    ), force: true, generation: generation)
                    group.cancelAll()
                    return
                }
                if failures[result.item.url, default: 0] > 0 {
                    ArtworkNetworkGate.shared.notifyConnectivityRecovered()
                }
                consecutiveFailures = 0
                cached += 1
                publish(.init(
                    phase: .syncing, cached: cached, total: pool.count
                ), generation: generation)
                addWorkers()
            }
        }
        guard !Task.isCancelled, generation == passGeneration,
              session.isClearingSyncedArtwork == false else { return }
        if backoffUntil.map({ $0 > .now }) == true
            || Self.shouldPauseAfter(consecutiveFailures: consecutiveFailures) {
            scheduleBackoffResume()
            return
        }
        await finishLegacyCompletion(session: session, generation: generation)
    }

    func finishLegacyCompletion(
        session: FestivalSession, generation: Int
    ) async {
        guard generation == passGeneration,
              !Task.isCancelled,
              !session.isClearingSyncedArtwork else { return }
        await session.flushArtworkPersistence()
        await session.syncStorage.refresh(artwork: session.artwork)
        session.artwork.networkGate.flushLocalCacheUpdates()
        let cached = await session.artwork.cachedReferences(in: pool)
        guard generation == passGeneration, !Task.isCancelled,
              !session.isClearingSyncedArtwork else { return }
        guard cached.count == pool.count, skipped.isEmpty else {
            passHasWork = true
            publish(
                .init(
                    phase: .paused(.backoff),
                    cached: cached.count, total: pool.count
                ),
                force: true,
                generation: generation
            )
            backoffUntil = .now.addingTimeInterval(Self.retryDelay(
                retryAfter: nil, failureCount: max(1, failures.values.max() ?? 1)
            ))
            scheduleBackoffResume()
            return
        }
        backoffUntil = nil
        publish(
            .init(phase: .complete, cached: pool.count, total: pool.count),
            force: true,
            generation: generation
        )
    }

    func scheduleBackoffResume() {
        guard let until = backoffUntil, until > .now else { return }
        backoffTask?.cancel()
        backoffTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(until.timeIntervalSinceNow))
            guard !Task.isCancelled else { return }
            self?.scheduleEvaluation()
        }
    }

    func cancelForBackground() {
        let shouldFlush = activePassTask != nil || progress.phase == .syncing
        cancelActivePassForPolicyChange()
        if shouldFlush, let session {
            Task { await session.flushArtworkPersistence() }
        }
    }
}

extension ArtworkSyncEngine {
    func publish(
        _ value: ArtworkSyncProgress, force: Bool = false, generation: Int? = nil
    ) {
        if let generation, generation != passGeneration { return }
        let now = Date()
        guard force || now.timeIntervalSince(lastProgressUpdate) >= 0.25 else { return }
        lastProgressUpdate = now
        if case .syncing = value.phase {
            if case .syncing = progress.phase {} else {
                syncStartedAt = .now
            }
        } else {
            syncStartedAt = nil
        }
        if value.phase == .complete, progress.phase != .complete { completionDate = .now }
        if value.phase != .syncing {
            if manualSyncPending { return }
            manualActivity = false
        }
        progress = value
    }
}

typealias ArtworkSyncEngine = SyncCoordinator
