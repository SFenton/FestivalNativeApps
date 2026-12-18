import Foundation
import Observation
import Testing
import FestivalCore
@testable import FestivalUI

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
@Test func offlineStorageHydratesStructuredDomainsSynchronouslyAtSessionStartup() throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-ws5-startup-\(UUID())")
    defer { try? FileManager.default.removeItem(at: parent) }
    let sync = parent.appendingPathComponent("Sync")
    let songs = sync.appendingPathComponent("Songs").appendingPathComponent("v1")
    let scores = sync.appendingPathComponent("Offline").appendingPathComponent(SyncDomainID.selectedProfileScores.rawValue)
    let nested = sync.appendingPathComponent("Offline").appendingPathComponent(SyncDomainID.selectedProfileRivals.rawValue)
        .appendingPathComponent("nested")
    try FileManager.default.createDirectory(at: songs, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: scores, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try Data([1, 2, 3]).write(to: scores.appendingPathComponent("data.json"))
    try Data([1, 2]).write(to: scores.appendingPathComponent("extra.json"))
    try Data([1, 2, 3, 4]).write(to: nested.appendingPathComponent("data.json"))
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource },
        songsStore: SongsSyncStore(rootDirectory: songs))
    #expect(session.syncStorage.snapshot(.selectedProfileScores).bytes == 5)
    #expect(session.syncStorage.snapshot(.selectedProfileScores).itemCount == 2)
    #expect(session.syncStorage.snapshot(.selectedProfileRivals).bytes == 4)
    #expect(session.syncStorage.snapshot(.selectedProfileRivals).itemCount == 1)
    #expect(session.syncStorage.snapshot(.topSongLeaderboards).bytes == 0)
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
@Test func offlineInstrumentInventoryIsConservativeWhenUnreadableOrMissing() throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-ws5-inventory-\(UUID())")
    defer { try? FileManager.default.removeItem(at: parent) }
    let root = parent.appendingPathComponent("Offline")
    let domain = root.appendingPathComponent(SyncDomainID.topSongLeaderboards.rawValue)
    let store = OfflineSyncStore(root: root)
    #expect(store.syncedInstruments().isEmpty)
    try FileManager.default.createDirectory(at: domain, withIntermediateDirectories: true)
    #expect(store.syncedInstruments().isEmpty)
    try Data([1, 2, 3]).write(to: domain.appendingPathComponent("unrecognized.json"))
    #expect(store.syncedInstruments() == Set(Instrument.allCases))
    let unreadable = OfflineSyncStore(root: root, fileManager: FailingInstrumentInventoryFileManager())
    #expect(unreadable.syncedInstruments() == Set(Instrument.allCases))
    let inaccessible = OfflineSyncStore(root: root, fileManager: FailingInstrumentInventoryFileManager(
        error: POSIXError(.EACCES), reportsExisting: false))
    #expect(inaccessible.syncedInstruments() == Set(Instrument.allCases))
    let missing = OfflineSyncStore(root: root, fileManager: FailingInstrumentInventoryFileManager(
        error: CocoaError(.fileReadNoSuchFile), reportsExisting: false))
    #expect(missing.syncedInstruments().isEmpty)
    let posixMissing = OfflineSyncStore(root: root, fileManager: FailingInstrumentInventoryFileManager(
        error: POSIXError(.ENOENT), reportsExisting: false))
    #expect(posixMissing.syncedInstruments().isEmpty)
}

private final class FailingInstrumentInventoryFileManager: FileManager, @unchecked Sendable {
    private let error: any Error
    private let reportsExisting: Bool
    init(error: any Error = CocoaError(.fileReadUnknown), reportsExisting: Bool = true) {
        self.error = error
        self.reportsExisting = reportsExisting
        super.init()
    }
    override func fileExists(atPath path: String) -> Bool { reportsExisting }
    override func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?,
                                      options mask: FileManager.DirectoryEnumerationOptions = []) throws -> [URL] {
        throw error
    }
}

