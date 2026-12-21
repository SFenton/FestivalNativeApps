import CryptoKit
import Foundation
import Testing
@testable import FestivalCore

// MARK: - Fixtures

private struct MacStorageFixture {
    let parent: URL
    var sync: URL { parent.appendingPathComponent("Sync", isDirectory: true) }
    var artwork: URL { sync.appendingPathComponent("Artwork/v2", isDirectory: true) }
    var songs: URL { sync.appendingPathComponent("Songs/v1", isDirectory: true) }

    init() {
        parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-mac-storage-\(UUID().uuidString)", isDirectory: true)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: parent)
    }

    func url(_ name: String) -> URL {
        URL(string: "http://127.0.0.1:8765/__fixture__/art/\(name).png")!
    }

    func image() throws -> Data {
        try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
        ))
    }

    func variant(_ artwork: Data, marker: String) -> Data {
        func crc(_ bytes: [UInt8]) -> UInt32 {
            var value = UInt32.max
            for byte in bytes {
                value ^= UInt32(byte)
                for _ in 0..<8 {
                    value = (value >> 1) ^ (0xedb8_8320 * (value & 1))
                }
            }
            return value ^ UInt32.max
        }
        func append(_ value: UInt32, to data: inout Data) {
            let bigEndian = value.bigEndian
            withUnsafeBytes(of: bigEndian) { data.append(contentsOf: $0) }
        }

        let type = Array("tEXt".utf8)
        let text = Array("Comment\u{0}\(marker)".utf8)
        var result = Data(artwork.dropLast(12))
        append(UInt32(text.count), to: &result)
        result.append(contentsOf: type)
        result.append(contentsOf: text)
        append(crc(type + text), to: &result)
        result.append(artwork.suffix(12))
        return result
    }

    func sha(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func song(_ id: String, title: String? = nil, seed: String = "a") -> SyncSongsItem {
        let title = title ?? id
        return SyncSongsItem(
            songId: id, sha256: String(repeating: seed, count: 64),
            songJSON: Data(
                "{\"songId\":\"\(id)\",\"title\":\"\(title)\",\"artist\":\"Fixture\"}".utf8
            )
        )
    }

    func domain(
        _ items: [SyncSongsItem], publication: Int = 10, position: String = "epoch.1",
        reset: Bool = true, removed: [String] = []
    ) -> SyncSongsDomain {
        let indexed = Dictionary(uniqueKeysWithValues: items.map { ($0.songId, $0) })
        return SyncSongsDomain(
            status: .ready, position: position, publicationId: publication,
            currentSeason: 15, totalCount: items.count,
            manifestDigest: SongsSyncStore.manifestDigest(items: indexed),
            reset: reset, items: items, removed: removed
        )
    }
}

private actor MacStorageTransport: HTTPTransport {
    private let data: Data
    private(set) var requests: [URLRequest] = []

    init(_ data: Data) { self.data = data }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        requests.append(request)
        return HTTPResult(status: 200, data: data, headers: [
            "Content-Type": "image/png", "Content-Length": "\(data.count)",
        ])
    }
}

/// Make a source appear present after it has been removed so the clear fallback is deterministic.
private final class MacStorageClearFailureManager: FileManager, @unchecked Sendable {
    private let source: URL

    init(source: URL) {
        self.source = source
        super.init()
    }

    override func fileExists(atPath path: String) -> Bool {
        path == source.path || super.fileExists(atPath: path)
    }

    override func removeItem(at URL: URL) throws {
        if URL.path == source.path { throw CocoaError(.fileWriteNoPermission) }
        try super.removeItem(at: URL)
    }
}

// MARK: - Artwork recovery and publication

