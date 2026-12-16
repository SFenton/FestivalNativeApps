import Foundation
import Testing
@testable import FestivalCore

private func syncItem(song: String = "song-1", sha: String, raw: String = "same.png") -> SyncArtworkItem {
    SyncArtworkItem(
        songId: song, raw: raw, sha256: sha, bytes: 10, contentType: "image/png"
    )
}

@Test func syncStatePersistsAndEvictsSameRawReplacement() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sync-state-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SyncStateStore(rootDirectory: root)
    await store.prepare(
        origin: URL(string: "https://festivalscoretracker.com")!,
        appVersion: "1.0"
    )
    let oldSHA = String(repeating: "a", count: 64)
    let newSHA = String(repeating: "b", count: 64)
    _ = await store.apply(
        SyncArtworkDomain(
            status: .ready, totalCount: 1, readyCount: 1, reset: true,
            items: [syncItem(sha: oldSHA)], removed: []
        ),
        cursor: "s1.old", etag: "\"old\""
    )
    let delta = await store.apply(
        SyncArtworkDomain(
            status: .ready, totalCount: 1, readyCount: 1, reset: false,
            items: [syncItem(sha: newSHA)], removed: []
        ),
        cursor: "s1.new", etag: "\"new\""
    )
    #expect(delta.affectedRaws == ["same.png"])
    #expect(delta.unreferencedShas == [oldSHA])
    #expect(await store.sha256(raw: "same.png") == newSHA)

    let reopened = SyncStateStore(rootDirectory: root)
    #expect(await reopened.snapshot().cursor == "s1.new")
    #expect(await reopened.snapshot().rawToSha256["same.png"] == newSHA)
}

@Test func syncStateOriginChangeClearsCursorAndETagButKeepsObjectsIndex() async {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sync-state-origin-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SyncStateStore(rootDirectory: root)
    let sha = String(repeating: "a", count: 64)
    await store.prepare(
        origin: URL(string: "https://one.example")!, appVersion: "1.0"
    )
    _ = await store.apply(
        SyncArtworkDomain(
            status: .ready, totalCount: 1, readyCount: 1, reset: true,
            items: [syncItem(sha: sha)], removed: []
        ),
        cursor: "s1.old", etag: "\"old\""
    )
    let changed = await store.prepare(
        origin: URL(string: "https://two.example")!, appVersion: "1.0"
    )
    let state = await store.snapshot()
    #expect(changed)
    #expect(state.cursor == nil)
    #expect(state.etag == nil)
    #expect(state.rawToSha256["same.png"] == sha)
}

@Test func disabledSyncStatePreservesReadableStateAndBlocksWrites() async {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sync-state-off-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SyncStateStore(rootDirectory: root)
    let sha = String(repeating: "a", count: 64)
    _ = await store.apply(
        SyncArtworkDomain(
            status: .ready, totalCount: 1, readyCount: 1, reset: true,
            items: [syncItem(sha: sha)], removed: []
        ),
        cursor: "s1.kept", etag: nil
    )
    await store.setWritesEnabled(false)
    _ = await store.apply(
        SyncArtworkDomain(
            status: .ready, totalCount: 1, readyCount: 1, reset: true,
            items: [syncItem(sha: String(repeating: "b", count: 64))], removed: []
        ),
        cursor: "s1.ignored", etag: nil
    )
    #expect(await store.sha256(raw: "same.png") == sha)
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("state.json").path))
    await store.clearAll()
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("state.json").path))
    #expect(await store.snapshot().itemsBySongId.isEmpty)
}

@Test func artworkSyncStateClearDoesNotRemoveSongsSnapshot() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sync-state-siblings-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
    let store = SyncStateStore(rootDirectory: root.appendingPathComponent("ArtworkState"))
    let songs = root.appendingPathComponent("Songs/v1/snapshot.json")
    try FileManager.default.createDirectory(
        at: songs.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try Data("songs".utf8).write(to: songs)

    await store.clearAll()

    #expect(FileManager.default.fileExists(atPath: songs.path))
}

