import Foundation
import FestivalCore
import OSLog

/// Hook for structured domains; WS-4 replaces this with the durable offline domain owner.
@MainActor
final class OfflineSyncStore {
    private static let log = Logger(subsystem: "com.sfenton.festivalscoretracker", category: "offline-sync-store")
    let root: URL?
    private let fileManager: FileManager
    private let removeTrash: (URL) throws -> Void
    init(root: URL? = nil, fileManager: FileManager = .default, removeTrash: ((URL) throws -> Void)? = nil) {
        self.root = root
        self.fileManager = fileManager
        self.removeTrash = removeTrash ?? { try fileManager.removeItem(at: $0) }
    }

    private static let structuredDomains = SyncDomainID.allCases.filter { $0 != .songs && $0 != .albumArt }

    /// Only ENOENT proves absence; EACCES and other failures cannot prove an empty inventory.
    private static func isMissing(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain { return ns.code == Int(POSIXError.ENOENT.rawValue) }
        if ns.domain == NSCocoaErrorDomain {
            if ns.code == NSFileReadNoSuchFileError || ns.code == NSFileNoSuchFileError { return true }
            if ns.code != NSFileReadUnknownError, ns.code != NSFileWriteUnknownError { return false }
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error { return isMissing(underlying) }
        return false
    }

    /// Atomically rename and delete excluded data; failed cleanup is a failed clear.
    @discardableResult
    func clear(_ domain: SyncDomainID? = nil) -> Bool {
        guard let root else { return true }
        let target = domain.map { root.appendingPathComponent($0.rawValue) } ?? root
        let parent = root.deletingLastPathComponent()
        let prefix = "Sync.trash-\(domain?.rawValue ?? "Offline")-"
        guard let lease = SyncRootLease.open(directory: parent), lease.tryExclusive() else {
            do {
                _ = try fileManager.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
            } catch {
                if Self.isMissing(error) { return true }
            }
            Self.log.error("Offline data clear could not acquire its sync lease")
            return false
        }
        defer { withExtendedLifetime(lease) {} }
        do {
            let prefixes = domain == nil
                ? [prefix] + Self.structuredDomains.map { "Sync.trash-\($0.rawValue)-" } : [prefix]
            try sweepTrash(prefixes, in: parent)
            let trash = parent.appendingPathComponent("\(prefix)\(UUID().uuidString)")
            do {
                try fileManager.moveItem(at: target, to: trash)
            } catch {
                if Self.isMissing(error) { return true }
                throw error
            }
            try removeTrash(trash)
            return true
        } catch {
            Self.log.error("Offline data clear failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Clear orphaned trash siblings left by interrupted or previously failed clears/prunes.
    func clear(orphanedTrashFor domain: SyncDomainID?) throws {
        guard let root else { return }
        let parent = root.deletingLastPathComponent()
        guard let lease = SyncRootLease.open(directory: parent), lease.tryExclusive() else {
            do {
                _ = try fileManager.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
            } catch {
                if Self.isMissing(error) { return }
            }
            throw CocoaError(.fileWriteUnknown)
        }
        defer { withExtendedLifetime(lease) {} }
        let prefixes = domain.map { ["Sync.trash-\($0.rawValue)-"] }
            ?? (["Sync.trash-Offline-"] + Self.structuredDomains.map { "Sync.trash-\($0.rawValue)-" })
        try sweepTrash(prefixes, in: parent)
    }

    /// True when a domain still has on-disk files under the offline root to reconcile.
    func hasResidualData(for domain: SyncDomainID) -> Bool {
        guard let root else { return false }
        let target = root.appendingPathComponent(domain.rawValue)
        return fileManager.fileExists(atPath: target.path)
    }

    /// Retry all owned trash siblings under the same lease, including after data is recreated.
    private func sweepTrash(_ prefixes: [String], in parent: URL) throws {
        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
        } catch {
            if Self.isMissing(error) { return }
            throw error
        }
        for entry in entries where prefixes.contains(where: { entry.lastPathComponent.hasPrefix($0) }) {
            try removeTrash(entry)
        }
    }

    /// Clear only hidden instrument records when the top-song domain has such data.
    func clear(excludedInstruments excluded: Set<Instrument>) throws {
        guard let root else { return }
        let parent = root.deletingLastPathComponent()
        guard let lease = SyncRootLease.open(directory: parent), lease.tryExclusive() else {
            do {
                _ = try fileManager.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
            } catch {
                if Self.isMissing(error) { return }
            }
            throw CocoaError(.fileWriteUnknown)
        }
        defer { withExtendedLifetime(lease) {} }
        try sweepTrash(["Sync.trash-\(SyncDomainID.topSongLeaderboards.rawValue)-"], in: parent)
        guard !excluded.isEmpty else { return }
        let directory = root.appendingPathComponent(SyncDomainID.topSongLeaderboards.rawValue)
        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch {
            if Self.isMissing(error) { return }
            throw error
        }
        for entry in entries where excluded.contains(where: { $0.rawValue == entry.deletingPathExtension().lastPathComponent }) {
            let trash = parent.appendingPathComponent("Sync.trash-\(SyncDomainID.topSongLeaderboards.rawValue)-\(UUID().uuidString)")
            try fileManager.moveItem(at: entry, to: trash)
            try removeTrash(trash)
        }
    }

    /// Read the local instrument inventory without doing I/O in UIKit hit tests.
    func syncedInstruments() -> Set<Instrument> {
        guard let root else { return [] }
        let directory = root.appendingPathComponent(SyncDomainID.topSongLeaderboards.rawValue)
        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch {
            if Self.isMissing(error) { return [] }
            Self.log.error("Couldn’t read synced instruments; treating the inventory as unknown: \(error.localizedDescription)")
            return Set(Instrument.allCases)
        }
        let instruments = Set(entries.compactMap { entry in Instrument(rawValue: entry.deletingPathExtension().lastPathComponent) })
        if !entries.isEmpty, instruments.isEmpty {
            Self.log.error("Synced instrument inventory is missing; treating non-empty data as unknown")
            return Set(Instrument.allCases)
        }
        return instruments
    }

    /// Return a domain's real durable byte size and top-level item count.
    func storage(_ domain: SyncDomainID) -> (bytes: Int64, itemCount: Int?) {
        storageIfReadable(domain) ?? (0, nil)
    }

    /// Preserve the previous projection when I/O cannot establish a durable total.
    func storageIfReadable(_ domain: SyncDomainID) -> (bytes: Int64, itemCount: Int?)? {
        guard let root else { return (0, nil) }
        let directory = root.appendingPathComponent(domain.rawValue)
        let entries: [URL]
        do {
            entries = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        } catch {
            if Self.isMissing(error) { return (0, nil) }
            Self.log.error("Couldn’t read \(domain.rawValue) storage: \(error.localizedDescription)")
            return nil
        }
        var bytes: Int64 = 0
        for entry in entries {
            guard let values = try? entry.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isDirectoryKey]) else { return nil }
            if values.isRegularFile == true {
                bytes += Int64(values.fileSize ?? 0)
            } else if values.isDirectory == true {
                var failed = false
                let enumerator = fileManager.enumerator(at: entry, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) { _, _ in
                    failed = true
                    return false
                }
                guard let enumerator else { return nil }
                for case let url as URL in enumerator {
                    guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) else { return nil }
                    if values.isRegularFile == true { bytes += Int64(values.fileSize ?? 0) }
                }
                if failed { return nil }
            }
        }
        return (bytes, entries.count)
    }
}
