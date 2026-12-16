import Darwin
import Foundation
import OSLog
import os

/// Durable public-sync state. Blobs remain usable while cursors are reset.
public struct SyncState: Codable, Sendable, Equatable {
    public var origin = ""
    public var appVersion = ""
    public var cursor: String?
    public var etag: String?
    public var position: String?
    public var mode = Mode.legacyDirect
    public var itemsBySongId: [String: SyncArtworkItem] = [:]
    public var rawToSha256: [String: String] = [:]
    public var lastSyncProbe: Date?

    public enum Mode: String, Codable, Sendable {
        case sync
        case legacyDirect
    }

    public init() {}
}

/// Effects of applying a confirmed sync delta.
public struct SyncStateDelta: Sendable, Equatable {
    public let affectedRaws: Set<String>
    public let unreferencedShas: Set<String>

    public init(affectedRaws: Set<String>, unreferencedShas: Set<String>) {
        self.affectedRaws = affectedRaws
        self.unreferencedShas = unreferencedShas
    }
}

/// Atomic, in-process-serialized `Sync/state.json` owner.
public actor SyncStateStore {
    private static let log = Logger(
        subsystem: "com.sfenton.festivalscoretracker", category: "sync-state"
    )
    public let rootDirectory: URL?
    private let fileManager: FileManager
    private var state = SyncState()
    private let rawToSha256Mirror = OSAllocatedUnfairLock<[String: String]>(
        initialState: [:]
    )
    public private(set) var writesEnabled = true

    public init(
        rootDirectory: URL? = nil,
        fileManager: FileManager = .default,
        writesEnabled: Bool = true
    ) {
        self.rootDirectory = rootDirectory?.standardizedFileURL
        self.fileManager = fileManager
        self.writesEnabled = writesEnabled
        guard let rootDirectory else { return }
        let location = rootDirectory.appendingPathComponent("state.json")
        if let data = try? Data(contentsOf: location),
           let decoded = try? JSONDecoder().decode(SyncState.self, from: data) {
            state = decoded
            rawToSha256Mirror.withLock { $0 = decoded.rawToSha256 }
        }
    }

    public func snapshot() -> SyncState { state }

    /// Keep blobs but reset incremental identifiers after origin/version changes.
    @discardableResult
    public func prepare(origin: URL, appVersion: String) -> Bool {
        guard writesEnabled else { return false }
        let changed = state.origin != origin.absoluteString
            || state.appVersion != appVersion
        if changed {
            state.origin = origin.absoluteString
            state.appVersion = appVersion
            state.cursor = nil
            state.etag = nil
            state.position = nil
            persist()
        }
        return changed
    }

    /// Apply a confirmed reset or incremental artwork domain.
    public func apply(
        _ domain: SyncArtworkDomain, cursor: String, etag: String?
    ) -> SyncStateDelta {
        guard writesEnabled else {
            return SyncStateDelta(affectedRaws: [], unreferencedShas: [])
        }
        var next = state.itemsBySongId
        var affected: Set<String> = []
        var orphanCandidates: Set<String> = []
        if domain.reset {
            next.values.forEach {
                affected.insert($0.raw)
                orphanCandidates.insert($0.sha256)
            }
            next = [:]
        }
        for songId in domain.removed {
            if let old = next.removeValue(forKey: songId) {
                affected.insert(old.raw)
                orphanCandidates.insert(old.sha256)
            }
        }
        for item in domain.items {
            if let old = next[item.songId], old.sha256 != item.sha256 {
                affected.insert(old.raw)
                orphanCandidates.insert(old.sha256)
            }
            if let old = next[item.songId], old.raw == item.raw, old.sha256 != item.sha256 {
                affected.insert(item.raw)
            }
            next[item.songId] = item
        }
        let referenced = Set(next.values.map(\.sha256))
        state.itemsBySongId = next
        state.rawToSha256 = next.values.reduce(into: [:]) { result, item in
            result[item.raw] = item.sha256
        }
        let mirror = state.rawToSha256
        rawToSha256Mirror.withLock { $0 = mirror }
        state.cursor = cursor
        state.etag = etag
        state.position = domain.position
        state.mode = domain.status == .unavailable ? .legacyDirect : .sync
        state.lastSyncProbe = .now
        persist()
        return SyncStateDelta(
            affectedRaws: affected,
            unreferencedShas: orphanCandidates.subtracting(referenced)
        )
    }

    public func enterLegacyDirect() {
        guard writesEnabled else { return }
        state.mode = .legacyDirect
        state.lastSyncProbe = .now
        state.cursor = nil
        state.etag = nil
        state.position = nil
        persist()
    }

    public func removeMapping(raw: String) {
        guard writesEnabled, state.rawToSha256[raw] != nil else { return }
        state.rawToSha256[raw] = nil
        rawToSha256Mirror.withLock { $0[raw] = nil }
        state.etag = nil
        state.position = nil
        persist()
    }

    public func sha256(raw: String) -> String? {
        state.rawToSha256[raw]
    }

    /// Read the last applied raw-to-SHA mirror without entering the store actor.
    public nonisolated func cachedSHA256(raw: String) -> String? {
        rawToSha256Mirror.withLock { $0[raw] }
    }

    public var needsLegacyProbe: Bool {
        guard state.mode == .legacyDirect else { return false }
        return state.lastSyncProbe.map { Date().timeIntervalSince($0) >= 21_600 } ?? true
    }

    /// Allow or pause future writes while preserving readable in-memory state.
    public func setWritesEnabled(_ value: Bool) {
        writesEnabled = value
    }

    /// Explicitly forget all sync state and remove its durable snapshot.
    public func clearAll() {
        state = SyncState()
        rawToSha256Mirror.withLock { $0.removeAll(keepingCapacity: true) }
        guard let rootDirectory else { return }
        try? fileManager.removeItem(
            at: rootDirectory.appendingPathComponent("state.json")
        )
    }

    /// Removes abandoned state-write helpers older than the supplied cutoff.
    ///
    /// - Parameter olderThan: Minimum age in seconds.
    /// - Returns: Number of temporary entries removed.
    @discardableResult
    public func sweepTemporaryFiles(olderThan maxAge: TimeInterval = 600) -> Int {
        guard let rootDirectory else { return 0 }
        let maxAge = max(600, maxAge)
        let entries = (try? fileManager.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        let cutoff = Date.now.addingTimeInterval(-maxAge)
        var removed = 0
        for entry in entries {
            let name = entry.lastPathComponent
            let isLegacy = name.range(
                of: #"^state\.json\.sb-[0-9a-f]+-[A-Za-z0-9]+$"#,
                options: .regularExpression
            ) != nil
                || name.hasPrefix(".dat.nosync")
                || name.range(
                    of: #"^\.state-.*\.json\.tmp$"#,
                    options: .regularExpression
                ) != nil
            guard isLegacy,
                  let modified = (try? entry.resourceValues(
                      forKeys: [.contentModificationDateKey]
                  ).contentModificationDate),
                  modified <= cutoff,
                  (try? fileManager.removeItem(at: entry)) != nil else {
                continue
            }
            removed += 1
        }
        return removed
    }

    private func persist() {
        guard writesEnabled, let rootDirectory else { return }
        do {
            try fileManager.createDirectory(
                at: rootDirectory, withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(state)
            let temporary = rootDirectory.appendingPathComponent(
                ".state-\(UUID().uuidString).json.tmp"
            )
            do {
                try data.write(to: temporary, options: [])
                guard Darwin.rename(
                    temporary.path,
                    rootDirectory.appendingPathComponent("state.json").path
                ) == 0 else {
                    let code = errno
                    try? fileManager.removeItem(at: temporary)
                    throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
                }
            } catch {
                try? fileManager.removeItem(at: temporary)
                throw error
            }
        } catch {
            Self.log.error("Sync state flush failed: \(error.localizedDescription)")
        }
    }
}
