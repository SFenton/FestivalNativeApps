import Foundation
import Observation
import Testing
import FestivalCore
@testable import FestivalUI

@Suite(.serialized)
enum SyncDomainSerializedTests {}

extension SyncDomainSerializedTests {
@MainActor
@Suite(.serialized)
struct SyncSettingsTests {
@MainActor
@Test func resetAppSettingsPreservesOfflineStructuredChanges() throws {
    let store = try #require(UserDefaults(suiteName: "fst-sync-tests-\(UUID())"))
    store.set(false, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
    store.set(true, forKey: SyncDomainSettings.selectedInstrumentsOnly.rawValue)
    let result = SettingsRegistry.resetAll(in: store, connectivity: .offline)
    #expect(result.skippedOfflineSyncDomains)
    #expect(!SyncDomainSettings.selectedProfileScores.value(in: store))
    #expect(SyncDomainSettings.selectedInstrumentsOnly.value(in: store))
    #expect(!SettingsRegistry.resetAll(in: store, connectivity: .online).skippedOfflineSyncDomains)
    #expect(SyncDomainSettings.selectedProfileScores.value(in: store))
    #expect(!SyncDomainSettings.selectedInstrumentsOnly.value(in: store))
}

@MainActor
@Test func syncStorageRejectsOlderDomainGeneration() {
    let model = SyncStorageModel()
    model.publish(.selectedProfileScores, bytes: 200, itemCount: 3, generation: 5)
    #expect(model.snapshot(.selectedProfileScores).itemCount == 3)
    model.reset(domain: .selectedProfileScores, minimumGeneration: 6)
    model.publish(.selectedProfileScores, bytes: 200, itemCount: 3, generation: 5)
    #expect(model.snapshot(.selectedProfileScores).bytes == 0)
}

@MainActor
@Test func offlineSQLiteSessionStartsBothEnginesAndKeepsBareSessionsInMemory() async throws {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource },
        syncConnectivity: SyncTestConnectivity(.offline))
    #expect(session.offlineStore.rootDirectory == nil)
    #expect(session.syncActivity.registeredDomains.contains(.topSongLeaderboards))
    #expect(session.syncActivity.registeredDomains.contains(.topGlobalLeaderboards))
    #expect(session.syncActivity.registeredDomains.contains(.selectedProfileScores))
    #expect(session.syncActivity.registeredDomains.contains(.selectedProfileRivals))
    #expect(session.syncActivity.registeredDomains.contains(.offlineSuggestions))
    session.startOfflineSync()
    #expect(await session.offlineStore.syncedSoloBoardInstruments().isEmpty)
    #expect(await session.clearOfflineDomain(.offlineSuggestions))
    #expect(await session.offlineStore.clear())
}

@MainActor
@Test func clearAllCancelsStructuredFacadesWithoutPerDomainClears() async {
    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online))
    let engines = [SyncTestEngine(.selectedProfileScores), SyncTestEngine(.selectedProfileRivals),
                   SyncTestEngine(.topSongLeaderboards), SyncTestEngine(.topGlobalLeaderboards),
                   SyncTestEngine(.offlineSuggestions)]
    for engine in engines { center.register(engine) }
    center.syncNow()
    center.cancelOfflineForRootClear()
    #expect(!center.isManualSyncInFlight)
    #expect(!center.lastRunWasManual)
    #expect(engines.allSatisfy { $0.cancelCalls == 1 && $0.clearCalls == 0 })
}

@MainActor
@Test func onlyColdBulkOrManualSyncBypassesSettingsDebounce() {
    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online))
    let songs = SyncTestEngine(.songs)
    let scores = SyncTestEngine(.selectedProfileScores)
    center.register(songs)
    center.register(scores)
    songs.activity = .syncing(nil)
    center.register(songs)
    #expect(!center.progress.isColdOrBulk)
    #expect(!center.progress.isManualRun)
    songs.isColdOrBulk = true
    center.register(songs)
    #expect(center.progress.isColdOrBulk)
    songs.activity = .idle(lastCompleted: .now)
    center.register(songs)
    songs.isColdOrBulk = false
    scores.activity = .syncing(nil)
    center.register(scores)
    #expect(!center.progress.isColdOrBulk)
    scores.isColdOrBulk = true
    center.register(scores)
    #expect(center.progress.isColdOrBulk)
    scores.activity = .idle(lastCompleted: .now)
    center.register(scores)
    center.syncNow()
    #expect(center.progress.isManualRun)
}

