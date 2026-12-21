import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

@Test func songsSyncJitterAndRetryBudgetsStayBounded() {
    #expect(SongsSyncEngine.hintJitterDelay(
        spreadMs: 10_000, randomUnit: 0
    ) == 0)
    #expect(SongsSyncEngine.hintJitterDelay(
        spreadMs: 10_000, randomUnit: 0.5
    ) == 5_000)
    #expect(SongsSyncEngine.hintJitterDelay(
        spreadMs: 99_000, randomUnit: 2
    ) == 30_000)
    #expect(SongsSyncEngine.ledgerLagDelays == [0, 2, 3, 5])
    #expect(SongsSyncEngine.behindTargetRetryDelays == [5, 15, 30])
    #expect(SongsSyncEngine.priority(nil, .connectivity) == .connectivity)
    #expect(SongsSyncEngine.priority(.launch, .pull) == .pull)
    #expect(SongsSyncEngine.priority(.connectivity, .poll) == .connectivity)
    #expect(SongsSyncEngine.priority(.publication, .clearAll) == .clearAll)
}

private actor SongsFallbackTransport: HTTPTransport {
    private(set) var songsReads = 0

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/sync":
            return HTTPResult(status: 404, data: Data())
        case "/api/publication":
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "contractVersion": 1,
                  "publicationId": 21,
                  "publishedScrapeId": 7,
                  "readyForPinning": true,
                  "pinningEnabled": true,
                  "unreadySurfaces": []
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                ]
            )
        case "/api/songs":
            songsReads += 1
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "count": 1,
                  "currentSeason": 9,
                  "songs": [{
                    "songId": "fallback-song",
                    "title": "Fallback",
                    "artist": "Fixture"
                  }]
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                ]
            )
        default:
            return HTTPResult(status: 404, data: Data())
        }
    }

    func readCount() -> Int { songsReads }
}

@Test @MainActor func songsSync404UsesLegacySongsFallback() async throws {
    let transport = SongsFallbackTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!,
            transport: transport
        )
    })

    session.songsSyncEngine.sync(.launch)
    for _ in 0..<100 {
        if session.committedCatalogPayload != nil { break }
        try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(await transport.readCount() == 1)
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId
        == "fallback-song")
    #expect(await session.songsStore.snapshot().totalCount == 1)
    #expect(await session.songsStore.snapshot().itemsBySongId["fallback-song"] != nil)
}

@Test @MainActor func coldSongsConsumersShareOneLegacyCatalogueRead() async throws {
    let transport = SongsFallbackTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!,
            transport: transport
        )
    })

    // This tests coalescing, not the production timeout. Parallel AppKit captures
    // can occupy the main actor for longer than the launch wait budget.
    session.songsSyncEngine.initialAttemptTimeoutOverride = .seconds(120)
    session.songsSyncEngine.sync(.launch)
    async let catalogue = session.currentCatalog()
    let payload = try await catalogue
    #expect(payload.catalog.songs.first?.songId == "fallback-song")
    #expect(await transport.readCount() == 1)
}

