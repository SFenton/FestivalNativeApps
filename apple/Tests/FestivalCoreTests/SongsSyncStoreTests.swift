import Darwin
import Foundation
import Testing
@testable import FestivalCore

private func songsSyncItem(_ id: String, sha seed: Character = "a") -> SyncSongsItem {
    SyncSongsItem(
        songId: id,
        sha256: String(repeating: String(seed), count: 64),
        songJSON: Data(
            "{\"songId\":\"\(id)\",\"title\":\"\(id)\",\"artist\":\"Fixture\"}".utf8
        )
    )
}

private func songsDomain(
    _ items: [SyncSongsItem], publicationId: Int = 10
) -> SyncSongsDomain {
    let indexed = Dictionary(uniqueKeysWithValues: items.map { ($0.songId, $0) })
    return SyncSongsDomain(
        status: .ready, position: "epoch.2", publicationId: publicationId,
        currentSeason: 15, totalCount: items.count,
        manifestDigest: SongsSyncStore.manifestDigest(items: indexed),
        reset: true, items: items, removed: []
    )
}

@Test func songsSyncStorePersistsAtomicSnapshotAndReloadsItStale() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-songs-sync-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let root = syncRoot
        .appendingPathComponent("Songs", isDirectory: true)
        .appendingPathComponent("v1", isDirectory: true)
    let items = [songsSyncItem("song-2"), songsSyncItem("song-1", sha: "b")]
    let store = SongsSyncStore(rootDirectory: root)

    let payload = try await store.apply(
        songsDomain(items), cursor: "s1.cursor", etag: "\"etag\""
    )
    #expect(payload.catalog.songs.map(\.songId) == ["song-2", "song-1"])
    #expect(await store.snapshot().cursor == "s1.cursor")
    #expect(FileManager.default.fileExists(
        atPath: root.appendingPathComponent("snapshot.json").path
    ))

    let reopened = SongsSyncStore(rootDirectory: root)
    let disk = try #require(try await reopened.loadFromDisk())
    #expect(disk.isStale)
    #expect(disk.publicationId == nil)
    #expect(disk.observedPublicationId == 10)
}

@Test func songsSyncStoreRejectsDigestDivergenceWithoutMutation() async throws {
    let store = SongsSyncStore()
    let original = songsDomain([songsSyncItem("kept")])
    _ = try await store.apply(original, cursor: "s1.old", etag: nil)
    let divergent = SyncSongsDomain(
        status: .ready, position: "epoch.3", publicationId: 10,
        currentSeason: 15, totalCount: 1,
        manifestDigest: String(repeating: "f", count: 64),
        reset: true, items: [songsSyncItem("replacement")], removed: []
    )

    await #expect(throws: SongsSyncStoreError.diverged) {
        try await store.apply(divergent, cursor: "s1.bad", etag: nil)
    }
    #expect(await store.snapshot().cursor == "s1.old")
    #expect(await store.snapshot().itemsBySongId.keys.contains("kept"))
}

@Test func songsSyncStoreClearLeavesSiblingArtworkRoot() async throws {
    let bundle = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-songs-clear-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: bundle) }
    let sync = bundle.appendingPathComponent("Sync")
    let songs = sync.appendingPathComponent("Songs/v1")
    let artwork = sync.appendingPathComponent("Artwork/v2")
    try FileManager.default.createDirectory(
        at: artwork, withIntermediateDirectories: true
    )
    try Data("sentinel".utf8).write(to: artwork.appendingPathComponent("kept"))
    let store = SongsSyncStore(rootDirectory: songs)
    _ = try await store.apply(
        songsDomain([songsSyncItem("song-1")]), cursor: "s1.cursor", etag: nil
    )

    let cleared = await store.clear()

    #expect(cleared)
    #expect(!FileManager.default.fileExists(atPath: sync.appendingPathComponent("Songs").path))
    #expect(FileManager.default.fileExists(atPath: artwork.appendingPathComponent("kept").path))
}

