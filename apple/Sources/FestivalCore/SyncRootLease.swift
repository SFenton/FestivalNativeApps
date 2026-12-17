import Darwin
import Foundation

/// A non-blocking cross-process lease on an existing directory.
///
/// The lease never creates the directory and releases the descriptor during
/// deinitialization.
public final class SyncRootLease: @unchecked Sendable {
    public let directory: URL
    private let fileDescriptor: Int32

    private init(directory: URL, fileDescriptor: Int32) {
        self.directory = directory.standardizedFileURL
        self.fileDescriptor = fileDescriptor
    }

    deinit {
        flock(fileDescriptor, LOCK_UN)
        close(fileDescriptor)
    }

    /// Opens an existing directory for cross-process synchronization.
    ///
    /// - Parameter directory: Existing directory to lock.
    /// - Returns: A lease, or `nil` when the directory cannot be opened.
    public static func open(directory: URL) -> SyncRootLease? {
        var descriptor: Int32
        repeat {
            descriptor = Darwin.open(
                directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC
            )
        } while descriptor == -1 && errno == EINTR
        guard descriptor >= 0 else { return nil }
        return SyncRootLease(directory: directory, fileDescriptor: descriptor)
    }

    /// Attempts to take an exclusive, non-blocking lease.
    ///
    /// - Returns: Whether the exclusive lease was acquired.
    @discardableResult
    public func tryExclusive() -> Bool {
        tryLock(LOCK_EX | LOCK_NB)
    }

    /// Attempts to take or downgrade to a shared, non-blocking lease.
    ///
    /// - Returns: Whether the shared lease was acquired.
    @discardableResult
    public func tryShared() -> Bool {
        tryLock(LOCK_SH | LOCK_NB)
    }

    private func tryLock(_ operation: Int32) -> Bool {
        while true {
            if flock(fileDescriptor, operation) == 0 { return true }
            if errno != EINTR { return false }
        }
    }
}
