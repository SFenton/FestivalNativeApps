import CryptoKit
import Foundation
import Testing
@testable import FestivalCore

/// Give each fixture its own lease directory rather than locking the shared temporary directory.
private func cacheDisk(in sandbox: URL, writesEnabled: Bool = true) -> ArtworkDiskStore {
    ArtworkDiskStore(rootDirectory: sandbox.appendingPathComponent("Sync/Artwork/v2", isDirectory: true),
                     writesEnabled: writesEnabled)
}

/// Simulate a transport that finishes an old image after its publication changes.
private actor DelayedArtworkTransport: HTTPTransport {
    private var sends = 0
    private var suspended: CheckedContinuation<HTTPResult, Error>?
    private var waiting: CheckedContinuation<Void, Never>?

    /// Delay the first image, then serve a different byte sequence.
    ///
    /// - Parameter request: Ephemeral artwork request.
    /// - Returns: Original or replacement fixture bytes.
    /// - Throws: Invalid requests outside the synthetic artwork URL.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.url?.path == "/fixture.png" else {
            throw FestivalAPIError.invalidResource
        }

        sends += 1
        if sends == 1 {
            return try await withCheckedThrowingContinuation { continuation in
                suspended = continuation
                waiting?.resume()
                waiting = nil
            }
        }
        return HTTPResult(
            status: 200, data: Data("replacement".utf8),
            headers: ["Content-Type": "image/png"]
        )
    }

    /// Wait until the first image is suspended, without sleeping.
    func waitForFirst() async {
        if suspended != nil { return }
        await withCheckedContinuation { continuation in waiting = continuation }
    }

    /// Release the original image even if its network task was canceled.
    func releaseOriginal() {
        suspended?.resume(returning: HTTPResult(
            status: 200, data: Data("obsolete".utf8),
            headers: ["Content-Type": "image/png"]
        ))
        suspended = nil
    }

    /// Count actual synthetic network requests.
    ///
    /// - Returns: Number of artwork downloads.
    func requestCount() -> Int { sends }
}

private actor CountingImageTransport: HTTPTransport {
    let data: Data
    private var sends = 0
    private var last: URLRequest?

    init(data: Data) {
        self.data = data
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        sends += 1
        last = request
        return HTTPResult(
            status: 200, data: data,
            headers: ["Content-Type": "image/png", "ETag": "\"fixture\""]
        )
    }

    func requestCount() -> Int { sends }
    func lastRequest() -> URLRequest? { last }
}

private actor FixedArtworkTransport: HTTPTransport {
    let result: HTTPResult
    private(set) var lastRequest: URLRequest?

    init(_ result: HTTPResult) { self.result = result }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        lastRequest = request
        return result
    }
}

private actor HeldArtworkTransport: HTTPTransport {
    private let data: Data
    private var continuation: CheckedContinuation<HTTPResult, Error>?
    private var waiting: CheckedContinuation<Void, Never>?
    private(set) var sends = 0

    init(data: Data) {
        self.data = data
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        sends += 1
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            waiting?.resume()
            waiting = nil
        }
    }

    func waitForRequest() async {
        if continuation != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }

    func release() {
        continuation?.resume(returning: HTTPResult(
            status: 200, data: data, headers: [
                "Content-Type": "image/png",
                "Content-Length": "\(data.count)",
            ]
        ))
        continuation = nil
    }

    func requestCount() -> Int { sends }
}

/// Clearing generation seven rejects an old in-flight response, not just NSCache.
@Test func publicationAdvanceRejectsLateArtworkAndCachesReplacement() async throws {
    let transport = DelayedArtworkTransport()
    let cache = ArtworkCache(transport: transport)
    let url = URL(string: "https://cdn2.unrealengine.com/fixture.png")!
    let original = Task { try await cache.load(url) }
    await transport.waitForFirst()
    await cache.clearForPublicationChange()
    let replacement = try await cache.load(url)
    await transport.releaseOriginal()

    await #expect(throws: CancellationError.self) {
        try await original.value
    }
    #expect(String(decoding: replacement.data, as: UTF8.self) == "replacement")
    #expect(!replacement.fromMemory)
    #expect((try await cache.load(url)).fromMemory)
    #expect(await transport.requestCount() == 2)
}