private actor Cold304AndUnavailableTransport: HTTPTransport {
    enum Mode {
        case notModified
        case unavailableThenReady
    }

    private let mode: Mode
    private(set) var syncCalls = 0
    private(set) var songsCalls = 0

    init(mode: Mode) {
        self.mode = mode
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "contractVersion": 1,
                  "publicationId": 21,
                  "publishedScrapeId": 7,
                  "readyForPinning": true,
                  "pinningEnabled": true,
                  "unreadySurfaces": []
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                ]
            )
        case "/api/sync":
            syncCalls += 1
            switch mode {
            case .notModified:
                return HTTPResult(status: 304, data: Data())
            case .unavailableThenReady:
                if syncCalls == 1 {
                    return HTTPResult(
                        status: 200,
                        data: Data("""
                        {
                          "syncVersion": 1,
                          "appVersion": "0.1.0",
                          "cursor": "s1.unavail",
                          "domains": {
                            "songs": {
                              "schemaVersion": 1,
                              "status": "unavailable",
                              "totalCount": 0,
                              "manifestDigest": "",
                              "reset": false,
                              "items": [],
                              "removed": []
                            }
                          }
                        }
                        """.utf8),
                        headers: ["Content-Type": "application/json"]
                    )
                }
                let item = SyncSongsItem(
                    songId: "live-song",
                    sha256: String(repeating: "a", count: 64),
                    songJSON: Data("""
                    {"artist":"Fixture","songId":"live-song","title":"Live Song"}
                    """.utf8)
                )
                let digest = SongsSyncStore.manifestDigest(items: ["live-song": item])
                return HTTPResult(
                    status: 200,
                    data: Data("""
                    {
                      "syncVersion": 1,
                      "appVersion": "0.1.0",
                      "cursor": "s1.ready",
                      "domains": {
                        "songs": {
                          "schemaVersion": 1,
                          "status": "ready",
                          "position": "epoch.2",
                          "publicationId": 21,
                          "currentSeason": 9,
                          "totalCount": 1,
                          "manifestDigest": "\(digest)",
                          "reset": true,
                          "items": [{
                            "songId": "live-song",
                            "sha256": "\(item.sha256)",
                            "song": {"artist":"Fixture","songId":"live-song","title":"Live Song"}
                          }],
                          "removed": []
                        }
                      }
                    }
                    """.utf8),
                    headers: ["Content-Type": "application/json"]
                )
            }
        case "/api/songs":
            songsCalls += 1
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "count": 1,
                  "currentSeason": 9,
                  "songs": [{
                    "songId": "cached-song",
                    "title": "Cached Song",
                    "artist": "Fixture"
                  }]
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                ]
            )
        case "/api/shop":
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "count": 0,
                  "songs": []
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                ]
            )
        default:
            return HTTPResult(status: 404, data: Data())
        }
    }

    func counts() -> (sync: Int, songs: Int) { (syncCalls, songsCalls) }
}

private actor HeldSongsLaunchTransport: HTTPTransport {
    private var songsContinuation: CheckedContinuation<HTTPResult, Error>?
    private var waiting: CheckedContinuation<Void, Never>?
    private(set) var artworkManifestRequests = 0

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "contractVersion": 1,
                  "publicationId": 21,
                  "publishedScrapeId": 7,
                  "readyForPinning": true,
                  "pinningEnabled": true,
                  "unreadySurfaces": []
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                ]
            )
        case "/api/sync":
            let domains = URLComponents(
                url: request.url!, resolvingAgainstBaseURL: false
            )?.queryItems?.first(where: { $0.name == "domains" })?.value
            if domains == "songs" {
                return try await withCheckedThrowingContinuation { continuation in
                    songsContinuation = continuation
                    waiting?.resume()
                    waiting = nil
                }
            }
            artworkManifestRequests += 1
            return HTTPResult(status: 404, data: Data())
        case "/api/songs":
            return HTTPResult(
                status: 200,
                data: Data("""
                {"count":0,"songs":[]}
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                ]
            )
        default:
            return HTTPResult(status: 404, data: Data())
        }
    }

    func waitForSongs() async {
        if songsContinuation != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }

    func releaseSongs() {
        songsContinuation?.resume(returning: HTTPResult(status: 404, data: Data()))
        songsContinuation = nil
    }

    func artworkRequests() -> Int { artworkManifestRequests }
}

private actor LiveSongsLaunchTransport: HTTPTransport {
    private(set) var syncCalls = 0
    private(set) var songsCalls = 0

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/sync":
            syncCalls += 1
            let item = SyncSongsItem(
                songId: "live-first",
                sha256: String(repeating: "b", count: 64),
                songJSON: Data("""
                {"artist":"Fixture","songId":"live-first","title":"Live First"}
                """.utf8)
            )
            let digest = SongsSyncStore.manifestDigest(items: ["live-first": item])
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "syncVersion": 1,
                  "appVersion": "0.1.0",
                  "cursor": "s1.live",
                  "domains": {
                    "songs": {
                      "schemaVersion": 1,
                      "status": "ready",
                      "position": "epoch.1",
                      "publicationId": 21,
                      "currentSeason": 9,
                      "totalCount": 1,
                      "manifestDigest": "\(digest)",
                      "reset": true,
                      "items": [{
                        "songId": "live-first",
                        "sha256": "\(item.sha256)",
                        "song": {
                          "artist": "Fixture",
                          "songId": "live-first",
                          "title": "Live First"
                        }
                      }],
                      "removed": []
                    }
                  }
                }
                """.utf8),
                headers: ["Content-Type": "application/json"]
            )
        case "/api/songs":
            songsCalls += 1
            return HTTPResult(status: 500, data: Data())
        default:
            return HTTPResult(status: 404, data: Data())
        }
    }

    func counts() -> (sync: Int, songs: Int) { (syncCalls, songsCalls) }
}

