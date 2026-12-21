import CryptoKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

/// Script publication seven then eight without touching a live service.
private actor PublicationTransitionTransport: HTTPTransport {
    private var publicationReads = 0
    private var songsReads: [Int] = []
    private var scoreQueries: [String] = []
    private let pinned: Bool
    private let advances: Bool
    private let holdFirstCatalogue: Bool
    private var held: CheckedContinuation<Void, Never>?
    private var pending: CheckedContinuation<Void, Never>?

    /// Control whether the fixture supplies bound headers and a new generation.
    ///
    /// - Parameters:
    ///   - pinned: Simulate a publication-bound service response.
    ///   - advances: Move publication seven to eight on the second status read.
    init(pinned: Bool = true, advances: Bool = true, holdFirstCatalogue: Bool = false) {
        self.pinned = pinned
        self.advances = advances
        self.holdFirstCatalogue = holdFirstCatalogue
    }

    /// Return a generation-tagged catalogue after each publication refresh.
    ///
    /// - Parameter request: Publication or public-catalogue fixture request.
    /// - Returns: One valid, pinned fixture response.
    /// - Throws: Invalid requests outside the scripted public endpoints.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            publicationReads += 1
            let id = publicationReads == 1 || !advances ? 7 : 8
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(id),"publishedScrapeId":\(id),
             "readyForPinning":\(pinned),"pinningEnabled":\(pinned),"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            let id = publicationReads == 1 || !advances ? 7 : 8
            let requestedId = request.value(forHTTPHeaderField: "X-FST-Publication-Id")
            guard pinned ? requestedId == String(id) : requestedId == nil else {
                throw FestivalAPIError.invalidPublication
            }
            songsReads.append(id)
            if holdFirstCatalogue && songsReads.count == 1 {
                await withCheckedContinuation { continuation in
                    held = continuation
                    pending?.resume()
                    pending = nil
                }
            }
            return HTTPResult(
                status: 200, data: Data("""
                {"count":1,"songs":[{"songId":"fixture-\(id)",
                 "title":"Generation \(id)","artist":"Fixture",
                 "albumArt":"/__fixture__/art/pulse.png"}]}
                """.utf8),
                headers: pinned ? ["X-FST-Publication-Id": String(id)] : [:]
            )
        case "/api/shop":
            let id = publicationReads == 1 || !advances ? 7 : 8
            return HTTPResult(
                status: 200, data: Data(#"{"count":0,"songs":[]}"#.utf8),
                headers: pinned ? ["X-FST-Publication-Id": String(id)] : [:]
            )
        case "/api/leaderboard/fixture-8/Solo_Guitar":
            scoreQueries.append(request.url?.query ?? "")
            return HTTPResult(
                status: 200, data: Data("""
                {"songId":"fixture-8","instrument":"Solo_Guitar","count":0,
                 "totalEntries":0,"entries":[]}
                """.utf8),
                headers: ["X-FST-Publication-Id": "8"]
            )
        default:
            throw FestivalAPIError.invalidResource
        }
    }

    /// Return the generations actually requested for the visible catalogue.
    ///
    /// - Returns: Publication IDs pinned to each catalogue response.
    func pinnedCatalogues() -> [Int] { songsReads }

    /// Return the wire queries made after the Settings leeway is enabled.
    ///
    /// - Returns: Recorded solo chart query strings.
    func recordedScoreQueries() -> [String] { scoreQueries }

    func waitForCatalogue() async {
        if held == nil { await withCheckedContinuation { pending = $0 } }
    }

    func releaseCatalogue() {
        held?.resume()
        held = nil
    }
}

@MainActor
@Test func concurrentCatalogueConsumersShareTheReadButNotCancellation() async throws {
    let transport = PublicationTransitionTransport(advances: false, holdFirstCatalogue: true)
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    let departing = Task { try await session.catalog() }
    await transport.waitForCatalogue()
    // This task can run only after the second main-actor caller has joined and suspended.
    let release = Task { @MainActor in
        departing.cancel()
        await transport.releaseCatalogue()
    }
    let loaded = try await session.catalog()
    await release.value
    await #expect(throws: CancellationError.self) { try await departing.value }
    #expect(loaded.catalog.songs.first?.songId == "fixture-7")
    #expect(await transport.pinnedCatalogues() == [7])
    _ = try await session.catalog()
    #expect(await transport.pinnedCatalogues() == [7, 7], "A completed read is not a cache")
}

@MainActor
@Test func stagingDoesNotJoinPreObservationCatalogueLoad() async throws {
    let transport = PublicationTransitionTransport(holdFirstCatalogue: true)
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    _ = try await session.refreshPublication()
    let previous = Task { try await session.catalog() }
    await transport.waitForCatalogue()
    _ = try await session.refreshPublication()
    let current = try await session.catalog()
    await transport.releaseCatalogue()
    #expect(try await previous.value.observedPublicationId == 8)
    #expect(current.catalog.songs.first?.songId == "fixture-8")
    #expect(session.publicationId == 8)
}

