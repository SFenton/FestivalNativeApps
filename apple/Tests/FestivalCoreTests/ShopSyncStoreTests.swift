import CryptoKit
import Foundation
import Testing
@testable import FestivalCore

/// Focused unit tests for ``ShopSyncStore`` snapshot persistence, delta sync mutations
/// (late additions, accidental removals, flag flips, metadata edits, empty shop),
/// legacy fallback persistence, and ``SongShopPublicationPolicy/matchesRetained``.
struct ShopSyncStoreTests {
    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-shop-sync-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Sync/Shop/v1", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func item(
        id: String,
        title: String,
        artist: String = "Artist",
        year: Int? = 2024,
        isNew: Bool = false,
        leavingTomorrow: Bool = false
    ) throws -> SyncShopItem {
        var obj: [String: Any] = [
            "songId": id,
            "title": title,
            "artist": artist,
            "albumArt": "/images/\(id).jpg",
            "shopUrl": "https://www.fortnite.com/item-shop/jam-tracks/\(id)",
            "isNew": isNew,
            "leavingTomorrow": leavingTomorrow,
        ]
        if let year { obj["year"] = year }
        let data = try JSONSerialization.data(
            withJSONObject: obj,
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return SyncShopItem(songId: id, sha256: sha, offerJSON: data)
    }

    private static func digest(_ items: [SyncShopItem]) -> String {
        let map = Dictionary(uniqueKeysWithValues: items.map { ($0.songId, $0) })
        return ShopSyncStore.manifestDigest(items: map)
    }

    @Test func snapshotPersistsReloadsAndMatchesDigest() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }

        let store = ShopSyncStore(rootDirectory: dir)
        let alpha = try Self.item(id: "alpha", title: "Alpha Song", isNew: true)
        let beta = try Self.item(id: "beta", title: "Beta Song", leavingTomorrow: true)
        let domain = SyncShopDomain(
            status: .ready,
            position: "42.1",
            publicationId: 42,
            totalCount: 2,
            manifestDigest: Self.digest([beta, alpha]),
            lastUpdated: "2026-12-19T00:00:00Z",
            reset: true,
            items: [beta, alpha],
            removed: []
        )

        let payload = try await store.apply(domain, cursor: "c1", etag: "\"e1\"")
        #expect(payload.publicationId == 42)
        #expect(payload.observedPublicationId == 42)
        #expect(payload.shop.count == 2)
        #expect(payload.shop.songs.map(\.songId) == ["beta", "alpha"])
        #expect(!payload.isStale)

        let reloaded = ShopSyncStore(rootDirectory: dir)
        let cold = try #require(try await reloaded.loadFromDisk())
        #expect(cold.observedPublicationId == 42)
        #expect(cold.publicationId == nil)
        #expect(cold.isStale)
        #expect(cold.shop.songs.map(\.songId) == ["beta", "alpha"])
    }

    @Test func deltaAppliesLateAdditionAccidentalRemovalFlagFlipAndMetadataEdit() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }

        let store = ShopSyncStore(rootDirectory: dir)
        let keep = try Self.item(id: "keep", title: "Original Title", isNew: true, leavingTomorrow: false)
        let accidental = try Self.item(id: "accidental", title: "Added By Mistake")
        let initial = SyncShopDomain(
            status: .ready,
            position: "10.1",
            publicationId: 10,
            totalCount: 2,
            manifestDigest: Self.digest([keep, accidental]),
            lastUpdated: "2026-12-19T00:00:00Z",
            reset: true,
            items: [keep, accidental],
            removed: []
        )
        _ = try await store.apply(initial, cursor: "c1", etag: "\"e1\"")

        // Service update within the same publication: remove accidental song, add late song,
        // flip flags and fix title/artist metadata on kept song.
        let updatedKeep = try Self.item(
            id: "keep", title: "Fixed Title", artist: "Fixed Artist",
            year: 2025, isNew: false, leavingTomorrow: true
        )
        let lateAdd = try Self.item(id: "late-add", title: "Late Addition", isNew: true)
        let delta = SyncShopDomain(
            status: .ready,
            position: "10.2",
            publicationId: 10,
            totalCount: 2,
            manifestDigest: Self.digest([updatedKeep, lateAdd]),
            lastUpdated: "2026-12-19T01:00:00Z",
            reset: false,
            items: [updatedKeep, lateAdd],
            removed: ["accidental"]
        )
        let payload = try await store.apply(delta, cursor: "c2", etag: "\"e2\"")
        #expect(payload.shop.count == 2)
        #expect(Set(payload.shop.songs.map(\.songId)) == Set(["keep", "late-add"]))
        let kept = try #require(payload.shop.songs.first { $0.songId == "keep" })
        #expect(kept.title == "Fixed Title")
        #expect(kept.artist == "Fixed Artist")
        #expect(kept.year == 2025)
        #expect(kept.isNew == false)
        #expect(kept.leavingTomorrow == true)
        #expect(payload.shop.songs.contains { $0.songId == "late-add" })
        #expect(!payload.shop.songs.contains { $0.songId == "accidental" })
    }

    @Test func emptyShopCommitsAsValidatedEmptyAndDivergedDeltaRejects() async throws {
        let store = ShopSyncStore(rootDirectory: nil)
        let empty = SyncShopDomain(
            status: .ready,
            position: "12.1",
            publicationId: 12,
            totalCount: 0,
            manifestDigest: Self.digest([]),
            lastUpdated: "2026-12-19T02:00:00Z",
            reset: true,
            items: [],
            removed: []
        )
        let payload = try await store.apply(empty, cursor: "c1", etag: "\"e1\"")
        #expect(payload.shop.count == 0)
        #expect(payload.shop.songs.isEmpty)

        // A delta whose totalCount/manifestDigest disagrees with the base throws .diverged.
        let badItem = try Self.item(id: "s1", title: "S1")
        let diverged = SyncShopDomain(
            status: .ready,
            position: "12.2",
            publicationId: 12,
            totalCount: 2,
            manifestDigest: Self.digest([badItem]),
            lastUpdated: "2026-12-19T03:00:00Z",
            reset: false,
            items: [badItem],
            removed: []
        )
        await #expect(throws: ShopSyncStoreError.diverged) {
            _ = try await store.apply(diverged, cursor: "c2", etag: "\"e2\"")
        }
    }

    @Test func legacyPersistenceClearAndRetainedPolicyWork() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }

        let store = ShopSyncStore(rootDirectory: dir)
        let raw = Data("""
        {"lastUpdated":"2026-12-19T00:00:00Z","count":1,"songs":[
          {"songId":"legacy-1","title":"Legacy","artist":"Artist","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/legacy-1","isNew":true,"leavingTomorrow":false}
        ]}
        """.utf8)
        let response = try JSONDecoder().decode(ShopResponse.self, from: raw)
        let payload = ShopPayload(
            shop: response,
            sortedSongs: response.sortedSongs(),
            publicationId: 7,
            observedPublicationId: 7,
            isStale: false
        )
        try await store.persistLegacy(rawData: raw, payload: payload)
        await store.flushPersistence()
        let saved = try #require(try await store.shopPayload())
        #expect(saved.shop.songs.map(\.songId) == ["legacy-1"])

        #expect(SongShopPublicationPolicy.matchesRetained(
            catalogue: 7, shop: 7, current: 7, committedCatalogue: 7, sourceIsLocal: false
        ))
        #expect(!SongShopPublicationPolicy.matchesRetained(
            catalogue: 8, shop: 7, current: 8, committedCatalogue: 8, sourceIsLocal: false
        ))
        #expect(SongShopPublicationPolicy.matchesRetained(
            catalogue: 7, shop: 7, current: nil, committedCatalogue: 7, sourceIsLocal: true
        ))

        let cleared = await store.clear()
        #expect(cleared)
        let afterClear = await store.snapshot()
        #expect(!afterClear.hasCommittedSnapshot)
    }
}