@Test func songsSyncStorePersistsLegacyPayloadAndReloadsItStale() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-songs-legacy-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let root = syncRoot
        .appendingPathComponent("Songs", isDirectory: true)
        .appendingPathComponent("v1", isDirectory: true)
    let raw = Data("""
    {
      "count": 1,
      "currentSeason": 11,
      "songs": [{
        "songId": "legacy-track",
        "title": "Legacy Track",
        "artist": "Fixture"
      }]
    }
    """.utf8)
    let decoded = try JSONDecoder().decode(SongsResponse.self, from: raw)
    let payload = CatalogPayload(
        catalog: decoded, publicationId: 33, observedPublicationId: 33, isStale: false
    )
    let store = SongsSyncStore(rootDirectory: root)
    try await store.persistLegacy(rawData: raw, payload: payload)
    await store.flushPersistence()

    let reopened = SongsSyncStore(rootDirectory: root)
    let disk = try #require(try await reopened.loadFromDisk())
    #expect(disk.isStale)
    #expect(disk.publicationId == nil)
    #expect(disk.observedPublicationId == 33)
    #expect(disk.catalog.songs.map(\.songId) == ["legacy-track"])
    #expect(await reopened.snapshot().cursor == nil)
}

@Test func songsSyncStoreClearRespectsExclusiveSyncLeaseAndReportsFailure() async throws {
    let bundle = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-songs-lease-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: bundle) }
    let songs = bundle.appendingPathComponent("Sync/Songs/v1")
    let store = SongsSyncStore(rootDirectory: songs)
    _ = try await store.apply(
        songsDomain([songsSyncItem("song-1")]), cursor: "s1.cursor", etag: nil
    )

    let exclusive = try #require(SyncRootLease.open(directory: bundle))
    #expect(exclusive.tryExclusive())

    let cleared = await store.clear()
    #expect(!cleared)
    #expect(await store.snapshot().totalCount == 1)
    #expect(FileManager.default.fileExists(
        atPath: songs.appendingPathComponent("snapshot.json").path
    ))
}

@Test func songsSyncStoreLegacyWriteCannotOverwriteNewerApply() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-songs-race-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: syncRoot.deletingLastPathComponent()) }
    let root = syncRoot
        .appendingPathComponent("Songs", isDirectory: true)
        .appendingPathComponent("v1", isDirectory: true)
    let raw = Data("""
    {
      "count": 1,
      "currentSeason": 11,
      "songs": [{
        "songId": "older-legacy",
        "title": "Older Legacy",
        "artist": "Fixture"
      }]
    }
    """.utf8)
    let decoded = try JSONDecoder().decode(SongsResponse.self, from: raw)
    let legacy = CatalogPayload(
        catalog: decoded, publicationId: 10, observedPublicationId: 10, isStale: false
    )
    let store = SongsSyncStore(rootDirectory: root)
    try await store.persistLegacy(rawData: raw, payload: legacy)
    _ = try await store.apply(
        songsDomain([songsSyncItem("newer-synced")], publicationId: 11),
        cursor: "s1.newer", etag: "\"newer\""
    )
    await store.flushPersistence()

    let reopened = SongsSyncStore(rootDirectory: root)
    let disk = try #require(try await reopened.loadFromDisk())
    #expect(disk.observedPublicationId == 11)
    #expect(disk.catalog.songs.map(\.songId) == ["newer-synced"])
}

@Test func songsSyncStoreClearReturnsFalseWhenSyncDirectoryIsInaccessible() async throws {
    let syncRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-songs-eacces-\(UUID().uuidString)")
        .appendingPathComponent("Sync", isDirectory: true)
    let appRoot = syncRoot.deletingLastPathComponent()
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: syncRoot.path)
        try? FileManager.default.removeItem(at: appRoot)
    }
    let root = syncRoot
        .appendingPathComponent("Songs", isDirectory: true)
        .appendingPathComponent("v1", isDirectory: true)
    let store = SongsSyncStore(rootDirectory: root)
    _ = try await store.apply(
        songsDomain([songsSyncItem("eacces-song")], publicationId: 12),
        cursor: "s1.eacces", etag: "\"eacces\""
    )
    await store.flushPersistence()

    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: syncRoot.path)
    let cleared = await store.clear()
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: syncRoot.path)

    if geteuid() != 0 {
        #expect(!cleared)
        #expect(await store.snapshot().totalCount == 1)
    }
}
