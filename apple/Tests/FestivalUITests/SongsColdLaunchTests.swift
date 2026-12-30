import CryptoKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

/// A service that never answers: whatever a cold launch shows came from disk.
private actor SilentTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        try await Task.sleep(for: .seconds(3_600))
        throw URLError(.timedOut)
    }
}

private struct ColdLaunchFixture {
    let directory: URL
    var songsRoot: URL { directory.appendingPathComponent("Sync/Songs/v1", isDirectory: true) }

    /// Writes one committed Songs snapshot, as an earlier process would have.
    init() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-cold-\(UUID().uuidString)", isDirectory: true)
        let item = SyncSongsItem(
            songId: "saved-song", sha256: String(repeating: "c", count: 64),
            songJSON: Data(#"{"artist":"Fixture","songId":"saved-song","title":"Saved"}"#.utf8)
        )
        _ = try await SongsSyncStore(rootDirectory: songsRoot).apply(
            SyncSongsDomain(
                status: .ready, position: "epoch.1", publicationId: 21, currentSeason: 9, totalCount: 1,
                manifestDigest: SongsSyncStore.manifestDigest(items: ["saved-song": item]),
                reset: true, items: [item], removed: []
            ),
            cursor: "s1.saved", etag: "\"etag-1\""
        )
    }

    /// A session in a new process over the saved snapshot.
    @MainActor func session(transport: any HTTPTransport = SilentTransport()) -> FestivalSession {
        FestivalSession(
            factory: { try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport) },
            songsStore: SongsSyncStore(rootDirectory: songsRoot)
        )
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}

/// Runs `work`, failing instead of hanging when it waits for the network.
private func withinTwoSeconds<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
    try await withThrowingTaskGroup(of: Value.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(for: .seconds(2))
            throw URLError(.timedOut)
        }
        defer { group.cancelAll() }
        return try #require(try await group.next())
    }
}

/// The page asks in the same main-actor turn that starts the disk read, so it always asks before the read is done.
@Test @MainActor func coldLaunchSongsComeFromDiskWhileTheServiceIsSilent() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let session = fixture.session()
    session.startSongsSync()
    let payload = try await withinTwoSeconds { try await session.currentCatalog() }
    #expect(payload.catalog.songs.map(\.songId) == ["saved-song"])
    #expect(payload.isStale)
    #expect(session.publicationId == nil)
}

/// Shop, Suggestions, profiles and bands read the catalogue without preferring the committed one.
@Test @MainActor func otherPagesAlsoReadTheSavedCatalogueOnColdLaunch() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let session = fixture.session()
    session.startSongsSync()
    let payload = try await withinTwoSeconds { try await session.catalog() }
    #expect(payload.catalog.songs.map(\.songId) == ["saved-song"])
}

/// A faster read must not publish its ID before the saved catalogue is in place: rows would then have no way in.
@Test @MainActor func publicationSeenDuringTheDiskReadStagesInsteadOfSkippingIt() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let session = fixture.session()
    session.startSongsSync()
    try await session.observe(publicationId: 22)
    #expect(session.publicationId == nil)
    #expect(session.pendingPublicationId == 22)
    let payload = try await withinTwoSeconds { try await session.currentCatalog() }
    #expect(payload.catalog.songs.map(\.songId) == ["saved-song"])
    session.publicationStageTask?.cancel()
}

/// The first process ever has nothing saved: it still waits for the service.
@Test @MainActor func coldLaunchWithoutASnapshotWaitsForTheService() async throws {
    let session = FestivalSession(factory: {
        try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!, transport: SilentTransport())
    })
    session.startSongsSync()
    await #expect(throws: (any Error).self) {
        try await withinTwoSeconds { try await session.currentCatalog() }
    }
    #expect(session.committedCatalogPayload == nil)
}

