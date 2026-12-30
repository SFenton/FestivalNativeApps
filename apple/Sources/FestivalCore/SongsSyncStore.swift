import CryptoKit
import Darwin
import Foundation
import OSLog

/// Durable always-on Songs sync snapshot and its incremental state.
public struct SongsSyncSnapshot: Codable, Sendable, Equatable {
    public var formatVersion = 1
    public var cursor: String?
    public var etag: String?
    public var position: String?
    public var publicationId: Int
    public var currentSeason: Int?
    public var totalCount: Int
    public var manifestDigest: String
    public var songIds: [String]
    public var itemsBySongId: [String: SyncSongsItem]

    public init(
        cursor: String? = nil, etag: String? = nil, position: String? = nil,
        publicationId: Int = 0, currentSeason: Int? = nil, totalCount: Int = 0,
        manifestDigest: String = "", songIds: [String] = [],
        itemsBySongId: [String: SyncSongsItem] = [:]
    ) {
        self.cursor = cursor
        self.etag = etag
        self.position = position
        self.publicationId = publicationId
        self.currentSeason = currentSeason
        self.totalCount = totalCount
        self.manifestDigest = manifestDigest
        self.songIds = songIds
        self.itemsBySongId = itemsBySongId
    }
}

public enum SongsSyncStoreError: Error, Equatable, Sendable {
    case diverged
}

