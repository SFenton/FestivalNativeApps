#if os(macOS)
import AppKit
import CryptoKit
import Foundation
import SwiftUI
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

private final class TransitionRequestTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [String] = []
    private var _failBandProfile = false
    private let handler: @Sendable (URLRequest, Bool) throws -> HTTPResult

    init(handler: @escaping @Sendable (URLRequest, Bool) throws -> HTTPResult) {
        self.handler = handler
    }

    var requests: [String] {
        lock.lock(); defer { lock.unlock() }
        return _requests
    }

    var failBandProfile: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _failBandProfile }
        set { lock.lock(); defer { lock.unlock() }; _failBandProfile = newValue }
    }

    func resetRequests() {
        lock.lock(); defer { lock.unlock() }
        _requests.removeAll()
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        let path = request.url?.path ?? ""
        let shouldFail = lock.withLock {
            _requests.append(path)
            return _failBandProfile
        }
        return try handler(request, shouldFail)
    }
}

private let sampleBandId = "f6cbe362-6e9f-507c-b2c3-81b571fd222e"
private let sampleTeamKey = "a:b"

private let sampleBandDetailJSON = """
{"bandId":"\(sampleBandId)","comboId":null,"teamKey":"\(sampleTeamKey)",
 "members":[{"accountId":"a","displayName":"Ana","instruments":["Solo_Guitar","Solo_Drums"]},
            {"accountId":"b","displayName":"Ben","instruments":["Solo_Bass"]}],
 "configurations":[],"songsPlayed":1420,"totalChartedSongs":1640,"coverage":0.87,
 "rawSkillRating":0.03,"adjustedSkillRating":0.03,"adjustedSkillRank":7,
 "weightedRating":0.04,"weightedRank":26,"fcRate":0.125,"fcRateRank":51,
 "totalScore":123456789,"totalScoreRank":3,"avgAccuracy":988000,"fullComboCount":12,
 "avgStars":6,"bestRank":3,"avgRank":12.34,"rawWeightedRating":0.04,"computedAt":"2026-12-18T00:00:00Z"}
"""

private let sampleSongsJSON = """
{"count":1,"currentSeason":10,"songs":[{"songId":"song-1","title":"Pulse","artist":"Fixture Artist","year":2019,"difficulty":{"guitar":5}}]}
"""

private let sampleBandHistoryJSON = """
{"bandType":"Band_Duets","teamKey":"\(sampleTeamKey)","days":30,"history":[],"historyStatus":"ok","historyMessage":null}
"""

private let sampleBandExtremesJSON = """
{"bandType":"Band_Duets","teamKey":"\(sampleTeamKey)","limit":5,
 "best":[{"songId":"song-1","comboId":null,"rank":2,"totalEntries":200,"percentile":1.0,"score":95000,"accuracy":970000,"isFullCombo":true,"stars":5,"season":10,"endTime":null}],
 "worst":[]}
"""

private func okJSON(_ json: String, publicationId: Int = 123) -> HTTPResult {
    HTTPResult(
        status: 200,
        data: Data(json.utf8),
        headers: [
            "Content-Type": "application/json",
            "X-FST-Publication-Id": "\(publicationId)",
        ]
    )
}

private func bandTransport(publicationId: Int = 123) -> TransitionRequestTransport {
    TransitionRequestTransport { request, shouldFailBandProfile in
        let path = request.url?.path ?? ""
        if path == "/api/publication" {
            return okJSON(
                #"{"contractVersion":1,"publicationId":\#(publicationId),"publishedScrapeId":\#(publicationId),"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#,
                publicationId: publicationId
            )
        }
        if path == "/api/songs" {
            return okJSON(sampleSongsJSON, publicationId: publicationId)
        }
        if path == "/api/rankings/bands/Band_Duets" {
            if shouldFailBandProfile {
                return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
            }
            return okJSON(
                #"{"bandType":"Band_Duets","rankBy":"totalscore","page":1,"pageSize":1,"totalTeams":100,"totalPages":4,"entries":[],"selectedBandEntry":\#(sampleBandDetailJSON)}"#,
                publicationId: publicationId
            )
        }
        if path.hasPrefix("/api/rankings/bands/Band_Duets/") && path.hasSuffix("/history") {
            return okJSON(sampleBandHistoryJSON, publicationId: publicationId)
        }
        if path.hasPrefix("/api/rankings/bands/Band_Duets/") && path.hasSuffix("/songs") {
            return okJSON(sampleBandExtremesJSON, publicationId: publicationId)
        }
        if path == "/api/rankings/Solo_Guitar" {
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let page = Int(query.first(where: { $0.name == "page" })?.value ?? "1") ?? 1
            let entryRank = (page - 1) * 25 + 1
            return okJSON(
                """
                {"instrument":"Solo_Guitar","rankBy":"totalscore","page":\(page),"pageSize":25,"totalAccounts":400,
                 "entries":[{"accountId":"acct-\(page)","displayName":"Live Player Page \(page)","songsPlayed":100,"totalChartedSongs":200,"coverage":0.5,
                             "rawSkillRating":0.5,"adjustedSkillRating":0.5,"adjustedSkillRank":\(entryRank),"weightedRating":0.5,"weightedRank":\(entryRank),
                             "fcRate":0.5,"fcRateRank":\(entryRank),"totalScore":5000000,"totalScoreRank":\(entryRank),"maxScorePercent":0.9,"maxScorePercentRank":\(entryRank),
                             "avgAccuracy":980000,"fullComboCount":40,"avgStars":5,"bestRank":1,"avgRank":10.0}]}
                """,
                publicationId: publicationId
            )
        }
        throw URLError(.cannotFindHost)
    }
}

private func offlineFixturesRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("contracts/fixtures/offline-sync")
}

private func loadOfflineFixture(_ name: String) throws -> (OfflineShardRef, OfflineShard) {
    let root = offlineFixturesRoot()
    let wire = try Data(contentsOf: root.appendingPathComponent("\(name).bin"))
    let raw = try Data(contentsOf: root.appendingPathComponent("\(name).raw.json"))
    let sha = SHA256.hash(data: wire).map { String(format: "%02x", $0) }.joined()
    let probe = try JSONDecoder().decode(OfflineShard.self, from: raw)
    let c = probe.cols
    let rows: Int
    switch probe.domain {
    case "offline-meta": rows = c.key.count
    case "offline-dir": rows = c.ord.count
    case "offline-boards", "offline-bandboards": rows = c.row.rank.count
    default: rows = c.stat.subject.count
    }
    let ref = OfflineShardRef(shardKey: probe.shard, sha256: sha, wireBytes: wire.count, rawBytes: raw.count, rows: rows)
    return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: probe.domain, dirEpoch: probe.dirEpoch))
}