@MainActor
@Test func inaccessibleInstrumentDirectoryNeverBypassesPruningConfirmation() throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-ws5-permission-\(UUID())")
    let root = parent.appendingPathComponent("Offline")
    let domain = root.appendingPathComponent(SyncDomainID.topSongLeaderboards.rawValue)
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: domain.path)
        try? FileManager.default.removeItem(at: parent)
    }
    try FileManager.default.createDirectory(at: domain, withIntermediateDirectories: true)
    try Data([1]).write(to: domain.appendingPathComponent("lead.json"))
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: domain.path)
    if (try? FileManager.default.contentsOfDirectory(at: domain, includingPropertiesForKeys: nil)) == nil {
        #expect(OfflineSyncStore(root: root).syncedInstruments() == Set(Instrument.allCases))
    }
    let deterministic = OfflineSyncStore(root: root, fileManager: FailingInstrumentInventoryFileManager(
        error: POSIXError(.EACCES), reportsExisting: false))
    #expect(deterministic.syncedInstruments() == Set(Instrument.allCases))
}

@MainActor
@Test(.serialized) func instrumentChangesDebounceBeforeClearingAndTriggerOnlineDomainSync() async throws {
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
@Test func clearOfflineDomainAndClearAllPreserveDiskStorageWhenEngineReportsBusyOrFailed() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("fst-clear-retain-\(UUID())")
    let syncRoot = base.appendingPathComponent("Sync", isDirectory: true)
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)
    let offlineRoot = syncRoot.appendingPathComponent("Offline", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: base) }

    let scoresDir = offlineRoot.appendingPathComponent(SyncDomainID.selectedProfileScores.rawValue, isDirectory: true)
    let rivalsDir = offlineRoot.appendingPathComponent(SyncDomainID.selectedProfileRivals.rawValue, isDirectory: true)
    try FileManager.default.createDirectory(at: scoresDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: rivalsDir, withIntermediateDirectories: true)
    let scoresFile = scoresDir.appendingPathComponent("scores.bin")
    let rivalsFile = rivalsDir.appendingPathComponent("rivals.bin")
    try Data([1, 2, 3]).write(to: scoresFile)
    try Data([4, 5, 6]).write(to: rivalsFile)

    let session = FestivalSession(
        factory: { throw FestivalAPIError.invalidResource },
        songsStore: SongsSyncStore(rootDirectory: songsRoot),
        syncConnectivity: SyncTestConnectivity(.offline)
    )
    let busyEngine = SyncTestEngine(.selectedProfileScores)
    busyEngine.clearResult = .busy
    let okEngine = SyncTestEngine(.selectedProfileRivals)
    okEngine.clearResult = .cleared
    session.syncActivity.register(busyEngine)
    session.syncActivity.register(okEngine)

    let singleCleared = await session.clearOfflineDomain(.selectedProfileScores)
    #expect(!singleCleared)
    #expect(FileManager.default.fileExists(atPath: scoresFile.path))
    #expect(session.syncStorage.snapshot(.selectedProfileScores).bytes == 3)

    busyEngine.clearResult = .failed("locked")
    let allCleared = await session.clearAllSyncedData()
    #expect(!allCleared)
    #expect(FileManager.default.fileExists(atPath: scoresFile.path))
    #expect(session.syncStorage.snapshot(.selectedProfileScores).bytes == 3)
    #expect(!FileManager.default.fileExists(atPath: rivalsFile.path))
    #expect(session.syncStorage.snapshot(.selectedProfileRivals).bytes == 0)
}

@MainActor
@Test(.serialized) func instrumentClearErrorIsPublishedAndRetriedUntilSuccess() async throws {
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
@Test(.serialized) func relaunchReconcilesUnprunedExcludedInstrumentsFromDisk() async throws {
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
}

@MainActor
@Test func offlineStoreDeletesTrashAndReportsCleanupFailure() throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-ws5-trash-\(UUID())")
    defer { try? FileManager.default.removeItem(at: parent) }
    let root = parent.appendingPathComponent("Offline")
    let domain = root.appendingPathComponent(SyncDomainID.selectedProfileScores.rawValue)
    try FileManager.default.createDirectory(at: domain, withIntermediateDirectories: true)
    try Data([1, 2, 3]).write(to: domain.appendingPathComponent("data.json"))
    let failing = OfflineSyncStore(root: root, removeTrash: { _ in throw CocoaError(.fileWriteUnknown) })
    #expect(!failing.clear(.selectedProfileScores))
    #expect(!FileManager.default.fileExists(atPath: domain.path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path).contains { $0.hasPrefix("Sync.trash-selected-scores-") })
    let store = OfflineSyncStore(root: root)
    #expect(store.clear(.selectedProfileScores))
    #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path).allSatisfy { !$0.hasPrefix("Sync.trash-") })
    try FileManager.default.createDirectory(at: domain, withIntermediateDirectories: true)
    #expect(store.clear(.selectedProfileScores))
    #expect(!FileManager.default.fileExists(atPath: domain.path))
}