@Test func syncStateWithoutRootStaysInMemory() async {
    let store = SyncStateStore()
    let sha = String(repeating: "a", count: 64)
    _ = await store.apply(
        SyncArtworkDomain(
            status: .ready, totalCount: 1, readyCount: 1, reset: true,
            items: [syncItem(sha: sha)], removed: []
        ),
        cursor: "s1.memory", etag: nil
    )

    #expect(await store.rootDirectory == nil)
    #expect(await store.sha256(raw: "same.png") == sha)
    #expect(await store.snapshot().cursor == "s1.memory")
}

@Test func syncStateWritesOffAtInitDoesNotCreateRoot() async {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sync-state-readonly-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SyncStateStore(rootDirectory: root, writesEnabled: false)
    await store.prepare(
        origin: URL(string: "https://festivalscoretracker.com")!,
        appVersion: "1.0"
    )

    #expect(!(await store.writesEnabled))
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

@Test func syncStateSweepOnlyRemovesAgeGatedWriteHelpers() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sync-state-sweep-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(
        at: root, withIntermediateDirectories: true
    )
    let store = SyncStateStore(rootDirectory: root)
    let state = root.appendingPathComponent("state.json")
    let sb = root.appendingPathComponent("state.json.sb-abcd-Q7")
    let dat = root.appendingPathComponent(".dat.nosync-ab")
    let temporary = root.appendingPathComponent(".state-test.json.tmp")
    let fresh = root.appendingPathComponent(".state-fresh.json.tmp")
    let lookalike = root.appendingPathComponent("state.json.tmp")
    for item in [state, sb, dat, temporary, fresh, lookalike] {
        try Data("sentinel".utf8).write(to: item)
    }
    let stale = Date.now.addingTimeInterval(-601)
    for item in [sb, dat, temporary] {
        try FileManager.default.setAttributes(
            [.modificationDate: stale], ofItemAtPath: item.path
        )
    }

    #expect(await store.sweepTemporaryFiles() == 3)
    #expect(FileManager.default.fileExists(atPath: state.path))
    #expect(FileManager.default.fileExists(atPath: fresh.path))
    #expect(FileManager.default.fileExists(atPath: lookalike.path))
    #expect(!FileManager.default.fileExists(atPath: sb.path))
    #expect(!FileManager.default.fileExists(atPath: dat.path))
    #expect(!FileManager.default.fileExists(atPath: temporary.path))
}

@Test func syncStatePersistLeavesNoTemporaryHelper() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-sync-state-atomic-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SyncStateStore(rootDirectory: root)
    await store.prepare(
        origin: URL(string: "https://festivalscoretracker.com")!,
        appVersion: "1.0"
    )
    let children = try FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil
    )

    #expect(children.map(\.lastPathComponent) == ["state.json"])
}

@Test func cachedSHA256MatchesActorAfterApplyRemoveAndClear() async {
    let store = SyncStateStore()
    let sha = String(repeating: "a", count: 64)
    #expect(store.cachedSHA256(raw: "same.png") == nil)

    _ = await store.apply(
        SyncArtworkDomain(
            status: .ready, totalCount: 1, readyCount: 1, reset: true,
            items: [syncItem(sha: sha)], removed: []
        ),
        cursor: "s1.cached", etag: nil
    )
    #expect(store.cachedSHA256(raw: "same.png") == sha)
    let applied = await store.sha256(raw: "same.png")
    #expect(store.cachedSHA256(raw: "same.png") == applied)

    await store.removeMapping(raw: "same.png")
    #expect(store.cachedSHA256(raw: "same.png") == nil)
    let removed = await store.sha256(raw: "same.png")
    #expect(store.cachedSHA256(raw: "same.png") == removed)

    _ = await store.apply(
        SyncArtworkDomain(
            status: .ready, totalCount: 1, readyCount: 1, reset: true,
            items: [syncItem(sha: sha)], removed: []
        ),
        cursor: "s1.restore", etag: nil
    )
    await store.clearAll()
    #expect(store.cachedSHA256(raw: "same.png") == nil)
    let cleared = await store.sha256(raw: "same.png")
    #expect(store.cachedSHA256(raw: "same.png") == cleared)
}
