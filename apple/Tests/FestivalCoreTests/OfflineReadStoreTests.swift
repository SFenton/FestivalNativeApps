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

        let (rzRef, rz) = try fixture("boards-reported-zero")
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.2", publicationId: 124, dirEpoch: 1, shards: [rzRef])],
            shards: ["offline-boards": [rzRef.shardKey: rz]]
        ))
        let rzPage = try XCTUnwrap(try store.readStore.soloBoard(songId: "song-1", instrument: Instrument.allCases[0], leeway: nil, page: 1, pageSize: 25))
        XCTAssertEqual(rzPage.response.totalEntries, 37)
        XCTAssertEqual(rzPage.response.localEntries, 37)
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
}