@MainActor
@Test func forcedAndBackgroundIndicatorHidesAreImmediateButNormalCompletionFades() {
    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online))
    let songs = SyncTestEngine(.songs)
    center.register(songs)
    songs.activity = .syncing(nil)
    center.register(songs)
    center.syncNow()
    #expect(center.indicatorVisible)
    center.sceneBackgrounded(true)
    #expect(!center.indicatorVisible)
    #expect(center.indicatorHidesImmediately)
    center.register(songs)
    #expect(!center.indicatorVisible)
    center.sceneBackgrounded(false)
    center.hideIndicatorImmediately()
    #expect(!center.indicatorVisible)
    #expect(center.indicatorHidesImmediately)
    #expect(FestivalNavSyncIndicator.animationDuration(visible: false, hidesImmediately: true, reduceMotion: false) == nil)
    #expect(FestivalNavSyncIndicator.animationDuration(visible: false, hidesImmediately: false, reduceMotion: true) == nil)
    #expect(FestivalNavSyncIndicator.animationDuration(visible: false, hidesImmediately: false, reduceMotion: false) == 0.3)
    #expect(FestivalNavSyncIndicator.animationDuration(visible: true, hidesImmediately: true, reduceMotion: false) == 0.15)
    #expect(FestivalNavSyncIndicator.AnimationState(visible: false, hidesImmediately: false, reduceMotion: false)
        != FestivalNavSyncIndicator.AnimationState(visible: false, hidesImmediately: true, reduceMotion: false))
}

@MainActor
@Test func normalSyncCompletionEntersTheAnimatedFadeOut() async {
    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online))
    let songs = SyncTestEngine(.songs)
    center.register(songs)
    center.syncNow()
    #expect(center.indicatorVisible)
    songs.activity = .idle(lastCompleted: .now)
    center.register(songs)
    #expect(center.indicatorVisible)
    try? await Task.sleep(for: .milliseconds(550))
    #expect(!center.indicatorVisible)
    #expect(!center.indicatorHidesImmediately)
}

@MainActor
@Test func syncClearFailurePersistsUntilAnotherClearSucceeds() {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let first = "Couldn’t clear all synced data. Try again."
    let second = "Couldn’t clear album art. Try again."
    session.recordSyncClearResult(false, message: first)
    #expect(session.syncClearError == first)
    session.recordSyncClearResult(false, message: second)
    #expect(session.syncClearError == second)
    session.recordSyncClearResult(true, message: "")
    #expect(session.syncClearError == nil)
}

@MainActor
@Test func instrumentChangesDebounceBeforeClearingAndTriggerOnlineDomainSync() async throws {
    #expect(SyncActivityCenter.defaultInstrumentDebounce == .milliseconds(500))
    let defaults = UserDefaults.standard
    let keys = ["fst.settings.showLead", SyncDomainSettings.topSongLeaderboards.rawValue,
                SyncDomainSettings.selectedInstrumentsOnly.rawValue, "fst.settings.showBass",
                "fst.settings.showDrums", "fst.settings.showVocals", "fst.settings.showProLead",
                "fst.settings.showProBass", "fst.settings.showKaraoke", "fst.settings.showProCymbals",
                "fst.settings.showProDrums"]
    let old = keys.map { defaults.object(forKey: $0) }
    defer { for (key, value) in zip(keys, old) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    } }
    defaults.set(true, forKey: keys[0])
    defaults.set(true, forKey: keys[1])
    defaults.set(true, forKey: keys[2])
    for key in keys.dropFirst(3) { defaults.set(true, forKey: key) }
    var cleared: [Set<Instrument>] = []
    var storageUpdates = 0
    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online),
        instrumentClear: { cleared.append($0) }, instrumentStorage: { storageUpdates += 1 },
        instrumentDebounce: .milliseconds(40))
    let engine = SyncTestEngine(.topSongLeaderboards)
    center.register(engine)

    // Quickly hiding and restoring an instrument within the debounce window must not prune.
    defaults.set(false, forKey: keys[0])
    center.settingsChanged()
    #expect(cleared.isEmpty)
    defaults.set(true, forKey: keys[0])
    center.settingsChanged()
    try await Task.sleep(for: .milliseconds(80))
    #expect(cleared.isEmpty)
    #expect(storageUpdates == 0)
    #expect(engine.syncCalls == 0)

    // Persisted hide prunes after debounce and triggers online resync.
    defaults.set(false, forKey: keys[0])
    center.settingsChanged()
    #expect(cleared.isEmpty)
    try await Task.sleep(for: .milliseconds(80))
    #expect(cleared == [[.lead]])
    #expect(storageUpdates == 1)
    #expect(engine.syncCalls == 1)

    defaults.set(true, forKey: keys[0])
    defaults.set(false, forKey: keys[2])
    center.settingsChanged()
    try await Task.sleep(for: .milliseconds(80))
    #expect(cleared == [[.lead], []])
    #expect(storageUpdates == 2)
    #expect(engine.syncCalls == 2)

    var offlineCleared: [Set<Instrument>] = []
    defaults.set(true, forKey: keys[2])
    let offline = SyncActivityCenter(connectivity: SyncTestConnectivity(.offline),
        instrumentClear: { offlineCleared.append($0) }, instrumentDebounce: .milliseconds(40))
    let offlineEngine = SyncTestEngine(.topSongLeaderboards)
    offline.register(offlineEngine)
    defaults.set(false, forKey: keys[0])
    offline.settingsChanged()
    // Re-enabling immediately while offline preserves data without pruning.
    defaults.set(true, forKey: keys[0])
    offline.settingsChanged()
    try await Task.sleep(for: .milliseconds(80))
    #expect(offlineCleared.isEmpty)
    #expect(offlineEngine.syncCalls == 0)

    // Sustained offline hide prunes after debounce without calling online sync.
    defaults.set(false, forKey: keys[0])
    offline.settingsChanged()
    try await Task.sleep(for: .milliseconds(80))
    #expect(offlineCleared == [[.lead]])
    #expect(offlineEngine.syncCalls == 0)
}