private func makeAccountDirShard(count: Int, publicationId: Int = 123) throws -> (OfflineShardRef, OfflineShard) {
    let ords = Array(0..<count)
    let ids = (1...count).map { String(format: "%032d", $0) }
    let names = (1...count).map { "Offline Player \($0)" }
    let folds = (1...count).map { "offline player \($0)" }
    let rawDict: [String: Any] = [
        "fmt": "fstc/1",
        "domain": "offline-dir",
        "shard": "acct:0",
        "pub": publicationId,
        "dirEpoch": 1,
        "cols": [
            "ord": ords,
            "id": ids,
            "name": names,
            "fold": folds,
        ],
    ]
    let raw = try JSONSerialization.data(withJSONObject: rawDict)
    let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
    let ref = OfflineShardRef(shardKey: "acct:0", sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: count)
    return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-dir", dirEpoch: 1))
}

private func makeBandProfileSummaryShard(publicationId: Int = 123) throws -> (OfflineShardRef, OfflineShard) {
    let rawDict: [String: Any] = [
        "fmt": "fstc/1",
        "domain": "offline-profiles",
        "shard": "prof:b:0",
        "pub": publicationId,
        "dirEpoch": 1,
        "cols": [
            "scopeKind": [1],
            "code": ["Band_Duets"],
            "metric": [2],
            "totalRanked": [100],
            "rowStart": [0],
            "rowCount": [1],
            "stat": [
                "subject": [0],
                "rank": [3],
                "score": [123_456_789],
                "pct": [988_000],
                "fc": [12],
                "played": [1420],
                "payload": [NSNull()],
            ],
        ],
    ]
    let raw = try JSONSerialization.data(withJSONObject: rawDict)
    let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
    let ref = OfflineShardRef(shardKey: "prof:b:0", sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: 1)
    return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-profiles", dirEpoch: 1))
}

private func makeRankingShard(shardKey: String, scope: String, metric: Int, count: Int, publicationId: Int = 123) throws -> (OfflineShardRef, OfflineShard) {
    let subjects = Array(0..<count)
    let ranks = Array(1...count)
    let scores = (1...count).map { 1_000_000 - $0 * 100 }
    let pcts = Array(repeating: 980_000, count: count)
    let fcs = Array(repeating: 20, count: count)
    let played = Array(repeating: 50, count: count)
    let payloads = (1...count).map { i in
        """
        {"accountId":"\(String(format: "%032d", i))","displayName":"Offline Player \(i)","songsPlayed":50,"totalChartedSongs":100,"coverage":0.5,"rawSkillRating":0.5,"adjustedSkillRating":0.5,"adjustedSkillRank":\(i),"weightedRating":0.5,"weightedRank":\(i),"fcRate":0.5,"fcRateRank":\(i),"totalScore":\(1_000_000 - i * 100),"totalScoreRank":\(i),"maxScorePercent":0.9,"maxScorePercentRank":\(i),"avgAccuracy":980000,"fullComboCount":20,"avgStars":5,"bestRank":1,"avgRank":5.0}
        """
    }
    let rawDict: [String: Any] = [
        "fmt": "fstc/1",
        "domain": "offline-rankings",
        "shard": shardKey,
        "pub": publicationId,
        "dirEpoch": 1,
        "cols": [
            "scopeKind": [0],
            "code": [scope],
            "metric": [metric],
            "totalRanked": [count],
            "rowStart": [0],
            "rowCount": [count],
            "stat": [
                "subject": subjects,
                "rank": ranks,
                "score": scores,
                "pct": pcts,
                "fc": fcs,
                "played": played,
                "payload": payloads,
            ],
        ],
    ]
    let raw = try JSONSerialization.data(withJSONObject: rawDict)
    let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
    let ref = OfflineShardRef(shardKey: shardKey, sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: count)
    return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-rankings", dirEpoch: 1))
}

private func makeSubjectDocShard(artifactKey: String, scopedJSON: String, publicationId: Int = 123) throws -> (OfflineShardRef, OfflineShard) {
    let raw = Data("""
    {"fmt":"fstc/1","domain":"offline-subjects","shard":"\(artifactKey)","pub":\(publicationId),"dirEpoch":null,"doc":{"scopes":{"":\(scopedJSON)}}}
    """.utf8)
    let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
    let ref = OfflineShardRef(shardKey: artifactKey, sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: 1)
    return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-subjects", dirEpoch: nil))
}

private func makeSeededSongsStore(publicationId: Int = 123) async throws -> (SongsSyncStore, URL) {
    let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("fst-transitions-\(UUID().uuidString)", isDirectory: true)
    let songsDir = tempRoot.appendingPathComponent("Sync/Songs/v1", isDirectory: true)
    try FileManager.default.createDirectory(at: songsDir, withIntermediateDirectories: true)
    let store = SongsSyncStore(rootDirectory: songsDir)
    let songJSON = Data(#"{"songId":"song-1","title":"Pulse","artist":"Fixture Artist","year":2019,"difficulty":{"guitar":5}}"#.utf8)
    let item = SyncSongsItem(
        songId: "song-1",
        sha256: SHA256.hash(data: songJSON).map { String(format: "%02x", $0) }.joined(),
        songJSON: songJSON
    )
    let domain = SyncSongsDomain(
        status: .ready,
        position: "epoch.\(publicationId)",
        publicationId: publicationId,
        currentSeason: 10,
        totalCount: 1,
        manifestDigest: SongsSyncStore.manifestDigest(items: ["song-1": item]),
        reset: true,
        items: [item],
        removed: []
    )
    _ = try await store.apply(domain, cursor: "c\(publicationId)", etag: nil)
    return (store, tempRoot)
}

@MainActor
private func waitForCondition(
    _ label: @autoclosure () -> String = "hosted condition",
    timeout: Duration = .seconds(10),
    _ predicate: @MainActor () -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if predicate() { return }
        try await Task.sleep(for: .milliseconds(30))
    }
    throw NSError(
        domain: "OfflineTransitionsHostedTests.waitForCondition",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for \(label())"]
    )
}

// MARK: - Tests

