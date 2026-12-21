import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
#if os(macOS)
import AppKit
#endif

// MARK: - MAC.spec R2: Songs recovery integration

@MainActor
struct AKSongsSyncRecoveryTests {
    #if DEBUG
    /// A second window must not restart the first window's sync.
    @Test func repeatedWindowStartupFetchesOneLiveDeltaBeforeArtwork() async throws {
        let transport = AKRecoveryTransport(publication: 21, steps: [.ready(21, "launch", reset: true)])
        let session = try akRecoverySession(transport, store: SongsSyncStore())
        session.markVisibleArtworkDemanded()
        session.startSongsSync()
        session.startArtworkSync()
        session.startSongsSync()
        session.startArtworkSync()
        await session.songsSyncEngine.waitForInitialAttempt(timeout: .seconds(5))
        #expect(session.committedCatalogPayload?.catalog.songs.map(\.songId) == ["launch"])
        #expect(session.publicationId == 21)
        session.markVisibleArtworkSettled()
        #expect(await akRecoveryEventually { session.artworkSyncLaunchAdmitted })
        let reads = await transport.calls.filter { $0.path == "/api/sync" && $0.domains == "songs" }
        #expect(reads.count == 1)
    }

    /// The same launch path must keep Songs durable when new artwork writes are disabled.
    @Test func relaunchReadsStaleSongsWithAlbumArtSyncOff() async throws {
        let root = akRecoveryRoot()
        let suite = "fst.tests.launch.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root.bundle)
        }
        let origin = "http://127.0.0.1:9"
        func launch() -> FestivalSession {
            FestivalLaunch.makeSession(
                environment: ["FST_API_BASE_URL": origin, "FST_ARTWORK_DISK_ROOT": root.bundle.appendingPathComponent("Sync").path],
                anonymous: true, defaults: defaults, debugSelectedPlayer: nil, debugSelectedBand: nil
            )
        }
        defaults.set(false, forKey: ArtworkSettingsKey.syncEnabled.rawValue)
        let session = launch()
        #expect(try session.client().serviceOrigin.absoluteString == origin)
        #expect(session.liveConnection == nil)
        #expect(session.artwork.hasDiskStore)
        #expect(await !session.artwork.writesEnabled)
        #expect(await !session.syncStateStore.writesEnabled)
        try #require(await session.songsStore.rootDirectory == root.songs.standardizedFileURL)
        _ = try await session.songsStore.apply(
            akRecoveryDomain(20, items: [akRecoveryItem("local")], reset: true),
            cursor: "s1.local", etag: nil
        )
        await session.songsStore.flushPersistence()
        let next = launch()
        await next.loadSongsFromDisk()
        #expect(next.committedCatalogPayload?.catalog.songs.map(\.songId) == ["local"])
        #expect(next.committedCatalogPayload?.isStale == true)
        #expect(next.publicationId == nil)
        #expect(!FileManager.default.fileExists(atPath: root.bundle.appendingPathComponent("Sync/Artwork").path))
    }

    @Test func invalidFixtureCannotAttachTheProductionStores() async throws {
        let session = FestivalLaunch.makeSession(
            environment: ["FST_API_BASE_URL": "http://insecure.invalid"],
            anonymous: true, debugSelectedPlayer: nil, debugSelectedBand: nil
        )
        #expect(throws: FestivalAPIError.insecureBaseURL) { try session.client() }
        #expect(session.liveConnection == nil)
        #expect(!session.artwork.hasDiskStore)
        #expect(await session.syncStateStore.rootDirectory == nil)
        #expect(await session.songsStore.rootDirectory == nil)
    }
    #endif

    @Test func divergedDeltaClearsOnlySongsAndRetriesWithNoCursorOrETag() async throws {
        let root = akRecoveryRoot()
        defer { try? FileManager.default.removeItem(at: root.bundle) }
        let store = SongsSyncStore(rootDirectory: root.songs)
        let old = akRecoveryItem("old", title: "Old")
        _ = try await store.apply(
            akRecoveryDomain(20, items: [old], reset: true),
            cursor: "s1.old", etag: "\"old\""
        )
        let transport = AKRecoveryTransport(
            publication: 21,
            steps: [
                .ready(21, "bad", reset: false, digest: String(repeating: "0", count: 64)),
                .ready(21, "clean", reset: true),
            ]
        )
        let session = try akRecoverySession(transport, store: store)
        session.songsSyncEngine.sync(.launch)
        await session.songsSyncEngine.waitForInitialAttempt(timeout: .seconds(3))

        let calls = await transport.calls
        #expect(calls.filter { $0.path == "/api/sync" }.map(\.cursor) == ["s1.old", nil])
        #expect(calls.filter { $0.path == "/api/sync" }.map(\.etag) == ["\"old\"", nil])
        #expect(calls.filter { $0.path == "/api/sync" }.allSatisfy {
            $0.domains == "songs" && $0.expensive && $0.constrained
        })
        #expect(!calls.contains { $0.path == "/api/songs" })
        #expect(session.publicationId == 21)
        #expect(session.committedCatalogPayload?.catalog.songs.map(\.songId) == ["clean"])
        let snapshot = await store.snapshot()
        #expect(snapshot.cursor == "s1.2")
        #expect(snapshot.position == "epoch.21")
        #expect(snapshot.itemsBySongId["old"] == nil)
        #expect(FileManager.default.fileExists(
            atPath: root.songs.appendingPathComponent("snapshot.json").path
        ))
    }

    @Test func livePublicationRetainsRowsThroughMismatchedDeltasThenCommitsQuietly() async throws {
        let root = akRecoveryRoot()
        defer { try? FileManager.default.removeItem(at: root.bundle) }
        let transport = AKRecoveryTransport(
            publication: 21,
            steps: [
                .ready(21, "original", reset: true),
                .ready(20, "wrong-generation", reset: true),
                .ready(22, "replacement", reset: true),
                .ready(22, "quiet", reset: true),
            ]
        )
        let session = try akRecoverySession(
            transport, store: SongsSyncStore(rootDirectory: root.songs)
        )
        session.songsSyncEngine.sync(.launch)
        await session.songsSyncEngine.waitForInitialAttempt(timeout: .seconds(3))
        #expect(session.publicationId == 21)
        #expect(session.committedCatalogPayload?.catalog.songs.map(\.songId) == ["original"])

        await transport.advance(to: 22)
        _ = try await session.refreshPublication()
        #expect(session.pendingPublicationId == nil)
        #expect(session.publicationId == 22)
        #expect(session.publicationRevision == 1)
        #expect(session.committedCatalogPayload?.catalog.songs.map(\.songId) == ["replacement"])
        #expect(session.currentShop?.observedPublicationId == 22)
        #expect(session.firstRunSongPoolObservation == 22)
        #expect(await transport.calls.filter { $0.path == "/api/shop" }.count == 1)
        #expect(await transport.calls.filter { $0.path == "/api/songs" }.isEmpty)

        let revision = session.catalogRevision
        session.songsSyncEngine.sync(.pull)
        #expect(await akRecoveryEventually {
            session.committedCatalogPayload?.catalog.songs.first?.songId == "quiet"
        })
        #expect(session.publicationRevision == 1)
        #expect(session.catalogRevision == revision + 1)
        #expect(session.publicationId == 22)
        #expect(await transport.calls.filter { $0.path == "/api/sync" }.count == 4)
        #expect(await session.songsStore.snapshot().publicationId == 22)
    }

    @Test func sameCurrentDeltaCannotReplaceANewerPendingPublication() async throws {
        let root = akRecoveryRoot()
        defer { try? FileManager.default.removeItem(at: root.bundle) }
        let transport = AKRecoveryTransport(
            publication: 21,
            steps: [
                .ready(21, "original", reset: true),
                .ready(21, "wrong-generation", reset: true),
                .ready(22, "replacement", reset: true),
            ]
        )
        let gate = AKRecoveryGate()
        let session = try akRecoverySession(
            transport, store: SongsSyncStore(rootDirectory: root.songs), stagingGate: gate
        )
        session.songsSyncEngine.stagingTimeoutOverride = .milliseconds(150)
        session.songsSyncEngine.sync(.launch)
        await session.songsSyncEngine.waitForInitialAttempt(timeout: .seconds(3))
        await transport.advance(to: 22)
        let refresh = Task { @MainActor in try await session.refreshPublication() }
        #expect(await akRecoveryEventually { await transport.calls.filter { $0.path == "/api/sync" }.count >= 2 })
        await gate.open()
        _ = try await refresh.value

        #expect(session.publicationId == 22)
        #expect(session.pendingPublicationId == nil)
        #expect(session.publicationRevision == 1)
        #expect(session.committedCatalogPayload?.catalog.songs.first?.songId != "wrong-generation")
        #expect(["replacement", "legacy-22"].contains(
            session.committedCatalogPayload?.catalog.songs.first?.songId ?? ""
        ))
        #expect(await transport.calls.filter { $0.path == "/api/sync" }.count >= 2)
    }

    @Test func ledgerLagFallsBackToLegacyAndDoesNotAdvanceToUnprovenRows() async throws {
        let root = akRecoveryRoot()
        defer { try? FileManager.default.removeItem(at: root.bundle) }
        let transport = AKRecoveryTransport(
            publication: 30,
            steps: [.ready(29, "lagging", reset: true)],
            fallback: .ready(29, "lagging", reset: true),
            legacyPublication: 29
        )
        let session = try akRecoverySession(
            transport, store: SongsSyncStore(rootDirectory: root.songs)
        )
        try await session.observe(publicationId: 30)
        session.songsSyncEngine.sync(.launch)
        await session.songsSyncEngine.waitForInitialAttempt(timeout: .seconds(3))

        #expect(session.publicationId == 30)
        #expect(session.pendingPublicationId == nil)
        #expect(session.committedCatalogPayload == nil)
        #expect(await transport.calls.filter { $0.path == "/api/sync" }.count == 4)
        #expect(await transport.calls.filter { $0.path == "/api/songs" }.count == 2)
        #expect(await transport.calls.filter { $0.path == "/api/shop" }.isEmpty)
        #expect(await session.songsStore.snapshot().publicationId == 29)
    }

    @Test func legacyModeRechecksPublicationBeforeReadingAgainAndRecoversAfterAdvance() async throws {
        let root = akRecoveryRoot()
        defer { try? FileManager.default.removeItem(at: root.bundle) }
        let transport = AKRecoveryTransport(publication: 21, steps: [.status(404)])
        let session = try akRecoverySession(
            transport, store: SongsSyncStore(rootDirectory: root.songs)
        )
        session.songsSyncEngine.sync(.launch)
        await session.songsSyncEngine.waitForInitialAttempt(timeout: .seconds(3))
        #expect(session.songsSyncEngine.catalogMode == .legacySongs)
        #expect(session.committedCatalogPayload?.catalog.songs.map(\.songId) == ["legacy-21"])
        #expect(await transport.calls.filter { $0.path == "/api/sync" }.count == 1)
        #expect(await transport.calls.filter { $0.path == "/api/songs" }.count == 1)

        session.songsSyncEngine.sync(.hint)
        #expect(await akRecoveryEventually { await transport.calls.filter { $0.path == "/api/publication" }.count >= 2 })
        #expect(await transport.calls.filter { $0.path == "/api/songs" }.count == 1)
        await transport.advance(to: 22)
        session.songsSyncEngine.sync(.poll)
        #expect(await akRecoveryEventually {
            session.committedCatalogPayload?.catalog.songs.first?.songId == "legacy-22"
        })
        #expect(session.publicationId == 22)
        #expect(session.publicationRevision == 1)
        #expect(session.songsSyncEngine.catalogMode == .legacySongs)
        #expect(await transport.calls.filter { $0.path == "/api/sync" }.count == 1)
        #expect(await transport.calls.filter { $0.path == "/api/songs" }.count == 2)
        #expect(await session.songsStore.snapshot().publicationId == 22)
        await session.songsStore.flushPersistence()
    }

    @Test func failedHintRetriesAndStopsOnceItsTargetIsReached() async throws {
        let root = akRecoveryRoot()
        defer { try? FileManager.default.removeItem(at: root.bundle) }
        let transport = AKRecoveryTransport(
            publication: 21,
            steps: [.status(500), .ready(21, "recovered", reset: true)]
        )
        let session = try akRecoverySession(
            transport, store: SongsSyncStore(rootDirectory: root.songs)
        )
        let position = try SyncPosition(rawValue: "epoch.21")
        session.songsSyncEngine.hint(SyncHint(
            seq: 1, publicationId: 21, positions: ["songs": position],
            spreadMs: 30_000, isHello: false
        ))
        #expect(await akRecoveryEventually {
            session.committedCatalogPayload?.catalog.songs.first?.songId == "recovered"
        })
        #expect(session.songsSyncEngine.catalogMode == .live)
        #expect(session.publicationId == 21)
        #expect(await session.songsStore.snapshot().position == position.rawValue)
        #expect(await transport.calls.filter { $0.path == "/api/sync" }.count == 2)
        #expect(await transport.calls.filter { $0.path == "/api/songs" }.isEmpty)
    }

    @Test func coldDiskIsStaleUntilPublicationStagingCommitsMatchingSongsAndShop() async throws {
        let root = akRecoveryRoot()
        defer { try? FileManager.default.removeItem(at: root.bundle) }
        let writer = SongsSyncStore(rootDirectory: root.songs)
        _ = try await writer.apply(
            akRecoveryDomain(20, items: [akRecoveryItem("cold")], reset: true),
            cursor: "s1.cold", etag: nil
        )
        let transport = AKRecoveryTransport(publication: 21, fallback: .notModified)
        let session = try akRecoverySession(
            transport, store: SongsSyncStore(rootDirectory: root.songs)
        )
        await session.loadSongsFromDisk()
        #expect(session.publicationId == nil)
        #expect(session.committedCatalogPayload?.isStale == true)
        #expect(session.committedCatalogPayload?.catalog.songs.map(\.songId) == ["cold"])
        #expect(await transport.calls.isEmpty)

        try await session.observe(publicationId: 21)
        if let stage = session.publicationStageTask { await stage.value }
        #expect(session.publicationId == 21)
        #expect(session.pendingPublicationId == nil)
        #expect(session.committedCatalogPayload?.isStale == false)
        #expect(session.committedCatalogPayload?.catalog.songs.map(\.songId) == ["legacy-21"])
        #expect(session.currentShop?.observedPublicationId == 21)
        #expect(session.catalogRevision == 1)
        #expect(await transport.calls.filter { $0.path == "/api/songs" }.count == 1)
        #expect(await transport.calls.filter { $0.path == "/api/shop" }.count == 1)
    }

    @Test func stagingWaitersRejectOldTargetsAndCancelOnReplacementOrClear() async throws {
        let transport = AKRecoveryTransport(publication: 21, fallback: .notModified)
        let session = try akRecoverySession(transport)
        let engine = session.songsSyncEngine
        let old = try akRecoveryPayload(20, title: "Old")
        let current = try akRecoveryPayload(21, title: "Current")
        let first = Task { @MainActor in await engine.catalogForStaging(21) }
        #expect(await akRecoveryEventually { await transport.calls.contains { $0.path == "/api/sync" } })
        #expect(!engine.deliverCatalogForStaging(old))
        let second = Task { @MainActor in await engine.catalogForStaging(22) }
        #expect(await first.value == nil)
        #expect(await akRecoveryEventually { await transport.calls.filter { $0.path == "/api/sync" }.count >= 2 })
        #expect(!engine.deliverCatalogForStaging(current))
        engine.cancelForClear()
        #expect(await second.value == nil)

        let third = Task { @MainActor in await engine.catalogForStaging(22) }
        #expect(await akRecoveryEventually { await transport.calls.filter { $0.path == "/api/sync" }.count >= 3 })
        let next = try akRecoveryPayload(22, title: "Next")
        #expect(engine.deliverCatalogForStaging(next))
        #expect(await third.value?.catalog.songs.first?.title == "Next")
        #expect(!engine.deliverCatalogForStaging(current))
    }

    @Test func busyHintSocketFallsBackToPollingThenReconnectsAfterRetryAfter() async throws {
        let transport = AKRecoveryTransport(publication: 21, fallback: .notModified)
        let hints = AKRecoveryHints(steps: [.failure(429, retryAfter: 60), .hold])
        let gate = AKRecoveryGate()
        let connection = PublicationLiveConnection(
            socket: hints, legacySocket: AKRecoveryLegacySocket(), allowsLoopbackHints: true,
            sleep: { duration in
                if duration == .seconds(60) { await gate.wait() }
                else { try await Task.sleep(for: duration) }
            },
            randomUnit: { 0 }
        )
        let session = try akRecoverySession(transport, live: connection)
        let token = UUID()
        session.acquireLiveUpdates(token)
        #expect(await akRecoveryEventually { await transport.calls.contains { $0.path == "/api/publication" } })
        #expect(await akRecoveryEventually { await gate.entered })
        #expect(session.publicationId == 21)
        #expect(await hints.urls.count == 1)
        #expect(await hints.urls.first?.absoluteString == "ws://127.0.0.1:8765/api/sync/ws?v=1")

        await gate.open()
        #expect(await akRecoveryEventually { await hints.urls.count == 2 })
        session.releaseLiveUpdates(token)
        #expect(!connection.isRunning)
        #expect(await akRecoveryEventually { await hints.terminations == 1 })
    }

    @Test func unsupportedHintsUseLegacyPublicationAndLastDemandCancelsBothHosts() async throws {
        let transport = AKRecoveryTransport(publication: 21, fallback: .notModified)
        let hints = AKRecoveryHints(steps: [.unsupported])
        let legacy = AKRecoveryLegacySocket()
        let connection = PublicationLiveConnection(
            socket: hints, legacySocket: legacy, allowsLoopbackHints: true,
            sleep: { try await Task.sleep(for: $0) }, randomUnit: { 0 }
        )
        let session = try akRecoverySession(transport, live: connection)
        let first = UUID(), second = UUID()
        session.acquireLiveUpdates(first)
        session.acquireLiveUpdates(second)
        #expect(await akRecoveryEventually { await legacy.urls.count == 1 })
        #expect(await legacy.urls.first?.absoluteString == "ws://127.0.0.1:8765/api/ws?publicationId=21")
        session.releaseLiveUpdates(first)
        #expect(connection.isRunning)
        #expect(await legacy.terminations == 0)
        session.releaseLiveUpdates(second)
        #expect(!connection.isRunning)
        #expect(await akRecoveryEventually { await legacy.terminations == 1 })
        #expect(await hints.urls.count == 1)
    }

    #if os(macOS)
    @Test func inactiveVisibleMacHostKeepsDemandButHiddenHostCancelsAndReacquires() async throws {
        let transport = AKRecoveryTransport(publication: 21, fallback: .notModified)
        let socket = AKRecoveryLegacySocket()
        let connection = PublicationLiveConnection(
            socket: socket, sleep: { try await Task.sleep(for: $0) }
        )
        let session = try akRecoverySession(transport, live: connection)
        let controller = AKMainWindowController(model: MacAppModel(session: session, storage: nil),
                                                notificationCenter: NotificationCenter())
        defer { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
        controller.updateLiveDemand(visible: true, active: false)
        #expect(!connection.isRunning)
        controller.updateLiveDemand(visible: true, active: true)
        #expect(await akRecoveryEventually { await socket.urls.count == 1 })
        controller.updateLiveDemand(visible: true, active: false)
        #expect(connection.isRunning)
        #expect(await socket.terminations == 0)
        controller.updateLiveDemand(visible: false, active: false)
        #expect(!connection.isRunning)
        #expect(await akRecoveryEventually { await socket.terminations == 1 })
        controller.updateLiveDemand(visible: true, active: true)
        #expect(await akRecoveryEventually { await socket.urls.count == 2 })
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        #expect(!connection.isRunning)
        #expect(await akRecoveryEventually { await socket.terminations == 2 })
    }
    #endif
}