@MainActor
@Test func instrumentClearErrorIsPublishedAndRetriedUntilSuccess() async throws {
    let defaults = UserDefaults.standard
    let key = SyncDomainSettings.selectedInstrumentsOnly.rawValue
    let old = defaults.object(forKey: key)
    let domainKey = SyncDomainSettings.topSongLeaderboards.rawValue
    let oldDomain = defaults.object(forKey: domainKey)
    let showLead = "fst.settings.showLead"
    let oldLead = defaults.object(forKey: showLead)
    defer {
        if let old { defaults.set(old, forKey: key) } else { defaults.removeObject(forKey: key) }
        if let oldDomain { defaults.set(oldDomain, forKey: domainKey) } else { defaults.removeObject(forKey: domainKey) }
        if let oldLead { defaults.set(oldLead, forKey: showLead) } else { defaults.removeObject(forKey: showLead) }
    }
    defaults.set(true, forKey: domainKey)
    defaults.set(false, forKey: key)
    defaults.set(false, forKey: showLead)
    var updated = 0
    var attempts = 0
    var shouldFail = true
    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online),
        instrumentClear: { _ in
            attempts += 1
            if shouldFail { throw CocoaError(.fileWriteUnknown) }
        }, instrumentStorage: { updated += 1 },
        instrumentDebounce: .milliseconds(20))
    let engine = SyncTestEngine(.topSongLeaderboards)
    center.register(engine)
    defaults.set(true, forKey: key)
    center.settingsChanged()
    try await Task.sleep(for: .milliseconds(60))
    #expect(attempts == 1)
    #expect(center.instrumentClearError != nil)
    #expect(updated == 1)
    #expect(engine.syncCalls == 0)

    // Retry succeeds on subsequent trigger without requiring a new settings flip.
    shouldFail = false
    center.sceneBackgrounded(false)
    try await Task.sleep(for: .milliseconds(60))
    #expect(attempts == 2)
    #expect(center.instrumentClearError == nil)
    #expect(updated == 2)
    #expect(engine.syncCalls == 1)
}