/// Atomic `Sync/Songs/v1/snapshot.json` owner, always writable independently of artwork.
public actor SongsSyncStore {
    nonisolated private static let log = Logger(
        subsystem: "com.sfenton.festivalscoretracker", category: "songs-sync-store"
    )

    public nonisolated let rootDirectory: URL?
    private let fileManager: FileManager
    private var snapshotState = SongsSyncSnapshot() {
        didSet {
            savedCatalog = nil
            readSnapshot.withLock { $0 = nil }
        }
    }
    /// The catalogue decoded while validating the saved snapshot, kept so its readers don't decode it again.
    private var savedCatalog: SongsResponse?
    private let readSnapshot = OSAllocatedUnfairLock<CatalogPayload?>(initialState: nil)
    private var loadedFromDisk = false
    private var needsDiskRead: Bool
    private var generation = 0
    private let persistenceGeneration = OSAllocatedUnfairLock(initialState: 0)
    private var persistenceTask: Task<Void, Never>?

    /// Create a durable store, or an in-memory store when no root is supplied.
    ///
    /// The saved snapshot (about 10 MB) is read on first use, on this actor: the app creates the store on the main
    /// thread during launch.
    ///
    /// - Parameters:
    ///   - rootDirectory: Canonical `Sync/Songs/v1` root, or `nil` for memory only.
    ///   - fileManager: Filesystem owner.
    public init(rootDirectory: URL? = nil, fileManager: FileManager = .default) {
        self.rootDirectory = rootDirectory?.standardizedFileURL
        self.fileManager = fileManager
        needsDiskRead = rootDirectory != nil
    }

    /// Reads and validates the saved snapshot once, before anything uses or replaces the in-memory one.
    private func readDiskIfNeeded() {
        guard needsDiskRead, let root = rootDirectory else { return }
        needsDiskRead = false
        LaunchTimeline.mark("songs.store.decode.begin")
        defer { LaunchTimeline.mark("songs.store.decode.end") }
        let file = root.appendingPathComponent("snapshot.json")
        guard let data = try? Data(contentsOf: file),
              let decoded = try? JSONDecoder().decode(SongsSyncSnapshot.self, from: data),
              decoded.formatVersion == 1 else { return }
        LaunchTimeline.mark("songs.store.file.read")
        guard let catalog = try? Self.catalog(from: decoded) else {
            return
        }
        snapshotState = decoded
        savedCatalog = catalog
        loadedFromDisk = true
        guard decoded.totalCount > 0 else { return }
        let payload = CatalogPayload(
            catalog: catalog, publicationId: nil, observedPublicationId: decoded.publicationId, isStale: true
        )
        readSnapshot.withLock { $0 = payload }
    }

    /// Whether a directory is exactly beneath the canonical `Sync/Songs/v1` guard.
    public nonisolated static func hasCanonicalSongsLayout(_ root: URL) -> Bool {
        root.lastPathComponent == "v1"
            && root.deletingLastPathComponent().lastPathComponent == "Songs"
            && root.deletingLastPathComponent().deletingLastPathComponent()
                .lastPathComponent == "Sync"
    }

    public func snapshot() -> SongsSyncSnapshot {
        readDiskIfNeeded()
        return snapshotState
    }

    /// What ``loadFromDisk()`` returns, if the saved snapshot has already been read and not replaced; never waits.
    ///
    /// The first screen asks for it while the main thread is too busy to resume an `await`.
    public nonisolated var catalogAlreadyRead: CatalogPayload? { readSnapshot.withLock { $0 } }

    /// Read the cold disk catalogue without observing a live publication.
    public func loadFromDisk() throws -> CatalogPayload? {
        readDiskIfNeeded()
        guard loadedFromDisk, snapshotState.totalCount > 0 else { return nil }
        return CatalogPayload(
            catalog: try savedCatalog ?? Self.catalog(from: snapshotState),
            publicationId: nil,
            observedPublicationId: snapshotState.publicationId,
            isStale: true
        )
    }

    /// Reconstruct the current, validated live catalogue.
    public func catalogPayload() throws -> CatalogPayload? {
        readDiskIfNeeded()
        guard snapshotState.publicationId > 0 else { return nil }
        return CatalogPayload(
            catalog: try savedCatalog ?? Self.catalog(from: snapshotState),
            publicationId: snapshotState.publicationId,
            observedPublicationId: snapshotState.publicationId,
            isStale: false
        )
    }

    /// Apply one ready delta only if its full-set count and server digest agree.
    ///
    /// - Returns: The reconstructed catalogue when the resulting snapshot is coherent.
    /// - Throws: `.diverged` for an inconsistent reset/delta; the previous state remains.
    @discardableResult
    public func apply(
        _ domain: SyncSongsDomain, cursor: String, etag: String?
    ) throws -> CatalogPayload {
        readDiskIfNeeded()
        try domain.validate()
        guard domain.status == .ready,
              let publicationId = domain.publicationId, publicationId > 0,
              let position = domain.position.map({ try? SyncPosition(rawValue: $0) }),
              position != nil else {
            throw FestivalAPIError.invalidResponse
        }
        var items = domain.reset ? [:] : snapshotState.itemsBySongId
        var order = domain.reset ? [] : snapshotState.songIds
        for songId in domain.removed {
            items[songId] = nil
            order.removeAll { $0 == songId }
        }
        for item in domain.items {
            if items[item.songId] == nil {
                order.append(item.songId)
            }
            items[item.songId] = item
        }
        guard order.count == items.count,
              items.count == domain.totalCount,
              Self.manifestDigest(items: items) == domain.manifestDigest else {
            throw SongsSyncStoreError.diverged
        }
        let next = SongsSyncSnapshot(
            cursor: cursor, etag: etag, position: domain.position,
            publicationId: publicationId, currentSeason: domain.currentSeason,
            totalCount: domain.totalCount, manifestDigest: domain.manifestDigest,
            songIds: order, itemsBySongId: items
        )
        let catalog = try Self.catalog(from: next)
        try catalog.validate()
        generation += 1
        let saveGeneration = generation
        persistenceTask?.cancel()
        persistenceTask = nil
        persistenceGeneration.withLock { $0 = saveGeneration }
        try persist(next, expectedGeneration: saveGeneration)
        snapshotState = next
        loadedFromDisk = false
        return CatalogPayload(
            catalog: catalog, publicationId: publicationId,
            observedPublicationId: publicationId, isStale: false
        )
    }

    /// Persist a validated legacy `/api/songs` response without inventing sync cursors.
    ///
    /// - Parameters:
    ///   - rawData: Lossless wire JSON returned by `/api/songs`.
    ///   - payload: Validated decoded catalogue and publication provenance.
    public func persistLegacy(rawData: Data, payload: CatalogPayload) throws {
        readDiskIfNeeded()
        guard let object = try JSONSerialization.jsonObject(with: rawData) as? [String: Any],
              let rawSongs = object["songs"] as? [[String: Any]] else {
            throw FestivalAPIError.invalidCatalogue
        }
        var items: [String: SyncSongsItem] = [:]
        var order: [String] = []
        order.reserveCapacity(rawSongs.count)
        for songObject in rawSongs {
            guard let songId = songObject["songId"] as? String, !songId.isEmpty else {
                throw FestivalAPIError.invalidCatalogue
            }
            let data = try JSONSerialization.data(
                withJSONObject: songObject,
                options: [.sortedKeys, .withoutEscapingSlashes]
            )
            let sha = SHA256.hash(data: data).map {
                String(format: "%02x", $0)
            }.joined()
            if items[songId] == nil {
                order.append(songId)
            }
            items[songId] = SyncSongsItem(songId: songId, sha256: sha, songJSON: data)
        }
        guard order.count == payload.catalog.count else {
            throw FestivalAPIError.invalidCatalogue
        }
        let next = SongsSyncSnapshot(
            cursor: nil,
            etag: nil,
            position: nil,
            publicationId: payload.observedPublicationId,
            currentSeason: payload.catalog.currentSeason,
            totalCount: order.count,
            manifestDigest: Self.manifestDigest(items: items),
            songIds: order,
            itemsBySongId: items
        )
        let validated = try Self.catalog(from: next)
        try validated.validate()
        snapshotState = next
        loadedFromDisk = false
        generation += 1
        let saveGeneration = generation
        persistenceGeneration.withLock { $0 = saveGeneration }
        if let root = rootDirectory {
            let guardValue = persistenceGeneration
            persistenceTask?.cancel()
            persistenceTask = Task.detached(priority: .utility) {
                guard guardValue.withLock({ $0 == saveGeneration }) else { return }
                do {
                    try Self.persist(
                        next,
                        at: root,
                        expectedGeneration: saveGeneration,
                        generationLock: guardValue
                    )
                } catch {
                    Self.log.error(
                        "Legacy songs snapshot persistence failed: \(error.localizedDescription)"
                    )
                }
            }
        }
    }

    /// Wait for the latest decoupled legacy disk write.
    public func flushPersistence() async {
        await persistenceTask?.value
    }

    /// Atomically hide only `Sync/Songs`, leaving artwork state untouched.
    ///
    /// - Returns: Whether the persisted Songs directory was absent or cleanly removed.
    @discardableResult
    public func clear() -> Bool {
        readDiskIfNeeded()
        generation += 1
        let clearedGeneration = generation
        persistenceGeneration.withLock { $0 = clearedGeneration }
        persistenceTask?.cancel()
        persistenceTask = nil
        guard let root = rootDirectory else {
            snapshotState = SongsSyncSnapshot()
            loadedFromDisk = false
            return true
        }
        let source: URL
        let trash: URL
        let lease: SyncRootLease?
        if Self.hasCanonicalSongsLayout(root) {
            source = root.deletingLastPathComponent()
            var statBuf = stat()
            if Darwin.lstat(source.path, &statBuf) != 0 {
                let code = errno
                if code == ENOENT || code == ENOTDIR {
                    snapshotState = SongsSyncSnapshot()
                    loadedFromDisk = false
                    return true
                }
                Self.log.error("Songs snapshot clear failed: lstat errno=\(code)")
                return false
            }
            let syncParent = source
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            guard let opened = SyncRootLease.open(directory: syncParent),
                  opened.tryShared() else {
                Self.log.error("Songs snapshot clear could not acquire sync lease")
                return false
            }
            lease = opened
            trash = syncParent.appendingPathComponent(
                "Sync.trash-Songs-\(UUID().uuidString)", isDirectory: true
            )
        } else {
            source = root
            var statBuf = stat()
            if Darwin.lstat(source.path, &statBuf) != 0 {
                let code = errno
                if code == ENOENT || code == ENOTDIR {
                    snapshotState = SongsSyncSnapshot()
                    loadedFromDisk = false
                    return true
                }
                Self.log.error("Songs snapshot clear failed: lstat errno=\(code)")
                return false
            }
            lease = nil
            trash = root.deletingLastPathComponent().appendingPathComponent(
                "Sync.trash-Songs-\(UUID().uuidString)", isDirectory: true
            )
        }
        _ = lease
        let trashPath = trash.standardizedFileURL.path
        _ = ArtworkDiskStore.activeTrashLock.withLock { $0.insert(trashPath) }
        do {
            try persistenceGeneration.withLock { current in
                current = clearedGeneration
                try Self.atomicRename(from: source, to: trash)
            }
            snapshotState = SongsSyncSnapshot()
            loadedFromDisk = false
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(at: trash)
                _ = ArtworkDiskStore.activeTrashLock.withLock { $0.remove(trashPath) }
            }
            return true
        } catch {
            _ = ArtworkDiskStore.activeTrashLock.withLock { $0.remove(trashPath) }
            do {
                try fileManager.removeItem(at: source)
                snapshotState = SongsSyncSnapshot()
                loadedFromDisk = false
                return true
            } catch let removeError {
                Self.log.error(
                    "Songs snapshot clear failed: rename=\(error.localizedDescription) remove=\(removeError.localizedDescription)"
                )
                return false
            }
        }
    }

    /// Compute the server contract's digest from server-provided item SHAs.
    public nonisolated static func manifestDigest(
        items: [String: SyncSongsItem]
    ) -> String {
        let ordered = items.keys.sorted { lhs, rhs in
            lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
        }
        var data = Data()
        for songId in ordered {
            guard let item = items[songId] else { continue }
            data.append(Data("\(songId)\t\(item.sha256)\n".utf8))
        }
        return SHA256.hash(data: data).map {
            String(format: "%02x", $0)
        }.joined()
    }
}

