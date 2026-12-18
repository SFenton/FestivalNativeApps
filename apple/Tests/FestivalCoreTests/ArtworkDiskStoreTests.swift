import CryptoKit
import Darwin
import Foundation
import Testing
@testable import FestivalCore

func artworkFixture() throws -> Data {
    try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Z2SAAAAAASUVORK5CYII="
    ))
}

private func artworkSHA(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func artworkWithMetadata(_ data: Data) -> Data {
    func crc32(_ bytes: [UInt8]) -> UInt32 {
        var value: UInt32 = 0xffff_ffff
        for byte in bytes {
            value ^= UInt32(byte)
            for _ in 0..<8 {
                value = (value >> 1) ^ (0xedb8_8320 * (value & 1))
            }
        }
        return value ^ 0xffff_ffff
    }
    var result = Data(data.dropLast(12))
    let payload = Array("Comment\u{0}mirror".utf8)
    let type = Array("tEXt".utf8)
    result.append(contentsOf: UInt32(payload.count).bigEndianBytes)
    result.append(contentsOf: type)
    result.append(contentsOf: payload)
    result.append(contentsOf: crc32(type + payload).bigEndianBytes)
    result.append(data.suffix(12))
    return result
}

private extension UInt32 {
    var bigEndianBytes: [UInt8] {
        let value = bigEndian
        return [
            UInt8(truncatingIfNeeded: value >> 24),
            UInt8(truncatingIfNeeded: value >> 16),
            UInt8(truncatingIfNeeded: value >> 8),
            UInt8(truncatingIfNeeded: value),
        ]
    }
}

private func artworkV2Root() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-artwork-tests-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("Sync/Artwork/v2", isDirectory: true)
}

@Test func diskStorePersistsSHAObjectAndReportsIncrementalUsage() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let data = try artworkFixture()
    let sha = artworkSHA(data)
    let store = ArtworkDiskStore(rootDirectory: root)
    try await store.store(
        data, sha256: sha, raw: "persist.png", contentType: "image/png"
    )
    await store.flush()

    #expect(await store.contains(sha256: sha))
    #expect(await store.load(sha256: sha) == data)
    let usage = await store.usage()
    #expect(usage.bytes == Int64(data.count))
    #expect(usage.count == 1)
    let usageUpdates = await store.usageUpdates
    var iterator = usageUpdates.makeAsyncIterator()
    let lastUpdate = await iterator.next()
    #expect(lastUpdate == Int64(data.count) || lastUpdate == 0)
    let reopened = ArtworkDiskStore(rootDirectory: root)
    #expect(await reopened.load(sha256: sha) == data)
}

@Test func diskStoreRejectsWrongSHAAndNonImageBytes() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let store = ArtworkDiskStore(rootDirectory: root)
    await #expect(throws: FestivalAPIError.invalidArtwork) {
        try await store.store(
            Data("not an image".utf8), sha256: String(repeating: "a", count: 64),
            raw: "invalid.png", contentType: "image/png"
        )
    }
    #expect(await store.usage().count == 0)
}

@Test func legacyURLKeysUseFourteenDayGraceWithoutAnLRUCap() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let store = ArtworkDiskStore(rootDirectory: root)
    let url = URL(string: "https://cdn2.unrealengine.com/orphan.png")!
    try await store.store(
        try artworkFixture(), for: url, raw: "orphan.png",
        etag: nil, lastModified: nil, contentType: "image/png"
    )
    #expect(await store.contains(url))

    await store.retain(urls: [])
    #expect(await store.contains(url), "fresh orphans retain their 14-day grace")
    await store.flush()
    let manifestURL = root.appendingPathComponent("manifest.json")
    var manifest = try #require(JSONSerialization.jsonObject(
        with: Data(contentsOf: manifestURL)
    ) as? [String: Any])
    var entries = try #require(manifest["entries"] as? [String: [String: Any]])
    for key in entries.keys {
        entries[key]?["unreferencedSinceDay"] =
            Int(Date().timeIntervalSince1970 / 86_400) - 14
    }
    manifest["entries"] = entries
    try JSONSerialization.data(withJSONObject: manifest).write(
        to: manifestURL, options: .atomic
    )
    let reopened = ArtworkDiskStore(rootDirectory: root)
    await reopened.retain(urls: [])
    #expect(!(await reopened.contains(url)))
}