@Test func macStorageArtworkColdCacheReadsLocalWithoutNetworkOrWrites() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let data = try fixture.image()
    let sha = fixture.sha(data)
    let direct = fixture.url("local-first")
    let alias = fixture.url("same-raw")
    let missing = fixture.url("missing")
    let writer = ArtworkDiskStore(rootDirectory: fixture.artwork, startupHygiene: .manual)
    try await writer.store(
        data, for: direct, raw: "same.png", etag: nil, lastModified: nil, contentType: "image/png"
    )
    await writer.flush()
    let manifest = fixture.artwork.appendingPathComponent("manifest.json")
    let persisted = try Data(contentsOf: manifest)

    let disk = ArtworkDiskStore(
        rootDirectory: fixture.artwork, writesEnabled: false, startupHygiene: .manual
    )
    let transport = MacStorageTransport(Data("network".utf8))
    let gate = ArtworkNetworkGate.open()
    gate.update(
        pathKnown: true, pathSatisfied: false, constrained: true,
        expensive: false, lowPower: true, sceneActive: false
    )
    let cache = ArtworkCache(transport: transport, diskStore: disk, networkGate: gate, writesEnabled: false)

    #expect(cache.mayContainCached(url: direct))
    #expect(cache.mayContainCached(sha256: sha))
    #expect(await cache.cachedURLs(in: [direct, missing]) == [direct])
    #expect(await cache.cachedSHAs(in: [sha, String(repeating: "f", count: 64)]) == [sha])
    #expect(await cache.cachedReferences(in: [
        ArtworkSyncReference(url: alias, raw: "same.png"),
        ArtworkSyncReference(url: missing, raw: "missing.png"),
    ]) == [alias])
    #expect(await cache.isCached(direct))
    #expect(await cache.isCached(sha256: sha))
    #expect(await cache.seededPaths() == ["same.png"])

    let first = try await cache.load(direct, raw: "same.png")
    #expect(first.source == .disk && !first.fromMemory && first.data == data)
    let memory = try await cache.load(direct, allowNetwork: false)
    #expect(memory.source == .memory && memory.fromMemory && memory.data == data)
    let shaHit = try await cache.load(alias, allowNetwork: false, expectedSHA256: sha)
    #expect(shaHit.source == .disk && shaHit.data == data)
    await #expect(throws: FestivalAPIError.artworkNotCached) {
        try await cache.load(missing, allowNetwork: false)
    }
    await #expect(throws: FestivalAPIError.artworkNetworkBlocked) {
        try await cache.load(missing)
    }
    await #expect(throws: FestivalAPIError.artworkNetworkBlocked) {
        try await cache.ensureCached(missing)
    }
    try await cache.storeSyncObject(data, item: SyncArtworkItem(
        songId: "ignored", raw: "ignored.png", sha256: sha,
        bytes: Int64(data.count), contentType: "image/png"
    ), contentType: "image/png")
    await cache.removeSyncObject(sha256: sha)
    await cache.markShown(raw: "ignored.png")
    #expect(await cache.isCached(sha256: sha))
    #expect(await transport.requests.isEmpty)
    #expect(try Data(contentsOf: manifest) == persisted)
}

@Test func macStorageArtworkCorruptRootResetsOnlyWhenWritable() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let manifest = fixture.artwork.appendingPathComponent("manifest.json")
    let sentinel = fixture.artwork.appendingPathComponent("objects/keep")
    try FileManager.default.createDirectory(
        at: sentinel.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    let corrupt = Data(#"{"version":99,"entries":{}}"#.utf8)
    try corrupt.write(to: manifest)
    try Data("keep".utf8).write(to: sentinel)

    let readOnly = ArtworkDiskStore(
        rootDirectory: fixture.artwork, writesEnabled: false, startupHygiene: .manual
    )
    #expect(await readOnly.manifestLoadState == .corrupt)
    #expect(!(await readOnly.writesEnabled))
    await readOnly.setWritesEnabled(true)
    #expect(!(await readOnly.writesEnabled))
    #expect(try Data(contentsOf: manifest) == corrupt)
    #expect(FileManager.default.fileExists(atPath: sentinel.path))

    let writable = ArtworkDiskStore(rootDirectory: fixture.artwork, startupHygiene: .manual)
    #expect(await writable.manifestLoadState == .corrupt)
    #expect(await writable.writesEnabled)
    #expect(await writable.usage().count == 0)
    #expect(!FileManager.default.fileExists(atPath: sentinel.path))
    let data = try fixture.image()
    let url = fixture.url("after-corruption")
    try await writable.store(
        data, for: url, raw: "after-corruption.png", etag: nil, lastModified: nil,
        contentType: "image/png"
    )
    await writable.flush()
    let reopened = ArtworkDiskStore(rootDirectory: fixture.artwork, startupHygiene: .manual)
    #expect(await reopened.manifestLoadState == .loaded)
    #expect(await reopened.load(url) == data)
}

@Test func macStorageArtworkPublicationReconcilesRawAndPreservesShop() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let data = try fixture.image()
    let other = fixture.variant(data, marker: "new")
    let shopData = fixture.variant(data, marker: "shop")
    let oldSHA = fixture.sha(data)
    let newSHA = fixture.sha(other)
    #expect(oldSHA != newSHA)
    let oldURL = fixture.url("old")
    let shopURL = fixture.url("shop")
    let disk = ArtworkDiskStore(rootDirectory: fixture.artwork, startupHygiene: .manual)
    try await disk.store(
        data, for: oldURL, raw: "changed.png", etag: nil, lastModified: nil,
        contentType: "image/png"
    )
    try await disk.store(
        shopData, for: shopURL, raw: "shop.png", etag: nil, lastModified: nil,
        contentType: "image/png"
    )
    await disk.retain(urls: [oldURL, shopURL], rawByURL: [oldURL: "renamed.png"])
    #expect(await disk.cachedReferences(in: [
        ArtworkSyncReference(url: fixture.url("alias"), raw: "renamed.png"),
        ArtworkSyncReference(url: fixture.url("old-alias"), raw: "changed.png"),
    ]) == [fixture.url("alias")])

    try await disk.store(
        other, sha256: newSHA, raw: "renamed.png", contentType: "image/png"
    )
    let evicted = await disk.reconcileWithSync(
        referencedShas: [newSHA], syncedRaws: ["renamed.png"], pruneUnreferenced: false
    )
    #expect(evicted == ["renamed.png"])
    #expect(await disk.load(oldURL) == nil)
    #expect(await disk.load(sha256: oldSHA) == nil)
    #expect(await disk.load(sha256: newSHA) == other)
    #expect(await disk.load(shopURL) == shopData)
    #expect(await disk.cachedReferences(in: [
        ArtworkSyncReference(url: oldURL, raw: "renamed.png")
    ]) == [oldURL])

    let pruned = await disk.reconcileWithSync(
        referencedShas: [newSHA], syncedRaws: [], pruneUnreferenced: true
    )
    #expect(pruned.isEmpty)
    #expect(await disk.load(shopURL) == shopData)
    #expect(await disk.usage().count == 2)
}

