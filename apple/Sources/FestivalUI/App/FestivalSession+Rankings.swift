import Foundation
import FestivalCore

// MARK: - Rankings reads

extension FestivalSession {
    /// Explicit local-fallback instruction after a pre-live board reconciliation attempt.
    enum LocalBoardFallbackPlan: Equatable {
        /// No pre-live reconciliation ran (for example, router initially selected `.live(.staleLocal)`).
        case deriveFromDecision
        /// Pre-live reconciliation approved stale fallback specifically at `page`.
        case page(Int)
        /// Pre-live reconciliation explicitly prohibited local fallback (e.g. exhausted reread budget or uncovered board).
        case prohibited
    }

    /// One bounded outcome from a reconciled local board read before deciding whether to fall through to live.
    enum LocalBoardAttempt<Payload> {
        case payload(Payload)
        case fallthroughLive(LocalBoardFallbackPlan)
    }

    func resolvedFallback(for route: OfflineRoute, plan: LocalBoardFallbackPlan) -> OfflineRoute.Fallback {
        switch plan {
        case .prohibited:
            return .none
        case .page:
            return .staleLocal
        case .deriveFromDecision:
            switch route {
            case let .live(value): return value
            case .local, .localClampedPage: return .staleLocal
            case .summary, .unavailable: return .none
            }
        }
    }

    func resolvedFallbackPage(
        plan: LocalBoardFallbackPlan,
        request: OfflineReadRequest,
        decision: DataSourceRouter.Decision,
        requestedPage: Int
    ) -> Int? {
        switch plan {
        case .prohibited:
            return nil
        case let .page(page):
            return page
        case .deriveFromDecision:
            return OfflineRoutingPolicy.offlineFallbackPage(for: request, from: decision.input)
                ?? min(max(1, requestedPage), OfflineSyncLimits.maxOfflinePage)
        }
    }