@Test func disablingWritesPreservesTheSyncRootForReads() async throws {
    let root = artworkV2Root()
    let syncRoot = root
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let parent = syncRoot.deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: parent) }
    let store = ArtworkDiskStore(rootDirectory: root)
    let data = try artworkFixture()
    try await store.store(
        data, sha256: artworkSHA(data), raw: "purge.png", contentType: "image/png"
    )
    let songs = syncRoot.appendingPathComponent("Songs/v1/songs.json")
    try FileManager.default.createDirectory(
        at: songs.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try Data("songs".utf8).write(to: songs)
    await store.setWritesEnabled(false)
    #expect(FileManager.default.fileExists(atPath: syncRoot.path))
    #expect(FileManager.default.fileExists(atPath: songs.path))
    #expect(await store.load(sha256: artworkSHA(data)) == data)
    #expect(await store.usage().bytes == Int64(data.count))
    await store.clearArtwork()
    #expect(!FileManager.default.fileExists(
        atPath: syncRoot.appendingPathComponent("Artwork").path
    ))
    #expect(FileManager.default.fileExists(atPath: syncRoot.path))
    #expect(await store.usage().bytes == 0)
}

@Test func disablingWritesFlushesPendingManifestBeforeTurningOff() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let store = ArtworkDiskStore(rootDirectory: root)
    let data = try artworkFixture()
    let sha = artworkSHA(data)
    try await store.store(
        data, sha256: sha, raw: "flushed.png", contentType: "image/png"
    )
    await store.setWritesEnabled(false)

    let manifest = root.appendingPathComponent("manifest.json")
    #expect(FileManager.default.fileExists(atPath: manifest.path))
    let reopened = ArtworkDiskStore(rootDirectory: root)
    #expect(await reopened.load(sha256: sha) == data)
}

@Test func writesOffIsDiskReadOnlyUntilExplicitClear() async throws {
    let root = artworkV2Root()
    let syncRoot = root
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(
        at: syncRoot.deletingLastPathComponent()
    ) }
    let store = ArtworkDiskStore(rootDirectory: root)
    let data = try artworkFixture()
    let sha = artworkSHA(data)
    try await store.store(
        data, sha256: sha, raw: "kept.png", contentType: "image/png"
    )
    await store.flush()
    await store.setWritesEnabled(false)
    let manifest = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
    try await store.store(
        artworkWithMetadata(data),
        sha256: artworkSHA(artworkWithMetadata(data)),
        raw: "ignored.png",
        contentType: "image/png"
    )
    await store.reconcileWithSync(
        referencedShas: [], syncedRaws: ["kept.png"], pruneUnreferenced: true
    )
    await store.markShown(raw: "ignored.png")
    await store.flush()

    #expect(await store.load(sha256: sha) == data)
    #expect(try Data(contentsOf: root.appendingPathComponent("manifest.json")) == manifest)
    await store.clearArtwork()
    #expect(!FileManager.default.fileExists(
        atPath: syncRoot.appendingPathComponent("Artwork").path
    ))
}

@Test func startingWithWritesOffDoesNotCreateTheSyncRoot() async {
    let root = artworkV2Root()
    let syncRoot = root
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(
        at: syncRoot.deletingLastPathComponent()
    ) }
    _ = ArtworkDiskStore(rootDirectory: root, writesEnabled: false)
    #expect(!FileManager.default.fileExists(atPath: syncRoot.path))
}

