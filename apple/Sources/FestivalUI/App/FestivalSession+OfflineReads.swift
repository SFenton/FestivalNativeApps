import Foundation
import FestivalCore
import Observation

extension FestivalSession {
    /// The single WS-5 connectivity source feeds the sole WS-7 offline token.
    func startRoutingConnectivity() {
        dataRouter.setPublisher { [weak self] in self?.bumpSyncRevisions([.offlineData]) }
        dataRouter.updateConnectivity(syncActivity.connectivity)
        observeRoutingConnectivity()
    }

    private func observeRoutingConnectivity() {
        withObservationTracking { _ = syncActivity.connectivity } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.dataRouter.updateConnectivity(self.syncActivity.connectivity)
                self.observeRoutingConnectivity()
            }
        }
    }

    /// Active committed catalogue publication used for cold-launch offline provenance checks.
    func activeCatalogPublicationIdForRouting() async -> Int? {
        if let live = committedCatalog, !live.isStale {
            return live.observedPublicationId
        }
        let diskPub = await songsStore.snapshot().publicationId
        return (diskPub > 0 ? diskPub : nil) ?? committedCatalog?.observedPublicationId
    }

    /// Online HTTP is the only caller allowed to advance the live publication.
    func offlineRoute(_ request: OfflineReadRequest, selected: Bool = false) async -> DataSourceRouter.Decision {
        let catalog = await activeCatalogPublicationIdForRouting()
        return await dataRouter.route(request, input: .init(connectivity: dataRouter.connectivity,
            liveObservedPublicationId: publicationId, pendingPublicationId: unresolvedPublicationId,
            activeCatalogPublicationId: catalog, isSelectedSubject: selected))
    }

    /// The explicit fallback policy carried by a live routing decision.
    func offlineFallback(_ decision: DataSourceRouter.Decision) -> OfflineRoute.Fallback {
        if case let .live(fallback) = decision.route { return fallback }
        return .none
    }

    /// Cold stale Songs may serve a transport failure without observing a publication.
    func offlineCatalogFallback(_ decision: DataSourceRouter.Decision, staleCommitted: Bool) -> OfflineRoute.Fallback {
        if staleCommitted, case .local(stale: true) = decision.route { return .staleLocal }
        return offlineFallback(decision)
    }

    /// Resolve a band from a safe team lookup before routing its selected pack.
    func resolvedBandId(_ bandId: String, bandType: BandType, teamKey: String) async -> String {
        if !bandId.isEmpty { return bandId }
        if let stored = await dataRouter.bandId(bandType: bandType, teamKey: teamKey), !stored.isEmpty {
            return stored
        }
        return OfflineBandIdentity.createBandId(bandType: bandType.rawValue, teamKey: teamKey)
    }

    /// Reads one selected score index and its subject publication from one atomic SQLite snapshot,
    /// without observing a live ID.
    func localSelectedPlayerScores(accountId: String) async -> (scores: [PlayerScore], publication: Int)? {
        await dataRouter.playerScoresWithPublication(accountId)
    }

    /// Enforces all online-only requests at the router seam.
    func requireOnline(_ request: OfflineReadRequest) throws {
        if case .unavailable(let issue) = OfflineRoutingPolicy.route(request, .init(connectivity: dataRouter.connectivity)) {
            throw OfflineRoutingError.unavailable(issue)
        }
    }

    /// Guarantees an offline local or summary miss never silently falls through to HTTP.
    func guardOfflineMiss(_ request: OfflineReadRequest, selected: Bool = false) throws {
        guard dataRouter.connectivity == .offline else { return }
        if let domain = request.domain(isSelectedSubject: selected),
           let surface = request.surface(isSelectedSubject: selected) {
            throw OfflineRoutingError.unavailable(.sync(.make(surface: surface, reason: .notYetSynced(domain))))
        }
        throw OfflineRoutingError.unavailable(.onlineOnly)
    }

    /// Record transport-only reachability without introducing a second connectivity source.
    func routedLive<Value: Sendable>(_ work: () async throws -> Value) async throws -> Value {
        do {
            let value = try await work()
            dataRouter.successfulRead()
            return value
        } catch {
            dataRouter.transportFailed(error)
            throw error
        }
    }

    /// Fallback is reserved for transport errors; service 4xx/5xx never becomes local success.
    func routedLive<Value: Sendable>(
        fallback: OfflineRoute.Fallback, local: () async throws -> Value?, work: () async throws -> Value
    ) async throws -> Value {
        do { return try await routedLive(work) }
        catch let error as URLError {
            guard fallback != .none, error.code != .cancelled else { throw error }
            if let value = try await local() { return value }
            throw error
        }
    }
}