extension SyncDomainSerializedTests {
@MainActor
@Suite(.serialized)
struct OfflineTransitionsHostedTests {
    @Test func bandDetailOfflinePolicyGatesFullToOfflineAndAllowsSelectedSynced() {
        #expect(BandDetailOfflinePolicy.allowsSongNavigation(connectivity: .online, summary: false, tier: .leaderboardSummary, hasCatalogSong: true))
        #expect(!BandDetailOfflinePolicy.allowsSongNavigation(connectivity: .online, summary: true, tier: .leaderboardSummary, hasCatalogSong: true))
        #expect(BandDetailOfflinePolicy.allowsSongNavigation(connectivity: .offline, summary: false, tier: .selectedSynced, hasCatalogSong: true))
        #expect(!BandDetailOfflinePolicy.allowsSongNavigation(connectivity: .offline, summary: false, tier: .selectedSynced, hasCatalogSong: false))
        #expect(!BandDetailOfflinePolicy.allowsSongNavigation(connectivity: .offline, summary: false, tier: .leaderboardSummary, hasCatalogSong: true))
        #expect(!BandDetailOfflinePolicy.allowsSongNavigation(connectivity: .offline, summary: true, tier: .selectedSynced, hasCatalogSong: true))

        let summaryNotice = OfflineSyncAvailability.make(surface: .selectedProfileScores, reason: .notYetSynced(.selectedProfileScores))
        let retainSummary = BandDetailOfflinePolicy.retainsGatedFullDetail(
            route: .summary(inlineSyncNotice: summaryNotice), hasFullDetail: true, isLoaded: true, connectivity: .offline
        )
        #expect(retainSummary.retain && retainSummary.summary && retainSummary.notice == summaryNotice)

        let retainUnavailable = BandDetailOfflinePolicy.retainsGatedFullDetail(
            route: .unavailable(.profileDetailRequiresConnection(.bandExtremes)),
            hasFullDetail: true, isLoaded: true, connectivity: .offline
        )
        #expect(retainUnavailable.retain && retainUnavailable.summary && retainUnavailable.notice == nil)

        let onlineReset = BandDetailOfflinePolicy.retainsGatedFullDetail(
            route: .live(fallback: .none), hasFullDetail: true, isLoaded: true, connectivity: .online
        )
        #expect(!onlineReset.retain && !onlineReset.summary && onlineReset.notice == nil)
    }

    @Test func bandDetailRecoversAutomaticallyFromOfflineFailureOnReconnect() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = bandTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await makeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.band-recover-online.\(UUID().uuidString)"))
        let session = FestivalSession(
            factory: { api },
            songsStore: songsStore,
            dataRouter: router,
            selectionStorage: defaults
        )
        router.updateConnectivity(.offline)

        let host = nativeHostedView(
            AnyView(
                NavigationStack {
                    BandDetailScreen(
                        session: session,
                        bandId: sampleBandId,
                        name: "Ana & Ben",
                        bandType: BandType.duets.rawValue,
                        teamKey: sampleTeamKey
                    )
                }
            ),
            size: CGSize(width: 680, height: 1000)
        )
        let window = nativeHostedWindow(host, size: CGSize(width: 680, height: 1000))
        defer { window.orderOut(nil) }

        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            return nodes.contains { $0.spokenName.localizedCaseInsensitiveContains("Unavailable") || $0.spokenName.localizedCaseInsensitiveContains("Offline") }
        }
        #expect(transport.requests.isEmpty)

