import Foundation
import FestivalCore
import Observation
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

private final class SelectionEpochBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func advance() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
    func current() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
    func commitIfMatching(_ expected: Int, _ commit: () throws -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        guard value == expected else { throw CancellationError() }
        try commit()
    }
}

// MARK: - Subject offline engine

/// A subject response commits once and preserves a ready pack while building.
@MainActor @Observable
final class OfflineSubjectSyncEngine: SyncDomainEngine {
    var domain: SyncDomainID { .selectedProfileScores }
    private(set) var activity: SyncDomainActivity = .idle(lastCompleted: nil)
    private(set) var lastCompleted: Date?
    private var activeDomains: Set<SyncDomainID> = []
    var isRunning: Bool { task != nil }
    func isRunning(for domain: SyncDomainID) -> Bool { task != nil && activeDomains.contains(domain) }
    private(set) var minIntervalSec: Int?
    @ObservationIgnored private weak var session: FestivalSession?
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let randomUnit: @Sendable () -> Double
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var backoffTask: Task<Void, Never>?
    @ObservationIgnored private var pruneTask: Task<Void, Never>?
    @ObservationIgnored private var backoffGeneration = 0
    @ObservationIgnored private nonisolated let selectionEpoch = SelectionEpochBox()
    @ObservationIgnored private var lastSelectionSignature: String?
    @ObservationIgnored private var didBeginFetch = false
    @ObservationIgnored private var pending = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var etags: [String: String] = [:]
    @ObservationIgnored private var transientRetry = 0
    @ObservationIgnored private var rateLimitRetry = 0
    @ObservationIgnored private var observing = false
    @ObservationIgnored private var observedSyncOnCellular = ArtworkSettingsKey.bool(.syncOnCellular, default: false)
    @ObservationIgnored nonisolated(unsafe) private var observations: [NSObjectProtocol] = []
    init(session: FestivalSession, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         randomUnit: @escaping @Sendable () -> Double = { Double.random(in: 0...1) }) {
        self.session = session; self.sleep = sleep; self.randomUnit = randomUnit
    }
    deinit {
        observations.forEach(NotificationCenter.default.removeObserver)
    }
    func activity(for domain: SyncDomainID) -> SyncDomainActivity {
        if SyncDomainSettings.setting(for: domain)?.value() == false { return .disabled }
        return activity
    }
    func start() {
        if let session, lastSelectionSignature == nil {
            lastSelectionSignature = selectionSignature(for: session)
        }
        if !observing {
            observing = true
            observePolicyAndConnectivity()
            observeLifecycleAndPower()
            observeSelection()
        }
        syncIfNotBackedOff()
    }
    private func observePolicyAndConnectivity() {
        withObservationTracking {
            _ = session?.syncActivity.connectivity
            _ = session?.syncActivity.isSceneBackgrounded
            _ = ArtworkNetworkStatus.shared.isExpensive
            _ = ArtworkNetworkStatus.shared.isConstrained
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.resumeIfPolicyAllows()
                self.observePolicyAndConnectivity()
            }
        }
    }
    private func observeLifecycleAndPower() {
        guard observations.isEmpty else { return }
        let center = NotificationCenter.default
        var names: [Notification.Name] = [
            .NSProcessInfoPowerStateDidChange,
            UserDefaults.didChangeNotification,
        ]
        #if os(iOS)
        names += [UIScene.didActivateNotification, UIScene.willEnterForegroundNotification]
        #elseif os(macOS)
        names += [NSApplication.didBecomeActiveNotification]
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
                    if noteName == UserDefaults.didChangeNotification {
                        let cellular = ArtworkSettingsKey.bool(.syncOnCellular, default: false)
                        guard cellular != self.observedSyncOnCellular else { return }
                        self.observedSyncOnCellular = cellular
                    }
                    self.resumeIfPolicyAllows()
                }
            })
        }
    }
    func resumeIfPolicyAllows() {
        guard let session,
              session.syncActivity.connectivity == .online,
              !session.syncActivity.isSceneBackgrounded else { return }
        switch activity {
        case .paused(.offline), .paused(.waitingForWiFi), .paused(.lowDataMode), .paused(.lowPowerMode), .paused(.backgrounded):
            syncIfNotBackedOff()
        default:
            if lastCompleted == nil && task == nil && backoffTask == nil { syncIfNotBackedOff() }
        }
    }
    private func observeSelection() {
        withObservationTracking { _ = session?.selectionRevision } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.handleSelectionChange()
                self.observeSelection()
            }
        }
    }
    private func selectionSignature(for session: FestivalSession) -> String {
        "\(session.selectedPlayer?.accountId ?? "")|\(session.selectedBand?.bandType.rawValue ?? "")|\(session.selectedBand?.teamKey ?? "")"
    }
    private func currentSelectedKeys(for session: FestivalSession) -> Set<String> {
        var selected = Set<String>()
        if let player = session.selectedPlayer {
            selected.insert("p:\(player.accountId)")
        }
        if let band = session.selectedBand, SyncDomainSettings.selectedProfileScores.value() {
            selected.insert("b:\(OfflineBandIdentity.createBandId(bandType: band.bandType.rawValue, teamKey: band.teamKey))")
        }
        return selected
    }
    /// Advance the selection epoch before mutating `selectedPlayer`/`selectedBand` so any
    /// older in-flight purge or subject commit cannot pass its atomic SQLite commit guard
    /// after the new selection becomes visible.
    func invalidateSelectionEpoch() {
        _ = selectionEpoch.advance()
    }
    func handleSelectionChange() {
        guard let session else { return }
        let signature = selectionSignature(for: session)
        if signature == lastSelectionSignature { return }
        lastSelectionSignature = signature
        let epoch = selectionEpoch.advance()
        generation += 1
        task?.cancel()
        task = nil
        pruneTask?.cancel()
        pruneTask = nil
        didBeginFetch = false
        pending = false
        etags.removeAll()
        if backoffTask != nil {
            scheduleSelectionPrune(session: session, token: generation, epoch: epoch)
            return
        }
        syncIfNotBackedOff()
    }
    private func makeCommitGuard(epoch: Int) -> @Sendable (() throws -> Void) throws -> Void {
        let selectionEpoch = self.selectionEpoch
        return { commit in
            try selectionEpoch.commitIfMatching(epoch, commit)
        }
    }
    private func scheduleSelectionPrune(session: FestivalSession, token: Int, epoch: Int) {
        pruneTask?.cancel()
        pruneTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var nonBusyFailures = 0
            var delayMs = 100
            let commitGuard = self.makeCommitGuard(epoch: epoch)
            while !Task.isCancelled, self.generation == token,
                  self.selectionEpoch.current() == epoch {
                let selected = self.currentSelectedKeys(for: session)
                do {
                    let removed = try await session.offlineStore.purgeUnselectedSubjects(
                        keeping: selected,
                        commitGuard: commitGuard
                    )
                    guard !Task.isCancelled, self.generation == token,
                          self.selectionEpoch.current() == epoch else { return }
                    if removed {
                        await session.refreshOfflineStorage([.selectedProfileScores, .selectedProfileRivals])
                        session.bumpSyncRevisions([.offlineData, .selectedPlayerScores, .selectedBandScores])
                    }
                    self.pruneTask = nil
                    return
                } catch is CancellationError {
                    return
                } catch OfflineSQLiteStoreError.busy {
                    // Wait for the active writer lease without touching Retry-After backoff.
                    try? await self.sleep(.milliseconds(delayMs))
                    delayMs = min(1_000, delayMs * 2)
                } catch {
                    nonBusyFailures += 1
                    guard !Task.isCancelled, self.generation == token else { return }
                    guard nonBusyFailures < 3 else {
                        self.pruneTask = nil
                        return
                    }
                    try? await self.sleep(.milliseconds(delayMs))
                    delayMs = min(1_000, delayMs * 2)
                }
            }
        }
    }
    func syncNow() {
        triggerSync(bypassBackoff: true)
    }
    func syncIfNotBackedOff() {
        triggerSync(bypassBackoff: false)
    }
    private func triggerSync(bypassBackoff: Bool) {
        guard let session, SyncDomainSettings.selectedProfileScores.value() || SyncDomainSettings.selectedProfileRivals.value() else { return }
        if !bypassBackoff, backoffTask != nil { return }
        backoffGeneration += 1
        backoffTask?.cancel()
        backoffTask = nil
        pruneTask?.cancel()
        pruneTask = nil
        if task != nil {
            if didBeginFetch { pending = true }
            return
        }
        didBeginFetch = false
        activity = .syncing(nil)
        generation += 1
        let token = generation
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.run(session: session, token: token)
            guard self.generation == token else { return }
            self.task = nil
            self.didBeginFetch = false
            if self.pending {
                self.pending = false
                if self.backoffTask == nil {
                    self.triggerSync(bypassBackoff: false)
                }
            }
        }
    }
    func hint(_ hint: SyncHint) {
        guard hint.positions["offline-subjects"] != nil else { return }
        Task { @MainActor [weak self] in
            try? await self?.sleep(.milliseconds(250 + Int(Double(hint.spreadMs) * (self?.randomUnit() ?? 0))))
            self?.syncIfNotBackedOff()
        }
    }
    func cancelForClear() {
        _ = selectionEpoch.advance()
        generation += 1; backoffGeneration += 1; task?.cancel(); task = nil; backoffTask?.cancel(); backoffTask = nil; pruneTask?.cancel(); pruneTask = nil; didBeginFetch = false; activeDomains.removeAll(); pending = false; transientRetry = 0; rateLimitRetry = 0
        etags.removeAll()
        activity = .idle(lastCompleted: lastCompleted)
    }
    private func scheduleBackoff(duration: Duration, token: Int, setPaused: Bool = true) {
        if setPaused {
            activity = .paused(.backoff)
            pending = false
        }
        backoffGeneration += 1
        let bToken = backoffGeneration
        backoffTask?.cancel()
        backoffTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.sleep(duration)
            guard !Task.isCancelled, self.backoffGeneration == bToken else { return }
            self.backoffTask = nil
            self.triggerSync(bypassBackoff: false)
        }
    }
    func clear() async -> SyncClearResult { await clear(.selectedProfileScores) }
    func clear(_ domain: SyncDomainID) async -> SyncClearResult {
        guard let session else { return .cleared }
        etags.removeAll()
        do {
            _ = try await session.offlineStore.clearDomain(domain)
            return .cleared
        }
        catch OfflineSQLiteStoreError.busy { return .busy }
        catch { return .failed(error.localizedDescription) }
    }
    private func run(session: FestivalSession, token: Int) async {
        defer { if token == generation { activeDomains.removeAll() } }
        lastSelectionSignature = selectionSignature(for: session)
        var wanted: [String: Set<SubjectFamily>] = [:]
        var selected = Set<String>()
        var families = Set<SubjectFamily>()
        activeDomains = []
        if SyncDomainSettings.selectedProfileScores.value() { families.insert(.scores); activeDomains.insert(.selectedProfileScores) }
        if SyncDomainSettings.selectedProfileRivals.value() { families.insert(.rivals); activeDomains.insert(.selectedProfileRivals) }
        if let player = session.selectedPlayer {
            let key = "p:\(player.accountId)"; selected.insert(key); wanted[key] = families
        }
        if let band = session.selectedBand, families.contains(.scores) {
            let key = "b:\(OfflineBandIdentity.createBandId(bandType: band.bandType.rawValue, teamKey: band.teamKey))"
            selected.insert(key); wanted[key] = [.scores]
        }
        let runEpoch = selectionEpoch.current()
        let commitGuard = makeCommitGuard(epoch: runEpoch)
        do {
            if try await session.offlineStore.purgeUnselectedSubjects(keeping: selected, commitGuard: commitGuard) {
                guard token == generation, !Task.isCancelled else { return }
                etags.removeAll()
                await session.refreshOfflineStorage([.selectedProfileScores, .selectedProfileRivals])
                session.bumpSyncRevisions([.offlineData, .selectedPlayerScores, .selectedBandScores])
            }
            guard token == generation, !Task.isCancelled else { return }
            if selected.isEmpty {
                transientRetry = 0
                activity = .idle(lastCompleted: lastCompleted)
                return
            }
            if let pause = session.offlinePause(bytes: 0) {
                activity = .paused(pause)
                return
            }
            let client = try session.client()
            let cursor = try await session.offlineStore.subjectCursor(wanted: wanted)
            didBeginFetch = true
            let result = try await client.syncSubjects(appVersion: client.appVersion ?? "1", subjects: Array(selected), cursor: cursor, etag: etags[cursor])
            guard token == generation, !Task.isCancelled else { return }
            guard case let .changed(manifest, etag, _) = result else {
                transientRetry = 0; rateLimitRetry = 0
                activity = .idle(lastCompleted: lastCompleted)
                return
            }
            if let serverInterval = manifest.subjects.values.compactMap(\.minIntervalSec).filter({ $0 > 0 }).max() {
                minIntervalSec = serverInterval
            }
            let refs = manifest.subjects.flatMap { key, value in value.status == .ready ? value.shards.filter { ref in
                guard let families = wanted[key] else { return false }
                return ref.shardKey.hasPrefix("p.rivals_") ? families.contains(.rivals) : families.contains(.scores)
            }.map { (key, $0) } : [] }
            var uncachedRefs: [(String, OfflineShardRef)] = []
            for (key, ref) in refs {
                if await session.offlineStore.shardSHA(domain: key, key: ref.shardKey) != ref.sha256 {
                    uncachedRefs.append((key, ref))
                }
            }
            let bytes = uncachedRefs.reduce(0) { $0 + Int64($1.1.wireBytes) }
            if bytes > 0, let pause = session.offlinePause(bytes: bytes) { activity = .paused(pause); return }
            let decoded = try await OfflineGlobalSyncEngine.download(uncachedRefs, client: client, store: session.offlineStore, wanted: Set(Instrument.allCases), policy: session.offlineBlobPolicy(bytes: bytes)) { completed, total in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.activity = .syncing(.init(completed: completed, total: max(1, total) + 1))
                }
            }
            guard token == generation, !Task.isCancelled, selectionEpoch.current() == runEpoch else { return }
            let nowScores = SyncDomainSettings.selectedProfileScores.value()
            let nowRivals = SyncDomainSettings.selectedProfileRivals.value()
            guard nowScores || nowRivals else { activity = .disabled; return }
            let currentWanted: [String: Set<SubjectFamily>] = Dictionary(uniqueKeysWithValues: selected.compactMap { key in
                var families: Set<SubjectFamily> = []
                if key.hasPrefix("p:") {
                    if nowScores { families.insert(.scores) }
                    if nowRivals { families.insert(.rivals) }
                } else if nowScores {
                    families.insert(.scores)
                }
                return families.isEmpty ? nil : (key, families)
            })
            let finalWanted: [String: Set<SubjectFamily>] = Dictionary(uniqueKeysWithValues: currentWanted.compactMap { key, families in
                let downloaded = families.intersection(wanted[key] ?? [])
                return downloaded.isEmpty ? nil : (key, downloaded)
            })
            let hasNewlyEnabledFamily = currentWanted != finalWanted
            guard !finalWanted.isEmpty else {
                if hasNewlyEnabledFamily { pending = true } else { activity = .disabled }
                return
            }
            var grouped: [String: [String: OfflineShard]] = [:]
            for (key, value) in manifest.subjects where finalWanted[key] != nil {
                let allowed = finalWanted[key] ?? []
                grouped[key] = Dictionary(uniqueKeysWithValues: value.shards.compactMap { ref in
                    let isAllowed = ref.shardKey.hasPrefix("p.rivals_") ? allowed.contains(.rivals) : allowed.contains(.scores)
                    guard isAllowed else { return nil }
                    return decoded[key]?[ref.shardKey].map { (ref.shardKey, $0) }
                })
            }
            _ = try await session.offlineStore.applySubjects(.init(manifests: manifest.subjects, shards: grouped, wantedFamilies: finalWanted, selected: selected, commitGuard: commitGuard))
            guard token == generation, !Task.isCancelled, selectionEpoch.current() == runEpoch else { return }
            for key in selected {
                session.bumpSyncRevisions([.offlineData, key.hasPrefix("p:") ? .selectedPlayerScores : .selectedBandScores])
            }
            await session.refreshOfflineStorage([.selectedProfileScores, .selectedProfileRivals])
            let hasPending = manifest.subjects.values.contains { $0.status == .building || $0.status == .unavailable }
            if let etag, !hasPending, finalWanted == wanted, !hasNewlyEnabledFamily { etags[cursor] = etag }
            transientRetry = 0; rateLimitRetry = 0
            lastCompleted = .now; activity = .idle(lastCompleted: lastCompleted)
            if hasNewlyEnabledFamily {
                pending = true
                return
            }
            for value in manifest.subjects.values where value.status == .building || value.status == .unavailable {
                let delay = value.status == .building ? max(30, value.retryAfterSec ?? 30) : max(60, value.retryAfterSec ?? 60)
                scheduleBackoff(duration: .seconds(delay), token: token, setPaused: false)
                break
            }
        } catch is CancellationError {
            return
        } catch OfflineSQLiteStoreError.busy {
            guard token == generation, !Task.isCancelled else { return }
            scheduleBackoff(duration: .seconds(1), token: token)
        } catch OfflineSQLiteStoreError.corrupt {
            guard token == generation, !Task.isCancelled else { return }
            etags.removeAll()
            let backoffs = [5, 15, 30]
            if transientRetry < backoffs.count {
                let delay = backoffs[transientRetry]
                transientRetry += 1
                scheduleBackoff(duration: .seconds(delay), token: token)
            } else {
                transientRetry = 0
                activity = .failed
            }
        } catch let error as ArtworkHTTPError {
            guard token == generation, !Task.isCancelled else { return }
            let delayMs = OfflineGlobalSyncEngine.rateLimitDelayMs(retryAfter: error.retryAfter, attempt: rateLimitRetry, randomUnit: randomUnit())
            rateLimitRetry += 1
            pending = false
            scheduleBackoff(duration: .milliseconds(delayMs), token: token)
        } catch {
            guard token == generation, !Task.isCancelled else { return }
            let backoffs = [5, 15, 30]
            if transientRetry < backoffs.count {
                let delay = backoffs[transientRetry]
                transientRetry += 1
                scheduleBackoff(duration: .seconds(delay), token: token)
            } else {
                transientRetry = 0
                activity = .failed
            }
        }
    }
}