/// Cancelling the last consumer does not throw away nearly completed bytes.
@Test func cancelledArtworkWaiterKeepsTheEphemeralDownload() async throws {
    let transport = DelayedArtworkTransport()
    let cache = ArtworkCache(transport: transport)
    let url = URL(string: "https://cdn2.unrealengine.com/fixture.png")!
    let original = Task { try await cache.load(url) }
    await transport.waitForFirst()
    original.cancel()
    await transport.releaseOriginal()

    await #expect(throws: CancellationError.self) {
        try await original.value
    }
    let cached = try await cache.load(url)
    #expect(String(decoding: cached.data, as: UTF8.self) == "obsolete")
    #expect(cached.fromMemory)
    #expect(await transport.requestCount() == 1)
}

/// A disk hit never performs HTTP work and becomes the next process-memory read.
@Test func artworkCacheLoadsDiskBeforeNetwork() async throws {
    let data = try artworkFixture()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cache-disk-\(UUID().uuidString)")
        .appendingPathComponent("v1")
    defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
    let disk = ArtworkDiskStore(rootDirectory: root)
    let url = URL(string: "https://cdn2.unrealengine.com/disk.png")!
    try await disk.store(
        data, for: url, raw: "disk.png", etag: nil,
        lastModified: nil, contentType: "image/png"
    )
    let transport = CountingImageTransport(data: data)
    let cache = ArtworkCache(transport: transport, diskStore: disk)

    let diskHit = try await cache.load(url, raw: "disk.png")
    #expect(!(await cache.setWritesEnabled(true)))
    #expect(diskHit.data == data)
    #expect(diskHit.source == .disk)
    #expect(!diskHit.fromMemory)
    #expect((try await cache.load(url)).source == .memory)
    #expect(await transport.requestCount() == 0)
}

/// Bulk ensure writes through without decoding or warming the memory LRU.
@Test func ensureCachedIsDiskOnlyUntilAConsumerLoadsIt() async throws {
    let data = try artworkFixture()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cache-sync-\(UUID().uuidString)")
        .appendingPathComponent("v1")
    defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
    let disk = ArtworkDiskStore(rootDirectory: root)
    let transport = CountingImageTransport(data: data)
    let cache = ArtworkCache(transport: transport, diskStore: disk)
    let url = URL(string: "https://cdn2.unrealengine.com/sync.png")!

    try await cache.ensureCached(url, raw: "sync.png")
    #expect(await transport.requestCount() == 1)
    let loaded = try await cache.load(url, raw: "sync.png", allowNetwork: false)
    #expect(loaded.source == .disk)
    #expect(!loaded.fromMemory)
    #expect(await transport.requestCount() == 1)
}

@Test func interactiveArtworkJoinsBulkDownloadAndUpgradesMemoryCaching() async throws {
    let data = try artworkFixture()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cache-dedupe-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = cacheDisk(in: root)
    let transport = HeldArtworkTransport(data: data)
    let cache = ArtworkCache(transport: transport, diskStore: disk)
    let url = URL(string: "https://cdn2.unrealengine.com/dedupe.png")!
    let bulk = Task { try await cache.ensureCached(url, raw: "dedupe.png") }
    await transport.waitForRequest()
    let visible = Task { try await cache.load(url, raw: "dedupe.png") }
    await transport.release()
    try await bulk.value
    let payload = try await visible.value

    #expect(await transport.requestCount() == 1)
    #expect(payload.data == data)
    #expect((try await cache.load(url, allowNetwork: false)).source == .memory)
}

@Test func cancellingBulkOnlyWaiterCancelsBeforePersistence() async throws {
    let data = try artworkFixture()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cache-bulk-cancel-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = cacheDisk(in: root)
    let transport = HeldArtworkTransport(data: data)
    let cache = ArtworkCache(transport: transport, diskStore: disk)
    let url = URL(string: "https://cdn2.unrealengine.com/cancelled.png")!
    let bulk = Task { try await cache.ensureCached(url, raw: "cancelled.png") }
    await transport.waitForRequest()
    bulk.cancel()
    try? await Task.sleep(for: .milliseconds(10))
    await transport.release()

    do {
        try await bulk.value
        Issue.record("Cancelled bulk waiter unexpectedly completed")
    } catch {
        #expect(error is CancellationError)
    }
    #expect(!(await cache.isCached(url)))
}

