import CryptoKit
import Foundation
import XCTest
@testable import FestivalCore

final class OfflineReadStoreTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("contracts/fixtures/offline-sync")
    }

    private func fixture(_ name: String) throws -> (OfflineShardRef, OfflineShard) {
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

    func testLeewayExactInexactAndReportedZeroReads() async throws {
        let store = OfflineSQLiteStore()
        let (acctRef, acct) = try fixture("dir-acct")
        let (bandRef, band) = try fixture("dir-band")
        let (inexactRef, inexact) = try fixture("boards-leeway-inexact")
        let (bbRef, bb) = try fixture("bandboards")
        let (rankRef, rank) = try fixture("rankings")
        let (profRef, prof) = try fixture("profiles")

        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 123, dirEpoch: 1, shards: [acctRef, bandRef]),
                "offline-boards": .init(status: .ready, position: "e1.1", publicationId: 123, dirEpoch: 1, shards: [inexactRef]),
                "offline-bandboards": .init(status: .ready, position: "e1.1", publicationId: 123, dirEpoch: 1, shards: [bbRef]),
                "offline-rankings": .init(status: .ready, position: "e1.1", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
                "offline-profiles": .init(status: .ready, position: "e1.1", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": [acctRef.shardKey: acct, bandRef.shardKey: band],
                "offline-boards": [inexactRef.shardKey: inexact],
                "offline-bandboards": [bbRef.shardKey: bb],
                "offline-rankings": [rankRef.shardKey: rank],
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let unfiltered = try XCTUnwrap(try store.readStore.soloBoard(songId: "song-1", instrument: Instrument.allCases[0], leeway: nil, page: 1, pageSize: 25))
        XCTAssertEqual(unfiltered.rankSources, [.computed, .computed])

        let exact = try XCTUnwrap(try store.readStore.soloBoard(songId: "song-1", instrument: Instrument.allCases[0], leeway: 0.0, page: 1, pageSize: 25))
        XCTAssertEqual(exact.rankSources, [.choptExact, .choptExact])

        let inexactPage = try XCTUnwrap(try store.readStore.soloBoard(songId: "song-1", instrument: Instrument.allCases[0], leeway: 0.1, page: 1, pageSize: 25))
        XCTAssertEqual(inexactPage.rankSources, [.epic, .localFiltered])
        XCTAssertEqual(OfflineLeewayCodec.threshold(rawMaxScore: 100_000, leeway: 0.15), 100_150)
        XCTAssertNotEqual(
            OfflineLeewayCodec.threshold(rawMaxScore: 100_000, leeway: 0.15),
            OfflineLeewayCodec.threshold(rawMaxScore: 100_000, leewayTenths: OfflineLeewayCodec.leewayTenths(0.15))
        )

        let bandPage = try XCTUnwrap(try store.readStore.bandBoard(songId: "song-1", bandType: BandType.allCases[0], comboId: nil, page: 1, pageSize: 25))
        XCTAssertEqual(bandPage.response.entries.count, 1)

        let rankingPage = try XCTUnwrap(try store.readStore.rankings(scope: "Solo_Guitar", metric: 0, page: 1, pageSize: 25))
        XCTAssertEqual(rankingPage.totalRanked, 1)
        XCTAssertEqual(rankingPage.rows.count, 1)

        XCTAssertNotNil(try store.readStore.playerSummary(accountId: "00000000000000000000000000000001"))
        XCTAssertEqual(try store.readStore.bandId(bandType: BandType.allCases[0].rawValue, teamKey: "a:b")?.uuidString.lowercased(), "f6cbe362-6e9f-507c-b2c3-81b571fd222e")
        let roster = try XCTUnwrap(try store.readStore.bandMembers(bandType: BandType.allCases[0], teamKey: "a:b"))
        XCTAssertEqual(roster.map(\.accountId), ["00000000000000000000000000000001"])
        let metrics = await store.storageMetrics()
        XCTAssertGreaterThan(metrics[.topSongLeaderboards]?.bytes ?? 0, 0)
        XCTAssertGreaterThan(metrics[.topGlobalLeaderboards]?.bytes ?? 0, 0)
        let cached = await store.storageMetrics()
        XCTAssertEqual(cached[.topSongLeaderboards]?.bytes, metrics[.topSongLeaderboards]?.bytes)

        let (rzRef, rz) = try fixture("boards-reported-zero")
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.2", publicationId: 124, dirEpoch: 1, shards: [rzRef])],
            shards: ["offline-boards": [rzRef.shardKey: rz]]
        ))
        let rzPage = try XCTUnwrap(try store.readStore.soloBoard(songId: "song-1", instrument: Instrument.allCases[0], leeway: nil, page: 1, pageSize: 25))
        XCTAssertEqual(rzPage.response.totalEntries, 37)
        XCTAssertEqual(rzPage.response.localEntries, 37)
        try await store.clearDomain(.topSongLeaderboards, keepSharedGlobal: true)
        let cleared = await store.storageMetrics()
        XCTAssertNil(cleared[.topSongLeaderboards])
        XCTAssertGreaterThan(cleared[.topGlobalLeaderboards]?.bytes ?? 0, 0)
    }

    func testSubjectScoresAvoidDoubleScalingAndSuggestionsSnapshotHonorsMode() async throws {
        let store = OfflineSQLiteStore()
        let pScoresJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.scores","pub":10,"dirEpoch":null,"cols":{
            "songId":["song-1"],"instrument":[0],"apiOrd":[0],"score":[100000],"accuracy":[995000],"fl":[35],
            "season":[1],"rank":[2],"totalEntries":[50],"percentile":[0.96],"endTime":[null],"lastPlayedAt":[null],
            "minLeeway":[0.0],"validScores":["[{\\"acc\\":995,\\"sc\\":100000,\\"fc\\":true,\\"ml\\":0.0}]"],"isValid":[1],"validScore":[100000],
            "validAccuracy":[995000],"validIsFc":[1],"validStars":[5],"validRank":[2],"validTotalEntries":[50],"validLastPlayedAt":[null]
        }}
        """.utf8)
        let sRef = OfflineShardRef(shardKey: "p.scores", sha256: String(repeating: "1", count: 64), wireBytes: 10, rawBytes: pScoresJSON.count, rows: 1)
        let sShard = try OfflineShardCodec.decode(pScoresJSON, ref: sRef, domain: "offline-subjects", dirEpoch: nil)
        _ = try await store.applySubjects(.init(
            manifests: ["p:00000000000000000000000000000001": .init(status: .ready, position: "s1.1", publicationId: 10, dirEpoch: nil, shards: [sRef])],
            shards: ["p:00000000000000000000000000000001": ["p.scores": sShard]],
            wantedFamilies: ["p:00000000000000000000000000000001": [.scores]],
            selected: ["p:00000000000000000000000000000001"]
        ))
        let scores = try store.readStore.subjectScores(accountId: "00000000000000000000000000000001")
        XCTAssertEqual(scores.count, 1)
        XCTAssertEqual(scores[0].accuracy, 995_000)
        XCTAssertEqual(scores[0].validScores?.first?.accuracy, 995_000)

        let playerSnap = try store.readStore.suggestionsSnapshot(mode: "player", includeRivals: false)
        XCTAssertEqual(playerSnap.subjectKey, "p:00000000000000000000000000000001")
        XCTAssertTrue(playerSnap.hasCommittedScoresShard)
        let bandSnap = try store.readStore.suggestionsSnapshot(mode: "band", includeRivals: false)
        XCTAssertNil(bandSnap.subjectKey)
    }

    func testDirectorySearchEscapesLikeWildcards() async throws {
        let store = OfflineSQLiteStore()
        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1,2,3,4],"id":["00000000000000000000000000000001","00000000000000000000000000000002","00000000000000000000000000000003","00000000000000000000000000000004"],"name":["a_b","axb","100%fc","1000fc"],"fold":["a_b","axb","100%fc","1000fc"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 10, rawBytes: acctJSON.count, rows: 4)
        let bandJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"band:0","pub":1,"dirEpoch":1,"cols":{"ord":[1,2],"id":["11111111-1111-1111-1111-111111111111","22222222-2222-2222-2222-222222222222"],"type":[0,0],"teamKey":["k1","k2"],"name":["pro_band","proxband"],"fold":["pro_band","proxband"],"memberStart":[0,1],"memberCount":[1,1],"member":{"slot":[0,0],"account":[1,2]}}}"#.utf8)
        let bandRef = OfflineShardRef(shardKey: "band:0", sha256: String(repeating: "2", count: 64), wireBytes: 10, rawBytes: bandJSON.count, rows: 2)
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [acctRef, bandRef])],
            shards: ["offline-dir": [
                "acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1),
                "band:0": try OfflineShardCodec.decode(bandJSON, ref: bandRef, domain: "offline-dir", dirEpoch: 1),
            ]]
        ))

        XCTAssertEqual(try store.readStore.searchAccounts(query: "a_b", limit: 5), ["00000000000000000000000000000001"])
        XCTAssertEqual(try store.readStore.searchAccounts(query: "100%", limit: 5), ["00000000000000000000000000000003"])
        XCTAssertEqual(try store.readStore.searchBands(query: "pro_", limit: 5), ["11111111-1111-1111-1111-111111111111"])
    }

    func testProfileSummaryScopesDoNotReportCommittedRankings() async throws {
        let store = OfflineSQLiteStore()
        let accJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":10,"dirEpoch":1,"cols":{"ord":[0],"id":["00000000000000000000000000000001"],"name":["Ana"],"fold":["ana"]}}"#.utf8)
        let bandJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"band:0","pub":10,"dirEpoch":1,"cols":{"ord":[0],"id":["11111111-1111-1111-1111-111111111111"],"type":[0],"teamKey":["a:b"],"name":["Ana & Ben"],"fold":["ana & ben"],"memberStart":[0],"memberCount":[1],"member":{"slot":[0],"account":[0]}}}"#.utf8)
        let profJSON = Data(#"{"fmt":"fstc/1","domain":"offline-profiles","shard":"profiles/0","pub":10,"dirEpoch":1,"cols":{"scopeKind":[0,1],"code":["Solo_Drums","duets"],"metric":[2,2],"totalRanked":[500,100],"rowStart":[0,1],"rowCount":[1,1],"stat":{"subject":[0,0],"rank":[12,3],"score":[175000,900000],"pct":[987500,990000],"fc":[1,1],"played":[2,2],"payload":[null,null]}}}"#.utf8)
        let accRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "a", count: 64), wireBytes: 10, rawBytes: accJSON.count, rows: 1)
        let bandRef = OfflineShardRef(shardKey: "band:0", sha256: String(repeating: "b", count: 64), wireBytes: 10, rawBytes: bandJSON.count, rows: 1)
        let profRef = OfflineShardRef(shardKey: "profiles/0", sha256: String(repeating: "c", count: 64), wireBytes: 10, rawBytes: profJSON.count, rows: 2)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [accRef, bandRef]),
                "offline-profiles": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": [
                    accRef.shardKey: try OfflineShardCodec.decode(accJSON, ref: accRef, domain: "offline-dir", dirEpoch: 1),
                    bandRef.shardKey: try OfflineShardCodec.decode(bandJSON, ref: bandRef, domain: "offline-dir", dirEpoch: 1),
                ],
                "offline-profiles": [
                    profRef.shardKey: try OfflineShardCodec.decode(profJSON, ref: profRef, domain: "offline-profiles", dirEpoch: 1),
                ],
            ]
        ))

        XCTAssertNotNil(try store.readStore.playerSummary(accountId: "00000000000000000000000000000001"))
        XCTAssertNotNil(try store.readStore.bandSummary(bandId: "11111111-1111-1111-1111-111111111111"))
        XCTAssertNil(try store.readStore.rankings(scope: "Solo_Drums", metric: 2, page: 1, pageSize: 1))
        XCTAssertNil(try store.readStore.bandRankings(scope: "duets", metric: 2, page: 1, pageSize: 1))
    }

    func testAtomicRankingPageSnapshotsPairRowsTotalAndDomainPublication() async throws {
        let store = OfflineSQLiteStore()
        let accJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":10,"dirEpoch":1,"cols":{"ord":[0],"id":["00000000000000000000000000000001"],"name":["Ana"],"fold":["ana"]}}"#.utf8)
        let bandJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"band:0","pub":10,"dirEpoch":1,"cols":{"ord":[0],"id":["11111111-1111-1111-1111-111111111111"],"type":[0],"teamKey":["a:b"],"name":["Ana & Ben"],"fold":["ana & ben"],"memberStart":[0],"memberCount":[1],"member":{"slot":[0],"account":[0]}}}"#.utf8)
        let rankJSON = Data(#"{"fmt":"fstc/1","domain":"offline-rankings","shard":"rankings/0","pub":10,"dirEpoch":1,"cols":{"scopeKind":[0,1],"code":["Solo_Guitar","Band_Duets"],"metric":[2,2],"totalRanked":[500,120],"rowStart":[0,1],"rowCount":[1,1],"stat":{"subject":[0,0],"rank":[1,2],"score":[250000,900000],"pct":[995000,980000],"fc":[8,4],"played":[10,6],"payload":[null,null]}}}"#.utf8)
        let accRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "a", count: 64), wireBytes: 10, rawBytes: accJSON.count, rows: 1)
        let bandRef = OfflineShardRef(shardKey: "band:0", sha256: String(repeating: "b", count: 64), wireBytes: 10, rawBytes: bandJSON.count, rows: 1)
        let rankRef = OfflineShardRef(shardKey: "rankings/0", sha256: String(repeating: "d", count: 64), wireBytes: 10, rawBytes: rankJSON.count, rows: 2)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [accRef, bandRef]),
                "offline-rankings": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": [
                    accRef.shardKey: try OfflineShardCodec.decode(accJSON, ref: accRef, domain: "offline-dir", dirEpoch: 1),
                    bandRef.shardKey: try OfflineShardCodec.decode(bandJSON, ref: bandRef, domain: "offline-dir", dirEpoch: 1),
                ],
                "offline-rankings": [
                    rankRef.shardKey: try OfflineShardCodec.decode(rankJSON, ref: rankRef, domain: "offline-rankings", dirEpoch: 1),
                ],
            ]
        ))

        let soloSnap = try XCTUnwrap(try store.readStore.rankingsWithPublication(scope: "Solo_Guitar", metric: 2, page: 1, pageSize: 10))
        XCTAssertEqual(soloSnap.publicationId, 10)
        XCTAssertEqual(soloSnap.rows.count, 1)
        XCTAssertEqual(soloSnap.totalRanked, 500)
        XCTAssertEqual(soloSnap.localRowCount, 1)

        let bandSnap = try XCTUnwrap(try store.readStore.bandRankingsWithPublication(scope: "Band_Duets", metric: 2, page: 1, pageSize: 10))
        XCTAssertEqual(bandSnap.publicationId, 10)
        XCTAssertEqual(bandSnap.rows.count, 1)
        XCTAssertEqual(bandSnap.totalRanked, 120)
        XCTAssertEqual(bandSnap.localRowCount, 1)
    }

    func testBandBoardMatchesSelectedPlayerAccountIdCaseInsensitively() async throws {
        let store = OfflineSQLiteStore()
        // Account ord 0 ("...ab") is in band_row_member for rank 2;
        // Account ord 2 ("...cd") is only in directory band_member for band ord 2 (rank 3).
        let accJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":10,"dirEpoch":1,"cols":{
            "ord":[0,1,2],
            "id":["000000000000000000000000000000ab","00000000000000000000000000000011","000000000000000000000000000000cd"],
            "name":["Alpha","Bravo","Charlie"],
            "fold":["alpha","bravo","charlie"]
        }}
        """.utf8)
        let bandJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-dir","shard":"band:0","pub":10,"dirEpoch":1,"cols":{
            "ord":[0,1,2],
            "id":["11111111-1111-4111-8111-111111111111","22222222-2222-4222-8222-222222222222","33333333-3333-4333-8333-333333333333"],
            "type":[0,0,0],
            "teamKey":["t1","t2","t3"],
            "name":["Band 1","Band 2","Band 3"],
            "fold":["band 1","band 2","band 3"],
            "memberStart":[0,1,2],
            "memberCount":[1,1,1],
            "member":{"slot":[0,0,0],"account":[1,1,2]}
        }}
        """.utf8)
        let bbJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-bandboards","shard":"band:0:0","pub":10,"dirEpoch":1,"cols":{
            "songId":["song-1"],
            "reportedTotalEntries":[3],
            "localEntries":[3],
            "showTotals":[0],
            "rowStart":[0],
            "rowCount":[3],
            "row":{
                "band":[0,1,2],
                "rank":[1,2,3],
                "score":[300000,250000,200000],
                "accuracy":[99,98,97],
                "fl":[28,28,28],
                "season":[8,8,8],
                "pct":[990000,980000,970000],
                "memberStart":[0,1,2],
                "memberCount":[1,1,1]
            },
            "member":{
                "slot":[0,0,0],
                "account":[1,0,1],
                "instrument":[0,0,0],
                "score":[150000,125000,100000],
                "accuracy":[99,98,97],
                "fl":[28,28,28],
                "season":[8,8,8]
            }
        }}
        """.utf8)
        let accRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "a", count: 64), wireBytes: 10, rawBytes: accJSON.count, rows: 3)
        let bandRef = OfflineShardRef(shardKey: "band:0", sha256: String(repeating: "b", count: 64), wireBytes: 10, rawBytes: bandJSON.count, rows: 3)
        let bbRef = OfflineShardRef(shardKey: "band:0:0", sha256: String(repeating: "c", count: 64), wireBytes: 10, rawBytes: bbJSON.count, rows: 3)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [accRef, bandRef]),
                "offline-bandboards": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [bbRef]),
            ],
            shards: [
                "offline-dir": [
                    accRef.shardKey: try OfflineShardCodec.decode(accJSON, ref: accRef, domain: "offline-dir", dirEpoch: 1),
                    bandRef.shardKey: try OfflineShardCodec.decode(bandJSON, ref: bandRef, domain: "offline-dir", dirEpoch: 1),
                ],
                "offline-bandboards": [
                    bbRef.shardKey: try OfflineShardCodec.decode(bbJSON, ref: bbRef, domain: "offline-bandboards", dirEpoch: 1),
                ],
            ]
        ))

        let rowMemberMatch = try XCTUnwrap(try store.readStore.bandBoard(
            songId: "song-1", bandType: .duets, comboId: nil, page: 1, pageSize: 1,
            accountId: "000000000000000000000000000000AB"
        ))
        XCTAssertEqual(rowMemberMatch.response.showLeaderboardEntryTotals, false)
        XCTAssertEqual(rowMemberMatch.response.selectedPlayerEntry?.rank, 2)

        let dirMemberMatch = try XCTUnwrap(try store.readStore.bandBoard(
            songId: "song-1", bandType: .duets, comboId: nil, page: 1, pageSize: 1,
            accountId: "000000000000000000000000000000Cd"
        ))
        XCTAssertEqual(dirMemberMatch.response.selectedPlayerEntry?.rank, 3)
    }

    func testRankingsHydrateNormalizedDisplayNamesAndOfflineBandComboPayloads() async throws {
        let store = OfflineSQLiteStore()
        let accJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":22,"dirEpoch":1,"cols":{
            "ord":[0,1,2],
            "id":["","00000000000000000000000000000001","00000000000000000000000000000002"],
            "name":["","Alice","Bob"],
            "fold":["","alice","bob"]
        }}
        """.utf8)
        let bandJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-dir","shard":"band:0","pub":22,"dirEpoch":1,"cols":{
            "ord":[0],
            "id":["11111111-1111-4111-8111-111111111111"],
            "type":[0],
            "teamKey":["t1"],
            "name":["Alice & Bob"],
            "fold":["alice & bob"],
            "memberStart":[0],
            "memberCount":[2],
            "member":{"slot":[0,1],"account":[1,2]}
        }}
        """.utf8)
        // Prod offline-rankings sets displayName:null, omits totalChartedSongs on combo, and emits string teamMembers on bands.
        let soloPayload = #"{"accountId":"00000000000000000000000000000001","displayName":null,"songsPlayed":50,"totalChartedSongs":100,"coverage":0.5,"rawSkillRating":98.5,"adjustedSkillRating":95.0,"adjustedSkillRank":1,"weightedRating":12345.0,"weightedRank":1,"fcRate":0.8,"fcRateRank":1,"totalScore":10000000,"totalScoreRank":1,"maxScorePercent":99.1,"maxScorePercentRank":1,"avgAccuracy":99.5,"fullComboCount":40,"avgStars":5.0,"bestRank":1,"avgRank":5.0}"#
        let comboPayload = #"{"rank":1,"accountId":"00000000000000000000000000000001","displayName":null,"adjustedRating":95.0,"weightedRating":45678.0,"fcRate":0.8,"totalScore":10000000,"maxScorePercent":99.1,"songsPlayed":50,"fullComboCount":40}"#
        let bandPayload = #"{"bandId":"11111111-1111-4111-8111-111111111111","teamKey":"t1","teamMembers":["00000000000000000000000000000001","00000000000000000000000000000002"],"songsPlayed":10,"totalChartedSongs":100,"coverage":0.1,"rawSkillRating":99.0,"adjustedSkillRating":95.0,"adjustedSkillRank":1,"weightedRating":9999.0,"weightedRank":1,"fcRate":0.8,"fcRateRank":1,"totalScore":5000000,"totalScoreRank":1,"avgAccuracy":99.9,"fullComboCount":8,"avgStars":5.0,"bestRank":1,"avgRank":1.0}"#
        let rankJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-rankings","shard":"rankings/0","pub":22,"dirEpoch":1,"cols":{
            "scopeKind":[0,0,1],
            "code":["0","0f","duets"],
            "metric":[0,0,0],
            "totalRanked":[500,400,300],
            "rowStart":[0,1,2],
            "rowCount":[1,1,1],
            "stat":{"subject":[1,1,0],"rank":[1,1,1],"score":[10000000,10000000,5000000],"pct":[991000,991000,999000],"fc":[40,40,8],"played":[50,50,10],"payload":[\(soloPayload.debugDescription),\(comboPayload.debugDescription),\(bandPayload.debugDescription)]}
        }}
        """.utf8)
        let profJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-profiles","shard":"prof:0","pub":22,"dirEpoch":1,"cols":{
            "scopeKind":[0],
            "code":["0"],
            "metric":[0],
            "totalRanked":[500],
            "rowStart":[0],
            "rowCount":[1],
            "stat":{"subject":[1],"rank":[1],"score":[10000000],"pct":[991000],"fc":[40],"played":[50],"payload":[null]}
        }}
        """.utf8)
        let accRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "a", count: 64), wireBytes: 10, rawBytes: accJSON.count, rows: 3)
        let bandRef = OfflineShardRef(shardKey: "band:0", sha256: String(repeating: "b", count: 64), wireBytes: 10, rawBytes: bandJSON.count, rows: 1)
        let rankRef = OfflineShardRef(shardKey: "rankings/0", sha256: String(repeating: "c", count: 64), wireBytes: 10, rawBytes: rankJSON.count, rows: 3)
        let profRef = OfflineShardRef(shardKey: "prof:0", sha256: String(repeating: "f", count: 64), wireBytes: 10, rawBytes: profJSON.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.22", publicationId: 22, dirEpoch: 1, shards: [accRef, bandRef]),
                "offline-rankings": .init(status: .ready, position: "e1.22", publicationId: 22, dirEpoch: 1, shards: [rankRef]),
                "offline-profiles": .init(status: .ready, position: "e1.22", publicationId: 22, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": [
                    accRef.shardKey: try OfflineShardCodec.decode(accJSON, ref: accRef, domain: "offline-dir", dirEpoch: 1),
                    bandRef.shardKey: try OfflineShardCodec.decode(bandJSON, ref: bandRef, domain: "offline-dir", dirEpoch: 1),
                ],
                "offline-rankings": [
                    rankRef.shardKey: try OfflineShardCodec.decode(rankJSON, ref: rankRef, domain: "offline-rankings", dirEpoch: 1),
                ],
                "offline-profiles": [
                    profRef.shardKey: try OfflineShardCodec.decode(profJSON, ref: profRef, domain: "offline-profiles", dirEpoch: 1),
                ],
            ]
        ))

        let soloSnap = try XCTUnwrap(try store.readStore.rankingsWithPublication(scope: "0", metric: 0, page: 1, pageSize: 25))
        XCTAssertEqual(soloSnap.rows.first?.displayName, "Alice")
        let soloData = Data(try XCTUnwrap(soloSnap.rows.first?.payload).utf8)
        let decodedSolo = try JSONDecoder().decode(AccountRankingEntry.self, from: soloData)
            .hydratingDisplayName(soloSnap.rows.first?.displayName)
        XCTAssertEqual(decodedSolo.displayName, "Alice")

        let comboSnap = try XCTUnwrap(try store.readStore.rankingsWithPublication(scope: "0f", metric: 0, page: 1, pageSize: 25))
        XCTAssertEqual(comboSnap.rows.first?.displayName, "Alice")
        let comboData = Data(try XCTUnwrap(comboSnap.rows.first?.payload).utf8)
        let decodedCombo = try JSONDecoder().decode(ComboRankingEntry.self, from: comboData)
            .hydratingDisplayName(comboSnap.rows.first?.displayName)
        XCTAssertEqual(decodedCombo.displayName, "Alice")
        XCTAssertEqual(decodedCombo.totalChartedSongs, 0)

        let bandSnap = try XCTUnwrap(try store.readStore.bandRankingsWithPublication(scope: "duets", metric: 0, page: 1, pageSize: 25))
        XCTAssertEqual(bandSnap.rows.first?.memberDisplayNames["00000000000000000000000000000001"], "Alice")
        XCTAssertEqual(bandSnap.rows.first?.memberDisplayNames["00000000000000000000000000000002"], "Bob")
        let bandData = Data(try XCTUnwrap(bandSnap.rows.first?.payload).utf8)
        let decodedBand = try JSONDecoder().decode(BandRankingEntry.self, from: bandData)
            .hydratingMemberDisplayNames(bandSnap.rows.first?.memberDisplayNames ?? [:])
        XCTAssertEqual(decodedBand.teamMembers.map(\.displayName), ["Alice", "Bob"])

        let summary = try XCTUnwrap(try store.readStore.playerSummary(accountId: "00000000000000000000000000000001"))
        XCTAssertEqual(summary.rows.first?.displayName, "Alice")
    }

    func testBandBoardHydratesPersonalBandScoreOutsideTopTenFromSubjectDoc() async throws {
        let store = OfflineSQLiteStore()
        let acctId = "00000000000000000000000000000099"
        let accJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":10,"dirEpoch":1,"cols":{
            "ord":[0,1,2],
            "id":["","00000000000000000000000000000001","00000000000000000000000000000002"],
            "name":["","TopA","TopB"],
            "fold":["","topa","topb"]
        }}
        """.utf8)
        let bandJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-dir","shard":"band:0","pub":10,"dirEpoch":1,"cols":{
            "ord":[0],
            "id":["11111111-1111-4111-8111-111111111111"],
            "type":[0],
            "teamKey":["top-team"],
            "name":["TopA & TopB"],
            "fold":["topa & topb"],
            "memberStart":[0],
            "memberCount":[2],
            "member":{"slot":[0,1],"account":[1,2]}
        }}
        """.utf8)
        let bbJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-bandboards","shard":"band:0:0","pub":10,"dirEpoch":1,"cols":{
            "songId":["song-1"],
            "bandType":[0],
            "reportedTotalEntries":[50],
            "localEntries":[1],
            "showTotals":[1],
            "rowStart":[0],
            "rowCount":[1],
            "row":{"band":[0],"rank":[1],"score":[900000],"accuracy":[100],"fl":[31],"season":[10],"pct":[100000],"memberStart":[0],"memberCount":[2]},
            "member":{"slot":[0,1],"account":[1,2],"instrument":[0,1],"score":[450000,450000],"accuracy":[100,100],"fl":[31,31],"season":[10,10]}
        }}
        """.utf8)
        let accRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "a", count: 64), wireBytes: 10, rawBytes: accJSON.count, rows: 3)
        let bandRef = OfflineShardRef(shardKey: "band:0", sha256: String(repeating: "b", count: 64), wireBytes: 10, rawBytes: bandJSON.count, rows: 1)
        let bbRef = OfflineShardRef(shardKey: "band:0:0", sha256: String(repeating: "c", count: 64), wireBytes: 10, rawBytes: bbJSON.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [accRef, bandRef]),
                "offline-bandboards": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [bbRef]),
            ],
            shards: [
                "offline-dir": [
                    accRef.shardKey: try OfflineShardCodec.decode(accJSON, ref: accRef, domain: "offline-dir", dirEpoch: 1),
                    bandRef.shardKey: try OfflineShardCodec.decode(bandJSON, ref: bandRef, domain: "offline-dir", dirEpoch: 1),
                ],
                "offline-bandboards": [
                    bbRef.shardKey: try OfflineShardCodec.decode(bbJSON, ref: bbRef, domain: "offline-bandboards", dirEpoch: 1),
                ],
            ]
        ))

        let subjectKey = "p:\(acctId)"
        let bandScoresDoc = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.band_song_scores","pub":10,"dirEpoch":null,"doc":{"songs":{"song-1":{"Band_Duets":{"bandId":"22222222-2222-4222-8222-222222222222","bandType":"Band_Duets","teamKey":"my-duo","members":[{"accountId":"\(acctId)","displayName":"Me","instruments":["Lead"],"score":300000,"accuracy":99,"isFullCombo":true,"stars":5,"difficulty":3,"season":10}],"score":600000,"rank":42,"accuracy":99,"isFullCombo":true,"stars":5,"season":10,"difficulty":3,"percentile":16.0}}}}}
        """.utf8)
        let docRef = OfflineShardRef(shardKey: "p.band_song_scores", sha256: String(repeating: "d", count: 64), wireBytes: 10, rawBytes: bandScoresDoc.count, rows: 1)
        let docShard = try OfflineShardCodec.decode(bandScoresDoc, ref: docRef, domain: "offline-subjects", dirEpoch: nil)
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "s1.10", publicationId: 10, dirEpoch: nil, shards: [docRef])],
            shards: [subjectKey: [docRef.shardKey: docShard]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))

        let page = try XCTUnwrap(try store.readStore.bandBoard(
            songId: "song-1", bandType: .duets, comboId: nil, page: 1, pageSize: 10, accountId: acctId
        ))
        XCTAssertTrue(page.hasSelectedPlayerBandScores)
        XCTAssertEqual(page.response.selectedPlayerEntry?.rank, 42)
        XCTAssertEqual(page.response.selectedPlayerEntry?.score, 600000)
        XCTAssertEqual(page.response.selectedPlayerEntry?.members.first?.displayName, "Me")

        // A mismatched subject publication must not project onto an older board.
        let newerDoc = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.band_song_scores","pub":11,"dirEpoch":null,"doc":{"songs":{"song-1":{"Band_Duets":{"bandId":"22222222-2222-4222-8222-222222222222","bandType":"Band_Duets","teamKey":"my-duo","members":[{"accountId":"\(acctId)","displayName":"Me","instruments":["Lead"],"score":300000,"accuracy":99,"isFullCombo":true,"stars":5,"difficulty":3,"season":10}],"score":600000,"rank":42,"accuracy":99,"isFullCombo":true,"stars":5,"season":10,"difficulty":3,"percentile":16.0}}}}}
        """.utf8)
        let newerRef = OfflineShardRef(shardKey: "p.band_song_scores", sha256: String(repeating: "f", count: 64), wireBytes: 10, rawBytes: newerDoc.count, rows: 1)
        let newerShard = try OfflineShardCodec.decode(newerDoc, ref: newerRef, domain: "offline-subjects", dirEpoch: nil)
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "s1.11", publicationId: 11, dirEpoch: nil, shards: [newerRef])],
            shards: [subjectKey: [newerRef.shardKey: newerShard]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))
        let mismatched = try XCTUnwrap(try store.readStore.bandBoard(
            songId: "song-1", bandType: .duets, comboId: nil, page: 1, pageSize: 10, accountId: acctId
        ))
        XCTAssertFalse(mismatched.hasSelectedPlayerBandScores)
        XCTAssertNil(mismatched.response.selectedPlayerEntry)
    }

    func testPlayerNotificationsReadsSyncedArtifactAndWriteThroughFallback() async throws {
        let store = OfflineSQLiteStore()
        let acctId = "000000000000000000000000000000aa"
        let cachedJSON = Data("""
        {"generatedAt":"2026-04-12T00:00:00Z","expiresAfterHours":72,"notificationsGenerated":true,"items":[{"eventId":1,"notificationGuid":"cached-1","accountId":"\(acctId)","eventKind":"song_high_score","songId":"song-1","instrument":"Lead","detectedAt":"2026-04-12T00:00:00Z","expiresAt":"2026-04-15T00:00:00Z"}]}
        """.utf8)
        await store.saveCachedPlayerNotifications(accountId: acctId, data: cachedJSON, publicationId: 20)

        let cached = try XCTUnwrap(try store.readStore.playerNotifications(accountId: acctId))
        XCTAssertEqual(cached.envelope.items.map(\.notificationGuid), ["cached-1"])
        XCTAssertEqual(cached.publicationId, 20)
        XCTAssertFalse(cached.isSyncedArtifact)

        let syncedJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.notifications","pub":21,"dirEpoch":null,"doc":{"generatedAt":"2026-04-12T01:00:00Z","expiresAfterHours":72,"notificationsGenerated":true,"items":[{"eventId":2,"notificationGuid":"synced-1","accountId":"\(acctId)","eventKind":"song_high_score","songId":"song-1","instrument":"Lead","detectedAt":"2026-04-12T01:00:00Z","expiresAt":"2026-04-15T01:00:00Z"}]}}
        """.utf8)
        let subjectKey = "p:\(acctId)"
        let ref = OfflineShardRef(shardKey: "p.notifications", sha256: String(repeating: "e", count: 64), wireBytes: 10, rawBytes: syncedJSON.count, rows: 1)
        let shard = try OfflineShardCodec.decode(syncedJSON, ref: ref, domain: "offline-subjects", dirEpoch: nil)
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "s1.21", publicationId: 21, dirEpoch: nil, shards: [ref])],
            shards: [subjectKey: [ref.shardKey: shard]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))

        let synced = try XCTUnwrap(try store.readStore.playerNotifications(accountId: acctId))
        XCTAssertEqual(synced.envelope.items.map(\.notificationGuid), ["synced-1"])
        XCTAssertEqual(synced.publicationId, 21)
        XCTAssertTrue(synced.isSyncedArtifact)

        _ = try await store.clearDomain(.selectedProfileScores)
        XCTAssertNil(try store.readStore.playerNotifications(accountId: acctId))
    }
}
