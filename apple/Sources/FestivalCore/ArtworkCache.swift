import CryptoKit
import Darwin
import Foundation
import OSLog

/// Network policy class for one artwork byte request.
public enum ArtworkRequestScope: Sendable, Hashable {
    case onDemand
    case backdrop
    case bulk
}

/// Where a successful artwork byte payload originated.
public enum ArtworkSource: Sendable, Equatable {
    case memory
    case disk
    case network
}

/// Artwork bytes with explicit process-memory and transport origin indicators.
public struct ArtworkPayload: Sendable {
    public let data: Data
    public let fromMemory: Bool
    public let source: ArtworkSource
}

/// One resident artwork candidate that may be promoted to durable storage.
public struct ArtworkPromotionCandidate: Sendable, Hashable {
    public let url: URL
    public let raw: String
    public let expectedSHA256: String?
    public let expectedBytes: Int64?
    public let contentType: String?

    public init(
        url: URL, raw: String, expectedSHA256: String? = nil,
        expectedBytes: Int64? = nil, contentType: String? = nil
    ) {
        self.url = url
        self.raw = raw
        self.expectedSHA256 = expectedSHA256
        self.expectedBytes = expectedBytes
        self.contentType = contentType
    }
}

/// Outcome of promoting process-memory artwork into the durable cache.
public struct ArtworkPromotionReport: Sendable, Equatable {
    public let promoted: Int
    public let alreadyOnDisk: Int
    public let mismatched: Int
    public let notInMemory: Int
    public let failed: Int
    public let interrupted: Int

    public static let none = ArtworkPromotionReport(
        promoted: 0, alreadyOnDisk: 0, mismatched: 0,
        notInMemory: 0, failed: 0, interrupted: 0
    )

    public init(
        promoted: Int, alreadyOnDisk: Int, mismatched: Int,
        notInMemory: Int, failed: Int, interrupted: Int
    ) {
        self.promoted = promoted
        self.alreadyOnDisk = alreadyOnDisk
        self.mismatched = mismatched
        self.notInMemory = notInMemory
        self.failed = failed
        self.interrupted = interrupted
    }
}

/// HTTP failure metadata needed by the bounded sync engine.
public struct ArtworkHTTPError: LocalizedError, Sendable {
    public let status: Int
    public let retryAfter: String?

    public init(status: Int, retryAfter: String? = nil) {
        self.status = status
        self.retryAfter = retryAfter
    }

    public var errorDescription: String? {
        FestivalAPIError.httpStatus(status).localizedDescription
    }

