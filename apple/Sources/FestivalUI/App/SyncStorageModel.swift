import Foundation
import Observation
import FestivalCore

/// Main-actor projection of reactive `Sync/Artwork/v2` byte usage.
@MainActor
@Observable
final class SyncStorageModel {
    private(set) var bytes: Int64 = 0
    private(set) var count = 0
    @ObservationIgnored
    private var updateTask: Task<Void, Never>?
    @ObservationIgnored
    private var lastUpdate = Date.distantPast
    @ObservationIgnored
    private var pending: Int64 = 0
    @ObservationIgnored
    private var epoch = 0

    var formatted: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    /// Observe incremental usage while throttling active-sync UI publication.
    func observe(_ stream: AsyncStream<Int64>?, artwork: ArtworkCache) {
        updateTask?.cancel()
        epoch += 1
        let observedEpoch = epoch
        updateTask = Task { [weak self, artwork] in
            guard let self else { return }
            let initial = await artwork.storageUsage()
            guard !Task.isCancelled else { return }
            if observedEpoch == epoch {
                publish(bytes: initial.bytes, count: initial.count)
            }
            guard let stream else { return }
            for await value in stream {
                guard !Task.isCancelled else { return }
                let updateEpoch = epoch
                let usage = await artwork.storageUsage()
                pending = value
                let elapsed = Date().timeIntervalSince(lastUpdate)
                if elapsed >= 0.25 {
                    if updateEpoch == epoch {
                        publish(bytes: value, count: usage.count)
                    }
                } else {
                    try? await Task.sleep(for: .milliseconds(
                        Int((0.25 - elapsed) * 1_000)
                    ))
                    guard !Task.isCancelled else { return }
                    if updateEpoch == epoch {
                        publish(
                            bytes: pending,
                            count: (await artwork.storageUsage()).count
                        )
                    }
                }
            }
        }
    }

    /// Synchronously expose a completed purge.
    func reset() {
        epoch += 1
        bytes = 0
        count = 0
        pending = 0
        lastUpdate = .now
    }

    private func publish(bytes: Int64, count: Int) {
        self.bytes = bytes
        self.count = count
        lastUpdate = .now
    }
}