/// Generate 105 unique catalog covers without downloading any image bytes.
actor ArtworkPoolTransport: HTTPTransport {
    private let catalogue: Data

    /// Build deterministic paths to prove the 100-cover process cap.
    init() {
        let songs = (0..<105).map { index in
            """
            {"songId":"fixture-\(index)","title":"Cover \(index)",
             "artist":"Fixture","albumArt":"covers/cover-\(index).png"}
            """
        }.joined(separator: ",")
        catalogue = Data("{\"count\":105,\"songs\":[\(songs)]}".utf8)
    }

    /// Serve a pinned generation and original synthetic catalogue.
    ///
    /// - Parameter request: Publication or Songs endpoint request.
    /// - Returns: Valid public fixture bytes and generation metadata.
    /// - Throws: Unknown paths outside the read-only fixture.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            HTTPResult(
                status: 200, data: catalogue,
                headers: ["X-FST-Publication-Id": "7"]
            )
        default:
            throw FestivalAPIError.invalidResource
        }
    }
}

/// Measure and delay fixture artwork work without making a production request.
private actor DelayedArtworkTransport: HTTPTransport {
    private struct State {
        var requests = 0
        var active = 0
        var peak = 0
        var cancellations = 0
    }

    private let data: Data
    private let delay: Duration
    private var state = State()

    init(data: Data, delay: Duration = .milliseconds(25)) {
        self.data = data
        self.delay = delay
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        state.requests += 1
        state.active += 1
        state.peak = max(state.peak, state.active)
        do {
            try await Task.sleep(for: delay)
        } catch {
            state.active -= 1
            state.cancellations += 1
            throw error
        }
        state.active -= 1
        return HTTPResult(
            status: 200, data: data, headers: ["Content-Type": "image/png"]
        )
    }

    func snapshot() -> (requests: Int, active: Int, peak: Int, cancellations: Int) {
        (state.requests, state.active, state.peak, state.cancellations)
    }
}

private func allowedArtworkPolicy(
    activeScene: Bool = true, saveData: Bool = false
) -> ArtworkPlaybackPolicy {
    ArtworkPlaybackPolicy(
        activeScene: activeScene, visiblePage: true, reduceMotion: false,
        disableAnimation: false, reduceTransparency: false, saveData: saveData,
        lowPower: false, artCount: 1
    )
}

@MainActor
@Test func equalSongsPayloadIsNotAQuietCatalogueDelta() async throws {
    let client = try FestivalAPI(transport: PublicationTransitionTransport(advances: false))
    let session = FestivalSession(factory: { client })
    let catalog = try JSONDecoder().decode(SongsResponse.self, from: Data("""
    {"count":1,"songs":[{"songId":"fixture-orbit","title":"Fixture Orbit",
     "artist":"Fixture","albumArt":"/__fixture__/art/orbit.png"}]}
    """.utf8))
    let first = CatalogPayload(
        catalog: catalog, publicationId: 7, observedPublicationId: 7, isStale: false
    )
    #expect(await session.acceptSyncedCatalog(first))
    let revision = session.catalogRevision
    let artworkRevision = session.artworkCatalogRevision
    let equalWithNewHeaderProof = CatalogPayload(
        catalog: catalog, publicationId: nil, observedPublicationId: 7, isStale: false
    )
    #expect(await session.acceptSyncedCatalog(equalWithNewHeaderProof))
    #expect(session.catalogRevision == revision)
    #expect(session.artworkCatalogRevision == artworkRevision)
    #expect(session.committedCatalogPayload == equalWithNewHeaderProof)
}

@MainActor
@Test func staleToFreshSamePublicationStillAdvancesCatalogueConsumers() async throws {
    let client = try FestivalAPI(transport: PublicationTransitionTransport(advances: false))
    let session = FestivalSession(factory: { client })
    let catalog = try JSONDecoder().decode(SongsResponse.self, from: Data("""
    {"count":1,"songs":[{"songId":"fixture-orbit","title":"Fixture Orbit",
     "artist":"Fixture","albumArt":"/__fixture__/art/orbit.png"}]}
    """.utf8))
    let stale = CatalogPayload(
        catalog: catalog, publicationId: nil, observedPublicationId: 7, isStale: true
    )
    #expect(await session.acceptSyncedCatalog(stale))
    let revision = session.catalogRevision
    let fresh = CatalogPayload(
        catalog: catalog, publicationId: 7, observedPublicationId: 7, isStale: false
    )
    #expect(await session.acceptSyncedCatalog(fresh))
    #expect(session.catalogRevision == revision + 1)
}

