import Foundation

/// Process-launch cleanup for abandoned app-owned temporary storage.
public enum AppStorageHygiene {
    public struct Report: Sendable, Equatable {
        public var removedFeedbackMultiparts = 0
        public var removedFeedbackMediaDirectories = 0
        public var removedLegacyBareSyncDirectories = 0
        public var removedDebugFixtureRoots = 0

        public init() {}
    }

    /// Removes abandoned app-owned temporary entries without touching lookalike names.
    ///
    /// - Parameters:
    ///   - temporaryDirectory: Directory containing the app-owned temporary entries.
    ///   - fileManager: File manager used for inspection and deletion.
    ///   - now: Time used to apply platform-specific age cutoffs.
    /// - Returns: Counts of successfully removed entries.
    @discardableResult
    public static func sweepAtLaunch(
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        fileManager: FileManager = .default,
        now: Date = .now
    ) -> Report {
        var report = Report()
        let uuid = "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
        let multipartPattern = "^fst-feedback-\(uuid)\\.multipart$"
        let bareSyncPattern = "^fst-bare-sync-\(uuid)$"
        let fixturePattern = "^fst-artwork-fixture-[0-9]+$"
        let children = (try? fileManager.contentsOfDirectory(
            at: temporaryDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey]
        )) ?? []

        for child in children {
            if matches(child.lastPathComponent, pattern: multipartPattern),
               isOlderThan(child, cutoff: feedbackMultipartCutoff, now: now, fileManager: fileManager),
               (try? fileManager.removeItem(at: child)) != nil {
                report.removedFeedbackMultiparts += 1
                continue
            }
            if matches(child.lastPathComponent, pattern: bareSyncPattern),
               isDirectory(child, fileManager: fileManager),
               isOlderThan(child, cutoff: legacySyncCutoff, now: now, fileManager: fileManager),
               (try? fileManager.removeItem(at: child)) != nil {
                report.removedLegacyBareSyncDirectories += 1
            }
            #if DEBUG
            if matches(child.lastPathComponent, pattern: fixturePattern),
               child.lastPathComponent
                != "fst-artwork-fixture-\(ProcessInfo.processInfo.processIdentifier)",
               isDirectory(child, fileManager: fileManager),
               let lease = SyncRootLease.open(directory: child),
               lease.tryExclusive(),
               (try? fileManager.removeItem(at: child)) != nil {
                report.removedDebugFixtureRoots += 1
            }
            #endif
        }

        let mediaRoot = temporaryDirectory.appendingPathComponent(
            "fst-feedback-media", isDirectory: true
        )
        let mediaChildren = (try? fileManager.contentsOfDirectory(
            at: mediaRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey]
        )) ?? []
        for child in mediaChildren
        where matches(child.lastPathComponent, pattern: "^\(uuid)$")
            && isDirectory(child, fileManager: fileManager)
            && isOlderThan(
                child, cutoff: feedbackMediaCutoff, now: now, fileManager: fileManager
            )
            && (try? fileManager.removeItem(at: child)) != nil {
            report.removedFeedbackMediaDirectories += 1
        }
        return report
    }

    private static var feedbackMultipartCutoff: TimeInterval {
        #if os(iOS)
        0
        #else
        3_600
        #endif
    }

    private static var feedbackMediaCutoff: TimeInterval {
        #if os(iOS)
        0
        #else
        86_400
        #endif
    }

    private static var legacySyncCutoff: TimeInterval {
        #if os(iOS)
        0
        #else
        3_600
        #endif
    }

    private static func matches(_ name: String, pattern: String) -> Bool {
        name.range(of: pattern, options: .regularExpression) != nil
    }

    private static func isDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private static func isOlderThan(
        _ url: URL, cutoff: TimeInterval, now: Date, fileManager: FileManager
    ) -> Bool {
        guard let modified = (try? url.resourceValues(
            forKeys: [.contentModificationDateKey]
        ).contentModificationDate) else {
            return false
        }
        return cutoff == 0 || modified <= now.addingTimeInterval(-cutoff)
    }
}