/// Once the read is done the first screen takes the songs in the same turn, with no `await`.
@Test @MainActor func savedSongsInstallWithoutWaitingOnceRead() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let session = fixture.session()
    #expect(session.installSavedSongsIfRead() == nil, "nothing has been read yet")
    _ = await session.songsStore.snapshot()
    let payload = try #require(session.installSavedSongsIfRead())
    #expect(payload.catalog.songs.map(\.songId) == ["saved-song"])
    #expect(payload.isStale && session.publicationId == nil)
    #expect(session.committedCatalogPayload == payload)
    #expect(session.installSavedSongsIfRead() == nil, "an installed catalogue is not replaced")
}

/// Cleared songs must not come back.
@Test func clearedSnapshotIsNoLongerOffered() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let store = SongsSyncStore(rootDirectory: fixture.songsRoot)
    _ = await store.snapshot()
    #expect(store.catalogAlreadyRead != nil)
    #expect(await store.clear())
    #expect(store.catalogAlreadyRead == nil)
}

/// Songs are decoded in parts on several cores: every part must land in order.
@Test func savedSongsKeepTheirOrderAcrossDecodedParts() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fst-parts-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let root = directory.appendingPathComponent("Sync/Songs/v1", isDirectory: true)
    let items = (0..<200).map { index in
        SyncSongsItem(
            songId: "song-\(index)", sha256: String(repeating: "c", count: 64),
            songJSON: Data(#"{"artist":"Fixture","songId":"song-\#(index)","title":"Song \#(index)"}"#.utf8)
        )
    }
    let byId = Dictionary(uniqueKeysWithValues: items.map { ($0.songId, $0) })
    _ = try await SongsSyncStore(rootDirectory: root).apply(
        SyncSongsDomain(
            status: .ready, position: "epoch.1", publicationId: 21, currentSeason: 9, totalCount: items.count,
            manifestDigest: SongsSyncStore.manifestDigest(items: byId), reset: true, items: items, removed: []
        ),
        cursor: "s1.saved", etag: "\"etag-1\""
    )
    let payload = try #require(try await SongsSyncStore(rootDirectory: root).loadFromDisk())
    #expect(payload.catalog.songs.map(\.songId) == items.map(\.songId))
}

/// The launch backdrop seed: the last shown cover first, one path per cover, no missing files, no more than asked for.
@Test func launchCoversStartWithTheLastShownAndSkipMissingFiles() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fst-seed-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let root = directory.appendingPathComponent("Sync/Artwork/v2", isDirectory: true)
    let store = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
    let png = try #require(Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="
    ))
    // Trailing bytes make each cover a different file; the fifth repeats the first one's path.
    for (index, raw) in ["a", "b", "c", "d", "a"].enumerated() {
        try await store.store(
            png + Data([UInt8(index)]), for: URL(string: "http://127.0.0.1:8765/\(index).png")!, raw: raw,
            etag: nil, lastModified: nil, contentType: "image/png"
        )
    }
    await store.markShown(raw: "c")
    let sha = SHA256.hash(data: png + Data([1])).map { String(format: "%02x", $0) }.joined()
    try FileManager.default.removeItem(at: root.appendingPathComponent("objects/\(sha).img"))

    let all = await store.seededPaths()
    #expect(all.first == "c")
    #expect(all.sorted() == ["a", "c", "d"])
    #expect(await store.seededPaths(maximumCount: 2).count == 2)
    #expect(await store.seededPaths(maximumCount: 0).isEmpty)
}

// MARK: - Selected-profile scores (`load-transition` R21)

private let savedPlayerId = "0123456789abcdef0123456789abcdef"

private func savedPlayer() throws -> SelectedPlayerIdentity {
    try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: savedPlayerId, displayName: "Fixture Player"))
}