@Test func macStorageArtworkMissingObjectsPruneMemoryWithoutChangingDisabledManifest() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let data = try fixture.image()
    let sha = fixture.sha(data)
    let url = fixture.url("missing-object")
    let writer = ArtworkDiskStore(rootDirectory: fixture.artwork, startupHygiene: .manual)
    try await writer.store(
        data, for: url, raw: "missing.png", etag: nil, lastModified: nil, contentType: "image/png"
    )
    await writer.flush()
    let manifest = fixture.artwork.appendingPathComponent("manifest.json")
    let object = fixture.artwork.appendingPathComponent("objects/\(sha).img")
    let saved = try Data(contentsOf: manifest)
    try Data("wrong size".utf8).write(to: object)

    let reader = ArtworkDiskStore(
        rootDirectory: fixture.artwork, writesEnabled: false, startupHygiene: .manual
    )
    #expect(await reader.cachedURLs(in: [url]).isEmpty)
    #expect(await reader.load(sha256: sha) == nil)
    #expect(await reader.cachedSHAs(in: [sha]).isEmpty)
    #expect(await reader.usage().count == 0)
    #expect(try Data(contentsOf: manifest) == saved)
    #expect(try Data(contentsOf: object) == Data("wrong size".utf8))
    try data.write(to: object)
    let reopened = ArtworkDiskStore(rootDirectory: fixture.artwork, startupHygiene: .manual)
    #expect(await reopened.load(url) == data)
    try FileManager.default.removeItem(at: object)
    #expect(!(await reopened.contains(url)))
    #expect(!FileManager.default.fileExists(atPath: object.path))
    #expect(await reopened.usage().count == 0)
}

@Test func macStorageArtworkCacheOnlyFetchAndScopedMemoryEviction() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let data = try fixture.image()
    let transport = MacStorageTransport(data)
    let disk = ArtworkDiskStore(
        rootDirectory: fixture.artwork, writesEnabled: false, startupHygiene: .manual
    )
    let cache = ArtworkCache(transport: transport, diskStore: disk, writesEnabled: false)
    let first = fixture.url("first")
    let second = fixture.url("second")
    _ = try await cache.load(first, raw: "first.png")
    _ = try await cache.load(second, raw: "second.png")
    #expect(await cache.storageSnapshot() == .init(bytes: 0, count: 0, generation: 0))
    #expect(await cache.retainedRecency == [first, second])
    #expect(!(await cache.isCached(first)))
    #expect(await cache.promoteMemoryToDisk([]) == .none)
    #expect(await cache.reconcileWithSync(
        referencedShas: [], syncedRaws: ["first.png"], pruneUnreferenced: true
    ).isEmpty)

    await cache.removeSyncObject(sha256: fixture.sha(data), raws: [first.lastPathComponent])
    await #expect(throws: FestivalAPIError.artworkNotCached) {
        try await cache.load(first, allowNetwork: false)
    }
    #expect((try await cache.load(second, allowNetwork: false)).source == .memory)
    await cache.retain(urls: [])
    #expect(await cache.retainedRecency.isEmpty)
    #expect(await transport.requests.count == 2)
    #expect(await cache.storageUsage().count == 0)
    #expect(await cache.clearSyncedArtwork())
}