@MainActor
@Test func localOnlyThumbnailLoadNeverPoisonedNetworkCoalescing() async throws {
    let png = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let transport = DelayedArtworkTransport(data: png, delay: .milliseconds(40))
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    let raw = "https://cdn2.unrealengine.com/coalescing.png"
    let local = Task {
        try await session.preparedArtwork(
            raw: raw, maxPixels: 32, allowNetwork: false
        )
    }
    let network = Task {
        try await session.preparedArtwork(
            raw: raw, maxPixels: 32, allowNetwork: true
        )
    }
    await #expect(throws: FestivalAPIError.artworkNotCached) {
        try await local.value
    }
    _ = try await network.value
    #expect((await transport.snapshot()).requests == 1)
}

private actor ReplacingSyncArtworkTransport: HTTPTransport {
    let responses: [String: Data]

    init(responses: [String: Data]) {
        self.responses = responses
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let sha = request.url?.lastPathComponent,
              let data = responses[sha] else {
            throw FestivalAPIError.invalidResource
        }
        return HTTPResult(
            status: 200, data: data,
            headers: ["Content-Type": "image/png", "ETag": "\"\(sha)\""]
        )
    }
}

@MainActor
@Test func sameRawSyncReplacementEvictsDecodedThumbnailAndOverlay() async throws {
    let oldData = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let newData = oldData + Data([0])
    let oldSHA = ArtworkSyncTestDigest.sha256(oldData)
    let newSHA = ArtworkSyncTestDigest.sha256(newData)
    let transport = ReplacingSyncArtworkTransport(
        responses: [oldSHA: oldData, newSHA: newData]
    )
    let client = try FestivalAPI(transport: transport)
    let state = SyncStateStore(
        rootDirectory: FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-session-sync-\(UUID().uuidString)")
    )
    let session = FestivalSession(
        factory: { client },
        artwork: ArtworkCache(transport: transport),
        syncStateStore: state
    )
    let raw = "same-raw.png"
    let old = SyncArtworkItem(
        songId: "song-1", raw: raw, sha256: oldSHA,
        bytes: Int64(oldData.count), contentType: "image/png"
    )
    await session.applySyncDomain(
        SyncArtworkDomain(
            status: .ready, totalCount: 1, readyCount: 1, reset: true,
            items: [old], removed: []
        ),
        cursor: "s1.old", etag: nil
    )
    let decoded = try await session.preparedArtwork(raw: raw, maxPixels: 32)
    session.backgroundCoordinator.showOverlay(
        SongOverlay(raw: raw, image: decoded.image, start: .now)
    )
    let replacement = SyncArtworkItem(
        songId: "song-1", raw: raw, sha256: newSHA,
        bytes: Int64(newData.count), contentType: "image/png"
    )
    await session.applySyncDomain(
        SyncArtworkDomain(
            status: .ready, totalCount: 1, readyCount: 1, reset: false,
            items: [replacement], removed: []
        ),
        cursor: "s1.new", etag: nil
    )
    #expect(session.cachedArtwork(raw: raw, maxPixels: 32) == nil)
    #expect(session.backgroundCoordinator.overlay == nil)
}