@MainActor
@Test func offlineStoreSweepsOwnedTrashWithRecreatedDataAndFullClear() throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-ws5-recreated-\(UUID())")
    defer { try? FileManager.default.removeItem(at: parent) }
    let root = parent.appendingPathComponent("Offline")
    let domain = root.appendingPathComponent(SyncDomainID.selectedProfileScores.rawValue)
    try FileManager.default.createDirectory(at: domain, withIntermediateDirectories: true)
    let sibling = parent.appendingPathComponent("Sync.trash-selected-scores-old")
    try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
    try Data([1]).write(to: sibling.appendingPathComponent("old.json"))
    let store = OfflineSyncStore(root: root)
    #expect(store.clear(.selectedProfileScores))
    #expect(!FileManager.default.fileExists(atPath: sibling.path))
    #expect(!FileManager.default.fileExists(atPath: domain.path))
    try FileManager.default.createDirectory(at: domain, withIntermediateDirectories: true)
    let failingTrash = parent.appendingPathComponent("Sync.trash-selected-scores-failing")
    try FileManager.default.createDirectory(at: failingTrash, withIntermediateDirectories: true)
    let failing = OfflineSyncStore(root: root, removeTrash: { _ in throw CocoaError(.fileWriteUnknown) })
    #expect(!failing.clear(.selectedProfileScores))
    #expect(FileManager.default.fileExists(atPath: domain.path))
    #expect(store.clear(.selectedProfileScores))
    let staleDomain = parent.appendingPathComponent("Sync.trash-song-leaderboards-old")
    let staleRoot = parent.appendingPathComponent("Sync.trash-Offline-old")
    let unrelated = parent.appendingPathComponent("Sync.trash-Artwork-old")
    for trash in [staleDomain, staleRoot, unrelated] {
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    }
    try FileManager.default.createDirectory(at: domain, withIntermediateDirectories: true)
    #expect(store.clear())
    #expect(!FileManager.default.fileExists(atPath: root.path))
    #expect(!FileManager.default.fileExists(atPath: staleDomain.path))
    #expect(!FileManager.default.fileExists(atPath: staleRoot.path))
    #expect(FileManager.default.fileExists(atPath: unrelated.path))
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
    await #expect(throws: URLError.self) {
        _ = try await session.catalog(preferCommitted: true, forceLive: true)
    }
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
@Test func reenablingStructuredDomainDuringAsyncClearDefersResyncUntilClearCompletes() async {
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
    var resumeClear: CheckedContinuation<SyncClearResult, Never>?
    var clearStarted: CheckedContinuation<Void, Never>?
    engine.onClear = {
        await withCheckedContinuation { continuation in
            resumeClear = continuation
            didStartClear = true
            clearStarted?.resume()
            clearStarted = nil
        }
    }
    session.syncActivity.register(engine)
    let clearTask = Task { @MainActor in
        await session.clearOfflineDomain(.selectedProfileScores)
    }
    if !didStartClear {
        await withCheckedContinuation { continuation in
            clearStarted = continuation
        }
    }
    UserDefaults.standard.set(true, forKey: key)
    session.syncActivity.settingsChanged()
    #expect(engine.syncCalls == 0)
    resumeClear?.resume(returning: .cleared)
    #expect(await clearTask.value)
    #expect(engine.syncCalls == 1)
}