private extension SongsSyncStore {
    static func catalog(from snapshot: SongsSyncSnapshot) throws -> SongsResponse {
        guard snapshot.formatVersion == 1,
              snapshot.songIds.count == snapshot.totalCount,
              snapshot.itemsBySongId.count == snapshot.totalCount,
              snapshot.manifestDigest == manifestDigest(items: snapshot.itemsBySongId) else {
            throw FestivalAPIError.invalidCatalogue
        }
        let items = try snapshot.songIds.map { songId in
            guard let item = snapshot.itemsBySongId[songId] else { throw FestivalAPIError.invalidCatalogue }
            return item.songJSON
        }
        let response = SongsResponse(
            count: snapshot.totalCount, currentSeason: snapshot.currentSeason, songs: try decodeSongs(items)
        )
        try response.validate()
        return response
    }

    /// Decodes songs on every core: nearly all the time goes to their population curves, and a cold launch waits for it.
    ///
    /// - Parameter items: Each song's wire JSON, in list order.
    /// - Returns: The songs in the same order.
    /// - Throws: The decoding error of the first part that has one.
    static func decodeSongs(_ items: [Data]) throws -> [Song] {
        let partSize = 64
        let parts = (items.count + partSize - 1) / partSize
        let results = OSAllocatedUnfairLock(initialState: [Result<[Song], any Error>?](repeating: nil, count: parts))
        DispatchQueue.concurrentPerform(iterations: parts) { part in
            let range = (part * partSize)..<min(items.count, (part + 1) * partSize)
            let result = Result<[Song], any Error> {
                var data = Data("[".utf8)
                for index in range {
                    if index > range.lowerBound { data.append(0x2c) }
                    data.append(items[index])
                }
                data.append(0x5d)
                return try JSONDecoder().decode([Song].self, from: data)
            }
            results.withLock { $0[part] = result }
        }
        return try results.withLock { $0 }.flatMap { try $0?.get() ?? [] }
    }