private enum ArtworkSyncTestDigest {
    static func sha256(_ data: Data) -> String {
        CryptoKit.SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

private actor SyncFallbackTransport: HTTPTransport {
    private let data: Data
    private(set) var paths: [String] = []

    init(data: Data) {
        self.data = data
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let path = request.url?.path,
              path == "/direct.png" || path.hasPrefix("/api/sync/artwork/") else {
            throw FestivalAPIError.invalidResource
        }
        paths.append(path)
        return HTTPResult(
            status: 200,
            data: data,
            headers: ["Content-Type": "image/png"]
        )
    }

    func requestedPaths() -> [String] { paths }
}

@MainActor
@Test func syncOffThumbnailUsesOnlyAnAvailableMirrorSHA() async throws {
    let data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let sha = ArtworkSyncTestDigest.sha256(data)
    let item = SyncArtworkItem(
        songId: "song", raw: "direct.png", sha256: sha,
        bytes: Int64(data.count), contentType: "image/png"
    )
    let transport = SyncFallbackTransport(data: data)
    let client = try FestivalAPI(transport: transport)
    let state = SyncStateStore(
        rootDirectory: FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-session-off-fallback-\(UUID().uuidString)")
    )
    let session = FestivalSession(
        factory: { client },
        artwork: ArtworkCache(transport: transport),
        syncStateStore: state
    )
    await session.applySyncDomain(
        .init(
            status: .ready, totalCount: 1, readyCount: 1,
            reset: true, items: [item], removed: []
        ),
        cursor: "s1.off",
        etag: nil
    )
    await session.setArtworkSyncWritesEnabled(false)
    _ = try await session.preparedArtwork(
        raw: "direct.png", maxPixels: 32
    )
    #expect(await transport.requestedPaths().last == "/direct.png")
}

@MainActor
@Test func explicitClearPreservesMountedArtworkButClearsSessionAndStores() async throws {
    let data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let sha = ArtworkSyncTestDigest.sha256(data)
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-session-clear-\(UUID().uuidString)")
        .appendingPathComponent("Artwork/v2")
    defer {
        try? FileManager.default.removeItem(
            at: root.deletingLastPathComponent().deletingLastPathComponent()
        )
    }
    let disk = ArtworkDiskStore(rootDirectory: root)
    let transport = SyncFallbackTransport(data: data)
    let artwork = ArtworkCache(transport: transport, diskStore: disk)
    let state = SyncStateStore(rootDirectory: disk.syncRootDirectory)
    let item = SyncArtworkItem(
        songId: "clear", raw: "clear.png", sha256: sha,
        bytes: Int64(data.count), contentType: "image/png"
    )
    try await artwork.storeSyncObject(data, item: item, contentType: "image/png")
    let session = FestivalSession(
        factory: { try FestivalAPI(transport: transport) },
        artwork: artwork,
        syncStateStore: state
    )
    await session.applySyncDomain(
        .init(
            status: .ready, totalCount: 1, readyCount: 1,
            reset: true, items: [item], removed: []
        ),
        cursor: "s1.clear",
        etag: nil
    )
    let prepared = try await session.preparedArtwork(
        raw: item.raw, maxPixels: 32, allowNetwork: false
    )
    session.backgroundCoordinator.showOverlay(
        SongOverlay(raw: item.raw, image: prepared.image, start: .now)
    )

    await session.clearSyncedArtwork()

    #expect(session.cachedArtwork(raw: item.raw, maxPixels: 32) == nil)
    #expect(session.backgroundCoordinator.overlay != nil)
    #expect(await state.snapshot() == SyncState())
    #expect(await artwork.storageUsage().bytes == 0)
    #expect(session.syncStorage.bytes == 0)
}

@MainActor
@Test func sessionLoadsStaleSongsWithoutObservingPublication() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-session-stale-\(UUID().uuidString)")
        .appendingPathComponent("Sync/Songs/v1")
    defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }
    let item = SyncSongsItem(
        songId: "stale-song",
        sha256: String(repeating: "a", count: 64),
        songJSON: Data(
            #"{"songId":"stale-song","title":"Stale","artist":"Fixture"}"#.utf8
        )
    )
    let indexed = ["stale-song": item]
    let domain = SyncSongsDomain(
        status: .ready, position: "epoch.1", publicationId: 12,
        currentSeason: 15, totalCount: 1,
        manifestDigest: SongsSyncStore.manifestDigest(items: indexed),
        reset: true, items: [item], removed: []
    )
    let writer = SongsSyncStore(rootDirectory: root)
    _ = try await writer.apply(domain, cursor: "s1.stale", etag: nil)
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: SyncFallbackTransport(data: Data())
            )
        },
        songsStore: SongsSyncStore(rootDirectory: root)
    )

    await session.loadSongsFromDisk()
    let payload = try await session.catalog()

    #expect(payload.isStale)
    #expect(payload.publicationId == nil)
    #expect(payload.observedPublicationId == 12)
    #expect(session.publicationId == nil)
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId == "stale-song")
}

@MainActor
@Test func artworkClearLeavesSongsSnapshotAndAllClearKeepsVisibleCatalogue() async throws {
    let item = SyncSongsItem(
        songId: "kept-song",
        sha256: String(repeating: "b", count: 64),
        songJSON: Data(
            #"{"songId":"kept-song","title":"Kept","artist":"Fixture"}"#.utf8
        )
    )
    let songs = SongsSyncStore()
    let indexed = ["kept-song": item]
    let domain = SyncSongsDomain(
        status: .ready, position: "epoch.1", publicationId: 12,
        currentSeason: nil, totalCount: 1,
        manifestDigest: SongsSyncStore.manifestDigest(items: indexed),
        reset: true, items: [item], removed: []
    )
    let payload = try await songs.apply(domain, cursor: "s1.kept", etag: nil)
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: SyncFallbackTransport(data: Data())
            )
        },
        songsStore: songs
    )
    #expect(await session.acceptSyncedCatalog(payload))

    await session.clearSyncedArtwork()
    #expect(await session.songsStore.snapshot().cursor == "s1.kept")

    await session.clearAllSyncedData()
    #expect(await session.songsStore.snapshot().cursor == nil)
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId == "kept-song")
}