/// An offline store holding one saved score of the selected player, as an earlier process would have left it.
private func savedScoresStore(publication: Int) async throws -> OfflineSQLiteStore {
    let json = Data("""
    {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.scores","pub":\(publication),"dirEpoch":null,"cols":{
        "songId":["saved-song"],"instrument":[0],"apiOrd":[0],"score":[77700],"accuracy":[990000],"fl":[35],
        "season":[1],"rank":[5],"totalEntries":[50],"percentile":[0.90],"endTime":[null],"lastPlayedAt":[null],
        "minLeeway":[null],"validScores":[null],"isValid":[null],"validScore":[null],"validAccuracy":[null],"validIsFc":[null],
        "validStars":[null],"validRank":[null],"validTotalEntries":[null],"validLastPlayedAt":[null]
    }}
    """.utf8)
    let sha = SHA256.hash(data: json).map { String(format: "%02x", $0) }.joined()
    let ref = OfflineShardRef(shardKey: "p.scores", sha256: sha, wireBytes: json.count, rawBytes: json.count, rows: 1)
    let shard = try OfflineShardCodec.decode(json, ref: ref, domain: "offline-subjects", dirEpoch: nil)
    let key = "p:\(savedPlayerId)"
    let store = OfflineSQLiteStore()
    _ = try await store.applySubjects(.init(
        manifests: [key: .init(status: .ready, position: "s1.\(publication)", publicationId: publication, dirEpoch: nil, shards: [ref])],
        shards: [key: ["p.scores": shard]], wantedFamilies: [key: [.scores]], selected: [key]
    ))
    return store
}

/// Refuses every request, counting them.
private actor RefusingTransport: HTTPTransport {
    private(set) var requests = 0
    func send(_ request: URLRequest) async throws -> HTTPResult {
        requests += 1
        try await Task.sleep(for: .milliseconds(50))
        throw URLError(.cannotConnectToHost)
    }
}

extension ColdLaunchFixture {
    @MainActor func session(
        player: SelectedPlayerIdentity, scores: OfflineSQLiteStore, transport: any HTTPTransport = SilentTransport()
    ) throws -> FestivalSession {
        FestivalSession(
            factory: { try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport) },
            songsStore: SongsSyncStore(rootDirectory: songsRoot), offlineStore: scores,
            syncSettingsStorage: try #require(UserDefaults(suiteName: "fst.tests.cold-scores.\(UUID().uuidString)")),
            debugSelectedPlayer: player
        )
    }
}

/// Songs opens with the player's scores, so they must come from this device too, not only the songs.
@Test @MainActor func savedScoresArriveWithSavedSongsWhileTheServiceIsSilent() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let session = try fixture.session(player: savedPlayer(), scores: await savedScoresStore(publication: 21))
    session.startSongsSync()
    session.startSavedScoresRead()
    #expect(session.isAwaitingSelectedScores)
    try await withinTwoSeconds { await session.loadSelectedScores() }
    #expect(!session.isAwaitingSelectedScores)
    #expect(session.selectedPlayerScores["saved-song"]?[.lead]?.score == 77_700)
    #expect(session.hasCurrentPlayerScores(forCatalogue: 21))
}

/// A newer publication seen first used to refuse the saved scores, leaving "Loading scores" up until it was ready.
@Test @MainActor func savedScoresStayWithSavedSongsWhileANewerPublicationIsPrepared() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let session = try fixture.session(player: savedPlayer(), scores: await savedScoresStore(publication: 21))
    session.startSongsSync()
    try await session.observe(publicationId: 22)
    #expect(session.unresolvedPublicationId == 22)
    try await withinTwoSeconds { await session.loadSelectedScores() }
    #expect(session.playerLoadState == .available)
    #expect(session.hasCurrentPlayerScores(forCatalogue: 21))
    #expect(!session.hasCurrentPlayerScores(forCatalogue: 22))
}

