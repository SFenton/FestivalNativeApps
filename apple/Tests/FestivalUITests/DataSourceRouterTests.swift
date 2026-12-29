import Foundation
import Testing
import FestivalCore
@testable import FestivalUI

extension SyncDomainSerializedTests {
@MainActor
@Suite(.serialized)
struct DataSourceRouterTests {
    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_000)
    }

    private struct Source: OfflineReadSource {
        let publication: Int
        func domainCoverage() throws -> OfflineCoverageSnapshot {
            .init(domains: ["offline-rankings": .init(publicationId: publication, dirEpoch: nil, position: "x")])
        }
        func soloBoard(songId: String, instrument: Instrument, leeway: Double?, page: Int, pageSize: Int) throws -> OfflineSoloBoardPage? { nil }
        func bandBoard(songId: String, bandType: BandType, comboId: String?, page: Int, pageSize: Int) throws -> OfflineBandBoardPage? { nil }
        func rankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineRankingPage? {
            let payload: String
            switch scope {
            case "composite":
                payload = #"{"accountId":"c","displayName":"Composite","instrumentsPlayed":2,"totalSongsPlayed":12,"compositeRating":0.8,"compositeRank":1,"compositeRatingFcRate":0.6,"compositeRankFcRate":2,"guitarAdjustedSkill":0.9,"computedAt":"2026-12-18","totalRankedAccounts":40}"#
            case "pad", "pro_strings", "pro_vocals", "pro_drums":
                payload = #"{"scopeId":"\#(scope)","accountId":"f","songsPlayed":10,"totalChartedSongs":20,"coverage":0.5,"rawSkillRating":0.6,"adjustedSkillRating":0.7,"adjustedSkillRank":1,"weightedRating":0.8,"weightedRank":2,"fcRate":0.4,"fcRateRank":3,"totalScore":3000000000,"totalScoreRank":4,"maxScorePercent":0.9,"maxScorePercentRank":5,"fullComboCount":8,"computedAt":"2026-12-18","totalRankedAccounts":40}"#
            case "03":
                payload = #"{"rank":6,"accountId":"b","adjustedRating":0.5,"weightedRating":0.6,"fcRate":0.7,"totalScore":8,"maxScorePercent":0.9,"songsPlayed":10,"totalChartedSongs":20,"fullComboCount":7}"#
            default:
                payload = #"{"accountId":"i","songsPlayed":10,"totalChartedSongs":20,"coverage":0.5,"rawSkillRating":0.6,"adjustedSkillRating":0.7,"adjustedSkillRank":1,"weightedRating":0.8,"weightedRank":2,"fcRate":0.4,"fcRateRank":3,"totalScore":8,"totalScoreRank":4,"maxScorePercent":0.9,"maxScorePercentRank":5,"avgAccuracy":0.8,"fullComboCount":7,"avgStars":4,"bestRank":1,"avgRank":2}"#
            }
            return .init(rows: [.init(subject: "row", rank: 1, score: nil, pct: nil, fc: nil, played: nil, payload: payload)], totalRanked: 40)
        }
        func playerRankRow(scope: String, metric: Int, accountId: String) throws -> OfflineRankingRow? { nil }
        func bandRankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineBandRankingPage? { nil }
        func playerPresence(accountId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence { .summary }
        func bandPresence(bandId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence { .absent }
        func bandId(bandType: String, teamKey: String) throws -> UUID? { nil }
        func playerSummary(accountId: String) throws -> OfflinePlayerSummary? { nil }
        func bandSummary(bandId: String) throws -> OfflineBandSummary? { nil }
        func searchAccounts(query: String, limit: Int) throws -> [String] { [] }
        func searchBands(query: String, limit: Int) throws -> [String] { [] }
        func subject(_ key: String) throws -> OfflineSubjectInfo? { nil }
        func subjectScores(accountId: String) throws -> [PlayerScore] { [] }
        func subjectDocument(_ key: String, artifact: String) throws -> Data? { nil }
        func subjectStatus(_ key: String) throws -> OfflineSubjectStatus? { nil }
        func suggestionsSnapshot(mode: String, includeRivals: Bool) throws -> OfflineSuggestionsRawSnapshot {
            .init(subjectKey: nil, subjectStatus: nil, publicationId: nil, hasCommittedScoresShard: false,
                  playerScores: [], playerRankingsDoc: nil, scoreHistoryDoc: nil, rivalsAllDoc: nil,
                  rivalsLeaderboardDoc: nil, bandProfileDoc: nil, bandSongRowsDoc: nil, bandExtremesDoc: nil,
                  songMaxScoresMetaJSON: nil, seasonsMetaJSON: nil, bandCombosMetaJSON: nil)
        }
        func meta(_ key: String) throws -> String? { nil }
    }

    @Test func testPreferOfflineHitMakesNoHTTPAndNeverObservesPublication() async {
        let router = DataSourceRouter(source: Source(publication: 7))
        router.updateConnectivity(.online)
        let decision = await router.route(.catalog, input: .init(connectivity: .online, liveObservedPublicationId: 7,
            activeCatalogPublicationId: 7))
        #expect(decision.route == .local(stale: false))
        #expect(decision.publicationId == 7)
        let publication = await router.subjectPublication("p:unknown")
        let presence = await router.playerPresence("a")
        #expect(publication == nil)
        #expect(presence == .summary)
    }

    @Test func testTransportOnlyStaleAndSummaryFallback() async {
        let router = DataSourceRouter(source: Source(publication: 7))
        router.updateConnectivity(.online)
        let stale = await router.route(.catalog, input: .init(connectivity: .online, liveObservedPublicationId: 8,
            activeCatalogPublicationId: 7))
        #expect(stale.route == .live(fallback: .staleLocal))
        router.transportFailed(URLError(.timedOut))
        #expect(router.connectivity == .online)
        router.transportFailed(URLError(.notConnectedToInternet))
        let previous = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer { if let previous { UserDefaults.standard.set(previous, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) } else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) } }
        let summary = await router.route(.playerProfile(accountId: "a"), input: .init(connectivity: .offline,
            domains: [.topGlobalLeaderboards: .init(enabled: true)]))
        #expect(summary.route == .summary())
        #expect(router.connectivity == .offline)
    }

    @Test func testHardenedLatchCooldownAndRetry() {
        let clock = Clock()
        var published = 0
        let router = DataSourceRouter(source: Source(publication: 7), clock: { clock.now }, publish: { published += 1 })
        router.updateConnectivity(.online)
        router.transportFailed(URLError(.timedOut))
        #expect(router.connectivity == .online)
        router.transportFailed(URLError(.networkConnectionLost))
        #expect(router.connectivity == .offline)
        let beforeExpiry = published
        clock.now.addTimeInterval(29)
        #expect(router.connectivity == .offline)
        clock.now.addTimeInterval(1)
        #expect(router.connectivity == .online)
        #expect(published == beforeExpiry + 1)
        router.transportFailed(URLError(.dataNotAllowed))
        router.retry()
        #expect(router.connectivity == .online)
    }

    @Test func testOnlineSettlesAfter250Milliseconds() async {
        let router = DataSourceRouter(source: Source(publication: 7))
        router.updateConnectivity(.offline)
        #expect(router.connectivity == .offline)
        let start = ContinuousClock.now
        router.updateConnectivity(.online)
        #expect(router.connectivity == .offline)
        for _ in 0..<1_000 where router.connectivity == .offline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(router.connectivity == .online)
        #expect(ContinuousClock.now - start >= .milliseconds(250), "came online before the settle interval")
    }

    @Test func testLatchExpiryPublishesAutomatically() async {
        var published = 0
        let router = DataSourceRouter(source: Source(publication: 7), latchDuration: .milliseconds(40),
            publish: { published += 1 })
        router.updateConnectivity(.online)
        let before = published
        router.transportFailed(URLError(.networkConnectionLost))
        #expect(published == before + 1)
        for _ in 0..<1_000 where published < before + 2 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(published == before + 2)
        #expect(router.connectivity == .online)
    }

    @Test func testRetryWhileLatchedPublishesAndClears() {
        var published = 0
        let router = DataSourceRouter(source: Source(publication: 7), publish: { published += 1 })
        router.updateConnectivity(.online)
        router.transportFailed(URLError(.notConnectedToInternet))
        let before = published
        router.retry()
        #expect(published == before + 1)
        #expect(router.connectivity == .online)
        router.retry()
        #expect(published == before + 1)
    }

    @Test func testConnectivityTransitionClearsLatchAndPublishes() {
        var published = 0
        let router = DataSourceRouter(source: Source(publication: 7), publish: { published += 1 })
        router.updateConnectivity(.online)
        router.transportFailed(URLError(.dataNotAllowed))
        let before = published
        router.updateConnectivity(.online)
        #expect(published == before + 1)
        #expect(router.connectivity == .online)
    }

    @Test func testUnavailableActionsAreExplicitNoneRatherThanNil() {
        let issues: [ServiceIssue] = [
            .offlineUnavailable(.sync(.make(surface: .songs, reason: .notYetSynced(.songs)))),
            .offlineUnavailable(.publicationMismatchPaused(domain: .songs, catalogPub: 7, domainPub: 8)),
            .offlineUnavailable(.profileDetailRequiresConnection(.rankHistory)),
            .offlineUnavailable(.beyondTopN(limit: 200, requestedPage: 8)),
        ]
        for issue in issues {
            let resolved = StatusAction.offline(issue, openSettings: { _ in }, onViewTop: nil)
            #expect(resolved != nil)
            #expect(resolved == StatusAction.none)
            #expect(ServiceStatusView(issue, title: "", retry: {}).resolvedAction == StatusAction.none)
            #expect(ServiceStatusInline(issue, scope: "", retry: {}).resolvedAction == StatusAction.none)
            #if os(iOS)
            #expect(UKServiceStatusView.offlineAction(issue, navigator: nil, onViewTop: nil) == StatusAction.none)
            #endif
        }
    }

    @Test func testExactServiceMetricCodes() {
        #expect(DataSourceRouter.metric("adjusted") == 0)
        #expect(DataSourceRouter.metric("weighted") == 1)
        #expect(DataSourceRouter.metric("totalscore") == 2)
        #expect(DataSourceRouter.metric("fcrate") == 3)
        #expect(DataSourceRouter.metric("maxscore") == 4)
    }

    @Test func testGlobalRankingPayloadsKeepTheirDistinctServiceShapes() async throws {
        let router = DataSourceRouter(source: Source(publication: 7))
        let composite = try await router.globalRankingRows(scope: "composite", metric: .fcrate, page: 1, size: 25)
        guard let first = composite.first, case let .composite(value) = first else { Issue.record("Expected composite DTO"); return }
        #expect(value.compositeRankFcRate == 2)
        #expect(value.guitarAdjustedSkill == 0.9)
        for scope in ["pad", "pro_strings", "pro_vocals", "pro_drums"] {
            let rows = try await router.globalRankingRows(scope: scope, metric: .totalscore, page: 1, size: 25)
            guard let first = rows.first, case let .soloFamily(family) = first else { Issue.record("Expected solo family DTO"); return }
            #expect(family.scopeId == scope)
            #expect(family.totalScore == 3_000_000_000)
        }
        let instruments = try await router.globalRankingRows(scope: "Solo_Guitar", metric: .adjusted, page: 1, size: 25)
        guard let firstInstrument = instruments.first, case let .instrument(instrument) = firstInstrument else { Issue.record("Expected instrument DTO"); return }
        #expect(instrument.accountId == "i")
        let combos = try await router.globalRankingRows(scope: "03", metric: .weighted, page: 1, size: 25)
        guard let firstCombo = combos.first, case let .combo(combo) = firstCombo else { Issue.record("Expected combo DTO"); return }
        #expect(combo.rank == 6)
    }

    // MARK: - End-to-End Request-Counting Session & Router Regressions (R2)

    private final class CountingTransport: HTTPTransport, @unchecked Sendable {
        var count = 0
        var handler: @Sendable (URLRequest) throws -> HTTPResult

        init(handler: @escaping @Sendable (URLRequest) throws -> HTTPResult) {
            self.handler = handler
        }

        func send(_ request: URLRequest) async throws -> HTTPResult {
            count += 1
            return try handler(request)
        }
    }

    private struct ConfigurableSource: OfflineReadSource {
        var coverage: OfflineCoverageSnapshot = OfflineCoverageSnapshot()
        var playerPresences: [String: OfflineEntityPresence] = [:]
        var bandPresences: [String: OfflineEntityPresence] = [:]
        var bandIds: [String: UUID] = [:]
        var bandSummaries: [String: OfflineBandSummary] = [:]
        var subjectPublications: [String: Int] = [:]
        var scoresByAccount: [String: [PlayerScore]] = [:]
        var documents: [String: Data] = [:]
        var committedPlayerRankScopes: Set<String> = []
        var committedBandRankScopes: Set<String> = []

        func domainCoverage() throws -> OfflineCoverageSnapshot { coverage }
        func soloBoard(songId: String, instrument: Instrument, leeway: Double?, page: Int, pageSize: Int) throws -> OfflineSoloBoardPage? { nil }
        func bandBoard(songId: String, bandType: BandType, comboId: String?, page: Int, pageSize: Int) throws -> OfflineBandBoardPage? { nil }
        func rankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineRankingPage? {
            guard committedPlayerRankScopes.contains("\(scope)|\(metric)") else { return nil }
            let payload = #"{"accountId":"i","songsPlayed":10,"totalChartedSongs":20,"coverage":0.5,"rawSkillRating":0.6,"adjustedSkillRating":0.7,"adjustedSkillRank":1,"weightedRating":0.8,"weightedRank":2,"fcRate":0.4,"fcRateRank":3,"totalScore":8,"totalScoreRank":4,"maxScorePercent":0.9,"maxScorePercentRank":5,"avgAccuracy":0.8,"fullComboCount":7,"avgStars":4,"bestRank":1,"avgRank":2}"#
            return .init(rows: [.init(subject: "i", rank: 1, score: nil, pct: nil, fc: nil, played: nil, payload: payload)], totalRanked: 40)
        }
        func playerRankRow(scope: String, metric: Int, accountId: String) throws -> OfflineRankingRow? { nil }
        func bandRankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineBandRankingPage? {
            guard committedBandRankScopes.contains("\(scope)|\(metric)") else { return nil }
            return .init(rows: [.init(subject: "b1", rank: 1, score: nil, pct: nil, fc: nil, played: nil, payload: "{}")], totalRanked: 10)
        }
        func playerPresence(accountId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence {
            playerPresences[accountId] ?? .absent
        }
        func bandPresence(bandId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence {
            bandPresences[bandId] ?? .absent
        }
        func bandId(bandType: String, teamKey: String) throws -> UUID? {
            bandIds["\(bandType)|\(teamKey)"]
        }
        func playerSummary(accountId: String) throws -> OfflinePlayerSummary? { nil }
        func bandSummary(bandId: String) throws -> OfflineBandSummary? { bandSummaries[bandId] }
        func bandSummaryIdentity(bandId: String) throws -> (bandType: BandType, teamKey: String, members: [BandMember])? {
            guard bandSummaries[bandId] != nil else { return nil }
            return (.duets, "a+b", [
                .init(accountId: "a", displayName: "Alpha", instruments: [], score: nil, accuracy: nil, isFullCombo: nil, stars: nil, difficulty: nil, season: nil),
                .init(accountId: "b", displayName: "Beta", instruments: [], score: nil, accuracy: nil, isFullCombo: nil, stars: nil, difficulty: nil, season: nil),
            ])
        }
        func searchAccounts(query: String, limit: Int) throws -> [String] { [] }
        func searchBands(query: String, limit: Int) throws -> [String] { [] }
        func subject(_ key: String) throws -> OfflineSubjectInfo? {
            guard let pub = subjectPublications[key] else { return nil }
            return .init(key: key, kind: key.hasPrefix("b:") ? 1 : 0, position: "p\(pub)", publicationId: pub)
        }
        func subjectScores(accountId: String) throws -> [PlayerScore] { scoresByAccount[accountId] ?? [] }
        func subjectDocument(_ key: String, artifact: String) throws -> Data? { documents["\(key)|\(artifact)"] }
        func subjectStatus(_ key: String) throws -> OfflineSubjectStatus? { subjectPublications[key] != nil ? .ready : nil }
        func suggestionsSnapshot(mode: String, includeRivals: Bool) throws -> OfflineSuggestionsRawSnapshot {
            .init(subjectKey: nil, subjectStatus: nil, publicationId: nil, hasCommittedScoresShard: false,
                  playerScores: [], playerRankingsDoc: nil, scoreHistoryDoc: nil, rivalsAllDoc: nil,
                  rivalsLeaderboardDoc: nil, bandProfileDoc: nil, bandSongRowsDoc: nil, bandExtremesDoc: nil,
                  songMaxScoresMetaJSON: nil, seasonsMetaJSON: nil, bandCombosMetaJSON: nil)
        }
        func meta(_ key: String) throws -> String? { nil }
    }

    private func makeSeededSongsStore(publicationId: Int) async throws -> (SongsSyncStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fst-router-tests-\(UUID().uuidString)")
            .appendingPathComponent("Sync/Songs/v1", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let item = SyncSongsItem(
            songId: "song-1",
            sha256: String(repeating: "c", count: 64),
            songJSON: Data(#"{"songId":"song-1","title":"Test Song","artist":"Test Artist","durationSeconds":180}"#.utf8)
        )
        let domain = SyncSongsDomain(
            status: .ready, position: "epoch.\(publicationId)", publicationId: publicationId,
            currentSeason: 1, totalCount: 1,
            manifestDigest: SongsSyncStore.manifestDigest(items: ["song-1": item]),
            reset: true, items: [item], removed: []
        )
        _ = try await SongsSyncStore(rootDirectory: dir).apply(domain, cursor: "c\(publicationId)", etag: nil)
        return (SongsSyncStore(rootDirectory: dir), dir)
    }

    @Test func testSuccessfulReadDuringSettleRecoversEffectiveConnectivity() {
        var published = 0
        let router = DataSourceRouter(source: Source(publication: 7), publish: { published += 1 })
        router.updateConnectivity(.offline)
        #expect(router.connectivity == .offline)
        router.updateConnectivity(.online)
        // Still inside the 250 ms settle window.
        #expect(router.connectivity == .offline)
        let before = published
        router.successfulRead()
        #expect(router.connectivity == .online)
        #expect(published == before + 1)
    }

    @Test func testCatalogPullToRefreshOfflineAndStaleSnapshotMakeZeroHTTP() async throws {
        let (songsStore, dir) = try await makeSeededSongsStore(publicationId: 7)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }
        let transport = CountingTransport { _ in
            throw URLError(.notConnectedToInternet)
        }
        let client = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let defaults = UserDefaults(suiteName: "fst.tests.router.\(UUID().uuidString)")!
        let session = FestivalSession(
            factory: { client }, songsStore: songsStore,
            dataRouter: DataSourceRouter(source: ConfigurableSource()),
            selectionStorage: defaults
        )
        session.dataRouter.updateConnectivity(.offline)

        // Pull-to-refresh (forceLive: true) while actually offline returns local snapshot with 0 HTTP.
        let refreshed = try await session.catalog(preferCommitted: false, forceLive: true)
        #expect(transport.count == 0)
        #expect(refreshed.observedPublicationId == 7)
        #expect(refreshed.isStale)

        // Offline read with a newer previously-observed session publicationId (8) still serves local pub 7 with 0 HTTP.
        try await session.observe(publicationId: 8)
        let staleOffline = try await session.catalog(preferCommitted: false, forceLive: false)
        #expect(transport.count == 0)
        #expect(staleOffline.observedPublicationId == 7)
        #expect(staleOffline.isStale)
    }

    @Test func testRefreshSelectedPlayerUsesPartialScoresPackOfflineWithZeroHTTP() async throws {
        let previous = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
        }
        let (songsStore, dir) = try await makeSeededSongsStore(publicationId: 7)
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }
        let score = try JSONDecoder().decode(
            PlayerScore.self,
            from: Data(#"{"si":"song-1","ins":"01","sc":123456,"acc":990,"fc":true,"st":6,"rk":1}"#.utf8)
        )
        let player = try JSONDecoder().decode(
            SelectedPlayerIdentity.self,
            from: Data(#"{"accountId":"0123456789abcdef0123456789abcdef","displayName":"Player One"}"#.utf8)
        )
        let source = ConfigurableSource(
            playerPresences: [player.accountId: .selectedPack(artifacts: ["p.scores"])],
            subjectPublications: ["p:\(player.accountId)": 7],
            scoresByAccount: [player.accountId: [score]]
        )
        let transport = CountingTransport { _ in throw URLError(.notConnectedToInternet) }
        let client = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let session = FestivalSession(
            factory: { client },
            songsStore: songsStore,
            dataRouter: DataSourceRouter(source: source),
            debugSelectedPlayer: player
        )
        session.dataRouter.updateConnectivity(.offline)

        await session.refreshSelectedPlayer()
        #expect(transport.count == 0)
        #expect(session.playerLoadState == SelectedPlayerLoadState.available)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 123_456)
    }

    @Test func testViewPlayerSummaryOfflineThrowsWithoutHTTP() async throws {
        let previous = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }
        let otherId = "fedcba9876543210fedcba9876543210"
        let source = ConfigurableSource(
            coverage: .init(domains: [
                "offline-rankings": .init(publicationId: 7, dirEpoch: nil, position: "p7"),
                "offline-profiles": .init(publicationId: 7, dirEpoch: nil, position: "p7"),
            ]),
            playerPresences: [otherId: .summary]
        )
        let transport = CountingTransport { _ in throw URLError(.notConnectedToInternet) }
        let client = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let defaults = UserDefaults(suiteName: "fst.tests.router.\(UUID().uuidString)")!
        let session = FestivalSession(
            factory: { client },
            dataRouter: DataSourceRouter(source: source),
            selectionStorage: defaults
        )
        session.dataRouter.updateConnectivity(.offline)

        do {
            _ = try await session.viewPlayer(accountId: otherId)
            Issue.record("Expected OfflineRoutingError.unavailable")
        } catch let error as OfflineRoutingError {
            if case .unavailable = error {} else { Issue.record("Unexpected error: \(error)") }
        }
        #expect(transport.count == 0)
    }

    @Test func testBandProfileLiveTransportFallbackSetsIsSummaryTrue() async throws {
        let bandUUID = UUID()
        let bandId = bandUUID.uuidString.lowercased()
        let summary = OfflineBandSummary(rows: [
            .init(subject: bandId, rank: 4, score: 500_000, pct: 950_000, fc: 5, played: 10, payload: nil, scope: BandType.duets.rawValue)
        ])
        let source = ConfigurableSource(
            coverage: .init(domains: [
                "offline-rankings": .init(publicationId: 7, dirEpoch: nil, position: "p7"),
                "offline-profiles": .init(publicationId: 7, dirEpoch: nil, position: "p7"),
            ]),
            bandPresences: [bandId: .summary],
            bandIds: ["\(BandType.duets.rawValue)|a+b": bandUUID],
            bandSummaries: [bandId: summary]
        )
        let transport = CountingTransport { _ in throw URLError(.notConnectedToInternet) }
        let client = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let defaults = UserDefaults(suiteName: "fst.tests.router.\(UUID().uuidString)")!
        let session = FestivalSession(
            factory: { client },
            dataRouter: DataSourceRouter(source: source),
            selectionStorage: defaults
        )
        session.dataRouter.updateConnectivity(.online)

        let payload = try await session.bandProfile(bandType: .duets, teamKey: "a+b")
        #expect(transport.count == 1)
        #expect(payload.isSummary)
        #expect(payload.detail.teamKey == "a+b")
    }

    @Test func testRivalsLeaderboardAndDetailArtifactsAndOfflineLocalMissNeverCallHTTP() async throws {
        let prevRivals = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileRivals.rawValue)
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileRivals.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevRivals { UserDefaults.standard.set(prevRivals, forKey: SyncDomainSettings.selectedProfileRivals.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileRivals.rawValue) }
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        #expect(OfflineReadRequest.rivalsLeaderboard(accountId: "p1").requiredArtifacts == ["p.rivals_lb"])
        #expect(OfflineReadRequest.rivalDetail(accountId: "p1", rivalId: "r1").requiredArtifacts == ["p.rivals_all"])

        let player = try JSONDecoder().decode(
            SelectedPlayerIdentity.self,
            from: Data(#"{"accountId":"0123456789abcdef0123456789abcdef","displayName":"Player One"}"#.utf8)
        )
        let lbJSON = Data(#"{"instruments":{"Solo_Guitar":{"totalscore":{"instrument":"Solo_Guitar","rankBy":"totalscore","userRank":5,"above":[],"below":[]}}}}"#.utf8)
        let source = ConfigurableSource(
            coverage: .init(domains: ["offline-rankings": .init(publicationId: 7, dirEpoch: nil, position: "p7")]),
            playerPresences: [player.accountId: .selectedPack(artifacts: ["p.rivals_lb"])],
            subjectPublications: ["p:\(player.accountId)": 7],
            documents: ["p:\(player.accountId)|p.rivals_lb": lbJSON]
        )
        let transport = CountingTransport { _ in throw URLError(.notConnectedToInternet) }
        let client = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let session = FestivalSession(
            factory: { client },
            dataRouter: DataSourceRouter(source: source),
            debugSelectedPlayer: player
        )
        session.dataRouter.updateConnectivity(.offline)

        // leaderboardRivals succeeds locally with only p.rivals_lb committed (0 HTTP).
        let lb = try await session.leaderboardRivals(instrument: .lead, rankBy: .totalscore)
        #expect(lb.userRank == 5)
        #expect(transport.count == 0)

        // leaderboardRivalDetail requires p.rivals_all, so it throws unavailable offline (0 HTTP).
        do {
            _ = try await session.leaderboardRivalDetail(instrument: .lead, rivalId: "r1")
            Issue.record("Expected OfflineRoutingError.unavailable")
        } catch let error as OfflineRoutingError {
            if case .unavailable = error {} else { Issue.record("Unexpected error: \(error)") }
        }
        #expect(transport.count == 0)

        // Offline local miss on rankings (domain coverage present, shard missing) throws unavailable (0 HTTP).
        do {
            _ = try await session.rankings(instrument: .lead, rankBy: .totalscore, page: 1, pageSize: 25)
            Issue.record("Expected OfflineRoutingError.unavailable")
        } catch let error as OfflineRoutingError {
            if case .unavailable = error {} else { Issue.record("Unexpected error: \(error)") }
        }
        #expect(transport.count == 0)
    }

    @Test func testCommittedRankingCoverageChecksActualShardsNotJustToggle() async {
        let prev = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prev { UserDefaults.standard.set(prev, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }
        let source = ConfigurableSource(
            coverage: .init(domains: ["offline-rankings": .init(publicationId: 7, dirEpoch: nil, position: "p7")]),
            committedPlayerRankScopes: ["Solo_Guitar|2"],
            committedBandRankScopes: ["\(BandType.duets.rawValue)|2"]
        )
        let router = DataSourceRouter(source: source)
        let playerScopes = await router.committedPlayerRankingScopes(instruments: [.lead, .bass], metrics: ["totalscore", "adjusted"])
        #expect(playerScopes.contains("\(Instrument.lead.rawValue)|totalscore"))
        #expect(!(playerScopes.contains("\(Instrument.bass.rawValue)|totalscore")))
        #expect(!(playerScopes.contains("\(Instrument.lead.rawValue)|adjusted")))

        let resolvePlayer = ProfileLinkCapabilities.resolve(
            tier: .leaderboardSummary, connectivity: .offline,
            isRankingAvailable: { link in
                if case let .fullRankings(instrument, rankBy) = link {
                    return playerScopes.contains("\(instrument.rawValue)|\(rankBy)")
                }
                return false
            }
        )
        #expect(!(resolvePlayer(.fullRankings(.lead, rankBy: "totalscore")).isGated))
        #expect(resolvePlayer(.fullRankings(.bass, rankBy: "totalscore")) == .gated(.fullRankings(.bass, rankBy: "totalscore"), .rankingsNotSynced))

        let bandMetrics = await router.committedBandRankingMetrics(bandType: .duets)
        #expect(bandMetrics == [.totalscore])
        let resolveBand = ProfileLinkCapabilities.resolve(
            tier: .leaderboardSummary, connectivity: .offline,
            isRankingAvailable: { link in
                if case let .bandRankings(_, metric, _) = link { return bandMetrics.contains(metric) }
                return false
            }
        )
        #expect(!(resolveBand(.bandRankings(.duets, rankBy: .totalscore, page: 1)).isGated))
        #expect(resolveBand(.bandRankings(.duets, rankBy: .adjusted, page: 1)) == .gated(.bandRankings(.duets, rankBy: .adjusted, page: 1), .rankingsNotSynced))
    }
}
}
