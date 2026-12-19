import Foundation
import Observation
import os
import FestivalCore

/// Main-actor projection of reactive `Sync/Artwork/v2` byte usage.
@MainActor
@Observable
final class SyncStorageModel {
    private struct TaskHandles {
        var update: Task<Void, Never>?
        var trailing: Task<Void, Never>?
    }

    private(set) var bytes: Int64 = 0
    private(set) var count = 0
    struct DomainStorageSnapshot: Equatable {
        var bytes: Int64 = 0
        var itemCount: Int?
        var generation: UInt64 = 0
    }
    private(set) var domains: [SyncDomainID: DomainStorageSnapshot] = [:]
    @ObservationIgnored private var minimumDomains: [SyncDomainID: UInt64] = [:]
    @ObservationIgnored private var domainTimes: [SyncDomainID: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var domainTasks: [SyncDomainID: Task<Void, Never>] = [:]
    @ObservationIgnored private var localGeneration: UInt64 = 0
    func snapshot(_ domain: SyncDomainID) -> DomainStorageSnapshot { domains[domain] ?? .init() }
    /// Zero-byte files are still retained data and must keep their destructive action available.
    static func canClear(bytes: Int64, itemCount: Int?) -> Bool {
        bytes > 0 || (itemCount ?? 0) > 0
    }

    /// The global clear remains available at zero; it also clears always-on Songs.
    static func canClearAll(isClearing: Bool) -> Bool { !isClearing }

    /// Allocate strictly local, increasing revisions, independent of service publications.
    func nextGeneration() -> UInt64 { localGeneration += 1; return localGeneration }
    func publish(_ domain: SyncDomainID, bytes: Int64, itemCount: Int?, generation: UInt64) {
        guard generation >= (minimumDomains[domain] ?? 0),
              generation >= snapshot(domain).generation else { return }
        localGeneration = max(localGeneration, generation)
        domains[domain] = .init(bytes: bytes, itemCount: itemCount, generation: generation)
        domainTimes[domain] = .now
    }
    func enqueue(_ domain: SyncDomainID, bytes: Int64, itemCount: Int?, generation: UInt64) {
        guard generation >= (minimumDomains[domain] ?? 0) else { return }
        if domainTimes[domain].map({ ContinuousClock.now - $0 >= .milliseconds(250) }) ?? true {
            publish(domain, bytes: bytes, itemCount: itemCount, generation: generation); return
        }
        domainTasks[domain]?.cancel()
        domainTasks[domain] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.publish(domain, bytes: bytes, itemCount: itemCount, generation: generation)
        }
    }
    func reset(domain: SyncDomainID, minimumGeneration: UInt64? = nil) {
        domainTasks[domain]?.cancel()
        domainTasks[domain] = nil
        let next = minimumGeneration ?? (max(localGeneration, snapshot(domain).generation) + 1)
        localGeneration = max(localGeneration, next)
        minimumDomains[domain] = max(minimumDomains[domain] ?? 0, next)
        domains[domain] = .init(generation: next)
    }
    static func formatted(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB]
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    /// Compact human-readable item count (`<1k` full number, `1k`–`999.9k` tenths with `k`, `1 million`+ tenths with word).
    ///
    /// - Parameter count: Non-negative item count.
    /// - Returns: Compact formatted count string.
    static func compactCount(_ count: Int) -> String {
        guard count >= 1_000 else { return "\(max(0, count))" }
        func formatScaled(_ scaled: Double, suffix: String) -> String {
            let tenths = Int((scaled * 10.0).rounded())
            let whole = tenths / 10
            let frac = tenths % 10
            return frac == 0 ? "\(whole)\(suffix)" : "\(whole).\(frac)\(suffix)"
        }
        if count < 999_950 {
            return formatScaled(Double(count) / 1_000.0, suffix: "k")
        }
        if count < 999_950_000 {
            return formatScaled(Double(count) / 1_000_000.0, suffix: " million")
        }
        return formatScaled(Double(count) / 1_000_000_000.0, suffix: " billion")
    }