private actor LegacySongsRolloverTransport: HTTPTransport {
    private(set) var publication = 21
    private(set) var syncReads = 0
    private(set) var songsReads = 0

    func advance() { publication = 22 }
    func counts() -> (sync: Int, songs: Int) { (syncReads, songsReads) }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/sync":
            syncReads += 1
            return HTTPResult(status: 404, data: Data())
        case "/api/publication":
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "contractVersion": 1,
                  "publicationId": \(publication),
                  "publishedScrapeId": \(publication),
                  "readyForPinning": true,
                  "pinningEnabled": true,
                  "unreadySurfaces": []
                }
                """.utf8)
            )
        case "/api/songs":
            songsReads += 1
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "count": 1,
                  "currentSeason": \(publication),
                  "songs": [{
                    "songId": "legacy-song",
                    "title": "Legacy \(publication)",
                    "artist": "Fixture"
                  }]
                }
                """.utf8),
                headers: ["X-FST-Publication-Id": String(publication)]
            )
        case "/api/shop":
            return HTTPResult(
                status: 200,
                data: Data(#"{"count":0,"songs":[]}"#.utf8),
                headers: ["X-FST-Publication-Id": String(publication)]
            )
        default:
            return HTTPResult(status: 404, data: Data())
        }
    }
}

private actor LiveSongsRolloverTransport: HTTPTransport {
    private(set) var publication = 21
    private(set) var syncReads = 0
    private(set) var songsReads = 0

    func advance() { publication = 22 }
    func counts() -> (sync: Int, songs: Int) { (syncReads, songsReads) }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "contractVersion": 1,
                  "publicationId": \(publication),
                  "publishedScrapeId": \(publication),
                  "readyForPinning": true,
                  "pinningEnabled": true,
                  "unreadySurfaces": []
                }
                """.utf8)
            )
        case "/api/sync":
            syncReads += 1
            let item = SyncSongsItem(
                songId: "live-song",
                sha256: String(
                    repeating: publication == 21 ? "b" : "c", count: 64
                ),
                songJSON: Data("""
                {
                  "artist": "Fixture",
                  "songId": "live-song",
                  "title": "Live \(publication)"
                }
                """.utf8)
            )
            let digest = SongsSyncStore.manifestDigest(items: ["live-song": item])
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "syncVersion": 1,
                  "appVersion": "0.1.0",
                  "cursor": "s1.live.\(publication)",
                  "domains": {
                    "songs": {
                      "schemaVersion": 1,
                      "status": "ready",
                      "position": "epoch.\(publication)",
                      "publicationId": \(publication),
                      "currentSeason": 9,
                      "totalCount": 1,
                      "manifestDigest": "\(digest)",
                      "reset": \(syncReads == 1 ? "true" : "false"),
                      "items": [{
                        "songId": "live-song",
                        "sha256": "\(item.sha256)",
                        "song": {
                          "artist": "Fixture",
                          "songId": "live-song",
                          "title": "Live \(publication)"
                        }
                      }],
                      "removed": []
                    }
                  }
                }
                """.utf8),
                headers: ["Content-Type": "application/json"]
            )
        case "/api/shop":
            return HTTPResult(
                status: 200,
                data: Data(#"{"count":0,"songs":[]}"#.utf8),
                headers: ["X-FST-Publication-Id": String(publication)]
            )
        case "/api/songs":
            songsReads += 1
            return HTTPResult(status: 500, data: Data())
        default:
            return HTTPResult(status: 404, data: Data())
        }
    }
}