@Test func macStorageArtworkSHAStoreAndLegacyRemovalKeepEquivalentBytes() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let data = try fixture.image()
    let sha = fixture.sha(data)
    let direct = fixture.url("legacy")
    let disk = ArtworkDiskStore(rootDirectory: fixture.artwork, startupHygiene: .manual)
    let cache = ArtworkCache(transport: MacStorageTransport(data), diskStore: disk)
    try await disk.store(
        data, for: direct, raw: "legacy.png", etag: nil, lastModified: nil, contentType: "image/png"
    )
    let item = SyncArtworkItem(
        songId: "song", raw: "legacy.png", sha256: sha,
        bytes: Int64(data.count), contentType: "image/png"
    )
    try await cache.storeSyncObject(data, item: item, contentType: "image/png")
    await cache.removeLegacyURL(direct)
    #expect(await disk.load(direct) == nil)
    #expect(await disk.load(sha256: sha) == data)
    #expect(await disk.usage().count == 1)
    await cache.markShown(raw: "legacy.png")
    #expect(await cache.seededPaths(maximumCount: 1) == ["legacy.png"])
    #expect(await cache.seededPaths(maximumCount: 0).isEmpty)
    await cache.clearMemory()
    #expect(await cache.isCached(sha256: sha))
    #expect(await cache.clearSyncedArtwork())
    #expect(!(await cache.isCached(sha256: sha)))
    #expect(await cache.storageSnapshot() == .init(bytes: 0, count: 0, generation: 1))
}

@Test func macStorageArtworkBareCacheNeverInventsDurableState() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let data = try fixture.image()
    let transport = MacStorageTransport(data)
    let cache = ArtworkCache(transport: transport)
    let url = fixture.url("memory-only")
    let payload = try await cache.load(url, raw: "memory-only.png")
    #expect(payload.source == .network && !cache.hasDiskStore)
    #expect(await cache.cachedURLs(in: [url]).isEmpty)
    #expect(await cache.cachedSHAs(in: [fixture.sha(data)]).isEmpty)
    #expect(await cache.cachedReferences(in: [ArtworkSyncReference(url: url, raw: "memory-only.png")]).isEmpty)
    #expect(!(await cache.isCached(url)))
    #expect(!(await cache.isCached(sha256: fixture.sha(data))))
    #expect(await cache.storageUsage().count == 0)
    #expect(await cache.seededPaths().isEmpty)
    #expect(await cache.storageUsageUpdates() == nil)
    #expect(await cache.storageSnapshotUpdates() == nil)
    #expect(await cache.clearSyncedArtwork())
    await #expect(throws: FestivalAPIError.artworkNotCached) {
        try await cache.load(url, allowNetwork: false)
    }
}

// MARK: - Songs recovery and publication