/// Network-free lookup and persistence OFF never leak HTTP or durable bytes.
@Test func artworkCacheHonorsDiskOnlyAndPersistenceOff() async throws {
    let data = try artworkFixture()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cache-off-\(UUID().uuidString)")
        .appendingPathComponent("v1")
    defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
    let disk = ArtworkDiskStore(rootDirectory: root)
    let transport = CountingImageTransport(data: data)
    let cache = ArtworkCache(transport: transport, diskStore: disk)
    let url = URL(string: "https://cdn2.unrealengine.com/off.png")!
    await #expect(throws: FestivalAPIError.artworkNotCached) {
        try await cache.load(url, raw: "off.png", allowNetwork: false)
    }
    #expect(await transport.requestCount() == 0)

    _ = try await cache.load(url, raw: "off.png")
    #expect(await disk.contains(url))
    #expect(await cache.setWritesEnabled(false))
    #expect(await disk.contains(url))
    let retained = try await cache.load(url, raw: "off.png", allowNetwork: false)
    #expect(retained.source == .memory || retained.source == .disk)
    await cache.clearSyncedArtwork()
    #expect(!(await disk.contains(url)))
}

@Test func artworkCacheOffKeepsVisibleMemoryAndDiskReadsButBlocksBulkWrites() async throws {
    let data = try artworkFixture()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cache-off-reads-\(UUID().uuidString)")
        .appendingPathComponent("v2")
    defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
    let disk = ArtworkDiskStore(rootDirectory: root)
    let transport = CountingImageTransport(data: data)
    let suiteName = "fst-cache-off-reads-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    defaults.set(true, forKey: ArtworkSettingsKey.syncEnabled.rawValue)
    let gate = ArtworkNetworkGate.open()
    gate.syncDefaults(defaults)
    let cache = ArtworkCache(transport: transport, diskStore: disk, networkGate: gate)
    let url = URL(string: "https://cdn2.unrealengine.com/off-reads.png")!
    let loaded = try await cache.load(url, raw: "off-reads.png")
    #expect(loaded.source == .network)
    #expect(await cache.isCached(url))
    #expect(await cache.setWritesEnabled(false))

    let memory = try await cache.load(
        url, raw: "off-reads.png", allowNetwork: false
    )
    #expect(memory.source == .memory)
    #expect(await cache.isCached(url))
    await #expect(throws: FestivalAPIError.artworkNetworkBlocked) {
        try await cache.ensureCached(
            URL(string: "https://cdn2.unrealengine.com/not-written.png")!,
            raw: "not-written.png"
        )
    }
    #expect(await transport.requestCount() == 1)
}

@Test func artworkCacheBlocksCellularOffBeforeTransport() async {
    let gate = ArtworkNetworkGate.open()
    gate.update(
        pathKnown: true, pathSatisfied: true, constrained: false,
        expensive: true, lowPower: false, sceneActive: true
    )
    let defaults = UserDefaults(
        suiteName: "fst-cache-cellular-\(UUID().uuidString)"
    )!
    defaults.set(false, forKey: "fst.settings.syncOnCellular")
    defaults.set(false, forKey: "fst.settings.imageArtOnCellular")
    gate.syncDefaults(defaults)
    let transport = CountingImageTransport(data: Data())
    let cache = ArtworkCache(transport: transport, networkGate: gate)
    await #expect(throws: FestivalAPIError.artworkNetworkBlocked) {
        try await cache.load(
            URL(string: "https://cdn2.unrealengine.com/cellular.png")!
        )
    }
    #expect(await transport.requestCount() == 0)
}