@Test @MainActor func artworkLaunchAdmissionWaitsForSongsInitialAttempt() async throws {
    let transport = HeldSongsLaunchTransport()
    let api = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: transport
    )
    let session = FestivalSession(factory: { api })
    session.songsSyncEngine.sync(.launch)
    await transport.waitForSongs()
    session.startArtworkSync()
    try await Task.sleep(for: .milliseconds(50))

    #expect(!session.artworkSyncLaunchAdmitted)
    #expect(await transport.artworkRequests() == 0)

    await transport.releaseSongs()
    for _ in 0..<200 {
        if session.artworkSyncLaunchAdmitted { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.artworkSyncLaunchAdmitted)
}

@Test @MainActor func liveSongsFirstConsumerUsesTheLaunchDeltaOnly() async throws {
    let transport = LiveSongsLaunchTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(transport: transport)
    })
    session.songsSyncEngine.initialAttemptTimeoutOverride = .seconds(120)
    session.songsSyncEngine.sync(.launch)
    async let catalogue = session.currentCatalog()
    let payload = try await catalogue

    #expect(payload.catalog.songs.first?.songId == "live-first")
    #expect(await transport.counts() == (sync: 1, songs: 0))
}

@Test @MainActor func legacyRolloverPersistsOneNewCatalogueWithoutResync() async throws {
    let transport = LegacySongsRolloverTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!,
            transport: transport
        )
    })
    session.songsSyncEngine.sync(.launch)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.observedPublicationId == 21 { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    let initial = await transport.counts()
    await transport.advance()
    _ = try await session.refreshPublication()
    let rolled = await transport.counts()
    #expect(rolled.songs == initial.songs + 1)
    #expect(rolled.sync == initial.sync)
    #expect(await session.songsStore.snapshot().publicationId == 22)
}

@Test @MainActor func liveRolloverStagesFromOneDeltaAndRetainsCursor() async throws {
    let transport = LiveSongsRolloverTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(transport: transport)
    })
    session.songsSyncEngine.stagingTimeoutOverride = .seconds(120)
    session.songsSyncEngine.sync(.launch)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.observedPublicationId == 21 { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    let initial = await transport.counts()
    await transport.advance()
    _ = try await session.refreshPublication()
    let rolled = await transport.counts()
    #expect(rolled.sync == initial.sync + 1)
    #expect(rolled.songs == 0)
    let snapshot = await session.songsStore.snapshot()
    #expect(snapshot.publicationId == 22)
    #expect(snapshot.position != nil)
}

@Test @MainActor func songsSync304PromotesStaleColdDiskCatalog() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-songs-304-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)

    let item = SyncSongsItem(
        songId: "cached-song",
        sha256: String(repeating: "c", count: 64),
        songJSON: Data("""
        {"artist":"Fixture","songId":"cached-song","title":"Cached Song"}
        """.utf8)
    )
    let digest = SongsSyncStore.manifestDigest(items: ["cached-song": item])
    let writer = SongsSyncStore(rootDirectory: songsRoot)
    _ = try await writer.apply(
        SyncSongsDomain(
            status: .ready, position: "epoch.1", publicationId: 21,
            currentSeason: 9, totalCount: 1, manifestDigest: digest,
            reset: true, items: [item], removed: []
        ),
        cursor: "s1.cached", etag: "\"etag-1\""
    )

    let reopened = SongsSyncStore(rootDirectory: songsRoot)
    let transport = Cold304AndUnavailableTransport(mode: .notModified)
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: reopened
    )
    await session.loadSongsFromDisk()
    #expect(session.committedCatalogPayload?.isStale == true)
    #expect(session.publicationId == nil)

    session.songsSyncEngine.sync(.launch)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.isStale == false,
           session.publicationId == 21 {
            break
        }
        try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(session.committedCatalogPayload?.isStale == false)
    #expect(session.publicationId == 21)
}

