import Foundation
import FestivalCore
import Observation
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Global offline engine

/// Coalesced single-flight global sync; never consults artwork policy.
@MainActor @Observable
final class OfflineGlobalSyncEngine: SyncDomainEngine {
    var domain: SyncDomainID { .topSongLeaderboards }
    private(set) var activity: SyncDomainActivity = .idle(lastCompleted: nil)
    private(set) var lastCompleted: Date?
    private(set) var isColdOrBulk = false
    private var activeDomains: Set<SyncDomainID> = []
    var isRunning: Bool { task != nil }
    func isRunning(for domain: SyncDomainID) -> Bool { task != nil && activeDomains.contains(domain) }
    private(set) var unsupportedDomains: Set<SyncDomainID> = []
    private(set) var minIntervalSec: Int?
    @ObservationIgnored private weak var session: FestivalSession?
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let randomUnit: @Sendable () -> Double
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var backoffTask: Task<Void, Never>?
    @ObservationIgnored private var didBeginFetch = false
    @ObservationIgnored private var pending = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var etags: [String: String] = [:]
    @ObservationIgnored private var retry = 0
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
        if unsupportedDomains.contains(domain) { return .paused(.unsupported) }
        return activity
    }
    func start() {
        if !observing {
            observing = true
            observePolicyAndConnectivity()
            observeLifecycleAndPower()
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
    func hint(_ hint: SyncHint) {
        guard hint.positions.keys.contains(where: { $0.hasPrefix("offline-") && $0 != "offline-subjects" }) else { return }
        Task { @MainActor [weak self] in
            try? await self?.sleep(.milliseconds(250 + Int(Double(hint.spreadMs) * (self?.randomUnit() ?? 0))))
            self?.syncIfNotBackedOff()
        }
    }
    func syncNow() {
        triggerSync(bypassBackoff: true)
    }
    func syncIfNotBackedOff() {
        triggerSync(bypassBackoff: false)
    }
    private func triggerSync(bypassBackoff: Bool) {
        guard let session, SyncDomainSettings.topSongLeaderboards.value() || SyncDomainSettings.topGlobalLeaderboards.value() else { return }
        if !bypassBackoff, backoffTask != nil { return }
        backoffTask?.cancel()
        backoffTask = nil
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
    func cancelForClear() {
        generation += 1; task?.cancel(); task = nil; backoffTask?.cancel(); backoffTask = nil; didBeginFetch = false; activeDomains.removeAll(); pending = false; retry = 0; transientRetry = 0; rateLimitRetry = 0; isColdOrBulk = false
        etags.removeAll()
        activity = .idle(lastCompleted: lastCompleted)
    }
    private func scheduleBackoff(duration: Duration, token: Int, setPaused: Bool = true) {
        if setPaused {
            activity = .paused(.backoff)
            pending = false
        }
        backoffTask?.cancel()
        backoffTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await self.sleep(duration)
            guard !Task.isCancelled, self.generation == token else { return }
            self.backoffTask = nil
            self.triggerSync(bypassBackoff: false)
        }
    }
    func clear() async -> SyncClearResult { await clear(.topSongLeaderboards) }
    func clear(_ domain: SyncDomainID) async -> SyncClearResult {
        guard let session else { return .cleared }
        etags.removeAll()
        let siblingEnabled: Bool
        switch domain {
        case .topSongLeaderboards:
            siblingEnabled = SyncDomainSettings.topGlobalLeaderboards.value()
        case .topGlobalLeaderboards:
            siblingEnabled = SyncDomainSettings.topSongLeaderboards.value()
        default:
            siblingEnabled = false
        }
        do {
            _ = try await session.offlineStore.clearDomain(domain, keepSharedGlobal: siblingEnabled)
            return .cleared
        }
        catch OfflineSQLiteStoreError.busy { return .busy }
        catch { return .failed(error.localizedDescription) }
    }
    /// Maps shard download completion into the first 30% of the global sync bar.
    nonisolated static func downloadPhaseProgress(completed: Int, total: Int) -> SyncDomainProgress {
        let clampedTotal = max(1, total)
        let scaled = min(300, max(0, completed) * 300 / clampedTotal)
        return .init(completed: scaled, total: 1_000)
    }

    /// Maps SQLite shard ingestion into the remaining 30%–99% of the global sync bar,
    /// leaving 100% for completion so the bar never appears stuck while writing to SQLite.
    nonisolated static func applyPhaseProgress(applied: Int, total: Int, hadDownloads: Bool) -> SyncDomainProgress {
        let clampedTotal = max(1, total)
        let base = hadDownloads ? 300 : 0
        let span = 990 - base
        let scaled = base + min(span, max(0, applied) * span / clampedTotal)
        return .init(completed: scaled, total: 1_000)
    }

    private func run(session: FestivalSession, token: Int) async {
        defer { if token == generation { isColdOrBulk = false; activeDomains.removeAll() } }
        do {
            if let pause = session.offlinePause(bytes: 0) {
                activity = .paused(pause)
                return
            }
            let client = try session.client()
            let wanted = SyncDomainSettings.selectedInstrumentsOnly.value() ? FestivalLaunchResets.visibleInstruments() : Set(Instrument.allCases)
            let wantSongBoards = SyncDomainSettings.topSongLeaderboards.value()
            let wantRankings = SyncDomainSettings.topGlobalLeaderboards.value()
            activeDomains = []
            if wantSongBoards { activeDomains.insert(.topSongLeaderboards) }
            if wantRankings { activeDomains.insert(.topGlobalLeaderboards) }
            var domains = ["offline-meta", "offline-dir", "offline-profiles"]
            if wantSongBoards { domains += ["offline-boards", "offline-bandboards"] }
            if wantRankings { domains.append("offline-rankings") }
            let cursor = try await session.offlineStore.globalCursor(wantedSoloInstruments: wanted)
            didBeginFetch = true
            let version = client.appVersion ?? "1"
            let result = try await client.syncManifest(appVersion: version, cursor: cursor, etag: etags[cursor], domains: domains, policy: .offlineManifest)
            guard token == generation else { return }
            guard case let .changed(manifest, etag, _) = result else {
                transientRetry = 0; rateLimitRetry = 0
                activity = .idle(lastCompleted: lastCompleted)
                return
            }
            let presentOffline = manifest.domains.offline
            if let serverInterval = presentOffline.values.compactMap(\.minIntervalSec).filter({ $0 > 0 }).max() {
                minIntervalSec = serverInterval
            }
            let missingCore = presentOffline["offline-meta"] == nil
                || presentOffline["offline-dir"] == nil
                || presentOffline["offline-profiles"] == nil
            var unsupported: Set<SyncDomainID> = []
            if wantSongBoards, missingCore || presentOffline["offline-boards"] == nil || presentOffline["offline-bandboards"] == nil {
                unsupported.insert(.topSongLeaderboards)
            }
            if wantRankings, missingCore || presentOffline["offline-rankings"] == nil {
                unsupported.insert(.topGlobalLeaderboards)
            }
            unsupportedDomains = unsupported
            let anySupported = (wantSongBoards && !unsupported.contains(.topSongLeaderboards))
                || (wantRankings && !unsupported.contains(.topGlobalLeaderboards))
            guard !presentOffline.isEmpty, !missingCore, anySupported else {
                transientRetry = 0
                activity = .paused(.unsupported)
                return
            }
            var filteredOffline = presentOffline
            if unsupported.contains(.topSongLeaderboards) {
                filteredOffline.removeValue(forKey: "offline-boards")
                filteredOffline.removeValue(forKey: "offline-bandboards")
            }
            if unsupported.contains(.topGlobalLeaderboards) {
                filteredOffline.removeValue(forKey: "offline-rankings")
            }
            let enabled = Set(filteredOffline.keys.filter { $0 != "offline-profiles" })
            let publications = Set(filteredOffline.filter { enabled.contains($0.key) && $0.value.status == .ready }.compactMap { $0.value.publicationId })
            if publications.count > 1 {
                if retry == 0 {
                    retry = 1
                    try? await sleep(.milliseconds(250 + Int(randomUnit() * 250)))
                    if token == generation, !Task.isCancelled { await run(session: session, token: token) }
                } else {
                    retry = 0
                    scheduleBackoff(duration: .seconds(filteredOffline.values.compactMap(\.minIntervalSec).max() ?? 60), token: token)
                }
                return
            }
            retry = 0
            for (domain, value) in filteredOffline where domain != "offline-profiles" && value.status != .ready {
                if value.status == .building {
                    scheduleBackoff(duration: .seconds(max(30, value.retryAfterSec ?? 30)), token: token)
                    return
                }
                if value.status == .unavailable {
                    scheduleBackoff(duration: .seconds(max(60, value.retryAfterSec ?? 60)), token: token)
                    return
                }
            }
            var commitManifests = filteredOffline
            var profilesLaggingRetrySec: Int?
            let dirEpoch = filteredOffline["offline-dir"]?.dirEpoch
            if let profiles = filteredOffline["offline-profiles"] {
                if profiles.status == .building {
                    commitManifests.removeValue(forKey: "offline-profiles")
                    profilesLaggingRetrySec = max(30, profiles.retryAfterSec ?? 30)
                } else if profiles.status == .unavailable {
                    commitManifests.removeValue(forKey: "offline-profiles")
                    profilesLaggingRetrySec = max(60, profiles.retryAfterSec ?? 60)
                } else if profiles.status == .ready, let dirEpoch, profiles.dirEpoch != dirEpoch {
                    commitManifests.removeValue(forKey: "offline-profiles")
                    profilesLaggingRetrySec = max(30, profiles.minIntervalSec ?? 60)
                }
            }
            let refs = Self.subscribedRefs(manifests: commitManifests, wanted: wanted)
            var uncachedRefs: [(String, OfflineShardRef)] = []
            for (domain, ref) in refs {
                if await session.offlineStore.shardSHA(domain: domain, key: ref.shardKey) != ref.sha256 {
                    uncachedRefs.append((domain, ref))
                }
            }
            let bytes = uncachedRefs.reduce(0) { $0 + Int64($1.1.wireBytes) }
            if bytes > 0, let pause = session.offlinePause(bytes: bytes) { activity = .paused(pause); return }
            isColdOrBulk = bytes > 8_000_000 || (bytes > 0 && cursor == OfflineSyncCursor.encode([:]))
            let dirEpochsByDomain = Dictionary(uniqueKeysWithValues: commitManifests.map { ($0.key, $0.value.dirEpoch) })
            let hadDownloads = !uncachedRefs.isEmpty
            let staged = try await Self.downloadStaged(uncachedRefs, client: client, store: session.offlineStore, wanted: wanted, dirEpochsByDomain: dirEpochsByDomain, policy: session.offlineBlobPolicy(bytes: bytes)) { completed, total in
                let progress = Self.downloadPhaseProgress(completed: completed, total: total)
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.activity = .syncing(progress)
                }
            }
            defer { staged.cleanup() }
            guard token == generation, !Task.isCancelled else { return }
            let policyEpoch = await session.offlineStore.currentSoloBoardPolicyEpoch()
            guard token == generation, !Task.isCancelled else { return }
            let nowSongBoards = SyncDomainSettings.topSongLeaderboards.value()
            let nowRankings = SyncDomainSettings.topGlobalLeaderboards.value()
            guard nowSongBoards || nowRankings else { activity = .disabled; return }
            let currentWanted = SyncDomainSettings.selectedInstrumentsOnly.value() ? FestivalLaunchResets.visibleInstruments() : Set(Instrument.allCases)
            let commitWanted = wanted.intersection(currentWanted)
            var needsFollowUpSync = !currentWanted.subtracting(commitWanted).isEmpty
            let togglesChangedMidRun = (wantSongBoards && !nowSongBoards) || (wantRankings && !nowRankings) || (commitWanted != wanted) || needsFollowUpSync
            if !nowSongBoards {
                commitManifests.removeValue(forKey: "offline-boards")
                commitManifests.removeValue(forKey: "offline-bandboards")
            }
            if !nowRankings {
                commitManifests.removeValue(forKey: "offline-rankings")
            }
            let batch = OfflineGlobalBatch(
                manifests: commitManifests,
                stagedShardKeys: staged.stagedKeys,
                shardLoader: staged.makeLoader(),
                wantedSoloInstruments: commitWanted,
                expectedSoloBoardPolicyEpoch: policyEpoch
            )
            var didIntegrityRebuild = false
            do {
                _ = try await session.offlineStore.applyGlobal(batch) { applied, total in
                    let progress = Self.applyPhaseProgress(applied: applied, total: total, hadDownloads: hadDownloads)
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == token else { return }
                        self.activity = .syncing(progress)
                    }
                }
                staged.cleanup()
            }
            catch OfflineSQLiteStoreError.integrity {
                staged.cleanup()
                guard token == generation, !Task.isCancelled else { return }
                etags.removeAll()
                let emptyCursor = OfflineSyncCursor.encode([:])
                let rebuildSongBoards = SyncDomainSettings.topSongLeaderboards.value()
                let rebuildRankings = SyncDomainSettings.topGlobalLeaderboards.value()
                guard rebuildSongBoards || rebuildRankings else { activity = .disabled; return }
                let rebuildWanted = SyncDomainSettings.selectedInstrumentsOnly.value() ? FestivalLaunchResets.visibleInstruments() : Set(Instrument.allCases)
                var rebuildDomains = ["offline-meta", "offline-dir", "offline-profiles"]
                if rebuildSongBoards { rebuildDomains += ["offline-boards", "offline-bandboards"] }
                if rebuildRankings { rebuildDomains.append("offline-rankings") }
                let fullResult = try await client.syncManifest(appVersion: version, cursor: emptyCursor, etag: nil, domains: rebuildDomains, policy: .offlineManifest)
                guard token == generation, !Task.isCancelled else { return }
                guard case let .changed(fullManifest, _, _) = fullResult else {
                    activity = .failed
                    return
                }
                let fullOffline = fullManifest.domains.offline
                if let serverInterval = fullOffline.values.compactMap(\.minIntervalSec).filter({ $0 > 0 }).max() {
                    minIntervalSec = serverInterval
                }
                let rebuildMissingCore = fullOffline["offline-meta"] == nil
                    || fullOffline["offline-dir"] == nil
                    || fullOffline["offline-profiles"] == nil
                var rebuildUnsupported: Set<SyncDomainID> = []
                if rebuildSongBoards, rebuildMissingCore || fullOffline["offline-boards"] == nil || fullOffline["offline-bandboards"] == nil {
                    rebuildUnsupported.insert(.topSongLeaderboards)
                }
                if rebuildRankings, rebuildMissingCore || fullOffline["offline-rankings"] == nil {
                    rebuildUnsupported.insert(.topGlobalLeaderboards)
                }
                unsupportedDomains = rebuildUnsupported
                let anyRebuildSupported = (rebuildSongBoards && !rebuildUnsupported.contains(.topSongLeaderboards))
                    || (rebuildRankings && !rebuildUnsupported.contains(.topGlobalLeaderboards))
                guard !fullOffline.isEmpty, !rebuildMissingCore, anyRebuildSupported else {
                    transientRetry = 0; rateLimitRetry = 0
                    activity = .paused(.unsupported)
                    return
                }
                var rebuildManifests = fullOffline
                if !rebuildSongBoards || rebuildUnsupported.contains(.topSongLeaderboards) {
                    rebuildManifests.removeValue(forKey: "offline-boards")
                    rebuildManifests.removeValue(forKey: "offline-bandboards")
                }
                if !rebuildRankings || rebuildUnsupported.contains(.topGlobalLeaderboards) {
                    rebuildManifests.removeValue(forKey: "offline-rankings")
                }
                profilesLaggingRetrySec = nil
                let rebuildDirEpoch = rebuildManifests["offline-dir"]?.dirEpoch
                if let profiles = rebuildManifests["offline-profiles"] {
                    if profiles.status == .building {
                        rebuildManifests.removeValue(forKey: "offline-profiles")
                        profilesLaggingRetrySec = max(30, profiles.retryAfterSec ?? 30)
                    } else if profiles.status == .unavailable {
                        rebuildManifests.removeValue(forKey: "offline-profiles")
                        profilesLaggingRetrySec = max(60, profiles.retryAfterSec ?? 60)
                    } else if profiles.status == .ready, let rebuildDirEpoch, profiles.dirEpoch != rebuildDirEpoch {
                        rebuildManifests.removeValue(forKey: "offline-profiles")
                        profilesLaggingRetrySec = max(30, profiles.minIntervalSec ?? 60)
                    }
                }
                var expectedReadyKeys: Set<String> = ["offline-meta", "offline-dir"]
                if rebuildSongBoards && !rebuildUnsupported.contains(.topSongLeaderboards) {
                    expectedReadyKeys.insert("offline-boards")
                    expectedReadyKeys.insert("offline-bandboards")
                }
                if rebuildRankings && !rebuildUnsupported.contains(.topGlobalLeaderboards) {
                    expectedReadyKeys.insert("offline-rankings")
                }
                for key in expectedReadyKeys {
                    guard let value = rebuildManifests[key] else {
                        activity = .paused(.unsupported)
                        return
                    }
                    if value.status == .building {
                        scheduleBackoff(duration: .seconds(max(30, value.retryAfterSec ?? 30)), token: token)
                        return
                    }
                    if value.status == .unavailable {
                        scheduleBackoff(duration: .seconds(max(60, value.retryAfterSec ?? 60)), token: token)
                        return
                    }
                }
                let requiredRebuild = rebuildManifests.filter { expectedReadyKeys.contains($0.key) }
                let rebuildPubs = Set(requiredRebuild.values.compactMap(\.publicationId))
                guard requiredRebuild.count == expectedReadyKeys.count,
                      requiredRebuild.values.allSatisfy({ $0.status == .ready }),
                      rebuildPubs.count <= 1 else {
                    scheduleBackoff(duration: .seconds(requiredRebuild.values.compactMap(\.minIntervalSec).max() ?? 60), token: token)
                    return
                }
                let rebuildRefs = Self.subscribedRefs(manifests: rebuildManifests, wanted: rebuildWanted)
                let rebuildBytes = rebuildRefs.reduce(0) { $0 + Int64($1.1.wireBytes) }
                if rebuildBytes > 0, let pause = session.offlinePause(bytes: rebuildBytes) {
                    activity = .paused(pause)
                    return
                }
                isColdOrBulk = rebuildBytes > 0
                let rebuildDirEpochs = Dictionary(uniqueKeysWithValues: rebuildManifests.map { ($0.key, $0.value.dirEpoch) })
                let rebuildHadDownloads = !rebuildRefs.isEmpty
                let freshStaged = try await Self.downloadStaged(
                    rebuildRefs,
                    client: client,
                    store: session.offlineStore,
                    wanted: rebuildWanted,
                    dirEpochsByDomain: rebuildDirEpochs,
                    policy: session.offlineBlobPolicy(bytes: rebuildBytes),
                    bypassCache: true
                ) { completed, total in
                    let progress = Self.downloadPhaseProgress(completed: completed, total: total)
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == token else { return }
                        self.activity = .syncing(progress)
                    }
                }
                defer { freshStaged.cleanup() }
                guard token == generation, !Task.isCancelled else { return }
                let rebuildPolicyEpoch = await session.offlineStore.currentSoloBoardPolicyEpoch()
                guard token == generation, !Task.isCancelled else { return }
                let postRebuildBoards = SyncDomainSettings.topSongLeaderboards.value()
                let postRebuildRankings = SyncDomainSettings.topGlobalLeaderboards.value()
                guard postRebuildBoards || postRebuildRankings else { activity = .disabled; return }
                let postRebuildCurrentWanted = SyncDomainSettings.selectedInstrumentsOnly.value() ? FestivalLaunchResets.visibleInstruments() : Set(Instrument.allCases)
                let postRebuildCommitWanted = rebuildWanted.intersection(postRebuildCurrentWanted)
                needsFollowUpSync = !postRebuildCurrentWanted.subtracting(postRebuildCommitWanted).isEmpty
                if !postRebuildBoards {
                    rebuildManifests.removeValue(forKey: "offline-boards")
                    rebuildManifests.removeValue(forKey: "offline-bandboards")
                }
                if !postRebuildRankings {
                    rebuildManifests.removeValue(forKey: "offline-rankings")
                }
                _ = try await session.offlineStore.applyGlobal(.init(
                    manifests: rebuildManifests,
                    stagedShardKeys: freshStaged.stagedKeys,
                    shardLoader: freshStaged.makeLoader(),
                    wantedSoloInstruments: postRebuildCommitWanted,
                    forceRebuild: true,
                    expectedSoloBoardPolicyEpoch: rebuildPolicyEpoch
                )) { applied, total in
                    let progress = Self.applyPhaseProgress(applied: applied, total: total, hadDownloads: rebuildHadDownloads)
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == token else { return }
                        self.activity = .syncing(progress)
                    }
                }
                freshStaged.cleanup()
                didIntegrityRebuild = true
            }
            guard token == generation, !Task.isCancelled else { return }
            let instruments = await session.offlineStore.syncedSoloBoardInstruments()
            session.syncActivity.setSyncedInstruments(instruments)
            await session.refreshOfflineStorage([.topSongLeaderboards, .topGlobalLeaderboards])
            session.bumpSyncRevisions([.offlineData])
            if let etag, !didIntegrityRebuild, profilesLaggingRetrySec == nil, unsupported.isEmpty, !togglesChangedMidRun {
                etags[cursor] = etag
            }
            transientRetry = 0; rateLimitRetry = 0
            lastCompleted = .now; activity = .idle(lastCompleted: lastCompleted)
            if needsFollowUpSync {
                pending = true
                return
            }
            if let delay = profilesLaggingRetrySec {
                scheduleBackoff(duration: .seconds(delay), token: token, setPaused: false)
            }
        } catch is CancellationError {
            if token == generation, !Task.isCancelled {
                pending = true
            }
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
            let delayMs = Self.rateLimitDelayMs(retryAfter: error.retryAfter, attempt: rateLimitRetry, randomUnit: randomUnit())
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
    static func rateLimitDelayMs(retryAfter: String?, attempt: Int, randomUnit: Double, now: Date = .now) -> Int64 {
        let expSec = Int64(min(300, 5 * (1 << min(max(0, attempt), 6))))
        let headerSec = Int64(RetryAfter.parsedSeconds(retryAfter, now: now) ?? 0)
        let baseSec = max(expSec, headerSec)
        let unit = min(1.0, max(0.0, randomUnit))
        let jitterMs = Int64(Double(expSec) * 250.0 * unit)
        let clampedBase = min(baseSec, Int64.max / 2000)
        return clampedBase * 1000 + jitterMs
    }
    static func subscribedRefs(manifests: [String: OfflineDomainManifest], wanted: Set<Instrument>) -> [(String, OfflineShardRef)] {
        let wantedCodes = Set(wanted.map(\.offlineCode))
        return manifests.flatMap { domain, value in
            value.status == .ready ? value.shards.filter { ref in
                guard domain == "offline-boards", ref.shardKey.hasPrefix("inst:") else { return true }
                let parts = ref.shardKey.split(separator: ":", omittingEmptySubsequences: false)
                guard parts.count >= 2, let chart = Int(parts[1]) else { return false }
                return wantedCodes.contains(chart)
            }.map { (domain, $0) } : []
        }
    }
    private final class StagedOfflineShards: Sendable {
        let directory: URL
        let files: [String: [String: URL]]
        let dirEpochsByDomain: [String: Int?]

        init(directory: URL, files: [String: [String: URL]], dirEpochsByDomain: [String: Int?]) {
            self.directory = directory
            self.files = files
            self.dirEpochsByDomain = dirEpochsByDomain
        }

        deinit {
            cleanup()
        }

        var stagedKeys: [String: Set<String>] {
            files.mapValues { Set($0.keys) }
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: directory)
        }

        func makeLoader() -> @Sendable (String, OfflineShardRef) throws -> OfflineShard? {
            let files = self.files
            let dirEpochsByDomain = self.dirEpochsByDomain
            return { domain, ref in
                guard let url = files[domain]?[ref.shardKey] else { return nil }
                let wire = try Data(contentsOf: url)
                let raw = try OfflineShardCodec.gunzip(wire, rawBytes: ref.rawBytes)
                let subject = domain.hasPrefix("p:") || domain.hasPrefix("b:") || domain == "offline-subjects"
                let expectedDirEpoch = dirEpochsByDomain[domain] ?? nil
                return try OfflineShardCodec.decode(
                    raw,
                    ref: ref,
                    domain: subject ? "offline-subjects" : domain,
                    dirEpoch: subject ? nil : expectedDirEpoch
                )
            }
        }
    }

    private static func downloadStaged(
        _ refs: [(String, OfflineShardRef)],
        client: FestivalAPI,
        store: OfflineSQLiteStore,
        wanted: Set<Instrument>,
        dirEpochsByDomain: [String: Int?] = [:],
        policy: SyncRequestPolicy = .offlineBlob(allowsCellular: true, allowsConstrained: true),
        bypassCache: Bool = false,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> StagedOfflineShards {
        let fileManager = FileManager.default
        let baseDir = store.rootDirectory?.appendingPathComponent("staging", isDirectory: true)
            ?? fileManager.temporaryDirectory
        let stageDir = baseDir.appendingPathComponent("dl-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stageDir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var protectedDir = stageDir
        try? protectedDir.setResourceValues(values)
        #if os(iOS)
        try? fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: stageDir.path)
        #endif

        let total = refs.reduce(0) { $0 + $1.1.wireBytes }
        var files: [String: [String: URL]] = [:]
        var completed = 0
        var index = 0
        do {
            while index < refs.count {
                let end = min(index + 3, refs.count)
                let slice = Array(refs[index..<end].enumerated())
                let baseOffset = index
                try await withThrowingTaskGroup(of: (String, String, URL?, Int).self) { group in
                    for (offset, (domain, ref)) in slice {
                        let expectedDirEpoch = dirEpochsByDomain[domain] ?? nil
                        let fileURL = stageDir.appendingPathComponent("shard-\(baseOffset + offset).gz")
                        group.addTask {
                            if !bypassCache, let cached = await store.shardSHA(domain: domain, key: ref.shardKey), cached == ref.sha256 {
                                return (domain, ref.shardKey, nil, ref.wireBytes)
                            }
                            let wire = try await client.syncOfflineShard(sha256: ref.sha256, wireBytes: ref.wireBytes, rawBytes: ref.rawBytes, policy: policy)
                            try autoreleasepool {
                                let raw = try OfflineShardCodec.gunzip(wire, rawBytes: ref.rawBytes)
                                let subject = domain.hasPrefix("p:") || domain.hasPrefix("b:") || domain == "offline-subjects"
                                _ = try OfflineShardCodec.decode(raw, ref: ref, domain: subject ? "offline-subjects" : domain, dirEpoch: subject ? nil : expectedDirEpoch)
                                try wire.write(to: fileURL, options: .atomic)
                                #if os(iOS)
                                try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: fileURL.path)
                                #endif
                            }
                            return (domain, ref.shardKey, fileURL, ref.wireBytes)
                        }
                    }
                    for try await (domain, key, url, bytes) in group {
                        if let url { files[domain, default: [:]][key] = url }
                        completed += bytes
                        progress(completed, total)
                    }
                }
                index = end
            }
            return StagedOfflineShards(directory: stageDir, files: files, dirEpochsByDomain: dirEpochsByDomain)
        } catch {
            try? fileManager.removeItem(at: stageDir)
            throw error
        }
    }

    static func download(_ refs: [(String, OfflineShardRef)], client: FestivalAPI, store: OfflineSQLiteStore, wanted: Set<Instrument>, dirEpochsByDomain: [String: Int?] = [:],
                         policy: SyncRequestPolicy = .offlineBlob(allowsCellular: true, allowsConstrained: true),
                         bypassCache: Bool = false,
                         progress: @escaping @Sendable (Int, Int) -> Void) async throws -> [String: [String: OfflineShard]] {
        let total = refs.reduce(0) { $0 + $1.1.wireBytes }
        var decoded: [String: [String: OfflineShard]] = [:]
        var completed = 0
        var index = 0
        while index < refs.count {
            let slice = Array(refs[index..<min(index + 4, refs.count)])
            try await withThrowingTaskGroup(of: (String, String, OfflineShard?, Int).self) { group in
                for (domain, ref) in slice {
                    let expectedDirEpoch = dirEpochsByDomain[domain] ?? nil
                    group.addTask {
                        if !bypassCache, let cached = await store.shardSHA(domain: domain, key: ref.shardKey), cached == ref.sha256 {
                            return (domain, ref.shardKey, nil, ref.wireBytes)
                        }
                        let wire = try await client.syncOfflineShard(sha256: ref.sha256, wireBytes: ref.wireBytes, rawBytes: ref.rawBytes, policy: policy)
                        let raw = try OfflineShardCodec.gunzip(wire, rawBytes: ref.rawBytes)
                        let subject = domain.hasPrefix("p:") || domain.hasPrefix("b:") || domain == "offline-subjects"
                        let shard = try OfflineShardCodec.decode(raw, ref: ref, domain: subject ? "offline-subjects" : domain, dirEpoch: subject ? nil : expectedDirEpoch)
                        return (domain, ref.shardKey, shard, ref.wireBytes)
                    }
                }
                for try await (domain, key, shard, bytes) in group {
                    if let shard { decoded[domain, default: [:]][key] = shard }
                    completed += bytes; progress(completed, total)
                }
            }
            index += slice.count
        }
        return decoded
    }
}