@MainActor
@Test func overlappingDisableJoinsInFlightClearWithoutExtraCancelOrFalseFailure() async {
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
    var resumeClear: CheckedContinuation<SyncClearResult, Never>?
    var clearStarted: CheckedContinuation<Void, Never>?
    engine.onClear = {
        await withCheckedContinuation { continuation in
            resumeClear = continuation
            didStartClear = true
            clearStarted?.resume()
            clearStarted = nil
        }
    }
    session.syncActivity.register(engine)
    let firstClear = Task { @MainActor in
        await session.clearOfflineDomain(.selectedProfileScores)
    }
    if !didStartClear {
        await withCheckedContinuation { continuation in
            clearStarted = continuation
        }
    }
    UserDefaults.standard.set(false, forKey: key)
    session.syncActivity.settingsChanged()
    let secondClear = Task { @MainActor in
        await session.clearOfflineDomain(.selectedProfileScores)
    }
    await Task.yield()
    #expect(engine.cancelCalls == 1)
    #expect(engine.clearCalls == 1)
    resumeClear?.resume(returning: .cleared)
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
@Test func instrumentPruningAcquiresExclusiveLeaseBeforeListingDirectory() throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-lease-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: parent) }
    let root = parent.appendingPathComponent("Offline")
    let store = OfflineSyncStore(root: root)
    let heldLease = try #require(SyncRootLease.open(directory: parent))
    #expect(heldLease.tryExclusive())
    defer { withExtendedLifetime(heldLease) {} }

    // Even when the domain subdirectory does not exist yet, an active exclusive lease must fail
    // the prune rather than returning early after an unleased directory listing.
    #expect(throws: CocoaError.self) {
        try store.clear(excludedInstruments: [.lead])
    }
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
@Test func offlineInstrumentPruningRemovesOnlyExcludedFilesAndUpdatesBytes() throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-ws5-instruments-\(UUID())")
    defer { try? FileManager.default.removeItem(at: parent) }
    let root = parent.appendingPathComponent("Offline")
    let domain = root.appendingPathComponent(SyncDomainID.topSongLeaderboards.rawValue)
    try FileManager.default.createDirectory(at: domain, withIntermediateDirectories: true)
    for instrument in [Instrument.lead, .bass] {
        try Data([1, 2, 3]).write(to: domain.appendingPathComponent("\(instrument.rawValue).json"))
    }
    let store = OfflineSyncStore(root: root)
    #expect(store.storage(.topSongLeaderboards).bytes == 6)
    try store.clear(excludedInstruments: [.lead])
    #expect(store.syncedInstruments() == [.bass])
    #expect(store.storage(.topSongLeaderboards).bytes == 3)
    #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path).allSatisfy { !$0.hasPrefix("Sync.trash-") })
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
@Test func failedClearAllRetainsOnlyFailedDomainStorageAndEnablesRetry() async throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-ws5-clear-\(UUID())")
    defer { try? FileManager.default.removeItem(at: parent) }
    let sync = parent.appendingPathComponent("Sync")
    let songs = sync.appendingPathComponent("Songs/v1")
    let offline = sync.appendingPathComponent("Offline")
    let scores = offline.appendingPathComponent(SyncDomainID.selectedProfileScores.rawValue)
    let rivals = offline.appendingPathComponent(SyncDomainID.selectedProfileRivals.rawValue)
    try FileManager.default.createDirectory(at: songs, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: scores, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: rivals, withIntermediateDirectories: true)
    try Data([1, 2]).write(to: scores.appendingPathComponent("scores.json"))
    try Data([3]).write(to: rivals.appendingPathComponent("rivals.json"))
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource },
        songsStore: SongsSyncStore(rootDirectory: songs), syncConnectivity: SyncTestConnectivity(.offline))
    let failed = SyncTestEngine(.selectedProfileScores)
    failed.clearResult = .failed("cleanup failed")
    let successful = SyncTestEngine(.selectedProfileRivals)
    session.syncActivity.register(failed)
    session.syncActivity.register(successful)
    #expect(session.syncStorage.snapshot(.selectedProfileScores).bytes == 2)
    #expect(session.syncStorage.snapshot(.selectedProfileRivals).bytes == 1)
    #expect(await session.clearAllSyncedData() == false)
    #expect(failed.clearCalls == 1)
    #expect(successful.clearCalls == 1)
    let retained = session.syncStorage.snapshot(.selectedProfileScores)
    #expect(retained.bytes == 2)
    #expect(retained.itemCount == 1)
    #expect(SyncStorageModel.canClear(bytes: retained.bytes, itemCount: retained.itemCount))
    #expect(session.syncStorage.snapshot(.selectedProfileRivals).bytes == 0)
    #expect(session.syncStorage.snapshot(.selectedProfileRivals).itemCount == nil)
    #expect(SyncStorageModel.canClearAll(isClearing: session.isClearingSyncedData))
    failed.clearResult = .cleared
    #expect(await session.clearOfflineDomain(.selectedProfileScores))
    #expect(failed.clearCalls == 2)
    #expect(session.syncStorage.snapshot(.selectedProfileScores).bytes == 0)
}