@Test @MainActor func firstPublicationObservationStagesStaleColdDiskCatalog() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-songs-observe-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)

    let item = SyncSongsItem(
        songId: "cached-song",
        sha256: String(repeating: "d", count: 64),
        songJSON: Data("""
        {"artist":"Fixture","songId":"cached-song","title":"Cached Song"}
        """.utf8)
    )
    let digest = SongsSyncStore.manifestDigest(items: ["cached-song": item])
    let writer = SongsSyncStore(rootDirectory: songsRoot)
    _ = try await writer.apply(
        SyncSongsDomain(
            status: .ready, position: "epoch.1", publicationId: 21,
            currentSeason: 9, totalCount: 1, manifestDigest: digest,
            reset: true, items: [item], removed: []
        ),
        cursor: "s1.cached", etag: nil
    )

    let reopened = SongsSyncStore(rootDirectory: songsRoot)
    let transport = Cold304AndUnavailableTransport(mode: .notModified)
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: reopened
    )
    await session.loadSongsFromDisk()
    #expect(session.committedCatalogPayload?.isStale == true)
    #expect(session.publicationId == nil)

    try await session.observe(publicationId: 21)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.isStale == false,
           session.publicationId == 21 {
            break
        }
        try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(session.committedCatalogPayload?.isStale == false)
    #expect(session.publicationId == 21)
}