@Test func artworkCacheScopesExpensiveFlagsAndRejectsCaptivePortal() async throws {
    let data = try artworkFixture()
    let gate = ArtworkNetworkGate.open()
    gate.update(
        pathKnown: true, pathSatisfied: true, constrained: false,
        expensive: true, lowPower: false, sceneActive: true
    )
    let defaults = try #require(
        UserDefaults(suiteName: "fst-cache-request-\(UUID().uuidString)")
    )
    defaults.set(false, forKey: ArtworkSettingsKey.syncOnCellular.rawValue)
    defaults.set(true, forKey: ArtworkSettingsKey.imageArtOnCellular.rawValue)
    gate.syncDefaults(defaults)
    let transport = CountingImageTransport(data: data)
    let cache = ArtworkCache(transport: transport, networkGate: gate)
    _ = try await cache.load(
        URL(string: "https://cdn2.unrealengine.com/request.png")!,
        scope: .onDemand
    )
    let request = try #require(await transport.lastRequest())
    #expect(request.allowsExpensiveNetworkAccess)
    #expect(!request.allowsConstrainedNetworkAccess)
    #expect(request.timeoutInterval == 15)

    let captive = FixedArtworkTransport(HTTPResult(
        status: 200, data: Data("<html>".utf8),
        headers: ["Content-Type": "text/html; charset=utf-8"]
    ))
    let blockedCache = ArtworkCache(transport: captive, networkGate: gate)
    await #expect(throws: FestivalAPIError.captivePortalOrUnreachable) {
        try await blockedCache.load(
            URL(string: "https://cdn2.unrealengine.com/portal.png")!,
            scope: .onDemand
        )
    }
}

@Test func artworkCacheFlushPersistenceSweepsStaleDiskHelpersWhileWritesOff() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cache-maintenance-\(UUID().uuidString)")
        .appendingPathComponent("Sync/Artwork/v2")
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let disk = ArtworkDiskStore(rootDirectory: root, startupHygiene: .manual)
    let stale = root.appendingPathComponent("tmp/stale.img.tmp")
    try FileManager.default.createDirectory(
        at: stale.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try Data("stale".utf8).write(to: stale)
    try FileManager.default.setAttributes(
        [.modificationDate: Date.now.addingTimeInterval(-601)],
        ofItemAtPath: stale.path
    )
    let cache = ArtworkCache(diskStore: disk)
    #expect(await cache.setWritesEnabled(false))

    await cache.flushPersistence()

    #expect(!FileManager.default.fileExists(atPath: stale.path))
}

@Test func loadSkipsDiskWhenIndexSaysAbsent() async {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cache-index-miss-\(UUID().uuidString)")
        .appendingPathComponent("Sync/Artwork/v2")
    defer { try? FileManager.default.removeItem(
        at: root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    ) }
    let disk = ArtworkDiskStore(
        rootDirectory: root, startupHygiene: .manual
    )
    let transport = CountingImageTransport(data: Data())
    let cache = ArtworkCache(transport: transport, diskStore: disk)
    let url = URL(string: "https://cdn2.unrealengine.com/missing.png")!

    #expect(!cache.mayContainCached(url: url))
    await #expect(throws: FestivalAPIError.artworkNotCached) {
        try await cache.load(url, allowNetwork: false)
    }
    #expect(await transport.requestCount() == 0)
}

@Test func loadRechecksMemoryAfterDiskAwait() async throws {
    let data = try artworkFixture()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cache-memory-race-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = cacheDisk(in: root)
    let transport = CountingImageTransport(data: data)
    let cache = ArtworkCache(transport: transport, diskStore: disk)
    let url = URL(string: "https://cdn2.unrealengine.com/memory-race.png")!
    try await disk.store(
        data, for: url, raw: "memory-race.png", etag: nil,
        lastModified: nil, contentType: "image/png"
    )

    async let first = cache.load(url, allowNetwork: false)
    async let second = cache.load(url, allowNetwork: false)
    let payloads = try await (first, second)

    #expect(payloads.0.data == data)
    #expect(payloads.1.data == data)
    #expect((try await cache.load(url, allowNetwork: false)).source == .memory)
    #expect(await transport.requestCount() == 0)
}

@Test func syncOffLoadPrefersLocalBytes() async throws {
    let data = try artworkFixture()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cache-sync-off-local-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = cacheDisk(in: root)
    let transport = CountingImageTransport(data: Data("network".utf8))
    let cache = ArtworkCache(transport: transport, diskStore: disk)
    let url = URL(string: "https://cdn2.unrealengine.com/local-first.png")!
    try await disk.store(
        data, for: url, raw: "local-first.png", etag: nil,
        lastModified: nil, contentType: "image/png"
    )
    #expect(await cache.setWritesEnabled(false))

    let payload = try await cache.load(
        url, raw: "local-first.png", allowNetwork: false
    )

    #expect(payload.data == data)
    #expect(payload.source == .disk)
    #expect(await transport.requestCount() == 0)
}