/// The service delivers no score pack for an unregistered player: the last live scores are the ones a launch finds.
@Test @MainActor func lastLiveScoresAreUsedWhenThereIsNoPack() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let store = OfflineSQLiteStore()
    let body = Data(#"{"accountId":"\#(savedPlayerId)","displayName":"Fixture Player","totalScores":1,"scores":[{"si":"saved-song","ins":"01","sc":123456,"acc":990,"fc":true,"st":6,"rk":1}]}"#.utf8)
    await store.saveCachedPlayerScores(accountId: "other-player", data: body, publicationId: 21)
    await store.saveCachedPlayerScores(accountId: savedPlayerId, data: body, publicationId: 21)
    #expect(try store.readStore.meta("local:scores_pub:other-player") == nil, "one player is kept")
    let session = try fixture.session(player: savedPlayer(), scores: store)
    session.startSongsSync()
    session.startSavedScoresRead()
    try await withinTwoSeconds { await session.loadSelectedScores() }
    #expect(session.selectedPlayerScores["saved-song"]?[.lead]?.score == 123_456)

    // Turning the domain off removes them.
    _ = try await store.clearDomain(.selectedProfileScores)
    #expect(try store.readStore.cachedPlayerScores(accountId: savedPlayerId) == nil)
}

/// Scores of another publication never go beside the saved songs.
@Test @MainActor func savedScoresOfAnotherPublicationAreNotShown() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let session = try fixture.session(
        player: savedPlayer(), scores: await savedScoresStore(publication: 20), transport: RefusingTransport()
    )
    session.startSongsSync()
    session.startSavedScoresRead()
    await session.loadSelectedScores()
    #expect(session.selectedPlayerScores.isEmpty)
    #expect(!session.hasCurrentPlayerScores(forCatalogue: 21))
}

/// Pages wait for this answer, so a read that fails has to end the wait; pages asking together share one read.
@Test @MainActor func scoresThatCannotBeReadEndTheWaitWithAFailure() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let transport = RefusingTransport()
    let session = try fixture.session(player: savedPlayer(), scores: OfflineSQLiteStore(), transport: transport)
    async let first: Void = session.loadSelectedScores()
    async let second: Void = session.awaitSelectedScores()
    _ = await (first, second)
    #expect(!session.isAwaitingSelectedScores)
    guard case .failed = session.playerLoadState else {
        Issue.record("Expected a failure, not \(session.playerLoadState)")
        return
    }
    #expect(await transport.requests == 1)
}

/// Item Shop joins its offers to songs: its first load waits for the publication being prepared, also when that fails.
@Test @MainActor func settledCatalogWaitsForAPublicationBeingPrepared() async throws {
    let fixture = try await ColdLaunchFixture()
    defer { fixture.remove() }
    let session = fixture.session(transport: RefusingTransport())
    session.startSongsSync()
    try await session.observe(publicationId: 22)
    #expect(session.publicationStageTask != nil)
    let payload = try await withinTwoSeconds { try await session.settledCatalog() }
    #expect(session.publicationStageTask == nil)
    #expect(payload.catalog.songs.map(\.songId) == ["saved-song"])
}

/// Item Shop rows never show scores, so they must not say that scores are loading.
@Test @MainActor func rowsWithoutScoresNeverPromiseThem() throws {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource }, debugSelectedPlayer: try savedPlayer())
    let song = try JSONDecoder().decode(Song.self, from: Data(#"{"artist":"Fixture","songId":"s1","title":"Saved"}"#.utf8))
    func content(catalogue: Int?) -> SongRowProfileContent {
        SongRowPresentation(
            song: song, instrument: .lead, session: session, profileChart: .lead, catalogueObservation: catalogue,
            metadata: SongMetadataVisibility(), invalidScoreLeeway: nil, overThresholdCharts: [], showInstrumentIcons: true,
            visibleInstruments: [.lead], currentSeason: nil, isShopRow: catalogue == nil,
            fieldOrder: [.score]
        ).profileContent
    }
    if case .none = content(catalogue: nil) {} else { Issue.record("A Shop row shows a score line") }
    if case .none = content(catalogue: 21) { Issue.record("A Songs row lost its score line") }
}