// MARK: - Deterministic fixtures

private struct AKRecoveryRoot {
    let bundle: URL
    var songs: URL { bundle.appendingPathComponent("Sync/Songs/v1", isDirectory: true) }
}

private func akRecoveryRoot() -> AKRecoveryRoot {
    AKRecoveryRoot(bundle: FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-ak-songs-recovery-\(UUID().uuidString)", isDirectory: true))
}

private func akRecoveryItem(_ id: String, title: String = "") -> SyncSongsItem {
    let title = title.isEmpty ? id : title
    return SyncSongsItem(
        songId: id, sha256: String(repeating: "a", count: 64),
        songJSON: Data("""
        {"artist":"Fixture","songId":"\(id)","title":"\(title)"}
        """.utf8)
    )
}

private func akRecoveryDomain(
    _ publication: Int, items: [SyncSongsItem], reset: Bool, digest: String? = nil
) -> SyncSongsDomain {
    SyncSongsDomain(
        status: .ready, position: "epoch.\(publication)", publicationId: publication,
        currentSeason: 9, totalCount: items.count,
        manifestDigest: digest ?? SongsSyncStore.manifestDigest(items: Dictionary(
            uniqueKeysWithValues: items.map { ($0.songId, $0) }
        )),
        reset: reset, items: items, removed: []
    )
}

private func akRecoveryPayload(_ publication: Int, title: String) throws -> CatalogPayload {
    let songs = try JSONDecoder().decode(SongsResponse.self, from: Data("""
    {"count":1,"songs":[{"artist":"Fixture","songId":"song","title":"\(title)"}]}
    """.utf8))
    return CatalogPayload(
        catalog: songs, publicationId: publication,
        observedPublicationId: publication, isStale: false
    )
}

@MainActor
private func akRecoverySession(
    _ transport: AKRecoveryTransport, store: SongsSyncStore? = nil,
    live: PublicationLiveConnection? = nil, stagingGate: AKRecoveryGate? = nil
) throws -> FestivalSession {
    let client = try FestivalAPI(
        baseURL: #require(URL(string: "http://127.0.0.1:8765")), transport: transport
    )
    let session = FestivalSession(factory: { client }, songsStore: store, liveConnection: live)
    session.songsSyncEngine = SongsSyncEngine(session: session, sleep: { duration in
        if duration == .milliseconds(150), let stagingGate {
            await stagingGate.wait()
        } else if duration == .seconds(120) {
            try await Task.sleep(for: duration)
        } else {
            try Task.checkCancellation()
            await Task.yield()
        }
    })
    session.songsSyncEngine.initialAttemptTimeoutOverride = .seconds(120)
    session.songsSyncEngine.stagingTimeoutOverride = .seconds(120)
    return session
}

@MainActor
private func akRecoveryEventually(
    _ condition: () async -> Bool
) async -> Bool {
    for _ in 0..<500 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}

private actor AKRecoveryTransport: HTTPTransport {
    enum Step: Sendable {
        case ready(Int, String, reset: Bool, digest: String? = nil)
        case status(Int)
        case notModified
    }

    struct Call: Sendable {
        let path: String
        let cursor: String?
        let etag: String?
        let domains: String?
        let expensive: Bool
        let constrained: Bool
    }

    private(set) var calls: [Call] = []
    private var publication: Int
    private var steps: [Step]
    private let fallback: Step
    private let legacyPublication: Int?

    init(
        publication: Int, steps: [Step] = [], fallback: Step = .status(404),
        legacyPublication: Int? = nil
    ) {
        self.publication = publication
        self.steps = steps
        self.fallback = fallback
        self.legacyPublication = legacyPublication
    }

    func advance(to publication: Int) { self.publication = publication }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, url.host == "127.0.0.1" else { throw FestivalAPIError.invalidResource }
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        calls.append(Call(
            path: path, cursor: query.first { $0.name == "cursor" }?.value,
            etag: request.value(forHTTPHeaderField: "If-None-Match"),
            domains: query.first { $0.name == "domains" }?.value,
            expensive: request.allowsExpensiveNetworkAccess,
            constrained: request.allowsConstrainedNetworkAccess
        ))
        let header = ["Content-Type": "application/json", "X-FST-Publication-Id": String(publication)]
        switch path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(publication),"publishedScrapeId":\(publication),
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8), headers: header)
        case "/api/sync":
            let step = steps.isEmpty ? fallback : steps.removeFirst()
            let index = calls.filter { $0.path == path }.count
            switch step {
            case let .ready(id, song, reset, digest):
                let item = akRecoveryItem(song)
                let domain = akRecoveryDomain(id, items: [item], reset: reset, digest: digest)
                let version = query.first { $0.name == "appVersion" }?.value ?? "0.1.0"
                let object: [String: Any] = [
                    "syncVersion": 1, "appVersion": version, "cursor": "s1.\(index)",
                    "domains": ["songs": [
                        "schemaVersion": 1, "status": "ready", "position": domain.position!,
                        "publicationId": id, "currentSeason": 9, "totalCount": domain.totalCount,
                        "manifestDigest": domain.manifestDigest, "reset": reset,
                        "items": [[
                            "songId": item.songId, "sha256": item.sha256,
                            "song": try JSONSerialization.jsonObject(with: item.songJSON),
                        ]],
                        "removed": [],
                    ]],
                ]
                return HTTPResult(
                    status: 200, data: try JSONSerialization.data(withJSONObject: object),
                    headers: ["Content-Type": "application/json", "ETag": "\"s\(index)\""]
                )
            case let .status(code):
                return HTTPResult(status: code, data: Data())
            case .notModified:
                return HTTPResult(status: 304, data: Data())
            }
        case "/api/songs":
            let id = legacyPublication ?? publication
            return HTTPResult(status: 200, data: Data("""
            {"count":1,"currentSeason":9,"songs":[
             {"songId":"legacy-\(id)","title":"Legacy \(id)","artist":"Fixture"}]}
            """.utf8), headers: ["Content-Type": "application/json", "X-FST-Publication-Id": String(id)])
        case "/api/shop":
            return HTTPResult(status: 200, data: Data(#"{"count":0,"songs":[]}"#.utf8), headers: header)
        default:
            return HTTPResult(status: 404, data: Data())
        }
    }
}

