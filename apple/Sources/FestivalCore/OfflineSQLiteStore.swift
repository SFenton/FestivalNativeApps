import Darwin
import Foundation
import os
import SQLite3

// MARK: - Offline store

/// The writer owns one generation; all failures preserve committed state.
public enum OfflineSQLiteStoreError: Error, Equatable, Sendable {
    case busy, database, corrupt, integrity(String, String)
}

/// Downloaded and decoded shards, applied together without a network lease.
public struct OfflineGlobalBatch: Sendable {
    public let manifests: [String: OfflineDomainManifest]
    public let shards: [String: [String: OfflineShard]]
    public let stagedShardKeys: [String: Set<String>]
    public let shardLoader: (@Sendable (String, OfflineShardRef) throws -> OfflineShard?)?
    public let wantedSoloInstruments: Set<Instrument>
    public let forceRebuild: Bool
    public let expectedSoloBoardPolicyEpoch: UInt64?
    public init(manifests: [String: OfflineDomainManifest], shards: [String: [String: OfflineShard]] = [:],
                stagedShardKeys: [String: Set<String>] = [:],
                shardLoader: (@Sendable (String, OfflineShardRef) throws -> OfflineShard?)? = nil,
                wantedSoloInstruments: Set<Instrument> = Set(Instrument.allCases), forceRebuild: Bool = false,
                expectedSoloBoardPolicyEpoch: UInt64? = nil) {
        self.manifests = manifests; self.shards = shards; self.stagedShardKeys = stagedShardKeys
        self.shardLoader = shardLoader; self.wantedSoloInstruments = wantedSoloInstruments
        self.forceRebuild = forceRebuild; self.expectedSoloBoardPolicyEpoch = expectedSoloBoardPolicyEpoch
    }
    func hasShard(domain: String, key: String) -> Bool {
        shards[domain]?[key] != nil || stagedShardKeys[domain]?.contains(key) == true
    }
    func incomingKeys(domain: String) -> Set<String> {
        var keys = stagedShardKeys[domain] ?? []
        if let inline = shards[domain]?.keys { keys.formUnion(inline) }
        return keys
    }
    func loadShard(domain: String, ref: OfflineShardRef) throws -> OfflineShard? {
        if let inline = shards[domain]?[ref.shardKey] { return inline }
        return try shardLoader?(domain, ref)
    }
}

/// One subject response, with selected identities and already-decoded subscribed artifacts.
public struct OfflineSubjectBatch: Sendable {
    public let manifests: [String: OfflineDomainManifest]
    public let shards: [String: [String: OfflineShard]]
    public let wantedFamilies: [String: Set<SubjectFamily>]
    public let selected: Set<String>
    public let commitGuard: (@Sendable (() throws -> Void) throws -> Void)?
    public init(manifests: [String: OfflineDomainManifest], shards: [String: [String: OfflineShard]],
                wantedFamilies: [String: Set<SubjectFamily>], selected: Set<String>,
                commitGuard: (@Sendable (() throws -> Void) throws -> Void)? = nil) {
        self.manifests = manifests; self.shards = shards; self.wantedFamilies = wantedFamilies; self.selected = selected
        self.commitGuard = commitGuard
    }
}

/// The committed position is independent of the service publication.
public struct OfflineCommitResult: Sendable {
    public let generation: UUID
    public let domains: Set<String>
    public init(generation: UUID, domains: Set<String>) { self.generation = generation; self.domains = domains }
}