@MainActor
@Test func relaunchReconcilesUnprunedExcludedInstrumentsFromDisk() async throws {
    let defaults = UserDefaults.standard
    let keys = ["fst.settings.showLead", SyncDomainSettings.topSongLeaderboards.rawValue,
                SyncDomainSettings.selectedInstrumentsOnly.rawValue]
    let old = keys.map { defaults.object(forKey: $0) }
    defer { for (key, value) in zip(keys, old) {
        if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    } }
    // Persist hidden Lead + selectedInstrumentsOnly BEFORE constructing SyncActivityCenter (simulating relaunch
    // after app termination during the 500 ms debounce window).
    defaults.set(false, forKey: keys[0])
    defaults.set(true, forKey: keys[1])
    defaults.set(true, forKey: keys[2])

    var cleared: [Set<Instrument>] = []
    var storageUpdates = 0
    let center = SyncActivityCenter(
        connectivity: SyncTestConnectivity(.offline),
        instrumentProbe: { [.lead, .bass] },
        instrumentClear: { cleared.append($0) },
        instrumentStorage: { storageUpdates += 1 },
        instrumentDebounce: .milliseconds(20)
    )
    try await Task.sleep(for: .milliseconds(60))
    #expect(cleared.count == 1)
    #expect(cleared[0].contains(.lead))
    #expect(storageUpdates == 1)
    #expect(!center.hasSyncedHiddenInstruments)

    // When online with registered leaderboard engines, startup reconciliation cancels and restarts enabled global domains.
    let globalKey = SyncDomainSettings.topGlobalLeaderboards.rawValue
    let oldGlobal = defaults.object(forKey: globalKey)
    defer {
        if let oldGlobal { defaults.set(oldGlobal, forKey: globalKey) } else { defaults.removeObject(forKey: globalKey) }
    }
    defaults.set(true, forKey: globalKey)
    var onlineCleared: [Set<Instrument>] = []
    let onlineCenter = SyncActivityCenter(
        connectivity: SyncTestConnectivity(.online),
        instrumentProbe: { [.lead, .bass] },
        instrumentClear: { onlineCleared.append($0) },
        instrumentDebounce: .milliseconds(20)
    )
    let songEngine = SyncTestEngine(.topSongLeaderboards)
    let globalEngine = SyncTestEngine(.topGlobalLeaderboards)
    onlineCenter.register(songEngine)
    onlineCenter.register(globalEngine)
    try await Task.sleep(for: .milliseconds(80))
    #expect(onlineCleared.count == 1)
    #expect(songEngine.cancelCalls == 1)
    #expect(songEngine.syncCalls == 1)
    #expect(globalEngine.syncCalls == 1)
}

