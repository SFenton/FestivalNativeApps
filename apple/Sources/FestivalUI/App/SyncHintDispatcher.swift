import Foundation
import FestivalCore

/// Dispatches one full-state operational hint independently to Songs and artwork.
@MainActor
struct SyncHintDispatcher {
    let session: FestivalSession

    func dispatch(_ hint: SyncHint) async {
        let previousPublication = session.publicationId
        var publicationAdvanced = false
        if hint.isHello {
            if hint.publicationId == nil
                || hint.publicationId != session.publicationId {
                _ = try? await session.refreshPublication()
                publicationAdvanced = session.publicationId != previousPublication
            }
        } else if let publicationId = hint.publicationId,
                  publicationId > (session.publicationId ?? 0) {
            _ = try? await session.refreshPublication()
            publicationAdvanced = session.publicationId != previousPublication
        }
        if hint.positions["songs"] != nil {
            session.songsSyncEngine.hint(hint)
        }
        if hint.positions["shop"] != nil {
            session.shopSyncEngine.hint(hint)
        }
        if hint.positions["artwork"] != nil {
            session.artworkSyncEngine.hint(hint, spreadMs: hint.spreadMs)
        }
        if hint.version == 1 {
            if hint.isHello || publicationAdvanced || hint.positions["songs"] != nil {
                session.offlineGlobalSyncEngine.syncIfNotBackedOff()
                session.offlineSubjectSyncEngine.syncIfNotBackedOff()
            }
        } else {
            if hint.positions.keys.contains(where: { $0.hasPrefix("offline-") && $0 != "offline-subjects" }) {
                session.offlineGlobalSyncEngine.hint(hint)
            }
            if hint.positions["offline-subjects"] != nil {
                session.offlineSubjectSyncEngine.hint(hint)
            }
        }
    }
}

/// Full-jitter reconnect backoff; only a long-lived hello resets the sequence.
struct SyncHintReconnectBackoff: Equatable, Sendable {
    private(set) var attempt = 0

    mutating func next(randomUnit: Double) -> Duration {
        let random = min(1, max(0, randomUnit))
        if attempt == 0 {
            attempt += 1
            return .seconds(0.25 + (3 - 0.25) * random)
        }
        let cap = min(30.0, pow(2, Double(attempt)))
        attempt += 1
        return .seconds(cap * (0.5 + (1 - 0.5) * random))
    }

    mutating func reset() {
        attempt = 0
    }
}