@MainActor
private func waitForArtwork(_ condition: @MainActor () async -> Bool) async {
    for _ in 0..<200 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

/// An explicit Settings refresh invalidates the old page and updates observation.
@MainActor
@Test func sessionPublishesRolloverAndNeverReturnsOldSongs() async throws {
    let transport = PublicationTransitionTransport()
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    let first = try await session.catalog()
    #expect(first.catalog.songs.first?.title == "Generation 7")
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    #expect(session.publicationId == 7)
    #expect(session.publicationRevision == 0)

    _ = try await session.refreshPublication()
    #expect(session.publicationId == 8)
    #expect(session.publicationRevision == 1)
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    let current = try await session.catalog()
    #expect(current.catalog.songs.first?.title == "Generation 8")
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    #expect(session.publicationRevision == 1)
    #expect(await transport.pinnedCatalogues() == [7, 8])

    let scores = try await session.leaderboard(
        songId: "fixture-8", instrument: .lead, page: 1, leeway: 1
    )
    #expect(scores.publicationId == 8)
    #expect(session.publicationRevision == 1)
    #expect(await transport.recordedScoreQueries() == ["top=25&offset=0&leeway=1.0"])
}

/// A headerless catalog has no response provenance, but still observes its bootstrap.
@MainActor
@Test(arguments: [false, true])
func sessionTracksHeaderlessPublicationWithoutInventingProvenance(advances: Bool) async throws {
    let transport = PublicationTransitionTransport(pinned: false, advances: advances)
    let session = FestivalSession(factory: { try FestivalAPI(transport: transport) })
    let initial = try await session.catalog()
    #expect(initial.publicationId == nil)
    #expect(initial.observedPublicationId == 7)
    #expect(session.publicationId == 7)
    #expect(session.publicationRevision == 0)

    let checked = try await session.refreshPublication()
    let expected = advances ? 8 : 7
    #expect(checked.publicationId == expected)
    #expect(session.publicationId == expected)
    #expect(session.publicationRevision == (advances ? 1 : 0))
    let next = try await session.catalog()
    #expect(next.publicationId == nil)
    #expect(next.observedPublicationId == expected)
    #expect(next.catalog.songs.first?.title == "Generation \(expected)")
    #expect(await transport.pinnedCatalogues() == [7, expected])
}

/// Unchanged canonical artwork survives a verified publication rollover.
@MainActor
@Test func sessionReusesDecodedArtAcrossPublicationChange() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = ArtworkFixtureTransport(data: try Data(contentsOf: png))
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    _ = try await session.catalog()
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    #expect(session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 56) == nil)
    let first = try await session.preparedArtwork(
        raw: "/__fixture__/art/pulse.png", maxPixels: 56
    )
    let cached = try await session.preparedArtwork(
        raw: "/__fixture__/art/pulse.png", maxPixels: 56
    )
    #expect(first.image.width == 56)
    #expect(!first.fromMemory && cached.fromMemory)
    #expect(await transport.requestCount() == 1)
    // A rebuilt row reads the decoded cover synchronously, only at the decoded size.
    let hit = session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 56)
    #expect(hit?.width == 56)
    #expect(session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 132) == nil)
    #expect(session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 0) == nil)
    #expect(await transport.requestCount() == 1)

    _ = try await session.refreshPublication()
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    #expect(session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 56)?.width == 56)
    let current = try await session.preparedArtwork(
        raw: "/__fixture__/art/pulse.png", maxPixels: 56
    )
    #expect(current.fromMemory)
    #expect(await transport.requestCount() == 1)
    await #expect(throws: FestivalAPIError.invalidArtwork) {
        try await session.preparedArtwork(
            raw: "/__fixture__/art/pulse.png", maxPixels: 2049
        )
    }
}

/// Prefetch fills the synchronous tile key and joins a tile's visible prepare.
@MainActor
@Test func sessionPrefetchFillsCacheAndCoalescesWithVisibleArtwork() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let data = try Data(contentsOf: png)
    let transport = DelayedArtworkTransport(data: data, delay: .milliseconds(80))
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    let raw = "/__fixture__/art/prefetched.png"
    let owner = UUID()
    let handle = try #require(session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: owner
    ))

    let visible = Task {
        try await session.preparedArtwork(raw: raw, maxPixels: 132)
    }
    try await Task.sleep(for: .milliseconds(5))
    session.cancelArtworkPrefetch(handle)
    let result = try await visible.value
    await waitForArtwork {
        session.cachedArtwork(raw: raw, maxPixels: 132) != nil
    }
    #expect((1...132).contains(result.image.width))
    #expect((1...132).contains(session.cachedArtwork(raw: raw, maxPixels: 132)?.width ?? 0))
    #expect(session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: owner
    ) == nil, "A decoded cover never creates another request")
    let counts = await transport.snapshot()
    #expect(counts.requests == 1, "The prefetch and visible tile share one load")
}