@MainActor
@Test func coldOfflineCurrentCatalogReturnsSavedDiskSnapshotWithoutNetworkRead() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("fst-ws5-offline-cold-\(UUID())")
    let songsRoot = base.appendingPathComponent("Sync/Songs/v1", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let item = SyncSongsItem(
        songId: "offline-song",
        sha256: String(repeating: "c", count: 64),
        songJSON: Data(#"{"songId":"offline-song","title":"Offline Song","artist":"Fixture"}"#.utf8)
    )
    let domain = SyncSongsDomain(
        status: .ready, position: "epoch.1", publicationId: 12,
        currentSeason: nil, totalCount: 1,
        manifestDigest: SongsSyncStore.manifestDigest(items: ["offline-song": item]),
        reset: true, items: [item], removed: []
    )
    _ = try await SongsSyncStore(rootDirectory: songsRoot).apply(domain, cursor: "s1.offline", etag: nil)

    let session = FestivalSession(
        factory: { throw URLError(.notConnectedToInternet) },
        songsStore: SongsSyncStore(rootDirectory: songsRoot),
        syncConnectivity: SyncTestConnectivity(.offline)
    )
    session.startSongsSync()
    let payload = try await session.currentCatalog()
    #expect(payload.isStale)
    #expect(payload.catalog.songs.map(\.songId) == ["offline-song"])
    let fresh = CatalogPayload(
        catalog: payload.catalog,
        publicationId: 12,
        observedPublicationId: 12,
        isStale: false
    )
    session.committedCatalog = fresh
    let cached = try await session.catalog(preferCommitted: true, forceLive: false)
    #expect(!cached.isStale)
    #expect(cached.observedPublicationId == 12)
    let forcedOffline = try await session.catalog(preferCommitted: true, forceLive: true)
    #expect(forcedOffline.isStale)
    #expect(forcedOffline.observedPublicationId == 12)
    #expect(forcedOffline.catalog.songs.map(\.songId) == ["offline-song"])
}

@MainActor
@Test func clearingEnabledStructuredDomainOfflineResyncsOnReconnect() async {
    let key = SyncDomainSettings.selectedProfileScores.rawValue
    let previous = UserDefaults.standard.object(forKey: key)
    UserDefaults.standard.set(true, forKey: key)
    defer {
        if let previous { UserDefaults.standard.set(previous, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }
    let connectivity = SyncTestConnectivity(.offline)
    let session = FestivalSession(
        factory: { throw URLError(.notConnectedToInternet) },
        syncConnectivity: connectivity
    )
    let engine = SyncTestEngine(.selectedProfileScores)
    session.syncActivity.register(engine)
    #expect(await session.clearOfflineDomain(.selectedProfileScores))
    #expect(engine.clearCalls == 1)
    #expect(engine.syncCalls == 0)
    connectivity.state = .online
    session.syncActivity.refreshConnectivity()
    #expect(engine.syncCalls == 1)
}

@MainActor
@Test func onlineResyncBeforeRegistrationRunsWhenEngineRegistersAndReenablingStructuredDomainsSyncs() {
    let domains: [SyncDomainID] = [
        .selectedProfileScores,
        .topGlobalLeaderboards,
        .selectedProfileRivals,
        .offlineSuggestions,
    ]
    let keys = domains.compactMap { SyncDomainSettings.setting(for: $0)?.rawValue }
    let previous = Dictionary(uniqueKeysWithValues: keys.map { ($0, UserDefaults.standard.object(forKey: $0)) })
    defer {
        for key in keys {
            if let value = previous[key] ?? nil { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }
    for key in keys { UserDefaults.standard.set(true, forKey: key) }
    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online))
    center.scheduleResyncWhenOnline(.selectedProfileScores)
    let scoresEngine = SyncTestEngine(.selectedProfileScores)
    center.register(scoresEngine)
    #expect(scoresEngine.syncCalls == 1)

    let engines = Dictionary(uniqueKeysWithValues: domains.map { domain -> (SyncDomainID, SyncTestEngine) in
        let engine = domain == .selectedProfileScores ? scoresEngine : SyncTestEngine(domain)
        if domain != .selectedProfileScores { center.register(engine) }
        return (domain, engine)
    })
    for key in keys { UserDefaults.standard.set(false, forKey: key) }
    center.settingsChanged()
    let baseline = engines.mapValues(\.syncCalls)
    for key in keys { UserDefaults.standard.set(true, forKey: key) }
    center.settingsChanged()
    for domain in domains {
        #expect(engines[domain]?.syncCalls == (baseline[domain] ?? 0) + 1)
    }
}

@MainActor
@Test func reenablingStructuredDomainDuringAsyncClearDefersResyncUntilClearCompletes() async throws {
    let key = SyncDomainSettings.selectedProfileScores.rawValue
    let previous = UserDefaults.standard.object(forKey: key)
    UserDefaults.standard.set(false, forKey: key)
    defer {
        if let previous { UserDefaults.standard.set(previous, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }
    let session = FestivalSession(
        factory: { throw URLError(.notConnectedToInternet) },
        syncConnectivity: SyncTestConnectivity(.online)
    )
    let engine = SyncTestEngine(.selectedProfileScores)
    var didStartClear = false
    var finished = false
    var resumeClear: CheckedContinuation<SyncClearResult, Never>?
    defer {
        finished = true
        resumeClear?.resume(returning: .cleared)
        resumeClear = nil
    }
    engine.onClear = {
        await withCheckedContinuation { continuation in
            didStartClear = true
            if finished {
                continuation.resume(returning: .cleared)
            } else {
                resumeClear = continuation
            }
        }
    }
    session.syncActivity.register(engine)
    let clearTask = Task { @MainActor in
        await session.clearOfflineDomain(.selectedProfileScores)
    }
    for _ in 0..<400 {
        if didStartClear { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    try #require(didStartClear, "Timed out waiting for the clear to start")
    UserDefaults.standard.set(true, forKey: key)
    session.syncActivity.settingsChanged()
    #expect(engine.syncCalls == 0)
    resumeClear?.resume(returning: .cleared)
    resumeClear = nil
    #expect(await clearTask.value)
    #expect(engine.syncCalls == 1)
}

@MainActor
@Test func overlappingDisableJoinsInFlightClearWithoutExtraCancelOrFalseFailure() async throws {
    let key = SyncDomainSettings.selectedProfileScores.rawValue
    let previous = UserDefaults.standard.object(forKey: key)
    UserDefaults.standard.set(true, forKey: key)
    defer {
        if let previous { UserDefaults.standard.set(previous, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }
    let session = FestivalSession(
        factory: { throw URLError(.notConnectedToInternet) },
        syncConnectivity: SyncTestConnectivity(.online)
    )
    let engine = SyncTestEngine(.selectedProfileScores)
    var didStartClear = false
    var finished = false
    var resumeClear: CheckedContinuation<SyncClearResult, Never>?
    defer {
        finished = true
        resumeClear?.resume(returning: .cleared)
        resumeClear = nil
    }
    engine.onClear = {
        await withCheckedContinuation { continuation in
            didStartClear = true
            if finished {
                continuation.resume(returning: .cleared)
            } else {
                resumeClear = continuation
            }
        }
    }
    session.syncActivity.register(engine)
    let firstClear = Task { @MainActor in
        await session.clearOfflineDomain(.selectedProfileScores)
    }
    for _ in 0..<400 {
        if didStartClear { break }
        try await Task.sleep(for: .milliseconds(25))
    }
    try #require(didStartClear, "Timed out waiting for the clear to start")
    UserDefaults.standard.set(false, forKey: key)
    session.syncActivity.settingsChanged()
    let secondClear = Task { @MainActor in
        await session.clearOfflineDomain(.selectedProfileScores)
    }
    await Task.yield()
    #expect(engine.cancelCalls == 1)
    #expect(engine.clearCalls == 1)
    resumeClear?.resume(returning: .cleared)
    resumeClear = nil
    #expect(await firstClear.value)
    #expect(await secondClear.value)
    #expect(engine.syncCalls == 0)
}

@MainActor
@Test func manualArtworkSyncReportsKnownProgressAndTracksManualCompletionFlag() {
    let session = FestivalSession(
        factory: { throw URLError(.notConnectedToInternet) },
        syncConnectivity: SyncTestConnectivity(.online)
    )
    let coordinator = SyncCoordinator(
        session: session,
        inputProvider: {
            .init(sceneActive: true, pathKnown: true, pathSatisfied: true,
                  constrained: false, expensive: false, lowPower: false, syncOnCellular: true)
        },
        preferenceProvider: { true }
    )
    coordinator.syncNow()
    #expect(coordinator.activity == .syncing(nil))
    coordinator.publish(.init(phase: .syncing, cached: 3, total: 10), force: true)
    #expect(coordinator.activity == .syncing(.init(completed: 3, total: 10)))

    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online))
    let songs = SyncTestEngine(.songs)
    center.register(songs)
    songs.activity = .syncing(.init(completed: 1, total: 2))
    center.register(songs)
    #expect(!center.lastRunWasManual)
    songs.activity = .idle(lastCompleted: .now)
    center.register(songs)
    #expect(!center.lastRunWasManual)
    #expect(center.manualCompletionCount == 0)

    center.syncNow()
    #expect(center.lastRunWasManual)
    songs.activity = .idle(lastCompleted: .now)
    center.register(songs)
    #expect(center.progress.phase == .complete)
    #expect(center.lastRunWasManual)
    #expect(center.manualCompletionCount == 1)

    // Starting a second manual sync while background syncing keeps phase at .syncing
    // and must still advance manualCompletionCount upon completion.
    songs.activity = .syncing(.init(completed: 1, total: 3))
    center.register(songs)
    #expect(center.progress.phase == .syncing)
    center.syncNow()
    #expect(center.isManualSyncInFlight)
    songs.activity = .idle(lastCompleted: .now)
    center.register(songs)
    #expect(center.progress.phase == .complete)
    #expect(center.manualCompletionCount == 2)
}

@MainActor
@Test func clearAnnouncementsReflectDeferredOfflineResync() {
    #expect(ClearAllSyncedDataConfirmation.announcement(cleared: true, syncEnabled: true, connectivity: .offline)
        == "Synced data cleared. Enabled items will re-sync when you are online.")
    #expect(ClearAllSyncedDataConfirmation.announcement(cleared: true, syncEnabled: false, connectivity: .offline)
        == "Synced data cleared. Enabled items will re-sync when you are online.")
    #expect(ClearAllSyncedDataConfirmation.announcement(cleared: true, syncEnabled: true, connectivity: .online)
        == "Synced data cleared. Re-syncing song list, album art, and enabled offline data.")
    #expect(ClearAllSyncedDataConfirmation.announcement(cleared: true, syncEnabled: false, connectivity: .online)
        == "Synced data cleared. Re-syncing song list and enabled offline data.")
    #expect(ClearSyncedDataConfirmation.announcement(cleared: true, syncEnabled: true, connectivity: .offline)
        == "Album art cleared. Album art will re-sync when you are online.")
    #expect(ClearSyncedDataConfirmation.announcement(cleared: true, syncEnabled: true, connectivity: .online)
        == "Album art cleared. Re-syncing album art.")
    #expect(ClearStructuredSyncConfirmation.message(connectivity: .offline, enabled: true)
        == "This will clear saved data on this device. It will re-sync when you are online.")
    #expect(ClearStructuredSyncConfirmation.message(connectivity: .offline, enabled: false)
        == "This will clear saved data on this device.")
    #expect(ClearStructuredSyncConfirmation.message(connectivity: .online, enabled: true)
        == "This will clear saved data on this device.")
}

