import CryptoKit
import Darwin
import Foundation
import OSLog

/// Durable always-on Item Shop sync snapshot and its incremental state.
public struct ShopSyncSnapshot: Codable, Sendable, Equatable {
    public var formatVersion = 1
    public var cursor: String?
    public var etag: String?
    public var position: String?
    public var publicationId: Int
    public var totalCount: Int
    public var manifestDigest: String
    public var lastUpdated: String?
    public var songIds: [String]
    public var itemsBySongId: [String: SyncShopItem]

    public init(
        cursor: String? = nil, etag: String? = nil, position: String? = nil,
        publicationId: Int = 0, totalCount: Int = 0, manifestDigest: String = "",
        lastUpdated: String? = nil, songIds: [String] = [],
        itemsBySongId: [String: SyncShopItem] = [:]
    ) {
        self.cursor = cursor
        self.etag = etag
        self.position = position
        self.publicationId = publicationId
        self.totalCount = totalCount
        self.manifestDigest = manifestDigest
        self.lastUpdated = lastUpdated
        self.songIds = songIds
        self.itemsBySongId = itemsBySongId
    }

    /// Whether a validated snapshot has been committed (including a valid empty shop).
    public var hasCommittedSnapshot: Bool {
        position != nil || lastUpdated != nil || publicationId > 0 || !manifestDigest.isEmpty
    }
}

public enum ShopSyncStoreError: Error, Equatable, Sendable {
    case diverged
}