@MainActor
@Test func failedClearAllRetainsActualArtworkSongsAndOfflineDiskTotals() async throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent("fst-ws5-roots-\(UUID())")
    let sync = parent.appendingPathComponent("Sync")
    let songs = sync.appendingPathComponent("Songs/v1")
    let art = sync.appendingPathComponent("Artwork/v2")
    let offline = sync.appendingPathComponent("Offline/selected-scores")
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sync.path)
        try? FileManager.default.removeItem(at: parent)
    }
    try FileManager.default.createDirectory(at: songs, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: offline, withIntermediateDirectories: true)
    let disk = ArtworkDiskStore(rootDirectory: art)
    let data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="))
    try await disk.store(data, for: URL(string: "https://example.com/art.png")!, raw: "art.png",
        etag: nil, lastModified: nil, contentType: "image/png")
    let artwork = ArtworkCache(diskStore: disk)
    try Data([1, 2, 3]).write(to: songs.appendingPathComponent("snapshot.json"))
    try Data().write(to: offline.appendingPathComponent("zero.json"))
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource }, artwork: artwork,
        songsStore: SongsSyncStore(rootDirectory: songs), syncConnectivity: SyncTestConnectivity(.offline))
    await session.refreshSongsStorage()
    await session.syncStorage.refresh(artwork: artwork)
    #expect(session.syncStorage.bytes == Int64(data.count))
    #expect(session.syncStorage.count == 1)
    #expect(session.syncStorage.snapshot(.selectedProfileScores).itemCount == 1)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: sync.path)
    #expect(await session.clearAllSyncedData() == false)
    #expect(session.syncStorage.bytes == Int64(data.count))
    #expect(session.syncStorage.count == 1)
    #expect(await disk.storageSnapshot().count == 1)
    #expect(session.syncStorage.snapshot(.songs).bytes == 3)
    #expect(session.syncStorage.snapshot(.selectedProfileScores).bytes == 0)
    #expect(session.syncStorage.snapshot(.selectedProfileScores).itemCount == 1)
    #expect(SyncStorageModel.canClear(bytes: session.syncStorage.snapshot(.selectedProfileScores).bytes,
        itemCount: session.syncStorage.snapshot(.selectedProfileScores).itemCount))
    #expect(FileManager.default.fileExists(atPath: offline.appendingPathComponent("zero.json").path))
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
@Test(.serialized) func instrumentPruningAwaitsActualInventoryBeforeDeciding() async {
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

@MainActor
@Test(.serialized) func relaunchReconcilesDisabledStructuredDomainDataAndTrash() throws {
    let scoresKey = SyncDomainSettings.selectedProfileScores.rawValue
    let rivalsKey = SyncDomainSettings.selectedProfileRivals.rawValue
    let previousScores = UserDefaults.standard.object(forKey: scoresKey)
    let previousRivals = UserDefaults.standard.object(forKey: rivalsKey)
    UserDefaults.standard.set(false, forKey: scoresKey)
    UserDefaults.standard.set(true, forKey: rivalsKey)
    defer {
        if let previousScores { UserDefaults.standard.set(previousScores, forKey: scoresKey) }
        else { UserDefaults.standard.removeObject(forKey: scoresKey) }
        if let previousRivals { UserDefaults.standard.set(previousRivals, forKey: rivalsKey) }
        else { UserDefaults.standard.removeObject(forKey: rivalsKey) }
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let songs = root.appendingPathComponent("Sync/Songs/v1", isDirectory: true)
    let syncRoot = root.appendingPathComponent("Sync", isDirectory: true)
    let scores = syncRoot.appendingPathComponent("Offline/\(SyncDomainID.selectedProfileScores.rawValue)", isDirectory: true)
    let rivals = syncRoot.appendingPathComponent("Offline/\(SyncDomainID.selectedProfileRivals.rawValue)", isDirectory: true)
    let orphanTrash = syncRoot.appendingPathComponent("Sync.trash-\(SyncDomainID.selectedProfileScores.rawValue)-orphan")
    try FileManager.default.createDirectory(at: songs, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: scores, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: rivals, withIntermediateDirectories: true)
    try Data([1, 2, 3]).write(to: scores.appendingPathComponent("scores.bin"))
    try Data([4, 5]).write(to: rivals.appendingPathComponent("rivals.bin"))
    try Data([6, 7]).write(to: orphanTrash)

    let session = FestivalSession(
        factory: { throw FestivalAPIError.invalidResource },
        songsStore: SongsSyncStore(rootDirectory: songs),
        syncConnectivity: SyncTestConnectivity(.offline)
    )
    #expect(!FileManager.default.fileExists(atPath: scores.path))
    #expect(!FileManager.default.fileExists(atPath: orphanTrash.path))
    #expect(FileManager.default.fileExists(atPath: rivals.appendingPathComponent("rivals.bin").path))
    #expect(session.syncStorage.snapshot(.selectedProfileScores).bytes == 0)
    #expect(session.syncStorage.snapshot(.selectedProfileScores).itemCount == nil)
    #expect(session.syncStorage.snapshot(.selectedProfileRivals).bytes == 2)
}

@MainActor
@Test(.serialized) func failedClearForDisabledStructuredDomainRetriesOnForegroundAndReconnect() async throws {
    let scoresKey = SyncDomainSettings.selectedProfileScores.rawValue
    let rivalsKey = SyncDomainSettings.selectedProfileRivals.rawValue
    let previousScores = UserDefaults.standard.object(forKey: scoresKey)
    let previousRivals = UserDefaults.standard.object(forKey: rivalsKey)
    UserDefaults.standard.set(true, forKey: scoresKey)
    UserDefaults.standard.set(true, forKey: rivalsKey)
    defer {
        if let previousScores { UserDefaults.standard.set(previousScores, forKey: scoresKey) }
        else { UserDefaults.standard.removeObject(forKey: scoresKey) }
        if let previousRivals { UserDefaults.standard.set(previousRivals, forKey: rivalsKey) }
        else { UserDefaults.standard.removeObject(forKey: rivalsKey) }
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let songs = root.appendingPathComponent("Sync/Songs/v1", isDirectory: true)
    let scores = root.appendingPathComponent("Sync/Offline/\(SyncDomainID.selectedProfileScores.rawValue)", isDirectory: true)
    let rivals = root.appendingPathComponent("Sync/Offline/\(SyncDomainID.selectedProfileRivals.rawValue)", isDirectory: true)
    try FileManager.default.createDirectory(at: songs, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: scores, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: rivals, withIntermediateDirectories: true)
    let scoresFile = scores.appendingPathComponent("scores.bin")
    let rivalsFile = rivals.appendingPathComponent("rivals.bin")
    try Data([1, 2, 3, 4]).write(to: scoresFile)
    try Data([5, 6]).write(to: rivalsFile)

    let connectivity = SyncTestConnectivity(.offline)
    let session = FestivalSession(
        factory: { throw FestivalAPIError.invalidResource },
        songsStore: SongsSyncStore(rootDirectory: songs),
        syncConnectivity: connectivity
    )
    let scoresEngine = SyncTestEngine(.selectedProfileScores)
    scoresEngine.clearResult = .failed("transient failure")
    let rivalsEngine = SyncTestEngine(.selectedProfileRivals)
    rivalsEngine.clearResult = .failed("transient failure")
    session.syncActivity.register(scoresEngine)
    session.syncActivity.register(rivalsEngine)

    UserDefaults.standard.set(false, forKey: scoresKey)
    #expect(await session.clearOfflineDomain(.selectedProfileScores) == false)
    #expect(FileManager.default.fileExists(atPath: scoresFile.path))

    scoresEngine.clearResult = .cleared
    session.syncActivity.sceneBackgrounded(false)
    for _ in 0..<40 {
        if !FileManager.default.fileExists(atPath: scoresFile.path) { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(!FileManager.default.fileExists(atPath: scoresFile.path))
    #expect(session.syncStorage.snapshot(.selectedProfileScores).bytes == 0)

    UserDefaults.standard.set(false, forKey: rivalsKey)
    #expect(await session.clearOfflineDomain(.selectedProfileRivals) == false)
    #expect(FileManager.default.fileExists(atPath: rivalsFile.path))

    rivalsEngine.clearResult = .cleared
    connectivity.state = .online
    for _ in 0..<40 {
        if !FileManager.default.fileExists(atPath: rivalsFile.path) { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(!FileManager.default.fileExists(atPath: rivalsFile.path))
    #expect(session.syncStorage.snapshot(.selectedProfileRivals).bytes == 0)
}

@MainActor
@Test(.serialized) func relaunchSweepsOrphanedInstrumentPruneTrashAndRetriesUntilDeletionSucceeds() async throws {
    let defaults = UserDefaults.standard
    let topKey = SyncDomainSettings.topSongLeaderboards.rawValue
    let onlyKey = SyncDomainSettings.selectedInstrumentsOnly.rawValue
    let leadKey = "fst.settings.showLead"
    let bassKey = "fst.settings.showBass"
    let oldTop = defaults.object(forKey: topKey)
    let oldOnly = defaults.object(forKey: onlyKey)
    let oldLead = defaults.object(forKey: leadKey)
    let oldBass = defaults.object(forKey: bassKey)
    defer {
        if let oldTop { defaults.set(oldTop, forKey: topKey) } else { defaults.removeObject(forKey: topKey) }
        if let oldOnly { defaults.set(oldOnly, forKey: onlyKey) } else { defaults.removeObject(forKey: onlyKey) }
        if let oldLead { defaults.set(oldLead, forKey: leadKey) } else { defaults.removeObject(forKey: leadKey) }
        if let oldBass { defaults.set(oldBass, forKey: bassKey) } else { defaults.removeObject(forKey: bassKey) }
    }
    defaults.set(true, forKey: topKey)
    defaults.set(true, forKey: onlyKey)
    defaults.set(false, forKey: leadKey)
    defaults.set(true, forKey: bassKey)

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let syncRoot = root.appendingPathComponent("Sync", isDirectory: true)
    let offlineRoot = syncRoot.appendingPathComponent("Offline", isDirectory: true)
    let topSongs = offlineRoot.appendingPathComponent(SyncDomainID.topSongLeaderboards.rawValue, isDirectory: true)
    try FileManager.default.createDirectory(at: topSongs, withIntermediateDirectories: true)
    let leadFile = topSongs.appendingPathComponent("\(Instrument.lead.rawValue).bin")
    let bassFile = topSongs.appendingPathComponent("\(Instrument.bass.rawValue).bin")
    try Data([1, 2]).write(to: leadFile)
    try Data([3, 4]).write(to: bassFile)

    var failTrashRemoval = true
    let store = OfflineSyncStore(root: offlineRoot) { url in
        if failTrashRemoval { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.removeItem(at: url)
    }

    // First prune renames lead into Sync.trash-top-song-leaderboards-* and fails removal.
    var firstPruneFailed = false
    do { try store.clear(excludedInstruments: [.lead]) } catch { firstPruneFailed = true }
    #expect(firstPruneFailed)
    #expect(store.syncedInstruments() == [.bass])
    let trashPrefix = "Sync.trash-\(SyncDomainID.topSongLeaderboards.rawValue)-"
    let orphanedBefore = try FileManager.default.contentsOfDirectory(at: syncRoot, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix(trashPrefix) }
    #expect(orphanedBefore.count == 1)

    // Relaunch with no excluded instrument left in the domain directory still retries orphaned trash cleanup.
    let center = SyncActivityCenter(
        connectivity: SyncTestConnectivity(.offline),
        instrumentProbe: { store.syncedInstruments() },
        instrumentClear: { try store.clear(excludedInstruments: $0) },
        instrumentTrashSweep: { try store.clear(orphanedTrashFor: .topSongLeaderboards) },
        instrumentDebounce: .milliseconds(10)
    )
    for _ in 0..<40 {
        if center.instrumentClearError != nil { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(center.instrumentClearError != nil)

    failTrashRemoval = false
    center.sceneBackgrounded(false)
    for _ in 0..<40 {
        if center.instrumentClearError == nil { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(center.instrumentClearError == nil)
    let orphanedAfter = try FileManager.default.contentsOfDirectory(at: syncRoot, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix(trashPrefix) }
    #expect(orphanedAfter.isEmpty)
    #expect(FileManager.default.fileExists(atPath: bassFile.path))
}