@MainActor
@Test func freshSyncRunProgressAndPostClearSamePublicationStorageAreIndependent() {
    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online))
    let engine = SyncTestEngine(.songs)
    center.register(engine)
    engine.activity = .syncing(.init(completed: 10, total: 10))
    center.register(engine)
    #expect(center.progress.fraction == 1)
    engine.activity = .idle(lastCompleted: .now)
    center.register(engine)
    #expect(center.progress.phase == .complete)
    engine.activity = .syncing(.init(completed: 1, total: 10))
    center.register(engine)
    #expect(center.progress.fraction == 0.1)
    let storage = SyncStorageModel()
    let publication: UInt64 = 42
    storage.publish(.songs, bytes: 200, itemCount: 3, generation: publication)
    storage.reset(domain: .songs)
    storage.publish(.songs, bytes: 200, itemCount: 3, generation: publication)
    #expect(storage.snapshot(.songs).bytes == 0)
    let inFlightBeforeReset = storage.nextGeneration()
    storage.reset(domain: .songs)
    storage.publish(.songs, bytes: 200, itemCount: 3, generation: inFlightBeforeReset)
    #expect(storage.snapshot(.songs).bytes == 0)
    #expect(storage.snapshot(.songs).itemCount == nil)
    let next = storage.nextGeneration()
    storage.publish(.songs, bytes: 200, itemCount: 3, generation: next)
    #expect(storage.snapshot(.songs).bytes == 200)
    #expect(storage.snapshot(.songs).generation > publication)
}