    /// Load a page of the public per-instrument rankings board under the same
    /// observable publication as every other tab.
    ///
    /// - Parameters:
    ///   - instrument: Solo chart being ranked.
    ///   - rankBy: Sort metric.
    ///   - page: One-based page number.
    ///   - pageSize: Rows per page; ten for an overview card or 25 for a full page.
    /// - Returns: Validated rankings rows and publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func rankings(
        instrument: Instrument, rankBy: RankingMetric, page: Int, pageSize: Int = 10
    ) async throws -> RankingsPayload {
        let request = OfflineReadRequest.globalRankings(scope: .instrument(instrument), rankBy: rankBy.rawValue, page: page, pageSize: pageSize)
        let decision = await offlineRoute(request)
        var fallbackPlan: LocalBoardFallbackPlan = .deriveFromDecision
        if case .local = decision.route {
            switch try await reconciledRankings(request, decision, instrument: instrument, rankBy: rankBy, page: page, size: pageSize) {
            case let .payload(result): return result
            case let .fallthroughLive(plan): fallbackPlan = plan
            }
        }
        if case let .localClampedPage(destination, _) = decision.route {
            switch try await reconciledRankings(request, decision, instrument: instrument, rankBy: rankBy, page: destination, size: pageSize) {
            case let .payload(result): return result
            case let .fallthroughLive(plan): fallbackPlan = plan
            }
        }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request)
        let fallback = resolvedFallback(for: decision.route, plan: fallbackPlan)
        var usedLocal = false
        let payload = try await routedLive(fallback: fallback, local: {
            guard let probePage = self.resolvedFallbackPage(plan: fallbackPlan, request: request, decision: decision, requestedPage: page) else { return nil }
            guard case let .payload(local) = try await self.reconciledRankings(
                request, decision, instrument: instrument, rankBy: rankBy, page: probePage, size: pageSize, fallback: true
            ) else { return nil }
            usedLocal = true
            return local
        }) { try await self.client().rankings(instrument: instrument, rankBy: rankBy, page: page, pageSize: pageSize) }
        if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
        return payload
    }

    /// Load a page of one Compete scope's board: an instrument's or a combo's
    /// (`/api/rankings/combo`), under the same observable publication as every other tab.
    ///
    /// - Parameters:
    ///   - scope: The instrument or within-group combo being ranked.
    ///   - rankBy: Sort metric.
    ///   - page: One-based page number.
    ///   - pageSize: Rows per page.
    /// - Returns: Validated rankings rows (combo rows mapped onto the instrument row) and
    ///   publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func rankings(
        scope: RankingScope, rankBy: RankingMetric, page: Int, pageSize: Int = 10
    ) async throws -> RankingsPayload {
        switch scope {
        case let .instrument(instrument):
            return try await rankings(instrument: instrument, rankBy: rankBy, page: page, pageSize: pageSize)
        case let .combo(combo):
            let request = OfflineReadRequest.globalRankings(scope: scope, rankBy: rankBy.rawValue, page: page, pageSize: pageSize)
            let decision = await offlineRoute(request)
            var fallbackPlan: LocalBoardFallbackPlan = .deriveFromDecision
            if case .local = decision.route {
                switch try await reconciledRankings(request, decision, scope: scope, rankBy: rankBy, page: page, size: pageSize) {
                case let .payload(result): return result
                case let .fallthroughLive(plan): fallbackPlan = plan
                }
            }
            if case let .localClampedPage(destination, _) = decision.route {
                switch try await reconciledRankings(request, decision, scope: scope, rankBy: rankBy, page: destination, size: pageSize) {
                case let .payload(result): return result
                case let .fallthroughLive(plan): fallbackPlan = plan
                }
            }
            if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
            try guardOfflineMiss(request)
            let fallback = resolvedFallback(for: decision.route, plan: fallbackPlan)
            var usedLocal = false
            let payload = try await routedLive(fallback: fallback, local: {
                guard let probePage = self.resolvedFallbackPage(plan: fallbackPlan, request: request, decision: decision, requestedPage: page) else { return nil }
                guard case let .payload(local) = try await self.reconciledRankings(
                    request, decision, scope: scope, rankBy: rankBy, page: probePage, size: pageSize, fallback: true
                ) else { return nil }
                usedLocal = true
                return local
            }) { try await self.client().comboRankings(combo: combo, rankBy: rankBy, page: page, pageSize: pageSize) }
            if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
            return payload
        }
    }

    /// Read one account's own row on a scope's board.
    ///
    /// Pure keyless reads (`/api/rankings/{instrument}/{accountId}` or
    /// `/api/rankings/combo/{accountId}`); never the forbidden player-stats GET.
    ///
    /// - Parameters:
    ///   - scope: The instrument or within-group combo.
    ///   - accountId: Validated public account key.
    ///   - rankBy: The board's metric (a combo row carries only this metric's rank).
    /// - Returns: The account's row, or an explicit unranked state.
    /// - Throws: Client configuration, transport, decoding or publication errors.
    func playerRanking(
        scope: RankingScope, accountId: String, rankBy: RankingMetric
    ) async throws -> PlayerInstrumentRankingPayload {
        switch scope {
        case let .instrument(instrument):
            return try await playerInstrumentRanking(instrument: instrument, accountId: accountId)
        case let .combo(combo):
            let request = OfflineReadRequest.playerRankRow(scope: scope, accountId: accountId, rankBy: rankBy.rawValue)
            let decision = await offlineRoute(request)
            if case .local = decision.route,
               let snapshot = try await dataRouter.localPlayerRankWithPublication(scope: scope, metric: rankBy, accountId: accountId) {
                let activeCatalog = await activeCatalogPublicationIdForRouting()
                let actualStale = isLocalRankingPublicationStale(snapshot.publication, activeCatalog: activeCatalog)
                if !actualStale || dataRouter.connectivity == .offline {
                    return .init(ranking: snapshot.ranking, state: .available,
                        publicationId: snapshot.publication, observedPublicationId: snapshot.publication, isStale: actualStale)
                }
            }
            if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
            try guardOfflineMiss(request)
            var usedLocal = false
            let fallback: OfflineRoute.Fallback
            if case .local = decision.route { fallback = .staleLocal } else { fallback = offlineFallback(decision) }
            let payload = try await routedLive(fallback: fallback, local: {
                guard let snapshot = try await self.dataRouter.localPlayerRankWithPublication(
                    scope: scope, metric: rankBy, accountId: accountId
                ) else { return nil }
                usedLocal = true
                return .init(
                    ranking: snapshot.ranking, state: .available,
                    publicationId: snapshot.publication, observedPublicationId: snapshot.publication, isStale: true
                )
            }) { try await self.client().playerComboRanking(
                combo: combo, accountId: accountId, rankBy: rankBy
            ) }
            if !usedLocal {
                if case .unverified = payload.negativeProvenance {} else { try await observe(publicationId: payload.observedPublicationId) }
            }
            return payload
        }
    }

    /// Load a page of the public per-band-size rankings board under the same
    /// observable publication as every other tab.
    ///
    /// - Parameters:
    ///   - bandType: Band size being ranked.
    ///   - rankBy: Sort metric (bands have no Max Score board).
    ///   - page: One-based page number.
    ///   - pageSize: Rows per page; ten for an overview card or 25 for a full page.
    /// - Returns: Validated band rankings rows and publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func bandRankings(
        bandType: BandType, rankBy: BandRankingMetric, page: Int, pageSize: Int = 10
    ) async throws -> BandRankingsPayload {
        let request = OfflineReadRequest.bandRankings(bandType: bandType, comboId: nil, rankBy: rankBy.rawValue, page: page, pageSize: pageSize)
        let decision = await offlineRoute(request)
        var fallbackPlan: LocalBoardFallbackPlan = .deriveFromDecision
        if case .local = decision.route {
            switch try await reconciledBandRankings(request, decision, bandType: bandType, rankBy: rankBy, page: page, size: pageSize) {
            case let .payload(result): return result
            case let .fallthroughLive(plan): fallbackPlan = plan
            }
        }
        if case let .localClampedPage(destination, _) = decision.route {
            switch try await reconciledBandRankings(request, decision, bandType: bandType, rankBy: rankBy, page: destination, size: pageSize) {
            case let .payload(result): return result
            case let .fallthroughLive(plan): fallbackPlan = plan
            }
        }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request)
        let fallback = resolvedFallback(for: decision.route, plan: fallbackPlan)
        var usedLocal = false
        let payload = try await routedLive(fallback: fallback, local: {
            guard let probePage = self.resolvedFallbackPage(plan: fallbackPlan, request: request, decision: decision, requestedPage: page) else { return nil }
            guard case let .payload(local) = try await self.reconciledBandRankings(
                request, decision, bandType: bandType, rankBy: rankBy, page: probePage, size: pageSize, fallback: true
            ) else { return nil }
            usedLocal = true
            return local
        }) { try await self.client().bandRankings(bandType: bandType, rankBy: rankBy, page: page, pageSize: pageSize) }
        if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
        return payload
    }

    private func postReadInput(_ decision: DataSourceRouter.Decision, facts: RankingSnapshotFacts?, offline: Bool) async -> OfflineRoutingInput {
        let activeCatalog = await activeCatalogPublicationIdForRouting()
        var domains = decision.input.domains
        if let existing = domains[.topGlobalLeaderboards] {
            domains[.topGlobalLeaderboards] = .init(enabled: SyncDomainSettings.topGlobalLeaderboards.value(),
                committedPublicationId: facts?.publicationId, soloInstruments: existing.soloInstruments)
        }
        return .init(connectivity: offline ? .offline : dataRouter.connectivity, domains: domains,
            liveObservedPublicationId: publicationId, pendingPublicationId: unresolvedPublicationId, activeCatalogPublicationId: activeCatalog,
            isSelectedSubject: decision.input.isSelectedSubject, presence: decision.input.presence,
            boardCoverage: facts?.coverage(topN: decision.input.topN) ?? .init(hasCommittedRow: false, validRowCount: 0, isExhausted: false),
            topN: decision.input.topN, pageSize: decision.input.pageSize)
    }

    func postReadSongBoardInput(_ decision: DataSourceRouter.Decision, facts: SongBoardSnapshotFacts?, offline: Bool) async -> OfflineRoutingInput {
        let activeCatalog = await activeCatalogPublicationIdForRouting()
        var domains = decision.input.domains
        if let existing = domains[.topSongLeaderboards] {
            domains[.topSongLeaderboards] = .init(enabled: SyncDomainSettings.topSongLeaderboards.value(),
                committedPublicationId: facts?.publicationId, soloInstruments: existing.soloInstruments)
        }
        return .init(connectivity: offline ? .offline : dataRouter.connectivity, domains: domains,
            liveObservedPublicationId: publicationId, pendingPublicationId: unresolvedPublicationId, activeCatalogPublicationId: activeCatalog,
            isSelectedSubject: decision.input.isSelectedSubject, presence: decision.input.presence,
            boardCoverage: facts?.coverage ?? .init(hasCommittedRow: false, validRowCount: 0, isExhausted: false),
            topN: decision.input.topN, pageSize: decision.input.pageSize)
    }

    private func reconciledRankings(_ request: OfflineReadRequest, _ decision: DataSourceRouter.Decision, scope: RankingScope? = nil,
        instrument: Instrument? = nil, rankBy: RankingMetric, page: Int, size: Int, fallback: Bool = false) async throws -> LocalBoardAttempt<RankingsPayload> {
        let scope = scope ?? .instrument(instrument ?? .lead)
        var page = page
        var remaining = 1
        while true {
            let local = try await dataRouter.localRankingsWithPublication(scope: scope, metric: rankBy, page: page, size: size, capTotalToLocal: fallback)
            let facts = local?.facts
            let action = RankingSnapshotReconciliation.reconcile(request: request, postReadInput: await postReadInput(decision, facts: facts, offline: fallback),
                facts: facts, rereadsLeft: remaining)
            switch action {
            case let .accept(stale):
                guard let local else { return .fallthroughLive(.prohibited) }
                return .payload(.init(page: page, rankings: local.response, publicationId: local.publication, observedPublicationId: local.publication, isStale: fallback || stale))
            case let .rereadLocal(destination, _):
                guard remaining > 0 else { return .fallthroughLive(.prohibited) }
                remaining -= 1; page = destination
            case let .fallthroughLive(fallbackPage):
                return .fallthroughLive(fallbackPage.map(LocalBoardFallbackPlan.page) ?? .prohibited)
            case let .unavailable(issue):
                if fallback { return .fallthroughLive(.prohibited) }
                if dataRouter.connectivity == .offline { throw OfflineRoutingError.unavailable(issue) }
                return .fallthroughLive(.prohibited)
            }
        }
    }

    private func reconciledBandRankings(_ request: OfflineReadRequest, _ decision: DataSourceRouter.Decision, bandType: BandType,
        rankBy: BandRankingMetric, page: Int, size: Int, fallback: Bool = false) async throws -> LocalBoardAttempt<BandRankingsPayload> {
        var page = page
        var remaining = 1
        while true {
            let local = try await dataRouter.localBandRankingsWithPublication(bandType: bandType, metric: rankBy, page: page, size: size, capTotalToLocal: fallback)
            let facts = local?.facts
            let action = RankingSnapshotReconciliation.reconcile(request: request, postReadInput: await postReadInput(decision, facts: facts, offline: fallback),
                facts: facts, rereadsLeft: remaining)
            switch action {
            case let .accept(stale):
                guard let local else { return .fallthroughLive(.prohibited) }
                return .payload(.init(page: page, rankings: local.response, publicationId: local.publication, observedPublicationId: local.publication, isStale: fallback || stale))
            case let .rereadLocal(destination, _):
                guard remaining > 0 else { return .fallthroughLive(.prohibited) }
                remaining -= 1; page = destination
            case let .fallthroughLive(fallbackPage):
                return .fallthroughLive(fallbackPage.map(LocalBoardFallbackPlan.page) ?? .prohibited)
            case let .unavailable(issue):
                if fallback { return .fallthroughLive(.prohibited) }
                if dataRouter.connectivity == .offline { throw OfflineRoutingError.unavailable(issue) }
                return .fallthroughLive(.prohibited)
            }
        }
    }
}