    /// One readable item count with domain unit, omitted at zero or for derived non-storage domains.
    ///
    /// - Parameters:
    ///   - domain: The synced domain.
    ///   - count: Committed item count.
    /// - Returns: Compact count with singular/plural domain unit, or `nil` when omitted.
    static func itemCountText(_ domain: SyncDomainID, _ count: Int) -> String? {
        guard count > 0, domain.ownsStorage else { return nil }
        let formatted = compactCount(count)
        switch domain {
        case .songs:
            return count == 1 ? "1 song" : "\(formatted) songs"
        case .albumArt:
            return count == 1 ? "1 cover" : "\(formatted) covers"
        case .selectedProfileScores:
            return count == 1 ? "1 selected profile score" : "\(formatted) selected profile scores"
        case .topSongLeaderboards:
            return count == 1 ? "1 top song leaderboard score" : "\(formatted) top song leaderboard scores"
        case .topGlobalLeaderboards:
            return count == 1 ? "1 top global leaderboard score" : "\(formatted) top global leaderboard scores"
        case .selectedProfileRivals:
            return count == 1 ? "1 rival" : "\(formatted) rivals"
        case .offlineSuggestions:
            return nil
        }
    }
    @ObservationIgnored
    private let tasks = OSAllocatedUnfairLock<TaskHandles>(initialState: .init())
    @ObservationIgnored
    private var pendingSnapshot: ArtworkStorageSnapshot?
    @ObservationIgnored
    private var epoch = 0
    @ObservationIgnored
    private var minimumGeneration = 0
    @ObservationIgnored
    private var lastPublishedAt: ContinuousClock.Instant?

    deinit {
        let handles = tasks.withLock { state -> TaskHandles in
            let previous = state
            state = .init()
            return previous
        }
        handles.update?.cancel()
        handles.trailing?.cancel()
    }

    /// Cancel active usage observation tasks explicitly.
    func stop() {
        let handles = tasks.withLock { state -> TaskHandles in
            let previous = state
            state = .init()
            return previous
        }
        handles.update?.cancel()
        handles.trailing?.cancel()
    }

    var formatted: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    var coverCountText: String? {
        Self.itemCountText(.albumArt, count)
    }

    /// Observe atomic usage snapshots with leading/trailing 250 ms coalescing.
    func observe(_ stream: AsyncStream<ArtworkStorageSnapshot>?, artwork: ArtworkCache) {
        stop()
        epoch &+= 1
        startObservation(stream, artwork: artwork, observerEpoch: epoch)
    }

    /// Immediately publish the exact latest durable snapshot.
    func refresh(artwork: ArtworkCache) async {
        cancelTrailing()
        pendingSnapshot = nil
        epoch &+= 1
        let snapshot = await artwork.storageSnapshot()
        publishNow(snapshot)
    }

    /// Publish a completed snapshot without waiting for the display throttle.
    func publishNow(_ snapshot: ArtworkStorageSnapshot) {
        cancelTrailing()
        pendingSnapshot = nil
        guard snapshot.generation >= minimumGeneration else { return }
        publish(snapshot)
    }

    /// Keep a known failed-clear total when the owner cannot currently report retained bytes.
    func retainArtworkStorage(after snapshot: ArtworkStorageSnapshot) {
        if snapshot.bytes == 0, snapshot.count == 0, Self.canClear(bytes: bytes, itemCount: count) {
            publishNow(.init(bytes: bytes, count: count, generation: snapshot.generation))
        } else {
            publishNow(snapshot)
        }
    }

    /// Synchronously reset the displayed state and reject earlier disk generations.
    func reset(minimumGeneration: Int? = nil) {
        cancelTrailing()
        pendingSnapshot = nil
        epoch &+= 1
        bytes = 0
        count = 0
        lastPublishedAt = nil
        if let minimumGeneration {
            self.minimumGeneration = max(self.minimumGeneration, minimumGeneration)
        }
    }

    private func cancelTrailing() {
        let previous = tasks.withLock { state -> Task<Void, Never>? in
            let old = state.trailing
            state.trailing = nil
            return old
        }
        previous?.cancel()
    }

    private func startObservation(
        _ stream: AsyncStream<ArtworkStorageSnapshot>?,
        artwork: ArtworkCache,
        observerEpoch: Int
    ) {
        let task = Task { [weak self, artwork] in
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
        let previous = tasks.withLock { state -> Task<Void, Never>? in
            let old = state.update
            state.update = task
            return old
        }
        previous?.cancel()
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
        guard tasks.withLock({ $0.trailing == nil }) else { return }
        let trailing = Task { [weak self] in
            let remaining = .milliseconds(250) - elapsed
            try? await Task.sleep(for: max(.zero, remaining))
            guard !Task.isCancelled, let self,
                  self.epoch == observerEpoch,
                  let pending = self.pendingSnapshot else { return }
            self.tasks.withLock { $0.trailing = nil }
            self.pendingSnapshot = nil
            self.publish(pending)
        }
        tasks.withLock { $0.trailing = trailing }
    }

    private func publish(_ snapshot: ArtworkStorageSnapshot) {
        guard snapshot.generation >= minimumGeneration else { return }
        bytes = snapshot.bytes
        count = snapshot.count
        lastPublishedAt = .now
    }
}
