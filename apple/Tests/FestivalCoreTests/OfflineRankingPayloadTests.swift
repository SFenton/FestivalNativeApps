import Foundation
import XCTest
@testable import FestivalCore

final class OfflineRankingPayloadTests: XCTestCase {
    func testGoldenCompactRankingsAllKindsAndLegacy() throws {
        let url = Bundle.module.url(forResource: "compact-ranking-payload-v2", withExtension: "json")!
        let samples = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        XCTAssertEqual(samples.count, 5)
        for sample in samples {
            let kind = try XCTUnwrap(sample["kind"] as? String)
            let scope = try XCTUnwrap(sample["scope"] as? String)
            let expected = try XCTUnwrap(sample["expected"] as? [String: Any])
            let raw = try XCTUnwrap(sample["row"] as? [String: Any])
            let payload = try JSONSerialization.data(withJSONObject: sample["input"]!)
            let row = OfflineRankingRow(subject: raw["subject"] as! String, rank: raw["rank"] as! Int,
                score: (raw["score"] as? Int).map(Int64.init), pct: nil, fc: raw["fc"] as? Int, played: raw["played"] as? Int,
                payload: String(decoding: payload, as: UTF8.self), displayName: raw["displayName"] as? String,
                memberDisplayNames: raw["memberDisplayNames"] as? [String: String] ?? [:],
                teamKey: raw["teamKey"] as? String, memberAccountIds: raw["memberAccountIds"] as? [String] ?? [])
            let actual: Any
            switch kind {
            case "account": actual = try OfflineRankingPayload.decodeAccountRanking(row, scope: scope)
            case "composite": actual = try OfflineRankingPayload.decodeCompositeRanking(row, scope: scope)
            case "family": actual = try OfflineRankingPayload.decodeSoloFamilyRanking(row, scope: scope)
            case "combo": actual = try OfflineRankingPayload.decodeComboRanking(row, scope: scope)
            default: actual = try OfflineRankingPayload.decodeBandRanking(row, scope: scope)
            }
            let object = try XCTUnwrap(values(actual) as? [String: Any])
            for (key, value) in expected {
                if key == "teamMembers", let band = actual as? BandRankingEntry {
                    let roster = band.teamMembers.map { member -> [String: String] in
                        var value = ["accountId": member.accountId]
                        if let name = member.displayName { value["displayName"] = name }
                        return value
                    }
                    XCTAssertEqual(roster, value as? [[String: String]])
                } else {
                    XCTAssertEqual(String(describing: object[key] ?? NSNull()), String(describing: value), "\(kind).\(key)")
                }
            }
            let legacyData = try JSONSerialization.data(withJSONObject: expected)
            let legacy = OfflineRankingRow(subject: row.subject, rank: row.rank, score: row.score, pct: nil, fc: row.fc, played: row.played,
                payload: String(decoding: legacyData, as: UTF8.self), displayName: row.displayName, memberDisplayNames: row.memberDisplayNames)
            switch kind {
            case "account": XCTAssertEqual(try OfflineRankingPayload.decodeAccountRanking(legacy, scope: scope).accountId, row.subject)
            case "composite": XCTAssertEqual(try OfflineRankingPayload.decodeCompositeRanking(legacy, scope: scope).compositeRank, 2)
            case "family": XCTAssertEqual(try OfflineRankingPayload.decodeSoloFamilyRanking(legacy, scope: scope).scopeId, scope)
            case "combo": XCTAssertEqual(try OfflineRankingPayload.decodeComboRanking(legacy, scope: scope).rank, row.rank)
            default: XCTAssertEqual(try OfflineRankingPayload.decodeBandRanking(legacy, scope: scope).teamKey, "team")
            }
            let corrupt = OfflineRankingRow(subject: row.subject, rank: row.rank, score: nil, pct: nil, fc: nil, played: nil, payload: "{\"v\":3}")
            XCTAssertThrowsError(try OfflineRankingPayload.decodeAccountRanking(corrupt, scope: scope)) { XCTAssertEqual($0 as? OfflineReadError, .corrupt) }
        }
    }

    func testComboHydratesFallbackTotalChartedSongsOnlyWhenMissing() throws {
        let missingTcs = OfflineRankingRow(
            subject: "account-a", rank: 1, score: 9000, pct: nil, fc: 3000, played: 3174,
            payload: #"{"v":2,"ar":99.5,"wr":98.2,"fcr":0.95,"msp":99.1}"#, displayName: "Alice"
        )
        let hydrated = try OfflineRankingPayload.decodeComboRanking(missingTcs, scope: "0f", fallbackTotalChartedSongs: 3200)
        XCTAssertEqual(hydrated.totalChartedSongs, 3200)

        let presentTcs = OfflineRankingRow(
            subject: "account-a", rank: 1, score: 9000, pct: nil, fc: 3000, played: 3174,
            payload: #"{"v":2,"tcs":3240,"ar":99.5,"wr":98.2,"fcr":0.95,"msp":99.1}"#, displayName: "Alice"
        )
        let preserved = try OfflineRankingPayload.decodeComboRanking(presentTcs, scope: "0f", fallbackTotalChartedSongs: 3200)
        XCTAssertEqual(preserved.totalChartedSongs, 3240)
    }

    private func values(_ value: Any) -> Any {
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional { return mirror.children.first.map { values($0.value) } ?? NSNull() }
        if mirror.displayStyle == .collection { return mirror.children.map { values($0.value) } }
        if mirror.displayStyle == .struct || mirror.displayStyle == .class {
            return mirror.children.reduce(into: [String: Any]()) { result, child in
                if let key = child.label { result[key] = values(child.value) }
            }
        }
        return value
    }
}