        router.updateConnectivity(.online)
        _ = try await nativeHostedSettle(host, untilText: ["Band Statistics", "Pulse"], timeout: .seconds(15))
        let nodes = macAccessibilityTree(host)
        let songRow = try #require(nodes.first { $0.identifier == "fst.band.song-row.song-1" })
        #expect(songRow.isEnabled)
    }

    @Test func bandDetailRecoversAutomaticallyFromOfflineFailureOnSQLiteCommit() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = bandTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await makeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.band-recover-sqlite.\(UUID().uuidString)"))
        let session = FestivalSession(
            factory: { api },
            songsStore: songsStore,
            dataRouter: router,
            selectionStorage: defaults,
            debugSelectedBand: SelectedBandIdentity(bandType: .duets, teamKey: sampleTeamKey, displayName: "Ana & Ben")
        )
        router.updateConnectivity(.offline)

        let host = nativeHostedView(
            AnyView(
                NavigationStack {
                    BandDetailScreen(
                        session: session,
                        bandId: sampleBandId,
                        name: "Ana & Ben",
                        bandType: BandType.duets.rawValue,
                        teamKey: sampleTeamKey
                    )
                }
            ),
            size: CGSize(width: 680, height: 1000)
        )
        let window = nativeHostedWindow(host, size: CGSize(width: 680, height: 1000))
        defer { window.orderOut(nil) }

        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            return nodes.contains { $0.spokenName.localizedCaseInsensitiveContains("Unavailable") || $0.spokenName.localizedCaseInsensitiveContains("Offline") }
        }
        #expect(transport.requests.isEmpty)

        // Commit the selected band's full offline profile & extremes into real SQLite while still offline.
        let subjectKey = "b:\(sampleBandId)"
        let (acctRef, acct) = try loadOfflineFixture("dir-acct")
        let (bandRef, band) = try loadOfflineFixture("dir-band")
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [acctRef, bandRef])],
            shards: ["offline-dir": [acctRef.shardKey: acct, bandRef.shardKey: band]]
        ))
        let (profRef, prof) = try makeSubjectDocShard(artifactKey: "b.profile", scopedJSON: sampleBandDetailJSON)
        let (rowsRef, rows) = try makeSubjectDocShard(artifactKey: "b.song_rows", scopedJSON: #"{"bandType":"Band_Duets","teamKey":"a:b","rows":[]}"#)
        let (extRef, ext) = try makeSubjectDocShard(artifactKey: "b.extremes", scopedJSON: sampleBandExtremesJSON)
        let (histRef, hist) = try makeSubjectDocShard(artifactKey: "b.rank_history", scopedJSON: sampleBandHistoryJSON)
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: nil, shards: [profRef, rowsRef, extRef, histRef])],
            shards: [subjectKey: [profRef.shardKey: prof, rowsRef.shardKey: rows, extRef.shardKey: ext, histRef.shardKey: hist]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))
        session.bumpSyncRevisions([.offlineData])

        _ = try await nativeHostedSettle(host, untilText: ["Band Statistics", "Pulse"], timeout: .seconds(15))
        #expect(transport.requests.isEmpty)
        let songRow = try #require(macAccessibilityTree(host).first { $0.identifier == "fst.band.song-row.song-1" })
        #expect(songRow.isEnabled)
    }

    @Test func bandDetailFullToOfflineRetainsAndGatesSongRowsThenRecoversOnline() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let (acctRef, acct) = try loadOfflineFixture("dir-acct")
        let (bandRef, band) = try loadOfflineFixture("dir-band")
        let (profRef, prof) = try makeBandProfileSummaryShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [acctRef, bandRef]),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": [acctRef.shardKey: acct, bandRef.shardKey: band],
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = bandTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await makeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.band-full-to-offline.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let host = nativeHostedView(
            AnyView(
                NavigationStack {
                    BandDetailScreen(
                        session: session,
                        bandId: sampleBandId,
                        name: "Ana & Ben",
                        bandType: BandType.duets.rawValue,
                        teamKey: sampleTeamKey
                    )
                }
            ),
            size: CGSize(width: 680, height: 1000)
        )
        let window = nativeHostedWindow(host, size: CGSize(width: 680, height: 1000))
        defer { window.orderOut(nil) }

        _ = try await nativeHostedSettle(host, untilText: ["Band Statistics", "Pulse"], timeout: .seconds(15))
        let onlineRow = try #require(macAccessibilityTree(host).first { $0.identifier == "fst.band.song-row.song-1" })
        #expect(onlineRow.isEnabled)

        // Flip offline: mounted detail & song rows must be retained AND gated with 0 HTTP calls.
        transport.resetRequests()
        router.updateConnectivity(.offline)
        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            let hasSummaryNote = nodes.contains { $0.identifier == "fst.band.offline-summary-note" }
            let gatedRow = nodes.first { $0.identifier == "fst.band.song-row.song-1" }
            return hasSummaryNote && gatedRow != nil && gatedRow?.isEnabled == false
        }
        #expect(transport.requests.isEmpty)

        // Flip back online: summary note clears and song row re-enables in place with 0 HTTP calls.
        router.updateConnectivity(.online)
        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            let hasSummaryNote = nodes.contains { $0.identifier == "fst.band.offline-summary-note" }
            let row = nodes.first { $0.identifier == "fst.band.song-row.song-1" }
            return !hasSummaryNote && row?.isEnabled == true
        }
        #expect(transport.requests.isEmpty)

        // An online sync-only `.offlineData` bump on already-loaded full detail must issue 0 HTTP calls.
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(200))
        #expect(transport.requests.isEmpty)
    }

    @Test func bandDetailOnlineSyncOnlyOfflineDataWithFailedSectionsAndEmptyLookupDoesNotReload() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = TransitionRequestTransport { request, shouldFailSections in
            let path = request.url?.path ?? ""
            if path == "/api/publication" {
                return okJSON(#"{"contractVersion":1,"publicationId":123,"publishedScrapeId":123,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#)
            }
            if path == "/api/songs" {
                if shouldFailSections {
                    return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
                }
                return okJSON(sampleSongsJSON)
            }
            if path == "/api/rankings/bands/Band_Duets" {
                return okJSON(#"{"bandType":"Band_Duets","rankBy":"totalscore","page":1,"pageSize":1,"totalTeams":100,"totalPages":4,"entries":[],"selectedBandEntry":\#(sampleBandDetailJSON)}"#)
            }
            if path.hasPrefix("/api/rankings/bands/Band_Duets/") && path.hasSuffix("/history") {
                if shouldFailSections {
                    return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
                }
                return okJSON(sampleBandHistoryJSON)
            }
            if path.hasPrefix("/api/rankings/bands/Band_Duets/") && path.hasSuffix("/songs") {
                if shouldFailSections {
                    return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
                }
                return okJSON(sampleBandExtremesJSON)
            }
            throw URLError(.cannotFindHost)
        }
        transport.failBandProfile = true
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.band-failed-sections.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let host = nativeHostedView(
            AnyView(
                NavigationStack {
                    BandDetailScreen(
                        session: session,
                        bandId: sampleBandId,
                        name: "Ana & Ben",
                        bandType: BandType.duets.rawValue,
                        teamKey: sampleTeamKey
                    )
                }
            ),
            size: CGSize(width: 680, height: 1000)
        )
        let window = nativeHostedWindow(host, size: CGSize(width: 680, height: 1000))
        defer { window.orderOut(nil) }

        try await waitForCondition("initial failed sections") {
            let nodes = macAccessibilityTree(host)
            return nodes.contains { $0.identifier == "fst.band.statistics-section" }
                && nodes.filter { $0.identifier == "fst.service-status.inline" }.count >= 2
        }

        // Sync-only `.offlineData` bumps while already online must NOT retry failed history/songs or empty song lookup.
        transport.resetRequests()
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(200))
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(200))
        #expect(transport.requests.isEmpty)

        // Genuine `.online -> .offline -> .online` recovery DOES retry failed sections and empty song lookup.
        transport.failBandProfile = false
        router.updateConnectivity(.offline)
        try await waitForCondition("offline summary note") {
            macAccessibilityTree(host).contains { $0.identifier == "fst.band.offline-summary-note" }
        }
        #expect(transport.requests.isEmpty)

        router.updateConnectivity(.online)
        try await waitForCondition("online recovered song row") {
            let row = macAccessibilityTree(host).first { $0.identifier == "fst.band.song-row.song-1" }
            return row?.isEnabled == true
        }
        #expect(transport.requests.contains("/api/songs"))
        #expect(transport.requests.contains { $0.hasSuffix("/history") })
        #expect(transport.requests.contains { $0.hasSuffix("/songs") })
    }

    @Test func bandDetailCancelledOnlineRecoveryRetriesHistoryWithoutStrandingSpinner() async throws {
        final class SuspendedHistoryTransport: HTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var _requests: [String] = []
            private var _failSections = true
            private var _suspendNextHistory = false
            private var _suspendedContinuation: CheckedContinuation<HTTPResult, Error>?

            var requests: [String] { lock.withLock { _requests } }
            var isHistorySuspended: Bool { lock.withLock { _suspendedContinuation != nil } }

            func resetRequests() { lock.withLock { _requests.removeAll() } }

            func configureRecoveryWithSuspendedFirstHistory() {
                lock.withLock {
                    _failSections = false
                    _suspendNextHistory = true
                }
            }

            func resumeSuspendedHistory(throwing error: Error) {
                let continuation: CheckedContinuation<HTTPResult, Error>? = lock.withLock {
                    let cont = _suspendedContinuation
                    _suspendedContinuation = nil
                    return cont
                }
                continuation?.resume(throwing: error)
            }

            func send(_ request: URLRequest) async throws -> HTTPResult {
                let path = request.url?.path ?? ""
                let (failSections, suspend) = lock.withLock { () -> (Bool, Bool) in
                    _requests.append(path)
                    let shouldSuspend = _suspendNextHistory && path.hasSuffix("/history")
                    if shouldSuspend { _suspendNextHistory = false }
                    return (_failSections, shouldSuspend)
                }
                if suspend {
                    return try await withCheckedThrowingContinuation { continuation in
                        lock.withLock { _suspendedContinuation = continuation }
                    }
                }
                if path == "/api/publication" {
                    return okJSON(#"{"contractVersion":1,"publicationId":123,"publishedScrapeId":123,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#)
                }
                if path == "/api/songs" {
                    if failSections {
                        return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
                    }
                    return okJSON(sampleSongsJSON)
                }
                if path == "/api/rankings/bands/Band_Duets" {
                    return okJSON(#"{"bandType":"Band_Duets","rankBy":"totalscore","page":1,"pageSize":1,"totalTeams":100,"totalPages":4,"entries":[],"selectedBandEntry":\#(sampleBandDetailJSON)}"#)
                }
                if path.hasPrefix("/api/rankings/bands/Band_Duets/") && path.hasSuffix("/history") {
                    if failSections {
                        return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
                    }
                    return okJSON(sampleBandHistoryJSON)
                }
                if path.hasPrefix("/api/rankings/bands/Band_Duets/") && path.hasSuffix("/songs") {
                    if failSections {
                        return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
                    }
                    return okJSON(sampleBandExtremesJSON)
                }
                throw URLError(.cannotFindHost)
            }
        }

        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = SuspendedHistoryTransport()
        defer { transport.resumeSuspendedHistory(throwing: CancellationError()) }
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.band-cancelled-recovery.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let host = nativeHostedView(
            AnyView(
                NavigationStack {
                    BandDetailScreen(
                        session: session,
                        bandId: sampleBandId,
                        name: "Ana & Ben",
                        bandType: BandType.duets.rawValue,
                        teamKey: sampleTeamKey
                    )
                }
            ),
            size: CGSize(width: 680, height: 1000)
        )
        let window = nativeHostedWindow(host, size: CGSize(width: 680, height: 1000))
        defer { window.orderOut(nil) }

        try await waitForCondition("initial failed sections") {
            let nodes = macAccessibilityTree(host)
            return nodes.contains { $0.identifier == "fst.band.statistics-section" }
                && nodes.filter { $0.identifier == "fst.service-status.inline" }.count >= 2
        }

        // Go offline, then reconnect with the first `/history` recovery suspended in flight.
        router.updateConnectivity(.offline)
        try await waitForCondition("offline summary note") {
            macAccessibilityTree(host).contains { $0.identifier == "fst.band.offline-summary-note" }
        }
        transport.configureRecoveryWithSuspendedFirstHistory()
        transport.resetRequests()
        router.updateConnectivity(.online)
        try await waitForCondition("suspended history recovery") { transport.isHistorySuspended }

        // Trigger another `.offlineData` revision while `/history` is suspended, cancelling SwiftUI's `.task(id:)`.
        // The restarted task must retry `/history` (never leaving it stuck in `.loading`), finish `/songs` + `/api/songs`,
        // and settle cleanly.
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(50))
        transport.resumeSuspendedHistory(throwing: CancellationError())

        try await waitForCondition("recovered history and song row after cancelled recovery") {
            let nodes = macAccessibilityTree(host)
            let hasHistoryLoaded = nodes.contains { $0.identifier == "fst.band.history-empty" }
            let row = nodes.first { $0.identifier == "fst.band.song-row.song-1" }
            return hasHistoryLoaded && row?.isEnabled == true
        }
        let historyAttempts = transport.requests.filter { $0.hasSuffix("/history") }.count
        #expect(historyAttempts >= 2)

        // Subsequent online-only `.offlineData` bumps after recovery completes must still emit 0 HTTP requests.
        transport.resetRequests()
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(200))
        #expect(transport.requests.isEmpty)
    }

    @Test func bandDetailOverlappingCancellationsAcrossOfflineReconnectNeverStrandHistoryOrSongs() async throws {
        final class OverlappingCancellationTransport: HTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var _requests: [String] = []
            private var _failSections = true
            private var _suspendHistoryCount = 0
            private var _suspendSongsCount = 0
            private var _suspendedHistory: [CheckedContinuation<HTTPResult, Error>] = []
            private var _suspendedSongs: [CheckedContinuation<HTTPResult, Error>] = []

            var requests: [String] { lock.withLock { _requests } }
            var suspendedHistoryCount: Int { lock.withLock { _suspendedHistory.count } }
            var suspendedSongsCount: Int { lock.withLock { _suspendedSongs.count } }

            func resetRequests() { lock.withLock { _requests.removeAll() } }

            func configure(failSections: Bool, suspendHistory: Int = 0, suspendSongs: Int = 0) {
                lock.withLock {
                    _failSections = failSections
                    _suspendHistoryCount = suspendHistory
                    _suspendSongsCount = suspendSongs
                }
            }

            func resumeAllSuspendedHistory(throwing error: Error) {
                let continuations: [CheckedContinuation<HTTPResult, Error>] = lock.withLock {
                    let list = _suspendedHistory
                    _suspendedHistory.removeAll()
                    return list
                }
                for continuation in continuations { continuation.resume(throwing: error) }
            }

            func resumeAllSuspendedSongs(throwing error: Error) {
                let continuations: [CheckedContinuation<HTTPResult, Error>] = lock.withLock {
                    let list = _suspendedSongs
                    _suspendedSongs.removeAll()
                    return list
                }
                for continuation in continuations { continuation.resume(throwing: error) }
            }

            func send(_ request: URLRequest) async throws -> HTTPResult {
                let path = request.url?.path ?? ""
                let (failSections, suspendHistory, suspendSongs) = lock.withLock { () -> (Bool, Bool, Bool) in
                    _requests.append(path)
                    var holdHistory = false
                    var holdSongs = false
                    if _suspendHistoryCount > 0 && path.hasSuffix("/history") {
                        _suspendHistoryCount -= 1
                        holdHistory = true
                    }
                    if _suspendSongsCount > 0 && path.hasSuffix("/songs") {
                        _suspendSongsCount -= 1
                        holdSongs = true
                    }
                    return (_failSections, holdHistory, holdSongs)
                }
                if suspendHistory {
                    return try await withCheckedThrowingContinuation { continuation in
                        lock.withLock { _suspendedHistory.append(continuation) }
                    }
                }
                if suspendSongs {
                    return try await withCheckedThrowingContinuation { continuation in
                        lock.withLock { _suspendedSongs.append(continuation) }
                    }
                }
                if path == "/api/publication" {
                    return okJSON(#"{"contractVersion":1,"publicationId":123,"publishedScrapeId":123,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#)
                }
                if path == "/api/songs" {
                    if failSections {
                        return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
                    }
                    return okJSON(sampleSongsJSON)
                }
                if path == "/api/rankings/bands/Band_Duets" {
                    return okJSON(#"{"bandType":"Band_Duets","rankBy":"totalscore","page":1,"pageSize":1,"totalTeams":100,"totalPages":4,"entries":[],"selectedBandEntry":\#(sampleBandDetailJSON)}"#)
                }
                if path.hasPrefix("/api/rankings/bands/Band_Duets/") && path.hasSuffix("/history") {
                    if failSections {
                        return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
                    }
                    return okJSON(sampleBandHistoryJSON)
                }
                if path.hasPrefix("/api/rankings/bands/Band_Duets/") && path.hasSuffix("/songs") {
                    if failSections {
                        return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
                    }
                    return okJSON(sampleBandExtremesJSON)
                }
                throw URLError(.cannotFindHost)
            }
        }

        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = OverlappingCancellationTransport()
        defer {
            transport.resumeAllSuspendedHistory(throwing: CancellationError())
            transport.resumeAllSuspendedSongs(throwing: CancellationError())
        }
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.band-overlap-cancel.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let host = nativeHostedView(
            AnyView(
                NavigationStack {
                    BandDetailScreen(
                        session: session,
                        bandId: sampleBandId,
                        name: "Ana & Ben",
                        bandType: BandType.duets.rawValue,
                        teamKey: sampleTeamKey
                    )
                }
            ),
            size: CGSize(width: 680, height: 1000)
        )
        let window = nativeHostedWindow(host, size: CGSize(width: 680, height: 1000))
        defer { window.orderOut(nil) }

        // Initial load: full detail succeeds while history, songs, and song lookup fail with 503.
        try await waitForCondition("initial failed history and songs sections") {
            let nodes = macAccessibilityTree(host)
            return nodes.contains { $0.identifier == "fst.band.statistics-section" }
                && nodes.filter { $0.identifier == "fst.service-status.inline" }.count >= 2
        }

        // Phase 1: Overlapping cancellation of TWO `/history` requests (A and B) followed by going offline
        // before either A or B returns, verifying history does not strand in `.loading`.
        router.updateConnectivity(.offline)
        try await waitForCondition("first offline transition") {
            macAccessibilityTree(host).contains { $0.identifier == "fst.band.offline-summary-note" }
        }
        transport.configure(failSections: false, suspendHistory: 2, suspendSongs: 2)
        transport.resetRequests()
        router.updateConnectivity(.online)
        try await waitForCondition("history request A suspended") { transport.suspendedHistoryCount == 1 }

        // Bump `.offlineData` while A is still suspended so request B starts while state is `.loading`.
        session.bumpSyncRevisions([.offlineData])
        try await waitForCondition("history request B suspended concurrently with A") { transport.suspendedHistoryCount == 2 }

        // Go offline while BOTH history A and B are suspended, then resume both with CancellationError.
        router.updateConnectivity(.offline)
        try await waitForCondition("offline restored non-loading history state") {
            let nodes = macAccessibilityTree(host)
            return nodes.contains { $0.identifier == "fst.band.offline-summary-note" }
                && nodes.filter { $0.identifier == "fst.service-status.inline" }.count >= 2
        }
        transport.resumeAllSuspendedHistory(throwing: CancellationError())
        try await Task.sleep(for: .milliseconds(50))
        #expect(macAccessibilityTree(host).filter { $0.identifier == "fst.service-status.inline" }.count >= 2)

        // Phase 2: Reconnect online — `/history` now succeeds, and TWO `/songs` requests (A and B)
        // overlap before going offline while both are suspended.
        router.updateConnectivity(.online)
        try await waitForCondition("history recovered and songs request A suspended") {
            transport.suspendedSongsCount == 1
                && macAccessibilityTree(host).contains { $0.identifier == "fst.band.history-empty" }
        }
        session.bumpSyncRevisions([.offlineData])
        try await waitForCondition("songs request B suspended concurrently with A") { transport.suspendedSongsCount == 2 }

        router.updateConnectivity(.offline)
        try await waitForCondition("offline restored non-loading songs state") {
            let nodes = macAccessibilityTree(host)
            return nodes.contains { $0.identifier == "fst.band.offline-summary-note" }
                && nodes.contains { $0.identifier == "fst.band.history-empty" }
                && nodes.filter { $0.identifier == "fst.service-status.inline" }.count >= 1
        }
        transport.resumeAllSuspendedSongs(throwing: CancellationError())
        try await Task.sleep(for: .milliseconds(50))
        #expect(macAccessibilityTree(host).contains { $0.identifier == "fst.service-status.inline" })

        // Phase 3: Reconnect online — songs + catalog lookup now succeed without stranding any spinner.
        router.updateConnectivity(.online)
        try await waitForCondition("songs and lookup recovered after overlapping cancellations") {
            let nodes = macAccessibilityTree(host)
            let hasHistory = nodes.contains { $0.identifier == "fst.band.history-empty" }
            let songRow = nodes.first { $0.identifier == "fst.band.song-row.song-1" }
            return hasHistory && songRow?.isEnabled == true
        }
        #expect(transport.requests.filter { $0.hasSuffix("/history") }.count >= 3)
        #expect(transport.requests.filter { $0.hasSuffix("/songs") }.count >= 3)

        // Subsequent online-only `.offlineData` bump must emit 0 HTTP requests (no self-triggered `.songs` reload).
        transport.resetRequests()
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(200))
        #expect(transport.requests.isEmpty)
    }

    @Test func bandDetailSummaryToFullTransitionsInPlaceOnReconnect() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let (acctRef, acct) = try loadOfflineFixture("dir-acct")
        let (bandRef, band) = try loadOfflineFixture("dir-band")
        let (profRef, prof) = try makeBandProfileSummaryShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [acctRef, bandRef]),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": [acctRef.shardKey: acct, bandRef.shardKey: band],
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = bandTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await makeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.band-summary-to-full.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let host = nativeHostedView(
            AnyView(
                NavigationStack {
                    BandDetailScreen(
                        session: session,
                        bandId: sampleBandId,
                        name: "Ana & Ben",
                        bandType: BandType.duets.rawValue,
                        teamKey: sampleTeamKey
                    )
                }
            ),
            size: CGSize(width: 680, height: 1000)
        )
        let window = nativeHostedWindow(host, size: CGSize(width: 680, height: 1000))
        defer { window.orderOut(nil) }

        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            return nodes.contains { $0.identifier == "fst.band.offline-summary-note" }
                && nodes.contains { $0.identifier == "fst.band.extremes.offline" }
        }
        #expect(transport.requests.isEmpty)

        router.updateConnectivity(.online)
        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            let hasSummaryNote = nodes.contains { $0.identifier == "fst.band.offline-summary-note" }
            let row = nodes.first { $0.identifier == "fst.band.song-row.song-1" }
            return !hasSummaryNote && row?.isEnabled == true
        }
    }

    @Test func bandDetailSummaryToFailedReconnectPreservesSummaryNoticeThenRecovers() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let (acctRef, acct) = try loadOfflineFixture("dir-acct")
        let (bandRef, band) = try loadOfflineFixture("dir-band")
        let (profRef, prof) = try makeBandProfileSummaryShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [acctRef, bandRef]),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": [acctRef.shardKey: acct, bandRef.shardKey: band],
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = bandTransport()
        transport.failBandProfile = true
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await makeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.band-summary-503.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let host = nativeHostedView(
            AnyView(
                NavigationStack {
                    BandDetailScreen(
                        session: session,
                        bandId: sampleBandId,
                        name: "Ana & Ben",
                        bandType: BandType.duets.rawValue,
                        teamKey: sampleTeamKey
                    )
                }
            ),
            size: CGSize(width: 680, height: 1000)
        )
        let window = nativeHostedWindow(host, size: CGSize(width: 680, height: 1000))
        defer { window.orderOut(nil) }

        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            return nodes.contains { $0.identifier == "fst.band.offline-summary-note" }
                && nodes.contains { $0.identifier == "fst.band.extremes.offline" }
        }

        // Reconnect while live band profile fails with HTTP 503: summary flag & notices must stay intact.
        router.updateConnectivity(.online)
        try await waitForCondition {
            transport.requests.contains("/api/rankings/bands/Band_Duets")
        }
        try await Task.sleep(for: .milliseconds(150))
        let failedNodes = macAccessibilityTree(host)
        #expect(failedNodes.contains { $0.identifier == "fst.band.offline-summary-note" })
        #expect(failedNodes.contains { $0.identifier == "fst.band.extremes.offline" })

        // Once the live endpoint recovers, a sync refresh promotes to full detail cleanly.
        transport.failBandProfile = false
        session.bumpSyncRevisions([.offlineData])
        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            let hasSummaryNote = nodes.contains { $0.identifier == "fst.band.offline-summary-note" }
            let row = nodes.first { $0.identifier == "fst.band.song-row.song-1" }
            return !hasSummaryNote && row?.isEnabled == true
        }
    }

    @Test func realSQLiteRankingShardMutationUpdatesRouterCoverageLive() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let (acctRef, acct) = try makeAccountDirShard(count: 10, publicationId: 10)
        let (leadRef, leadShard) = try makeRankingShard(shardKey: "rankings/Solo_Guitar/totalscore", scope: "Solo_Guitar", metric: 2, count: 10, publicationId: 10)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 10, dirEpoch: 1, shards: [acctRef]),
                "offline-rankings": .init(status: .ready, position: "e1.1", publicationId: 10, dirEpoch: 1, shards: [leadRef]),
            ],
            shards: [
                "offline-dir": [acctRef.shardKey: acct],
                "offline-rankings": [leadRef.shardKey: leadShard],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore)
        let initial = await router.committedPlayerRankingScopes(instruments: [.lead, .drums], metrics: ["totalscore", "adjusted"])
        #expect(initial.contains("Solo_Guitar|totalscore"))
        #expect(!initial.contains("Solo_Drums|totalscore"))
        #expect(!initial.contains("Solo_Guitar|adjusted"))

        // Mutate real SQLite to commit a Solo_Drums shard and verify coverage updates immediately.
        let (drumsRef, drumsShard) = try makeRankingShard(shardKey: "rankings/Solo_Drums/totalscore", scope: "Solo_Drums", metric: 2, count: 10, publicationId: 11)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-rankings": .init(status: .ready, position: "e1.2", publicationId: 11, dirEpoch: 1, shards: [leadRef, drumsRef]),
            ],
            shards: [
                "offline-rankings": [drumsRef.shardKey: drumsShard],
            ]
        ))
        let mutated = await router.committedPlayerRankingScopes(instruments: [.lead, .drums], metrics: ["totalscore", "adjusted"])
        #expect(mutated.contains("Solo_Guitar|totalscore"))
        #expect(mutated.contains("Solo_Drums|totalscore"))
        #expect(!mutated.contains("Solo_Guitar|adjusted"))
    }

    @Test func fullRankingsOfflinePage8BoundaryAndPage12DeepLinkThenOnlineRecovery() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let (acctRef, acct) = try makeAccountDirShard(count: 200)
        let (rankRef, rankShard) = try makeRankingShard(shardKey: "rankings/Solo_Guitar/totalscore", scope: "Solo_Guitar", metric: 2, count: 200)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [acctRef]),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": [acctRef.shardKey: acct],
                "offline-rankings": [rankRef.shardKey: rankShard],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = bandTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.rankings-boundary.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        // Page 8 offline renders rows 176..200 with offline Top 200 footer, disabled Next/Last, and zero HTTP calls.
        let page8Host = nativeHostedView(
            AnyView(
                NavigationStack {
                    FullRankingsScreen(session: session, instrument: .lead, rankBy: "totalscore", page: 8)
                }
            ),
            size: CGSize(width: 680, height: 900)
        )
        let page8Window = nativeHostedWindow(page8Host, size: CGSize(width: 680, height: 900))
        defer { page8Window.orderOut(nil) }
        _ = try await nativeHostedSettle(page8Host, untilText: ["Offline Player 176"], timeout: .seconds(15))
        let page8Nodes = macAccessibilityTree(page8Host)
        #expect(page8Nodes.contains { $0.identifier == "fst.full-rankings.offline-boundary" })
        let nextButton = try #require(page8Nodes.first { $0.identifier == "fst.full-rankings.page-next" })
        let lastButton = try #require(page8Nodes.first { $0.identifier == "fst.full-rankings.page-last" })
        #expect(!nextButton.isEnabled)
        #expect(!lastButton.isEnabled)
        #expect(transport.requests.isEmpty)

        // Deep-linked page 12 offline renders the Beyond Offline Top 200 boundary + View Top 200, no Retry, 0 HTTP calls.
        let page12Host = nativeHostedView(
            AnyView(
                NavigationStack {
                    FullRankingsScreen(session: session, instrument: .lead, rankBy: "totalscore", page: 12)
                }
            ),
            size: CGSize(width: 680, height: 900)
        )
        let page12Window = nativeHostedWindow(page12Host, size: CGSize(width: 680, height: 900))
        defer { page12Window.orderOut(nil) }
        _ = try await nativeHostedSettle(page12Host, untilText: ["Beyond Offline Top 200"], timeout: .seconds(15))
        let offlineNodes = macAccessibilityTree(page12Host)
        #expect(offlineNodes.contains { $0.identifier == "fst.offline.boundary.view-top" || $0.spokenName == "View Top 200" })
        #expect(!offlineNodes.contains { $0.spokenName == "Retry" || $0.spokenName == "Try Again" })
        #expect(transport.requests.isEmpty)

        // Flip online: page 12 loads seamlessly from live transport.
        router.updateConnectivity(.online)
        _ = try await nativeHostedSettle(page12Host, untilText: ["Live Player Page 12"], timeout: .seconds(15))
        #expect(transport.requests.contains("/api/rankings/Solo_Guitar"))
    }

    @Test func globalSearchOfflineSearchesSongsLocallyAndGatesPlayersAndBandsOnlineOnly() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore)
        let transport = bandTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await makeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.global-search-offline.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let model = GlobalSearchModel(targets: .global)
        let host = nativeHostedView(
            AnyView(
                GlobalSearchResults(model: model, session: session, open: { _ in })
            ),
            size: CGSize(width: 680, height: 900)
        )
        let window = nativeHostedWindow(host, size: CGSize(width: 680, height: 900))
        defer { window.orderOut(nil) }

        model.query = "Pulse"
        await model.search(session: session)

        #expect(model.songState == .ready)
        #expect(model.songs.map(\.songId) == ["song-1"])
        #expect(model.playerState == .failed(.offlineUnavailable(.onlineOnly)))
        #expect(model.bandState == .failed(.offlineUnavailable(.onlineOnly)))
        #expect(transport.requests.isEmpty)

        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            let hasSong = nodes.contains { $0.spokenName.localizedCaseInsensitiveContains("Pulse") }
            let hasPlayersNotice = nodes.contains { $0.identifier == "fst.global-search.players-error" }
            let hasBandsNotice = nodes.contains { $0.identifier == "fst.global-search.bands-error" }
            return hasSong && hasPlayersNotice && hasBandsNotice
        }
        let searchNodes = macAccessibilityTree(host)
        let playersNotice = try #require(searchNodes.first { $0.identifier == "fst.global-search.players-error" })
        let bandsNotice = try #require(searchNodes.first { $0.identifier == "fst.global-search.bands-error" })
        #expect(playersNotice.spokenName.localizedCaseInsensitiveContains("Online Only") || playersNotice.spokenName.localizedCaseInsensitiveContains("Connect"))
        #expect(bandsNotice.spokenName.localizedCaseInsensitiveContains("Online Only") || bandsNotice.spokenName.localizedCaseInsensitiveContains("Connect"))
        #expect(!searchNodes.contains { $0.spokenName == "Retry" || $0.spokenName == "Try Again" })
        #expect(transport.requests.isEmpty)
    }

    @Test func playerProfileConnectivityFlipGatesAndRestoresInPlaceUnderReduceMotionAndAX5() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let prevReduceMotion = UserDefaults.standard.object(forKey: "fst.accessibility.reduceMotion")
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: "fst.accessibility.reduceMotion")
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            if let prevReduceMotion { UserDefaults.standard.set(prevReduceMotion, forKey: "fst.accessibility.reduceMotion") }
            else { UserDefaults.standard.removeObject(forKey: "fst.accessibility.reduceMotion") }
        }

        // Verify zero-duration layout animation contract when Reduce Motion is enabled.
        let resolvedMotion = InPlaceRefreshMotion.resolve(
            reason: .backgroundSync, hasLoadedContent: true, reduceMotion: true,
            stillBackground: false, keepFades: false, fadeInEnabled: true
        )
        #expect(!resolvedMotion.animatesDifferences)
        #expect(resolvedMotion.layoutDuration == 0)
        #expect(InPlaceRefreshMotion.swiftUIAnimation(
            reduceMotion: true, stillBackground: false, keepFades: false, fadeInEnabled: true
        ) == nil)

        // Seed a real SQLite store with Solo_Guitar/totalscore committed (and NOT Solo_Drums).
        let store = OfflineSQLiteStore()
        let (acctRef, acct) = try makeAccountDirShard(count: 10)
        let (leadRef, leadShard) = try makeRankingShard(shardKey: "rankings/Solo_Guitar/totalscore", scope: "Solo_Guitar", metric: 2, count: 10)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [acctRef]),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [leadRef]),
            ],
            shards: [
                "offline-dir": [acctRef.shardKey: acct],
                "offline-rankings": [leadRef.shardKey: leadShard],
            ]
        ))

        let baseURL = try await RivalsMockService.shared.baseURL()
        let api = try FestivalAPI(baseURL: baseURL, transport: URLSessionHTTPTransport())
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.profile-flip-a11y.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let host = nativeHostedView(
            AnyView(
                NavigationStack {
                    PlayerProfileContent(session: session, accountId: "fixture-player-1", routeDisplayName: nil)
                }
                .defaultAppStorage(defaults)
                .dynamicTypeSize(.accessibility5)
                .environment(\.playerStatNavigator, PlayerStatNavigator(push: { _ in }, showSongs: { _ in }))
            ),
            size: CGSize(width: 680, height: 2400)
        )
        let window = nativeHostedWindow(host, size: CGSize(width: 680, height: 2400))
        defer { window.orderOut(nil) }

        _ = try await nativeHostedSettle(host, untilText: ["Global Rank"], excluding: ["Loading Profile"], timeout: .seconds(30))
        let onlineNodes = macAccessibilityTree(host)
        let onlineStatTiles = Dictionary(
            onlineNodes.filter { $0.identifier.hasPrefix("fst.player.stat.") && $0.isEnabled }.map { ($0.identifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let onlineLeadRank = try #require(onlineNodes.first { node in
            node.identifier == "fst.player.stat.Solo_Guitar.global-rank"
                || node.identifier == "fst.player.stat.lead.global-rank"
        })
        #expect(onlineLeadRank.isEnabled)
        #expect(onlineLeadRank.frame.height >= 44)
        let initialWidth = onlineLeadRank.frame.width

        // Flip offline: committed lead totalscore stays enabled; uncommitted stat tiles become disabled with preserved identity & 0 pt width blowup.
        router.updateConnectivity(.offline)
        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            return nodes.contains { onlineStatTiles[$0.identifier] != nil && !$0.isEnabled }
        }
        let offlineNodes = macAccessibilityTree(host)
        let offlineLeadRank = try #require(offlineNodes.first { $0.identifier == onlineLeadRank.identifier })
        #expect(offlineLeadRank.spokenName == onlineLeadRank.spokenName)
        #expect(offlineLeadRank.frame.height >= 44)
        #expect(abs(offlineLeadRank.frame.width - initialWidth) <= 2.0)

        let gatedTiles = offlineNodes.filter { onlineStatTiles[$0.identifier] != nil && !$0.isEnabled }
        #expect(!gatedTiles.isEmpty)
        for gated in gatedTiles {
            let before = try #require(onlineStatTiles[gated.identifier])
            #expect(gated.spokenName == before.spokenName)
            #expect(gated.frame.height >= 44)
        }
        let gatedIDs = Set(gatedTiles.map(\.identifier))

        // Flip online: every gated tile must deterministically re-enable in place after settle window.
        router.updateConnectivity(.online)
        try await waitForCondition {
            let nodes = macAccessibilityTree(host)
            return gatedIDs.allSatisfy { id in
                nodes.first { $0.identifier == id }?.isEnabled == true
            }
        }
    }
}
}
#endif
