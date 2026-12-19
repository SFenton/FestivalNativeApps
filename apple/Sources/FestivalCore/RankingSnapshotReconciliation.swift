import Foundation

/// Atomic facts from a committed rankings snapshot and the page actually read.
public struct RankingSnapshotFacts: Equatable, Sendable {
    public let publicationId: Int
    public let localRowCount: Int
    public let totalRanked: Int
    public let servedPage: Int
    public let pageSize: Int

    public init(publicationId: Int, localRowCount: Int, totalRanked: Int, servedPage: Int, pageSize: Int) {
        self.publicationId = publicationId
        self.localRowCount = localRowCount
        self.totalRanked = totalRanked
        self.servedPage = servedPage
        self.pageSize = pageSize
    }

    /// The offline board boundary derived from this atomic snapshot.
    public func coverage(topN: Int = OfflineSyncLimits.topN) -> OfflineBoardCoverage {
        .init(hasCommittedRow: true, validRowCount: min(localRowCount, topN), isExhausted: localRowCount < topN)
    }
}

/// Atomic facts from a committed song leaderboard snapshot and the page actually read.
public struct SongBoardSnapshotFacts: Equatable, Sendable {
    public let publicationId: Int
    public let coverage: OfflineBoardCoverage
    public let servedPage: Int
    public let pageSize: Int

    public init(publicationId: Int, coverage: OfflineBoardCoverage, servedPage: Int, pageSize: Int) {
        self.publicationId = publicationId
        self.coverage = coverage
        self.servedPage = servedPage
        self.pageSize = pageSize
    }
}

/// One bounded post-read action for a paged ranking or song board.
public enum RankingReconciliationAction: Equatable, Sendable {
    case accept(stale: Bool)
    case rereadLocal(page: Int, stale: Bool)
    case fallthroughLive(fallbackPage: Int?)
    case unavailable(OfflineUnavailability)
}

/// Reconcile atomic post-read ranking and song board facts against the current routing boundary.
public enum RankingSnapshotReconciliation {
    /// Rebuild effective input with fresh ranking facts and route once, permitting at most one caller re-read.
    public static func reconcile(request: OfflineReadRequest, postReadInput: OfflineRoutingInput,
                                 facts: RankingSnapshotFacts?, rereadsLeft: Int) -> RankingReconciliationAction {
        reconcileBoard(
            request: request, postReadInput: postReadInput, domain: .topGlobalLeaderboards, surface: .globalLeaderboards,
            publicationId: facts?.publicationId, coverage: facts?.coverage(topN: postReadInput.topN),
            servedPage: facts?.servedPage, rereadsLeft: rereadsLeft
        )
    }

    /// Rebuild effective input with fresh song-board facts and route once, permitting at most one caller re-read.
    public static func reconcileSongBoard(request: OfflineReadRequest, postReadInput: OfflineRoutingInput,
                                          facts: SongBoardSnapshotFacts?, rereadsLeft: Int) -> RankingReconciliationAction {
        reconcileBoard(
            request: request, postReadInput: postReadInput, domain: .topSongLeaderboards, surface: .songLeaderboards,
            publicationId: facts?.publicationId, coverage: facts?.coverage,
            servedPage: facts?.servedPage, rereadsLeft: rereadsLeft
        )
    }

    private static func reconcileBoard(
        request: OfflineReadRequest, postReadInput: OfflineRoutingInput,
        domain: SyncDomainID, surface: OfflineSyncSurface,
        publicationId: Int?, coverage: OfflineBoardCoverage?,
        servedPage: Int?, rereadsLeft: Int
    ) -> RankingReconciliationAction {
        var domains = postReadInput.domains
        if let existing = domains[domain] {
            domains[domain] = .init(enabled: existing.enabled, committedPublicationId: publicationId,
                                    soloInstruments: existing.soloInstruments)
        }
        let effective = OfflineRoutingInput(connectivity: postReadInput.connectivity, domains: domains,
            liveObservedPublicationId: postReadInput.liveObservedPublicationId, pendingPublicationId: postReadInput.pendingPublicationId,
            activeCatalogPublicationId: postReadInput.activeCatalogPublicationId, isSelectedSubject: postReadInput.isSelectedSubject,
            presence: postReadInput.presence, boardCoverage: coverage
                ?? .init(hasCommittedRow: false, validRowCount: 0, isExhausted: false), topN: postReadInput.topN, pageSize: postReadInput.pageSize)
        switch OfflineRoutingPolicy.route(request, effective) {
        case let .unavailable(issue): return .unavailable(issue)
        case let .summary(notice): return .unavailable(notice.map { .sync($0) } ?? .onlineOnly)
        case let .live(fallback):
            return .fallthroughLive(fallbackPage: fallback == .staleLocal && publicationId != nil && coverage != nil
                ? OfflineRoutingPolicy.offlineFallbackPage(for: request, from: effective) : nil)
        case let .local(stale):
            guard let servedPage, publicationId != nil else { return .unavailable(.sync(.make(surface: surface, reason: .notYetSynced(domain)))) }
            let requested = request.page?.page ?? servedPage
            if servedPage != requested {
                if rereadsLeft > 0 { return .rereadLocal(page: requested, stale: stale) }
                return effective.connectivity == .offline
                    ? .unavailable(.sync(.make(surface: surface, reason: .notYetSynced(domain))))
                    : .fallthroughLive(fallbackPage: nil)
            }
            return .accept(stale: stale)
        case let .localClampedPage(destination, stale):
            guard let servedPage, publicationId != nil else { return .unavailable(.sync(.make(surface: surface, reason: .notYetSynced(domain)))) }
            if servedPage != destination {
                if rereadsLeft > 0 { return .rereadLocal(page: destination, stale: stale) }
                return effective.connectivity == .offline
                    ? .unavailable(.sync(.make(surface: surface, reason: .notYetSynced(domain))))
                    : .fallthroughLive(fallbackPage: nil)
            }
            return .accept(stale: stale)
        }
    }
}
