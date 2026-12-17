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
    private var trailingTask: Task<Void, Never>?
    @ObservationIgnored
    private var pendingSnapshot: ArtworkStorageSnapshot?
    @ObservationIgnored
    private var epoch = 0
    @ObservationIgnored
    private var minimumGeneration = 0
    @ObservationIgnored
    private var lastPublishedAt: ContinuousClock.Instant?

    var formatted: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    var coverCountText: String? {
        guard count > 0 else { return nil }
        return count == 1 ? "1 cover" : "\(count.formatted()) covers"
    }

    /// Observe atomic usage snapshots with leading/trailing 250 ms coalescing.
    func observe(_ stream: AsyncStream<ArtworkStorageSnapshot>?, artwork: ArtworkCache) {
        updateTask?.cancel()
        trailingTask?.cancel()
        trailingTask = nil
        epoch &+= 1
        startObservation(stream, artwork: artwork, observerEpoch: epoch)
    }

    /// Immediately publish the exact latest durable snapshot.
    func refresh(artwork: ArtworkCache) async {
        trailingTask?.cancel()
        trailingTask = nil
        pendingSnapshot = nil
        epoch &+= 1
        let snapshot = await artwork.storageSnapshot()
        publishNow(snapshot)
    }

    /// Publish a completed snapshot without waiting for the display throttle.
    func publishNow(_ snapshot: ArtworkStorageSnapshot) {
        trailingTask?.cancel()
        trailingTask = nil
        pendingSnapshot = nil
        guard snapshot.generation >= minimumGeneration else { return }
        publish(snapshot)
    }

    /// Synchronously reset the displayed state and reject earlier disk generations.
    func reset(minimumGeneration: Int? = nil) {
        trailingTask?.cancel()
        trailingTask = nil
        pendingSnapshot = nil
        epoch &+= 1
        bytes = 0
        count = 0
        lastPublishedAt = nil
        if let minimumGeneration {
            self.minimumGeneration = max(self.minimumGeneration, minimumGeneration)
        }
    }

    private func startObservation(
        _ stream: AsyncStream<ArtworkStorageSnapshot>?,
        artwork: ArtworkCache,
        observerEpoch: Int
    ) {
        updateTask = Task { [weak self, artwork] in
            guard let self else { return }
            let initial = await artwork.storageSnapshot()
            guard !Task.isCancelled else { return }
            if observerEpoch == epoch {
                enqueue(initial, observerEpoch: observerEpoch)
            }
            guard let stream else { return }
            for await snapshot in stream {
                guard !Task.isCancelled else { return }
                let currentEpoch = epoch
                if currentEpoch != observerEpoch {
                    guard snapshot.generation >= minimumGeneration else { continue }
                }
                enqueue(snapshot, observerEpoch: currentEpoch)
            }
        }
    }

    private func enqueue(
        _ snapshot: ArtworkStorageSnapshot, observerEpoch: Int
    ) {
        guard snapshot.generation >= minimumGeneration else { return }
        pendingSnapshot = snapshot
        guard let lastPublishedAt else {
            publishNow(snapshot)
            return
        }
        let elapsed = ContinuousClock.now - lastPublishedAt
        if elapsed >= .milliseconds(250) {
            publishNow(snapshot)
            return
        }
        guard trailingTask == nil else { return }
        trailingTask = Task { [weak self] in
            let remaining = .milliseconds(250) - elapsed
            try? await Task.sleep(for: max(.zero, remaining))
            guard !Task.isCancelled, let self,
                  self.epoch == observerEpoch,
                  let pending = self.pendingSnapshot else { return }
            self.trailingTask = nil
            self.pendingSnapshot = nil
            self.publish(pending)
        }
    }

    private func publish(_ snapshot: ArtworkStorageSnapshot) {
        guard snapshot.generation >= minimumGeneration else { return }
        bytes = snapshot.bytes
        count = snapshot.count
        lastPublishedAt = .now
    }
}