    func persist(_ next: SongsSyncSnapshot, expectedGeneration: Int) throws {
        guard let root = rootDirectory else { return }
        try prepareDirectories()
        guard let syncRoot = Self.canonicalSyncRoot(for: root) else {
            throw POSIXError(.EACCES)
        }
        let lease = SyncRootLease.open(
            directory: syncRoot.deletingLastPathComponent()
        )
        guard lease?.tryShared() == true else {
            throw POSIXError(.EWOULDBLOCK)
        }
        let temporary = root
            .appendingPathComponent("tmp", isDirectory: true)
            .appendingPathComponent("snapshot-\(UUID().uuidString).json.tmp")
        do {
            try JSONEncoder().encode(next).write(to: temporary, options: [])
            let committed = try persistenceGeneration.withLock { current -> Bool in
                guard current == expectedGeneration else { return false }
                try Self.atomicRename(
                    from: temporary, to: root.appendingPathComponent("snapshot.json")
                )
                return true
            }
            if !committed {
                try? fileManager.removeItem(at: temporary)
            }
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw error
        }
    }

    nonisolated static func persist(
        _ next: SongsSyncSnapshot,
        at root: URL,
        expectedGeneration: Int,
        generationLock: OSAllocatedUnfairLock<Int>
    ) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: root.appendingPathComponent("tmp", isDirectory: true),
            withIntermediateDirectories: true
        )
        var rootValues = URLResourceValues()
        rootValues.isExcludedFromBackup = true
        var writableRoot = root
        try writableRoot.setResourceValues(rootValues)
        #if os(iOS)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: root.path
        )
        #endif
        guard let syncRoot = canonicalSyncRoot(for: root),
              let lease = SyncRootLease.open(directory: syncRoot.deletingLastPathComponent()),
              lease.tryShared() else {
            throw POSIXError(.EACCES)
        }
        _ = lease
        let temporary = root
            .appendingPathComponent("tmp", isDirectory: true)
            .appendingPathComponent("snapshot-\(UUID().uuidString).json.tmp")
        do {
            try JSONEncoder().encode(next).write(to: temporary, options: [])
            let committed = try generationLock.withLock { current -> Bool in
                guard current == expectedGeneration else { return false }
                try atomicRename(from: temporary, to: root.appendingPathComponent("snapshot.json"))
                return true
            }
            if !committed {
                try? fileManager.removeItem(at: temporary)
            }
        } catch {
            try? fileManager.removeItem(at: temporary)
            throw error
        }
    }

    func prepareDirectories() throws {
        guard let root = rootDirectory else { return }
        try fileManager.createDirectory(
            at: root.appendingPathComponent("tmp", isDirectory: true),
            withIntermediateDirectories: true
        )
        var rootValues = URLResourceValues()
        rootValues.isExcludedFromBackup = true
        var rootCopy = root
        try rootCopy.setResourceValues(rootValues)
        #if os(iOS)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: root.path
        )
        #endif
    }

    static func canonicalSyncRoot(for root: URL) -> URL? {
        guard hasCanonicalSongsLayout(root) else { return nil }
        return root.deletingLastPathComponent().deletingLastPathComponent()
    }

    static func atomicRename(from source: URL, to destination: URL) throws {
        guard Darwin.rename(source.path, destination.path) == 0 else {
            let code = errno
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }
}
