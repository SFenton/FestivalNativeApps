import Foundation
import FestivalCore

// MARK: - Bands reads

extension FestivalSession {
    /// Load a page of a player's bands under the same observed publication as
    /// every other tab.
    ///
    /// - Parameters:
    ///   - accountId: Public Epic account ID whose bands to list.
    ///   - group: Segmented-control filter (all/duos/trios/quads).
    ///   - page: One-based page number.
    ///   - pageSize: Rows per page.
    /// - Returns: Validated band rows and publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func playerBands(
        accountId: String, group: PlayerBandGroup, page: Int, pageSize: Int = 25
    ) async throws -> PlayerBandListPayload {
        let selected = selectedPlayer?.accountId == accountId
        let request = OfflineReadRequest.playerBands(accountId: accountId)
        let decision = await offlineRoute(request, selected: selected)
        if case let .local(stale) = decision.route, let publication = decision.publicationId,
           let list = try await dataRouter.selectedPlayerBands(accountId, group: group, page: page, size: pageSize) {
            return .init(page: page, list: list, publicationId: publication, observedPublicationId: publication, isStale: stale)
        }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request, selected: selected)
        var usedLocal = false
        let payload = try await routedLive(fallback: offlineFallback(decision), local: {
            guard let publication = decision.publicationId,
                  let list = try await self.dataRouter.selectedPlayerBands(accountId, group: group, page: page, size: pageSize) else { return nil }
            usedLocal = true
            return .init(page: page, list: list, publicationId: publication, observedPublicationId: publication, isStale: true)
        }) { try await self.client().playerBands(
            accountId: accountId, group: group, page: page, pageSize: pageSize
        ) }
        if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
        return payload
    }

    /// Load the profile page's bands preview: the first ``PlayerBandsPreview/previewCount``
    /// Duos, Trios and Quads, read in parallel from the keyless player-bands list
    /// (never player stats, whose GET may store tiers).
    ///
    /// - Parameter accountId: Public Epic account ID whose bands to preview.
    /// - Returns: All three groups, each trimmed to the preview size with its total.
    /// - Throws: The first group's client configuration, transport, decoding or
    ///   validation failure.
    func playerBandsPreview(accountId: String) async throws -> PlayerBandsPreview {
        let size = PlayerBandsPreview.previewCount
        async let duos = playerBands(accountId: accountId, group: .duos, page: 1, pageSize: size)
        async let trios = playerBands(accountId: accountId, group: .trios, page: 1, pageSize: size)
        async let quads = playerBands(accountId: accountId, group: .quads, page: 1, pageSize: size)
        let pages = try await [duos, trios, quads]
        return PlayerBandsPreview(responses: [.duos: pages[0].list, .trios: pages[1].list, .quads: pages[2].list])
    }

    /// Load one band's public ranking row by its `bandType`/`teamKey`.
    ///
    /// - Parameters:
    ///   - bandType: Band size the team belongs to.
    ///   - teamKey: Stable member-account-id roster key.
    ///   - combo: Optional instrument-combo filter.
    /// - Returns: The team's full ranking row and publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func bandProfile(
        bandType: BandType, teamKey: String, combo: String? = nil
    ) async throws -> BandDetailPayload {
        let bandId = await dataRouter.bandId(bandType: bandType, teamKey: teamKey) ?? ""
        let selected = selectedBand?.teamKey == teamKey
        let request = OfflineReadRequest.bandProfile(bandId: bandId, bandType: bandType, teamKey: teamKey)
        let decision = await offlineRoute(request, selected: selected)
        if case let .local(stale) = decision.route, let publication = decision.publicationId,
           let detail = try await dataRouter.selectedBandProfile(bandId, combo: combo) {
            return .init(detail: detail.detail, totalRankedTeams: detail.totalRankedTeams, publicationId: publication, observedPublicationId: publication, isStale: stale)
        }
        if case let .summary(notice) = decision.route {
            if let summary = await dataRouter.bandSummary(bandId),
               let publication = await dataRouter.summaryPublication("") {
                return .init(detail: BandDetail(summary: summary), publicationId: publication, observedPublicationId: publication, isStale: false, isSummary: true)
            }
            if dataRouter.connectivity == .offline {
                throw OfflineRoutingError.unavailable(notice.map { .sync($0) } ?? .onlineOnly)
            }
        }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request, selected: selected)
        let fallback: OfflineRoute.Fallback
        if case let .live(value) = decision.route { fallback = value } else { fallback = .none }
        var usedLocal = false
        let payload = try await routedLive(fallback: fallback, local: {
            if fallback == .staleLocal, let publication = decision.publicationId,
               let detail = try await self.dataRouter.selectedBandProfile(bandId, combo: combo) {
                usedLocal = true
                return .init(detail: detail.detail, totalRankedTeams: detail.totalRankedTeams, publicationId: publication,
                    observedPublicationId: publication, isStale: true)
            }
            guard let summary = await self.dataRouter.bandSummary(bandId),
                  let publication = await self.dataRouter.summaryPublication("") else { return nil }
            usedLocal = true
            return BandDetailPayload(
                detail: BandDetail(summary: summary), publicationId: publication,
                observedPublicationId: publication, isStale: fallback == .staleLocal, isSummary: true
            )
        }) { try await self.client().bandProfile(bandType: bandType, teamKey: teamKey, combo: combo) }
        if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
        return payload
    }

    /// Load a band's recent daily rank history.
    ///
    /// - Parameters:
    ///   - bandType: Band size the team belongs to.
    ///   - teamKey: Stable member-account-id roster key.
    ///   - combo: Optional instrument-combo filter.
    ///   - days: History window, 1 to 3650 days.
    /// - Returns: Validated history rows and publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func bandRankHistory(
        bandType: BandType, teamKey: String, combo: String? = nil, days: Int = 30
    ) async throws -> BandRankHistoryPayload {
        let bandId = await dataRouter.bandId(bandType: bandType, teamKey: teamKey) ?? ""
        let selected = selectedBand?.teamKey == teamKey
        let request = OfflineReadRequest.bandRankHistory(bandId: bandId)
        let decision = await offlineRoute(request, selected: selected)
        if case let .local(stale) = decision.route, let publication = decision.publicationId,
           let response = try await dataRouter.selectedBandHistory(bandId, combo: combo, days: days) {
            return .init(response: response, publicationId: publication, observedPublicationId: publication, isStale: stale)
        }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request, selected: selected)
        var usedLocal = false
        let payload = try await routedLive(fallback: offlineFallback(decision), local: {
            guard let publication = decision.publicationId,
                  let response = try await self.dataRouter.selectedBandHistory(bandId, combo: combo, days: days) else { return nil }
            usedLocal = true
            return .init(response: response, publicationId: publication, observedPublicationId: publication, isStale: true)
        }) { try await self.client().bandRankHistory(
            bandType: bandType, teamKey: teamKey, combo: combo, days: days
        ) }
        if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
        return payload
    }

    /// Load a band's best- and worst-performing songs.
    ///
    /// - Parameters:
    ///   - bandType: Band size the team belongs to.
    ///   - teamKey: Stable member-account-id roster key.
    ///   - combo: Optional instrument-combo filter.
    ///   - limit: Rows per extreme, 1 to 20.
    /// - Returns: Validated best/worst rows and publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func bandSongExtremes(
        bandType: BandType, teamKey: String, combo: String? = nil, limit: Int = 5
    ) async throws -> BandSongExtremesPayload {
        let bandId = await dataRouter.bandId(bandType: bandType, teamKey: teamKey) ?? ""
        let selected = selectedBand?.teamKey == teamKey
        let request = OfflineReadRequest.bandSongExtremes(bandId: bandId)
        let decision = await offlineRoute(request, selected: selected)
        if case let .local(stale) = decision.route, let publication = decision.publicationId,
           let response = try await dataRouter.selectedBandExtremes(bandId, combo: combo, limit: limit) {
            return .init(response: response, publicationId: publication, observedPublicationId: publication, isStale: stale)
        }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request, selected: selected)
        var usedLocal = false
        let payload = try await routedLive(fallback: offlineFallback(decision), local: {
            guard let publication = decision.publicationId,
                  let response = try await self.dataRouter.selectedBandExtremes(bandId, combo: combo, limit: limit) else { return nil }
            usedLocal = true
            return .init(response: response, publicationId: publication, observedPublicationId: publication, isStale: true)
        }) { try await self.client().bandSongExtremes(
            bandType: bandType, teamKey: teamKey, combo: combo, limit: limit
        ) }
        if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
        return payload
    }

    /// Load a page of a song's band leaderboard for one band size.
    ///
    /// - Parameters:
    ///   - songId: Catalog identifier for the requested song.
    ///   - bandType: Band size to rank.
    ///   - page: One-based page number.
    ///   - pageSize: Rows per page.
    ///   - combo: Optional instrument-combo filter.
    ///   - accountId: Selected player for the `accountId` footer query, if any.
    /// - Returns: Validated band score rows and publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func songBandLeaderboard(
        songId: String, bandType: BandType, page: Int, pageSize: Int = 25, combo: String? = nil,
        accountId: String? = nil
    ) async throws -> SongBandLeaderboardPayload {
        #if os(iOS)
        let request = OfflineReadRequest.songBandBoard(songId: songId, bandType: bandType, combo: combo, page: page, pageSize: pageSize)
        let decision = await offlineRoute(request)
        var fallbackPlan: LocalBoardFallbackPlan = .deriveFromDecision
        if case .local = decision.route {
            switch try await reconciledSongBandBoard(request, decision, songId: songId, bandType: bandType, combo: combo, page: page, size: pageSize, accountId: accountId) {
            case let .payload(result): return result
            case let .fallthroughLive(plan): fallbackPlan = plan
            }
        }
        if case let .localClampedPage(destination, _) = decision.route {
            switch try await reconciledSongBandBoard(request, decision, songId: songId, bandType: bandType, combo: combo, page: destination, size: pageSize, accountId: accountId) {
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
            guard case let .payload(local) = try await self.reconciledSongBandBoard(
                request, decision, songId: songId, bandType: bandType, combo: combo, page: probePage, size: pageSize, accountId: accountId, fallback: true
            ) else { return nil }
            usedLocal = true
            return local
        }) { try await self.client().songBandLeaderboard(
            songId: songId, bandType: bandType, page: page, pageSize: pageSize, combo: combo,
            accountId: accountId
        ) }
        if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
        return payload
        #else
        let payload = try await client().songBandLeaderboard(
            songId: songId, bandType: bandType, page: page, pageSize: pageSize, combo: combo,
            accountId: accountId
        )
        try await observe(publicationId: payload.observedPublicationId)
        return payload
        #endif
    }

    #if os(iOS)
    private func reconciledSongBandBoard(
        _ request: OfflineReadRequest, _ decision: DataSourceRouter.Decision,
        songId: String, bandType: BandType, combo: String?, page: Int, size: Int,
        accountId: String?, fallback: Bool = false
    ) async throws -> LocalBoardAttempt<SongBandLeaderboardPayload> {
        var page = page
        var remaining = 1
        let hasSelectedAccount = accountId.map { !$0.isEmpty } ?? false
        while true {
            let local = try await dataRouter.bandBoard(songId: songId, bandType: bandType, comboId: combo, page: page, size: size, accountId: accountId)
            let facts = local.flatMap { board in
                board.publicationId.map { SongBoardSnapshotFacts(publicationId: $0, coverage: board.coverage, servedPage: page, pageSize: size) }
            }
            let action = RankingSnapshotReconciliation.reconcileSongBoard(
                request: request,
                postReadInput: await postReadSongBoardInput(decision, facts: facts, offline: fallback),
                facts: facts,
                rereadsLeft: remaining
            )
            switch action {
            case let .accept(stale):
                guard let local, let publication = local.publicationId else { return .fallthroughLive(.prohibited) }
                // Online, a non-exhausted top-N local board cannot prove whether the selected player
                // has an appended band beyond top-N; route live first while allowing stale fallback.
                if !fallback, dataRouter.connectivity == .online, hasSelectedAccount,
                   local.response.selectedPlayerEntry == nil, !local.coverage.isExhausted {
                    return .fallthroughLive(.page(page))
                }
                return .payload(.init(
                    page: page, leaderboard: local.response,
                    publicationId: publication, observedPublicationId: publication, isStale: fallback || stale
                ))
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
    #endif

    /// Read Song Detail's Duos/Trios/Quads previews in one public request.
    ///
    /// - Parameters:
    ///   - songId: Song shown on Song Detail.
    ///   - accountId: Selected player for the `accountId` highlight query, if any.
    /// - Returns: Validated previews and publication provenance.
    /// - Throws: Client configuration, transport, decoding or validation failures.
    func songBandLeaderboards(songId: String, accountId: String?) async throws -> SongBandLeaderboardsPayload {
        #if os(iOS)
        let decisions = await withTaskGroup(of: (BandType, DataSourceRouter.Decision).self) { group in
            for band in BandType.allCases { group.addTask { (band, await self.offlineRoute(.songBandBoard(songId: songId, bandType: band, page: 1, pageSize: 10))) } }
            var values: [BandType: DataSourceRouter.Decision] = [:]
            for await (band, decision) in group { values[band] = decision }
            return values
        }
        if decisions.values.allSatisfy({ if case .local = $0.route { return true }; return false }),
           let payload = try await reconciledCombinedSongBandPreviews(songId: songId, accountId: accountId, decisions: decisions, fallback: false) {
            return payload
        }
        if let issue = decisions.values.compactMap({ if case let .unavailable(issue) = $0.route { return issue }; return nil }).first { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(.songBandBoard(songId: songId, bandType: .duets, page: 1, pageSize: 10))
        let allowsStaleFallback = decisions.values.allSatisfy {
            switch $0.route {
            case .local, .live(.staleLocal): true
            default: false
            }
        }
        var usedLocal = false
        let payload = try await routedLive(fallback: allowsStaleFallback ? .staleLocal : .none, local: {
            guard let local = try await self.reconciledCombinedSongBandPreviews(
                songId: songId, accountId: accountId, decisions: decisions, fallback: true
            ) else { return nil }
            usedLocal = true
            return local
        }) { try await self.client().songBandLeaderboards(songId: songId, accountId: accountId) }
        if !usedLocal { try await observe(publicationId: payload.observedPublicationId) }
        return payload
        #else
        let payload = try await client().songBandLeaderboards(songId: songId, accountId: accountId)
        try await observe(publicationId: payload.observedPublicationId)
        return payload
        #endif
    }

    #if os(iOS)
    private func reconciledCombinedSongBandPreviews(
        songId: String,
        accountId: String?,
        decisions: [BandType: DataSourceRouter.Decision],
        fallback: Bool
    ) async throws -> SongBandLeaderboardsPayload? {
        var previews: [BandType: SongBandLeaderboardPreview] = [:]
        var publications = Set<Int>()
        var showTotalsFlags: [Bool] = []
        var anyStale = fallback
        let hasSelectedAccount = accountId.map { !$0.isEmpty } ?? false
        for band in BandType.allCases {
            guard let decision = decisions[band] else { return nil }
            let request = OfflineReadRequest.songBandBoard(songId: songId, bandType: band, page: 1, pageSize: 10)
            let local = try await dataRouter.bandBoard(songId: songId, bandType: band, page: 1, size: 10, accountId: accountId)
            let facts = local.flatMap { board in
                board.publicationId.map { SongBoardSnapshotFacts(publicationId: $0, coverage: board.coverage, servedPage: 1, pageSize: 10) }
            }
            let action = RankingSnapshotReconciliation.reconcileSongBoard(
                request: request,
                postReadInput: await postReadSongBoardInput(decision, facts: facts, offline: fallback),
                facts: facts,
                rereadsLeft: 0
            )
            switch action {
            case let .accept(stale):
                guard let local, let pub = local.publicationId else { return nil }
                if !fallback, dataRouter.connectivity == .online, hasSelectedAccount,
                   local.response.selectedPlayerEntry == nil, !local.coverage.isExhausted {
                    return nil
                }
                publications.insert(pub)
                anyStale = anyStale || stale
                if let show = local.response.showLeaderboardEntryTotals {
                    showTotalsFlags.append(show)
                }
                previews[band] = .init(
                    bandType: band.rawValue,
                    totalEntries: local.response.totalEntries,
                    entries: local.response.entries,
                    selectedPlayerEntry: local.response.selectedPlayerEntry
                )
            case .rereadLocal, .fallthroughLive:
                return nil
            case let .unavailable(issue):
                if !fallback, dataRouter.connectivity == .offline { throw OfflineRoutingError.unavailable(issue) }
                return nil
            }
        }
        guard previews.count == BandType.allCases.count, publications.count == 1, let publication = publications.first else {
            return nil
        }
        let showTotals: Bool? = showTotalsFlags.isEmpty ? nil : showTotalsFlags.allSatisfy { $0 }
        return .init(
            response: SongBandLeaderboardsResponse(
                songId: songId,
                showLeaderboardEntryTotals: showTotals,
                bands: BandType.allCases.compactMap { previews[$0] }
            ),
            publicationId: publication, observedPublicationId: publication, isStale: anyStale
        )
    }
    #endif
}
