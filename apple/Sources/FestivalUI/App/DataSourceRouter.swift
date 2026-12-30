import Foundation
import FestivalCore

/// The single connectivity and committed-read boundary shared by Apple surfaces.
@MainActor
final class DataSourceRouter {
    struct Decision {
        let route: OfflineRoute
        let publicationId: Int?
        let input: OfflineRoutingInput
    }

    private let source: any OfflineReadSource
    let syncSettingsStorage: UserDefaults
    private let clock: @MainActor () -> Date
    private var publish: @MainActor () -> Void
    private var observed: SyncConnectivityState = .unknown
    private var effective: SyncConnectivityState = .unknown
    private var unreachableAt: Date?
    private var settleTask: Task<Void, Never>?
    private var settleGeneration = 0
    private var settleInterval: Duration
    private let latchDuration: Duration
    private var latchTask: Task<Void, Never>?
    private var latchGeneration = 0
    private var latchDurationSeconds: TimeInterval {
        let parts = latchDuration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1_000_000_000_000_000_000
    }

    init(source: any OfflineReadSource,
         syncSettingsStorage: UserDefaults = .standard,
         clock: @escaping @MainActor () -> Date = Date.init,
         settleInterval: Duration = .milliseconds(250),
         latchDuration: Duration = .seconds(30),
         publish: @escaping @MainActor () -> Void = {}) {
        self.source = source
        self.syncSettingsStorage = syncSettingsStorage
        self.clock = clock
        self.settleInterval = settleInterval
        self.latchDuration = latchDuration
        self.publish = publish
    }

    var connectivity: SyncConnectivityState {
        if let unreachableAt, clock().timeIntervalSince(unreachableAt) >= latchDurationSeconds {
            clearLatch()
            publish()
        }
        return unreachableAt == nil ? effective : .offline
    }

    deinit { latchTask?.cancel(); settleTask?.cancel() }

    func setPublisher(_ publish: @escaping @MainActor () -> Void) { self.publish = publish }

