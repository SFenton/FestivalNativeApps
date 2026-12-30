import CryptoKit
import Darwin
import Foundation
import ImageIO
import OSLog
import os

/// Atomic durable artwork byte, object and generation observation.
public struct ArtworkStorageSnapshot: Hashable, Sendable {
    public let bytes: Int64
    public let count: Int
    public let generation: Int

    public init(bytes: Int64, count: Int, generation: Int) {
        self.bytes = bytes
        self.count = count
        self.generation = generation
    }
}

/// Uncapped, SHA-addressed persistent artwork storage under `Caches/.../Sync`.
public actor ArtworkDiskStore {
    nonisolated private static let log = Logger(
        subsystem: "com.sfenton.festivalscoretracker", category: "artwork-disk-store"
    )
    nonisolated static let activeTrashLock =
        OSAllocatedUnfairLock(initialState: Set<String>())

    public enum ManifestLoadState: Sendable, Equatable {
        case loaded
        case absent
        case corrupt
        case unreadable
    }

    public enum StartupHygiene: Sendable {
        case automatic
        case manual
    }

    public struct HygieneReport: Sendable, Equatable {
        public var exclusive = false
        public var removedTempFiles = 0
        public var removedAtomicLeftovers = 0
        public var removedOrphanObjects = 0
        public var prunedMissingEntries = 0
        public var removedTrashDirectories = 0
        public var removedLegacyV1 = 0

        public init() {}
    }

    public struct Entry: Codable, Sendable {
        public let sha256: String
        public var raw: String
        public let bytes: Int
        public let contentType: String
        public let fetchedDay: Int
        public var unreferencedSinceDay: Int?
    }

    public struct Manifest: Codable, Sendable {
        public var version = 2
        public var entries: [String: Entry] = [:]
        public var urlToSha256: [String: String] = [:]
        public var lastShownRaw: String?
    }

    private struct Preparation: Sendable {
        let manifest: Manifest
        let loadState: ManifestLoadState
        let diskTrusted: Bool
        let writesEnabled: Bool
    }

    private final class ReadIndex: @unchecked Sendable {
        private struct Contents {
            var urlKeys: Set<String>
            var sha256s: Set<String>
        }

        private let state: OSAllocatedUnfairLock<Contents>

        init(manifest: Manifest) {
            state = OSAllocatedUnfairLock(initialState: Contents(
                urlKeys: Set(manifest.urlToSha256.keys),
                sha256s: Set(manifest.entries.keys)
            ))
        }

        nonisolated static func key(for url: URL) -> String {
            if ["localhost", "127.0.0.1", "::1"].contains(url.host ?? ""),
               url.path.hasPrefix("/__fixture__/") {
                return "__fixture__:\(url.path)"
            }
            return url.absoluteString
        }

        nonisolated func mayContain(url: URL) -> Bool {
            state.withLock { $0.urlKeys.contains(Self.key(for: url)) }
        }

        nonisolated func mayContain(sha256: String) -> Bool {
            state.withLock { $0.sha256s.contains(sha256) }
        }

        func insert(url: URL) {
            _ = state.withLock { $0.urlKeys.insert(Self.key(for: url)) }
        }

        func insert(sha256: String) {
            _ = state.withLock { $0.sha256s.insert(sha256) }
        }

        func reset() {
            state.withLock {
                $0.urlKeys.removeAll(keepingCapacity: true)
                $0.sha256s.removeAll(keepingCapacity: true)
            }
        }
    }

    public let rootDirectory: URL
    public let usageUpdates: AsyncStream<Int64>
    private let usageContinuation: AsyncStream<Int64>.Continuation
    public let snapshotUpdates: AsyncStream<ArtworkStorageSnapshot>
    private let snapshotContinuation: AsyncStream<ArtworkStorageSnapshot>.Continuation
    private let fileManager: FileManager
    private let startupHygiene: StartupHygiene
    public let manifestLoadState: ManifestLoadState
    private let diskTrusted: Bool
    private let writesPermanentlyBlocked: Bool
    private let readIndex: ReadIndex
    private var manifest = Manifest()
    private var manifestTask: Task<Void, Never>?
    private var generation = 0
    public private(set) var writesEnabled: Bool
    private var currentUsage: Int64 = 0
    private var syncLease: SyncRootLease?
    private var startupReport: HygieneReport?
    private var startupTask: Task<HygieneReport, Never>?

    /// Initialize the `Artwork/v2` root.
    ///
    /// - Parameters:
    ///   - rootDirectory: Versioned artwork root.
    ///   - fileManager: File manager used for all storage operations.
    ///   - writesEnabled: Whether this instance may create or modify durable data.
    ///   - startupHygiene: Automatic production cleanup or explicit test control.
    public init(
        rootDirectory: URL,
        fileManager: FileManager = .default,
        writesEnabled: Bool = true,
        startupHygiene: StartupHygiene = .automatic
    ) {
        let root = rootDirectory.standardizedFileURL
        let preparation = Self.prepareRoot(
            at: root, fileManager: fileManager, writesEnabled: writesEnabled
        )
        self.rootDirectory = root
        self.fileManager = fileManager
        self.startupHygiene = startupHygiene
        manifest = preparation.manifest
        manifestLoadState = preparation.loadState
        diskTrusted = preparation.diskTrusted
        writesPermanentlyBlocked = !preparation.diskTrusted
        self.writesEnabled = preparation.writesEnabled
        readIndex = ReadIndex(manifest: preparation.manifest)
        let usageStream = AsyncStream<Int64>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        usageUpdates = usageStream.stream
        usageContinuation = usageStream.continuation
        let snapshotStream = AsyncStream<ArtworkStorageSnapshot>.makeStream(
            bufferingPolicy: .bufferingNewest(1)
        )
        snapshotUpdates = snapshotStream.stream
        snapshotContinuation = snapshotStream.continuation
        currentUsage = manifest.entries.values.reduce(0) { $0 + Int64($1.bytes) }
        usageContinuation.yield(currentUsage)
        snapshotContinuation.yield(ArtworkStorageSnapshot(
            bytes: currentUsage, count: manifest.entries.count, generation: generation
        ))
        if startupHygiene == .automatic {
            Task(priority: .utility) { [weak self] in
                _ = await self?.runStartupHygieneIfNeeded()
            }
        }
    }

    /// Resolve the app-owned v2 root beneath `Caches/<bundleId>/Sync`.
    public nonisolated static func resolveSyncRoot(
        for baseURL: URL, environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        let loopback = ["localhost", "127.0.0.1", "::1"].contains(baseURL.host ?? "")
        let syncRoot: URL
        #if DEBUG
        if loopback, let raw = environment["FST_ARTWORK_DISK_ROOT"], !raw.isEmpty {
            syncRoot = URL(fileURLWithPath: raw, isDirectory: true)
        } else if loopback {
            syncRoot = fixtureRoot()
        } else {
            syncRoot = appCachesRoot()
        }
        #else
        _ = loopback
        syncRoot = appCachesRoot()
        #endif
        return syncRoot
    }

    /// Resolve the canonical artwork cache beneath the app-owned sync root.
    public nonisolated static func defaultRoot(
        for baseURL: URL, environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        resolveSyncRoot(for: baseURL, environment: environment)
            .appendingPathComponent("Artwork", isDirectory: true)
            .appendingPathComponent("v2", isDirectory: true)
    }

    /// The whole sync root, or the supplied root for a shallow test directory.
    public nonisolated var syncRootDirectory: URL {
        guard Self.hasCanonicalArtworkLayout(rootDirectory) else {
            return rootDirectory
        }
        return rootDirectory
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// Incremental durable byte and object counts.
    public func usage() -> (bytes: Int64, count: Int) {
        (currentUsage, manifest.entries.count)
    }

    /// Atomic durable usage, including the clear/write generation.
    public func storageSnapshot() -> ArtworkStorageSnapshot {
        ArtworkStorageSnapshot(
            bytes: currentUsage, count: manifest.entries.count, generation: generation
        )
    }

    /// Cheap superset check used to avoid an actor hop and disk read on known misses.
    public nonisolated func mayContain(url: URL) -> Bool {
        readIndex.mayContain(url: url)
    }

    /// Cheap superset check used to avoid an actor hop and disk read on known misses.
    public nonisolated func mayContain(sha256: String) -> Bool {
        readIndex.mayContain(sha256: sha256)
    }

    /// Whether a direct legacy URL is represented by an object.
    public func contains(_ url: URL) -> Bool {
        guard let sha = manifest.urlToSha256[key(for: url)] else { return false }
        guard contains(sha256: sha) else {
            removeURL(url)
            return false
        }
        return true
    }

    /// Whether a sync SHA object exists and matches its manifest byte count.
    public func contains(sha256: String) -> Bool {
        guard let entry = manifest.entries[sha256] else { return false }
        guard fileSize(at: objectURL(sha256)) == entry.bytes else {
            removeEntry(sha256)
            return false
        }
        return true
    }

    /// Check several direct URL entries with one actor hop.
    public func cachedURLs(in urls: [URL]) -> Set<URL> {
        var cached: Set<URL> = []
        for url in urls {
            guard let sha = manifest.urlToSha256[key(for: url)],
                  let entry = manifest.entries[sha] else { continue }
            if fileSize(at: objectURL(sha)) == entry.bytes {
                cached.insert(url)
            } else {
                removeEntry(sha)
            }
        }
        return cached
    }

    /// Resolve catalog references already represented by the in-memory manifest.
    ///
    /// Legacy URL mappings and SHA-addressed entries with the same service raw path
    /// are both authoritative, so this lookup requires no extra disk I/O.
    public func cachedReferences(
        in references: [ArtworkSyncReference]
    ) -> Set<URL> {
        let rawValues = Set(manifest.entries.values.map(\.raw))
        return Set(references.compactMap { reference in
            let mapped = manifest.urlToSha256[key(for: reference.url)].flatMap {
                manifest.entries[$0]
            } != nil
            return mapped || rawValues.contains(reference.raw)
                ? reference.url : nil
        })
    }

    /// Check several SHA objects with one actor hop.
    public func cachedSHAs(in shas: Set<String>) -> Set<String> {
        var cached: Set<String> = []
        for sha in shas {
            guard let entry = manifest.entries[sha] else { continue }
            if fileSize(at: objectURL(sha)) == entry.bytes {
                cached.insert(sha)
            } else {
                removeEntry(sha)
            }
        }
        return cached
    }

    public func load(_ url: URL) -> Data? {
        guard let sha = manifest.urlToSha256[key(for: url)] else { return nil }
        return load(sha256: sha)
    }

    public func load(sha256: String) -> Data? {
        guard let entry = manifest.entries[sha256] else { return nil }
        guard fileSize(at: objectURL(sha256)) == entry.bytes,
              let data = try? Data(contentsOf: objectURL(sha256), options: .mappedIfSafe) else {
            removeEntry(sha256)
            return nil
        }
        return data
    }

    /// Store a direct CDN/fixture download, retaining its URL key for legacy fallback.
    public func store(
        _ data: Data, for url: URL, raw: String,
        etag: String?, lastModified: String?, contentType: String
    ) throws {
        _ = etag
        _ = lastModified
        guard writesEnabled else { return }
        let sha = Self.digest(data)
        try store(data, sha256: sha, raw: raw, contentType: contentType)
        guard writesEnabled, manifest.entries[sha] != nil else { return }
        manifest.urlToSha256[key(for: url)] = sha
        readIndex.insert(url: url)
        scheduleManifest()
    }

    /// Store and verify an immutable `/api/sync/artwork/{sha256}` object.
    public func store(
        _ data: Data, sha256: String, raw: String, contentType: String
    ) throws {
        try Task.checkCancellation()
        guard writesEnabled else { return }
        guard !data.isEmpty, data.count <= 8_388_608,
              SyncArtworkItem.isValidSHA256(sha256),
              Self.digest(data) == sha256 else {
            throw FestivalAPIError.invalidArtwork
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0 else {
            throw FestivalAPIError.invalidArtwork
        }
        let startGeneration = generation
        try ensureDirectories()
        let temporary = rootDirectory
            .appendingPathComponent("tmp", isDirectory: true)
            .appendingPathComponent("\(UUID().uuidString).img.tmp")
        do {
            try data.write(to: temporary, options: [])
            try Task.checkCancellation()
            guard writesEnabled, generation == startGeneration else {
                try? fileManager.removeItem(at: temporary)
                return
            }
            try Self.atomicReplace(from: temporary, to: objectURL(sha256))
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw error
        }
        let oldBytes = manifest.entries[sha256]?.bytes ?? 0
        manifest.entries[sha256] = Entry(
            sha256: sha256, raw: raw, bytes: data.count, contentType: contentType,
            fetchedDay: Self.today, unreferencedSinceDay: nil
        )
        readIndex.insert(sha256: sha256)
        currentUsage += Int64(data.count - oldBytes)
        emitUsage()
        scheduleManifest()
    }

    /// Reconcile direct fallback URLs with 14-day orphan grace.
    public func retain(urls: [URL], rawByURL: [URL: String] = [:]) {
        guard writesEnabled else { return }
        let urlsByKey = Dictionary(urls.map { (key(for: $0), $0) }, uniquingKeysWith: { first, _ in first })
        let wanted = Set(urlsByKey.keys)
        let today = Self.today
        var changed = false
        for (key, sha) in manifest.urlToSha256 {
            guard var entry = manifest.entries[sha] else {
                manifest.urlToSha256[key] = nil
                changed = true
                continue
            }
            if wanted.contains(key) {
                if let url = urlsByKey[key],
                   let raw = rawByURL[url], raw != entry.raw {
                    entry.raw = raw
                    manifest.entries[sha] = entry
                    changed = true
                }
                if entry.unreferencedSinceDay != nil {
                    entry.unreferencedSinceDay = nil
                    manifest.entries[sha] = entry
                    changed = true
                }
            } else if entry.unreferencedSinceDay == nil {
                entry.unreferencedSinceDay = today
                manifest.entries[sha] = entry
                changed = true
            } else if today - entry.unreferencedSinceDay! >= 14 {
                manifest.urlToSha256[key] = nil
                changed = true
            }
        }
        if changed { scheduleManifest() }
        pruneUnreferencedLegacyEntries()
    }

    /// Delete a confirmed orphan immediately.
    public func remove(sha256: String) {
        guard writesEnabled else { return }
        removeEntry(sha256)
    }

    /// Remove a URL-keyed duplicate after an equivalent SHA object lands.
    public func removeLegacyURL(_ url: URL) {
        guard writesEnabled else { return }
        manifest.urlToSha256[key(for: url)] = nil
        scheduleManifest()
    }

    /// Reconcile on-demand URL entries with the server mirror's authoritative SHAs.
    ///
    /// - Parameters:
    ///   - referencedShas: Current sync-domain object identifiers.
    ///   - syncedRaws: Exact artwork strings represented by those identifiers.
    ///   - pruneUnreferenced: True only for a ready, authoritative sync domain.
    /// - Returns: Raw paths whose decoded thumbnails must be evicted immediately.
    public func reconcileWithSync(
        referencedShas: Set<String>, syncedRaws: Set<String>,
        pruneUnreferenced: Bool
    ) -> Set<String> {
        guard writesEnabled else { return [] }
        var removedRaws: Set<String> = []
        var changed = false
        for (urlKey, oldSHA) in manifest.urlToSha256 {
            guard let entry = manifest.entries[oldSHA],
                  syncedRaws.contains(entry.raw) else {
                continue
            }
            manifest.urlToSha256[urlKey] = nil
            changed = true
            if !referencedShas.contains(oldSHA),
               !manifest.urlToSha256.values.contains(oldSHA) {
                removedRaws.insert(entry.raw)
                removeEntry(oldSHA)
            }
        }
        if pruneUnreferenced {
            for (sha, entry) in manifest.entries
            where !referencedShas.contains(sha)
                && !manifest.urlToSha256.values.contains(sha) {
                removedRaws.insert(entry.raw)
                removeEntry(sha)
                changed = true
            }
        }
        if changed { scheduleManifest() }
        return removedRaws
    }

    public func seededPaths(maximumCount: Int = 100) -> [String] {
        LaunchTimeline.mark("artwork.seed.begin")
        defer { LaunchTimeline.mark("artwork.seed.end") }
        // Runs at launch while the first covers wait for this actor: check only as many files as it returns.
        var candidates = manifest.entries.values.sorted { $0.fetchedDay > $1.fetchedDay }
        if let last = manifest.lastShownRaw {
            candidates = candidates.filter { $0.raw == last } + candidates.filter { $0.raw != last }
        }
        var paths: [String] = []
        var seen: Set<String> = []
        for entry in candidates where !seen.contains(entry.raw) {
            guard paths.count < maximumCount else { break }
            guard fileSize(at: objectURL(entry.sha256)) == entry.bytes else { continue }
            seen.insert(entry.raw)
            paths.append(entry.raw)
        }
        return paths
    }

    public func markShown(raw: String) {
        guard writesEnabled, manifest.lastShownRaw != raw else { return }
        manifest.lastShownRaw = raw
        scheduleManifest()
    }

    /// Allow or pause future writes without changing readable persisted artwork.
    public func setWritesEnabled(_ value: Bool) {
        guard !writesPermanentlyBlocked, value != writesEnabled else { return }
        if !value, manifestTask != nil {
            manifestTask?.cancel()
            flushManifest()
        }
        generation += 1
        writesEnabled = value
    }

    /// Atomically trash only `Sync/Artwork` and synchronously reset artwork usage.
    ///
    /// - Returns: Whether the persisted artwork directory was absent or cleanly removed.
    @discardableResult
    public func clearArtwork() -> Bool {
        generation += 1
        manifestTask?.cancel()
        manifestTask = nil
        let reset = {
            self.manifest = Manifest()
            self.readIndex.reset()
            self.currentUsage = 0
            self.emitUsage()
        }
        let source = Self.hasCanonicalArtworkLayout(rootDirectory)
            ? rootDirectory.deletingLastPathComponent()
            : rootDirectory
        let parent = syncRootDirectory.deletingLastPathComponent()
        var statBuf = stat()
        if Darwin.lstat(source.path, &statBuf) != 0 {
            let code = errno
            if code == ENOENT || code == ENOTDIR {
                reset()
                return true
            }
            Self.log.error("Artwork clear failed: lstat errno=\(code)")
            emitUsage()
            scheduleManifest()
            return false
        }
        let trash = parent.appendingPathComponent(
            "Sync.trash-Artwork-\(UUID().uuidString)", isDirectory: true
        )
        let trashPath = trash.standardizedFileURL.path
        _ = Self.activeTrashLock.withLock { $0.insert(trashPath) }
        do {
            try Self.atomicReplace(from: source, to: trash)
            reset()
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: trash)
                _ = Self.activeTrashLock.withLock { $0.remove(trashPath) }
            }
            return true
        } catch {
            _ = Self.activeTrashLock.withLock { $0.remove(trashPath) }
            do {
                try fileManager.removeItem(at: source)
                reset()
                return true
            } catch let removeError {
                Self.log.error(
                    "Artwork clear failed: rename=\(error.localizedDescription) remove=\(removeError.localizedDescription)"
                )
                emitUsage()
                scheduleManifest()
                return false
            }
        }
    }

    public func flush() { flushManifest() }

    /// Runs startup cleanup once, using an exclusive cross-process lease when possible.
    ///
    /// - Returns: The completed hygiene report, including on repeated calls.
    public func runStartupHygieneIfNeeded() async -> HygieneReport {
        if let startupReport { return startupReport }
        if let startupTask {
            return await startupTask.value
        }
        let task = Task { [weak self] in
            guard let self else { return HygieneReport() }
            return await self.performStartupHygiene()
        }
        startupTask = task
        let report = await task.value
        startupReport = report
        startupTask = nil
        return report
    }

    /// Remove age-gated temporary files during ordinary maintenance.
    ///
    /// - Parameter olderThan: Minimum age in seconds.
    /// - Returns: Number of entries removed from `tmp/`.
    @discardableResult
    public func sweepTemporaryFiles(olderThan maxAge: TimeInterval = 600) -> Int {
        Self.sweepTemporaryFiles(
            at: rootDirectory, fileManager: fileManager,
            olderThan: maxAge, now: .now
        )
    }
}

