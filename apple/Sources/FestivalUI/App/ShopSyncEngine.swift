import Foundation
import FestivalCore
import Observation
import OSLog
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Always-on, single-flight Item Shop synchronization.
///
/// Mirrors ``SongsSyncEngine``: independent of Album Art Sync, uses `/api/sync?domains=shop`
/// and `/api/sync/ws?v=1` `"shop"` hints, and falls back to `/api/shop` when a server has
/// not yet enabled the `shop` sync domain. Handles out-of-band service updates including
/// late additions, accidental removals, flag flips and metadata updates via delta sync.
@MainActor
@Observable
final class ShopSyncEngine {
    nonisolated private static let log = Logger(
        subsystem: "com.sfenton.festivalscoretracker", category: "shop-sync"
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
        case unknown
        case sync
        case legacyShop(lastProbe: Date)
    }

    @ObservationIgnored private weak var session: FestivalSession?
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let randomUnit: @Sendable () -> Double
    @ObservationIgnored nonisolated(unsafe) private var observations: [NSObjectProtocol] = []
    @ObservationIgnored private var connectivityObservation = false
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var coalescingTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var pendingTrigger: Trigger?
    @ObservationIgnored private var coalescingTrigger: Trigger?
    @ObservationIgnored private var runGeneration = 0
    @ObservationIgnored private var lastRun: Date = .distantPast
    @ObservationIgnored private var mode = Mode.unknown
    @ObservationIgnored private var lastPathSatisfied: Bool?
    @ObservationIgnored private var fixtureScenario: Bool
    @ObservationIgnored private var behindTarget: SyncPosition?
    @ObservationIgnored private var behindTargetAttempt = 0
    @ObservationIgnored private var initialAttemptStarted = false
    @ObservationIgnored private var initialAttemptSettled = false
    @ObservationIgnored var initialAttemptTimeoutOverride: Duration?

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
    }

    /// Whether always-on Shop sync has been started for this session.
    var isStarted: Bool { connectivityObservation }

    /// Load the cold durable snapshot and start always-on observation.
    func start() {
        guard !fixtureScenario else { return }
        guard !connectivityObservation else { return }
        initialAttemptStarted = true
        Task { @MainActor [weak self] in
            await self?.session?.loadShopFromDisk()
            self?.sync(.launch)
        }
        observeLifecycle()
        observeConnectivity()
    }

    /// Trigger a coalesced shop sync, independent of any artwork network gate.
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

    /// Wait briefly for the launch attempt without blocking sessions that never started it.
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

    /// Apply a WebSocket operational hint for the `shop` domain.
    func hint(_ hint: SyncHint) {
        guard !fixtureScenario else { return }
        guard let target = hint.positions["shop"] else { return }
        Task { @MainActor [weak self] in
            guard let self, let session = self.session else { return }
            let snapshot = await session.shopStore.snapshot()
            let current = snapshot.position.flatMap { try? SyncPosition(rawValue: $0) }
            if let current, !current.isBehind(target) {
                return
            }
            self.behindTarget = target
            self.behindTargetAttempt = 0
            self.sync(.hint)
        }
    }

    /// Cancel in-flight shop sync work before `clearAllSyncedData()`.
    func cancelForClear() {
        runGeneration += 1
        runTask?.cancel()
        runTask = nil
        coalescingTask?.cancel()
        coalescingTask = nil
        retryTask?.cancel()
        retryTask = nil
        pendingTrigger = nil
        coalescingTrigger = nil
        behindTarget = nil
        behindTargetAttempt = 0
    }

    private func beginRun(_ trigger: Trigger) {
        runGeneration += 1
        let generation = runGeneration
        retryTask?.cancel()
        retryTask = nil
        lastRun = Date()
        runTask = Task { @MainActor [weak self] in
            await self?.runOnce(trigger: trigger, generation: generation)
            guard let self, self.runGeneration == generation else { return }
            self.runTask = nil
            if trigger == .launch {
                self.initialAttemptSettled = true
            }
            if let next = self.pendingTrigger {
                self.pendingTrigger = nil
                self.sync(next)
            }
        }
    }

    private func runOnce(trigger: Trigger, generation: Int) async {
        guard let session else { return }
        if session.syncActivity.connectivity == .offline {
            return
        }
        if case let .legacyShop(lastProbe) = mode,
           Date().timeIntervalSince(lastProbe) < 600,
           trigger != .launch, trigger != .clearAll, trigger != .pull {
            await runLegacyShop(session: session, generation: generation)
            return
        }
        do {
            try await runSyncDomain(session: session, generation: generation, resetOnly: false)
        } catch ShopSyncStoreError.diverged {
            guard runGeneration == generation, !Task.isCancelled else { return }
            Self.log.warning("Shop sync delta diverged; requesting full reset.")
            do {
                try await runSyncDomain(session: session, generation: generation, resetOnly: true)
            } catch {
                guard runGeneration == generation, !Task.isCancelled else { return }
                Self.log.warning("Shop sync reset failed: \(error.localizedDescription)")
            }
        } catch FestivalAPIError.httpStatus(400) {
            guard runGeneration == generation, !Task.isCancelled else { return }
            mode = .legacyShop(lastProbe: Date())
            await runLegacyShop(session: session, generation: generation)
        } catch is CancellationError {
            return
        } catch {
            guard runGeneration == generation, !Task.isCancelled else { return }
            if let httpError = error as? ArtworkHTTPError {
                scheduleRetry(generation: generation, retryAfter: httpError.retryAfter)
            } else {
                Self.log.debug("Shop sync read failed: \(error.localizedDescription)")
            }
        }
    }

    private func runSyncDomain(
        session: FestivalSession, generation: Int, resetOnly: Bool
    ) async throws {
        let client = try session.client()
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            ?? "1.0.0"
        let current = await session.shopStore.snapshot()
        let cursor = resetOnly ? nil : current.cursor
        let etag = resetOnly ? nil : current.etag
        let result = try await client.syncManifest(
            appVersion: appVersion, cursor: cursor, etag: etag,
            domains: ["shop"], policy: .shop
        )
        guard runGeneration == generation, !Task.isCancelled else { return }
        switch result {
        case .notModified:
            mode = .sync
            if session.currentShop == nil,
               let payload = try? await session.shopStore.shopPayload() {
                await session.acceptSyncedShop(payload)
            }
        case let .changed(manifest, responseETag, _):
            guard let domain = manifest.domains.shop else {
                mode = .legacyShop(lastProbe: Date())
                await runLegacyShop(session: session, generation: generation)
                return
            }
            switch domain.status {
            case .unavailable:
                mode = .legacyShop(lastProbe: Date())
                await runLegacyShop(session: session, generation: generation)
            case .ready:
                mode = .sync
                let payload = try await session.shopStore.apply(
                    domain, cursor: manifest.cursor, etag: responseETag
                )
                guard runGeneration == generation, !Task.isCancelled else { return }
                await session.acceptSyncedShop(payload)
                if let target = behindTarget,
                   let applied = domain.position.flatMap({ try? SyncPosition(rawValue: $0) }),
                   applied.isBehind(target),
                   behindTargetAttempt < 3 {
                    behindTargetAttempt += 1
                    scheduleRetry(generation: generation, retryAfter: nil)
                } else {
                    behindTarget = nil
                    behindTargetAttempt = 0
                }
            }
        }
    }

    private func runLegacyShop(session: FestivalSession, generation: Int) async {
        do {
            let client = try session.client()
            let (payload, rawData) = try await client.shopWithRawData()
            guard runGeneration == generation, !Task.isCancelled else { return }
            try? await session.shopStore.persistLegacy(rawData: rawData, payload: payload)
            await session.acceptSyncedShop(payload)
        } catch {
            Self.log.debug("Legacy shop sync fallback failed: \(error.localizedDescription)")
        }
    }

    private func scheduleRetry(generation: Int, retryAfter: String?) {
        retryTask?.cancel()
        let delaySeconds: Double
        if let retryAfter, let parsed = Double(retryAfter), parsed > 0 {
            delaySeconds = min(60, parsed)
        } else {
            let base = min(30.0, pow(2.0, Double(max(1, behindTargetAttempt))))
            delaySeconds = base * (0.5 + 0.5 * randomUnit())
        }
        retryTask = Task { @MainActor [weak self] in
            try? await self?.sleep(.seconds(delaySeconds))
            guard !Task.isCancelled, let self,
                  self.runGeneration == generation else { return }
            self.sync(.poll)
        }
    }

    private func observeLifecycle() {
        #if os(iOS)
        let name = UIApplication.willEnterForegroundNotification
        #elseif os(macOS)
        let name = NSApplication.didBecomeActiveNotification
        #else
        return
        #endif
        observations.append(NotificationCenter.default.addObserver(
            forName: name, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sync(.foreground)
            }
        })
    }

    private func observeConnectivity() {
        connectivityObservation = true
        trackConnectivity()
    }

    private func trackConnectivity() {
        guard connectivityObservation else { return }
        withObservationTracking {
            let satisfied = ArtworkNetworkStatus.shared.pathSatisfied
            if let previous = lastPathSatisfied, !previous, satisfied {
                sync(.connectivity)
            }
            lastPathSatisfied = satisfied
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.trackConnectivity()
            }
        }
    }

    private static func priority(_ lhs: Trigger?, _ rhs: Trigger) -> Trigger {
        guard let lhs else { return rhs }
        return rank(lhs) <= rank(rhs) ? lhs : rhs
    }

    private static func rank(_ trigger: Trigger) -> Int {
        switch trigger {
        case .clearAll: 0
        case .pull: 1
        case .launch: 2
        case .publication: 3
        case .hint: 4
        case .connectivity: 5
        case .foreground: 6
        case .poll: 7
        }
    }
}