@Test func syncOnPromotesMemoryArtworkOnceToTheExpectedSHA() async throws {
    let data = try artworkFixture()
    let sha = ArtworkHTTPError.digest(data)
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-memory-promotion-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = cacheDisk(in: root, writesEnabled: false)
    let cache = ArtworkCache(
        transport: CountingImageTransport(data: data),
        diskStore: disk, writesEnabled: false
    )
    let url = URL(string: "https://cdn2.unrealengine.com/promoted.png")!
    _ = try await cache.load(url, raw: "promoted.png")
    #expect(!(await disk.contains(url)))

    #expect(await cache.setWritesEnabled(true))
    let candidate = ArtworkPromotionCandidate(
        url: url, raw: "promoted.png", expectedSHA256: sha,
        expectedBytes: Int64(data.count), contentType: "image/png"
    )
    let report = await cache.promoteMemoryToDisk([candidate])

    #expect(report == .init(
        promoted: 1, alreadyOnDisk: 0, mismatched: 0,
        notInMemory: 0, failed: 0, interrupted: 0
    ))
    #expect(await disk.contains(sha256: sha))
    #expect(await cache.promoteMemoryToDisk([candidate]) == .none)
}

@Test func memoryPromotionSkipsSizeAndSHAMismatchesWithoutTouchingMemory() async throws {
    let data = try artworkFixture()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-memory-mismatch-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = cacheDisk(in: root, writesEnabled: false)
    let transport = CountingImageTransport(data: data)
    let cache = ArtworkCache(
        transport: transport, diskStore: disk, writesEnabled: false
    )
    let url = URL(string: "https://cdn2.unrealengine.com/mismatch.png")!
    _ = try await cache.load(url, raw: "mismatch.png")
    let recency = await cache.retainedRecency
    #expect(await cache.setWritesEnabled(true))

    let report = await cache.promoteMemoryToDisk([
        ArtworkPromotionCandidate(
            url: url, raw: "mismatch.png",
            expectedSHA256: ArtworkHTTPError.digest(data),
            expectedBytes: Int64(data.count + 1)
        ),
        ArtworkPromotionCandidate(
            url: url, raw: "mismatch.png",
            expectedSHA256: String(repeating: "0", count: 64),
            expectedBytes: Int64(data.count)
        ),
    ])

    #expect(report.mismatched == 2)
    #expect(report.promoted == 0)
    #expect(await cache.storageSnapshot().count == 0)
    #expect(await cache.retainedRecency == recency)
    #expect((try await cache.load(url, allowNetwork: false)).source == .memory)
    #expect(await transport.requestCount() == 1)
}

@Test func urlPromotionUsesSelfDigestAndRejectsUnknownMagicBytes() async throws {
    let data = try artworkFixture()
    let sha = ArtworkHTTPError.digest(data)
    let validRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-url-promotion-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: validRoot) }
    let validDisk = cacheDisk(in: validRoot, writesEnabled: false)
    let validCache = ArtworkCache(
        transport: CountingImageTransport(data: data),
        diskStore: validDisk, writesEnabled: false
    )
    let validURL = URL(string: "https://cdn2.unrealengine.com/url.png")!
    _ = try await validCache.load(validURL, raw: "url.png")
    #expect(await validCache.setWritesEnabled(true))
    let validReport = await validCache.promoteMemoryToDisk([
        ArtworkPromotionCandidate(url: validURL, raw: "url.png")
    ])
    #expect(validReport.promoted == 1)
    #expect(await validDisk.contains(validURL))
    #expect(await validDisk.contains(sha256: sha))

    let invalidRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-url-magic-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: invalidRoot) }
    let invalidDisk = cacheDisk(in: invalidRoot, writesEnabled: false)
    let invalidCache = ArtworkCache(
        transport: FixedArtworkTransport(.init(
            status: 200, data: Data("not-an-image".utf8),
            headers: ["Content-Type": "image/png"]
        )),
        diskStore: invalidDisk,
        writesEnabled: false
    )
    let invalidURL = URL(string: "https://cdn2.unrealengine.com/invalid.png")!
    _ = try await invalidCache.load(invalidURL, raw: "invalid.png")
    #expect(await invalidCache.setWritesEnabled(true))
    let invalidReport = await invalidCache.promoteMemoryToDisk([
        ArtworkPromotionCandidate(url: invalidURL, raw: "invalid.png")
    ])
    #expect(invalidReport.failed == 1)
    #expect(invalidReport.promoted == 0)
    #expect(!(await invalidDisk.contains(invalidURL)))
}

