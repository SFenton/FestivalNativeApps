import Foundation
import Testing
@testable import FestivalCore

/// Verified JSON snapshots are byte-bounded LRU entries keyed by endpoint, URL and publication.
@Test func verifiedSnapshotsStayPublicationScopedAndBounded() async throws {
    let cache = try SessionResponseCache(jsonByteLimit: 6, jsonEntryLimit: 2)
    let first = SessionResponseCache.Entry(
        data: Data("aaa".utf8), publicationId: 7, etag: "first"
    )
    let second = SessionResponseCache.Entry(
        data: Data("bb".utf8), publicationId: 7, etag: "second"
    )
    let third = SessionResponseCache.Entry(
        data: Data("cc".utf8), publicationId: 7, etag: "third"
    )
    #expect(await cache.store(first, endpoint: "songs", for: "songs"))
    #expect(await cache.store(second, endpoint: "rivals", for: "account/first"))
    _ = await cache.entry(for: "songs", endpoint: "songs", publicationId: 7)
    #expect(await cache.store(third, endpoint: "bands", for: "bands/third"))
    #expect(await cache.entry(for: "account/first", endpoint: "rivals", publicationId: 7) == nil)
    #expect(await cache.entry(for: "songs", endpoint: "songs", publicationId: 7) == first)
    #expect(await cache.entry(for: "songs", endpoint: "shop", publicationId: 7) == nil)
    #expect(await cache.entry(for: "songs", endpoint: "songs", publicationId: 8) == nil)
}

/// Identity-scoped snapshots are purged on selection loss and publication change.
@Test func personalSnapshotsCanBePurgedWithoutDiskState() async {
    let cache = SessionResponseCache()
    let entry = SessionResponseCache.Entry(
        data: Data("personal".utf8), publicationId: 7, etag: nil
    )
    _ = await cache.store(entry, endpoint: "playerBands", for: "/api/player/account-1/bands")
    await cache.removeResources(containing: "account-1")
    #expect(await cache.entry(
        for: "/api/player/account-1/bands", endpoint: "playerBands", publicationId: 7
    ) == nil)
    let cold = SessionResponseCache()
    #expect(await cold.entry(
        for: "/api/player/account-1/bands", endpoint: "playerBands", publicationId: 7
    ) == nil)
}

/// Invalid JSON and path-image budgets fail explicitly.
@Test func snapshotBudgetsRejectInvalidLimits() {
    #expect(throws: FestivalAPIError.invalidResource) {
        try SessionResponseCache(jsonByteLimit: 0, jsonEntryLimit: 2)
    }
    #expect(throws: FestivalAPIError.invalidResource) {
        try SessionResponseCache(jsonByteLimit: 8, jsonEntryLimit: 0)
    }
    #expect(throws: FestivalAPIError.invalidResource) {
        try SessionResponseCache(
            jsonByteLimit: 8, jsonEntryLimit: 2, pathImageByteLimit: 0
        )
    }
}

/// Large publication-proven PNGs must not crowd out JSON or grow without a bound.
@Test func songPathVerifiedImagesUseSeparateBoundedMemory() async throws {
    let cache = try SessionResponseCache(
        jsonByteLimit: 8, jsonEntryLimit: 2,
        pathImageByteLimit: 5, pathImageEntryLimit: 2
    )
    let songs = SessionResponseCache.Entry(
        data: Data("songs".utf8), publicationId: 7, etag: nil
    )
    _ = await cache.store(songs, endpoint: "songs", for: "catalog")
    let first = SessionResponseCache.Entry(
        data: Data("aaa".utf8), publicationId: 7, etag: "first"
    )
    let second = SessionResponseCache.Entry(
        data: Data("bb".utf8), publicationId: 7, etag: "second"
    )
    let third = SessionResponseCache.Entry(
        data: Data("cc".utf8), publicationId: 7, etag: "third"
    )
    #expect(await cache.storePathImage(first, endpoint: "path", for: "path-a"))
    #expect(await cache.storePathImage(second, endpoint: "path", for: "path-b"))
    _ = await cache.entry(for: "path-a", endpoint: "path", publicationId: 7)
    #expect(await cache.storePathImage(third, endpoint: "path", for: "path-c"))
    #expect(await cache.entry(for: "path-b", endpoint: "path", publicationId: 7) == nil)
    #expect(await cache.entry(for: "path-a", endpoint: "path", publicationId: 7) == first)
    #expect(await cache.entry(for: "path-c", endpoint: "path", publicationId: 7) == third)
    #expect(await cache.entry(for: "catalog", endpoint: "songs", publicationId: 7) == songs)
    let oversized = SessionResponseCache.Entry(
        data: Data("too large".utf8), publicationId: 7, etag: nil
    )
    #expect(!(await cache.storePathImage(oversized, endpoint: "path", for: "path-a")))
    #expect(await cache.entry(for: "path-a", endpoint: "path", publicationId: 7) == nil)
    await cache.removeAll()
    #expect(await cache.entry(for: "path-c", endpoint: "path", publicationId: 7) == nil)
    #expect(await cache.entry(for: "catalog", endpoint: "songs", publicationId: 7) == nil)
}

/// A canceled request cannot replace valid Shop or path-image cache bytes.
@Test func canceledPublicCacheWritesNeverPromoteOldResponses() async throws {
    let cache = SessionResponseCache()
    let entry = SessionResponseCache.Entry(
        data: Data("obsolete".utf8), publicationId: 7, etag: "\"old\""
    )
    let shopWrite = Task { () throws -> Void in
        withUnsafeCurrentTask { $0?.cancel() }
        try await cache.storeIfActive(entry, endpoint: "shop", for: "shop")
    }
    await #expect(throws: CancellationError.self) { try await shopWrite.value }
    #expect(await cache.entry(for: "shop", endpoint: "shop", publicationId: 7) == nil)
    let imageWrite = Task { () throws -> Void in
        withUnsafeCurrentTask { $0?.cancel() }
        try await cache.storePathImageIfActive(entry, endpoint: "path", for: "image")
    }
    await #expect(throws: CancellationError.self) { try await imageWrite.value }
    #expect(await cache.entry(for: "image", endpoint: "path", publicationId: 7) == nil)
    _ = await cache.store(entry, endpoint: "shop", for: "shop")
    await cache.removeVerifiedIfMatching(entry, endpoint: "shop", for: "shop")
    #expect(await cache.entry(for: "shop", endpoint: "shop", publicationId: 7) == nil)
}