@Test func macStorageSongsCorruptionNeverObservesPublicationBeforeLiveReplacement() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let item = fixture.song("valid")
    let store = SongsSyncStore(rootDirectory: fixture.songs)
    try await store.apply(fixture.domain([item]), cursor: "old.cursor", etag: "\"old\"")
    var good = await store.snapshot()
    var wrongVersion = good
    wrongVersion.formatVersion = 2
    var wrongDigest = good
    wrongDigest.manifestDigest = String(repeating: "0", count: 64)
    var wrongCount = good
    wrongCount.totalCount = 2
    let badItem = fixture.song("valid", title: "")
    good.itemsBySongId = [badItem.songId: badItem]
    good.manifestDigest = SongsSyncStore.manifestDigest(items: good.itemsBySongId)
    let corruptions = [
        Data("not-json".utf8),
        try JSONEncoder().encode(wrongVersion),
        try JSONEncoder().encode(wrongDigest),
        try JSONEncoder().encode(wrongCount),
        try JSONEncoder().encode(good),
    ]
    let file = fixture.songs.appendingPathComponent("snapshot.json")
    for corrupt in corruptions {
        try corrupt.write(to: file)
        let reader = SongsSyncStore(rootDirectory: fixture.songs)
        #expect(try await reader.loadFromDisk() == nil)
        #expect(try await reader.catalogPayload() == nil)
        #expect(await reader.snapshot().publicationId == 0)
        #expect(try Data(contentsOf: file) == corrupt)
    }
    let reader = SongsSyncStore(rootDirectory: fixture.songs)
    let replacement = fixture.song("replacement", seed: "b")
    let live = try await reader.apply(
        fixture.domain([replacement], publication: 11), cursor: "live.cursor", etag: "\"live\""
    )
    #expect(!live.isStale && live.publicationId == 11)
    #expect(live.catalog.songs.map(\.songId) == ["replacement"])
    #expect(try await reader.loadFromDisk() == nil)
    let reopened = SongsSyncStore(rootDirectory: fixture.songs)
    let stale = try #require(try await reopened.loadFromDisk())
    #expect(stale.isStale && stale.publicationId == nil && stale.observedPublicationId == 11)
    #expect(stale.catalog.songs.map(\.songId) == ["replacement"])
}

@Test func macStorageSongsSamePublicationDeltaPreservesOrderAndRejectsDivergence() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let store = SongsSyncStore(rootDirectory: fixture.songs)
    let first = fixture.song("first")
    let second = fixture.song("second", seed: "b")
    let third = fixture.song("third", seed: "c")
    let updated = fixture.song("second", title: "Updated", seed: "d")
    let initial = try await store.apply(
        fixture.domain([first, second]), cursor: "initial", etag: "\"initial\""
    )
    #expect(initial.catalog.songs.map(\.songId) == ["first", "second"])
    let snapshot = await store.snapshot()
    let invalid = SyncSongsDomain(
        status: .ready, position: "epoch.2", publicationId: 10, currentSeason: 15,
        totalCount: 1, manifestDigest: String(repeating: "f", count: 64),
        reset: false, items: [third], removed: []
    )
    await #expect(throws: SongsSyncStoreError.diverged) {
        try await store.apply(invalid, cursor: "bad", etag: nil)
    }
    #expect(await store.snapshot() == snapshot)
    let removed = fixture.domain(
        [updated, third], position: "epoch.3", reset: false, removed: ["first"]
    )
    let delta = try await store.apply(removed, cursor: "delta", etag: "\"delta\"")
    #expect(delta.catalog.songs.map(\.songId) == ["second", "third"])
    #expect(delta.catalog.songs.first?.title == "Updated")
    #expect(delta.publicationId == 10 && delta.observedPublicationId == 10)
    let current = try #require(try await store.catalogPayload())
    #expect(current == delta)
    let reopened = SongsSyncStore(rootDirectory: fixture.songs)
    let stale = try #require(try await reopened.loadFromDisk())
    #expect(stale.catalog.songs.map(\.songId) == ["second", "third"])
    #expect(stale.isStale && stale.publicationId == nil && stale.observedPublicationId == 10)
    let live = try await reopened.apply(
        fixture.domain([updated, third], position: "epoch.4"), cursor: "live", etag: nil
    )
    #expect(!live.isStale && live.publicationId == 10)
    #expect(try await reopened.catalogPayload() == live)
}

@Test func macStorageSongsInvalidLiveInputsCannotReplaceDiskState() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let store = SongsSyncStore(rootDirectory: fixture.songs)
    let valid = fixture.song("valid")
    try await store.apply(fixture.domain([valid]), cursor: "valid", etag: "\"valid\"")
    let snapshot = await store.snapshot()
    let file = fixture.songs.appendingPathComponent("snapshot.json")
    let bytes = try Data(contentsOf: file)
    let unavailable = SyncSongsDomain(
        status: .unavailable, position: nil, publicationId: nil, currentSeason: nil,
        totalCount: 0, manifestDigest: "", reset: false, items: [], removed: []
    )
    let badPosition = fixture.domain([valid], position: "invalid")
    let emptyTitle = fixture.domain([fixture.song("invalid", title: "")], publication: 11)
    await #expect(throws: FestivalAPIError.invalidResponse) {
        try await store.apply(unavailable, cursor: "unavailable", etag: nil)
    }
    await #expect(throws: FestivalAPIError.invalidResponse) {
        try await store.apply(badPosition, cursor: "position", etag: nil)
    }
    await #expect(throws: FestivalAPIError.invalidCatalogue) {
        try await store.apply(emptyTitle, cursor: "title", etag: nil)
    }
    #expect(await store.snapshot() == snapshot)
    #expect(try Data(contentsOf: file) == bytes)
    #expect(try await store.catalogPayload()?.publicationId == 10)
}