@Test func promotionArmingSurvivesCancelAndDisarmsOnOffOrClear() async throws {
    let data = try artworkFixture()
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-promotion-arming-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let disk = cacheDisk(in: root, writesEnabled: false)
    let cache = ArtworkCache(
        transport: CountingImageTransport(data: data),
        diskStore: disk, writesEnabled: false
    )
    let url = URL(string: "https://cdn2.unrealengine.com/armed.png")!
    _ = try await cache.load(url, raw: "armed.png")
    #expect(await cache.setWritesEnabled(true))
    let candidate = ArtworkPromotionCandidate(
        url: url, raw: "armed.png",
        expectedSHA256: ArtworkHTTPError.digest(data),
        expectedBytes: Int64(data.count),
        contentType: "image/png"
    )
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return await cache.promoteMemoryToDisk([candidate])
    }
    let interrupted = await cancelled.value
    #expect(interrupted.interrupted == 1)

    let completed = await cache.promoteMemoryToDisk([candidate])
    #expect(completed.promoted == 1)
    #expect(await cache.promoteMemoryToDisk([candidate]) == .none)
    await disk.setWritesEnabled(false)
    #expect(!(await cache.setWritesEnabled(true)))
    #expect(await disk.writesEnabled)

    #expect(await cache.setWritesEnabled(false))
    #expect(await cache.promoteMemoryToDisk([candidate]) == .none)
    #expect(await cache.setWritesEnabled(true))
    await cache.clearSyncedArtwork()
    #expect(await cache.promoteMemoryToDisk([candidate]) == .none)
    await cache.clearForPublicationChange()
    #expect(await cache.promoteMemoryToDisk([candidate]) == .none)
}

@Test func inFlightArtworkRechecksPersistencePolicyAtCompletion() async throws {
    let data = try artworkFixture()
    let offRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-in-flight-off-on-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: offRoot) }
    let offDisk = cacheDisk(in: offRoot, writesEnabled: false)
    let offTransport = HeldArtworkTransport(data: data)
    let offCache = ArtworkCache(
        transport: offTransport, diskStore: offDisk,
        networkGate: .open(), writesEnabled: false
    )
    let offURL = URL(string: "https://cdn2.unrealengine.com/off-on.png")!
    let startedOff = Task { try await offCache.load(offURL, raw: "off-on.png") }
    await offTransport.waitForRequest()
    #expect(await offCache.setWritesEnabled(true))
    await offTransport.release()
    _ = try await startedOff.value
    #expect(await offDisk.contains(offURL))

    let onRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-in-flight-on-off-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: onRoot) }
    let onDisk = cacheDisk(in: onRoot)
    let onTransport = HeldArtworkTransport(data: data)
    let onCache = ArtworkCache(
        transport: onTransport, diskStore: onDisk,
        networkGate: .open()
    )
    let onURL = URL(string: "https://cdn2.unrealengine.com/on-off.png")!
    let startedOn = Task { try await onCache.load(onURL, raw: "on-off.png") }
    await onTransport.waitForRequest()
    #expect(await onCache.setWritesEnabled(false))
    await onTransport.release()
    _ = try await startedOn.value
    #expect(!(await onDisk.contains(onURL)))
    #expect((try await onCache.load(onURL, allowNetwork: false)).source == .memory)
}