/// Cancelling an active prefetch releases its waiter without discarding finished bytes.
@MainActor
@Test func sessionArtworkPrefetchHonorsCancellation() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(
        data: try Data(contentsOf: png), delay: .milliseconds(80)
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    let raw = "/__fixture__/art/cancelled.png"
    let handle = try #require(session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: UUID()
    ))
    await waitForArtwork { await transport.snapshot().active == 1 }
    session.cancelArtworkPrefetch(handle)
    await waitForArtwork { await transport.snapshot().active == 0 }
    let counts = await transport.snapshot()
    #expect(counts.requests == 1)
    #expect(counts.cancellations == 0, "A useful in-flight request was allowed to finish")
    await waitForArtwork {
        session.cachedArtwork(raw: raw, maxPixels: 132) != nil
    }
    _ = try await session.preparedArtwork(raw: raw, maxPixels: 132)
    #expect(await transport.snapshot().requests == 1, "A later tile reused completed bytes")
    #expect(session.cachedArtwork(raw: raw, maxPixels: 132) != nil)
}

/// Cancelling queued speculation prevents that obsolete request from becoming active.
@MainActor
@Test func sessionArtworkPrefetchCancellationStopsQueuedWork() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(
        data: try Data(contentsOf: png), delay: .milliseconds(80)
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport),
        artworkPrefetchConcurrency: 1, artworkPrefetchQueueLimit: 4
    )
    let owner = UUID()
    let first = try #require(session.prefetchArtwork(
        raw: "/__fixture__/art/queued-first.png", maxPixels: 132,
        policy: allowedArtworkPolicy(), owner: owner
    ))
    let obsolete = try #require(session.prefetchArtwork(
        raw: "/__fixture__/art/queued-obsolete.png", maxPixels: 132,
        policy: allowedArtworkPolicy(), owner: owner
    ))
    let retained = try #require(session.prefetchArtwork(
        raw: "/__fixture__/art/queued-retained.png", maxPixels: 132,
        policy: allowedArtworkPolicy(), owner: owner
    ))
    _ = first
    _ = retained
    session.cancelArtworkPrefetch(obsolete)
    await waitForArtwork {
        session.cachedArtwork(
            raw: "/__fixture__/art/queued-retained.png", maxPixels: 132
        ) != nil
    }
    #expect(await transport.snapshot().requests == 2)
}

/// The session never runs prefetches above its configured worker bound.
@MainActor
@Test func sessionArtworkPrefetchHonorsConcurrencyCap() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(
        data: try Data(contentsOf: png), delay: .milliseconds(40)
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport),
        artworkPrefetchConcurrency: 2, artworkPrefetchQueueLimit: 8
    )
    let owner = UUID()
    let paths = (0..<6).map { "/__fixture__/art/cap-\($0).png" }
    for raw in paths {
        #expect(session.prefetchArtwork(
            raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: owner
        ) != nil)
    }
    await waitForArtwork {
        paths.allSatisfy { session.cachedArtwork(raw: $0, maxPixels: 132) != nil }
    }
    let counts = await transport.snapshot()
    #expect(counts.requests == paths.count)
    #expect(counts.peak <= 2, "Only \(counts.peak) artwork requests ran together")
}

/// A full queue keeps the nearest rows it already holds and refuses the farther ones.
@MainActor
@Test func sessionArtworkPrefetchQueueKeepsTheNearestItems() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(
        data: try Data(contentsOf: png), delay: .milliseconds(40)
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport),
        artworkPrefetchConcurrency: 1, artworkPrefetchQueueLimit: 2
    )
    let owner = UUID()
    let paths = (0..<6).map { "/__fixture__/art/queue-\($0).png" }
    let handles = paths.map { raw in
        session.prefetchArtwork(
            raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: owner
        )
    }
    #expect(handles.map { $0 != nil } == [true, true, true, false, false, false])
    await waitForArtwork {
        [paths[0], paths[1], paths[2]].allSatisfy {
            session.cachedArtwork(raw: $0, maxPixels: 132) != nil
        }
    }
    let counts = await transport.snapshot()
    #expect(counts.requests == 3)
    #expect(session.cachedArtwork(raw: paths[0], maxPixels: 132) != nil)
    #expect(session.cachedArtwork(raw: paths[1], maxPixels: 132) != nil)
    #expect(session.cachedArtwork(raw: paths[2], maxPixels: 132) != nil)
    #expect(session.cachedArtwork(raw: paths[5], maxPixels: 132) == nil)
}

/// Low Data Mode and an inactive scene both use the existing no-load policy.
@MainActor
@Test func sessionArtworkPrefetchHonorsSharedPolicy() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(data: try Data(contentsOf: png))
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    let owner = UUID()
    let blocked = [
        allowedArtworkPolicy(saveData: true),
        allowedArtworkPolicy(activeScene: false),
        ArtworkPlaybackPolicy(
            activeScene: true, visiblePage: false, reduceMotion: false,
            disableAnimation: false, reduceTransparency: false, saveData: false,
            lowPower: false, artCount: 1
        ),
    ]
    for (index, policy) in blocked.enumerated() {
        let raw = "/__fixture__/art/blocked-\(index).png"
        #expect(session.prefetchArtwork(
            raw: raw, maxPixels: 132, policy: policy, owner: owner
        ) == nil)
        #expect(session.cachedArtwork(raw: raw, maxPixels: 132) == nil)
    }
    #expect(await transport.snapshot().requests == 0)
}