@Test func syncReconciliationRemovesDifferentLegacySHAAndKeepsShopURLArt() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let store = ArtworkDiskStore(rootDirectory: root)
    let data = try artworkFixture()
    let oldSHA = artworkSHA(data)
    let syncedURL = URL(string: "https://cdn2.unrealengine.com/synced.png")!
    let shopURL = URL(string: "https://cdn2.unrealengine.com/shop.png")!
    try await store.store(
        data, for: syncedURL, raw: "same.png", etag: nil,
        lastModified: nil, contentType: "image/png"
    )
    try await store.store(
        artworkWithMetadata(data), for: shopURL, raw: "shop-only.png", etag: nil,
        lastModified: nil, contentType: "image/png"
    )

    let removed = await store.reconcileWithSync(
        referencedShas: [String(repeating: "b", count: 64)],
        syncedRaws: ["same.png"], pruneUnreferenced: true
    )
    #expect(removed == ["same.png"])
    #expect(!(await store.contains(syncedURL)))
    #expect(!(await store.contains(sha256: oldSHA)))
    #expect(await store.contains(shopURL), "Shop-only URL art remains mapped")
}

@Test func temporarySweepOnlyDeletesFilesOlderThanTenMinutes() async throws {
    let root = artworkV2Root()
    let temporary = root.appendingPathComponent("tmp", isDirectory: true)
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let store = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
    let fresh = temporary.appendingPathComponent("fresh")
    let stale = temporary.appendingPathComponent("stale")
    try Data("fresh".utf8).write(to: fresh)
    try Data("stale".utf8).write(to: stale)
    try FileManager.default.setAttributes(
        [.modificationDate: Date().addingTimeInterval(-601)], ofItemAtPath: stale.path
    )
    await store.sweepTemporaryFiles()
    #expect(FileManager.default.fileExists(atPath: fresh.path))
    #expect(!FileManager.default.fileExists(atPath: stale.path))
}

#if DEBUG
@Test func loopbackOverrideAlwaysOwnsAStagedV2Root() {
    let base = URL(fileURLWithPath: "/tmp/fst-artwork-explicit", isDirectory: true)
    let root = ArtworkDiskStore.defaultRoot(
        for: URL(string: "http://127.0.0.1:9999")!,
        environment: ["FST_ARTWORK_DISK_ROOT": base.path]
    )
    #expect(root.path == base.appendingPathComponent("Artwork/v2").path)
}
#endif

@Test func shallowRootHygieneNeverTargetsItsParent() async throws {
    let parent = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-shallow-hygiene-\(UUID().uuidString)")
    let root = parent.appendingPathComponent("v1", isDirectory: true)
    let trash = parent.appendingPathComponent("Sync.trash-keep")
    let legacy = parent.appendingPathComponent("Artwork/v1")
    defer { try? FileManager.default.removeItem(at: parent) }
    try FileManager.default.createDirectory(
        at: trash, withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: legacy, withIntermediateDirectories: true
    )
    let store = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)

    let report = await store.runStartupHygieneIfNeeded()

    #expect(report.removedTrashDirectories == 0)
    #expect(report.removedLegacyV1 == 0)
    #expect(FileManager.default.fileExists(atPath: trash.path))
    #expect(FileManager.default.fileExists(atPath: legacy.path))
}

@Test func startupHygieneExclusiveDeletesFreshTempAndLegacyHelpers() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let store = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
    let temporary = root.appendingPathComponent("tmp", isDirectory: true)
    let tempFile = temporary.appendingPathComponent("fresh.img.tmp")
    let atomic = root.appendingPathComponent("manifest.json.sb-1234-AbCd")
    let helper = root.appendingPathComponent(".dat.nosync123")
    try Data().write(to: tempFile)
    try Data().write(to: atomic)
    try Data().write(to: helper)

    let report = await store.runStartupHygieneIfNeeded()

    #expect(report.exclusive)
    #expect(report.removedTempFiles == 1)
    #expect(report.removedAtomicLeftovers == 2)
    #expect(!FileManager.default.fileExists(atPath: tempFile.path))
    #expect(!FileManager.default.fileExists(atPath: atomic.path))
    #expect(!FileManager.default.fileExists(atPath: helper.path))
}