@MainActor
@Test func settingsIndeterminateProgressNeverUsesZeroPercent() {
    let presentation = SyncSettingsProgress.presentation(.init(phase: .syncing, activeDomains: [.songs]))
    #expect(presentation.percent == nil)
    #expect(presentation.spokenValue == "Syncing Songs Catalogue")
    let paused = SyncSettingsProgress.presentation(.init(phase: .paused(.lowPowerMode)))
    #expect(paused.percent == nil)
    #expect(paused.footnote == "Paused — Low Power Mode is on.")
    let failed = SyncSettingsProgress.presentation(.init(phase: .failed))
    #expect(failed.spokenValue == "Sync Failed — Tap Sync Now to retry")
}

@MainActor
@Test func structuredClearPropagatesEngineFailureToSettingsCaller() async {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let engine = SyncTestEngine(.selectedProfileScores)
    engine.clearResult = .failed("Couldn’t remove data.")
    session.syncActivity.register(engine)
    let cleared = await session.clearOfflineDomain(.selectedProfileScores)
    #expect(!cleared)
    #expect(engine.clearCalls == 1)
}

@MainActor
@Test func clearAllPropagatesBusyAndFailedEnginesWithoutSkippingOtherDomains() async {
    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online))
    let busy = SyncTestEngine(.selectedProfileScores)
    busy.clearResult = .busy
    let failed = SyncTestEngine(.selectedProfileRivals)
    failed.clearResult = .failed("cleanup failed")
    let cleared = SyncTestEngine(.offlineSuggestions)
    for engine in [busy, failed, cleared] { center.register(engine) }
    #expect(await center.clearOffline() == false)
    #expect(busy.clearCalls == 1)
    #expect(failed.clearCalls == 1)
    #expect(cleared.clearCalls == 1)
    busy.clearResult = .cleared
    failed.clearResult = .cleared
    #expect(await center.clearOffline())
}

@MainActor
@Test func shallowCustomSongsRootDoesNotTouchUnrelatedOfflineDirectory() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("fst-shallow-songs-\(UUID())")
    let customSongs = base.appendingPathComponent("CustomSongs/leaf", isDirectory: true)
    let unrelatedOffline = base.appendingPathComponent("Offline", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: customSongs, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: unrelatedOffline, withIntermediateDirectories: true)
    let sentinel = unrelatedOffline.appendingPathComponent("keep.txt")
    try Data([1, 2, 3]).write(to: sentinel)

    let session = FestivalSession(
        factory: { throw FestivalAPIError.invalidResource },
        songsStore: SongsSyncStore(rootDirectory: customSongs),
        syncConnectivity: SyncTestConnectivity(.offline)
    )
    _ = await session.clearAllSyncedData()
    #expect(FileManager.default.fileExists(atPath: sentinel.path))
}

@MainActor
@Test func zeroByteFilesKeepClearEnabledAcrossAllDomains() {
    #expect(!SyncStorageModel.canClear(bytes: 0, itemCount: nil))
    #expect(!SyncStorageModel.canClear(bytes: 0, itemCount: 0))
    #expect(SyncStorageModel.canClear(bytes: 0, itemCount: 1))
    #expect(SyncStorageModel.canClear(bytes: 1, itemCount: 0))
    let model = SyncStorageModel()
    for domain in SyncDomainID.allCases {
        model.publish(domain, bytes: 0, itemCount: 1, generation: model.nextGeneration())
        let snapshot = model.snapshot(domain)
        #expect(SyncStorageModel.canClear(bytes: snapshot.bytes, itemCount: snapshot.itemCount))
        #expect(SyncStorageModel.canClearAll(isClearing: false))
        #expect(!SyncStorageModel.canClearAll(isClearing: true))
    }
}