private extension ArtworkDiskStore {
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static var today: Int { Int(Date().timeIntervalSince1970 / 86_400) }

    nonisolated static func hasCanonicalArtworkLayout(_ root: URL) -> Bool {
        root.lastPathComponent == "v2"
            && root.deletingLastPathComponent().lastPathComponent == "Artwork"
    }

    private nonisolated static func prepareRoot(
        at root: URL, fileManager: FileManager, writesEnabled: Bool
    ) -> Preparation {
        let location = root.appendingPathComponent("manifest.json")
        guard fileManager.fileExists(atPath: location.path) else {
            if writesEnabled {
                do {
                    try prepareDirectories(at: root, fileManager: fileManager)
                } catch {
                    Self.log.error("Artwork disk preparation failed: \(error.localizedDescription)")
                    return Preparation(
                        manifest: Manifest(), loadState: .absent,
                        diskTrusted: false, writesEnabled: false
                    )
                }
            }
            return Preparation(
                manifest: Manifest(), loadState: .absent,
                diskTrusted: true, writesEnabled: writesEnabled
            )
        }

        let data: Data
        do {
            data = try Data(contentsOf: location)
        } catch {
            Self.log.error("Artwork manifest is unreadable: \(error.localizedDescription)")
            return Preparation(
                manifest: Manifest(), loadState: .unreadable,
                diskTrusted: false, writesEnabled: false
            )
        }
        if let decoded = try? JSONDecoder().decode(Manifest.self, from: data),
           decoded.version == 2 {
            if writesEnabled {
                do {
                    try prepareDirectories(at: root, fileManager: fileManager)
                } catch {
                    Self.log.error("Artwork disk preparation failed: \(error.localizedDescription)")
                    return Preparation(
                        manifest: decoded, loadState: .loaded,
                        diskTrusted: false, writesEnabled: false
                    )
                }
            }
            return Preparation(
                manifest: decoded, loadState: .loaded,
                diskTrusted: true, writesEnabled: writesEnabled
            )
        }

        guard writesEnabled else {
            return Preparation(
                manifest: Manifest(), loadState: .corrupt,
                diskTrusted: false, writesEnabled: false
            )
        }
        do {
            try fileManager.removeItem(at: root)
            try prepareDirectories(at: root, fileManager: fileManager)
            return Preparation(
                manifest: Manifest(), loadState: .corrupt,
                diskTrusted: true, writesEnabled: true
            )
        } catch {
            Self.log.error("Artwork corrupt-root reset failed: \(error.localizedDescription)")
            return Preparation(
                manifest: Manifest(), loadState: .corrupt,
                diskTrusted: false, writesEnabled: false
            )
        }
    }