@Test func sharedStartupHygieneKeepsFreshTemporaryHelpers() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let store = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
    let temporary = root.appendingPathComponent("tmp", isDirectory: true)
    let fresh = temporary.appendingPathComponent("fresh")
    let stale = temporary.appendingPathComponent("stale")
    try Data().write(to: fresh)
    try Data().write(to: stale)
    try FileManager.default.setAttributes(
        [.modificationDate: Date().addingTimeInterval(-601)],
        ofItemAtPath: stale.path
    )
    let lease = try #require(SyncRootLease.open(
        directory: root
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    ))
    #expect(lease.tryShared())

    let report = await store.runStartupHygieneIfNeeded()

    #expect(!report.exclusive)
    #expect(report.removedTempFiles == 1)
    #expect(FileManager.default.fileExists(atPath: fresh.path))
    #expect(!FileManager.default.fileExists(atPath: stale.path))
}

@Test func startupReconcilesOrphanAndWrongSizeObjects() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let data = try artworkFixture()
    let sha = artworkSHA(data)
    do {
        let writer = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
        try await writer.store(
            data, sha256: sha, raw: "indexed.png", contentType: "image/png"
        )
        await writer.flush()
    }
    let indexed = root.appendingPathComponent("objects/\(sha).img")
    let orphan = root.appendingPathComponent(
        "objects/\(String(repeating: "f", count: 64)).img"
    )
    try Data("orphan".utf8).write(to: orphan)
    try Data("wrong".utf8).write(to: indexed)

    let store = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
    let report = await store.runStartupHygieneIfNeeded()
    await store.flush()

    #expect(report.removedOrphanObjects == 1)
    #expect(report.prunedMissingEntries == 1)
    #expect(!FileManager.default.fileExists(atPath: indexed.path))
    #expect(!FileManager.default.fileExists(atPath: orphan.path))
    let usage = await store.usage()
    #expect(usage.bytes == 0)
    #expect(usage.count == 0)
    let reopened = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
    #expect(await reopened.usage().count == 0)
}

@Test func writesOffHygieneReconcilesMemoryWithoutPersistingManifest() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let data = try artworkFixture()
    let sha = artworkSHA(data)
    do {
        let writer = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
        try await writer.store(
            data, sha256: sha, raw: "kept.png", contentType: "image/png"
        )
        await writer.flush()
    }
    let manifestURL = root.appendingPathComponent("manifest.json")
    let manifestBefore = try Data(contentsOf: manifestURL)
    try FileManager.default.removeItem(
        at: root.appendingPathComponent("objects/\(sha).img")
    )
    let reader = ArtworkDiskStore(
        rootDirectory: root, writesEnabled: false, startupHygiene: .manual
    )

    let report = await reader.runStartupHygieneIfNeeded()

    #expect(report.prunedMissingEntries == 1)
    let usage = await reader.usage()
    #expect(usage.bytes == 0)
    #expect(usage.count == 0)
    #expect(try Data(contentsOf: manifestURL) == manifestBefore)
}