private actor AKRecoveryHints: SyncHintSocket {
    enum Step: Sendable {
        case failure(Int, retryAfter: TimeInterval)
        case unsupported
        case hold
    }

    private var steps: [Step]
    private(set) var urls: [URL] = []
    private(set) var terminations = 0

    init(steps: [Step]) { self.steps = steps }

    nonisolated func connect(to url: URL) -> AsyncThrowingStream<SyncHintSocketEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream<SyncHintSocketEvent, any Error>.makeStream()
        Task { await self.open(url, continuation: continuation) }
        return stream
    }

    private func open(_ url: URL, continuation: AsyncThrowingStream<SyncHintSocketEvent, any Error>.Continuation) {
        urls.append(url)
        let step = steps.isEmpty ? .hold : steps.removeFirst()
        switch step {
        case let .failure(status, retryAfter):
            continuation.finish(throwing: SyncHintSocketHTTPError(status: status, retryAfter: retryAfter))
        case .unsupported:
            continuation.yield(.unsupported)
            continuation.finish()
        case .hold:
            continuation.yield(.opened)
            continuation.onTermination = { [weak self] _ in
                Task { await self?.terminated() }
            }
        }
    }

    private func terminated() { terminations += 1 }
}

private actor AKRecoveryLegacySocket: PublicationLiveSocket {
    private(set) var urls: [URL] = []
    private(set) var terminations = 0

    nonisolated func connect(to url: URL) -> AsyncThrowingStream<PublicationSocketEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream<PublicationSocketEvent, any Error>.makeStream()
        Task { await self.open(url, continuation: continuation) }
        return stream
    }

    private func open(_ url: URL, continuation: AsyncThrowingStream<PublicationSocketEvent, any Error>.Continuation) {
        urls.append(url)
        continuation.yield(.opened)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.terminated() }
        }
    }

    private func terminated() { terminations += 1 }
}

private actor AKRecoveryGate {
    private(set) var entered = false
    private var opened = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        entered = true
        guard !opened else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        opened = true
        continuation?.resume()
        continuation = nil
    }
}
