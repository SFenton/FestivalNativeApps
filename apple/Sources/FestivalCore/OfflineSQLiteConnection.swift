import Darwin
import Foundation
import os
import SQLite3

// MARK: - SQLite primitives

/// One SQLite statement, with explicit copy lifetimes for bound strings and blobs.
final class OfflineSQLiteConnection: @unchecked Sendable {
    let handle: OpaquePointer
    private var statementCache: [String: OpaquePointer] = [:]
    init(path: String, flags: Int32) throws {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let opened = handle else {
            if let handle { sqlite3_close(handle) }
            throw OfflineSQLiteStoreError.database
        }
        self.handle = opened
    }
    deinit {
        clearStatementCache()
        sqlite3_close(handle)
    }
    func clearStatementCache() {
        for statement in statementCache.values {
            sqlite3_finalize(statement)
        }
        statementCache.removeAll()
    }
    func exec(_ sql: String) throws {
        if sql.contains("ATTACH") || sql.contains("DETACH") {
            clearStatementCache()
        }
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        if result != SQLITE_OK { throw Self.error(result) }
    }
    func scalar(_ sql: String, _ args: [Any?] = []) throws -> Int64 {
        try query(sql, args).first?.first as? Int64 ?? 0
    }
    func optionalInt(_ sql: String, _ args: [Any?] = []) throws -> Int? {
        (try query(sql, args).first?.first as? Int64).map(Int.init)
    }
    func text(_ sql: String, _ args: [Any?] = []) throws -> String? {
        try query(sql, args).first?.first as? String
    }
    static func validateSQLiteHeader(at url: URL) throws {
        var fd: Int32
        repeat {
            fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC)
        } while fd < 0 && errno == EINTR
        guard fd >= 0 else {
            if errno == ENOENT { return }
            throw OfflineSQLiteStoreError.database
        }
        defer { Darwin.close(fd) }
        var st = Darwin.stat()
        guard Darwin.fstat(fd, &st) == 0 else {
            throw OfflineSQLiteStoreError.database
        }
        if st.st_size < 16 { throw OfflineSQLiteStoreError.corrupt }
        var buffer = [UInt8](repeating: 0, count: 16)
        var total = 0
        while total < 16 {
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base.advanced(by: total), 16 - total)
            }
            if n < 0 {
                if errno == EINTR { continue }
                throw OfflineSQLiteStoreError.database
            }
            if n == 0 {
                throw OfflineSQLiteStoreError.corrupt
            }
            total += n
        }
        guard Data(buffer) == Data("SQLite format 3\0".utf8) else {
            throw OfflineSQLiteStoreError.corrupt
        }
    }
    func query(_ sql: String, _ args: [Any?] = []) throws -> [[Any?]] {
        let statement: OpaquePointer
        let cached: Bool
        if let existing = statementCache[sql] {
            statement = existing
            cached = true
        } else {
            var prepared: OpaquePointer?
            let result = sqlite3_prepare_v2(handle, sql, -1, &prepared, nil)
            guard result == SQLITE_OK, let opened = prepared else { throw Self.error(result) }
            statement = opened
            let cacheable = statementCache.count < 128
                && !sql.hasPrefix("PRAGMA")
                && !sql.contains("old.")
                && !sql.contains(" IN (?")
            if cacheable {
                statementCache[sql] = statement
                cached = true
            } else {
                cached = false
            }
        }
        defer {
            if cached {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
            } else {
                sqlite3_finalize(statement)
            }
        }
        for (index, value) in args.enumerated() {
            let position = Int32(index + 1)
            let status: Int32
            switch value {
            case nil: status = sqlite3_bind_null(statement, position)
            case let v as String:
                status = v.withCString { sqlite3_bind_text(statement, position, $0, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            case let v as Data:
                status = v.withUnsafeBytes { sqlite3_bind_blob(statement, position, $0.baseAddress, Int32(v.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
            case let v as Int: status = sqlite3_bind_int64(statement, position, Int64(v))
            case let v as Int64: status = sqlite3_bind_int64(statement, position, v)
            case let v as Double: status = sqlite3_bind_double(statement, position, v)
            default: throw OfflineSQLiteStoreError.database
            }
            if status != SQLITE_OK { throw Self.error(status) }
        }
        var rows: [[Any?]] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return rows }
            guard step == SQLITE_ROW else { throw Self.error(step) }
            var row: [Any?] = []
            for index in 0..<sqlite3_column_count(statement) {
                switch sqlite3_column_type(statement, index) {
                case SQLITE_INTEGER: row.append(sqlite3_column_int64(statement, index))
                case SQLITE_FLOAT: row.append(sqlite3_column_double(statement, index))
                case SQLITE_TEXT: row.append(String(cString: sqlite3_column_text(statement, index)))
                case SQLITE_BLOB:
                    if let base = sqlite3_column_blob(statement, index) { row.append(Data(bytes: base, count: Int(sqlite3_column_bytes(statement, index)))) }
                    else { row.append(Data()) }
                default: row.append(nil)
                }
            }
            rows.append(row)
        }
    }
    static func error(_ code: Int32) -> OfflineSQLiteStoreError {
        if code == SQLITE_BUSY || code == SQLITE_LOCKED { return .busy }
        if code == SQLITE_CONSTRAINT { return .integrity("constraint", "") }
        if code == SQLITE_CORRUPT || code == SQLITE_NOTADB { return .corrupt }
        return .database
    }
    func transaction(
        _ action: () throws -> Void,
        beforeCommit: ((() throws -> Void) throws -> Void)? = nil
    ) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            try action()
            if let beforeCommit {
                try beforeCommit { try exec("COMMIT") }
            } else {
                try exec("COMMIT")
            }
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }
    func read<T>(_ action: () throws -> T) throws -> T {
        try exec("BEGIN DEFERRED")
        do { let value = try action(); try exec("COMMIT"); return value }
        catch { try? exec("ROLLBACK"); throw error }
    }
}

/// Shared memory handle and disk reader pool serialization.
final class OfflineSQLiteGate: @unchecked Sendable {
    struct State {
        var generation = UUID()
        var active = 0
        var draining = false
        var corrupt = false
        var releaseHandlesOnDrain = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }
    let lock: OSAllocatedUnfairLock<State>
    let rootDirectory: URL?
    var memory: OfflineSQLiteConnection?
    var writer: OfflineSQLiteConnection?
    var readers: [OfflineSQLiteConnection] = []
    var dbURL: URL?
    private let slots = DispatchSemaphore(value: 3)
    init(memory: OfflineSQLiteConnection?, writer: OfflineSQLiteConnection?, dbURL: URL?, rootDirectory: URL? = nil, generation: UUID = UUID(), corrupt: Bool = false) {
        self.lock = OSAllocatedUnfairLock(initialState: State(generation: generation, corrupt: corrupt))
        self.rootDirectory = rootDirectory
        self.memory = memory; self.writer = writer; self.dbURL = dbURL
    }
    func withReader<T: Sendable>(_ action: @Sendable (OfflineSQLiteConnection) throws -> T) throws -> T {
        if memory == nil {
            let blocked = lock.withLock { $0.draining || $0.corrupt }
            guard !blocked else { throw OfflineReadError.unavailable }
            slots.wait()
        }
        defer { if memory == nil { slots.signal() } }
        let (connection, openGeneration): (OfflineSQLiteConnection, UUID) = try lock.withLock { state in
            guard !state.draining, !state.corrupt else { throw OfflineReadError.unavailable }
            if let memory { state.active += 1; return (memory, state.generation) }
            if let root = rootDirectory {
                switch OfflineSQLiteStore.readCurrentPointer(root: root) {
                case .valid(let diskGen):
                    let candidate = root.appendingPathComponent("gen-\(diskGen.uuidString)").appendingPathComponent("festival.sqlite")
                    if diskGen != state.generation || self.dbURL == nil {
                        self.readers.removeAll()
                        state.generation = diskGen
                        self.dbURL = candidate
                    }
                    guard FileManager.default.fileExists(atPath: candidate.path) else {
                        self.readers.removeAll()
                        throw OfflineReadError.unavailable
                    }
                case .unreadableOrMalformed:
                    self.readers.removeAll()
                    throw OfflineReadError.unavailable
                case .absent:
                    if let dbURL, !FileManager.default.fileExists(atPath: dbURL.path) {
                        self.readers.removeAll()
                        throw OfflineReadError.unavailable
                    }
                }
            }
            if let reader = readers.popLast() { state.active += 1; return (reader, state.generation) }
            guard let dbURL else { throw OfflineReadError.unavailable }
            let reader = try OfflineSQLiteConnection(path: dbURL.path, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX)
            try reader.exec("PRAGMA query_only = ON; PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000;")
            state.active += 1; return (reader, state.generation)
        }
        defer {
            let toResume: [CheckedContinuation<Void, Never>] = lock.withLock { state in
                if memory == nil, state.generation == openGeneration, !state.draining, readers.count < 3 {
                    readers.append(connection)
                }
                state.active -= 1
                guard state.active == 0, !state.waiters.isEmpty else { return [] }
                readers.removeAll()
                if state.releaseHandlesOnDrain {
                    writer = nil
                    memory = nil
                    state.releaseHandlesOnDrain = false
                }
                let pending = state.waiters
                state.waiters.removeAll()
                return pending
            }
            for waiter in toResume { waiter.resume() }
        }
        if memory != nil {
            do { return try lock.withLock { _ in try connection.read { try action(connection) } } }
            catch OfflineSQLiteStoreError.corrupt { throw OfflineReadError.corrupt }
            catch let err as OfflineReadError { throw err }
            catch { throw OfflineReadError.unavailable }
        }
        do { return try connection.read { try action(connection) } }
        catch OfflineSQLiteStoreError.corrupt { throw OfflineReadError.corrupt }
        catch let err as OfflineReadError { throw err }
        catch { throw OfflineReadError.unavailable }
    }
    /// Runs one write. The store actor is the only caller, so writes never overlap.
    ///
    /// On disk the state lock is released first: every read takes that lock to pick a connection, and WAL readers
    /// don't conflict with the writer, so holding it would stall all pages for the length of a commit. An in-memory
    /// store has one connection for both, so there the lock stays held.
    func withWriter<T: Sendable>(_ action: @Sendable (OfflineSQLiteConnection) throws -> T) throws -> T {
        let diskWriter = try lock.withLock { _ -> OfflineSQLiteConnection? in
            guard let writer else { throw OfflineSQLiteStoreError.database }
            return memory == nil ? writer : nil
        }
        if let diskWriter { return try action(diskWriter) }
        return try lock.withLock { _ in
            guard let writer else { throw OfflineSQLiteStoreError.database }
            return try action(writer)
        }
    }
    func drain(releaseHandles: Bool = false) async {
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock { state -> Bool in
                state.draining = true
                if releaseHandles { state.releaseHandlesOnDrain = true }
                if state.active == 0 {
                    readers.removeAll()
                    if state.releaseHandlesOnDrain {
                        writer = nil
                        memory = nil
                        state.releaseHandlesOnDrain = false
                    }
                    return true
                }
                state.waiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }
    func cancelDrain() {
        let toResume: [CheckedContinuation<Void, Never>] = lock.withLock { state in
            state.draining = false
            state.releaseHandlesOnDrain = false
            guard state.active == 0, !state.waiters.isEmpty else { return [] }
            let pending = state.waiters
            state.waiters.removeAll()
            return pending
        }
        for waiter in toResume { waiter.resume() }
    }
    func evictReaders() {
        lock.withLock { _ in
            self.readers.removeAll()
        }
    }
    func reopen(generation: UUID, dbURL: URL?, writer: OfflineSQLiteConnection?, corrupt: Bool = false) {
        let toResume: [CheckedContinuation<Void, Never>] = lock.withLock { state in
            state.generation = generation
            state.draining = false
            state.corrupt = corrupt
            state.releaseHandlesOnDrain = false
            self.dbURL = dbURL
            self.writer = writer
            self.readers.removeAll()
            if dbURL == nil && rootDirectory == nil { memory = writer }
            guard state.active == 0, !state.waiters.isEmpty else { return [] }
            let pending = state.waiters
            state.waiters.removeAll()
            return pending
        }
        for waiter in toResume { waiter.resume() }
    }
}