    nonisolated static func prepareDirectories(
        at root: URL, fileManager: FileManager
    ) throws {
        for directory in [
            root,
            root.appendingPathComponent("objects", isDirectory: true),
            root.appendingPathComponent("tmp", isDirectory: true),
        ] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        var excluded = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        #if os(iOS)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: root.path
        )
        #endif
    }

    nonisolated static func atomicReplace(
        from source: URL, to destination: URL
    ) throws {
        guard Darwin.rename(source.path, destination.path) == 0 else {
            let code = errno
            try? FileManager.default.removeItem(at: source)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    nonisolated static func sweepTemporaryFiles(
        at root: URL, fileManager: FileManager,
        olderThan maxAge: TimeInterval, now: Date
    ) -> Int {
        let temporary = root.appendingPathComponent("tmp", isDirectory: true)
        let entries = (try? fileManager.contentsOfDirectory(
            at: temporary, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        let cutoff = now.addingTimeInterval(-maxAge)
        var removed = 0
        for entry in entries {
            guard let modified = (try? entry.resourceValues(
                forKeys: [.contentModificationDateKey]
            ).contentModificationDate),
                maxAge == 0 || modified <= cutoff else {
                continue
            }
            if (try? fileManager.removeItem(at: entry)) != nil {
                removed += 1
            }
        }
        return removed
    }

    nonisolated static func hasMatchingAge(
        _ entry: URL, maxAge: TimeInterval, now: Date
    ) -> Bool {
        guard maxAge > 0 else { return true }
        guard let modified = (try? entry.resourceValues(
            forKeys: [.contentModificationDateKey]
        ).contentModificationDate) else {
            return false
        }
        return modified <= now.addingTimeInterval(-maxAge)
    }

    func ensureDirectories() throws {
        guard writesEnabled else { return }
        try Self.prepareDirectories(at: rootDirectory, fileManager: fileManager)
        if syncLease == nil {
            syncLease = SyncRootLease.open(
                directory: syncRootDirectory.deletingLastPathComponent()
            )
        }
        guard let syncLease else { throw POSIXError(.EACCES) }
        if !syncLease.tryShared() {
            throw POSIXError(.EWOULDBLOCK)
        }
    }

    func objectURL(_ sha256: String) -> URL {
        rootDirectory
            .appendingPathComponent("objects", isDirectory: true)
            .appendingPathComponent("\(sha256).img")
    }

    func fileSize(at url: URL) -> Int? {
        (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
    }

    func key(for url: URL) -> String {
        if ["localhost", "127.0.0.1", "::1"].contains(url.host ?? ""),
           url.path.hasPrefix("/__fixture__/") {
            return "__fixture__:\(url.path)"
        }
        return url.absoluteString
    }

    func removeURL(_ url: URL) {
        manifest.urlToSha256[key(for: url)] = nil
        scheduleManifest()
    }

    func removeEntry(_ sha256: String) {
        if let bytes = manifest.entries.removeValue(forKey: sha256)?.bytes {
            currentUsage = max(0, currentUsage - Int64(bytes))
            emitUsage()
        }
        manifest.urlToSha256 = manifest.urlToSha256.filter { $0.value != sha256 }
        if writesEnabled {
            try? fileManager.removeItem(at: objectURL(sha256))
        }
        scheduleManifest()
    }

    func pruneUnreferencedLegacyEntries() {
        for (sha, entry) in manifest.entries
        where entry.unreferencedSinceDay != nil
            && !manifest.urlToSha256.values.contains(sha) {
            removeEntry(sha)
        }
    }

    func emitUsage() {
        usageContinuation.yield(currentUsage)
        snapshotContinuation.yield(storageSnapshot())
    }

    func scheduleManifest() {
        guard writesEnabled else { return }
        manifestTask?.cancel()
        manifestTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            await self?.flushManifest()
        }
    }

    func flushManifest() {
        guard writesEnabled else { return }
        do {
            try ensureDirectories()
            let temporary = rootDirectory
                .appendingPathComponent("tmp", isDirectory: true)
                .appendingPathComponent("manifest-\(UUID().uuidString).json.tmp")
            do {
                try JSONEncoder().encode(manifest).write(to: temporary, options: [])
                try Self.atomicReplace(
                    from: temporary,
                    to: rootDirectory.appendingPathComponent("manifest.json")
                )
            } catch {
                try? fileManager.removeItem(at: temporary)
                throw error
            }
            manifestTask = nil
        } catch {
            Self.log.error("Artwork manifest flush failed: \(error.localizedDescription)")
        }
    }

    func performStartupHygiene() async -> HygieneReport {
        guard let lease = SyncRootLease.open(
            directory: syncRootDirectory.deletingLastPathComponent()
        ) else { return HygieneReport() }
        let exclusive = lease.tryExclusive()
        var report = HygieneReport()
        report.exclusive = exclusive
        let now = Date.now
        let maxAge: TimeInterval = exclusive ? 0 : 600
        report.removedTempFiles = Self.sweepTemporaryFiles(
            at: rootDirectory, fileManager: fileManager,
            olderThan: maxAge, now: now
        )
        report.removedAtomicLeftovers = sweepLegacyAtomicFiles(
            maxAge: maxAge, now: now
        )
        LaunchTimeline.mark("artwork.hygiene.begin")
        defer { LaunchTimeline.mark("artwork.hygiene.end") }
        if exclusive, diskTrusted,
           manifestLoadState != .unreadable,
           !(manifestLoadState == .corrupt && !writesEnabled) {
            reconcileObjects(report: &report)
        }
        if lease.tryShared() {
            syncLease = lease
        }
        withExtendedLifetime(lease) {}
        let root = rootDirectory
        let removed = await Task.detached(priority: .utility) {
            (
                trash: Self.removeInterruptedTrash(rootDirectory: root),
                legacy: Self.removeLegacyArtworkV1(rootDirectory: root)
            )
        }.value
        report.removedTrashDirectories = removed.trash
        report.removedLegacyV1 = removed.legacy
        return report
    }

    func sweepLegacyAtomicFiles(maxAge: TimeInterval, now: Date) -> Int {
        let entries = (try? fileManager.contentsOfDirectory(
            at: rootDirectory, includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        var removed = 0
        for entry in entries {
            let name = entry.lastPathComponent
            let matchesSB = name.range(
                of: #"^manifest\.json\.sb-[0-9a-f]+-[A-Za-z0-9]+$"#,
                options: .regularExpression
            ) != nil
            guard (matchesSB || name.hasPrefix(".dat.nosync")),
                  Self.hasMatchingAge(entry, maxAge: maxAge, now: now),
                  (try? fileManager.removeItem(at: entry)) != nil else {
                continue
            }
            removed += 1
        }
        return removed
    }

    func reconcileObjects(report: inout HygieneReport) {
        let objects = rootDirectory.appendingPathComponent("objects", isDirectory: true)
        let entries = (try? fileManager.contentsOfDirectory(
            at: objects,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        )) ?? []
        var changed = false
        for object in entries {
            let name = object.lastPathComponent
            let sha = name.hasSuffix(".img") ? String(name.dropLast(4)) : ""
            let values = try? object.resourceValues(
                forKeys: [.isRegularFileKey, .fileSizeKey]
            )
            let valid = values?.isRegularFile == true
                && SyncArtworkItem.isValidSHA256(sha)
                && manifest.entries[sha] != nil
            guard !valid else { continue }
            if (try? fileManager.removeItem(at: object)) != nil {
                report.removedOrphanObjects += 1
            }
        }

        for (sha, entry) in manifest.entries {
            let object = objectURL(sha)
            let values = try? object.resourceValues(
                forKeys: [.isRegularFileKey, .fileSizeKey]
            )
            guard values?.isRegularFile == true,
                  values?.fileSize == entry.bytes else {
                manifest.entries.removeValue(forKey: sha)
                manifest.urlToSha256 = manifest.urlToSha256.filter { $0.value != sha }
                try? fileManager.removeItem(at: object)
                report.prunedMissingEntries += 1
                changed = true
                continue
            }
        }
        let mappings = manifest.urlToSha256
        manifest.urlToSha256 = mappings.filter { manifest.entries[$0.value] != nil }
        if mappings != manifest.urlToSha256 { changed = true }
        currentUsage = manifest.entries.values.reduce(0) { $0 + Int64($1.bytes) }
        emitUsage()
        if changed {
            if writesEnabled { scheduleManifest() }
        }
    }

    nonisolated static func removeInterruptedTrash(
        rootDirectory: URL
    ) -> Int {
        guard hasCanonicalArtworkLayout(rootDirectory) else { return 0 }
        let parent = rootDirectory
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: parent, includingPropertiesForKeys: nil
        )) ?? []
        var removed = 0
        for entry in entries where entry.lastPathComponent.hasPrefix("Sync.trash-") {
            let path = entry.standardizedFileURL.path
            let active = activeTrashLock.withLock { $0.contains(path) }
            guard !active else { continue }
            if entry.lastPathComponent.hasPrefix("Sync.trash-Offline-"),
               !FileManager.default.fileExists(atPath: parent.appendingPathComponent("Sync/Offline").path) {
                continue
            }
            if (try? FileManager.default.removeItem(at: entry)) != nil {
                removed += 1
            }
        }
        return removed
    }

    nonisolated static func removeLegacyArtworkV1(
        rootDirectory: URL
    ) -> Int {
        guard hasCanonicalArtworkLayout(rootDirectory) else { return 0 }
        let legacy = rootDirectory
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Artwork/v1", isDirectory: true)
        guard FileManager.default.fileExists(atPath: legacy.path) else { return 0 }
        return (try? FileManager.default.removeItem(at: legacy)) == nil ? 0 : 1
    }

    static func appCachesRoot() -> URL {
        let caches = FileManager.default.urls(
            for: .cachesDirectory, in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let bundle = Bundle.main.bundleIdentifier ?? "Festival"
        return caches
            .appendingPathComponent(bundle, isDirectory: true)
            .appendingPathComponent("Sync", isDirectory: true)
    }

    nonisolated static func fixtureRoot() -> URL {
        let parent = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return parent
            .appendingPathComponent(
                "fst-artwork-fixture-\(ProcessInfo.processInfo.processIdentifier)",
                isDirectory: true
            )
            .appendingPathComponent("Sync", isDirectory: true)
    }
}