/// Single writer for structured offline domains, with a process-wide memory gate.
public actor OfflineSQLiteStore {
    public nonisolated let rootDirectory: URL?
    public nonisolated let readStore: OfflineReadStore
    private let gate: OfflineSQLiteGate
    private final class RecoveryHookBox: @unchecked Sendable {
        private let lock = NSLock()
        private var handler: (@Sendable () async -> Void)?
        func set(_ next: (@Sendable () async -> Void)?) {
            lock.lock(); defer { lock.unlock() }
            handler = next
        }
        func get() -> (@Sendable () async -> Void)? {
            lock.lock(); defer { lock.unlock() }
            return handler
        }
    }
    private let corruptRecoveryHook = RecoveryHookBox()

    /// Register a callback invoked whenever corruption recovery atomically replaces the entire SQLite store.
    public nonisolated func setCorruptRecoveryHandler(_ handler: (@Sendable () async -> Void)?) {
        corruptRecoveryHook.set(handler)
    }

    private func recoverFromCorruption() async -> Bool {
        let cleared = await clear()
        if cleared, let handler = corruptRecoveryHook.get() {
            await handler()
        }
        return cleared
    }

    private struct FileStamp: Equatable {
        let dev: UInt64
        let inode: UInt64
        let size: Int64
        let mtimeSec: Int
        let mtimeNsec: Int
    }

    private struct DiskStorageStamp: Equatable {
        let pointer: UUID?
        let db: FileStamp
        let wal: FileStamp?
    }

    private struct StorageMetricsCacheKey: Equatable {
        let generation: UUID
        let version: UInt64
        let sharedDiskVersion: UInt64
        let diskStamp: DiskStorageStamp?
    }

    private static let sharedDiskMutationVersions = OSAllocatedUnfairLock<[String: UInt64]>(initialState: [:])

    private static func fileStamp(at url: URL) -> FileStamp? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return FileStamp(
            dev: UInt64(bitPattern: Int64(info.st_dev)),
            inode: UInt64(info.st_ino),
            size: Int64(info.st_size),
            mtimeSec: info.st_mtimespec.tv_sec,
            mtimeNsec: info.st_mtimespec.tv_nsec
        )
    }

    private func diskStorageStamp(for root: URL) -> DiskStorageStamp? {
        let pointer: UUID?
        let dbURL: URL
        switch Self.readCurrentPointer(root: root) {
        case .valid(let diskGen):
            pointer = diskGen
            dbURL = root.appendingPathComponent("gen-\(diskGen.uuidString)").appendingPathComponent("festival.sqlite")
        case .unreadableOrMalformed:
            return nil
        case .absent:
            pointer = nil
            dbURL = root.appendingPathComponent("gen-\(generation.uuidString)").appendingPathComponent("festival.sqlite")
        }
        guard let db = Self.fileStamp(at: dbURL) else { return nil }
        let wal = Self.fileStamp(at: URL(fileURLWithPath: dbURL.path + "-wal"))
        return DiskStorageStamp(pointer: pointer, db: db, wal: wal)
    }

    private func storageMetricsCacheKey() -> StorageMetricsCacheKey? {
        if let root = rootDirectory {
            guard let diskStamp = diskStorageStamp(for: root) else { return nil }
            let sharedVersion = Self.sharedDiskMutationVersions.withLock { $0[root.path] ?? 0 }
            return StorageMetricsCacheKey(
                generation: generation,
                version: storageMutationVersion,
                sharedDiskVersion: sharedVersion,
                diskStamp: diskStamp
            )
        }
        return StorageMetricsCacheKey(
            generation: generation,
            version: storageMutationVersion,
            sharedDiskVersion: 0,
            diskStamp: nil
        )
    }

    /// Clear cached storage metrics synchronously after a committed SQLite mutation.
    private func invalidateStorageMetrics() {
        storageMutationVersion &+= 1
        cachedStorageMetrics = nil
        if let root = rootDirectory {
            Self.sharedDiskMutationVersions.withLock { versions in
                versions[root.path, default: 0] &+= 1
            }
        }
    }

    private var writer: OfflineSQLiteConnection?
    private var generation = UUID()
    private var commits = 0
    private var soloBoardPolicyEpoch: UInt64 = 0
    private var cachedRivalsCounts: [String: (shas: String, count: Int)] = [:]
    private var storageMutationVersion: UInt64 = 0
    private var cachedStorageMetrics: (key: StorageMetricsCacheKey, metrics: [SyncDomainID: (bytes: Int64, itemCount: Int)])?
    private var dbstatAvailable: Bool?
    private var corruptOnOpen = false
    private var pendingRestore: (trash: URL, target: URL, generation: UUID, wasCorrupt: Bool)?
    private let fileManager: FileManager

    /// Open an existing canonical generation or create an isolated in-memory store.
    public init(rootDirectory: URL? = nil, fileManager: FileManager = .default) {
        let root = rootDirectory?.standardizedFileURL
        self.rootDirectory = root; self.fileManager = fileManager
        var connection: OfflineSQLiteConnection?
        var db: URL?
        var isFreshCreation = false
        var isCorrupt = false
        var recoveredPending: (trash: URL, target: URL, generation: UUID, wasCorrupt: Bool)?
        var initLease: (Int32, SyncRootLease?)?
        defer {
            if let lease = initLease {
                if lease.0 >= 0 { flock(lease.0, LOCK_UN); Darwin.close(lease.0) }
                withExtendedLifetime(lease.1) {}
            }
        }
        if let root {
            let canonical = Self.hasCanonicalOfflineLayout(root)
            let parent = canonical ? root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() : root.deletingLastPathComponent()
            let target = canonical ? root.deletingLastPathComponent() : root
            let trashPrefix = Self.trashPrefix(for: root, canonical: canonical)
            initLease = Self.tryAcquireWriterSync(root: root, fileManager: fileManager)
            if initLease != nil {
                if !fileManager.fileExists(atPath: target.path) {
                    let activeTrash = ArtworkDiskStore.activeTrashLock.withLock { $0 }
                    if let entries = try? fileManager.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.contentModificationDateKey]),
                       let orphan = entries
                        .filter({ $0.lastPathComponent.hasPrefix(trashPrefix) && !activeTrash.contains($0.standardizedFileURL.path) })
                        .sorted(by: {
                            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                            return a > b
                        }).first {
                        do {
                            try fileManager.moveItem(at: orphan, to: target)
                        } catch {
                            ArtworkDiskStore.activeTrashLock.withLock { _ = $0.insert(orphan.standardizedFileURL.path) }
                            recoveredPending = (trash: orphan, target: target, generation: generation, wasCorrupt: false)
                        }
                    }
                }
                if recoveredPending == nil {
                    switch Self.readCurrentPointer(root: root, fileManager: fileManager) {
                    case .valid(let id):
                        generation = id
                        let candidate = root.appendingPathComponent("gen-\(id.uuidString)").appendingPathComponent("festival.sqlite")
                        if fileManager.fileExists(atPath: candidate.path) {
                            db = candidate
                        }
                    case .unreadableOrMalformed:
                        db = nil
                    case .absent:
                        if Self.hasExistingGenerationDirectory(root: root, fileManager: fileManager) == false {
                            let initial = root.appendingPathComponent("gen-\(generation.uuidString)").appendingPathComponent("festival.sqlite")
                            Self.prepare(root, within: root, fileManager: fileManager)
                            Self.prepare(initial.deletingLastPathComponent(), within: root, fileManager: fileManager)
                            db = initial
                            isFreshCreation = true
                        }
                    }
                }
            } else if fileManager.fileExists(atPath: target.path) {
                if case .valid(let id) = Self.readCurrentPointer(root: root, fileManager: fileManager) {
                    let candidate = root.appendingPathComponent("gen-\(id.uuidString)").appendingPathComponent("festival.sqlite")
                    if fileManager.fileExists(atPath: candidate.path) {
                        do {
                            try OfflineSQLiteConnection.validateSQLiteHeader(at: candidate)
                            generation = id
                            db = candidate
                        } catch OfflineSQLiteStoreError.corrupt {
                            isCorrupt = true
                        } catch {
                            db = nil
                        }
                    }
                }
            }
        }
        var flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX | (isFreshCreation ? SQLITE_OPEN_CREATE : 0)
        #if os(iOS)
        if root != nil { flags |= SQLITE_OPEN_FILEPROTECTION_COMPLETEUNTILFIRSTUSERAUTHENTICATION }
        #endif
        if let root, let db, initLease != nil, recoveredPending == nil {
            do {
                if !isFreshCreation {
                    try OfflineSQLiteConnection.validateSQLiteHeader(at: db)
                }
                let opened = try OfflineSQLiteConnection(path: db.path, flags: flags)
                try Self.configure(opened, disk: true)
                if isFreshCreation {
                    try opened.transaction { try opened.exec(OfflineSQLiteSchema.ddl); try opened.exec("PRAGMA user_version = 1") }
                    try Self.publishPointer(root: root, generation: generation, fileManager: fileManager)
                } else {
                    try Self.initializeEmptySchemaIfNeeded(opened)
                }
                connection = opened
                Self.protect(db, fileManager: fileManager)
            } catch OfflineSQLiteStoreError.corrupt {
                isCorrupt = true
            } catch {
                // Never quarantine or silently fall back to :memory: on IOERR/CANTOPEN/pre-first-unlock.
                connection = nil
            }
        } else if root == nil {
            let mem = try! OfflineSQLiteConnection(path: ":memory:", flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX)
            try? Self.configure(mem, disk: false)
            try? mem.transaction { try mem.exec(OfflineSQLiteSchema.ddl); try mem.exec("PRAGMA user_version = 1") }
            connection = mem
        }
        self.writer = connection
        self.corruptOnOpen = isCorrupt
        self.pendingRestore = recoveredPending
        let gateDBURL: URL? = isCorrupt ? nil : (initLease != nil ? (connection == nil ? nil : db) : db)
        let gate = OfflineSQLiteGate(memory: root == nil ? connection : nil, writer: connection, dbURL: gateDBURL, rootDirectory: root, generation: generation, corrupt: isCorrupt)
        self.gate = gate
        readStore = OfflineReadStore(gate: gate)
    }

    private func ensureOpenWriter() throws -> OfflineSQLiteConnection {
        if let pending = pendingRestore {
            guard fileManager.fileExists(atPath: pending.trash.path),
                  !fileManager.fileExists(atPath: pending.target.path) else {
                throw OfflineSQLiteStoreError.database
            }
            do {
                try fileManager.moveItem(at: pending.trash, to: pending.target)
            } catch {
                throw OfflineSQLiteStoreError.database
            }
            ArtworkDiskStore.activeTrashLock.withLock { _ = $0.remove(pending.trash.standardizedFileURL.path) }
            generation = pending.generation
            corruptOnOpen = pending.wasCorrupt
            pendingRestore = nil
            if let root = rootDirectory, case .valid(let id) = Self.readCurrentPointer(root: root, fileManager: fileManager) {
                generation = id
            }
        }
        if corruptOnOpen { throw OfflineSQLiteStoreError.corrupt }
        guard let root = rootDirectory else {
            if let writer { return writer }
            throw OfflineSQLiteStoreError.database
        }
        let canonical = Self.hasCanonicalOfflineLayout(root)
        let parent = canonical ? root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() : root.deletingLastPathComponent()
        let target = canonical ? root.deletingLastPathComponent() : root
        let trashPrefix = Self.trashPrefix(for: root, canonical: canonical)
        if !fileManager.fileExists(atPath: target.path) {
            let activeTrash = ArtworkDiskStore.activeTrashLock.withLock { $0 }
            if let entries = try? fileManager.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.contentModificationDateKey]),
               let orphan = entries
                .filter({ $0.lastPathComponent.hasPrefix(trashPrefix) && !activeTrash.contains($0.standardizedFileURL.path) })
                .sorted(by: {
                    let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return a > b
                }).first {
                do {
                    try fileManager.moveItem(at: orphan, to: target)
                } catch {
                    throw OfflineSQLiteStoreError.database
                }
            }
        }
        switch Self.readCurrentPointer(root: root, fileManager: fileManager) {
        case .valid(let diskGen):
            let candidate = root.appendingPathComponent("gen-\(diskGen.uuidString)").appendingPathComponent("festival.sqlite")
            let dbExists = fileManager.fileExists(atPath: candidate.path)
            if let writer, diskGen == generation, dbExists {
                return writer
            }
            if !dbExists {
                self.writer = nil
                generation = diskGen
                gate.reopen(generation: diskGen, dbURL: nil, writer: nil)
                throw OfflineSQLiteStoreError.database
            }
            self.writer = nil
            generation = diskGen
            do {
                try OfflineSQLiteConnection.validateSQLiteHeader(at: candidate)
            } catch OfflineSQLiteStoreError.corrupt {
                corruptOnOpen = true
                throw OfflineSQLiteStoreError.corrupt
            }
            let opened = try OfflineSQLiteConnection(path: candidate.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX | Self.protectionFlag)
            try Self.configure(opened, disk: true)
            try Self.initializeEmptySchemaIfNeeded(opened)
            Self.protect(candidate, fileManager: fileManager)
            writer = opened
            gate.reopen(generation: generation, dbURL: candidate, writer: opened)
            return opened

        case .unreadableOrMalformed:
            self.writer = nil
            gate.reopen(generation: generation, dbURL: nil, writer: nil)
            throw OfflineSQLiteStoreError.database

        case .absent:
            let existingPath = writerPath(root: root)
            let dbExists = fileManager.fileExists(atPath: existingPath.path)
            if let writer {
                if dbExists {
                    try Self.publishPointer(root: root, generation: generation, fileManager: fileManager)
                    return writer
                }
                self.writer = nil
                gate.reopen(generation: generation, dbURL: nil, writer: nil)
                throw OfflineSQLiteStoreError.database
            }
            guard Self.hasExistingGenerationDirectory(root: root, fileManager: fileManager) == false else {
                gate.reopen(generation: generation, dbURL: nil, writer: nil)
                throw OfflineSQLiteStoreError.database
            }
            let db = writerPath(root: root)
            Self.prepare(root, within: root, fileManager: fileManager)
            Self.prepare(db.deletingLastPathComponent(), within: root, fileManager: fileManager)
            let opened = try OfflineSQLiteConnection(path: db.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | Self.protectionFlag)
            try Self.configure(opened, disk: true)
            if try opened.scalar("PRAGMA user_version") == 0 {
                try opened.transaction { try opened.exec(OfflineSQLiteSchema.ddl); try opened.exec("PRAGMA user_version = 1") }
            }
            try Self.publishPointer(root: root, generation: generation, fileManager: fileManager)
            Self.protect(db, fileManager: fileManager)
            writer = opened
            gate.reopen(generation: generation, dbURL: db, writer: opened)
            return opened
        }
    }

    /// Initializes the v1 schema only when an existing `user_version = 0` database has no user schema objects.
    /// Existing databases with tables and `user_version != 1` stay open so `applyGlobal` or `ensureV1SchemaIfNeeded` rebuilds them cleanly.
    private nonisolated static func initializeEmptySchemaIfNeeded(_ db: OfflineSQLiteConnection) throws {
        guard try db.scalar("PRAGMA user_version") == 0 else { return }
        let existingObjects = try db.scalar(
            "SELECT COUNT(*) FROM sqlite_master WHERE type IN ('table','index','trigger','view') AND name NOT LIKE 'sqlite_%'"
        )
        guard existingObjects == 0 else { return }
        try db.transaction {
            try db.exec(OfflineSQLiteSchema.ddl)
            try db.exec("PRAGMA user_version = 1")
        }
    }

    /// Rebuilds an existing unversioned or mismatched (`user_version != 1`) database to a clean v1 generation
    /// so non-global writers (`purgeUnselectedSubjects`, `applySubjects`, `shrinkSoloBoards`, `clearDomain`)
    /// recover even when global sync domains are disabled.
    private func ensureV1SchemaIfNeeded() async throws {
        let db = try ensureOpenWriter()
        let version = try gate.withWriter { try $0.scalar("PRAGMA user_version") }
        guard version != 1 else { return }
        let emptyBatch = OfflineGlobalBatch(manifests: [:], shards: [:], forceRebuild: true)
        if let root = rootDirectory {
            _ = try await rebuildGlobal(emptyBatch, root: root, db: db)
        } else {
            let fresh = try OfflineSQLiteConnection(path: ":memory:", flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX)
            try Self.configure(fresh, disk: false)
            try fresh.transaction {
                try fresh.exec(OfflineSQLiteSchema.ddl)
                try fresh.exec("PRAGMA user_version = 1")
            }
            let nextGen = UUID()
            writer = nil
            await gate.drain(releaseHandles: true)
            writer = fresh
            generation = nextGen
            gate.reopen(generation: nextGen, dbURL: nil, writer: fresh)
        }
    }

    /// Parse a solo board chart code from `inst:<chart>:...`, returning `nil` on malformed keys.
    private nonisolated static func soloChartCode(from shardKey: String) -> Int? {
        guard shardKey.hasPrefix("inst:") else { return nil }
        let parts = shardKey.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        return Int(parts[1])
    }

    private nonisolated static func isSubscribedBoardShard(domain: String, shardKey: String, wantedCodes: Set<Int>) -> Bool {
        guard domain == "offline-boards", shardKey.hasPrefix("inst:") else { return true }
        guard let chart = soloChartCode(from: shardKey) else { return false }
        return wantedCodes.contains(chart)
    }

    /// Canonical roots alone may take the parent lease or rename a sibling.
    public nonisolated static func hasCanonicalOfflineLayout(_ url: URL) -> Bool {
        url.lastPathComponent == "v1" && url.deletingLastPathComponent().lastPathComponent == "Offline" &&
        url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "Sync"
    }

    /// Returns the orphan-trash directory prefix for `root`, keeping canonical `Sync/Offline/v1`
    /// roots on `Sync.trash-Offline-` while scoping shallow test roots to their own leaf name.
    private nonisolated static func trashPrefix(for root: URL, canonical: Bool) -> String {
        canonical ? "Sync.trash-Offline-" : "Sync.trash-Offline-" + root.lastPathComponent + "-"
    }

    /// The distinct committed chart inventory, including empty instrument shards.
    /// Unreadable or corrupt storage conservatively reports all instruments so pruning confirmation and cleanup are never bypassed.
    public func syncedSoloBoardInstruments() -> Set<Instrument> {
        if corruptOnOpen || pendingRestore != nil { return Set(Instrument.allCases) }
        do {
            return try gate.withReader { try Self.syncedSoloBoardInstruments($0) }
        } catch {
            return Set(Instrument.allCases)
        }
    }

    private static func syncedSoloBoardInstruments(_ db: OfflineSQLiteConnection) throws -> Set<Instrument> {
        guard try db.scalar("PRAGMA user_version") == 1 else { return Set(Instrument.allCases) }
        var instruments: Set<Instrument> = []
        for row in try db.query("SELECT DISTINCT chart FROM board WHERE kind = 0") {
            if let chart = row.first as? Int64, (0..<Instrument.allCases.count).contains(Int(chart)) {
                instruments.insert(Instrument.allCases[Int(chart)])
            }
        }
        for row in try db.query("SELECT shard_key FROM shard WHERE domain = 'offline-boards' AND shard_key LIKE 'inst:%'") {
            if let key = row.first as? String {
                let parts = key.split(separator: ":")
                if parts.count >= 2, let chart = Int(parts[1]), (0..<Instrument.allCases.count).contains(chart) {
                    instruments.insert(Instrument.allCases[chart])
                }
            }
        }
        return instruments
    }

    private static func committedFamilies(_ key: String, db: OfflineSQLiteConnection) throws -> Set<SubjectFamily> {
        let value = try db.text("SELECT value FROM meta WHERE key = ?", ["local:subject_families:\(key)"])
        return Set((value ?? "").split(separator: ",").compactMap { SubjectFamily(rawValue: String($0)) })
    }

    internal enum CurrentPointerState {
        case absent
        case valid(UUID)
        case unreadableOrMalformed
    }

    private nonisolated static func isNoSuchFileError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError { return true }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT) { return true }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isNoSuchFileError(underlying)
        }
        return false
    }

    internal nonisolated static func readCurrentPointer(root: URL, fileManager: FileManager = .default) -> CurrentPointerState {
        let currentURL = root.appendingPathComponent("current")
        let text: String
        do {
            text = try String(contentsOf: currentURL, encoding: .utf8)
        } catch {
            return isNoSuchFileError(error) ? .absent : .unreadableOrMalformed
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("gen-"), !trimmed.contains("\n"),
              let id = UUID(uuidString: String(trimmed.dropFirst(4))) else {
            return .unreadableOrMalformed
        }
        return .valid(id)
    }

    private nonisolated static func hasExistingGenerationDirectory(root: URL, fileManager: FileManager) -> Bool? {
        do {
            let entries = try fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            return entries.contains { $0.lastPathComponent.hasPrefix("gen-") }
        } catch {
            return isNoSuchFileError(error) ? false : nil
        }
    }

    private func activeDiskDatabaseURL(root: URL) throws -> URL {
        switch Self.readCurrentPointer(root: root, fileManager: fileManager) {
        case .valid(let diskGen):
            let candidate = root.appendingPathComponent("gen-\(diskGen.uuidString)").appendingPathComponent("festival.sqlite")
            guard fileManager.fileExists(atPath: candidate.path) else {
                gate.evictReaders()
                throw OfflineSQLiteStoreError.database
            }
            return candidate
        case .unreadableOrMalformed:
            gate.evictReaders()
            throw OfflineSQLiteStoreError.database
        case .absent:
            let candidate = writerPath(root: root)
            guard fileManager.fileExists(atPath: candidate.path) else {
                gate.evictReaders()
                throw OfflineSQLiteStoreError.database
            }
            return candidate
        }
    }

    /// Whether any durable rows, shards, domain positions, or status markers exist for `domain` (including zero-row shards).
    /// Unreadable or corrupt storage conservatively reports stored state so disabled-domain reconciliation does not skip clearing.
    public func hasStoredState(for domain: SyncDomainID) -> Bool {
        switch domain {
        case .topSongLeaderboards, .topGlobalLeaderboards, .selectedProfileScores, .selectedProfileRivals:
            break
        default:
            return false
        }
        if corruptOnOpen || pendingRestore != nil { return true }
        do {
            return try gate.withReader { db -> Bool in
                guard try db.scalar("PRAGMA user_version") == 1 else { return true }
                switch domain {
                case .topSongLeaderboards:
                    return try db.scalar("SELECT COUNT(*) FROM board") > 0
                        || db.scalar("SELECT COUNT(*) FROM shard WHERE domain IN ('offline-boards','offline-bandboards')") > 0
                        || db.scalar("SELECT COUNT(*) FROM domain_state WHERE domain IN ('offline-boards','offline-bandboards')") > 0
                case .topGlobalLeaderboards:
                    return try db.scalar("SELECT COUNT(*) FROM player_stat WHERE domain = 0") > 0
                        || db.scalar("SELECT COUNT(*) FROM band_stat WHERE domain = 0") > 0
                        || db.scalar("SELECT COUNT(*) FROM shard WHERE domain = 'offline-rankings'") > 0
                        || db.scalar("SELECT COUNT(*) FROM domain_state WHERE domain = 'offline-rankings'") > 0
                case .selectedProfileScores:
                    return try db.scalar("SELECT COUNT(*) FROM subject_score") > 0
                        || db.scalar("SELECT COUNT(*) FROM subject_rank_history") > 0
                        || db.scalar("SELECT COUNT(*) FROM subject_doc WHERE artifact_key NOT IN ('p.rivals_all','p.rivals_lb')") > 0
                        || db.scalar("SELECT COUNT(*) FROM shard WHERE (domain LIKE 'p:%' OR domain LIKE 'b:%') AND shard_key NOT IN ('p.rivals_all','p.rivals_lb')") > 0
                        || db.scalar("SELECT COUNT(*) FROM meta WHERE key LIKE 'local:subject_families:%' AND (',' || value || ',') LIKE '%,scores,%'") > 0
                case .selectedProfileRivals:
                    return try db.scalar("SELECT COUNT(*) FROM subject_doc WHERE artifact_key IN ('p.rivals_all','p.rivals_lb')") > 0
                        || db.scalar("SELECT COUNT(*) FROM shard WHERE domain LIKE 'p:%' AND shard_key IN ('p.rivals_all','p.rivals_lb')") > 0
                        || db.scalar("SELECT COUNT(*) FROM meta WHERE key LIKE 'local:subject_families:%' AND (',' || value || ',') LIKE '%,rivals,%'") > 0
                default:
                    return false
                }
            }
        } catch {
            return true
        }
    }

    /// Whether any shared global tables (`offline-meta`, `offline-dir`, `offline-profiles`, directory
    /// accounts/bands, profile stats, or owned `meta` ledger keys) currently hold durable state.
    public func hasStoredSharedGlobalState() -> Bool {
        if corruptOnOpen || pendingRestore != nil { return true }
        do {
            return try gate.withReader { db -> Bool in
                guard try db.scalar("PRAGMA user_version") == 1 else { return true }
                return try db.scalar("SELECT COUNT(*) FROM player_stat WHERE domain = 1") > 0
                    || db.scalar("SELECT COUNT(*) FROM band_stat WHERE domain = 1") > 0
                    || db.scalar("SELECT COUNT(*) FROM band") > 0
                    || db.scalar("SELECT COUNT(*) FROM account") > 0
                    || db.scalar("SELECT COUNT(*) FROM shard WHERE domain IN ('offline-meta','offline-dir','offline-profiles')") > 0
                    || db.scalar("SELECT COUNT(*) FROM domain_state WHERE domain IN ('offline-meta','offline-dir','offline-profiles')") > 0
                    || db.scalar("SELECT COUNT(*) FROM meta WHERE key = 'offline-meta:keys'") > 0
            }
        } catch {
            return true
        }
    }

    private static let structuredSQLiteDomains: [SyncDomainID] = [
        .topSongLeaderboards, .topGlobalLeaderboards, .selectedProfileScores, .selectedProfileRivals,
    ]

    private func directoryBytes(at url: URL) -> Int64 {
        guard fileManager.fileExists(atPath: url.path) else { return 0 }
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize, size > 0 else { continue }
            total += Int64(size)
        }
        return total
    }

    /// Conservative non-empty storage estimate when SQLite is corrupt or unreadable so
    /// per-domain Clear actions remain enabled and retained disk bytes are not hidden.
    private func fallbackStorageMetrics() -> [SyncDomainID: (bytes: Int64, itemCount: Int)] {
        var total: Int64 = 0
        if let trash = pendingRestore?.trash { total += directoryBytes(at: trash) }
        if let root = rootDirectory { total += directoryBytes(at: root) }
        let domains = Self.structuredSQLiteDomains
        let count = Int64(domains.count)
        let effective = max(count, total)
        let base = effective / count
        let remainder = effective % count
        var result: [SyncDomainID: (bytes: Int64, itemCount: Int)] = [:]
        for (index, domain) in domains.enumerated() {
            let share = base + (Int64(index) < remainder ? 1 : 0)
            result[domain] = (bytes: max(1, share), itemCount: 0)
        }
        return result
    }

    /// The SQLite page allocation is attributed to committed domain rows and subject document blobs.
    public func storageMetrics() -> [SyncDomainID: (bytes: Int64, itemCount: Int)] {
        if corruptOnOpen || pendingRestore != nil { return fallbackStorageMetrics() }
        LaunchTimeline.mark("offline.metrics.begin")
        defer { LaunchTimeline.mark("offline.metrics.end") }
        let cacheKey = storageMetricsCacheKey()
        if let cached = cachedStorageMetrics, let cacheKey, cached.key == cacheKey { return cached.metrics }
        if dbstatAvailable == nil { dbstatAvailable = (try? gate.withReader { try $0.scalar("SELECT 1 FROM dbstat LIMIT 1") }) != nil }
        let supportsDbstat = dbstatAvailable == true
        var result: [SyncDomainID: (bytes: Int64, itemCount: Int)] = [:]
        struct ReaderMetrics {
            let size: Int64
            let items: [(String, String, Int64)]
            let rivalsDocBytes: Int64
            let scoreDocBytes: Int64
            let rivalsMetaCounts: [String: Int]
            let rivalsShas: [String: String]
            let tables: [String: Int64]
            let active: Set<SyncDomainID>
            let scoreRows: Int64
            let historyRows: Int64
            let stat: [String: [Int64: Int64]]
            let references: [String: (song: Set<Int64>, global: Set<Int64>)]
            let fallback: [String: Int64]
        }
        guard let metrics = try? gate.withReader({ db -> ReaderMetrics in
            let size = try (db.scalar("PRAGMA page_count") - db.scalar("PRAGMA freelist_count")) * db.scalar("PRAGMA page_size")
            let rows = try db.query("SELECT domain, shard_key, rows FROM shard")
            let items: [(String, String, Int64)] = rows.compactMap { row in
                guard let domain = row[0] as? String, let shardKey = row[1] as? String, let count = row[2] as? Int64 else { return nil }
                return (domain, shardKey, count)
            }
            let rivalsDocBytes = try db.scalar("SELECT COALESCE(SUM(LENGTH(body)), 0) FROM subject_doc WHERE artifact_key IN ('p.rivals_all','p.rivals_lb')")
            let scoreDocBytes = try db.scalar("SELECT COALESCE(SUM(LENGTH(body)), 0) FROM subject_doc WHERE artifact_key NOT IN ('p.rivals_all','p.rivals_lb')")
            var rivalsMetaCounts: [String: Int] = [:]
            for row in try db.query("SELECT substr(key, 20), value FROM meta WHERE key LIKE 'local:rivals_count:%'") {
                if let key = row[0] as? String, let value = row[1] as? String, let count = Int(value) {
                    rivalsMetaCounts[key] = count
                }
            }
            var rivalsShaPairs: [String: [String]] = [:]
            for row in try db.query("SELECT subject_key, artifact_key, sha256 FROM subject_doc WHERE artifact_key IN ('p.rivals_all','p.rivals_lb') ORDER BY subject_key, artifact_key") {
                if let subjectKey = row[0] as? String, let artifact = row[1] as? String, let sha = row[2] as? String {
                    rivalsShaPairs[subjectKey, default: []].append("\(artifact):\(sha)")
                }
            }
            let rivalsShas = rivalsShaPairs.mapValues { $0.joined(separator: "|") }
            var tables: [String: Int64] = [:]
            if supportsDbstat {
                if let rows = try? db.query("SELECT COALESCE(m.tbl_name, d.name) AS tbl, SUM(d.pgsize) FROM dbstat d LEFT JOIN sqlite_master m ON m.name = d.name WHERE d.aggregate = TRUE GROUP BY tbl") {
                    for row in rows { if let key = row[0] as? String, let value = row[1] as? Int64 { tables[key] = value } }
                }
            }
            var active = Set<SyncDomainID>()
            for row in try db.query("SELECT domain FROM domain_state") {
                switch row.first as? String {
                case "offline-boards", "offline-bandboards": active.insert(.topSongLeaderboards)
                case "offline-rankings": active.insert(.topGlobalLeaderboards)
                default: break
                }
            }
            if rivalsDocBytes > 0 { active.insert(.selectedProfileRivals) }
            if scoreDocBytes > 0 { active.insert(.selectedProfileScores) }
            let scoreRows = try db.scalar("SELECT COUNT(*) FROM subject_score")
            let historyRows = try db.scalar("SELECT COUNT(*) FROM subject_rank_history")
            if scoreRows + historyRows > 0 { active.insert(.selectedProfileScores) }
            for (domain, key, _) in items where domain.hasPrefix("p:") || domain.hasPrefix("b:") {
                if key == "p.rivals_all" || key == "p.rivals_lb" { active.insert(.selectedProfileRivals) }
                else { active.insert(.selectedProfileScores) }
            }
            var stat: [String: [Int64: Int64]] = [:]
            for table in ["player_stat", "band_stat"] {
                // `offline-profiles` (domain = 1) stores fixed columns with `payload = NULL`, so weight rows by
                // fixed overhead plus payload length rather than payload length alone.
                for row in try db.query("SELECT domain,COUNT(*) * 64 + SUM(LENGTH(COALESCE(payload,''))) FROM \(table) GROUP BY domain") {
                    if let domain = row[0] as? Int64, let value = row[1] as? Int64 { stat[table, default: [:]][domain] = value }
                }
            }
            func set(_ sql: String) throws -> Set<Int64> {
                Set(try db.query(sql).compactMap { $0.first as? Int64 })
            }
            let references = [
                "band": (song: try set("SELECT DISTINCT band FROM band_row"), global: try set("SELECT DISTINCT band FROM band_stat WHERE domain = 0")),
                "account": (song: try set("SELECT DISTINCT account FROM solo_row UNION SELECT DISTINCT bm.account FROM band_member bm WHERE bm.band IN (SELECT DISTINCT band FROM band_row)"),
                            global: try set("SELECT DISTINCT account FROM player_stat WHERE domain = 0 UNION SELECT DISTINCT bm.account FROM band_member bm WHERE bm.band IN (SELECT DISTINCT band FROM band_stat WHERE domain = 0)"))
            ]
            var fallback: [String: Int64] = [:]
            for table in ["board","solo_row","band_row","band_row_member","scope","player_stat","band_stat","subject","subject_score","subject_rank_history","subject_doc","account","band","band_member","meta","domain_state","shard"] {
                fallback[table] = try db.scalar("SELECT COUNT(*) FROM \(table)")
            }
            fallback["sqlite_master"] = try db.scalar("SELECT COUNT(*) FROM sqlite_master")
            fallback["subject_doc"] = rivalsDocBytes + scoreDocBytes
            for (table, values) in stat { fallback[table] = values.values.reduce(0, +) }
            return ReaderMetrics(
                size: size,
                items: items,
                rivalsDocBytes: rivalsDocBytes,
                scoreDocBytes: scoreDocBytes,
                rivalsMetaCounts: rivalsMetaCounts,
                rivalsShas: rivalsShas, tables: tables, active: active, scoreRows: scoreRows, historyRows: historyRows,
                stat: stat, references: references, fallback: fallback
            )
        }) else { return fallbackStorageMetrics() }

        let size = metrics.size
        var counts: [SyncDomainID: Int] = [:]
        for (domain, shardKey, rows) in metrics.items {
            switch domain {
            case "offline-boards", "offline-bandboards":
                counts[.topSongLeaderboards, default: 0] += Int(rows)
            case "offline-rankings":
                counts[.topGlobalLeaderboards, default: 0] += Int(rows)
            case let d where d.hasPrefix("p:") || d.hasPrefix("b:"):
                if !shardKey.hasPrefix("p.rivals_"), shardKey == "p.scores" {
                    counts[.selectedProfileScores, default: 0] += Int(rows)
                }
            default: break
            }
        }
        let active = metrics.active
        var bytes: [SyncDomainID: Int64] = [:]
        func add(_ domain: SyncDomainID, _ amount: Int64) { if amount > 0 { bytes[domain, default: 0] += amount } }
        func split(_ amount: Int64, _ weights: [SyncDomainID: Int64]) {
            let total = weights.values.reduce(0, +)
            guard total > 0 else { return }
            var remainder = amount
            let sorted = weights.keys.sorted { $0.rawValue < $1.rawValue }
            for (index, domain) in sorted.enumerated() {
                let part = index == sorted.count - 1 ? remainder : amount * (weights[domain] ?? 0) / total
                add(domain, part); remainder -= part
            }
        }
        func splitSharedGlobal(_ amount: Int64, refKey: String) {
            guard amount > 0 else { return }
            let refs = metrics.references[refKey]
            let song = active.contains(.topSongLeaderboards) ? (refs?.song ?? []) : []
            let global = active.contains(.topGlobalLeaderboards) ? (refs?.global ?? []) : []
            let overlap = song.intersection(global).count
            let songWeight = active.contains(.topSongLeaderboards) ? Int64(song.subtracting(global).count) * 2 + Int64(overlap) : 0
            let globalWeight = active.contains(.topGlobalLeaderboards) ? Int64(global.subtracting(song).count) * 2 + Int64(overlap) : 0
            if songWeight + globalWeight > 0 {
                split(amount, [.topSongLeaderboards: songWeight, .topGlobalLeaderboards: globalWeight])
            } else {
                let globalDomains = active.intersection([.topSongLeaderboards, .topGlobalLeaderboards])
                let targets = globalDomains.isEmpty ? active : globalDomains
                split(amount, Dictionary(uniqueKeysWithValues: targets.map { ($0, 1) }))
            }
        }
        let tableBytes = metrics.tables.isEmpty ? metrics.fallback : metrics.tables
        var bookkeepingBytes: Int64 = 0
        for (table, value) in tableBytes {
            switch table {
            case "board", "solo_row", "band_row", "band_row_member": add(.topSongLeaderboards, value)
            case "scope":
                if active.contains(.topGlobalLeaderboards) { add(.topGlobalLeaderboards, value) }
                else if active.contains(.topSongLeaderboards) { add(.topSongLeaderboards, value) }
                else { split(value, Dictionary(uniqueKeysWithValues: active.map { ($0, 1) })) }
            case "player_stat", "band_stat":
                let splitStat = metrics.stat[table] ?? [:]
                let rankingsWeight = active.contains(.topGlobalLeaderboards) ? (splitStat[0] ?? 0) : 0
                let profilesWeight = splitStat[1] ?? 0
                let refKey = table == "band_stat" ? "band" : "account"
                if rankingsWeight + profilesWeight > 0 {
                    let rankingsBytes = value * rankingsWeight / (rankingsWeight + profilesWeight)
                    let profilesBytes = value - rankingsBytes
                    add(.topGlobalLeaderboards, rankingsBytes)
                    splitSharedGlobal(profilesBytes, refKey: refKey)
                } else {
                    splitSharedGlobal(value, refKey: refKey)
                }
            case "subject_doc":
                split(value, [.selectedProfileRivals: metrics.rivalsDocBytes, .selectedProfileScores: metrics.scoreDocBytes])
            case "subject_score", "subject_rank_history": add(.selectedProfileScores, value)
            case "subject": add(metrics.scoreRows + metrics.historyRows + metrics.scoreDocBytes > 0 ? .selectedProfileScores : .selectedProfileRivals, value)
            case "band", "band_member", "account":
                splitSharedGlobal(value, refKey: table == "band_member" ? "band" : table)
            case "meta", "domain_state", "shard", "sqlite_master", "sqlite_schema":
                bookkeepingBytes += value
            default: break
            }
        }
        if bookkeepingBytes > 0, !active.isEmpty {
            let weights = Dictionary(uniqueKeysWithValues: active.map { ($0, bytes[$0] ?? 0) })
            if weights.values.reduce(0, +) > 0 {
                split(bookkeepingBytes, weights)
            } else {
                split(bookkeepingBytes, Dictionary(uniqueKeysWithValues: active.map { ($0, 1) }))
            }
        }
        if metrics.tables.isEmpty {
            let total = bytes.values.reduce(0, +)
            if total > 0 { for key in bytes.keys { bytes[key] = (bytes[key] ?? 0) * size / total } }
        }
        if active.contains(.selectedProfileRivals) {
            var uniqueRivals = 0
            for (subjectKey, shaSignature) in metrics.rivalsShas {
                if let stored = metrics.rivalsMetaCounts[subjectKey] {
                    uniqueRivals += stored
                    cachedRivalsCounts[subjectKey] = (shas: shaSignature, count: stored)
                } else if let cached = cachedRivalsCounts[subjectKey], cached.shas == shaSignature {
                    uniqueRivals += cached.count
                } else {
                    let computed = (try? gate.withReader { db -> Int in
                        let allBlob = try Self.subjectDocBlob(subjectKey, artifact: "p.rivals_all", db: db)
                        let lbBlob = try Self.subjectDocBlob(subjectKey, artifact: "p.rivals_lb", db: db)
                        return Self.uniqueRivalCount(rivalsAll: allBlob, rivalsLb: lbBlob)
                    }) ?? 0
                    cachedRivalsCounts[subjectKey] = (shas: shaSignature, count: computed)
                    uniqueRivals += computed
                }
            }
            counts[.selectedProfileRivals] = uniqueRivals
        }
        for domain in active { result[domain] = (bytes[domain] ?? 0, counts[domain] ?? 0) }
        let allocated = result.values.reduce(Int64(0)) { $0 + $1.bytes }
        if allocated < size, let largest = result.keys.sorted(by: { (result[$0]?.bytes ?? 0) > (result[$1]?.bytes ?? 0) }).first {
            result[largest] = ((result[largest]?.bytes ?? 0) + size - allocated, result[largest]?.itemCount ?? 0)
        }
        if let cacheKey, storageMetricsCacheKey() == cacheKey {
            cachedStorageMetrics = (cacheKey, result)
        } else {
            cachedStorageMetrics = nil
        }
        return result
    }

    private nonisolated static func subjectDocBlob(_ subjectKey: String, artifact: String, db: OfflineSQLiteConnection) throws -> Data? {
        try db.query("SELECT body FROM subject_doc WHERE subject_key = ? AND artifact_key = ?", [subjectKey, artifact]).first?.first as? Data
    }

    /// Counts distinct rival account IDs across a subject's committed `p.rivals_all` and `p.rivals_lb` payloads.
    static func uniqueRivalCount(rivalsAll: Data?, rivalsLb: Data?) -> Int {
        var accounts = Set<String>()
        func collectEntries(_ array: Any?) {
            guard let entries = array as? [[String: Any]] else { return }
            for entry in entries {
                if let id = entry["accountId"] as? String, !id.isEmpty {
                    accounts.insert(id)
                }
            }
        }
        if let rivalsAll,
           let root = (try? JSONSerialization.jsonObject(with: rivalsAll)) as? [String: Any],
           let combos = root["combos"] as? [[String: Any]] {
            for combo in combos {
                collectEntries(combo["above"])
                collectEntries(combo["below"])
            }
        }
        if let rivalsLb,
           let root = (try? JSONSerialization.jsonObject(with: rivalsLb)) as? [String: Any],
           let instruments = root["instruments"] as? [String: Any] {
            for modeMap in instruments.values {
                guard let modes = modeMap as? [String: Any] else { continue }
                for bucket in modes.values {
                    guard let dict = bucket as? [String: Any] else { continue }
                    collectEntries(dict["above"])
                    collectEntries(dict["below"])
                }
            }
        }
        return accounts.count
    }

    /// Current immutable SHA inventory for expand and delta deduplication.
    public func shardSHA(domain: String, key: String) -> String? {
        try? gate.withReader {
            guard try $0.scalar("PRAGMA user_version") == 1 else { return nil }
            return try $0.text("SELECT sha256 FROM shard WHERE domain = ? AND shard_key = ?", [domain, key])
        }
    }
    /// Committed per-subject family set, including absent optional artifacts.
    public func committedFamilies(_ key: String) -> Set<SubjectFamily> {
        (try? gate.withReader {
            guard try $0.scalar("PRAGMA user_version") == 1 else { return [] }
            return try Self.committedFamilies(key, db: $0)
        }) ?? []
    }
    /// Encoded cursor for committed global domains, surfacing read and corruption failures rather than fabricating an empty cursor.
    public func globalCursor(wantedSoloInstruments: Set<Instrument>) async throws -> String {
        if corruptOnOpen {
            _ = await recoverFromCorruption()
            throw OfflineSQLiteStoreError.corrupt
        }
        do {
            if let root = rootDirectory {
                try OfflineSQLiteConnection.validateSQLiteHeader(at: try activeDiskDatabaseURL(root: root))
            }
            let (rows, syncedInstruments) = try gate.withReader { db -> ([String], Set<Instrument>) in
                guard try db.scalar("PRAGMA user_version") == 1 else { return ([], []) }
                let rows = try db.query("SELECT domain,position FROM domain_state").compactMap { row -> String? in
                    guard let key = row[0] as? String, let value = row[1] as? String else { return nil }
                    return key + "\n" + value
                }
                let instruments = try Self.syncedSoloBoardInstruments(db)
                return (rows, instruments)
            }
            var values: [String: String] = [:]
            for row in rows {
                let parts = row.split(separator: "\n", maxSplits: 1)
                if parts.count == 2 { values[String(parts[0])] = String(parts[1]) }
            }
            if !wantedSoloInstruments.isSubset(of: syncedInstruments) { values.removeValue(forKey: "offline-boards") }
            return OfflineSyncCursor.encode(values)
        } catch OfflineReadError.corrupt, OfflineSQLiteStoreError.corrupt {
            corruptOnOpen = true
            _ = await recoverFromCorruption()
            throw OfflineSQLiteStoreError.corrupt
        } catch OfflineReadError.unavailable {
            throw OfflineSQLiteStoreError.database
        }
    }
    /// Encoded cursor for committed selected subjects, surfacing read and corruption failures rather than fabricating an empty cursor.
    public func subjectCursor(wanted: [String: Set<SubjectFamily>]) async throws -> String {
        if corruptOnOpen {
            _ = await recoverFromCorruption()
            throw OfflineSQLiteStoreError.corrupt
        }
        do {
            if let root = rootDirectory {
                try OfflineSQLiteConnection.validateSQLiteHeader(at: try activeDiskDatabaseURL(root: root))
            }
            let (rows, familyMap) = try gate.withReader { db -> ([String], [String: Set<SubjectFamily>]) in
                guard try db.scalar("PRAGMA user_version") == 1 else { return ([], [:]) }
                let rows = try db.query("SELECT key,position FROM subject").compactMap { row -> String? in
                    guard let key = row[0] as? String, let value = row[1] as? String else { return nil }
                    return key + "\n" + value
                }
                var familyMap: [String: Set<SubjectFamily>] = [:]
                for key in wanted.keys {
                    familyMap[key] = try Self.committedFamilies(key, db: db)
                }
                return (rows, familyMap)
            }
            var values: [String: String] = [:]
            for row in rows {
                let parts = row.split(separator: "\n", maxSplits: 1)
                if parts.count == 2 {
                    let key = String(parts[0]), value = String(parts[1])
                    if let families = wanted[key], families.isSubset(of: familyMap[key] ?? []) {
                        values[key] = value
                    }
                }
            }
            return OfflineSyncCursor.encode(values)
        } catch OfflineReadError.corrupt, OfflineSQLiteStoreError.corrupt {
            corruptOnOpen = true
            _ = await recoverFromCorruption()
            throw OfflineSQLiteStoreError.corrupt
        } catch OfflineReadError.unavailable {
            throw OfflineSQLiteStoreError.database
        }
    }

    /// Current monotonic epoch bumped whenever solo boards are shrunk.
    public func currentSoloBoardPolicyEpoch() -> UInt64 {
        soloBoardPolicyEpoch
    }

    /// Commit global shards in one transaction, rebuilding only for the specified boundaries.
    ///
    /// - Parameters:
    ///   - batch: Global manifests and staged/in-memory shard payloads to apply.
    ///   - onProgress: Optional `(appliedShards, totalShards)` progress callback invoked as shards are written.
    public func applyGlobal(
        _ batch: OfflineGlobalBatch,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> OfflineCommitResult {
        try Task.checkCancellation()
        var lease = try await acquireWriter()
        defer { releaseWriter(lease) }
        try Task.checkCancellation()
        if let expected = batch.expectedSoloBoardPolicyEpoch, expected != soloBoardPolicyEpoch {
            throw CancellationError()
        }
        do {
            let db = try ensureOpenWriter()
            let dir = batch.manifests["offline-dir"]
            let rebuild = try gate.withWriter { db in
                let version = try db.scalar("PRAGMA user_version")
                let vacuum = try db.scalar("PRAGMA auto_vacuum")
                if batch.forceRebuild || version != 1 || vacuum != 2 {
                    return true
                }
                let epoch = try db.optionalInt("SELECT dir_epoch FROM domain_state WHERE domain = 'offline-dir'")
                return try (dir?.dirEpoch != nil && epoch != nil && dir?.dirEpoch != epoch)
                    || Self.rebuildRatio(batch, db: db)
            }
            if rebuild {
                if let root = rootDirectory { return try await rebuildGlobal(batch, root: root, db: db, onProgress: onProgress) }
                return try rebuildGlobalInMemory(batch, db: db, onProgress: onProgress)
            }
            let tracker = Self.ApplyProgressTracker(total: Self.incomingShardCount(batch), onProgress: onProgress)
            LaunchTimeline.mark("offline.apply.begin")
            defer { LaunchTimeline.mark("offline.apply.end") }
            try gate.withWriter { db in
                try db.transaction {
                    try db.exec("PRAGMA defer_foreign_keys = ON")
                    try Self.applyGlobalRows(batch, db: db, progress: tracker)
                    try Self.pruneDanglingOmittedProfiles(batch, db: db)
                    try Self.integrity(batch, db: db)
                    guard try db.query("PRAGMA foreign_key_check").isEmpty else {
                        throw OfflineSQLiteStoreError.integrity("offline-global", "foreign_key_check")
                    }
                }
            }
            try finishCommit()
            return OfflineCommitResult(generation: generation, domains: Set(batch.manifests.keys))
        } catch OfflineSQLiteStoreError.corrupt {
            releaseWriter(lease); lease = (-1, nil)
            _ = await recoverFromCorruption()
            throw OfflineSQLiteStoreError.corrupt
        }
    }

    /// Immediately purge unselected subject data and status markers without waiting for network.
    public func purgeUnselectedSubjects(
        keeping selected: Set<String>,
        commitGuard: (@Sendable (() throws -> Void) throws -> Void)? = nil
    ) async throws -> Bool {
        try Task.checkCancellation()
        try commitGuard?({})
        var lease = try await acquireWriter()
        defer { releaseWriter(lease) }
        try Task.checkCancellation()
        try commitGuard?({})
        do {
            try await ensureV1SchemaIfNeeded()
            try Task.checkCancellation()
            try commitGuard?({})
            let removedAny = try gate.withWriter { db -> Bool in
                try Task.checkCancellation()
                try commitGuard?({})
                let keys = try Self.trackedSubjectKeys(db).filter { !selected.contains($0) }
                guard !keys.isEmpty else { return false }
                try db.transaction({
                    for key in keys {
                        try Self.purgeSubject(key, db: db, marker: nil)
                    }
                }, beforeCommit: commitGuard)
                return true
            }
            if removedAny {
                try finishCommit()
                cachedRivalsCounts.removeAll()
            }
            return removedAny
        } catch OfflineSQLiteStoreError.corrupt {
            releaseWriter(lease); lease = (-1, nil)
            _ = await recoverFromCorruption()
            throw OfflineSQLiteStoreError.corrupt
        }
    }

    /// Apply only subscribed subject artifacts and preserve unselected data until an explicit purge.
    public func applySubjects(_ batch: OfflineSubjectBatch) async throws -> OfflineCommitResult {
        try Task.checkCancellation()
        try batch.commitGuard?({})
        var lease = try await acquireWriter()
        defer { releaseWriter(lease) }
        try Task.checkCancellation()
        try batch.commitGuard?({})
        do {
            try await ensureV1SchemaIfNeeded()
            try Task.checkCancellation()
            try batch.commitGuard?({})
            try gate.withWriter { db in
                try db.transaction({
                    for key in try Self.trackedSubjectKeys(db) where !batch.selected.contains(key) {
                        try Self.purgeSubject(key, db: db, marker: nil)
                    }
                    for (key, manifest) in batch.manifests {
                        guard batch.selected.contains(key), let families = batch.wantedFamilies[key], !families.isEmpty else { continue }
                        switch manifest.status {
                        case .unavailable: continue
                        case .building:
                            if try db.scalar("SELECT COUNT(*) FROM subject WHERE key = ?", [key]) == 0 {
                                try Self.meta(key: "subject_status:\(key)", value: "building", db: db)
                                let ordered = SubjectFamily.allCases.filter { families.contains($0) }.map(\.rawValue).joined(separator: ",")
                                try Self.meta(key: "local:subject_families:\(key)", value: ordered, db: db)
                            }
                        case .not_registered:
                            try Self.purgeSubject(key, db: db, marker: "not_registered")
                            let ordered = SubjectFamily.allCases.filter { families.contains($0) }.map(\.rawValue).joined(separator: ",")
                            try Self.meta(key: "local:subject_families:\(key)", value: ordered, db: db)
                        case .ready:
                            guard manifest.dirEpoch == nil, let position = manifest.position, let pub = manifest.publicationId else { throw OfflineSQLiteStoreError.integrity(key, "") }
                            let kind = key.hasPrefix("p:") ? 0 : 1
                            _ = try db.query("INSERT INTO subject(key,kind,position,publication_id,updated_at) VALUES(?,?,?,?,?) ON CONFLICT(key) DO UPDATE SET position=excluded.position,publication_id=excluded.publication_id,updated_at=excluded.updated_at", [key, kind, position, pub, Int64(Date().timeIntervalSince1970)])
                            let subscribed = Set(manifest.shards.filter { Self.subscribed($0.shardKey, families: families) }.map(\.shardKey))
                            var touchedRivals = false
                            if manifest.reset {
                                for row in try db.query("SELECT shard_key FROM shard WHERE domain = ?", [key]) {
                                    if let artifact = row.first as? String, Self.subscribed(artifact, families: families), !subscribed.contains(artifact) {
                                        if artifact.hasPrefix("p.rivals_") { touchedRivals = true }
                                        try Self.removeSubjectArtifact(key, artifact: artifact, db: db)
                                    }
                                }
                            }
                            for artifact in manifest.removed where Self.subscribed(artifact, families: families) {
                                if artifact.hasPrefix("p.rivals_") { touchedRivals = true }
                                try Self.removeSubjectArtifact(key, artifact: artifact, db: db)
                            }
                            for ref in manifest.shards where Self.subscribed(ref.shardKey, families: families) {
                                if let shard = batch.shards[key]?[ref.shardKey] {
                                    if ref.shardKey.hasPrefix("p.rivals_") { touchedRivals = true }
                                    try Self.applySubjectShard(key, ref: ref, shard: shard, db: db)
                                }
                                try Self.verifySubject(ref, key: key, db: db)
                                try Self.upsertShard(domain: key, ref: ref, db: db)
                            }
                            if touchedRivals {
                                try Self.refreshRivalsCountMeta(key, db: db)
                            }
                            try Self.meta(key: "subject_status:\(key)", value: "ready", db: db)
                            let ordered = SubjectFamily.allCases.filter { families.contains($0) }.map(\.rawValue).joined(separator: ",")
                            try Self.meta(key: "local:subject_families:\(key)", value: ordered, db: db)
                        }
                    }
                }, beforeCommit: batch.commitGuard)
            }
            try finishCommit()
            cachedRivalsCounts.removeAll()
            return OfflineCommitResult(generation: generation, domains: Set(batch.manifests.keys))
        } catch OfflineSQLiteStoreError.corrupt {
            releaseWriter(lease); lease = (-1, nil)
            _ = await recoverFromCorruption()
            throw OfflineSQLiteStoreError.corrupt
        }
    }

    /// Narrow selected-instrument boards without changing their global position.
    public func shrinkSoloBoards(keeping: Set<Instrument>) async throws {
        try Task.checkCancellation()
        var lease = try await acquireWriter()
        defer { releaseWriter(lease) }
        try Task.checkCancellation()
        soloBoardPolicyEpoch &+= 1
        do {
            try await ensureV1SchemaIfNeeded()
            try Task.checkCancellation()
            try gate.withWriter { db in
                try db.transaction {
                    let codes = Set(keeping.map(\.offlineCode))
                    var presentCharts: Set<Int> = []
                    for row in try db.query("SELECT DISTINCT chart FROM board WHERE kind = 0") {
                        if let chart = row.first as? Int64 { presentCharts.insert(Int(chart)) }
                    }
                    for row in try db.query("SELECT shard_key FROM shard WHERE domain = 'offline-boards' AND shard_key LIKE 'inst:%'") {
                        if let key = row.first as? String {
                            let parts = key.split(separator: ":")
                            if parts.count >= 2, let chart = Int(parts[1]) { presentCharts.insert(chart) }
                        }
                    }
                    for chart in presentCharts where !codes.contains(chart) {
                        _ = try db.query("DELETE FROM board WHERE kind = 0 AND chart = ?", [chart])
                        _ = try db.query("DELETE FROM shard WHERE domain = 'offline-boards' AND shard_key LIKE ?", ["inst:\(chart):b%"])
                    }
                }
                for _ in 0..<32 {
                    try db.exec("PRAGMA incremental_vacuum(64)")
                    if try db.scalar("PRAGMA freelist_count") == 0 { break }
                }
            }
            invalidateStorageMetrics()
        } catch OfflineSQLiteStoreError.corrupt {
            releaseWriter(lease); lease = (-1, nil)
            if await recoverFromCorruption() { return }
            throw OfflineSQLiteStoreError.corrupt
        }
    }

    /// Persist a live player-notifications JSON payload for offline fallback when the service
    /// has not yet delivered a `p.notifications` subject artifact.
    public func saveCachedPlayerNotifications(accountId: String, data: Data, publicationId: Int?) async {
        guard !accountId.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
        guard var lease = try? await acquireWriter() else { return }
        defer { releaseWriter(lease) }
        do {
            try await ensureV1SchemaIfNeeded()
            try gate.withWriter { db in
                try db.transaction {
                    try Self.meta(key: "local:notifications_body:\(accountId)", value: text, db: db)
                    if let publicationId {
                        try Self.meta(key: "local:notifications_pub:\(accountId)", value: String(publicationId), db: db)
                    } else {
                        _ = try db.query("DELETE FROM meta WHERE key = ?", ["local:notifications_pub:\(accountId)"])
                    }
                }
            }
            try finishCommit()
        } catch OfflineSQLiteStoreError.corrupt {
            releaseWriter(lease); lease = (-1, nil)
            _ = await recoverFromCorruption()
        } catch {}
    }

    /// Saves the selected player's last live scores, so the next cold launch has them when the service delivers no
    /// `p.scores` pack (an unregistered player) or a pack from another publication. Keeps one player.
    ///
    /// - Parameters:
    ///   - accountId: The selected player.
    ///   - data: The validated public profile response.
    ///   - publicationId: The publication those scores were read from.
    public func saveCachedPlayerScores(accountId: String, data: Data, publicationId: Int) async {
        guard !accountId.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
        guard var lease = try? await acquireWriter() else { return }
        defer { releaseWriter(lease) }
        do {
            try await ensureV1SchemaIfNeeded()
            let saved = try gate.withWriter { db -> Bool in
                let publication = String(publicationId)
                let isSaved = try db.text("SELECT value FROM meta WHERE key = ?", ["local:scores_pub:\(accountId)"]) == publication
                let hasPack = try db.scalar("SELECT COUNT(*) FROM subject WHERE key = ? AND publication_id = ?", ["p:\(accountId)", publicationId]) > 0
                    && db.scalar("SELECT COUNT(*) FROM shard WHERE domain = ? AND shard_key = 'p.scores'", ["p:\(accountId)"]) > 0
                guard !isSaved, !hasPack else { return false }
                try db.transaction {
                    try Self.deleteCachedScores(db)
                    try Self.meta(key: "local:scores_body:\(accountId)", value: text, db: db)
                    try Self.meta(key: "local:scores_pub:\(accountId)", value: publication, db: db)
                }
                return true
            }
            if saved { try finishCommit() }
        } catch OfflineSQLiteStoreError.corrupt {
            releaseWriter(lease); lease = (-1, nil)
            _ = await recoverFromCorruption()
        } catch {}
    }

    private static func deleteCachedScores(_ db: OfflineSQLiteConnection) throws {
        _ = try db.query("DELETE FROM meta WHERE key LIKE 'local:scores\\_%' ESCAPE '\\'")
    }

    /// Clear only one domain, preserving shared scopes and reserved metadata.
    /// Returns `true` when corrupt-store recovery replaced the entire SQLite database.
    @discardableResult
    public func clearDomain(_ domain: SyncDomainID, keepSharedGlobal: Bool = false) async throws -> Bool {
        guard domain != .offlineSuggestions else { return false }
        try Task.checkCancellation()
        var lease = try await acquireWriter()
        defer { releaseWriter(lease) }
        try Task.checkCancellation()
        do {
            try await ensureV1SchemaIfNeeded()
            try Task.checkCancellation()
            try gate.withWriter { db in
                try db.transaction {
                    switch domain {
                    case .topSongLeaderboards:
                        _ = try db.query("DELETE FROM board")
                        _ = try db.query("DELETE FROM shard WHERE domain IN ('offline-boards','offline-bandboards')")
                        _ = try db.query("DELETE FROM domain_state WHERE domain IN ('offline-boards','offline-bandboards')")
                    case .topGlobalLeaderboards:
                        _ = try db.query("DELETE FROM player_stat WHERE domain = 0")
                        _ = try db.query("DELETE FROM band_stat WHERE domain = 0")
                        _ = try db.query("DELETE FROM shard WHERE domain = 'offline-rankings'")
                        _ = try db.query("DELETE FROM domain_state WHERE domain = 'offline-rankings'")
                    case .selectedProfileScores, .selectedProfileRivals:
                        if domain == .selectedProfileScores {
                            _ = try db.query("DELETE FROM meta WHERE key LIKE 'local:notifications_%'")
                            try Self.deleteCachedScores(db)
                        }
                        let keys = try Self.trackedSubjectKeys(db)
                        for key in keys {
                            let isPlayer = key.hasPrefix("p:")
                            let accountId = String(key.dropFirst(2))
                            if domain == .selectedProfileScores {
                                if isPlayer {
                                    _ = try db.query("DELETE FROM subject_score WHERE owner_account_id = ?", [accountId])
                                    _ = try db.query("DELETE FROM meta WHERE key IN (?, ?)", ["local:notifications_body:\(accountId)", "local:notifications_pub:\(accountId)"])
                                }
                                _ = try db.query("DELETE FROM subject_rank_history WHERE subject_key = ?", [key])
                                _ = try db.query("DELETE FROM subject_doc WHERE subject_key = ? AND artifact_key NOT IN ('p.rivals_all','p.rivals_lb')", [key])
                                _ = try db.query("DELETE FROM shard WHERE domain = ? AND shard_key NOT IN ('p.rivals_all','p.rivals_lb')", [key])
                                try Self.pruneFamily(key, family: .scores, db: db)
                            } else {
                                _ = try db.query("DELETE FROM subject_doc WHERE subject_key = ? AND artifact_key IN ('p.rivals_all','p.rivals_lb')", [key])
                                _ = try db.query("DELETE FROM shard WHERE domain = ? AND shard_key IN ('p.rivals_all','p.rivals_lb')", [key])
                                _ = try db.query("DELETE FROM meta WHERE key = ?", ["local:rivals_count:\(key)"])
                                try Self.pruneFamily(key, family: .rivals, db: db)
                            }
                            let docCount = try db.scalar("SELECT COUNT(*) FROM subject_doc WHERE subject_key = ?", [key])
                            let scoreCount = isPlayer ? try db.scalar("SELECT COUNT(*) FROM subject_score WHERE owner_account_id = ?", [accountId]) : 0
                            let shardCount = try db.scalar("SELECT COUNT(*) FROM shard WHERE domain = ?", [key])
                            let remainingFamilies = try db.text("SELECT value FROM meta WHERE key = ?", ["local:subject_families:\(key)"]) ?? ""
                            if docCount + scoreCount + shardCount == 0 && remainingFamilies.isEmpty {
                                try Self.purgeSubject(key, db: db, marker: nil)
                            }
                        }
                    default: break
                    }
                    if (domain == .topSongLeaderboards || domain == .topGlobalLeaderboards), !keepSharedGlobal {
                        let remaining = try db.scalar("SELECT COUNT(*) FROM domain_state WHERE domain IN ('offline-boards','offline-bandboards','offline-rankings')")
                        if remaining == 0 {
                            _ = try db.query("DELETE FROM player_stat WHERE domain = 1")
                            _ = try db.query("DELETE FROM band_stat WHERE domain = 1")
                            _ = try db.query("DELETE FROM band")
                            _ = try db.query("DELETE FROM account")
                            _ = try db.query("DELETE FROM shard WHERE domain IN ('offline-meta','offline-dir','offline-profiles')")
                            _ = try db.query("DELETE FROM domain_state WHERE domain IN ('offline-meta','offline-dir','offline-profiles')")
                            let owned = try Self.ledger(db)
                            for key in owned { _ = try db.query("DELETE FROM meta WHERE key = ?", [key]) }
                            _ = try db.query("DELETE FROM meta WHERE key = 'offline-meta:keys'")
                        }
                    }
                    try Self.gcScopes(db)
                }
                try db.exec("PRAGMA incremental_vacuum(256); PRAGMA wal_checkpoint(TRUNCATE)")
            }
            cachedRivalsCounts.removeAll()
            invalidateStorageMetrics()
            return false
        } catch OfflineSQLiteStoreError.corrupt {
            releaseWriter(lease); lease = (-1, nil)
            if await recoverFromCorruption() { return true }
            throw OfflineSQLiteStoreError.corrupt
        }
    }

    /// Acquire the writer lease, drain and release all handles, then atomically rename exactly the Offline root.
    public func clear() async -> Bool {
        if let root = rootDirectory {
            guard let writerLease = try? await acquireWriter() else { return false }
            defer { releaseWriter(writerLease) }
            let canonical = Self.hasCanonicalOfflineLayout(root)
            let parent = canonical ? root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() : root.deletingLastPathComponent()
            let target = canonical ? root.deletingLastPathComponent() : root
            let targetParent = target.deletingLastPathComponent()
            let trashSuffix = canonical ? UUID().uuidString : "\(root.lastPathComponent)-\(UUID().uuidString)"
            let trash = parent.appendingPathComponent("Sync.trash-Offline-\(trashSuffix)")
            let stageRoot = targetParent.appendingPathComponent(".\(target.lastPathComponent).stage-\(UUID().uuidString)", isDirectory: true)
            let stageV1 = canonical ? stageRoot.appendingPathComponent("v1", isDirectory: true) : stageRoot
            let nextGeneration = UUID()
            let stageGen = stageV1.appendingPathComponent("gen-\(nextGeneration.uuidString)", isDirectory: true)
            let stageDB = stageGen.appendingPathComponent("festival.sqlite")
            // Pre-stage and initialize the fresh replacement before draining readers or moving target.
            do {
                try fileManager.createDirectory(at: stageGen, withIntermediateDirectories: true)
                Self.protect(stageRoot, fileManager: fileManager)
                Self.protect(stageV1, fileManager: fileManager)
                Self.protect(stageGen, fileManager: fileManager)
                do {
                    let staged = try OfflineSQLiteConnection(path: stageDB.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | Self.protectionFlag)
                    try Self.configure(staged, disk: true)
                    try staged.transaction { try staged.exec(OfflineSQLiteSchema.ddl); try staged.exec("PRAGMA user_version = 1") }
                    try staged.exec("PRAGMA wal_checkpoint(TRUNCATE)")
                }
                try Self.publishPointer(root: stageV1, generation: nextGeneration, fileManager: fileManager)
                Self.protect(stageDB, fileManager: fileManager)
            } catch {
                try? fileManager.removeItem(at: stageRoot)
                return false
            }

            let priorPendingTrash = pendingRestore?.trash
            let previousGeneration = pendingRestore?.generation ?? generation
            let previousURL = root.appendingPathComponent("gen-\(previousGeneration.uuidString)").appendingPathComponent("festival.sqlite")
            let wasCorrupt = pendingRestore?.wasCorrupt ?? corruptOnOpen
            writer = nil
            await gate.drain(releaseHandles: true)
            var movedToTrash = false
            if fileManager.fileExists(atPath: target.path) {
                guard (try? fileManager.moveItem(at: target, to: trash)) != nil else {
                    try? fileManager.removeItem(at: stageRoot)
                    if !wasCorrupt, let reopened = try? reopenExisting(root: root) {
                        writer = reopened
                        gate.reopen(generation: previousGeneration, dbURL: previousURL, writer: reopened)
                    } else {
                        gate.reopen(generation: previousGeneration, dbURL: nil, writer: nil)
                    }
                    return false
                }
                movedToTrash = true
            }
            let finalDB = root.appendingPathComponent("gen-\(nextGeneration.uuidString)").appendingPathComponent("festival.sqlite")
            do {
                try fileManager.moveItem(at: stageRoot, to: target)
                let fresh = try OfflineSQLiteConnection(path: finalDB.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | Self.protectionFlag)
                try Self.configure(fresh, disk: true)
                Self.protect(finalDB, fileManager: fileManager)
                generation = nextGeneration
                corruptOnOpen = false
                pendingRestore = nil
                cachedRivalsCounts.removeAll()
                writer = fresh
                gate.reopen(generation: nextGeneration, dbURL: finalDB, writer: fresh)
                invalidateStorageMetrics()
                let trashesToRemove = ([movedToTrash ? trash : nil, priorPendingTrash]).compactMap { $0 }
                for item in trashesToRemove {
                    ArtworkDiskStore.activeTrashLock.withLock { _ = $0.insert(item.standardizedFileURL.path) }
                    Task.detached(priority: .utility) {
                        try? FileManager.default.removeItem(at: item)
                        ArtworkDiskStore.activeTrashLock.withLock { _ = $0.remove(item.standardizedFileURL.path) }
                    }
                }
                return true
            } catch {
                if fileManager.fileExists(atPath: target.path) {
                    _ = try? fileManager.moveItem(at: target, to: stageRoot)
                }
                var restored = !movedToTrash && priorPendingTrash == nil
                if movedToTrash {
                    restored = (try? fileManager.moveItem(at: trash, to: target)) != nil
                }
                try? fileManager.removeItem(at: stageRoot)
                generation = previousGeneration
                corruptOnOpen = wasCorrupt
                if restored {
                    if !wasCorrupt, let reopened = try? reopenExisting(root: root) {
                        writer = reopened
                        gate.reopen(generation: previousGeneration, dbURL: previousURL, writer: reopened, corrupt: false)
                    } else {
                        writer = nil
                        gate.reopen(generation: previousGeneration, dbURL: nil, writer: nil, corrupt: wasCorrupt)
                    }
                } else {
                    if movedToTrash {
                        ArtworkDiskStore.activeTrashLock.withLock { _ = $0.insert(trash.standardizedFileURL.path) }
                        pendingRestore = (trash: trash, target: target, generation: previousGeneration, wasCorrupt: wasCorrupt)
                    }
                    writer = nil
                    gate.reopen(generation: previousGeneration, dbURL: nil, writer: nil, corrupt: wasCorrupt)
                }
                invalidateStorageMetrics()
                return false
            }
        }
        do {
            let fresh = try OfflineSQLiteConnection(path: ":memory:", flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX)
            try Self.configure(fresh, disk: false)
            try fresh.transaction { try fresh.exec(OfflineSQLiteSchema.ddl); try fresh.exec("PRAGMA user_version = 1") }
            await gate.drain(releaseHandles: true)
            let nextGeneration = UUID()
            generation = nextGeneration
            cachedRivalsCounts.removeAll()
            writer = fresh
            gate.reopen(generation: nextGeneration, dbURL: nil, writer: fresh)
            invalidateStorageMetrics()
            return true
        } catch {
            return false
        }
    }

    private func reopenExisting(root: URL) throws -> OfflineSQLiteConnection {
        let db = writerPath(root: root)
        guard fileManager.fileExists(atPath: db.path) else { throw OfflineSQLiteStoreError.database }
        try OfflineSQLiteConnection.validateSQLiteHeader(at: db)
        let opened = try OfflineSQLiteConnection(path: db.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX | Self.protectionFlag)
        try Self.configure(opened, disk: true)
        return opened
    }

    private static func writerLockURL(for root: URL) -> URL {
        if hasCanonicalOfflineLayout(root) {
            return root.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".offline-writer.lock")
        }
        return root.deletingLastPathComponent().appendingPathComponent(".\(root.lastPathComponent).writer.lock")
    }

    private static func tryAcquireWriterSync(root: URL, fileManager: FileManager) -> (Int32, SyncRootLease?)? {
        let lockURL = writerLockURL(for: root)
        let lockDir = lockURL.deletingLastPathComponent()
        try? fileManager.createDirectory(at: lockDir, withIntermediateDirectories: true)
        if hasCanonicalOfflineLayout(root) {
            protect(lockDir, fileManager: fileManager)
        }
        let fd = Darwin.open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        if hasCanonicalOfflineLayout(root) {
            protect(lockURL, fileManager: fileManager)
        }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(fd)
            return nil
        }
        if hasCanonicalOfflineLayout(root) {
            let parent = root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            guard let lease = SyncRootLease.open(directory: parent), lease.tryShared() else {
                flock(fd, LOCK_UN); Darwin.close(fd)
                return nil
            }
            return (fd, lease)
        }
        return (fd, nil)
    }

    private func acquireWriter() async throws -> (Int32, SyncRootLease?) {
        guard let root = rootDirectory else { return (-1, nil) }
        let lockURL = Self.writerLockURL(for: root)
        let lockDir = lockURL.deletingLastPathComponent()
        try? fileManager.createDirectory(at: lockDir, withIntermediateDirectories: true)
        if Self.hasCanonicalOfflineLayout(root) {
            Self.protect(lockDir, fileManager: fileManager)
        }
        let fd = Darwin.open(lockURL.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw OfflineSQLiteStoreError.database }
        if Self.hasCanonicalOfflineLayout(root) {
            Self.protect(lockURL, fileManager: fileManager)
        }
        for attempt in 0..<100 {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { break }
            if attempt == 99 { Darwin.close(fd); throw OfflineSQLiteStoreError.busy }
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                Darwin.close(fd)
                throw error
            }
        }
        if Self.hasCanonicalOfflineLayout(root) {
            let parent = root.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            guard let lease = SyncRootLease.open(directory: parent), lease.tryShared() else { flock(fd, LOCK_UN); Darwin.close(fd); throw OfflineSQLiteStoreError.busy }
            return (fd, lease)
        }
        return (fd, nil)
    }
    private func releaseWriter(_ lease: (Int32, SyncRootLease?)) {
        if lease.0 >= 0 { flock(lease.0, LOCK_UN); Darwin.close(lease.0) }
        withExtendedLifetime(lease.1) {}
    }
    private static func configure(_ db: OfflineSQLiteConnection, disk: Bool) throws {
        try db.exec("PRAGMA auto_vacuum = INCREMENTAL; \(disk ? "PRAGMA journal_mode = WAL;" : "") PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;")
    }
    private static var protectionFlag: Int32 {
        #if os(iOS)
        SQLITE_OPEN_FILEPROTECTION_COMPLETEUNTILFIRSTUSERAUTHENTICATION
        #else
        0
        #endif
    }
    private static func protect(_ url: URL, fileManager: FileManager) {
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        var copy = url; try? copy.setResourceValues(values)
        #if os(iOS)
        try? fileManager.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }
    private static func prepare(_ url: URL, within root: URL, fileManager: FileManager) {
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        let stop = hasCanonicalOfflineLayout(root) ? root.deletingLastPathComponent().standardizedFileURL : root.standardizedFileURL
        var current = url.standardizedFileURL
        while true {
            protect(current, fileManager: fileManager)
            if current.path == stop.path || current.path == "/" { break }
            let next = current.deletingLastPathComponent().standardizedFileURL
            if next.path == current.path { break }
            current = next
        }
    }
    private static func publishPointer(root: URL, generation: UUID, fileManager: FileManager) throws {
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        prepare(staging, within: root, fileManager: fileManager)
        let temp = staging.appendingPathComponent("current.tmp-\(UUID().uuidString)")
        try Data("gen-\(generation.uuidString)\n".utf8).write(to: temp, options: .atomic)
        protect(temp, fileManager: fileManager)
        let fd = Darwin.open(temp.path, O_RDONLY); if fd >= 0 { fsync(fd); Darwin.close(fd) }
        guard Darwin.rename(temp.path, root.appendingPathComponent("current").path) == 0 else { throw OfflineSQLiteStoreError.database }
        let dir = Darwin.open(root.path, O_RDONLY | O_DIRECTORY); if dir >= 0 { fsync(dir); Darwin.close(dir) }
    }
    private func finishCommit() throws {
        commits += 1
        let commitNumber = commits
        try gate.withWriter { db in
            if try db.scalar("PRAGMA freelist_count") * db.scalar("PRAGMA page_size") > 4_194_304 {
                try db.exec("PRAGMA incremental_vacuum(64)")
            }
            if commitNumber % 8 == 0 {
                try db.exec("PRAGMA wal_checkpoint(PASSIVE)")
            }
        }
        invalidateStorageMetrics()
    }
    private static func rebuildRatio(_ batch: OfflineGlobalBatch, db: OfflineSQLiteConnection) throws -> Bool {
        guard batch.manifests.values.contains(where: { $0.status == .ready && $0.reset }) else { return false }
        var prior: [String: [String: String]] = [:]
        for row in try db.query("SELECT domain, shard_key, sha256 FROM shard") {
            if let domain = row[0] as? String, let shardKey = row[1] as? String, let sha = row[2] as? String {
                prior[domain, default: [:]][shardKey] = sha
            }
        }
        var committedDomains: Set<String> = []
        for row in try db.query("SELECT domain FROM domain_state") {
            if let domain = row[0] as? String { committedDomains.insert(domain) }
        }
        let wantedCodes = Set(batch.wantedSoloInstruments.map(\.offlineCode))
        for (domain, manifest) in batch.manifests where manifest.status == .ready && manifest.reset {
            let committed = prior[domain] ?? [:]
            let subscribed = manifest.shards.filter { ref in
                Self.isSubscribedBoardShard(domain: domain, shardKey: ref.shardKey, wantedCodes: wantedCodes)
            }
            let subscribedKeys = Set(subscribed.map(\.shardKey))
            let replacedCount = subscribed.filter { ref in
                if let existing = committed[ref.shardKey] { return existing != ref.sha256 }
                return false
            }.count
            let removedCount = committed.keys.filter { !subscribedKeys.contains($0) }.count
            if domain == "offline-boards", committedDomains.contains(domain), replacedCount == 0, removedCount == 0 {
                // Pure Selected-Instruments-Only expand (including from empty after shrink) stays in place.
                continue
            }
            let changedCount = subscribed.filter { ref in
                committed[ref.shardKey] != ref.sha256
            }.count
            if changedCount + removedCount > 0,
               Double(changedCount + removedCount) / Double(max(1, subscribed.count)) > 0.30 {
                return true
            }
        }
        return false
    }
    private static func trackedSubjectKeys(_ db: OfflineSQLiteConnection) throws -> Set<String> {
        var keys: Set<String> = []
        for row in try db.query("SELECT key FROM subject") {
            if let key = row.first as? String { keys.insert(key) }
        }
        for row in try db.query("SELECT substr(key, 16) FROM meta WHERE key LIKE 'subject_status:%'") {
            if let key = row.first as? String, !key.isEmpty { keys.insert(key) }
        }
        for row in try db.query("SELECT substr(key, 24) FROM meta WHERE key LIKE 'local:subject_families:%'") {
            if let key = row.first as? String, !key.isEmpty { keys.insert(key) }
        }
        return keys
    }
    private static func ledger(_ db: OfflineSQLiteConnection) throws -> [String] {
        guard let value = try db.text("SELECT value FROM meta WHERE key = 'offline-meta:keys'") else { return [] }
        return try JSONDecoder().decode([String].self, from: Data(value.utf8))
    }
    private static func meta(key: String, value: String, db: OfflineSQLiteConnection) throws {
        _ = try db.query("INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [key, value])
    }
    private static func upsertShard(domain: String, ref: OfflineShardRef, db: OfflineSQLiteConnection) throws {
        _ = try db.query("INSERT INTO shard(domain,shard_key,sha256,rows) VALUES(?,?,?,?) ON CONFLICT(domain,shard_key) DO UPDATE SET sha256=excluded.sha256,rows=excluded.rows", [domain, ref.shardKey, ref.sha256, ref.rows])
    }
    private static func gcScopes(_ db: OfflineSQLiteConnection) throws {
        _ = try db.query("DELETE FROM scope WHERE id NOT IN (SELECT DISTINCT scope FROM player_stat UNION SELECT DISTINCT scope FROM band_stat)")
        _ = try db.query("DELETE FROM meta WHERE key LIKE 'local:scope_total:%' AND substr(key, 19) NOT IN (SELECT s.kind || ':' || s.code || ':' || s.metric FROM scope s WHERE s.id IN (SELECT DISTINCT scope FROM player_stat WHERE domain = 0 UNION SELECT DISTINCT scope FROM band_stat WHERE domain = 0))")
    }
    private static func subscribed(_ artifact: String, families: Set<SubjectFamily>) -> Bool {
        if artifact.hasPrefix("p.rivals_") { return families.contains(.rivals) }
        return families.contains(.scores)
    }
    private static func pruneFamily(_ key: String, family: SubjectFamily, db: OfflineSQLiteConnection) throws {
        guard let value = try db.text("SELECT value FROM meta WHERE key = ?", ["local:subject_families:\(key)"]) else { return }
        let remaining = value.split(separator: ",").map(String.init).filter { $0 != family.rawValue }
        if remaining.isEmpty { _ = try db.query("DELETE FROM meta WHERE key = ?", ["local:subject_families:\(key)"]) }
        else { try meta(key: "local:subject_families:\(key)", value: remaining.joined(separator: ","), db: db) }
    }
    private static func removeSubjectArtifact(_ key: String, artifact: String, db: OfflineSQLiteConnection) throws {
        if artifact == "p.scores", key.hasPrefix("p:") { _ = try db.query("DELETE FROM subject_score WHERE owner_account_id = ?", [String(key.dropFirst(2))]) }
        _ = try db.query("DELETE FROM subject_doc WHERE subject_key = ? AND artifact_key = ?", [key, artifact])
        _ = try db.query("DELETE FROM subject_rank_history WHERE subject_key = ?", [key])
        _ = try db.query("DELETE FROM shard WHERE domain = ? AND shard_key = ?", [key, artifact])
    }
    private static func purgeSubject(_ key: String, db: OfflineSQLiteConnection, marker: String?) throws {
        if key.hasPrefix("p:") {
            let accountId = String(key.dropFirst(2))
            _ = try db.query("DELETE FROM subject_score WHERE owner_account_id = ?", [accountId])
            _ = try db.query("DELETE FROM meta WHERE key IN (?, ?)", ["local:notifications_body:\(accountId)", "local:notifications_pub:\(accountId)"])
        }
        // A marker means the subject is still selected but has no pack; its own saved scores then stay useful.
        if marker == nil, key.hasPrefix("p:") {
            let accountId = String(key.dropFirst(2))
            _ = try db.query("DELETE FROM meta WHERE key IN (?, ?)", ["local:scores_body:\(accountId)", "local:scores_pub:\(accountId)"])
        }
        _ = try db.query("DELETE FROM subject_doc WHERE subject_key = ?", [key])
        _ = try db.query("DELETE FROM subject_rank_history WHERE subject_key = ?", [key])
        _ = try db.query("DELETE FROM subject WHERE key = ?", [key])
        _ = try db.query("DELETE FROM shard WHERE domain = ?", [key])
        _ = try db.query("DELETE FROM meta WHERE key = ?", ["local:subject_families:\(key)"])
        _ = try db.query("DELETE FROM meta WHERE key = ?", ["local:rivals_count:\(key)"])
        if let marker { try meta(key: "subject_status:\(key)", value: marker, db: db) }
        else { _ = try db.query("DELETE FROM meta WHERE key = ?", ["subject_status:\(key)"]) }
    }
    private static func refreshRivalsCountMeta(_ key: String, db: OfflineSQLiteConnection) throws {
        let allBlob = try subjectDocBlob(key, artifact: "p.rivals_all", db: db)
        let lbBlob = try subjectDocBlob(key, artifact: "p.rivals_lb", db: db)
        if allBlob == nil && lbBlob == nil {
            _ = try db.query("DELETE FROM meta WHERE key = ?", ["local:rivals_count:\(key)"])
        } else {
            let count = uniqueRivalCount(rivalsAll: allBlob, rivalsLb: lbBlob)
            try meta(key: "local:rivals_count:\(key)", value: String(count), db: db)
        }
    }
    private static func verifySubject(_ ref: OfflineShardRef, key: String, db: OfflineSQLiteConnection) throws {
        let count: Int64
        if ref.shardKey == "p.scores" { count = try db.scalar("SELECT COUNT(*) FROM subject_score WHERE owner_account_id = ?", [String(key.dropFirst(2))]) }
        else { count = try db.scalar("SELECT COUNT(*) FROM subject_doc WHERE subject_key = ? AND artifact_key = ?", [key, ref.shardKey]) }
        guard count == Int64(ref.rows) else { throw OfflineSQLiteStoreError.integrity(key, ref.shardKey) }
    }
    private static func applySubjectShard(_ key: String, ref: OfflineShardRef, shard: OfflineShard, db: OfflineSQLiteConnection) throws {
        if ref.shardKey == "p.scores" {
            let c = shard.cols
            _ = try db.query("DELETE FROM subject_score WHERE owner_account_id = ?", [String(key.dropFirst(2))])
            for i in c.songId.indices {
                _ = try OfflineScoreFlags.validated(c.fl[i])
                _ = try db.query("""
                    INSERT INTO subject_score(
                        owner_account_id,song_id,instrument,api_ord,score,accuracy,fl,season,rank,total_entries,percentile,
                        end_time,last_played_at,valid_last_played_at,is_valid,valid_score,valid_accuracy,valid_is_fc,
                        valid_stars,valid_rank,valid_total_entries,min_leeway,valid_scores
                    ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """,
                    [String(key.dropFirst(2)), c.songId[i], c.instrument[i], c.apiOrd[i], c.score[i], c.accuracy[i], c.fl[i],
                     c.season[i], c.rank[i], c.totalEntries[i], c.percentile[i], c.endTime[i], c.lastPlayedAt[i],
                     c.validLastPlayedAt[i], c.isValid[i], c.validScore[i], c.validAccuracy[i], c.validIsFc[i],
                     c.validStars[i], c.validRank[i], c.validTotalEntries[i], c.minLeeway[i], c.validScores[i].map { Data($0.utf8) }])
            }
        } else if let docData = try shard.docData() {
            _ = try db.query("INSERT INTO subject_doc(subject_key,artifact_key,sha256,body) VALUES(?,?,?,?) ON CONFLICT(subject_key,artifact_key) DO UPDATE SET sha256=excluded.sha256,body=excluded.body", [key, ref.shardKey, ref.sha256, docData])
        }
    }

    private final class ApplyProgressTracker: @unchecked Sendable {
        let total: Int
        private let lock = NSLock()
        private var completed = 0
        private let onProgress: (@Sendable (Int, Int) -> Void)?

        init(total: Int, onProgress: (@Sendable (Int, Int) -> Void)?) {
            self.total = max(1, total)
            self.onProgress = onProgress
        }

        func advance() {
            lock.lock()
            completed = min(total, completed + 1)
            let current = completed
            lock.unlock()
            onProgress?(current, total)
        }
    }

    private static func incomingShardCount(_ batch: OfflineGlobalBatch) -> Int {
        let wantedCodes = Set(batch.wantedSoloInstruments.map(\.offlineCode))
        var count = 0
        for domain in ["offline-meta", "offline-dir", "offline-boards", "offline-bandboards", "offline-rankings", "offline-profiles"] {
            guard let manifest = batch.manifests[domain], manifest.status == .ready else { continue }
            if domain == "offline-meta" {
                let hasMeta = manifest.shards.first(where: { $0.shardKey == "meta" }).map {
                    batch.hasShard(domain: domain, key: $0.shardKey)
                } ?? (batch.shards[domain]?["meta"] != nil)
                if hasMeta { count += 1 }
            } else {
                for ref in manifest.shards {
                    guard batch.hasShard(domain: domain, key: ref.shardKey) else { continue }
                    if !Self.isSubscribedBoardShard(domain: domain, shardKey: ref.shardKey, wantedCodes: wantedCodes) { continue }
                    count += 1
                }
            }
        }
        return max(1, count)
    }

    private static func applyGlobalRows(
        _ batch: OfflineGlobalBatch,
        db: OfflineSQLiteConnection,
        domains: [String] = ["offline-meta", "offline-dir", "offline-boards", "offline-bandboards", "offline-rankings", "offline-profiles"],
        progress: ApplyProgressTracker? = nil
    ) throws {
        for domain in domains {
            guard let manifest = batch.manifests[domain] else { continue }
            if manifest.status != .ready { continue }
            if domain == "offline-meta" {
                let metaRef = manifest.shards.first(where: { $0.shardKey == "meta" })
                try autoreleasepool {
                    let shard: OfflineShard?
                    if let metaRef {
                        shard = try batch.loadShard(domain: domain, ref: metaRef)
                    } else {
                        shard = batch.shards[domain]?["meta"]
                    }
                    if let shard {
                        let previous = try ledger(db)
                        let incoming = Set(shard.cols.key)
                        for i in shard.cols.key.indices { try meta(key: shard.cols.key[i], value: shard.cols.value[i], db: db) }
                        for key in previous where !incoming.contains(key) { _ = try db.query("DELETE FROM meta WHERE key = ?", [key]) }
                        let encoded = try JSONEncoder().encode(incoming.sorted())
                        try meta(key: "offline-meta:keys", value: String(decoding: encoded, as: UTF8.self), db: db)
                        progress?.advance()
                    }
                }
            } else if domain == "offline-dir" {
                let incomingRefs = manifest.shards.filter { batch.hasShard(domain: domain, key: $0.shardKey) }
                for ref in incomingRefs where !ref.shardKey.hasPrefix("acct:") {
                    _ = try db.query("DELETE FROM band WHERE shard_key = ?", [ref.shardKey])
                }
                for ref in incomingRefs where ref.shardKey.hasPrefix("acct:") {
                    _ = try db.query("DELETE FROM account WHERE shard_key = ?", [ref.shardKey])
                }
                let orderedRefs = manifest.shards.filter { $0.shardKey.hasPrefix("acct:") }
                    + manifest.shards.filter { !$0.shardKey.hasPrefix("acct:") }
                for ref in orderedRefs {
                    guard batch.hasShard(domain: domain, key: ref.shardKey) else { continue }
                    try autoreleasepool {
                        guard let shard = try batch.loadShard(domain: domain, ref: ref) else { return }
                        let c = shard.cols
                        for i in c.ord.indices {
                            if ref.shardKey.hasPrefix("acct:") {
                                _ = try db.query("INSERT INTO account(ord,account_id,display_name,name_fold,shard_key) VALUES(?,?,?,?,?) ON CONFLICT(ord) DO UPDATE SET account_id=excluded.account_id,display_name=excluded.display_name,name_fold=excluded.name_fold,shard_key=excluded.shard_key", [c.ord[i], c.id[i], c.name[i], c.fold[i], ref.shardKey])
                            } else {
                                guard let uuid = UUID(uuidString: c.id[i]) else { throw OfflineSQLiteStoreError.integrity(domain, ref.shardKey) }
                                _ = try db.query("INSERT INTO band(ord,band_id,band_type,team_key,display_name,name_fold,shard_key) VALUES(?,?,?,?,?,?,?) ON CONFLICT(ord) DO UPDATE SET band_id=excluded.band_id,band_type=excluded.band_type,team_key=excluded.team_key,display_name=excluded.display_name,name_fold=excluded.name_fold,shard_key=excluded.shard_key", [c.ord[i], OfflineUUIDCodec.data(uuid), c.type[i], c.teamKey[i], c.name[i], c.fold[i], ref.shardKey])
                                _ = try db.query("DELETE FROM band_member WHERE band = ?", [c.ord[i]])
                                let start = c.memberStart[i], count = c.memberCount[i]
                                for j in start..<(start + count) {
                                    _ = try db.query("INSERT INTO band_member(band,slot,account) VALUES(?,?,?)", [c.ord[i], c.member.slot[j], c.member.account[j]])
                                }
                            }
                        }
                        try upsertShard(domain: domain, ref: ref, db: db)
                    }
                    progress?.advance()
                }
            } else {
                let kind = domain == "offline-bandboards" ? 1 : 0
                let wantedCodes = Set(batch.wantedSoloInstruments.map(\.offlineCode))
                for ref in manifest.shards {
                    guard batch.hasShard(domain: domain, key: ref.shardKey) else { continue }
                    if !Self.isSubscribedBoardShard(domain: domain, shardKey: ref.shardKey, wantedCodes: wantedCodes) { continue }
                    try autoreleasepool {
                        guard let shard = try batch.loadShard(domain: domain, ref: ref) else { return }
                        if domain == "offline-boards" || domain == "offline-bandboards" {
                            _ = try db.query("DELETE FROM board WHERE kind = ? AND shard_key = ?", [kind, ref.shardKey])
                        } else {
                            let code = domain == "offline-profiles" ? 1 : 0
                            _ = try db.query("DELETE FROM player_stat WHERE domain = ? AND shard_key = ?", [code, ref.shardKey])
                            _ = try db.query("DELETE FROM band_stat WHERE domain = ? AND shard_key = ?", [code, ref.shardKey])
                        }
                        try applyShard(domain, ref: ref, shard: shard, db: db)
                        try upsertShard(domain: domain, ref: ref, db: db)
                    }
                    progress?.advance()
                }
            }
            let orderedRemoved = domain == "offline-dir"
                ? manifest.removed.filter { !$0.hasPrefix("acct:") } + manifest.removed.filter { $0.hasPrefix("acct:") }
                : manifest.removed
            for removed in orderedRemoved {
                if domain == "offline-meta" {
                    for key in try ledger(db) { _ = try db.query("DELETE FROM meta WHERE key = ?", [key]) }
                    _ = try db.query("DELETE FROM meta WHERE key = 'offline-meta:keys'")
                } else if domain == "offline-dir" {
                    if removed.hasPrefix("acct:") {
                        _ = try db.query("DELETE FROM account WHERE shard_key = ?", [removed])
                    } else {
                        _ = try db.query("DELETE FROM band WHERE shard_key = ?", [removed])
                    }
                } else if domain == "offline-boards" || domain == "offline-bandboards" {
                    _ = try db.query("DELETE FROM board WHERE kind = ? AND shard_key = ?", [domain == "offline-bandboards" ? 1 : 0, removed])
                } else if domain == "offline-rankings" || domain == "offline-profiles" {
                    let code = domain == "offline-profiles" ? 1 : 0
                    _ = try db.query("DELETE FROM player_stat WHERE domain = ? AND shard_key = ?", [code, removed])
                    _ = try db.query("DELETE FROM band_stat WHERE domain = ? AND shard_key = ?", [code, removed])
                }
                _ = try db.query("DELETE FROM shard WHERE domain = ? AND shard_key = ?", [domain, removed])
            }
            if manifest.reset, domain != "offline-meta" {
                let wantedCodes = Set(batch.wantedSoloInstruments.map(\.offlineCode))
                let subscribed = Set(manifest.shards.filter { ref in
                    Self.isSubscribedBoardShard(domain: domain, shardKey: ref.shardKey, wantedCodes: wantedCodes)
                }.map(\.shardKey))
                let staleKeys = try db.query("SELECT shard_key FROM shard WHERE domain = ?", [domain])
                    .compactMap { $0.first as? String }
                    .filter { !subscribed.contains($0) }
                let orderedStale = domain == "offline-dir"
                    ? staleKeys.filter { !$0.hasPrefix("acct:") } + staleKeys.filter { $0.hasPrefix("acct:") }
                    : staleKeys
                for key in orderedStale {
                    if domain == "offline-dir" {
                        if key.hasPrefix("acct:") {
                            _ = try db.query("DELETE FROM account WHERE shard_key = ?", [key])
                        } else {
                            _ = try db.query("DELETE FROM band WHERE shard_key = ?", [key])
                        }
                    } else if domain == "offline-boards" || domain == "offline-bandboards" {
                        _ = try db.query("DELETE FROM board WHERE kind = ? AND shard_key = ?", [domain == "offline-bandboards" ? 1 : 0, key])
                    } else {
                        let code = domain == "offline-profiles" ? 1 : 0
                        _ = try db.query("DELETE FROM player_stat WHERE domain = ? AND shard_key = ?", [code, key])
                        _ = try db.query("DELETE FROM band_stat WHERE domain = ? AND shard_key = ?", [code, key])
                    }
                    _ = try db.query("DELETE FROM shard WHERE domain = ? AND shard_key = ?", [domain, key])
                }
            }
            if domain == "offline-meta", let ref = manifest.shards.first { try upsertShard(domain: domain, ref: ref, db: db) }
            if domain == "offline-rankings" || domain == "offline-profiles" { try gcScopes(db) }
            if let position = manifest.position, let publication = manifest.publicationId {
                _ = try db.query("INSERT INTO domain_state(domain,position,publication_id,dir_epoch,updated_at) VALUES(?,?,?,?,?) ON CONFLICT(domain) DO UPDATE SET position=excluded.position,publication_id=excluded.publication_id,dir_epoch=excluded.dir_epoch,updated_at=excluded.updated_at", [domain, position, publication, manifest.dirEpoch, Int64(Date().timeIntervalSince1970)])
            }
        }
    }

    private static func applyShard(_ domain: String, ref: OfflineShardRef, shard: OfflineShard, db: OfflineSQLiteConnection) throws {
        let c = shard.cols
        if domain == "offline-boards" || domain == "offline-bandboards" {
            let kind = domain == "offline-bandboards" ? 1 : 0
            let parts = ref.shardKey.split(separator: ":")
            guard parts.count >= 2, let chart = Int(parts[1]) else { throw OfflineSQLiteStoreError.integrity(domain, ref.shardKey) }
            for i in c.songId.indices {
                let offsetsBlob: Data? = if kind == 0, let rawOffsets = c.leewayRemovedAbove[i] {
                    Data(try OfflineLeewayCodec.offsets(rawOffsets).flatMap { withUnsafeBytes(of: Int64($0).littleEndian, Array.init) })
                } else { nil }
                let exactBlob: Data? = if kind == 0, let rawExact = c.leewayExact[i] {
                    try OfflineLeewayCodec.exact(rawExact)
                } else { nil }
                let raw = kind == 0 ? c.rawMaxScore[i] : nil
                _ = try db.query("INSERT INTO board(kind,song_id,chart,shard_key,reported_total_entries,local_entries,show_totals,raw_max_score,leeway_offsets,leeway_exact) VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(kind,song_id,chart) DO UPDATE SET shard_key=excluded.shard_key,reported_total_entries=excluded.reported_total_entries,local_entries=excluded.local_entries,show_totals=excluded.show_totals,raw_max_score=excluded.raw_max_score,leeway_offsets=excluded.leeway_offsets,leeway_exact=excluded.leeway_exact",
                    [kind, c.songId[i], chart, ref.shardKey, c.reportedTotalEntries[i], c.localEntries[i], c.showTotals[i], raw, offsetsBlob, exactBlob])
                let board = try db.scalar("SELECT id FROM board WHERE kind = ? AND song_id = ? AND chart = ?", [kind, c.songId[i], chart])
                for p in 0..<c.rowCount[i] {
                    let j = c.rowStart[i] + p
                    if kind == 0 {
                        _ = try db.query("INSERT INTO solo_row(board,pos,account,rank,api_rank,score,accuracy,fl,season,percentile_e6) VALUES(?,?,?,?,?,?,?,?,?,?)",
                            [board, p, c.row.account[j], c.row.rank[j], c.row.apiRank[j], c.row.score[j], c.row.accuracy[j], c.row.fl[j], c.row.season[j], c.row.pct[j]])
                    } else {
                        _ = try db.query("INSERT INTO band_row(board,pos,band,rank,score,accuracy,fl,season,percentile_e6) VALUES(?,?,?,?,?,?,?,?,?)",
                            [board, p, c.row.band[j], c.row.rank[j], c.row.score[j], c.row.accuracy[j], c.row.fl[j], c.row.season[j], c.row.pct[j]])
                        let start = c.row.memberStart[j], count = c.row.memberCount[j]
                        for m in start..<(start + count) {
                            _ = try db.query("INSERT INTO band_row_member(board,pos,slot,account,instrument,score,accuracy,fl,season) VALUES(?,?,?,?,?,?,?,?,?)",
                                [board, p, c.member.slot[m], c.member.account[m], c.member.instrument[m], c.member.score[m], c.member.accuracy[m], c.member.fl[m], c.member.season[m]])
                        }
                    }
                }
            }
        } else {
            for i in c.scopeKind.indices {
                let totalRanked = i < c.totalRanked.count ? c.totalRanked[i] : 0
                _ = try db.query("INSERT INTO scope(kind,code,metric,shard_key) VALUES(?,?,?,?) ON CONFLICT(kind,code,metric) DO NOTHING", [c.scopeKind[i], c.code[i], c.metric[i], ref.shardKey])
                if domain == "offline-rankings" {
                    let totalKey = "local:scope_total:\(c.scopeKind[i]):\(c.code[i]):\(c.metric[i])"
                    if totalRanked > 0 {
                        try meta(key: totalKey, value: String(totalRanked), db: db)
                    } else {
                        _ = try db.query("DELETE FROM meta WHERE key = ?", [totalKey])
                    }
                }
                let scope = try db.scalar("SELECT id FROM scope WHERE kind = ? AND code = ? AND metric = ?", [c.scopeKind[i], c.code[i], c.metric[i]])
                let statDomain = domain == "offline-profiles" ? 1 : 0
                let table = c.scopeKind[i] == 0 ? "player_stat" : "band_stat"
                let subject = c.scopeKind[i] == 0 ? "account" : "band"
                for j in c.rowStart[i]..<(c.rowStart[i] + c.rowCount[i]) {
                    _ = try db.query("INSERT INTO \(table)(domain,scope,\(subject),rank,score,pct_e6,fc_count,songs_played,payload,shard_key) VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(domain,scope,\(subject)) DO UPDATE SET rank=excluded.rank,score=excluded.score,pct_e6=excluded.pct_e6,fc_count=excluded.fc_count,songs_played=excluded.songs_played,payload=excluded.payload,shard_key=excluded.shard_key",
                        [statDomain, scope, c.stat.subject[j], c.stat.rank[j], c.stat.score[j], c.stat.pct[j], c.stat.fc[j], c.stat.played[j], c.stat.payload[j].map { Data($0.utf8) }, ref.shardKey])
                }
            }
        }
    }

    private static func integrity(_ batch: OfflineGlobalBatch, db: OfflineSQLiteConnection) throws {
        for (domain, manifest) in batch.manifests where manifest.status == .ready {
            let wantedCodes = Set(batch.wantedSoloInstruments.map(\.offlineCode))
            for ref in manifest.shards {
                if !Self.isSubscribedBoardShard(domain: domain, shardKey: ref.shardKey, wantedCodes: wantedCodes) { continue }
                guard try db.scalar("SELECT COUNT(*) FROM shard WHERE domain = ? AND shard_key = ?", [domain, ref.shardKey]) == 1 else { throw OfflineSQLiteStoreError.integrity(domain, ref.shardKey) }
                let count: Int64
                switch domain {
                case "offline-meta":
                    count = Int64(try ledger(db).count)
                case "offline-dir":
                    if ref.shardKey.hasPrefix("acct:") {
                        count = try db.scalar("SELECT COUNT(*) FROM account WHERE shard_key = ?", [ref.shardKey])
                    } else {
                        count = try db.scalar("SELECT COUNT(*) FROM band WHERE shard_key = ?", [ref.shardKey])
                    }
                case "offline-boards":
                    count = try db.scalar("SELECT COUNT(*) FROM solo_row JOIN board ON board.id=solo_row.board WHERE board.kind = 0 AND board.shard_key = ?", [ref.shardKey])
                case "offline-bandboards":
                    count = try db.scalar("SELECT COUNT(*) FROM band_row JOIN board ON board.id=band_row.board WHERE board.kind = 1 AND board.shard_key = ?", [ref.shardKey])
                case "offline-rankings":
                    count = try db.scalar("SELECT (SELECT COUNT(*) FROM player_stat WHERE domain = 0 AND shard_key = ?) + (SELECT COUNT(*) FROM band_stat WHERE domain = 0 AND shard_key = ?)", [ref.shardKey, ref.shardKey])
                case "offline-profiles":
                    count = try db.scalar("SELECT (SELECT COUNT(*) FROM player_stat WHERE domain = 1 AND shard_key = ?) + (SELECT COUNT(*) FROM band_stat WHERE domain = 1 AND shard_key = ?)", [ref.shardKey, ref.shardKey])
                default:
                    count = 0
                }
                guard count == Int64(ref.rows) else { throw OfflineSQLiteStoreError.integrity(domain, ref.shardKey) }
            }
        }
    }

    /// Drops stale omitted `offline-profiles` state when an `offline-dir` update removes a referenced account or band,
    /// resetting `offline-profiles` so the lagging-profiles retry fetches a clean snapshot instead of failing FK checks.
    private static func pruneDanglingOmittedProfiles(_ batch: OfflineGlobalBatch, db: OfflineSQLiteConnection) throws {
        guard batch.manifests["offline-profiles"]?.status != .ready else { return }
        let danglingPlayers = try db.scalar(
            "SELECT COUNT(*) FROM player_stat WHERE domain = 1 AND account NOT IN (SELECT ord FROM account)"
        )
        let danglingBands = try db.scalar(
            "SELECT COUNT(*) FROM band_stat WHERE domain = 1 AND band NOT IN (SELECT ord FROM band)"
        )
        guard danglingPlayers + danglingBands > 0 else { return }
        _ = try db.query("DELETE FROM player_stat WHERE domain = 1")
        _ = try db.query("DELETE FROM band_stat WHERE domain = 1")
        _ = try db.query("DELETE FROM shard WHERE domain = 'offline-profiles'")
        _ = try db.query("DELETE FROM domain_state WHERE domain = 'offline-profiles'")
        try gcScopes(db)
    }

    private func rebuildGlobalInMemory(
        _ batch: OfflineGlobalBatch,
        db: OfflineSQLiteConnection,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) throws -> OfflineCommitResult {
        let tracker = Self.ApplyProgressTracker(total: Self.incomingShardCount(batch), onProgress: onProgress)
        try gate.withWriter { db in
            let oldVersion = try db.scalar("PRAGMA user_version")
            let oldEpoch = oldVersion == 1 ? try db.optionalInt("SELECT dir_epoch FROM domain_state WHERE domain = 'offline-dir'") : nil
            let newEpoch = batch.manifests["offline-dir"]?.dirEpoch
            let epochChanged = oldVersion != 1 || (oldEpoch != nil && newEpoch != nil && newEpoch != oldEpoch)
            var oldShards: [String: [String: String]] = [:]
            if oldVersion == 1 {
                for row in try db.query("SELECT domain, shard_key, sha256 FROM shard") {
                    if let d = row[0] as? String, let k = row[1] as? String, let s = row[2] as? String {
                        oldShards[d, default: [:]][k] = s
                    }
                }
            }
            let wantedCodes = Set(batch.wantedSoloInstruments.map(\.offlineCode))
            try db.transaction {
                if epochChanged {
                    _ = try db.query("DELETE FROM board")
                    _ = try db.query("DELETE FROM player_stat")
                    _ = try db.query("DELETE FROM band_stat")
                    _ = try db.query("DELETE FROM band")
                    _ = try db.query("DELETE FROM account")
                    _ = try db.query("DELETE FROM shard WHERE domain IN ('offline-meta','offline-dir','offline-boards','offline-bandboards','offline-rankings','offline-profiles')")
                    _ = try db.query("DELETE FROM domain_state")
                    for key in try Self.ledger(db) { _ = try db.query("DELETE FROM meta WHERE key = ?", [key]) }
                    _ = try db.query("DELETE FROM meta WHERE key = 'offline-meta:keys'")
                } else {
                    try db.exec("PRAGMA defer_foreign_keys = ON")
                    for (domain, manifest) in batch.manifests where manifest.status == .ready && (batch.forceRebuild || manifest.reset) {
                        let prior = oldShards[domain] ?? [:]
                        var kept: Set<String> = []
                        for ref in manifest.shards {
                            if !Self.isSubscribedBoardShard(domain: domain, shardKey: ref.shardKey, wantedCodes: wantedCodes) { continue }
                            if !batch.hasShard(domain: domain, key: ref.shardKey), prior[ref.shardKey] == ref.sha256 {
                                kept.insert(ref.shardKey)
                            }
                        }
                        let dropKeys = prior.keys.filter { !kept.contains($0) }
                        switch domain {
                        case "offline-meta":
                            if kept.isEmpty {
                                for key in try Self.ledger(db) { _ = try db.query("DELETE FROM meta WHERE key = ?", [key]) }
                                _ = try db.query("DELETE FROM meta WHERE key = 'offline-meta:keys'")
                                _ = try db.query("DELETE FROM shard WHERE domain = 'offline-meta'")
                            }
                        case "offline-dir":
                            for key in dropKeys {
                                _ = try db.query("DELETE FROM band WHERE shard_key = ?", [key])
                                _ = try db.query("DELETE FROM account WHERE shard_key = ?", [key])
                                _ = try db.query("DELETE FROM shard WHERE domain = 'offline-dir' AND shard_key = ?", [key])
                            }
                        case "offline-boards":
                            for key in dropKeys {
                                _ = try db.query("DELETE FROM board WHERE kind = 0 AND shard_key = ?", [key])
                                _ = try db.query("DELETE FROM shard WHERE domain = 'offline-boards' AND shard_key = ?", [key])
                            }
                        case "offline-bandboards":
                            for key in dropKeys {
                                _ = try db.query("DELETE FROM board WHERE kind = 1 AND shard_key = ?", [key])
                                _ = try db.query("DELETE FROM shard WHERE domain = 'offline-bandboards' AND shard_key = ?", [key])
                            }
                        case "offline-rankings":
                            for key in dropKeys {
                                _ = try db.query("DELETE FROM player_stat WHERE domain = 0 AND shard_key = ?", [key])
                                _ = try db.query("DELETE FROM band_stat WHERE domain = 0 AND shard_key = ?", [key])
                                _ = try db.query("DELETE FROM shard WHERE domain = 'offline-rankings' AND shard_key = ?", [key])
                            }
                        case "offline-profiles":
                            for key in dropKeys {
                                _ = try db.query("DELETE FROM player_stat WHERE domain = 1 AND shard_key = ?", [key])
                                _ = try db.query("DELETE FROM band_stat WHERE domain = 1 AND shard_key = ?", [key])
                                _ = try db.query("DELETE FROM shard WHERE domain = 'offline-profiles' AND shard_key = ?", [key])
                            }
                        default: break
                        }
                        _ = try db.query("DELETE FROM domain_state WHERE domain = ?", [domain])
                    }
                }
                try Self.applyGlobalRows(batch, db: db, progress: tracker)
                try Self.pruneDanglingOmittedProfiles(batch, db: db)
                try Self.gcScopes(db)
                try Self.integrity(batch, db: db)
                guard try db.query("PRAGMA foreign_key_check").isEmpty else {
                    throw OfflineSQLiteStoreError.integrity("offline-global", "foreign_key_check")
                }
                try db.exec("PRAGMA user_version = 1")
            }
        }
        try finishCommit()
        generation = UUID()
        invalidateStorageMetrics()
        return OfflineCommitResult(generation: generation, domains: Set(batch.manifests.keys))
    }

    private func rebuildGlobal(
        _ batch: OfflineGlobalBatch,
        root: URL,
        db: OfflineSQLiteConnection,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> OfflineCommitResult {
        let tracker = Self.ApplyProgressTracker(total: Self.incomingShardCount(batch), onProgress: onProgress)
        let id = UUID()
        let staging = root.appendingPathComponent("staging").appendingPathComponent("gen-\(id.uuidString)")
        Self.prepare(staging, within: root, fileManager: fileManager)
        let dbURL = staging.appendingPathComponent("festival.sqlite")
        do {
            let (oldVersion, oldEpoch, oldLedger, oldShards) = try gate.withWriter { db -> (Int64, Int?, [String], [String: [String: String]]) in
                let oldVersion = try db.scalar("PRAGMA user_version")
                guard oldVersion == 1 else { return (oldVersion, nil, [], [:]) }
                let oldEpoch = try db.optionalInt("SELECT dir_epoch FROM domain_state WHERE domain = 'offline-dir'")
                let oldLedger = (try? Self.ledger(db)) ?? []
                var oldShards: [String: [String: String]] = [:]
                for row in try db.query("SELECT domain, shard_key, sha256 FROM shard") {
                    if let d = row[0] as? String, let k = row[1] as? String, let s = row[2] as? String {
                        oldShards[d, default: [:]][k] = s
                    }
                }
                return (oldVersion, oldEpoch, oldLedger, oldShards)
            }
            let newEpoch = batch.manifests["offline-dir"]?.dirEpoch
            let sameEpoch = oldVersion == 1 && oldEpoch != nil && (newEpoch == nil || newEpoch == oldEpoch)
            var keepShards: [String: [String]] = [:]
            let wantedCodes = Set(batch.wantedSoloInstruments.map(\.offlineCode))
            if sameEpoch {
                for domain in ["offline-meta", "offline-dir", "offline-boards", "offline-bandboards", "offline-rankings", "offline-profiles"] {
                    let prior = oldShards[domain] ?? [:]
                    if let manifest = batch.manifests[domain], manifest.status == .ready {
                        if manifest.reset {
                            var kept: [String] = []
                            for ref in manifest.shards {
                                if !Self.isSubscribedBoardShard(domain: domain, shardKey: ref.shardKey, wantedCodes: wantedCodes) { continue }
                                if !batch.hasShard(domain: domain, key: ref.shardKey), prior[ref.shardKey] == ref.sha256 {
                                    kept.append(ref.shardKey)
                                }
                            }
                            keepShards[domain] = kept
                        } else {
                            let removed = Set(manifest.removed)
                            let incoming = batch.incomingKeys(domain: domain)
                            var kept: [String] = []
                            for key in prior.keys where !removed.contains(key) && !incoming.contains(key) {
                                if !Self.isSubscribedBoardShard(domain: domain, shardKey: key, wantedCodes: wantedCodes) { continue }
                                kept.append(key)
                            }
                            keepShards[domain] = kept
                        }
                    } else {
                        keepShards[domain] = Array(prior.keys)
                    }
                }
            }
            func jsonArray(_ keys: [String]) throws -> String {
                String(decoding: try JSONEncoder().encode(keys), as: UTF8.self)
            }
            do {
                let fresh = try OfflineSQLiteConnection(path: dbURL.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | Self.protectionFlag)
                try Self.configure(fresh, disk: true)
                try fresh.transaction { try fresh.exec(OfflineSQLiteSchema.ddl); try fresh.exec("PRAGMA user_version = 1") }
                if oldVersion == 1 {
                    try fresh.exec("ATTACH DATABASE '\(writerPath(root: root).path.replacingOccurrences(of: "'", with: "''"))' AS old")
                }
                try fresh.transaction {
                    if oldVersion == 1 {
                        let keepMeta = sameEpoch && !(keepShards["offline-meta"] ?? []).isEmpty
                        if keepMeta {
                            _ = try fresh.query("INSERT INTO meta SELECT key,value FROM old.meta")
                        } else {
                            _ = try fresh.query("INSERT INTO meta SELECT key,value FROM old.meta WHERE key != 'offline-meta:keys' AND key NOT IN (SELECT value FROM json_each(?))", [try jsonArray(oldLedger)])
                        }
                        for table in ["subject", "subject_score", "subject_doc", "subject_rank_history"] {
                            _ = try fresh.query("INSERT INTO \(table) SELECT * FROM old.\(table)")
                        }
                        _ = try fresh.query("INSERT INTO shard SELECT * FROM old.shard WHERE domain LIKE 'p:%' OR domain LIKE 'b:%'")
                        if sameEpoch {
                            let dirKeys = try jsonArray(keepShards["offline-dir"] ?? [])
                            _ = try fresh.query("INSERT INTO account SELECT * FROM old.account WHERE shard_key IN (SELECT value FROM json_each(?))", [dirKeys])
                            _ = try fresh.query("INSERT INTO band SELECT * FROM old.band WHERE shard_key IN (SELECT value FROM json_each(?))", [dirKeys])
                            for domain in ["offline-meta", "offline-dir"] {
                                let kept = keepShards[domain] ?? []
                                if !kept.isEmpty {
                                    _ = try fresh.query("INSERT INTO shard SELECT * FROM old.shard WHERE domain = ? AND shard_key IN (SELECT value FROM json_each(?))", [domain, try jsonArray(kept)])
                                }
                            }
                        }
                    }
                    try Self.applyGlobalRows(batch, db: fresh, domains: ["offline-meta", "offline-dir"], progress: tracker)
                    if sameEpoch {
                        let dirKeys = try jsonArray(keepShards["offline-dir"] ?? [])
                        _ = try fresh.query("INSERT INTO band_member SELECT bm.* FROM old.band_member bm JOIN old.band b ON b.ord = bm.band WHERE b.shard_key IN (SELECT value FROM json_each(?))", [dirKeys])
                        _ = try fresh.query("INSERT INTO scope SELECT * FROM old.scope")
                        let soloKeys = try jsonArray(keepShards["offline-boards"] ?? [])
                        let bandKeys = try jsonArray(keepShards["offline-bandboards"] ?? [])
                        _ = try fresh.query("INSERT INTO board SELECT * FROM old.board WHERE (kind = 0 AND shard_key IN (SELECT value FROM json_each(?))) OR (kind = 1 AND shard_key IN (SELECT value FROM json_each(?)))", [soloKeys, bandKeys])
                        _ = try fresh.query("INSERT INTO solo_row SELECT * FROM old.solo_row WHERE board IN (SELECT id FROM board WHERE kind = 0)")
                        _ = try fresh.query("INSERT INTO band_row SELECT * FROM old.band_row WHERE board IN (SELECT id FROM board WHERE kind = 1)")
                        _ = try fresh.query("INSERT INTO band_row_member SELECT * FROM old.band_row_member WHERE board IN (SELECT id FROM board WHERE kind = 1)")
                        let rankKeys = try jsonArray(keepShards["offline-rankings"] ?? [])
                        var dropDanglingProfiles = false
                        if batch.manifests["offline-profiles"]?.status != .ready, !(keepShards["offline-profiles"] ?? []).isEmpty {
                            let candidateProfKeys = try jsonArray(keepShards["offline-profiles"] ?? [])
                            let danglingPlayers = try fresh.scalar(
                                "SELECT COUNT(*) FROM old.player_stat WHERE domain = 1 AND shard_key IN (SELECT value FROM json_each(?)) AND account NOT IN (SELECT ord FROM account)",
                                [candidateProfKeys]
                            )
                            let danglingBands = try fresh.scalar(
                                "SELECT COUNT(*) FROM old.band_stat WHERE domain = 1 AND shard_key IN (SELECT value FROM json_each(?)) AND band NOT IN (SELECT ord FROM band)",
                                [candidateProfKeys]
                            )
                            if danglingPlayers + danglingBands > 0 {
                                dropDanglingProfiles = true
                                keepShards["offline-profiles"] = []
                            }
                        }
                        let profKeys = try jsonArray(keepShards["offline-profiles"] ?? [])
                        _ = try fresh.query("INSERT INTO player_stat SELECT * FROM old.player_stat WHERE (domain = 0 AND shard_key IN (SELECT value FROM json_each(?))) OR (domain = 1 AND shard_key IN (SELECT value FROM json_each(?)))", [rankKeys, profKeys])
                        _ = try fresh.query("INSERT INTO band_stat SELECT * FROM old.band_stat WHERE (domain = 0 AND shard_key IN (SELECT value FROM json_each(?))) OR (domain = 1 AND shard_key IN (SELECT value FROM json_each(?)))", [rankKeys, profKeys])
                        for domain in ["offline-boards", "offline-bandboards", "offline-rankings", "offline-profiles"] {
                            let kept = keepShards[domain] ?? []
                            if !kept.isEmpty {
                                _ = try fresh.query("INSERT INTO shard SELECT * FROM old.shard WHERE domain = ? AND shard_key IN (SELECT value FROM json_each(?))", [domain, try jsonArray(kept)])
                            }
                        }
                        for domain in ["offline-meta", "offline-dir", "offline-boards", "offline-bandboards", "offline-rankings", "offline-profiles"] where batch.manifests[domain]?.status != .ready && !(domain == "offline-profiles" && dropDanglingProfiles) {
                            _ = try fresh.query("INSERT INTO domain_state SELECT * FROM old.domain_state WHERE domain = ?", [domain])
                        }
                    }
                    try Self.applyGlobalRows(batch, db: fresh, domains: ["offline-boards", "offline-bandboards", "offline-rankings", "offline-profiles"], progress: tracker)
                    try Self.gcScopes(fresh)
                    try Self.integrity(batch, db: fresh)
                    guard try fresh.text("PRAGMA quick_check") == "ok" else { throw OfflineSQLiteStoreError.corrupt }
                    guard try fresh.query("PRAGMA foreign_key_check").isEmpty else {
                        throw OfflineSQLiteStoreError.integrity("offline-global", "foreign_key_check")
                    }
                }
                if oldVersion == 1 {
                    try fresh.exec("DETACH DATABASE old")
                }
                try fresh.exec("PRAGMA wal_checkpoint(TRUNCATE)")
            }
            let final = root.appendingPathComponent("gen-\(id.uuidString)")
            guard Darwin.rename(staging.path, final.path) == 0 else { throw OfflineSQLiteStoreError.database }
            let finalDB = final.appendingPathComponent("festival.sqlite")
            Self.protect(finalDB, fileManager: fileManager)
            var opened: OfflineSQLiteConnection?
            do {
                let conn = try OfflineSQLiteConnection(path: finalDB.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX | Self.protectionFlag)
                try Self.configure(conn, disk: true)
                opened = conn
                try Self.publishPointer(root: root, generation: id, fileManager: fileManager)
            } catch {
                opened = nil
                try? fileManager.removeItem(at: final)
                throw error
            }
            guard let live = opened else { throw OfflineSQLiteStoreError.database }
            writer = nil
            await gate.drain(releaseHandles: true)
            writer = live
            generation = id
            gate.reopen(generation: id, dbURL: finalDB, writer: live)
            invalidateStorageMetrics()
            for entry in (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where entry.lastPathComponent.hasPrefix("gen-") && entry.lastPathComponent != "gen-\(id.uuidString)" { try? fileManager.removeItem(at: entry) }
            return OfflineCommitResult(generation: id, domains: Set(batch.manifests.keys))
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }
    private func writerPath(root: URL) -> URL { root.appendingPathComponent("gen-\(generation.uuidString)").appendingPathComponent("festival.sqlite") }
}