    static func scopeAllowed(
        _ scope: ArtworkRequestScope, gate: ArtworkNetworkGate
    ) -> Bool {
        switch scope {
        case .onDemand: gate.allowsOnDemand
        case .backdrop: gate.allowsBackdrop
        case .bulk: gate.allowsBulk
        }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Process-lifetime memory cache with optional local-first persistent backing.
public actor ArtworkCache {
    private struct ResidentPromotion: Sendable {
        let candidate: ArtworkPromotionCandidate
        let data: Data
    }

    private final class Download: @unchecked Sendable {
        let token: UUID
        let task: Task<Data, Error>
        var cacheInMemory = false
        var waiters: [UUID: ArtworkRequestScope] = [:]
        var everHadInteractiveWaiter = false

        init(token: UUID, task: Task<Data, Error>, cacheInMemory: Bool) {
            self.token = token
            self.task = task
            self.cacheInMemory = cacheInMemory
        }
    }

    private static let log = Logger(
        subsystem: "com.sfenton.festivalscoretracker", category: "artwork-cache"
    )
    private let interactiveTransport: any HTTPTransport
    private let bulkTransport: any HTTPTransport
    private let images = NSCache<NSURL, NSData>()
    private let diskStore: ArtworkDiskStore?
    private var retained: [URL: Data] = [:]
    private(set) var retainedRecency: [URL] = []
    private var memoryURLs: Set<URL> = []
    private var retainedBytes = 0
    private let retainedByteLimit: Int
    private let retainedEntryLimit = 64
    private var inFlight: [URL: Download] = [:]
    private var generation = 0
    private var memoryPromotionPending = false
    private var memoryPromotionArmGeneration: UInt64 = 0
    #if DEBUG
    private var debugPromotionPauseHook: (@Sendable () async -> Void)?
    #endif
    private var lastDiskMaintenanceAt: Date?
    public private(set) var writesEnabled: Bool
    public nonisolated let networkGate: ArtworkNetworkGate
    private let wallTimeoutOverride: TimeInterval?

    /// Whether this cache is backed by a durable disk store.
    public nonisolated var hasDiskStore: Bool { diskStore != nil }

    /// Use the same ephemeral transport contract as the JSON client.
    ///
    /// - Parameters:
    ///   - transport: Injectable, disk-cache-free HTTP transport.
    ///   - memoryLimit: Maximum raw-artwork bytes retained within this process.
    ///   - diskStore: Optional app-owned persistence. Bare tests default to memory only.
    ///   - wallTimeoutOverride: Optional per-request wall timeout override for deterministic tests.
    public init(
        transport: (any HTTPTransport)? = nil,
        bulkTransport: (any HTTPTransport)? = nil,
        memoryLimit: Int = 32_000_000,
        diskStore: ArtworkDiskStore? = nil,
        networkGate: ArtworkNetworkGate = .open(),
        writesEnabled: Bool = true,
        wallTimeoutOverride: TimeInterval? = nil
    ) {
        self.interactiveTransport = transport
            ?? URLSessionHTTPTransport(maximumConnectionsPerHost: 6)
        self.bulkTransport = bulkTransport ?? transport
            ?? URLSessionHTTPTransport(maximumConnectionsPerHost: 4)
        self.diskStore = diskStore
        self.networkGate = networkGate
        self.writesEnabled = writesEnabled
        self.wallTimeoutOverride = wallTimeoutOverride
        images.totalCostLimit = max(1, memoryLimit)
        retainedByteLimit = max(1, min(memoryLimit, 16_000_000))
    }

    /// Discard old in-process art when a caller explicitly advances a generation.
    public func clearForPublicationChange() {
        generation += 1
        memoryPromotionPending = false
        clearMemory()
        cancelDownloads()
    }

    /// Reuse memory first, then disk, coalescing any permitted network request.
    ///
    /// - Parameters:
    ///   - url: HTTPS CDN or loopback fixture image URL.
    ///   - raw: Exact raw album-art string persisted with a network result.
    ///   - allowNetwork: False prevents any HTTP byte transfer and yields a miss.
    /// - Returns: Validated bytes and their origin.
    /// - Throws: Cache miss, HTTP, validation or cancellation failures.
    public func load(
        _ url: URL, raw: String? = nil, allowNetwork: Bool = true,
        expectedSHA256: String? = nil, scope: ArtworkRequestScope = .onDemand
    ) async throws -> ArtworkPayload {
        try Task.checkCancellation()
        if let bytes = retained[url] {
            touch(url)
            return ArtworkPayload(data: bytes, fromMemory: true, source: .memory)
        }
        if let cached = images.object(forKey: url as NSURL) {
            let bytes = cached as Data
            remember(bytes, for: url)
            return ArtworkPayload(data: bytes, fromMemory: true, source: .memory)
        }
        if let diskStore,
           expectedSHA256.map({ diskStore.mayContain(sha256: $0) })
                ?? diskStore.mayContain(url: url),
           let bytes = await {
               if let expectedSHA256 { return await diskStore.load(sha256: expectedSHA256) }
               return await diskStore.load(url)
           }() {
            remember(bytes, for: url)
            return ArtworkPayload(data: bytes, fromMemory: false, source: .disk)
        }
        if let bytes = retained[url] {
            touch(url)
            return ArtworkPayload(data: bytes, fromMemory: true, source: .memory)
        }
        if let cached = images.object(forKey: url as NSURL) {
            let bytes = cached as Data
            remember(bytes, for: url)
            return ArtworkPayload(data: bytes, fromMemory: true, source: .memory)
        }
        guard allowNetwork else { throw FestivalAPIError.artworkNotCached }
        if !networkGate.snapshot.pathKnown {
            _ = await networkGate.waitForInitialPath()
        }
        guard Self.scopeAllowed(scope, gate: networkGate) else {
            throw FestivalAPIError.artworkNetworkBlocked
        }
        let joined = sharedDownload(
            url, raw: raw, cacheInMemory: true,
            expectedSHA256: expectedSHA256, scope: scope
        )
        let data = try await awaitDownload(
            joined.download, url: url, waiter: joined.waiter
        )
        try Task.checkCancellation()
        if retained[url] == nil {
            remember(data, for: url)
        }
        return ArtworkPayload(data: data, fromMemory: false, source: .network)
    }

    /// Populate the disk store for sync without decoding or inserting bytes in memory.
    ///
    /// - Parameters:
    ///   - url: Exact canonical artwork URL.
    ///   - raw: Exact service raw path retained for cold-start seeding.
    public func ensureCached(_ url: URL, raw: String? = nil) async throws {
        guard writesEnabled, let diskStore, networkGate.allowsBulk else {
            throw FestivalAPIError.artworkNetworkBlocked
        }
        if await diskStore.contains(url) { return }
        let joined = sharedDownload(
            url, raw: raw, priority: .utility, cacheInMemory: false,
            expectedSHA256: nil, scope: .bulk
        )
        _ = try await awaitDownload(
            joined.download, url: url, waiter: joined.waiter
        )
        try Task.checkCancellation()
    }

    /// Check persistent availability without a disk read, decode or memory insert.
    ///
    /// - Parameter url: Exact canonical artwork URL.
    /// - Returns: True when a disk entry and matching blob are present.
    public func isCached(_ url: URL) async -> Bool {
        guard let diskStore else { return false }
        return await diskStore.contains(url)
    }

    /// Check a validated sync object without reading or decoding it.
    public func isCached(sha256: String) async -> Bool {
        guard let diskStore else { return false }
        return await diskStore.contains(sha256: sha256)
    }

    /// Cheap persistent-cache superset check without entering the disk-store actor.
    public nonisolated func mayContainCached(url: URL) -> Bool {
        diskStore?.mayContain(url: url) ?? false
    }

    /// Cheap persistent-cache superset check without entering the disk-store actor.
    public nonisolated func mayContainCached(sha256: String) -> Bool {
        diskStore?.mayContain(sha256: sha256) ?? false
    }

    /// Check direct URL entries with one disk-store hop.
    public func cachedURLs(in urls: [URL]) async -> Set<URL> {
        guard let diskStore else { return [] }
        return await diskStore.cachedURLs(in: urls)
    }

    /// Check catalog references against both legacy URL and SHA-addressed entries.
    public func cachedReferences(
        in references: [ArtworkSyncReference]
    ) async -> Set<URL> {
        guard let diskStore else { return [] }
        return await diskStore.cachedReferences(in: references)
    }

    /// Check SHA entries with one disk-store hop.
    public func cachedSHAs(in shas: Set<String>) async -> Set<String> {
        guard let diskStore else { return [] }
        return await diskStore.cachedSHAs(in: shas)
    }

    /// Commit bytes already verified by the sync API client.
    public func storeSyncObject(
        _ data: Data, item: SyncArtworkItem, contentType: String
    ) async throws {
        guard writesEnabled, let diskStore else { return }
        try await diskStore.store(
            data, sha256: item.sha256, raw: item.raw, contentType: contentType
        )
        networkGate.notifyLocalCacheUpdated()
    }

    /// Reconcile CDN-on-demand entries with a confirmed public sync domain.
    public func reconcileWithSync(
        referencedShas: Set<String>, syncedRaws: Set<String>,
        pruneUnreferenced: Bool
    ) async -> Set<String> {
        guard writesEnabled, let diskStore else { return [] }
        return await diskStore.reconcileWithSync(
            referencedShas: referencedShas, syncedRaws: syncedRaws,
            pruneUnreferenced: pruneUnreferenced
        )
    }

    /// Remove one confirmed orphan and all decoded memory copies.
    public func removeSyncObject(sha256: String, raws: Set<String> = []) async {
        await diskStore?.remove(sha256: sha256)
        for url in retained.keys where raws.contains(url.lastPathComponent) {
            retained[url] = nil
            images.removeObject(forKey: url as NSURL)
        }
    }

    /// Drop a legacy URL reference now that its SHA-addressed object exists.
    public func removeLegacyURL(_ url: URL) async {
        await diskStore?.removeLegacyURL(url)
    }

    /// Evict memory and mark disk entries by the latest validated reference set.
    ///
    /// - Parameter urls: Canonical catalogue plus Shop artwork URLs.
    public func retain(
        urls: [URL], rawByURL: [URL: String] = [:]
    ) async {
        let allowed = Set(urls)
        for url in memoryURLs.subtracting(allowed) {
            retained.removeValue(forKey: url).map { retainedBytes -= $0.count }
            retainedRecency.removeAll { $0 == url }
            images.removeObject(forKey: url as NSURL)
            memoryURLs.remove(url)
        }
        if let diskStore, writesEnabled {
            await diskStore.retain(urls: urls, rawByURL: rawByURL)
        }
    }

    /// Allow or pause future disk writes without changing memory or disk reads.
    @discardableResult
    public func setWritesEnabled(_ enabled: Bool) async -> Bool {
        let changed = writesEnabled != enabled
        if changed {
            writesEnabled = enabled
            memoryPromotionPending = enabled
            if enabled {
                memoryPromotionArmGeneration &+= 1
            } else {
                cancelBulkDownloads()
            }
        }
        await diskStore?.setWritesEnabled(enabled)
        return changed
    }

    /// Persist resident encoded bytes once after Album Art Sync becomes writable.
    ///
    /// - Parameter candidates: Canonical artwork references known to the current pass.
    /// - Returns: Promotion counts without changing memory-LRU or notifying recovery observers.
    public func promoteMemoryToDisk(
        _ candidates: [ArtworkPromotionCandidate]
    ) async -> ArtworkPromotionReport {
        guard !Task.isCancelled else {
            return ArtworkPromotionReport(
                promoted: 0, alreadyOnDisk: 0, mismatched: 0,
                notInMemory: 0, failed: 0, interrupted: 1
            )
        }
        guard memoryPromotionPending, writesEnabled,
              let diskStore, await diskStore.writesEnabled else {
            return .none
        }
        let startGeneration = generation
        let startArmGeneration = memoryPromotionArmGeneration
        guard !Task.isCancelled else {
            return ArtworkPromotionReport(
                promoted: 0, alreadyOnDisk: 0, mismatched: 0,
                notInMemory: 0, failed: 0, interrupted: 1
            )
        }
        var promoted = 0
        var alreadyOnDisk = 0
        var mismatched = 0
        var notInMemory = 0
        var failed = 0
        var interrupted = 0
        var residents: [ResidentPromotion] = []
        var seenSHAs: Set<String> = []

        for candidate in candidates {
            guard let data = retained[candidate.url]
                    ?? (images.object(forKey: candidate.url as NSURL) as Data?) else {
                notInMemory += 1
                continue
            }
            if let expectedBytes = candidate.expectedBytes,
               Int64(data.count) != expectedBytes {
                mismatched += 1
                continue
            }
            if let sha = candidate.expectedSHA256,
               !seenSHAs.insert(sha).inserted {
                continue
            }
            residents.append(.init(candidate: candidate, data: data))
        }

        let cachedSHAs = await cachedSHAs(in: Set(
            residents.compactMap(\.candidate.expectedSHA256)
        ))
        let urlCandidates = residents.filter {
            $0.candidate.expectedSHA256 == nil
        }
        let cachedURLs = await cachedReferences(in: urlCandidates.map {
            ArtworkSyncReference(url: $0.candidate.url, raw: $0.candidate.raw)
        })
        #if DEBUG
        if let hook = debugPromotionPauseHook {
            await hook()
        }
        #endif
        var persistentIOFailure = false

        for resident in residents {
            guard !Task.isCancelled, generation == startGeneration,
                  memoryPromotionArmGeneration == startArmGeneration,
                  writesEnabled else {
                interrupted = 1
                break
            }
            let candidate = resident.candidate
            if let sha = candidate.expectedSHA256,
               cachedSHAs.contains(sha) {
                alreadyOnDisk += 1
                continue
            }
            if candidate.expectedSHA256 == nil,
               cachedURLs.contains(candidate.url) {
                alreadyOnDisk += 1
                continue
            }
            do {
                let contentType = candidate.contentType
                    ?? Self.sniffImageContentType(resident.data)
                guard let contentType else {
                    failed += 1
                    continue
                }
                let stored: Bool
                if let sha = candidate.expectedSHA256 {
                    try await diskStore.store(
                        resident.data, sha256: sha, raw: candidate.raw,
                        contentType: contentType
                    )
                    stored = await diskStore.contains(sha256: sha)
                } else {
                    try await diskStore.store(
                        resident.data, for: candidate.url, raw: candidate.raw,
                        etag: nil, lastModified: nil, contentType: contentType
                    )
                    stored = await diskStore.contains(candidate.url)
                }
                if stored { promoted += 1 }
            } catch FestivalAPIError.invalidArtwork {
                mismatched += 1
            } catch {
                let nsError = error as NSError
                if error is CancellationError {
                    interrupted = 1
                    break
                }
                if nsError.domain == NSPOSIXErrorDomain,
                   nsError.code == Int(EWOULDBLOCK) {
                    interrupted = 1
                    break
                }
                failed += 1
                if nsError.domain == NSPOSIXErrorDomain,
                   [Int(EACCES), Int(EIO)].contains(nsError.code)
                    || (nsError.domain == NSCocoaErrorDomain
                        && nsError.code == CocoaError.Code.fileWriteOutOfSpace.rawValue) {
                    persistentIOFailure = true
                    break
                }
            }
        }
        let sameArm = generation == startGeneration
            && memoryPromotionArmGeneration == startArmGeneration
        if Task.isCancelled || !sameArm || !writesEnabled {
            interrupted = 1
        }
        if sameArm, persistentIOFailure || interrupted == 0 {
            memoryPromotionPending = false
        }
        return ArtworkPromotionReport(
            promoted: promoted, alreadyOnDisk: alreadyOnDisk,
            mismatched: mismatched, notInMemory: notInMemory,
            failed: failed, interrupted: interrupted
        )
    }

    /// Explicitly clear all synced artwork while leaving the mounted layers alone.
    ///
    /// - Returns: Whether the persisted artwork directory was absent or cleanly removed.
    @discardableResult
    public func clearSyncedArtwork() async -> Bool {
        generation += 1
        memoryPromotionPending = false
        cancelDownloads()
        clearMemory()
        return await diskStore?.clearArtwork() ?? true
    }

    #if DEBUG
    /// Test-only hook invoked mid-flight inside `promoteMemoryToDisk` to verify cancellation and re-arming races.
    public func setDebugPromotionPauseHook(_ hook: (@Sendable () async -> Void)?) {
        debugPromotionPauseHook = hook
    }
    #endif

    /// Cancel only bulk waiters while preserving visible and prefetch downloads.
    public func cancelBulkDownloads() {
        for (url, download) in inFlight {
            download.waiters = download.waiters.filter { $0.value != .bulk }
            if download.waiters.isEmpty,
               !download.everHadInteractiveWaiter {
                download.task.cancel()
                inFlight[url] = nil
            }
        }
    }

    /// Flush manifest work after sync completion or app backgrounding.
    public func flushPersistence() async {
        guard let diskStore else { return }
        let now = Date.now
        if lastDiskMaintenanceAt.map({ now.timeIntervalSince($0) >= 600 }) ?? true {
            lastDiskMaintenanceAt = now
            await diskStore.sweepTemporaryFiles()
        }
        guard writesEnabled else { return }
        await diskStore.flush()
    }

    /// Current durable byte and object counts.
    public func storageUsage() async -> (bytes: Int64, count: Int) {
        guard let diskStore else { return (0, 0) }
        return await diskStore.usage()
    }

    /// Durable byte updates emitted after every object mutation.
    public func storageUsageUpdates() async -> AsyncStream<Int64>? {
        await diskStore?.usageUpdates
    }

    /// Atomic durable artwork storage snapshot.
    public func storageSnapshot() async -> ArtworkStorageSnapshot {
        await diskStore?.storageSnapshot()
            ?? ArtworkStorageSnapshot(bytes: 0, count: 0, generation: 0)
    }

    /// Atomic byte, count and generation updates for Settings observation.
    public func storageSnapshotUpdates() async -> AsyncStream<ArtworkStorageSnapshot>? {
        await diskStore?.snapshotUpdates
    }

    /// Raw artwork strings persisted for an early local-only carousel seed.
    ///
    /// - Parameter maximumCount: Maximum decorative paths to seed.
    /// - Returns: Last accessed paths with the last shown cover first.
    public func seededPaths(maximumCount: Int = 100) async -> [String] {
        guard let diskStore else { return [] }
        return await diskStore.seededPaths(maximumCount: maximumCount)
    }

    /// Record the currently painted raw path for next-launch ordering.
    ///
    /// - Parameter raw: Service artwork string.
    public func markShown(raw: String) async {
        guard writesEnabled, let diskStore else { return }
        await diskStore.markShown(raw: raw)
    }

    /// Clear only process-memory state while leaving durable, referenced art intact.
    public func clearMemory() {
        images.removeAllObjects()
        retained.removeAll()
        retainedRecency.removeAll()
        retainedBytes = 0
        memoryURLs.removeAll()
    }
}

// MARK: - Shared download

private extension ArtworkCache {
    private func sharedDownload(
        _ url: URL, raw: String?, priority: TaskPriority? = nil,
        cacheInMemory: Bool, expectedSHA256: String?,
        scope: ArtworkRequestScope
    ) -> (download: Download, waiter: UUID) {
        let waiter = UUID()
        if let existing = inFlight[url] {
            existing.cacheInMemory = existing.cacheInMemory || cacheInMemory
            existing.waiters[waiter] = scope
            if scope != .bulk {
                existing.everHadInteractiveWaiter = true
            }
            return (existing, waiter)
        }
        let transport = scope == .bulk ? bulkTransport : interactiveTransport
        let token = UUID()
        let observedGeneration = generation
        let diskStore = self.diskStore
        let networkPolicy = networkGate.snapshot
        let recoveryGate = networkGate
        let persistedRaw = raw ?? url.absoluteString
        let task = Task(priority: priority ?? (scope == .bulk ? .utility : .high)) { [weak self] in
            do {
                let timeouts = Self.timeouts(for: scope)
                var request = URLRequest(
                    url: url, cachePolicy: .reloadIgnoringLocalCacheData
                )
                request.timeoutInterval = timeouts.idle
                request.allowsExpensiveNetworkAccess =
                    networkPolicy.allowsExpensive(for: scope)
                request.allowsConstrainedNetworkAccess =
                    networkPolicy.allowsConstrained(for: scope)
                if !url.path.hasPrefix("/api/sync/artwork/") {
                    request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                }
                let response: HTTPResult
                let wallTimeout = self?.wallTimeoutOverride ?? timeouts.wall
                do {
                    response = try await Self.send(
                        request, with: transport, wallTimeout: wallTimeout
                    )
                } catch let error as URLError
                    where error.networkUnavailableReason == .expensive
                    || error.networkUnavailableReason == .constrained {
                    throw FestivalAPIError.artworkNetworkBlocked
                }
                ProductionEventSignposts.artworkReceived()
                guard response.status == 200 else {
                    throw ArtworkHTTPError(
                        status: response.status, retryAfter: response.header("Retry-After")
                    )
                }
                if response.header("Content-Type")?.lowercased().hasPrefix("text/html") == true {
                    throw FestivalAPIError.captivePortalOrUnreachable
                }
                guard response.header("Content-Type")?.lowercased().hasPrefix("image/") == true,
                      !response.data.isEmpty,
                      response.data.count <= 8_388_608,
                      Self.matchesExpectedContentLength(response),
                      let contentType = response.header("Content-Type") else {
                    throw FestivalAPIError.invalidArtwork
                }
                if let expectedSHA256,
                   ArtworkCache.digest(response.data) != expectedSHA256 {
                    throw FestivalAPIError.invalidArtwork
                }
                try Task.checkCancellation()
                guard let self else { throw CancellationError() }
                let shouldPersist = await self.canPersistDownload(
                    observedGeneration: observedGeneration
                ) && recoveryGate.persistsFetches
                if shouldPersist, let diskStore {
                    do {
                        if let expectedSHA256 {
                            try await diskStore.store(
                                response.data, sha256: expectedSHA256,
                                raw: persistedRaw, contentType: contentType
                            )
                        } else {
                            try await diskStore.store(
                                response.data, for: url, raw: persistedRaw,
                                etag: response.header("ETag"),
                                lastModified: response.header("Last-Modified"),
                                contentType: contentType
                            )
                        }
                        if scope == .bulk {
                            recoveryGate.notifyLocalCacheUpdated()
                        }
                    } catch {
                        Self.log.error(
                            "Artwork disk write unavailable for \(url.absoluteString): \(error.localizedDescription)"
                        )
                    }
                }
                try await self.finishDownload(
                    response.data, url: url, token: token,
                    observedGeneration: observedGeneration
                )
                return response.data
            } catch {
                await self?.discardDownload(url: url, token: token)
                throw error
            }
        }
        let download = Download(
            token: token, task: task, cacheInMemory: cacheInMemory
        )
        download.waiters[waiter] = scope
        if scope != .bulk {
            download.everHadInteractiveWaiter = true
        }
        inFlight[url] = download
        return (download, waiter)
    }

    private func awaitDownload(
        _ download: Download, url: URL, waiter: UUID
    ) async throws -> Data {
        try await withTaskCancellationHandler {
            defer { releaseDownloadWaiter(url: url, waiter: waiter) }
            return try await download.task.value
        } onCancel: {
            Task { await self.releaseDownloadWaiter(url: url, waiter: waiter) }
        }
    }

    func releaseDownloadWaiter(url: URL, waiter: UUID) {
        guard let download = inFlight[url] else { return }
        download.waiters[waiter] = nil
        guard download.waiters.isEmpty,
              !download.everHadInteractiveWaiter else { return }
        download.task.cancel()
        inFlight[url] = nil
    }

    func finishDownload(
        _ data: Data, url: URL, token: UUID, observedGeneration: Int
    ) throws {
        guard generation == observedGeneration else { throw CancellationError() }
        try Task.checkCancellation()
        if let download = inFlight[url], download.token == token {
            if download.cacheInMemory { remember(data, for: url) }
            inFlight[url] = nil
        }
    }

    func canPersistDownload(observedGeneration: Int) -> Bool {
        writesEnabled && generation == observedGeneration
    }

    func discardDownload(url: URL, token: UUID) {
        if inFlight[url]?.token == token {
            inFlight[url] = nil
        }
    }

    func cancelDownloads() {
        inFlight.values.forEach { $0.task.cancel() }
        inFlight.removeAll()
    }

    func remember(_ data: Data, for url: URL) {
        if let old = retained.removeValue(forKey: url) {
            retainedBytes -= old.count
        }
        memoryURLs.insert(url)
        images.setObject(data as NSData, forKey: url as NSURL, cost: data.count)
        touch(url)
        retained[url] = data
        retainedBytes += data.count
        while retained.count > retainedEntryLimit || retainedBytes > retainedByteLimit {
            let oldest = retainedRecency.removeFirst()
            if let evicted = retained.removeValue(forKey: oldest) {
                retainedBytes -= evicted.count
            }
        }
    }

    func touch(_ url: URL) {
        retainedRecency.removeAll { $0 == url }
        retainedRecency.append(url)
    }

    static func scopeAllowed(
        _ scope: ArtworkRequestScope, gate: ArtworkNetworkGate
    ) -> Bool {
        switch scope {
        case .onDemand: gate.allowsOnDemand
        case .backdrop: gate.allowsBackdrop
        case .bulk: gate.allowsBulk
        }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    internal static func sniffImageContentType(_ data: Data) -> String? {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let jpeg = Data([0xFF, 0xD8, 0xFF])
        if data.starts(with: png) { return "image/png" }
        if data.starts(with: jpeg) { return "image/jpeg" }
        let webPHeader = Array(data.prefix(12))
        if webPHeader.count == 12,
           Array(webPHeader[0...3]) == Array("RIFF".utf8),
           Array(webPHeader[8...11]) == Array("WEBP".utf8) {
            return "image/webp"
        }
        return nil
    }

    static func matchesExpectedContentLength(_ response: HTTPResult) -> Bool {
        guard let raw = response.header("Content-Length") else { return true }
        guard let expected = Int64(raw), expected >= 0, expected <= 8_388_608 else {
            return false
        }
        return expected == Int64(response.data.count)
    }

    static func timeouts(
        for scope: ArtworkRequestScope
    ) -> (idle: TimeInterval, wall: TimeInterval) {
        #if DEBUG
        if let milliseconds = debugTimeout(
            scope == .bulk
                ? "FST_DEBUG_SYNC_TIMEOUT_MS" : "FST_DEBUG_ARTWORK_TIMEOUT_MS"
        ) {
            let seconds = milliseconds / 1_000
            return (seconds, seconds)
        }
        #endif
        switch scope {
        case .onDemand: return (15, 20)
        case .backdrop: return (20, 25)
        case .bulk: return (20, 45)
        }
    }

    #if DEBUG
    static func debugTimeout(_ key: String) -> Double? {
        guard let raw = ProcessInfo.processInfo.environment[key],
              let milliseconds = Double(raw), milliseconds > 0 else {
            return nil
        }
        return milliseconds
    }
    #endif

    static func send(
        _ request: URLRequest, with transport: any HTTPTransport,
        wallTimeout: TimeInterval
    ) async throws -> HTTPResult {
        try await withThrowingTaskGroup(of: HTTPResult.self) { group in
            group.addTask { try await transport.send(request) }
            group.addTask {
                try await Task.sleep(for: .seconds(wallTimeout))
                throw URLError(.timedOut)
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }
}

extension FestivalAPI {
    /// Resolve service artwork while isolating original fixture images from CDN paths.
    ///
    /// - Parameter raw: Absolute image URL, CDN-relative asset, or local fixture route.
    /// - Returns: Validated image URL; nil only when the song has no artwork.
    /// - Throws: `FestivalAPIError.invalidResource` for unsupported URL schemes.
    public nonisolated func artworkURL(_ raw: String?) throws -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        let cdn = URL(string: "https://cdn2.unrealengine.com/")!
        let url: URL?
        if raw.hasPrefix("/__fixture__/") {
            guard ["localhost", "127.0.0.1", "::1"].contains(baseURL.host ?? "") else {
                throw FestivalAPIError.invalidResource
            }
            url = URL(string: raw, relativeTo: baseURL)?.absoluteURL
        } else if raw.contains("://") {
            url = URL(string: raw)
        } else {
            guard !raw.hasPrefix("/"), !raw.contains("..") else {
                throw FestivalAPIError.invalidResource
            }
            url = cdn.appendingPathComponent(raw)
        }
        guard let url,
              url.scheme == "https"
              || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(url.host ?? ""))
        else {
            throw FestivalAPIError.invalidResource
        }
        return url
    }
}