@Test func corruptManifestWithWritesOffIsNeverResetOrReconciled() async throws {
    let root = artworkV2Root()
    let manifest = root.appendingPathComponent("manifest.json")
    let object = root.appendingPathComponent(
        "objects/\(String(repeating: "a", count: 64)).img"
    )
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    try FileManager.default.createDirectory(
        at: object.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    let corrupt = Data(#"{"version":3,"entries":{}}"#.utf8)
    try corrupt.write(to: manifest)
    try Data("preserve".utf8).write(to: object)
    let store = ArtworkDiskStore(
        rootDirectory: root, writesEnabled: false, startupHygiene: .manual
    )

    let report = await store.runStartupHygieneIfNeeded()

    #expect(report.removedOrphanObjects == 0)
    #expect(try Data(contentsOf: manifest) == corrupt)
    #expect(FileManager.default.fileExists(atPath: object.path))
    await store.setWritesEnabled(true)
    #expect(!(await store.writesEnabled))
}

@Test func canonicalHygieneRemovesTrashAndLegacyEvenWithWritesOff() async throws {
    let root = artworkV2Root()
    let syncRoot = root
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let appRoot = syncRoot.deletingLastPathComponent()
    let trash = appRoot.appendingPathComponent("Sync.trash-stale")
    let legacy = appRoot.appendingPathComponent("Artwork/v1")
    defer { try? FileManager.default.removeItem(at: appRoot) }
    try FileManager.default.createDirectory(
        at: trash, withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: legacy, withIntermediateDirectories: true
    )
    let store = ArtworkDiskStore(
        rootDirectory: root, writesEnabled: false, startupHygiene: .manual
    )

    let report = await store.runStartupHygieneIfNeeded()

    #expect(report.removedTrashDirectories == 1)
    #expect(report.removedLegacyV1 == 1)
    #expect(!FileManager.default.fileExists(atPath: trash.path))
    #expect(!FileManager.default.fileExists(atPath: legacy.path))
    #expect(!FileManager.default.fileExists(atPath: syncRoot.path))
}

@Test func unreadableManifestHoldsWritesOffAndPreservesObjects() async throws {
    let root = artworkV2Root()
    let manifest = root.appendingPathComponent("manifest.json", isDirectory: true)
    let object = root.appendingPathComponent(
        "objects/\(String(repeating: "b", count: 64)).img"
    )
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    try FileManager.default.createDirectory(
        at: manifest, withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
        at: object.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try Data("keep".utf8).write(to: object)

    let store = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
    let report = await store.runStartupHygieneIfNeeded()

    #expect(await store.manifestLoadState == .unreadable)
    #expect(!(await store.writesEnabled))
    #expect(report.removedOrphanObjects == 0)
    #expect(FileManager.default.fileExists(atPath: manifest.path))
    #expect(FileManager.default.fileExists(atPath: object.path))
}

@Test func absentTrustedManifestReconcilesUnindexedObjectsWithWritesOff() async throws {
    let root = artworkV2Root()
    let object = root.appendingPathComponent(
        "objects/\(String(repeating: "c", count: 64)).img"
    )
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    try FileManager.default.createDirectory(
        at: object.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try Data("orphan".utf8).write(to: object)
    let store = ArtworkDiskStore(
        rootDirectory: root, writesEnabled: false, startupHygiene: .manual
    )

    let report = await store.runStartupHygieneIfNeeded()

    #expect(await store.manifestLoadState == .absent)
    #expect(report.removedOrphanObjects == 1)
    #expect(!FileManager.default.fileExists(atPath: object.path))
    #expect(!FileManager.default.fileExists(
        atPath: root.appendingPathComponent("manifest.json").path
    ))
}

@Test func startupHygieneDoesNotBlockReadsWhileTrashIsRemoved() async throws {
    let root = artworkV2Root()
    let appRoot = root
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let trash = appRoot.appendingPathComponent("Sync.trash-slow")
    defer { try? FileManager.default.removeItem(at: appRoot) }
    try FileManager.default.createDirectory(
        at: trash, withIntermediateDirectories: true
    )
    for index in 0..<2_000 {
        try Data([0]).write(
            to: trash.appendingPathComponent("\(index)")
        )
    }
    let store = ArtworkDiskStore(
        rootDirectory: root, startupHygiene: .manual
    )
    let hygiene = Task { await store.runStartupHygieneIfNeeded() }
    await Task.yield()
    let started = ContinuousClock.now
    let usage = await store.usage()
    #expect(ContinuousClock.now - started < .seconds(1))
    #expect(usage.count == 0)
    #expect((await hygiene.value).removedTrashDirectories == 1)
}

@Test func startupHygieneIsSingleFlight() async throws {
    let root = artworkV2Root()
    let appRoot = root
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let trash = appRoot.appendingPathComponent("Sync.trash-single-flight")
    defer { try? FileManager.default.removeItem(at: appRoot) }
    try FileManager.default.createDirectory(
        at: trash, withIntermediateDirectories: true
    )
    let store = ArtworkDiskStore(
        rootDirectory: root, startupHygiene: .manual
    )

    async let first = store.runStartupHygieneIfNeeded()
    async let second = store.runStartupHygieneIfNeeded()
    let reports = await (first, second)

    #expect(reports.0 == reports.1)
    #expect(reports.0.removedTrashDirectories == 1)
}

@Test func readIndexIsSupersetOfManifestAfterEveryMutation() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let store = ArtworkDiskStore(
        rootDirectory: root, startupHygiene: .manual
    )
    let data = try artworkFixture()
    let sha = artworkSHA(data)
    let direct = URL(string: "https://cdn2.unrealengine.com/indexed.png")!

    try await store.store(
        data, sha256: sha, raw: "indexed.png", contentType: "image/png"
    )
    #expect(store.mayContain(sha256: sha))
    try await store.store(
        data, for: direct, raw: "indexed.png", etag: nil,
        lastModified: nil, contentType: "image/png"
    )
    #expect(store.mayContain(url: direct))
    #expect(await store.load(direct) == data)

    await store.clearArtwork()
    #expect(!store.mayContain(sha256: sha))
    #expect(!store.mayContain(url: direct))
}

@Test func readIndexWithWritesOffKeepsLocalObjectsVisible() async throws {
    let root = artworkV2Root()
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let data = try artworkFixture()
    let sha = artworkSHA(data)
    let url = URL(string: "https://cdn2.unrealengine.com/read-only.png")!
    let writer = ArtworkDiskStore(
        rootDirectory: root, startupHygiene: .manual
    )
    try await writer.store(
        data, for: url, raw: "read-only.png", etag: nil,
        lastModified: nil, contentType: "image/png"
    )
    await writer.flush()

    let reader = ArtworkDiskStore(
        rootDirectory: root, writesEnabled: false, startupHygiene: .manual
    )
    #expect(reader.mayContain(url: url))
    #expect(reader.mayContain(sha256: sha))
    #expect(await reader.load(url) == data)
    #expect(await reader.load(sha256: sha) == data)
}

@Test func concurrentClearTrashIsNotRemovedByHygiene() async throws {
    let root = artworkV2Root()
    let appRoot = root
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let activeTrash = appRoot.appendingPathComponent("Sync.trash-active")
    defer { try? FileManager.default.removeItem(at: appRoot) }
    try FileManager.default.createDirectory(
        at: activeTrash, withIntermediateDirectories: true
    )
    let path = activeTrash.standardizedFileURL.path
    _ = ArtworkDiskStore.activeTrashLock.withLock { $0.insert(path) }
    defer { _ = ArtworkDiskStore.activeTrashLock.withLock { $0.remove(path) } }
    let store = ArtworkDiskStore(
        rootDirectory: root, startupHygiene: .manual
    )

    let report = await store.runStartupHygieneIfNeeded()

    #expect(report.removedTrashDirectories == 0)
    #expect(FileManager.default.fileExists(atPath: activeTrash.path))
}

@Test func clearArtworkReturnsFalseWhenSyncDirectoryIsInaccessible() async throws {
    let root = artworkV2Root()
    let syncRoot = root.deletingLastPathComponent().deletingLastPathComponent()
    let appRoot = syncRoot.deletingLastPathComponent()
    defer {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: syncRoot.path)
        try? FileManager.default.removeItem(at: appRoot)
    }
    let data = try artworkFixture()
    let sha = artworkSHA(data)
    let store = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
    try await store.store(data, sha256: sha, raw: "eacces-art.png", contentType: "image/png")
    await store.flush()
    let beforeBytes = await store.usage().bytes
    #expect(beforeBytes > 0)

    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: syncRoot.path)
    let cleared = await store.clearArtwork()
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: syncRoot.path)

    if geteuid() != 0 {
        #expect(!cleared)
        #expect(await store.usage().bytes == beforeBytes)
    }
}