/// A publication rollover cancels removed speculation without cancelling another transport consumer.
@MainActor
@Test func sessionArtworkPrefetchCancelsOnlyRemovedArtworkOnCatalogReconciliation() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let data = try Data(contentsOf: png)
    let transport = JoinedArtworkTransport(data: data)
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport, wallTimeoutOverride: 300)
    )
    _ = try await session.catalog()
    let raw = "/__fixture__/art/publication.png"
    let kept = "/__fixture__/art/pulse.png"
    // Both regular fixture generations contain only pulse. Supply a real removal.
    session.reconcileArtworkPaths([raw, kept])
    let handle = try #require(session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: UUID()
    ))
    let prefetch = try #require(session.artworkPrefetchTask(for: handle))
    await transport.waitForFirstRequest()
    defer { Task { await transport.releaseFirst(blocked: false) } }
    #expect(!prefetch.isCancelled)
    let url = try #require(try client.artworkURL(raw))
    let retained = Task { try await session.artwork.load(url, raw: raw, scope: .onDemand) }
    await Task.yield()
    _ = try await session.preparedArtwork(raw: kept, maxPixels: 132)
    _ = try await session.refreshPublication()
    _ = try await session.catalog()
    #expect(prefetch.isCancelled, "Removing the active cover cancels its prefetch worker")
    #expect(await transport.firstIsPending(), "A second transport consumer still owns the held request")
    #expect(!(await transport.firstWasCancelled()))
    await transport.releaseFirst(blocked: false)
    #expect(try await retained.value.data == data)
    await prefetch.value
    #expect(session.artworkPrefetchTask(for: handle) == nil)
    #expect(!(await transport.firstWasCancelled()))
    #expect(await transport.requestCount() == 2)
    #expect(session.artworkPaths == [kept])
    #expect(session.cachedArtwork(raw: raw, maxPixels: 132) == nil)
    #expect(session.cachedArtwork(raw: kept, maxPixels: 132) != nil)
}

/// A removed queued handle frees its slot before the retained transfer finishes.
@MainActor
@Test func catalogReconciliationReleasesOnlyTheRemovedPrefetchSlot() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = JoinedArtworkTransport(data: try Data(contentsOf: png))
    let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:8765")),
                                 transport: PublicationTransitionTransport())
    let session = FestivalSession(factory: { client }, artwork: ArtworkCache(transport: transport, wallTimeoutOverride: 300),
                                  artworkPrefetchConcurrency: 1, artworkPrefetchQueueLimit: 1)
    let retained = "/__fixture__/art/pulse.png"
    let removed = "/__fixture__/art/removed.png"
    let added = "/__fixture__/art/added.png"
    let owner = UUID()
    func enqueue(_ path: String) -> ArtworkPrefetchHandle? {
        session.prefetchArtwork(raw: path, maxPixels: 132, policy: allowedArtworkPolicy(), owner: owner)
    }
    session.reconcileArtworkPaths([retained, removed])
    try #require(enqueue(retained) != nil)
    await transport.waitForFirstRequest()
    defer { Task { await transport.releaseFirst(blocked: false) } }
    try #require(enqueue(removed) != nil)
    #expect(enqueue(added) == nil)
    session.reconcileArtworkPaths([retained, added])
    try #require(enqueue(added) != nil)
    #expect(await transport.requestCount() == 1)
    await transport.releaseFirst(blocked: false)
    await waitForArtwork { session.cachedArtwork(raw: added, maxPixels: 132) != nil }
    #expect(session.cachedArtwork(raw: added, maxPixels: 132) != nil)
    #expect(session.cachedArtwork(raw: retained, maxPixels: 132) != nil)
    #expect(session.cachedArtwork(raw: removed, maxPixels: 132) == nil)
    #expect(await transport.requestCount() == 2)
}

/// The fixture-only publication check must refill art before reporting publication eight.
@MainActor
@Test func settingsPublicationCheckRestoresCurrentArtworkPaths() async throws {
    let transport = PublicationTransitionTransport()
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    _ = try await session.catalog()
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    _ = await SettingsPublicationCheck.run(session: session)
    #expect(session.publicationId == 8)
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    #expect(await transport.pinnedCatalogues() == [7, 8])
}