    /// Online settling only delays a reconnect; offline applies immediately.
    func updateConnectivity(_ next: SyncConnectivityState) {
        let wasLatched = unreachableAt != nil
        if wasLatched { clearLatch() }
        guard observed != next else {
            if wasLatched, next != .offline { setEffective(next); publish() }
            return
        }
        observed = next
        settleGeneration += 1
        settleTask?.cancel()
        settleTask = nil
        if next != .offline, effective == .offline {
            let generation = settleGeneration
            let interval = settleInterval
            settleTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: interval)
                guard let self, !Task.isCancelled, self.settleGeneration == generation else { return }
                self.setEffective(next)
            }
        } else {
            setEffective(next)
            if wasLatched, next != .offline { publish() }
        }
    }

    /// Only genuine transport failures latch; a timeout never changes routing.
    func transportFailed(_ error: any Error) {
        guard let url = error as? URLError else { return }
        switch url.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            if unreachableAt == nil {
                unreachableAt = clock()
                let generation = latchGeneration
                let duration = latchDuration
                latchTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: duration)
                    guard let self, !Task.isCancelled, self.latchGeneration == generation,
                          self.unreachableAt != nil else { return }
                    if self.clock().timeIntervalSince(self.unreachableAt!) < self.latchDurationSeconds {
                        self.scheduleLatchExpiry()
                        return
                    }
                    self.clearLatch()
                    self.publish()
                }
                publish()
            }
        default: break
        }
    }

    func successfulRead() {
        let wasOffline = connectivity == .offline
        cancelSettling()
        clearLatch()
        if observed != .offline {
            effective = observed
        }
        if wasOffline, connectivity != .offline { publish() }
    }

    /// Retry and pull-to-refresh explicitly bypass the latch.
    func retry() {
        let wasOffline = connectivity == .offline
        clearLatch()
        cancelSettling()
        if observed != .offline {
            effective = observed
        }
        if wasOffline, connectivity != .offline { publish() }
    }

    private func clearLatch() {
        latchGeneration += 1
        latchTask?.cancel()
        latchTask = nil
        unreachableAt = nil
    }

    private func cancelSettling() {
        settleGeneration += 1
        settleTask?.cancel()
        settleTask = nil
    }

    private func scheduleLatchExpiry() {
        guard let date = unreachableAt else { return }
        let remaining = max(0, latchDurationSeconds - clock().timeIntervalSince(date))
        let generation = latchGeneration
        latchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard let self, !Task.isCancelled, self.latchGeneration == generation,
                  self.unreachableAt != nil else { return }
            if self.clock().timeIntervalSince(date) < self.latchDurationSeconds {
                self.scheduleLatchExpiry()
                return
            }
            self.clearLatch()
            self.publish()
        }
    }

    private func setEffective(_ state: SyncConnectivityState) {
        guard effective != state else { return }
        effective = state
        publish()
    }

    /// Resolve coverage and profile presence from one committed SQLite snapshot.
    func route(_ request: OfflineReadRequest, input: OfflineRoutingInput) async -> Decision {
        let domain = request.domain(isSelectedSubject: input.isSelectedSubject)
        let available = (try? await read { try $0.domainCoverage() }) ?? OfflineCoverageSnapshot()
        var domains = input.domains
        for key in SyncDomainID.allCases where key != .albumArt {
            if input.domains[key] != nil { continue }
            let enabled = key == .songs || SyncDomainSettings.setting(for: key)?.value(in: syncSettingsStorage) == true
            let committed = key == .songs ? input.activeCatalogPublicationId : committedPublication(available, domain: key)
            let charts = key == .topSongLeaderboards && SyncDomainSettings.selectedInstrumentsOnly.value(in: syncSettingsStorage)
                ? FestivalLaunchResets.visibleInstruments() : nil
            domains[key] = .init(enabled: enabled, committedPublicationId: committed, soloInstruments: charts)
        }
        var presence = input.presence
        var resolvedBandId: String?
        if case let .bandProfile(id, type, team) = request, id.isEmpty,
           let type, let team, !team.isEmpty {
            resolvedBandId = await bandId(bandType: type, teamKey: team)
            if resolvedBandId?.isEmpty != false {
                resolvedBandId = OfflineBandIdentity.createBandId(bandType: type.rawValue, teamKey: team)
            }
        }
        let effectiveRequest: OfflineReadRequest
        if let resolvedBandId, case let .bandProfile(_, type, team) = request {
            effectiveRequest = .bandProfile(bandId: resolvedBandId, bandType: type, teamKey: team)
        } else { effectiveRequest = request }
        if case let .selectedPlayerScores(id) = request { presence = await playerPresence(id, artifacts: request.requiredArtifacts) }
        if case let .selectedBandScores(id) = request { presence = await bandPresence(id, artifacts: request.requiredArtifacts) }
        if case let .suggestions(.player(id)) = request {
            presence = await playerPresence(id, artifacts: request.requiredArtifacts)
            domains[.selectedProfileScores] = .init(enabled: domains[.selectedProfileScores]?.enabled ?? false,
                committedPublicationId: await subjectPublication("p:\(id)"))
        }
        if case let .suggestions(.band(id)) = request {
            presence = await bandPresence(id, artifacts: request.requiredArtifacts)
            domains[.selectedProfileScores] = .init(enabled: domains[.selectedProfileScores]?.enabled ?? false,
                committedPublicationId: await subjectPublication("b:\(id)"))
        }
        if case let .selectedPlayerScores(id) = request, let publication = await subjectPublication("p:\(id)") {
            domains[.selectedProfileScores] = .init(enabled: domains[.selectedProfileScores]?.enabled ?? false, committedPublicationId: publication)
        }
        if case let .selectedBandScores(id) = request, let publication = await subjectPublication("b:\(id)") {
            domains[.selectedProfileScores] = .init(enabled: domains[.selectedProfileScores]?.enabled ?? false, committedPublicationId: publication)
        }
        if effectiveRequest.isProfile || effectiveRequest.isProfileDetail {
            if case let .playerProfile(id) = effectiveRequest { presence = await playerPresence(id, artifacts: request.requiredArtifacts) }
            if case let .selectedPlayerRanking(id) = effectiveRequest { presence = await playerPresence(id, artifacts: request.requiredArtifacts) }
            if case let .playerRankHistory(id) = effectiveRequest { presence = await playerPresence(id, artifacts: request.requiredArtifacts) }
            if case let .playerScoreHistory(id, _, _) = effectiveRequest { presence = await playerPresence(id, artifacts: request.requiredArtifacts) }
            if case let .playerBands(id) = effectiveRequest { presence = await playerPresence(id, artifacts: request.requiredArtifacts) }
            if case let .notifications(id) = effectiveRequest { presence = await playerPresence(id, artifacts: request.requiredArtifacts) }
            if case let .bandProfile(id, _, _) = effectiveRequest { presence = await bandPresence(id, artifacts: request.requiredArtifacts) }
            if case let .bandRankHistory(id) = effectiveRequest { presence = await bandPresence(id, artifacts: request.requiredArtifacts) }
            if case let .bandSongExtremes(id) = effectiveRequest { presence = await bandPresence(id, artifacts: request.requiredArtifacts) }
            if case let .bandSongRows(id, _) = effectiveRequest { presence = await bandPresence(id, artifacts: request.requiredArtifacts) }
        }
        if effectiveRequest.isProfile || effectiveRequest.isProfileDetail {
            let key: String?
            switch effectiveRequest {
            case let .playerProfile(id), let .selectedPlayerRanking(id), let .playerRankHistory(id), let .playerScoreHistory(id, _, _), let .playerBands(id), let .notifications(id): key = "p:\(id)"
            case let .bandProfile(id, _, _), let .bandRankHistory(id), let .bandSongExtremes(id), let .bandSongRows(id, _): key = "b:\(id)"
            default: key = nil
            }
            if let key, let publication = await subjectPublication(key) {
                domains[.selectedProfileScores] = .init(enabled: domains[.selectedProfileScores]?.enabled ?? false, committedPublicationId: publication)
            } else if case let .notifications(id) = effectiveRequest,
                      let cached = try? await read({ try $0.playerNotifications(accountId: id) }) {
                let pub = cached.publicationId ?? domains[.selectedProfileScores]?.committedPublicationId ?? domains[.songs]?.committedPublicationId ?? 0
                domains[.selectedProfileScores] = .init(enabled: domains[.selectedProfileScores]?.enabled ?? false, committedPublicationId: pub)
            }
        }
        switch request {
        case let .rivals(id), let .rivalsLeaderboard(id), let .rivalDetail(id, _), let .rivalry(id, _):
            presence = await playerPresence(id, artifacts: request.requiredArtifacts)
            if let publication = await subjectPublication("p:\(id)") {
                domains[.selectedProfileRivals] = .init(enabled: domains[.selectedProfileRivals]?.enabled ?? false, committedPublicationId: publication)
            }
        default: break
        }
        var board = input.boardCoverage
        if let page = request.page {
            board = await boardCoverage(request, page: page.page, size: page.size)
        }
        let resolved = OfflineRoutingInput(connectivity: connectivity, domains: domains,
            liveObservedPublicationId: input.liveObservedPublicationId, pendingPublicationId: input.pendingPublicationId,
            activeCatalogPublicationId: input.activeCatalogPublicationId, isSelectedSubject: input.isSelectedSubject,
            presence: presence, boardCoverage: board, topN: input.topN, pageSize: input.pageSize)
        let publication: Int?
        if case .suggestions = effectiveRequest { publication = domains[.selectedProfileScores]?.committedPublicationId }
        else { publication = domain.flatMap { domains[$0]?.committedPublicationId } }
        return .init(route: OfflineRoutingPolicy.route(effectiveRequest, resolved), publicationId: publication, input: resolved)
    }

    func playerPresence(_ accountId: String, artifacts: Set<String> = []) async -> OfflineEntityPresence {
        (try? await read { try $0.playerPresence(accountId: accountId, requiredArtifacts: artifacts) }) ?? .absent
    }

    func bandPresence(_ bandId: String, artifacts: Set<String> = []) async -> OfflineEntityPresence {
        (try? await read { try $0.bandPresence(bandId: bandId, requiredArtifacts: artifacts) }) ?? .absent
    }

    func allowsProfile(_ accountId: String) async -> Bool {
        ProfileLinkCapabilities.allowsProfile(presence: await playerPresence(accountId), connectivity: connectivity)
    }

    func allowsBand(_ bandId: String) async -> Bool {
        ProfileLinkCapabilities.allowsProfile(presence: await bandPresence(bandId), connectivity: connectivity)
    }

    /// The requested page is gated only when it lies beyond the committed offline boundary.
    func allowsPage(_ page: Int) -> Bool {
        connectivity != .offline || page <= OfflineSyncLimits.maxOfflinePage
    }

    /// A spotlight jump preserves its own action when its rank's page is locally reachable.
    func allowsSpotlight(rank: Int) -> Bool {
        allowsPage(LeaderboardPaging.page(forRank: rank, pageSize: OfflineSyncLimits.leaderboardPageSize))
    }

    /// Resolves committed global-ranking shards for a player profile's instrument rank links.
    func committedPlayerRankingScopes(instruments: [Instrument], metrics: [String]) async -> Set<String> {
        guard SyncDomainSettings.topGlobalLeaderboards.value(in: syncSettingsStorage) else { return [] }
        let coverage = (try? await read { try $0.domainCoverage() }) ?? OfflineCoverageSnapshot()
        guard coverage.domains["offline-rankings"]?.publicationId != nil else { return [] }
        var committed: Set<String> = []
        for instrument in instruments {
            let scope = RankingScope.instrument(instrument).offlineCode
            for metric in metrics {
                let code = Self.metric(metric)
                if (try? await read({ try $0.rankings(scope: scope, metric: code, page: 1, pageSize: 1) })) != nil {
                    committed.insert("\(instrument.rawValue)|\(metric)")
                }
            }
        }
        return committed
    }

    /// Resolves committed band-ranking shards for a band detail's metric rank links.
    func committedBandRankingMetrics(bandType: BandType) async -> Set<BandRankingMetric> {
        guard SyncDomainSettings.topGlobalLeaderboards.value(in: syncSettingsStorage) else { return [] }
        let coverage = (try? await read { try $0.domainCoverage() }) ?? OfflineCoverageSnapshot()
        guard coverage.domains["offline-rankings"]?.publicationId != nil else { return [] }
        var committed: Set<BandRankingMetric> = []
        for metric in BandRankingMetric.enabled(experimentalRanks: true) {
            let code = Self.metric(metric.rawValue)
            if (try? await read({ try $0.bandRankings(scope: bandType.rawValue, metric: code, page: 1, pageSize: 1) })) != nil {
                committed.insert(metric)
            }
        }
        return committed
    }

    func playerScores(_ accountId: String) async -> [PlayerScore]? {
        try? await read { try $0.subjectScores(accountId: accountId) }
    }

    func playerScoresWithPublication(_ accountId: String) async -> (scores: [PlayerScore], publication: Int)? {
        guard let snapshot = (try? await read { try $0.subjectScoresWithPublication(accountId: accountId) }) ?? nil else {
            return nil
        }
        return (snapshot.scores, snapshot.publicationId)
    }

    /// Starts reading both saved copies of a player's scores off the main actor: the synced pack, then the last live
    /// read. Show only one whose publication matches the songs beside it.
    func savedPlayerScores(_ accountId: String) -> Task<[SavedPlayerScores], Never> {
        let source = self.source
        return Task.detached(priority: .userInitiated) {
            defer { LaunchTimeline.mark("scores.disk.read") }
            return [try? source.subjectScoresWithPublication(accountId: accountId), try? source.cachedPlayerScores(accountId: accountId)]
                .compactMap { $0.flatMap { $0 } }
                .map { SavedPlayerScores(scores: $0.scores, publication: $0.publicationId) }
        }
    }

    func subjectDocument(_ key: String, artifact: String) async -> Data? {
        (try? await read { try $0.subjectDocument(key, artifact: artifact) }) ?? nil
    }

    func subjectPublication(_ key: String) async -> Int? {
        (try? await read { try $0.subject(key)?.publicationId }) ?? nil
    }

    func bandId(bandType: BandType, teamKey: String) async -> String? {
        (try? await read { try $0.bandId(bandType: bandType.rawValue, teamKey: teamKey)?.uuidString.lowercased() }) ?? nil
    }

    func playerSummary(_ accountId: String) async -> PlayerProfileSummary? {
        guard let rows = (try? await read { try $0.playerSummary(accountId: accountId)?.rows }) ?? nil, !rows.isEmpty else { return nil }
        var ranks: [Instrument: Int] = [:], scores: [Instrument: Int64] = [:], percentiles: [Instrument: Int] = [:]
        for row in rows {
            guard let code = row.scope, let instrument = Instrument.allCases.first(where: { $0.offlineCode == Int(code) || $0.rawValue == code }) else { continue }
            ranks[instrument] = row.rank
            scores[instrument] = row.score
            percentiles[instrument] = row.pct
        }
        let name = rows.compactMap(\.displayName).first ?? rows.compactMap { row -> String? in
            guard let data = row.payload?.data(using: .utf8) else { return nil }
            return (try? JSONDecoder().decode(ProfileName.self, from: data))?.displayName
        }.first
        return PlayerProfileSummary(accountId: accountId, displayName: name, ranks: ranks, scores: scores, percentiles: percentiles)
    }

    private struct ProfileName: Decodable { let displayName: String? }

    func summaryPublication(_ accountId: String) async -> Int? {
        let coverage = try? await read { try $0.domainCoverage() }
        return coverage?.domains["offline-profiles"]?.publicationId
    }

    func bandSummary(_ bandId: String) async -> BandProfileSummary? {
        guard let rows = (try? await read { try $0.bandSummary(bandId: bandId)?.rows }) ?? nil, !rows.isEmpty else { return nil }
        let identity = (try? await read { try $0.bandSummaryIdentity(bandId: bandId) }) ?? nil
        return BandProfileSummary(bandId: bandId, teamKey: identity?.teamKey, bandType: identity?.bandType,
            members: identity?.members ?? [], rank: rows.first?.rank, score: rows.first?.score, percentile: rows.first?.pct)
    }

    func soloBoard(songId: String, instrument: Instrument, leeway: Double?, page: Int, size: Int) async throws -> OfflineSoloBoardPage? {
        try await read { try $0.soloBoard(songId: songId, instrument: instrument, leeway: leeway, page: page, pageSize: size) }
    }

    func rankingPage(scope: RankingScope, metric: RankingMetric, page: Int, size: Int) async throws -> OfflineRankingPage? {
        let code = Self.metric(metric.rawValue)
        let key = scope.offlineCode
        return try await read { try $0.rankings(scope: key, metric: code, page: page, pageSize: size) }
    }

    /// Reads one global/combo rankings page, its local/reported totals, and its `offline-rankings`
    /// domain publication from a single SQLite read snapshot so concurrent commits cannot detach
    /// board rows from their provenance.
    func localRankingsWithPublication(
        scope: RankingScope, metric: RankingMetric, page: Int, size: Int, capTotalToLocal: Bool = false
    ) async throws -> (response: RankingsResponse, publication: Int, facts: RankingSnapshotFacts)? {
        let code = Self.metric(metric.rawValue)
        let key = scope.offlineCode
        guard let snapshot = try await read({
            try $0.rankingsWithPublication(scope: key, metric: code, page: page, pageSize: size)
        }) else { return nil }
        let fallbackTotal = await comboFallbackTotalChartedSongs(for: scope, rows: snapshot.rows)
        let entries = try snapshot.rows.map { try rankingEntry($0, scope: scope, metric: metric, fallbackTotalChartedSongs: fallbackTotal) }
        let total = connectivity == .offline || (capTotalToLocal && snapshot.localRowCount < OfflineSyncLimits.topN)
            ? min(snapshot.localRowCount, OfflineSyncLimits.topN)
            : snapshot.totalRanked
        let response = RankingsResponse(
            instrument: scope.id, rankBy: metric.rawValue, page: page, pageSize: size,
            totalAccounts: total, entries: entries
        )
        return (response, snapshot.publicationId, .init(publicationId: snapshot.publicationId, localRowCount: snapshot.localRowCount,
            totalRanked: snapshot.totalRanked, servedPage: page, pageSize: size))
    }

    func localRankings(scope: RankingScope, metric: RankingMetric, page: Int, size: Int, publication: Int, stale: Bool) async throws -> RankingsPayload? {
        guard let snapshot = try await localRankingsWithPublication(scope: scope, metric: metric, page: page, size: size) else {
            return nil
        }
        return RankingsPayload(
            page: page,
            rankings: snapshot.response,
            publicationId: snapshot.publication,
            observedPublicationId: snapshot.publication,
            isStale: stale
        )
    }

    /// The overview cards reuse each committed scope instead of an HTTP overview envelope.
    func localRankingsOverview(scopes: [RankingScope], metric: RankingMetric, publication: Int, stale: Bool) async throws -> [RankingScope: RankingsPayload] {
        var result: [RankingScope: RankingsPayload] = [:]
        for scope in scopes {
            if let page = try await localRankings(scope: scope, metric: metric, page: 1, size: 10, publication: publication, stale: stale) { result[scope] = page }
        }
        return result
    }

    /// Decode every global scope emitted by the service without projecting unlike DTOs onto instrument rows.
    func globalRankingRows(scope: String, metric: RankingMetric, page: Int, size: Int) async throws -> [OfflineGlobalRankingEntry] {
        let code = Self.metric(metric.rawValue)
        let local = try await read { try $0.rankings(scope: scope, metric: code, page: page, pageSize: size) }
        return try (local?.rows ?? []).map { row in
            if scope == "composite" { return .composite(try OfflineRankingPayload.decodeCompositeRanking(row, scope: scope)) }
            if ["pad", "pro_strings", "pro_vocals", "pro_drums"].contains(scope) {
                return .soloFamily(try OfflineRankingPayload.decodeSoloFamilyRanking(row, scope: scope))
            }
            if Instrument(rawValue: scope) != nil { return .instrument(try OfflineRankingPayload.decodeAccountRanking(row, scope: scope)) }
            return .combo(try OfflineRankingPayload.decodeComboRanking(row, scope: scope))
        }
    }

    /// Reads one band-rankings page, its local/reported totals, and its `offline-rankings` domain
    /// publication from a single SQLite read snapshot.
    func localBandRankingsWithPublication(
        bandType: BandType, comboId: String? = nil, metric: BandRankingMetric, page: Int, size: Int, capTotalToLocal: Bool = false
    ) async throws -> (response: BandRankingsResponse, publication: Int, facts: RankingSnapshotFacts)? {
        let scope = comboId ?? bandType.rawValue
        let metricCode = Self.metric(metric.rawValue)
        guard let snapshot = try await read({
            try $0.bandRankingsWithPublication(scope: scope, metric: metricCode, page: page, pageSize: size)
        }) else { return nil }
        let entries = try snapshot.rows.map {
            try OfflineRankingPayload.decodeBandRanking($0, scope: scope)
        }
        let total = connectivity == .offline || (capTotalToLocal && snapshot.localRowCount < OfflineSyncLimits.topN)
            ? min(snapshot.localRowCount, OfflineSyncLimits.topN)
            : snapshot.totalRanked
        let response = BandRankingsResponse(
            bandType: bandType.rawValue, rankBy: metric.rawValue, page: page, pageSize: size,
            totalTeams: total, entries: entries
        )
        return (response, snapshot.publicationId, .init(publicationId: snapshot.publicationId, localRowCount: snapshot.localRowCount,
            totalRanked: snapshot.totalRanked, servedPage: page, pageSize: size))
    }

    func localBandRankings(bandType: BandType, comboId: String? = nil, metric: BandRankingMetric, page: Int, size: Int, publication: Int, stale: Bool) async throws -> BandRankingsPayload? {
        guard let snapshot = try await localBandRankingsWithPublication(
            bandType: bandType, comboId: comboId, metric: metric, page: page, size: size
        ) else { return nil }
        return .init(
            page: page,
            rankings: snapshot.response,
            publicationId: snapshot.publication,
            observedPublicationId: snapshot.publication,
            isStale: stale
        )
    }

    func localPlayerRank(scope: RankingScope, metric: RankingMetric, accountId: String, publication: Int, stale: Bool) async throws -> PlayerInstrumentRankingPayload? {
        guard let snapshot = try await localPlayerRankWithPublication(scope: scope, metric: metric, accountId: accountId) else {
            return nil
        }
        return .init(
            ranking: snapshot.ranking,
            state: .available,
            publicationId: snapshot.publication,
            observedPublicationId: snapshot.publication,
            isStale: stale
        )
    }

    /// Reads one global player ranking row together with its `offline-rankings` domain publication
    /// from a single SQLite read snapshot so concurrent commits cannot detach row data from provenance.
    func localPlayerRankWithPublication(
        scope: RankingScope, metric: RankingMetric, accountId: String
    ) async throws -> (ranking: PlayerInstrumentRanking, publication: Int)? {
        let key = scope.offlineCode
        let metricCode = Self.metric(metric.rawValue)
        guard let snapshot = try await read({ try $0.playerRankRowWithPublication(scope: key, metric: metricCode, accountId: accountId) }) else {
            return nil
        }
        let fallbackTotal = await comboFallbackTotalChartedSongs(for: scope, rows: [snapshot.row])
        let ranking = PlayerInstrumentRanking(
            entry: try rankingEntry(snapshot.row, scope: scope, metric: metric, fallbackTotalChartedSongs: fallbackTotal),
            instrument: scope.id,
            totalRankedAccounts: snapshot.totalRanked
        )
        return (ranking, snapshot.publicationId)
    }

    private func comboFallbackTotalChartedSongs(for scope: RankingScope, rows: [OfflineRankingRow]) async -> Int {
        guard case let .combo(combo) = scope else { return 0 }
        let needsFallback = rows.contains { row in
            guard let payload = row.payload?.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return true }
            let tcs = (object["tcs"] as? Int) ?? (object["totalChartedSongs"] as? Int) ?? 0
            return tcs <= 0
        }
        guard needsFallback else { return 0 }
        return (try? await read { try $0.comboTotalChartedSongs(instruments: combo.instruments) }) ?? 0
    }

    private func rankingEntry(
        _ row: OfflineRankingRow,
        scope: RankingScope,
        metric: RankingMetric,
        fallbackTotalChartedSongs: Int = 0
    ) throws -> AccountRankingEntry {
        if case .combo = scope {
            return .init(
                combo: try OfflineRankingPayload.decodeComboRanking(
                    row,
                    scope: scope.offlineCode,
                    fallbackTotalChartedSongs: fallbackTotalChartedSongs
                ),
                metric: metric
            )
        }
        return try OfflineRankingPayload.decodeAccountRanking(row, scope: scope.offlineCode)
    }

    func selectedPlayerRankings(_ accountId: String) async throws -> [Instrument: PlayerInstrumentRanking] {
        try await subjectValues(PlayerInstrumentRanking.self, key: "p:\(accountId)", artifact: "p.rankings", field: "instruments")
    }

    /// Reads selected-player rankings together with their subject publication from a single
    /// SQLite read snapshot so concurrent subject commits cannot detach document data from provenance.
    func selectedPlayerRankingsWithPublication(
        _ accountId: String
    ) async throws -> (rankings: [Instrument: PlayerInstrumentRanking], publication: Int)? {
        guard let snapshot = try await read({ try $0.subjectDocumentWithPublication("p:\(accountId)", artifact: "p.rankings") }) else {
            return nil
        }
        let raw = try JSONDecoder().decode(SubjectFields<String, PlayerInstrumentRanking>.self, from: snapshot.body).values["instruments"] ?? [:]
        let rankings = Dictionary(uniqueKeysWithValues: raw.compactMap { pair in
            Instrument(rawValue: pair.key).map { ($0, pair.value) }
        })
        return (rankings, snapshot.publicationId)
    }

    func selectedPlayerRankHistory(_ accountId: String) async throws -> [Instrument: PlayerRankHistory] {
        try await subjectValues(PlayerRankHistory.self, key: "p:\(accountId)", artifact: "p.rank_history", field: "instruments")
    }

    func selectedPlayerBands(_ accountId: String, group: PlayerBandGroup, page: Int, size: Int) async throws -> PlayerBandListResponse? {
        let groups = try await subjectValues(PlayerBandListResponse.self, key: "p:\(accountId)", artifact: "p.bands", field: "groups", keyType: String.self)
        guard let list = groups[group.rawValue] else { return nil }
        let start = max(0, page - 1) * max(1, size)
        return .init(accountId: list.accountId, totalCount: list.totalCount,
                     entries: Array(list.entries.dropFirst(start).prefix(max(1, size))))
    }

    func selectedPlayerNotifications(_ accountId: String) async throws -> (envelope: ImprovementNotificationsEnvelope, publicationId: Int?, isSyncedArtifact: Bool)? {
        try await read { try $0.playerNotifications(accountId: accountId) }
    }

    /// Band groups represented by a committed selected-player bands document.
    func selectedPlayerBandTypes(accountId: String) async -> Set<BandType> {
        guard let document = try? await read({ try $0.subjectDocument("p:\(accountId)", artifact: "p.bands") }),
              let groups = try? JSONDecoder().decode(SubjectFields<String, PlayerBandListResponse>.self, from: document).values["groups"] else { return [] }
        return Set(groups.compactMap { key, value in
            guard value.totalCount > 0, let group = PlayerBandGroup(rawValue: key) else { return nil }
            switch group { case .duos: return .duets; case .trios: return .trios; case .quads: return .quad; case .all: return nil }
        })
    }

    /// Resolve an offline selected-band roster from the committed band directory or `b.profile`.
    func bandMembers(bandType: BandType, teamKey: String) async -> [BandMember]? {
        if let members = try? await read({ try $0.bandMembers(bandType: bandType, teamKey: teamKey) }), !members.isEmpty {
            return members
        }
        let resolvedId = await bandId(bandType: bandType, teamKey: teamKey)
            ?? OfflineBandIdentity.createBandId(bandType: bandType.rawValue, teamKey: teamKey)
        if let scopes = try? await subjectValues(BandDetail.self, key: "b:\(resolvedId)", artifact: "b.profile", field: "scopes", keyType: String.self) {
            if let members = scopes[""]?.members, !members.isEmpty { return members }
            if let members = scopes.values.first(where: { !$0.members.isEmpty })?.members { return members }
        }
        return nil
    }

    func selectedBandProfile(_ bandId: String, combo: String?) async throws -> BandDetailPayload? {
        guard let publication = await subjectPublication("b:\(bandId)"),
              let detail = try await subjectValues(BandDetail.self, key: "b:\(bandId)", artifact: "b.profile", field: "scopes", keyType: String.self)[combo ?? ""] else { return nil }
        let total = try? await subjectValues(BandProfileTotal.self, key: "b:\(bandId)", artifact: "b.profile", field: "scopes", keyType: String.self)[combo ?? ""]?.totalRankedTeams
        return .init(detail: detail, totalRankedTeams: total ?? nil, publicationId: publication, observedPublicationId: publication, isStale: false)
    }

    func selectedBandHistory(_ bandId: String, combo: String?, days: Int) async throws -> BandRankHistoryResponse? {
        try await subjectValues(BandRankHistoryResponse.self, key: "b:\(bandId)", artifact: "b.rank_history", field: "scopes", keyType: String.self)[combo ?? ""]
    }

    func selectedBandExtremes(_ bandId: String, combo: String?, limit: Int) async throws -> BandSongExtremesResponse? {
        try await subjectValues(BandSongExtremesResponse.self, key: "b:\(bandId)", artifact: "b.extremes", field: "scopes", keyType: String.self)[combo ?? ""]
    }

    func selectedBandRows(_ bandId: String, combo: String?) async throws -> BandSongRowsResponse? {
        try await subjectValues(BandSongRowsResponse.self, key: "b:\(bandId)", artifact: "b.song_rows", field: "scopes", keyType: String.self)[combo ?? ""]
    }

    func selectedLeaderboardRivals(_ accountId: String, instrument: Instrument, metric: RivalRankMetric) async throws -> LeaderboardRivalsListResponse? {
        guard let data = try await read({ try $0.subjectDocument("p:\(accountId)", artifact: "p.rivals_lb") }) else { return nil }
        let doc = try JSONDecoder().decode(SubjectEnvelope<[String: [String: LeaderboardRivalsListResponse]]>.self, from: data)
        return doc.instruments[instrument.rawValue]?[metric.rawValue]
    }

    private struct SubjectEnvelope<Value: Decodable>: Decodable {
        let instruments: Value
    }

    private struct BandProfileTotal: Decodable { let totalRankedTeams: Int? }

    private func subjectValues<Value: Decodable>(_ type: Value.Type, key: String, artifact: String, field: String) async throws -> [Instrument: Value] {
        let raw: [String: Value] = try await subjectValues(type, key: key, artifact: artifact, field: field, keyType: String.self)
        return Dictionary(uniqueKeysWithValues: raw.compactMap { pair in Instrument(rawValue: pair.key).map { ($0, pair.value) } })
    }

    private func subjectValues<Key: Hashable & Decodable, Value: Decodable>(_ type: Value.Type, key: String, artifact: String, field: String, keyType: Key.Type) async throws -> [Key: Value] {
        guard let data = try await read({ try $0.subjectDocument(key, artifact: artifact) }) else { return [:] }
        return try JSONDecoder().decode(SubjectFields<Key, Value>.self, from: data).values[field] ?? [:]
    }

    private struct SubjectFields<Key: Hashable & Decodable, Value: Decodable>: Decodable {
        let values: [String: [Key: Value]]
        private struct Name: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { return nil }
        }
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Name.self)
            let keys = container.allKeys.filter { ["instruments", "groups", "scopes"].contains($0.stringValue) }
            var result: [String: [Key: Value]] = [:]
            for key in keys { result[key.stringValue] = try container.decode([Key: Value].self, forKey: key) }
            values = result
        }
    }

    func document<Value: Decodable>(_ type: Value.Type, key: String, artifact: String) async throws -> Value? {
        guard let data = try await read({ try $0.subjectDocument(key, artifact: artifact) }) else { return nil }
        return try JSONDecoder().decode(type, from: data)
    }

    private func decode<Value: Decodable>(_ type: Value.Type, from payload: String?) throws -> Value {
        guard let payload, let data = payload.data(using: .utf8) else { throw OfflineReadError.corrupt }
        return try JSONDecoder().decode(type, from: data)
    }

    func bandBoard(songId: String, bandType: BandType, comboId: String? = nil, page: Int, size: Int, accountId: String? = nil) async throws -> OfflineBandBoardPage? {
        try await read { try $0.bandBoard(songId: songId, bandType: bandType, comboId: comboId, page: page, pageSize: size, accountId: accountId) }
    }

    private func boardCoverage(_ request: OfflineReadRequest, page: Int, size: Int) async -> OfflineBoardCoverage? {
        switch request {
        case let .songSoloBoard(id, instrument, _, _, leeway, _):
            return (try? await soloBoard(songId: id, instrument: instrument, leeway: leeway, page: page, size: size))?.coverage
                ?? .init(hasCommittedRow: false, validRowCount: 0, isExhausted: false)
        case let .songBandBoard(id, band, combo, _, _, _):
            return (try? await bandBoard(songId: id, bandType: band, comboId: combo, page: page, size: size))?.coverage
                ?? .init(hasCommittedRow: false, validRowCount: 0, isExhausted: false)
        case let .globalRankings(scope, rankBy, _, _):
            let metric = Self.metric(rankBy)
            let key = scope.offlineCode
            guard let row = try? await read({ try $0.rankings(scope: key, metric: metric, page: 1, pageSize: OfflineSyncLimits.topN) }) else { return .init(hasCommittedRow: false, validRowCount: 0, isExhausted: false) }
            return .init(hasCommittedRow: true, validRowCount: row.rows.count, isExhausted: row.rows.count < OfflineSyncLimits.topN)
        case let .bandRankings(band, combo, rankBy, _, _):
            let scope = combo ?? band.rawValue
            let metric = Self.metric(rankBy)
            guard let row = try? await read({ try $0.bandRankings(scope: scope, metric: metric, page: 1, pageSize: OfflineSyncLimits.topN) }) else { return .init(hasCommittedRow: false, validRowCount: 0, isExhausted: false) }
            return .init(hasCommittedRow: true, validRowCount: row.rows.count, isExhausted: row.rows.count < OfflineSyncLimits.topN)
        default: return nil
        }
    }

    nonisolated static func metric(_ raw: String) -> Int {
        switch raw { case "adjusted": 0; case "weighted": 1; case "totalscore": 2; case "fcrate": 3; case "maxscore": 4; default: 2 }
    }

    private func committedPublication(_ available: OfflineCoverageSnapshot, domain: SyncDomainID) -> Int? {
        let keys: [String]
        switch domain {
        case .songs: return nil
        case .selectedProfileScores: keys = ["selected-scores", "offline-subjects"]
        case .topSongLeaderboards: keys = ["offline-boards", "offline-bandboards"]
        case .topGlobalLeaderboards: keys = ["offline-rankings"]
        case .selectedProfileRivals: keys = ["selected-rivals", "offline-subjects"]
        case .offlineSuggestions: keys = ["offline-suggestions"]
        case .albumArt: return nil
        }
        return keys.compactMap { available.domains[$0]?.publicationId }.max()
    }

    private func read<Value: Sendable>(_ work: @escaping @Sendable (any OfflineReadSource) throws -> Value) async throws -> Value {
        let source = self.source
        #if DEBUG
        let started = ContinuousClock.now
        defer {
            let waited = ContinuousClock.now - started
            if waited > .milliseconds(100) { LaunchTimeline.mark("offline.read.slow \(waited)") }
        }
        #endif
        return try await Task.detached { try work(source) }.value
    }
}