@MainActor
@Test func disablingAlbumArtImmediatelyStopsManualActivityAndHidesTheHeader() async {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource },
        syncConnectivity: SyncTestConnectivity(.online))
    let artwork = session.artworkSyncEngine
    session.syncActivity.syncNow()
    session.songsSyncEngine.cancelForClear()
    session.syncActivity.register(artwork)
    #expect(session.syncActivity.indicatorVisible)
    session.stopArtworkSync()
    #expect(!session.syncActivity.indicatorVisible)
    #expect(session.syncActivity.indicatorHidesImmediately)
    #expect(artwork.activity == .idle(lastCompleted: nil) || artwork.activity == .disabled)
    try? await Task.sleep(for: .milliseconds(550))
    #expect(!session.syncActivity.indicatorVisible)
}

@MainActor
@Test func instrumentPruningAwaitsActualInventoryBeforeDeciding() async {
    let defaults = UserDefaults.standard
    let key = "fst.settings.showLead"
    let old = defaults.object(forKey: key)
    defer {
        if let old { defaults.set(old, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
    defaults.set(false, forKey: key)
    let gate = InstrumentProbeGate()
    let center = SyncActivityCenter(connectivity: SyncTestConnectivity(.online),
        instrumentProbe: { await gate.wait() })
    #expect(!center.hasSyncedHiddenInstruments)
    let decision = Task { @MainActor in await center.instrumentPruningRequiresConfirmation() }
    for _ in 0..<20 {
        if await gate.started { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(await gate.started)
    #expect(!center.hasSyncedHiddenInstruments)
    await gate.release([.lead])
    #expect(await decision.value)
    #expect(center.hasSyncedHiddenInstruments)
    await gate.release([])
    #expect(await center.instrumentPruningRequiresConfirmation() == false)
    #expect(!center.hasSyncedHiddenInstruments)
}

@MainActor
@Test func offlineBootExposesOfflineCloudModeAndTransitionsOnline() {
    let connectivity = SyncTestConnectivity(.offline)
    let center = SyncActivityCenter(connectivity: connectivity)
    #expect(center.indicatorMode == .offline)
    #expect(center.headerAccessibilityLabel == "Offline")
    #expect(!center.indicatorVisible)

    connectivity.state = .online
    center.refreshConnectivity()
    #expect(center.indicatorMode == .hidden)
    #expect(!center.indicatorVisible)

    let engine = SyncTestEngine(.songs)
    center.register(engine)
    engine.activity = .syncing(nil)
    center.register(engine)
    center.syncNow()
    #expect(center.indicatorMode == .syncing)
    #expect(center.headerAccessibilityLabel == "Syncing offline data")
    #expect(center.indicatorVisible)

    engine.activity = .idle(lastCompleted: Date())
    connectivity.state = .offline
    center.refreshConnectivity()
    #expect(center.indicatorMode == .offline)
    #expect(center.headerAccessibilityLabel == "Offline")
}
}
}

@MainActor @Observable private final class SyncTestConnectivity: SyncConnectivitySource {
    var state: SyncConnectivityState
    init(_ state: SyncConnectivityState) { self.state = state }
}

@MainActor @Observable private final class SyncTestEngine: SyncDomainEngine {
    let domain: SyncDomainID
    var activity: SyncDomainActivity = .idle(lastCompleted: nil)
    var lastCompleted: Date?
    var isColdOrBulk = false
    var syncCalls = 0
    var cancelCalls = 0
    var clearCalls = 0
    var clearResult = SyncClearResult.cleared
    var onClear: (@MainActor () async -> SyncClearResult)?
    init(_ domain: SyncDomainID) { self.domain = domain }
    func syncNow() { syncCalls += 1; activity = .syncing(nil) }
    func cancelForClear() { cancelCalls += 1; activity = .idle(lastCompleted: nil) }
    func clear() async -> SyncClearResult {
        clearCalls += 1
        if let onClear { return await onClear() }
        return clearResult
    }
}

private actor InstrumentProbeGate {
    private var continuation: CheckedContinuation<Set<Instrument>, Never>?
    private var result: Set<Instrument>?
    private(set) var started = false

    func wait() async -> Set<Instrument> {
        if let result { return result }
        started = true
        return await withCheckedContinuation { continuation = $0 }
    }

    func release(_ instruments: Set<Instrument>) {
        result = instruments
        continuation?.resume(returning: instruments)
        continuation = nil
    }
}