/// Atomic `Sync/Shop/v1/snapshot.json` owner, always writable independently of artwork.
public actor ShopSyncStore {
    nonisolated private static let log = Logger(
        subsystem: "com.sfenton.festivalscoretracker", category: "shop-sync-store"
    )

    public nonisolated let rootDirectory: URL?
    private let fileManager: FileManager
    private var snapshotState = ShopSyncSnapshot()
    private var loadedFromDisk = false
    private var generation = 0
    private let persistenceGeneration = OSAllocatedUnfairLock(initialState: 0)
    private var persistenceTask: Task<Void, Never>?

    /// Create a durable store, or an in-memory store when no root is supplied.
    ///
    /// - Parameters:
    ///   - rootDirectory: Canonical `Sync/Shop/v1` root, or `nil` for memory only.
    ///   - fileManager: Filesystem owner.
    public init(rootDirectory: URL? = nil, fileManager: FileManager = .default) {
        self.rootDirectory = rootDirectory?.standardizedFileURL
        self.fileManager = fileManager
        guard let root = self.rootDirectory else { return }
        let file = root.appendingPathComponent("snapshot.json")
        guard let data = try? Data(contentsOf: file),
              let decoded = try? JSONDecoder().decode(ShopSyncSnapshot.self, from: data),
              decoded.formatVersion == 1,
              decoded.hasCommittedSnapshot,
              (try? Self.shopResponse(from: decoded).validate()) != nil else {
            return
        }
        snapshotState = decoded
        loadedFromDisk = true
    }

    /// Whether a directory is exactly beneath the canonical `Sync/Shop/v1` guard.
    public nonisolated static func hasCanonicalShopLayout(_ root: URL) -> Bool {
        root.lastPathComponent == "v1"
            && root.deletingLastPathComponent().lastPathComponent == "Shop"
            && root.deletingLastPathComponent().deletingLastPathComponent()
                .lastPathComponent == "Sync"
    }

    public func snapshot() -> ShopSyncSnapshot { snapshotState }

    /// Read the cold disk shop snapshot without observing a live publication.
    public func loadFromDisk() throws -> ShopPayload? {
        guard loadedFromDisk, snapshotState.hasCommittedSnapshot else { return nil }
        let response = try Self.shopResponse(from: snapshotState)
        return ShopPayload(
            shop: response,
            sortedSongs: response.sortedSongs(),
            publicationId: nil,
            observedPublicationId: snapshotState.publicationId,
            isStale: true
        )
    }

    /// Reconstruct the current, validated live shop snapshot.
    public func shopPayload() throws -> ShopPayload? {
        guard snapshotState.hasCommittedSnapshot else { return nil }
        let response = try Self.shopResponse(from: snapshotState)
        let pub = snapshotState.publicationId
        return ShopPayload(
            shop: response,
            sortedSongs: response.sortedSongs(),
            publicationId: pub > 0 ? pub : nil,
            observedPublicationId: pub,
            isStale: loadedFromDisk
        )
    }

    /// Apply one ready delta or reset only if its full-set count and server digest agree.
    ///
    /// Handles late additions (`items` upsert), accidental removals (`removed`), flag
    /// changes (`leavingTomorrow`/`isNew`), and empty shops (`totalCount == 0`).
    ///
    /// - Returns: The reconstructed shop payload when the resulting snapshot is coherent.
    /// - Throws: `.diverged` for an inconsistent reset/delta; the previous state remains.
    @discardableResult
    public func apply(
        _ domain: SyncShopDomain, cursor: String, etag: String?
    ) throws -> ShopPayload {
        try domain.validate()
        guard domain.status == .ready,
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
            throw ShopSyncStoreError.diverged
        }
        let pub = domain.publicationId ?? snapshotState.publicationId
        let next = ShopSyncSnapshot(
            cursor: cursor, etag: etag, position: domain.position,
            publicationId: pub, totalCount: domain.totalCount,
            manifestDigest: domain.manifestDigest,
            lastUpdated: domain.lastUpdated,
            songIds: order, itemsBySongId: items
        )
        let response = try Self.shopResponse(from: next)
        try response.validate()
        generation += 1
        let saveGeneration = generation
        persistenceTask?.cancel()
        persistenceTask = nil
        persistenceGeneration.withLock { $0 = saveGeneration }
        try persist(next, expectedGeneration: saveGeneration)
        snapshotState = next
        loadedFromDisk = false
        return ShopPayload(
            shop: response,
            sortedSongs: response.sortedSongs(),
            publicationId: pub > 0 ? pub : nil,
            observedPublicationId: pub,
            isStale: false
        )
    }

    /// Persist a validated legacy `/api/shop` response without inventing sync cursors.
    ///
    /// - Parameters:
    ///   - rawData: Lossless wire JSON returned by `/api/shop`.
    ///   - payload: Validated decoded shop payload and publication provenance.
    public func persistLegacy(rawData: Data, payload: ShopPayload) throws {
        guard let object = try JSONSerialization.jsonObject(with: rawData) as? [String: Any],
              let rawSongs = object["songs"] as? [[String: Any]] else {
            throw FestivalAPIError.invalidShop
        }
        var items: [String: SyncShopItem] = [:]
        var order: [String] = []
        order.reserveCapacity(rawSongs.count)
        for songObject in rawSongs {
            guard let songId = songObject["songId"] as? String, !songId.isEmpty else {
                throw FestivalAPIError.invalidShop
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
            items[songId] = SyncShopItem(songId: songId, sha256: sha, offerJSON: data)
        }
        guard order.count == payload.shop.count else {
            throw FestivalAPIError.invalidShop
        }
        let next = ShopSyncSnapshot(
            cursor: nil,
            etag: nil,
            position: nil,
            publicationId: payload.observedPublicationId,
            totalCount: order.count,
            manifestDigest: Self.manifestDigest(items: items),
            lastUpdated: payload.shop.lastUpdated,
            songIds: order,
            itemsBySongId: items
        )
        let validated = try Self.shopResponse(from: next)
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
                        "Legacy shop snapshot persistence failed: \(error.localizedDescription)"
                    )
                }
            }
        }
    }

    /// Wait for the latest decoupled legacy disk write.
    public func flushPersistence() async {
        await persistenceTask?.value
    }

    /// Atomically hide only `Sync/Shop`, leaving artwork and songs state untouched.
    ///
    /// - Returns: Whether the persisted Shop directory was absent or cleanly removed.
    @discardableResult
    public func clear() -> Bool {
        generation += 1
        let clearedGeneration = generation
        persistenceGeneration.withLock { $0 = clearedGeneration }
        persistenceTask?.cancel()
        persistenceTask = nil
        guard let root = rootDirectory else {
            snapshotState = ShopSyncSnapshot()
            loadedFromDisk = false
            return true
        }
        let source: URL
        let trash: URL
        let lease: SyncRootLease?
        if Self.hasCanonicalShopLayout(root) {
            source = root.deletingLastPathComponent()
            var statBuf = stat()
            if Darwin.lstat(source.path, &statBuf) != 0 {
                let code = errno
                if code == ENOENT || code == ENOTDIR {
                    snapshotState = ShopSyncSnapshot()
                    loadedFromDisk = false
                    return true
                }
                Self.log.error("Shop snapshot clear failed: lstat errno=\(code)")
                return false
            }
            let syncParent = source
                .deletingLastPathComponent()
                .deletingLastPathComponent()
            guard let opened = SyncRootLease.open(directory: syncParent),
                  opened.tryShared() else {
                Self.log.error("Shop snapshot clear could not acquire sync lease")
                return false
            }
            lease = opened
            trash = syncParent.appendingPathComponent(
                "Sync.trash-Shop-\(UUID().uuidString)", isDirectory: true
            )
        } else {
            source = root
            var statBuf = stat()
            if Darwin.lstat(source.path, &statBuf) != 0 {
                let code = errno
                if code == ENOENT || code == ENOTDIR {
                    snapshotState = ShopSyncSnapshot()
                    loadedFromDisk = false
                    return true
                }
                Self.log.error("Shop snapshot clear failed: lstat errno=\(code)")
                return false
            }
            lease = nil
            trash = root.deletingLastPathComponent().appendingPathComponent(
                "Sync.trash-Shop-\(UUID().uuidString)", isDirectory: true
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
            snapshotState = ShopSyncSnapshot()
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
                snapshotState = ShopSyncSnapshot()
                loadedFromDisk = false
                return true
            } catch let removeError {
                Self.log.error(
                    "Shop snapshot clear failed: rename=\(error.localizedDescription) remove=\(removeError.localizedDescription)"
                )
                return false
            }
        }
    }

    /// Compute the server contract's digest from server-provided item SHAs.
    public nonisolated static func manifestDigest(
        items: [String: SyncShopItem]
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

private extension ShopSyncStore {
    static func shopResponse(from snapshot: ShopSyncSnapshot) throws -> ShopResponse {
        guard snapshot.formatVersion == 1,
              snapshot.songIds.count == snapshot.totalCount,
              snapshot.itemsBySongId.count == snapshot.totalCount,
              snapshot.manifestDigest == manifestDigest(items: snapshot.itemsBySongId) else {
            throw FestivalAPIError.invalidShop
        }
        var data = Data(#"{"count":"#.utf8)
        data.append(Data(String(snapshot.totalCount).utf8))
        if let lastUpdated = snapshot.lastUpdated {
            let encoded = try JSONEncoder().encode(lastUpdated)
            data.append(Data(#","lastUpdated":"#.utf8))
            data.append(encoded)
        }
        data.append(Data(#","songs":["#.utf8))
        for (index, songId) in snapshot.songIds.enumerated() {
            guard let item = snapshot.itemsBySongId[songId] else {
                throw FestivalAPIError.invalidShop
            }
            if index > 0 { data.append(0x2c) }
            data.append(item.offerJSON)
        }
        data.append(Data("]}".utf8))
        let response = try JSONDecoder().decode(ShopResponse.self, from: data)
        try response.validate()
        return response
    }

    func persist(_ next: ShopSyncSnapshot, expectedGeneration: Int) throws {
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
        _ next: ShopSyncSnapshot,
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
        guard hasCanonicalShopLayout(root) else { return nil }
        return root.deletingLastPathComponent().deletingLastPathComponent()
    }

    static func atomicRename(from source: URL, to destination: URL) throws {
        guard Darwin.rename(source.path, destination.path) == 0 else {
            let code = errno
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }
}
