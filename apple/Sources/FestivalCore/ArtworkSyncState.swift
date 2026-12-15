import Foundation

/// One canonical artwork object requested by the bulk sync pass.
public struct ArtworkSyncReference: Hashable, Sendable {
    public let url: URL
    public let raw: String

    public init(url: URL, raw: String) {
        self.url = url
        self.raw = raw
    }
}

/// Conditions that temporarily stop speculative album-art synchronization.
public enum ArtworkSyncPauseReason: String, Hashable, Sendable {
    case waitingForWiFi
    case lowDataMode
    case lowPowerMode
    case offline
    case backgrounded
    case backoff
    case signInRequired
    case unreachable
    case timedOut
    case serviceBusy
    case itemsUnavailable
}

/// Observable phase for the one app-owned album-art sync pass.
public enum ArtworkSyncPhase: Hashable, Sendable {
    case disabled
    case idle
    case syncing
    case paused(ArtworkSyncPauseReason)
    case complete
}

/// Progress displayed by Settings, throttled by the sync engine.
public struct ArtworkSyncProgress: Hashable, Sendable {
    public var phase: ArtworkSyncPhase
    public var cached: Int
    public var total: Int

    public init(
        phase: ArtworkSyncPhase = .idle, cached: Int = 0, total: Int = 0
    ) {
        self.phase = phase
        self.cached = max(0, cached)
        self.total = max(0, total)
    }

    public var fraction: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(cached) / Double(total))
    }
}
