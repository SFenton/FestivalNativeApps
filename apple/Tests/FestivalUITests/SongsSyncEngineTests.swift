import Foundation
import Observation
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
    #expect(session.songsSyncEngine.activity == .idle(lastCompleted: session.songsSyncEngine.lastCompleted))
}

@MainActor @Observable private final class SongsTestConnectivity: SyncConnectivitySource {
    var state: SyncConnectivityState
    init(_ state: SyncConnectivityState) { self.state = state }
}

private actor SongsFailureTransport: HTTPTransport {
    private(set) var reads = 0
    func send(_ request: URLRequest) async throws -> HTTPResult {
        reads += 1
        throw URLError(.notConnectedToInternet)
    }
    func count() -> Int { reads }
}

@Test @MainActor func songsSyncFailureAndCancellationAlwaysSettle() async throws {
    let transport = SongsFailureTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport)
    }, syncConnectivity: SongsTestConnectivity(.online))
    session.songsSyncEngine.syncNow()
    #expect(session.songsSyncEngine.activity == .syncing(nil))
    for _ in 0..<100 {
        if session.songsSyncEngine.activity == .failed { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.songsSyncEngine.activity == .failed)
    #expect(await transport.count() >= 1)
    session.songsSyncEngine.syncNow()
    session.songsSyncEngine.cancelForClear()
    #expect(session.songsSyncEngine.activity == .idle(lastCompleted: session.songsSyncEngine.lastCompleted))
}

@Test @MainActor func songsColdOfflineLaunchRecoversOnFirstOnlineTransition() async throws {
    let connectivity = SongsTestConnectivity(.offline)
    let transport = SongsFallbackTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport)
    }, syncConnectivity: connectivity)
    session.songsSyncEngine.start()
    for _ in 0..<100 {
        if session.songsSyncEngine.activity == .paused(.offline) { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.songsSyncEngine.activity == .paused(.offline))
    #expect(await transport.readCount() == 0)
    connectivity.state = .online
    for _ in 0..<150 {
        if session.committedCatalogPayload != nil,
           case .idle = session.songsSyncEngine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId == "fallback-song")
    #expect(await transport.readCount() == 1)
    #expect(session.songsSyncEngine.activity == .idle(lastCompleted: session.songsSyncEngine.lastCompleted))
}

@Test @MainActor func songsSyncNowFetchesLegacySongsDuringTenMinuteLegacyWindow() async throws {
    let transport = SongsFallbackTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport)
    }, syncConnectivity: SongsTestConnectivity(.online))
    session.songsSyncEngine.start()
    for _ in 0..<150 {
        if session.committedCatalogPayload != nil,
           session.songsSyncEngine.catalogMode == .legacySongs { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.songsSyncEngine.catalogMode == .legacySongs)
    #expect(await transport.readCount() == 1)

    session.songsSyncEngine.syncNow()
    for _ in 0..<150 {
        if await transport.readCount() >= 2,
           case .idle = session.songsSyncEngine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(await transport.readCount() == 2)
    #expect(session.songsSyncEngine.activity == .idle(lastCompleted: session.songsSyncEngine.lastCompleted))
}

private actor GatedSongsTransport: HTTPTransport {
    private var requestNumber = 0
    private var gates: [Int: CheckedContinuation<Void, Never>] = [:]
    private var started: Set<Int> = []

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
            requestNumber += 1
            let current = requestNumber
            started.insert(current)
            await withCheckedContinuation { continuation in
                gates[current] = continuation
            }
            let payload = """
            {
              "count": 1,
              "currentSeason": 9,
              "songs": [{
                "songId": "queued-\(current)",
                "title": "Queued \(current)",
                "artist": "Artist"
              }]
            }
            """
            return HTTPResult(
                status: 200,
                data: Data(payload.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                ]
            )
        default:
            return HTTPResult(status: 404, data: Data())
        }
    }

    func hasStarted(_ index: Int) -> Bool { started.contains(index) }
    func release(_ index: Int) { gates.removeValue(forKey: index)?.resume() }
    func count() -> Int { requestNumber }
}