@Test func rememberingArtworkKeepsOneLRURecencyEntry() async throws {
    let data = try artworkFixture()
    let transport = CountingImageTransport(data: data)
    let cache = ArtworkCache(transport: transport)
    let url = URL(string: "https://cdn2.unrealengine.com/lru.png")!

    _ = try await cache.load(url)
    #expect(await cache.retainedRecency == [url])
    _ = try await cache.load(url)
    #expect(await cache.retainedRecency == [url])
}

private actor PromotionTestGate {
    private var entered = false
    private var enteredWaiter: CheckedContinuation<Void, Never>?
    private var released = false
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pause() async {
        entered = true
        enteredWaiter?.resume()
        enteredWaiter = nil
        if !released {
            await withCheckedContinuation { releaseWaiter = $0 }
        }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { enteredWaiter = $0 }
    }

    func release() {
        released = true
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

@Test func cancelledEmptyPromotionKeepsFlagArmedAndSniffsJPEGAndWebP() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-cancel-empty-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let data = try artworkFixture()
    let transport = CountingImageTransport(data: data)
    let disk = cacheDisk(in: root, writesEnabled: false)
    let cache = ArtworkCache(
        transport: transport, diskStore: disk,
        networkGate: .open(), writesEnabled: false
    )
    let url = URL(string: "https://cdn2.unrealengine.com/armed.png")!
    _ = try await cache.load(url, raw: "armed.png")
    #expect(await cache.setWritesEnabled(true))

    let gate = PromotionTestGate()
    await cache.setDebugPromotionPauseHook { await gate.pause() }
    let inFlight = Task { await cache.promoteMemoryToDisk([]) }
    await gate.waitUntilEntered()
    inFlight.cancel()
    await gate.release()
    let cancelledReport = await inFlight.value
    #expect(cancelledReport.interrupted == 1)

    // Subsequent uncancelled pass must still see memoryPromotionPending == true.
    await cache.setDebugPromotionPauseHook(nil)
    let report = await cache.promoteMemoryToDisk([
        ArtworkPromotionCandidate(url: url, raw: "armed.png")
    ])
    #expect(report.promoted == 1)
    #expect(await disk.contains(url))

    // Magic-byte sniffing for JPEG and WebP.
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
    let webp = Data([0x52, 0x49, 0x46, 0x46, 0x24, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50])
    #expect(ArtworkCache.sniffImageContentType(jpeg) == "image/jpeg")
    #expect(ArtworkCache.sniffImageContentType(webp) == "image/webp")
}

@Test func rearmedPromotionIsNotDisarmedByPriorToggleGeneration() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("fst-rearm-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let data = try artworkFixture()
    let transport = CountingImageTransport(data: data)
    let disk = cacheDisk(in: root, writesEnabled: false)
    let cache = ArtworkCache(
        transport: transport, diskStore: disk,
        networkGate: .open(), writesEnabled: false
    )
    let url1 = URL(string: "https://cdn2.unrealengine.com/rearm-1.png")!
    let url2 = URL(string: "https://cdn2.unrealengine.com/rearm-2.png")!
    _ = try await cache.load(url1, raw: "rearm-1.png")
    #expect(await cache.setWritesEnabled(true))

    // Suspend pass 1 mid-flight, then overlap OFF -> load url2 -> ON before pass 1 finishes.
    let gate = PromotionTestGate()
    await cache.setDebugPromotionPauseHook { await gate.pause() }
    let firstPass = Task {
        await cache.promoteMemoryToDisk([
            ArtworkPromotionCandidate(url: url1, raw: "rearm-1.png")
        ])
    }
    await gate.waitUntilEntered()
    await cache.setDebugPromotionPauseHook(nil)
    #expect(await cache.setWritesEnabled(false))
    _ = try await cache.load(url2, raw: "rearm-2.png")
    #expect(await cache.setWritesEnabled(true))
    await gate.release()

    let firstReport = await firstPass.value
    #expect(firstReport.interrupted == 1)

    // The older pass must not have disarmed the newer OFF -> ON arming generation.
    let secondReport = await cache.promoteMemoryToDisk([
        ArtworkPromotionCandidate(url: url1, raw: "rearm-1.png"),
        ArtworkPromotionCandidate(url: url2, raw: "rearm-2.png"),
    ])
    #expect(secondReport.promoted == 2)
    #expect(await disk.contains(url1))
    #expect(await disk.contains(url2))
}