@Test @MainActor func songsSyncUnavailableDoesNotEnterSixHourLegacyMode() async throws {
    let transport = Cold304AndUnavailableTransport(mode: .unavailableThenReady)
    let session = FestivalSession(factory: {
        try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!,
            transport: transport
        )
    })

    session.songsSyncEngine.sync(.launch)
    for _ in 0..<100 {
        if await transport.counts().songs == 1 { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(await transport.counts() == (sync: 1, songs: 1))

    // A follow-up hint must hit /api/sync again immediately instead of staying in 6h legacy mode.
    session.songsSyncEngine.sync(.hint)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.catalog.songs.first?.songId == "live-song" {
            break
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(await transport.counts().sync >= 2)
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId == "live-song")
}

private actor LedgerLagCatchupTransport: HTTPTransport {
    private(set) var syncCalls = 0
    private(set) var songsCalls = 0

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "contractVersion": 1,
                  "publicationId": 30,
                  "publishedScrapeId": 9,
                  "readyForPinning": true,
                  "pinningEnabled": true,
                  "unreadySurfaces": []
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "30",
                ]
            )
        case "/api/sync":
            syncCalls += 1
            let pub = syncCalls == 1 ? 29 : 30
            let songId = syncCalls == 1 ? "lagging-song" : "caught-up-song"
            let item = SyncSongsItem(
                songId: songId,
                sha256: String(repeating: syncCalls == 1 ? "e" : "f", count: 64),
                songJSON: Data("""
                {"artist":"Fixture","songId":"\(songId)","title":"\(songId)"}
                """.utf8)
            )
            let digest = SongsSyncStore.manifestDigest(items: [songId: item])
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "syncVersion": 1,
                  "appVersion": "0.1.0",
                  "cursor": "s1.lag\(syncCalls)",
                  "domains": {
                    "songs": {
                      "schemaVersion": 1,
                      "status": "ready",
                      "position": "epoch.\(syncCalls)",
                      "publicationId": \(pub),
                      "currentSeason": 9,
                      "totalCount": 1,
                      "manifestDigest": "\(digest)",
                      "reset": true,
                      "items": [{
                        "songId": "\(songId)",
                        "sha256": "\(item.sha256)",
                        "song": {"artist":"Fixture","songId":"\(songId)","title":"\(songId)"}
                      }],
                      "removed": []
                    }
                  }
                }
                """.utf8),
                headers: ["Content-Type": "application/json"]
            )
        case "/api/songs":
            songsCalls += 1
            return HTTPResult(status: 500, data: Data())
        default:
            return HTTPResult(status: 404, data: Data())
        }
    }

    func counts() -> (sync: Int, songs: Int) { (syncCalls, songsCalls) }
}

@Test @MainActor func songsSyncLedgerLagRetryRefetchesUntilLedgerCatchesUp() async throws {
    let transport = LedgerLagCatchupTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!,
            transport: transport
        )
    })
    try await session.observe(publicationId: 30)

    let engine = SongsSyncEngine(session: session, sleep: { _ in })
    engine.sync(.launch)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.catalog.songs.first?.songId == "caught-up-song" {
            break
        }
        try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(await transport.counts() == (sync: 2, songs: 0))
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId == "caught-up-song")
}

@Test @MainActor func clearAllSyncedDataReturnsFalseWhenSongsLeaseIsBlocked() async throws {
    let bundle = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-clear-all-blocked-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: bundle) }
    let songsRoot = bundle.appendingPathComponent("Sync/Songs/v1", isDirectory: true)
    let songsStore = SongsSyncStore(rootDirectory: songsRoot)
    let item = SyncSongsItem(
        songId: "song-1",
        sha256: String(repeating: "a", count: 64),
        songJSON: Data(#"{"artist":"Fixture","songId":"song-1","title":"Song 1"}"#.utf8)
    )
    _ = try await songsStore.apply(
        SyncSongsDomain(
            status: .ready, position: "epoch.1", publicationId: 10,
            currentSeason: 9, totalCount: 1,
            manifestDigest: SongsSyncStore.manifestDigest(items: ["song-1": item]),
            reset: true, items: [item], removed: []
        ),
        cursor: "s1.cur", etag: nil
    )

    let session = FestivalSession(
        factory: { throw FestivalAPIError.invalidResource },
        songsStore: songsStore
    )
    let exclusive = try #require(SyncRootLease.open(directory: bundle))
    #expect(exclusive.tryExclusive())

    let cleared = await session.clearAllSyncedData()
    #expect(!cleared)
}

@Test @MainActor func forceLiveCatalogPullBypassesStaleColdDiskSnapshot() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-force-live-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)
    let staleItem = SyncSongsItem(
        songId: "stale-song",
        sha256: String(repeating: "a", count: 64),
        songJSON: Data(#"{"artist":"Fixture","songId":"stale-song","title":"Stale"}"#.utf8)
    )
    let writer = SongsSyncStore(rootDirectory: songsRoot)
    _ = try await writer.apply(
        SyncSongsDomain(
            status: .ready, position: "epoch.1", publicationId: 20,
            currentSeason: 9, totalCount: 1,
            manifestDigest: SongsSyncStore.manifestDigest(items: ["stale-song": staleItem]),
            reset: true, items: [staleItem], removed: []
        ),
        cursor: "s1.stale", etag: nil
    )

    let transport = Cold304AndUnavailableTransport(mode: .notModified)
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: SongsSyncStore(rootDirectory: songsRoot)
    )
    await session.loadSongsFromDisk()
    #expect(session.committedCatalogPayload?.isStale == true)

    let refreshed = try await session.catalog(preferCommitted: false, forceLive: true)
    #expect(!refreshed.isStale)
    #expect(refreshed.catalog.songs.map(\.songId) == ["cached-song"])
    #expect(session.publicationId == 21)
    #expect(await transport.counts().songs == 1)
}

@Test @MainActor func forceLiveCatalogPullDoesNotBypassCoherentStagingWhenShopFails() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-force-live-fail-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)
    let staleItem = SyncSongsItem(
        songId: "stale-song",
        sha256: String(repeating: "a", count: 64),
        songJSON: Data(#"{"artist":"Fixture","songId":"stale-song","title":"Stale"}"#.utf8)
    )
    let writer = SongsSyncStore(rootDirectory: songsRoot)
    _ = try await writer.apply(
        SyncSongsDomain(
            status: .ready, position: "epoch.1", publicationId: 20,
            currentSeason: 9, totalCount: 1,
            manifestDigest: SongsSyncStore.manifestDigest(items: ["stale-song": staleItem]),
            reset: true, items: [staleItem], removed: []
        ),
        cursor: "s1.stale", etag: nil
    )

    let transport = SongsFallbackTransport()
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: SongsSyncStore(rootDirectory: songsRoot)
    )
    await session.loadSongsFromDisk()
    #expect(session.committedCatalogPayload?.isStale == true)

    await #expect(throws: FestivalAPIError.invalidPublication) {
        try await session.catalog(preferCommitted: false, forceLive: true)
    }
    #expect(session.publicationId == nil)
    #expect(session.committedCatalogPayload?.isStale == true)
}