@Test @MainActor func songsSyncNowQueuedBehindBackgroundPassStaysSyncingUntilManualFetchCompletes() async throws {
    let transport = GatedSongsTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!, transport: transport)
    }, syncConnectivity: SongsTestConnectivity(.online))
    session.songsSyncEngine.start()
    for _ in 0..<150 {
        if await transport.hasStarted(1) { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(await transport.hasStarted(1))

    session.songsSyncEngine.syncNow()
    #expect(session.songsSyncEngine.activity == .syncing(nil))

    await transport.release(1)
    for _ in 0..<150 {
        if await transport.hasStarted(2) { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(await transport.hasStarted(2))
    #expect(session.songsSyncEngine.activity == .syncing(nil))

    await transport.release(2)
    for _ in 0..<150 {
        if case .idle = session.songsSyncEngine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(await transport.count() == 2)
    #expect(session.songsSyncEngine.activity == .idle(lastCompleted: session.songsSyncEngine.lastCompleted))
}

@Test @MainActor func coldSongsConsumersShareOneLegacyCatalogueRead() async throws {
    let transport = SongsFallbackTransport()
    let session = FestivalSession(factory: {
        try FestivalAPI(
            baseURL: URL(string: "http://127.0.0.1:8765")!,
            transport: transport
        )
    })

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

@Test @MainActor func warmSnapshotBackgroundFailureReportsFailedActivity() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-warm-bg-fail-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)
    let item = SyncSongsItem(
        songId: "warm-song",
        sha256: String(repeating: "a", count: 64),
        songJSON: Data(#"{"artist":"Fixture","songId":"warm-song","title":"Warm"}"#.utf8)
    )
    let writer = SongsSyncStore(rootDirectory: songsRoot)
    _ = try await writer.apply(
        SyncSongsDomain(
            status: .ready, position: "epoch.1", publicationId: 20,
            currentSeason: 9, totalCount: 1,
            manifestDigest: SongsSyncStore.manifestDigest(items: ["warm-song": item]),
            reset: true, items: [item], removed: []
        ),
        cursor: "s1.warm", etag: nil
    )

    let transport = SongsFailureTransport()
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: SongsSyncStore(rootDirectory: songsRoot),
        syncConnectivity: SongsTestConnectivity(.online)
    )
    await session.loadSongsFromDisk()
    let engine = SongsSyncEngine(session: session, sleep: { duration in
        if duration >= .seconds(1) {
            try await Task.sleep(for: .seconds(60))
        }
    })
    engine.sync(.foreground)
    for _ in 0..<100 {
        if engine.activity == .failed { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(engine.activity == .failed)
    #expect(await transport.count() >= 1)
}

private actor DivergedUnavailableResetTransport: HTTPTransport {
    private(set) var syncCalls = 0

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.url?.path == "/api/sync" else {
            return HTTPResult(status: 404, data: Data())
        }
        syncCalls += 1
        if syncCalls == 1 {
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "syncVersion": 1,
                  "appVersion": "0.1.0",
                  "cursor": "s1.diverged",
                  "domains": {
                    "songs": {
                      "schemaVersion": 1,
                      "status": "ready",
                      "position": "epoch.2",
                      "publicationId": 21,
                      "currentSeason": 9,
                      "totalCount": 99,
                      "manifestDigest": "\(String(repeating: "c", count: 64))",
                      "reset": false,
                      "items": [{
                        "songId": "new-song",
                        "sha256": "\(String(repeating: "b", count: 64))",
                        "song": {"artist":"Fixture","songId":"new-song","title":"New"}
                      }],
                      "removed": []
                    }
                  }
                }
                """.utf8),
                headers: ["Content-Type": "application/json"]
            )
        }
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

    func count() -> Int { syncCalls }
}

private actor RetrySleepCounter {
    private(set) var count = 0
    func record() { count += 1 }
}

@Test @MainActor func divergedResetUnavailableReportsFailedAndSchedulesRetry() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-diverged-unavail-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)
    let item = SyncSongsItem(
        songId: "warm-song",
        sha256: String(repeating: "a", count: 64),
        songJSON: Data(#"{"artist":"Fixture","songId":"warm-song","title":"Warm"}"#.utf8)
    )
    let writer = SongsSyncStore(rootDirectory: songsRoot)
    _ = try await writer.apply(
        SyncSongsDomain(
            status: .ready, position: "epoch.1", publicationId: 20,
            currentSeason: 9, totalCount: 1,
            manifestDigest: SongsSyncStore.manifestDigest(items: ["warm-song": item]),
            reset: true, items: [item], removed: []
        ),
        cursor: "s1.warm", etag: nil
    )

    let transport = DivergedUnavailableResetTransport()
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: SongsSyncStore(rootDirectory: songsRoot),
        syncConnectivity: SongsTestConnectivity(.online)
    )
    await session.loadSongsFromDisk()
    let retrySleeps = RetrySleepCounter()
    let engine = SongsSyncEngine(session: session, sleep: { _ in
        await retrySleeps.record()
        try await Task.sleep(for: .seconds(60))
    })
    engine.sync(.launch)
    for _ in 0..<100 {
        if engine.activity == .failed, await retrySleeps.count > 0 { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(await transport.count() == 2)
    #expect(engine.activity == .failed)
    #expect(await retrySleeps.count >= 1)
    #expect(await session.songsStore.snapshot().totalCount == 0)
}

private actor RejectedRecoveryThen304Transport: HTTPTransport {
    private(set) var syncCalls = 0
    private(set) var notModifiedCalls = 0
    private var stagePhase: Int
    private let legacyReturnsOlderPub21: Bool
    private let shopServesOlderPub21: Bool

    init(
        legacyReturnsOlderPub21: Bool = false,
        startInLegacyMode: Bool = false,
        shopServesOlderPub21: Bool = false
    ) {
        self.legacyReturnsOlderPub21 = legacyReturnsOlderPub21
        self.shopServesOlderPub21 = shopServesOlderPub21
        self.stagePhase = startInLegacyMode ? -1 : 0
    }

    func advanceToPub22Rejected() { stagePhase = 1 }
    func failSyncWith404() { stagePhase = -1 }
    func enablePub22Accept() { stagePhase = 2 }
    func count() -> Int { syncCalls }
    func notModifiedCount() -> Int { notModifiedCalls }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            let pub = stagePhase >= 2 ? 22 : 21
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "contractVersion": 1,
                  "publicationId": \(pub),
                  "publishedScrapeId": \(pub),
                  "readyForPinning": true,
                  "pinningEnabled": true,
                  "unreadySurfaces": []
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": String(pub),
                ]
            )
        case "/api/shop":
            if stagePhase >= 2 {
                return HTTPResult(
                    status: 200,
                    data: Data(#"{"count":0,"songs":[]}"#.utf8),
                    headers: [
                        "Content-Type": "application/json",
                        "X-FST-Publication-Id": "22",
                    ]
                )
            }
            guard shopServesOlderPub21 else { return HTTPResult(status: 500, data: Data()) }
            return HTTPResult(
                status: 200,
                data: Data(#"{"count":0,"songs":[]}"#.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                ]
            )
        case "/api/songs":
            guard legacyReturnsOlderPub21 else {
                return HTTPResult(status: 500, data: Data())
            }
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "count": 1,
                  "currentSeason": 9,
                  "songs": [{
                    "songId": "old-song",
                    "title": "Old",
                    "artist": "Fixture"
                  }]
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                ]
            )
        case "/api/sync":
            syncCalls += 1
            if stagePhase < 0 {
                return HTTPResult(status: 404, data: Data())
            }
            if stagePhase == 0 {
                let item = SyncSongsItem(
                    songId: "old-song",
                    sha256: String(repeating: "a", count: 64),
                    songJSON: Data(#"{"artist":"Fixture","songId":"old-song","title":"Old"}"#.utf8)
                )
                let digest = SongsSyncStore.manifestDigest(items: ["old-song": item])
                return HTTPResult(
                    status: 200,
                    data: Data("""
                    {
                      "syncVersion": 1,
                      "appVersion": "0.1.0",
                      "cursor": "s1.pub21",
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
                            "songId": "old-song",
                            "sha256": "\(item.sha256)",
                            "song": {"artist":"Fixture","songId":"old-song","title":"Old"}
                          }],
                          "removed": []
                        }
                      }
                    }
                    """.utf8),
                    headers: [
                        "Content-Type": "application/json",
                        "ETag": "\"etag-21\"",
                    ]
                )
            }
            if request.value(forHTTPHeaderField: "If-None-Match") == "\"etag-22\"" {
                notModifiedCalls += 1
                return HTTPResult(status: 304, data: Data())
            }
            let item = SyncSongsItem(
                songId: "next-song",
                sha256: String(repeating: "c", count: 64),
                songJSON: Data(#"{"artist":"Fixture","songId":"next-song","title":"Next"}"#.utf8)
            )
            let digest = SongsSyncStore.manifestDigest(items: ["next-song": item])
            return HTTPResult(
                status: 200,
                data: Data("""
                {
                  "syncVersion": 1,
                  "appVersion": "0.1.0",
                  "cursor": "s1.pub22",
                  "domains": {
                    "songs": {
                      "schemaVersion": 1,
                      "status": "ready",
                      "position": "epoch.2",
                      "publicationId": 22,
                      "currentSeason": 9,
                      "totalCount": 1,
                      "manifestDigest": "\(digest)",
                      "reset": true,
                      "items": [{
                        "songId": "next-song",
                        "sha256": "\(item.sha256)",
                        "song": {"artist":"Fixture","songId":"next-song","title":"Next"}
                      }],
                      "removed": []
                    }
                  }
                }
                """.utf8),
                headers: [
                    "Content-Type": "application/json",
                    "ETag": "\"etag-22\"",
                ]
            )
        default:
            return HTTPResult(status: 404, data: Data())
        }
    }
}

@Test @MainActor func rejectedSavedSnapshotRetriesAndCommitsOnSubsequent304() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-rejected-304-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)

    let transport = RejectedRecoveryThen304Transport()
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: SongsSyncStore(rootDirectory: songsRoot),
        syncConnectivity: SongsTestConnectivity(.online)
    )
    let retrySleeps = RetrySleepCounter()
    let engine = SongsSyncEngine(session: session, sleep: { duration in
        if duration == .milliseconds(250) {
            await retrySleeps.record()
            try await Task.sleep(for: .seconds(60))
        }
    })

    // Seed an initial non-stale pub 21 catalogue.
    engine.sync(.launch)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.observedPublicationId == 21,
           case .idle = engine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.committedCatalogPayload?.isStale == false)
    #expect(session.committedCatalogPayload?.observedPublicationId == 21)

    // Advance to pub 22 while staging fails (/api/shop 500): persists pub 22, marks failed, and schedules retry.
    await transport.advanceToPub22Rejected()
    engine.sync(.pull)
    for _ in 0..<100 {
        if engine.activity == .failed, await retrySleeps.count >= 1 { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(engine.activity == .failed)
    #expect(await retrySleeps.count >= 1)
    #expect(session.committedCatalogPayload?.observedPublicationId == 21)

    // Follow-up 304 while older non-stale pub 21 is still committed must NOT settle; it fails and reschedules retry.
    let priorRetries = await retrySleeps.count
    engine.sync(.pull)
    for _ in 0..<100 {
        if engine.activity == .failed, await retrySleeps.count > priorRetries { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(engine.activity == .failed)
    #expect(await retrySleeps.count > priorRetries)

    // Once staging succeeds, a 304 commits the saved pub 22 snapshot and settles to idle.
    await transport.enablePub22Accept()
    engine.sync(.pull)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.catalog.songs.first?.songId == "next-song",
           case .idle = engine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId == "next-song")
    #expect(session.committedCatalogPayload?.observedPublicationId == 22)
    #expect(engine.activity == .idle(lastCompleted: engine.lastCompleted))
}

@Test @MainActor func rejectedSavedSnapshotWithOlderLegacyFallbackFailsAndRetries() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-rejected-legacy-older-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)

    let transport = RejectedRecoveryThen304Transport(legacyReturnsOlderPub21: true)
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: SongsSyncStore(rootDirectory: songsRoot),
        syncConnectivity: SongsTestConnectivity(.online)
    )
    let retrySleeps = RetrySleepCounter()
    let engine = SongsSyncEngine(session: session, sleep: { duration in
        if duration == .milliseconds(250) {
            await retrySleeps.record()
            try await Task.sleep(for: .seconds(60))
        }
    })

    // Seed pub 21.
    engine.sync(.launch)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.observedPublicationId == 21,
           case .idle = engine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.committedCatalogPayload?.observedPublicationId == 21)

    // Advance to pub 22 while staging fails and legacy /api/songs still serves older pub 21:
    // must NOT treat older pub 21 as acceptance of pub 22; must fail and schedule retry.
    await transport.advanceToPub22Rejected()
    engine.sync(.pull)
    for _ in 0..<100 {
        if engine.activity == .failed, await retrySleeps.count >= 1 { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(engine.activity == .failed)
    #expect(await retrySleeps.count >= 1)
    #expect(session.committedCatalogPayload?.observedPublicationId == 21)

    // Once staging succeeds, a 304 commits saved pub 22 and settles to idle.
    await transport.enablePub22Accept()
    engine.sync(.pull)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.catalog.songs.first?.songId == "next-song",
           case .idle = engine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId == "next-song")
    #expect(session.committedCatalogPayload?.observedPublicationId == 22)
    #expect(engine.activity == .idle(lastCompleted: engine.lastCompleted))
}

private actor CoalesceRetryGate {
    private var remainingPasses: Int
    private(set) var parkedCount = 0
    private var released = false

    init(allowInitialPasses: Int) {
        self.remainingPasses = allowInitialPasses
    }

    func enterCoalesce() -> Bool {
        if released || remainingPasses > 0 {
            if remainingPasses > 0 { remainingPasses -= 1 }
            return true
        }
        parkedCount += 1
        return false
    }

    func isReleased() -> Bool { released }
    func release() { released = true }
}

@Test @MainActor func legacyModeProbeRejectionPreservesSavedSnapshotAndRetriesWithoutLegacyShortcut() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-legacy-probe-reject-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)

    let transport = RejectedRecoveryThen304Transport(
        legacyReturnsOlderPub21: true,
        startInLegacyMode: true
    )
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: SongsSyncStore(rootDirectory: songsRoot),
        syncConnectivity: SongsTestConnectivity(.online)
    )
    // Pass 1: .publication probe; Pass 2: first scheduled .hint retry; Pass 3+: park until released.
    let gate = CoalesceRetryGate(allowInitialPasses: 2)
    defer { Task { await gate.release() } }
    let engine = SongsSyncEngine(session: session, sleep: { duration in
        if duration == .milliseconds(250) {
            if !(await gate.enterCoalesce()) {
                let deadline = ContinuousClock.now + .seconds(10)
                while !(await gate.isReleased()) {
                    guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
                    try await Task.sleep(for: .milliseconds(5))
                }
            }
        }
    })

    // Cold launch hits 404 on /api/sync and settles in legacy mode on pub 21.
    engine.sync(.launch)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.observedPublicationId == 21,
           engine.catalogMode == .legacySongs,
           case .idle = engine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(engine.catalogMode == .legacySongs)
    #expect(session.committedCatalogPayload?.observedPublicationId == 21)

    // /api/sync comes online with pub 22 while staging fails and legacy /api/songs still serves pub 21.
    // A .publication probe persists pub 22, leaves legacy mode, does NOT overwrite pub 22 with legacy pub 21,
    // and its scheduled .hint retry hits /api/sync (304) instead of settling via the legacy shortcut.
    await transport.advanceToPub22Rejected()
    engine.sync(.publication)
    for _ in 0..<200 {
        if await gate.parkedCount >= 1, engine.activity == .failed { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(engine.catalogMode == .live)
    #expect(engine.activity == .failed)
    #expect(await session.songsStore.snapshot().publicationId == 22)
    // Pass 1 produces 3 ledger-lag 304s; the scheduled .hint retry (Pass 2) must hit /api/sync
    // again instead of settling via the legacy shortcut, adding 4 more 304s before Pass 3 parks.
    #expect(await transport.notModifiedCount() >= 7)
    #expect(session.committedCatalogPayload?.observedPublicationId == 21)

    // Release the parked scheduled .hint retry once staging succeeds: it commits saved pub 22 and settles.
    await transport.enablePub22Accept()
    await gate.release()
    for _ in 0..<200 {
        if session.committedCatalogPayload?.catalog.songs.first?.songId == "next-song",
           case .idle = engine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId == "next-song")
    #expect(session.committedCatalogPayload?.observedPublicationId == 22)
    #expect(engine.activity == .idle(lastCompleted: engine.lastCompleted))
}

@Test @MainActor func pendingSavedSnapshotSurvives404RetryWithOlderLegacyCatalogue() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-pending-404-legacy-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)

    let transport = RejectedRecoveryThen304Transport(legacyReturnsOlderPub21: true)
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: SongsSyncStore(rootDirectory: songsRoot),
        syncConnectivity: SongsTestConnectivity(.online)
    )
    let retrySleeps = RetrySleepCounter()
    let engine = SongsSyncEngine(session: session, sleep: { duration in
        if duration == .milliseconds(250) {
            await retrySleeps.record()
            try await Task.sleep(for: .seconds(60))
        }
    })

    // Seed non-stale pub 21.
    engine.sync(.launch)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.observedPublicationId == 21,
           case .idle = engine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.committedCatalogPayload?.observedPublicationId == 21)

    // Persist pub 22 while staging fails and legacy /api/songs still serves older pub 21.
    await transport.advanceToPub22Rejected()
    engine.sync(.pull)
    for _ in 0..<100 {
        if engine.activity == .failed, await retrySleeps.count >= 1 { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(await session.songsStore.snapshot().publicationId == 22)

    // A retry hits 404 on /api/sync while /api/songs still serves older pub 21:
    // must keep saved pub 22 intact, stay out of legacy mode, remain failed, and reschedule retry.
    let priorRetries = await retrySleeps.count
    await transport.failSyncWith404()
    engine.sync(.pull)
    for _ in 0..<100 {
        if engine.activity == .failed, await retrySleeps.count > priorRetries { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(engine.catalogMode == .live)
    #expect(engine.activity == .failed)
    #expect(await retrySleeps.count > priorRetries)
    #expect(await session.songsStore.snapshot().publicationId == 22)
    #expect(session.committedCatalogPayload?.observedPublicationId == 21)

    // Once /api/sync recovers (304) and staging succeeds, saved pub 22 commits and settles.
    await transport.enablePub22Accept()
    engine.sync(.pull)
    for _ in 0..<100 {
        if session.committedCatalogPayload?.catalog.songs.first?.songId == "next-song",
           case .idle = engine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId == "next-song")
    #expect(session.committedCatalogPayload?.observedPublicationId == 22)
    #expect(engine.activity == .idle(lastCompleted: engine.lastCompleted))
}

@Test @MainActor func restartedPendingDiskSnapshotSurvives404WithOlderLegacyCatalogue() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-restart-404-legacy-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let songsRoot = syncRoot.appendingPathComponent("Songs/v1", isDirectory: true)

    // Pre-populate disk with a newer pub 22 snapshot (as if saved before app termination).
    let item = SyncSongsItem(
        songId: "next-song",
        sha256: String(repeating: "c", count: 64),
        songJSON: Data(#"{"artist":"Fixture","songId":"next-song","title":"Next"}"#.utf8)
    )
    let digest = SongsSyncStore.manifestDigest(items: ["next-song": item])
    let seededStore = SongsSyncStore(rootDirectory: songsRoot)
    _ = try await seededStore.apply(
        SyncSongsDomain(
            schemaVersion: 1,
            status: .ready,
            position: "epoch.2",
            publicationId: 22,
            currentSeason: 9,
            totalCount: 1,
            manifestDigest: digest,
            reset: true,
            items: [item],
            removed: []
        ),
        cursor: "s1.pub22",
        etag: "\"etag-22\""
    )

    // Cold restart: fresh FestivalSession + SongsSyncEngine (pendingSavedSnapshot == false).
    // /api/sync returns 404 while /api/songs and /api/shop serve older pub 21.
    let transport = RejectedRecoveryThen304Transport(
        legacyReturnsOlderPub21: true,
        startInLegacyMode: true,
        shopServesOlderPub21: true
    )
    let session = FestivalSession(
        factory: {
            try FestivalAPI(
                baseURL: URL(string: "http://127.0.0.1:8765")!,
                transport: transport
            )
        },
        songsStore: SongsSyncStore(rootDirectory: songsRoot),
        syncConnectivity: SongsTestConnectivity(.online)
    )
    // Pass 1: first scheduled .hint retry after launch 404; Pass 2+: park until released.
    let gate = CoalesceRetryGate(allowInitialPasses: 1)
    defer { Task { await gate.release() } }
    let engine = SongsSyncEngine(session: session, sleep: { duration in
        if duration == .milliseconds(250) {
            if !(await gate.enterCoalesce()) {
                let deadline = ContinuousClock.now + .seconds(10)
                while !(await gate.isReleased()) {
                    guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
                    try await Task.sleep(for: .milliseconds(5))
                }
            }
        }
    })

    await session.loadSongsFromDisk()
    #expect(session.committedCatalogPayload?.isStale == true)
    #expect(await session.songsStore.snapshot().publicationId == 22)

    // Launch hits 404 -> legacy returns older pub 21. Must NOT enter legacy mode or overwrite pub 22;
    // the scheduled .hint retry must hit /api/sync again instead of settling via legacy shortcut.
    engine.sync(.launch)
    for _ in 0..<200 {
        if await gate.parkedCount >= 1, engine.activity == .failed { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(engine.catalogMode != .legacySongs)
    #expect(engine.activity == .failed)
    #expect(session.committedCatalogPayload?.observedPublicationId == 21)
    #expect(session.committedCatalogPayload?.isStale == false)
    #expect(await session.songsStore.snapshot().publicationId == 22)
    #expect(await transport.count() >= 2)

    // Once /api/sync recovers (304) and staging succeeds, releasing the retry commits pub 22 and settles.
    await transport.enablePub22Accept()
    await gate.release()
    for _ in 0..<200 {
        if session.committedCatalogPayload?.catalog.songs.first?.songId == "next-song",
           session.committedCatalogPayload?.isStale == false,
           case .idle = engine.activity { break }
        try? await Task.sleep(for: .milliseconds(10))
    }
    #expect(session.committedCatalogPayload?.catalog.songs.first?.songId == "next-song")
    #expect(session.committedCatalogPayload?.observedPublicationId == 22)
    #expect(session.committedCatalogPayload?.isStale == false)
    #expect(engine.activity == .idle(lastCompleted: engine.lastCompleted))
}