@Test func macStorageSongsLegacyInvalidEnvelopeAndCardinalityAreRejected() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let store = SongsSyncStore(rootDirectory: fixture.songs)
    let valid = fixture.song("existing")
    try await store.apply(fixture.domain([valid]), cursor: "existing", etag: nil)
    let snapshot = await store.snapshot()
    let file = fixture.songs.appendingPathComponent("snapshot.json")
    let bytes = try Data(contentsOf: file)
    let raw = Data(#"{"count":1,"songs":[{"songId":"legacy","title":"Legacy","artist":"Fixture"}]}"#.utf8)
    let decoded = try JSONDecoder().decode(SongsResponse.self, from: raw)
    let payload = CatalogPayload(catalog: decoded, publicationId: 20, observedPublicationId: 20, isStale: false)
    await #expect(throws: FestivalAPIError.invalidCatalogue) {
        try await store.persistLegacy(rawData: Data("[]".utf8), payload: payload)
    }
    await #expect(throws: FestivalAPIError.invalidCatalogue) {
        try await store.persistLegacy(rawData: Data(#"{"songs":[{"title":"Missing ID"}]}"#.utf8), payload: payload)
    }
    await #expect(throws: FestivalAPIError.invalidCatalogue) {
        try await store.persistLegacy(
            rawData: Data(#"{"songs":[{"songId":"legacy","title":"Legacy","artist":"Fixture"},{"songId":"other","title":"Other","artist":"Fixture"}]}"#.utf8),
            payload: payload
        )
    }
    #expect(await store.snapshot() == snapshot)
    #expect(try Data(contentsOf: file) == bytes)
    let bare = SongsSyncStore()
    #expect(await bare.clear())
    #expect(try await bare.loadFromDisk() == nil)
}

// MARK: - Scoped clear failures

@Test func macStorageArtworkClearFailureResetsMemoryButPreservesSiblingSongs() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let data = try fixture.image()
    let sha = fixture.sha(data)
    let writer = ArtworkDiskStore(rootDirectory: fixture.artwork, startupHygiene: .manual)
    try await writer.store(data, sha256: sha, raw: "failure.png", contentType: "image/png")
    await writer.flush()
    let sibling = fixture.songs.appendingPathComponent("sentinel")
    try FileManager.default.createDirectory(
        at: sibling.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try Data("songs".utf8).write(to: sibling)
    let source = fixture.artwork.deletingLastPathComponent()
    let manager = MacStorageClearFailureManager(source: source)
    let disk = ArtworkDiskStore(
        rootDirectory: fixture.artwork, fileManager: manager, startupHygiene: .manual
    )
    #expect(await disk.usage().count == 1)
    try FileManager.default.removeItem(at: source)
    #expect(!(await disk.clearArtwork()))
    #expect(await disk.storageSnapshot() == .init(bytes: 0, count: 0, generation: 1))
    #expect(!(disk.mayContain(sha256: sha)))
    #expect(try Data(contentsOf: sibling) == Data("songs".utf8))
}

@Test func macStorageSongsClearFallbackFailureKeepsSnapshotAndSiblingArtwork() async throws {
    let fixture = MacStorageFixture()
    defer { fixture.cleanup() }
    let writer = SongsSyncStore(rootDirectory: fixture.songs)
    let item = fixture.song("retained")
    try await writer.apply(fixture.domain([item]), cursor: "retained", etag: nil)
    let sibling = fixture.artwork.appendingPathComponent("sentinel")
    try FileManager.default.createDirectory(
        at: sibling.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try Data("artwork".utf8).write(to: sibling)
    let source = fixture.songs.deletingLastPathComponent()
    let manager = MacStorageClearFailureManager(source: source)
    let store = SongsSyncStore(rootDirectory: fixture.songs, fileManager: manager)
    let snapshot = await store.snapshot()
    try FileManager.default.removeItem(at: source)
    #expect(!(await store.clear()))
    #expect(await store.snapshot() == snapshot)
    #expect(try await store.loadFromDisk()?.isStale == true)
    #expect(try Data(contentsOf: sibling) == Data("artwork".utf8))
}