/// A successful publication check cannot claim fresh or verified offline Songs.
@Test func settingsPublicationSummaryKeepsSongFreshnessAndProvenanceSeparate() throws {
    let catalog = SongsResponse(count: 0, currentSeason: nil, songs: [])
    func payload(publicationId: Int?, stale: Bool) -> CatalogPayload {
        CatalogPayload(
            catalog: catalog, publicationId: publicationId,
            observedPublicationId: 7, isStale: stale
        )
    }
    #expect(SettingsServiceSummary.message(for: payload(publicationId: 7, stale: false))
            == "Publication 7")
    #expect(SettingsServiceSummary.message(for: payload(publicationId: nil, stale: false))
            == "Publication 7; songs live (publication unverified)")
    #expect(SettingsServiceSummary.message(for: payload(publicationId: 7, stale: true))
            == "Publication 7; songs offline - showing verified cached data")
    #expect(SettingsServiceSummary.message(for: payload(publicationId: nil, stale: true))
            == "Publication 7; songs offline - last seen (publication unverified)")
}

/// A catalogue update only reshuffles when its art paths actually change.
@MainActor
@Test func carouselPoolCapsAtHundredAndPreservesUnchangedOrder() async throws {
    let client = try FestivalAPI(transport: ArtworkPoolTransport())
    let session = FestivalSession(factory: { client })
    _ = try await session.catalog()
    let first = session.artworkPaths
    #expect(first.count == 100)
    #expect(Set(first).count == 100)
    _ = try await session.catalog()
    #expect(session.artworkPaths == first)
}

private actor JoinedArtworkTransport: HTTPTransport {
    private let data: Data
    private var requests = 0
    private var first: CheckedContinuation<HTTPResult, Error>?
    private var waiting: CheckedContinuation<Void, Never>?
    private var firstCancelled = false

    init(data: Data) {
        self.data = data
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        requests += 1
        guard requests == 1 else {
            return HTTPResult(
                status: 200, data: data,
                headers: ["Content-Type": "image/png"]
            )
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    firstCancelled = true
                    continuation.resume(throwing: CancellationError())
                    return
                }
                first = continuation
                waiting?.resume()
                waiting = nil
            }
        } onCancel: {
            Task { await self.cancelFirst() }
        }
    }

    private func cancelFirst() {
        guard first != nil else { return }
        firstCancelled = true
        first?.resume(throwing: CancellationError())
        first = nil
    }

    func waitForFirstRequest() async {
        if first != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }

    func releaseFirst(blocked: Bool) {
        if blocked {
            first?.resume(throwing: FestivalAPIError.artworkNetworkBlocked)
        } else {
            first?.resume(returning: HTTPResult(
                status: 200, data: data,
                headers: ["Content-Type": "image/png"]
            ))
        }
        first = nil
    }

    func requestCount() -> Int { requests }
    func firstIsPending() -> Bool { first != nil }
    func firstWasCancelled() -> Bool { firstCancelled }
}

@MainActor
@Test func onDemandJoinsInFlightBackdropLoad() async throws {
    let data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let transport = JoinedArtworkTransport(data: data)
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: transport
    )
    let session = FestivalSession(
        factory: { client },
        artwork: ArtworkCache(transport: transport, wallTimeoutOverride: 300)
    )
    let raw = "/__fixture__/art/joined.png"
    _ = session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: UUID()
    )
    await transport.waitForFirstRequest()
    let visible = Task {
        try await session.preparedArtwork(
            raw: raw, maxPixels: 132, scope: .onDemand
        )
    }
    await Task.yield()
    await transport.releaseFirst(blocked: false)

    #expect(try await visible.value.image.width > 0)
    #expect(await transport.requestCount() == 1)
}

@MainActor
@Test func onDemandRetriesOnceWhenJoinedBackdropIsBlocked() async throws {
    let data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let transport = JoinedArtworkTransport(data: data)
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: transport
    )
    let session = FestivalSession(
        factory: { client },
        artwork: ArtworkCache(transport: transport, wallTimeoutOverride: 300)
    )
    let raw = "/__fixture__/art/retry.png"
    _ = session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: UUID()
    )
    await transport.waitForFirstRequest()
    let visible = Task {
        try await session.preparedArtwork(
            raw: raw, maxPixels: 132, scope: .onDemand
        )
    }
    await Task.yield()
    await transport.releaseFirst(blocked: true)

    #expect(try await visible.value.image.width > 0)
    #expect(await transport.requestCount() == 2)
}

@MainActor
@Test func cancellingPrefetchDoesNotCancelJoinedVisibleLoad() async throws {
    let data = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
    let transport = JoinedArtworkTransport(data: data)
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: transport
    )
    let session = FestivalSession(
        factory: { client },
        artwork: ArtworkCache(transport: transport, wallTimeoutOverride: 300)
    )
    let raw = "/__fixture__/art/cancel-prefetch.png"
    let handle = try #require(session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: UUID()
    ))
    await transport.waitForFirstRequest()
    let visible = Task {
        try await session.preparedArtwork(
            raw: raw, maxPixels: 132, scope: .onDemand
        )
    }
    await Task.yield()
    session.cancelArtworkPrefetch(handle)
    await transport.releaseFirst(blocked: false)

    #expect(try await visible.value.image.width > 0)
    #expect(await transport.requestCount() == 1)
}
