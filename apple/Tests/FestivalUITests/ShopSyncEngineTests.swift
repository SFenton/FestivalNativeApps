import CryptoKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

/// Scripted HTTP transport for ``ShopSyncEngine`` unit tests.
private actor ShopSyncScriptTransport: HTTPTransport {
    var syncHandler: (@Sendable (URL) async -> HTTPResult)?
    var legacyShopHandler: (@Sendable (URL) async -> HTTPResult)?
    private(set) var recordedURLs: [URL] = []

    func setHandlers(
        sync: (@Sendable (URL) async -> HTTPResult)? = nil,
        legacyShop: (@Sendable (URL) async -> HTTPResult)? = nil
    ) {
        if let sync { self.syncHandler = sync }
        if let legacyShop { self.legacyShopHandler = legacyShop }
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url else { throw FestivalAPIError.invalidResponse }
        recordedURLs.append(url)
        if url.path == "/api/publication" {
            let body = Data("""
            {"contractVersion":1,"publicationId":5,"publishedScrapeId":10,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8)
            return HTTPResult(status: 200, data: body)
        }
        if url.path == "/api/sync" {
            if let syncHandler { return await syncHandler(url) }
            return HTTPResult(status: 404, data: Data())
        }
        if url.path == "/api/shop" {
            if let legacyShopHandler { return await legacyShopHandler(url) }
            return HTTPResult(status: 404, data: Data())
        }
        return HTTPResult(status: 404, data: Data())
    }
}

@MainActor @Observable
private final class ShopTestConnectivity: SyncConnectivitySource {
    var state: SyncConnectivityState
    init(_ state: SyncConnectivityState) { self.state = state }
}

private func makeOffer(_ id: String, _ title: String, isNew: Bool = false) throws -> (SyncShopItem, [String: Any]) {
    let offer: [String: Any] = [
        "songId": id,
        "title": title,
        "artist": "Artist",
        "shopUrl": "https://www.fortnite.com/item-shop/jam-tracks/\(id)",
        "isNew": isNew,
        "leavingTomorrow": false,
    ]
    let data = try JSONSerialization.data(
        withJSONObject: offer, options: [.sortedKeys, .withoutEscapingSlashes]
    )
    let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return (SyncShopItem(songId: id, sha256: sha, offerJSON: data), offer)
}

private func makeShopSyncJSON(
    appVersion: String,
    publicationId: Int,
    position: String,
    cursor: String,
    reset: Bool,
    items: [(SyncShopItem, [String: Any])],
    removed: [String] = [],
    allItemsForDigest: [SyncShopItem]
) throws -> Data {
    let map = Dictionary(uniqueKeysWithValues: allItemsForDigest.map { ($0.songId, $0) })
    let digest = ShopSyncStore.manifestDigest(items: map)
    let wireItems: [[String: Any]] = items.map { pair in
        [
            "songId": pair.0.songId,
            "sha256": pair.0.sha256,
            "offer": pair.1,
        ]
    }
    let body: [String: Any] = [
        "syncVersion": 1,
        "appVersion": appVersion,
        "cursor": cursor,
        "domains": [
            "shop": [
                "schemaVersion": 1,
                "status": "ready",
                "position": position,
                "publicationId": publicationId,
                "totalCount": allItemsForDigest.count,
                "manifestDigest": digest,
                "lastUpdated": "2026-12-19T00:00:00Z",
                "reset": reset,
                "items": wireItems,
                "removed": removed,
            ]
        ],
    ]
    return try JSONSerialization.data(withJSONObject: body)
}

@Suite(.serialized)
struct ShopSyncEngineTests {
    @MainActor
    @Test func syncPersistsSnapshotAppliesDeltaUpdateAndServesOfflineBoot() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-shop-engine-\(UUID().uuidString)", isDirectory: true)
        let songsRoot = root.appendingPathComponent("Sync/Songs/v1", isDirectory: true)
        let shopRoot = root.appendingPathComponent("Sync/Shop/v1", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let s1 = try makeOffer("s1", "First Song")
        let sMistake = try makeOffer("s-mistake", "Accidental Song")
        let fullData = try makeShopSyncJSON(
            appVersion: appVersion, publicationId: 21, position: "21.1", cursor: "s1.cursor1",
            reset: true, items: [s1, sMistake],
            allItemsForDigest: [s1.0, sMistake.0]
        )

        let s1Updated = try makeOffer("s1", "First Song", isNew: true)
        let s2 = try makeOffer("s2", "Late Addition", isNew: true)
        let deltaData = try makeShopSyncJSON(
            appVersion: appVersion, publicationId: 21, position: "21.2", cursor: "s1.cursor2",
            reset: false, items: [s1Updated, s2], removed: ["s-mistake"],
            allItemsForDigest: [s1Updated.0, s2.0]
        )

        let transport = ShopSyncScriptTransport()
        await transport.setHandlers(sync: { url in
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let cursor = components?.queryItems?.first(where: { $0.name == "cursor" })?.value
            if cursor == "s1.cursor1" {
                return HTTPResult(
                    status: 200,
                    data: deltaData,
                    headers: [
                        "Content-Type": "application/json",
                        "X-FST-Publication-Id": "21",
                        "ETag": "\"e2\"",
                    ]
                )
            }
            return HTTPResult(
                status: 200,
                data: fullData,
                headers: [
                    "Content-Type": "application/json",
                    "X-FST-Publication-Id": "21",
                    "ETag": "\"e1\"",
                ]
            )
        })

        let client = try FestivalAPI(transport: transport)
        let connectivity = ShopTestConnectivity(.online)
        let session = FestivalSession(
            factory: { client },
            songsStore: SongsSyncStore(rootDirectory: songsRoot),
            shopStore: ShopSyncStore(rootDirectory: shopRoot),
            syncConnectivity: connectivity
        )
        let engine = ShopSyncEngine(session: session, sleep: { _ in })

        engine.sync(.launch)
        await engine.waitForInitialAttempt(timeout: .seconds(5))
        let firstRead = try #require(session.currentShop)
        #expect(Set(firstRead.shop.songs.map(\.songId)) == Set(["s1", "s-mistake"]))
        let revisionAfterFull = session.shopSyncRevision

        // Trigger a delta sync via a WebSocket "shop" hint to apply late add + accidental removal.
        let hint = SyncHint(
            seq: 1,
            publicationId: 21,
            positions: ["shop": try SyncPosition(rawValue: "21.2")],
            spreadMs: 0,
            isHello: false,
            changed: ["shop"]
        )
        engine.hint(hint)
        for _ in 0..<100 where session.shopSyncRevision == revisionAfterFull {
            try await Task.sleep(for: .milliseconds(10))
        }
        let secondRead = try #require(session.currentShop)
        #expect(Set(secondRead.shop.songs.map(\.songId)) == Set(["s1", "s2"]))
        #expect(session.shopSyncRevision > revisionAfterFull)

        // Cold relaunch while offline must serve the persisted Item Shop snapshot with ZERO network calls.
        let offlineTransport = ShopSyncScriptTransport()
        let offlineClient = try FestivalAPI(transport: offlineTransport)
        let offlineSession = FestivalSession(
            factory: { offlineClient },
            songsStore: SongsSyncStore(rootDirectory: songsRoot),
            shopStore: ShopSyncStore(rootDirectory: shopRoot),
            syncConnectivity: ShopTestConnectivity(.offline)
        )
        await offlineSession.loadShopFromDisk()
        let offlineShop = try await offlineSession.shop()
        #expect(Set(offlineShop.shop.songs.map(\.songId)) == Set(["s1", "s2"]))
        #expect(offlineShop.observedPublicationId == 21)
        #expect(offlineShop.isStale)
        #expect(await offlineTransport.recordedURLs.isEmpty)
        // Without a matching cold committed catalogue, publication-safe shopOffers stays paused (nil).
        #expect(offlineSession.shopOffers(forCatalogue: 21) == nil)
    }

    @MainActor
    @Test func legacyShopFallbackPersistsWhenSyncEndpointIsUnavailable() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-shop-legacy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyJSON = Data("""
        {"lastUpdated":"2026-12-19T00:00:00Z","count":1,"songs":[
          {"songId":"legacy-hit","title":"Legacy Hit","artist":"Artist","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/legacy-hit","isNew":true,"leavingTomorrow":false}
        ]}
        """.utf8)

        let transport = ShopSyncScriptTransport()
        await transport.setHandlers(
            sync: { _ in HTTPResult(status: 400, data: Data()) },
            legacyShop: { _ in HTTPResult(status: 200, data: legacyJSON, headers: ["X-FST-Publication-Id": "5"]) }
        )

        let client = try FestivalAPI(transport: transport)
        let session = FestivalSession(
            factory: { client },
            shopStore: ShopSyncStore(rootDirectory: root.appendingPathComponent("Sync/Shop/v1", isDirectory: true)),
            syncConnectivity: ShopTestConnectivity(.online)
        )
        let engine = ShopSyncEngine(session: session, sleep: { _ in })

        engine.sync(.launch)
        await engine.waitForInitialAttempt(timeout: .seconds(5))
        let shop = try await session.shop()
        #expect(shop.shop.songs.map(\.songId) == ["legacy-hit"])
        #expect(await transport.recordedURLs.contains { $0.path == "/api/shop" })
    }
}
