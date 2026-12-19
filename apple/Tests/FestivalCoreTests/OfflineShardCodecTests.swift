import CryptoKit
import Foundation
import XCTest
@testable import FestivalCore

final class OfflineShardCodecTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("contracts/fixtures/offline-sync")
    }
    private func raw(_ name: String) throws -> Data { try Data(contentsOf: root.appendingPathComponent("\(name).raw.json")) }
    private func ref(_ name: String) throws -> OfflineShardRef {
        let raw = try raw(name)
        let shard = try JSONDecoder().decode(OfflineShard.self, from: raw)
        let wire = try Data(contentsOf: root.appendingPathComponent("\(name).bin"))
        let c = shard.cols
        let rows: Int
        switch shard.domain {
        case "offline-meta": rows = c.key.count
        case "offline-dir": rows = c.ord.count
        case "offline-boards", "offline-bandboards": rows = c.row.rank.count
        default: rows = c.stat.subject.count
        }
        return .init(shardKey: shard.shard, sha256: SHA256.hash(data: wire).map { String(format: "%02x", $0) }.joined(), wireBytes: wire.count, rawBytes: raw.count, rows: rows)
    }
    func testMirroredGoldenFixtures() throws {
        for name in ["boards", "boards-boundary", "boards-leeway-inexact", "boards-overflow", "boards-reported-zero", "bandboards", "dir-acct", "dir-band", "fl-nulls", "meta", "profiles", "rankings"] {
            let reference = try ref(name)
            let wire = try Data(contentsOf: root.appendingPathComponent("\(name).bin"))
            try OfflineShardCodec.verifyWire(wire, sha256: reference.sha256, wireBytes: reference.wireBytes)
            let decoded = try OfflineShardCodec.gunzip(wire, rawBytes: reference.rawBytes)
            XCTAssertEqual(decoded, try raw(name), name)
            let shard = try OfflineShardCodec.decode(decoded, ref: reference, domain: try JSONDecoder().decode(OfflineShard.self, from: decoded).domain, dirEpoch: 1)
            if name == "bandboards" { XCTAssertEqual(shard.cols.member.instrument, [-1]); XCTAssertEqual(shard.cols.member.score, [-1]) }
            if name == "meta" { XCTAssertEqual(shard.cols.key, ["topN"]) }
        }
    }
    func testFFLSPrimitiveVectors() throws {
        let fnv = try JSONDecoder().decode([String: UInt32].self, from: Data(contentsOf: root.appendingPathComponent("fnv.expected.json")))
        for (key, value) in fnv { XCTAssertEqual(OfflineFNV1a32.hash(key), value, key) }
        let names = try JSONDecoder().decode([String].self, from: Data(contentsOf: root.appendingPathComponent("name-fold.expected.json")))
        let nameRaw = try JSONDecoder().decode(OfflineShard.self, from: raw("name-fold"))
        XCTAssertEqual(nameRaw.cols.name.map(OfflineNameFold.fold), names)
        let leeway = try JSONDecoder().decode(OfflineJSON.self, from: Data(contentsOf: root.appendingPathComponent("leeway-codec.expected.json")))
        let encoded = try JSONDecoder().decode(OfflineShard.self, from: raw("leeway-codec"))
        if case let .object(expected) = leeway, case let .array(monotone) = expected["monotone"],
           let raw = encoded.cols.value[encoded.cols.key.firstIndex(of: "monotone")!] as String? {
            XCTAssertEqual(try OfflineLeewayCodec.offsets(raw), monotone.compactMap { if case let .integer(value) = $0 { return Int(value) }; return nil })
        }
        if case let .object(expected) = leeway, case let .array(exact) = expected["exact"],
           let raw = encoded.cols.value[encoded.cols.key.firstIndex(of: "exact")!] as String? {
            let bits = try OfflineLeewayCodec.exact(raw)
            XCTAssertEqual((0..<101).map { OfflineLeewayCodec.bit(bits, $0) }, exact.compactMap { if case let .bool(value) = $0 { return value }; return nil })
        }
        if case let .object(expected) = leeway, case let .array(removed) = expected["removed"],
           let index = encoded.cols.key.firstIndex(of: "removed") {
            XCTAssertEqual(
                try OfflineLeewayCodec.offsets(encoded.cols.value[index]),
                removed.compactMap { if case let .integer(value) = $0 { return Int(value) }; return nil }
            )
        }
        let boundary = try JSONDecoder().decode(OfflineJSON.self, from: Data(contentsOf: root.appendingPathComponent("boards-boundary.expected.json")))
        if case let .object(expected) = boundary, case let .array(thresholds) = expected["thresholds"] {
            let ints = thresholds.compactMap { if case let .integer(value) = $0 { return Int(value) }; return nil }
            XCTAssertEqual(ints, [
                OfflineLeewayCodec.threshold(rawMaxScore: 100_000, leewayTenths: 1),
                OfflineLeewayCodec.threshold(rawMaxScore: 250_000, leewayTenths: 15),
            ])
        }
    }
    func testPrimitivesAndBandGolden() throws {
        XCTAssertEqual(OfflineBandIdentity.createBandId(bandType: "Band_Duets", teamKey: "a:b"), "f6cbe362-6e9f-507c-b2c3-81b571fd222e")
        XCTAssertEqual(OfflineBandIdentity.createBandId(bandType: "Band_Duets", teamKey: "acct-a:acct-sf"), "aed4d696-6c5f-5379-8c62-a01a79cc8e39")
        XCTAssertEqual(OfflineBandIdentity.createBandId(bandType: "Band_Duets", teamKey: "aaa:bbb"), "b4c2d041-0086-5efe-9edf-ffbef4bf7cc2")
        XCTAssertEqual(OfflineBandIdentity.createBandId(bandType: "Band_Quad", teamKey: "0123456789abcdef0123456789abcdef:fedcba9876543210fedcba9876543210"), "b87e6cd0-6566-5e49-9d94-d4852ef7ad15")
        XCTAssertEqual(OfflineBandIdentity.createBandId(bandType: "Band_Trios", teamKey: "a:b:c"), "9d8a8e94-f882-50e0-85dc-8f6cee403ccc")
        XCTAssertEqual(OfflineBandIdentity.createBandId(bandType: " Band_Trios\n", teamKey: " a:b:c "), "9d8a8e94-f882-50e0-85dc-8f6cee403ccc")
        XCTAssertEqual(OfflineFNV1a32.hash(""), 0x811c9dc5)
        XCTAssertEqual(OfflineNameFold.fold("  CAFÉ\tA "), "cafe a")
        XCTAssertEqual(OfflineUUIDCodec.uuid(OfflineUUIDCodec.data(UUID(uuidString: "f6cbe362-6e9f-507c-b2c3-81b571fd222e")!))?.uuidString.lowercased(), "f6cbe362-6e9f-507c-b2c3-81b571fd222e")
        let flags = OfflineScoreFlags(fl: 28)
        XCTAssertNil(flags.stars); XCTAssertEqual(flags.difficulty, -1)
        XCTAssertNil(OfflineScoreFlags(fl: 0).isFullCombo)
        XCTAssertEqual(OfflineScoreFlags(fl: 0).difficulty, -1)
        XCTAssertThrowsError(try OfflineScoreFlags.validated(256))
        XCTAssertFalse(OfflineShardCodec.validMetaKey("subject_status:p:abc"))
        XCTAssertFalse(OfflineShardCodec.validMetaKey("offline-meta:keys"))
        XCTAssertFalse(OfflineShardCodec.validMetaKey("local:subject_families:p:abc"))
        XCTAssertTrue(OfflineShardCodec.validMetaKey("topN"))
    }
    func testCursorAndWireRejection() throws {
        XCTAssertEqual(OfflineSyncCursor.encode(["b": "s1.2", "a": "e1.1"]), "s1.eyJhIjoiZTEuMSIsImIiOiJzMS4yIn0")
        XCTAssertEqual(try OfflineSyncCursor.decode("s1.eyJhIjoiZTEuMSIsImIiOiJzMS4yIn0"), ["a": "e1.1", "b": "s1.2"])
        let reference = try ref("boards")
        let wire = try Data(contentsOf: root.appendingPathComponent("boards.bin"))
        XCTAssertThrowsError(try OfflineShardCodec.verifyWire(wire, sha256: String(repeating: "0", count: 64), wireBytes: wire.count))
        XCTAssertThrowsError(try OfflineShardCodec.gunzip(wire, rawBytes: reference.rawBytes + 1))
        let overflowWire = try Data(contentsOf: root.appendingPathComponent("boards-overflow.bin"))
        XCTAssertThrowsError(try OfflineShardCodec.gunzip(overflowWire, rawBytes: 10))
        XCTAssertThrowsError(try OfflineLeewayCodec.exact(Data(repeating: 0xff, count: 13).base64EncodedString()))
        // Zigzag delta -1 (0x01) as first element decodes to signed -1; trailing/truncated bytes reject.
        var signedPayload = [UInt8](repeating: 0, count: 101)
        signedPayload[0] = 1
        XCTAssertEqual(try OfflineLeewayCodec.offsets(Data(signedPayload).base64EncodedString()).first, -1)
        XCTAssertThrowsError(try OfflineLeewayCodec.offsets(Data(signedPayload + [0]).base64EncodedString()))
        XCTAssertThrowsError(try OfflineLeewayCodec.offsets(Data(signedPayload.dropLast()).base64EncodedString()))
    }

    func testRejectsOverlappingAndOmittedChildRanges() throws {
        // Two boards both pointing at [0..<1] out of 2 child rows duplicates row 0 and omits row 1.
        let overlappingJSON = Data(#"{"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":1,"dirEpoch":1,"cols":{"songId":["s1","s2"],"reportedTotalEntries":[1,1],"localEntries":[1,1],"showTotals":[1,1],"rawMaxScore":[null,null],"leewayRemovedAbove":[null,null],"leewayExact":[null,null],"rowStart":[0,0],"rowCount":[1,1],"row":{"account":[1,2],"rank":[1,1],"apiRank":[1,1],"score":[100000,90000],"accuracy":[1000000,1000000],"fl":[223,223],"season":[1,1],"pct":[1000000,1000000]}}}"#.utf8)
        let ref = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "a", count: 64), wireBytes: 10, rawBytes: overlappingJSON.count, rows: 2)
        XCTAssertThrowsError(try OfflineShardCodec.decode(overlappingJSON, ref: ref, domain: "offline-boards", dirEpoch: 1))

        // Uncovered trailing child row (only [0..<1] referenced out of 2 child rows) must also reject.
        let omittedJSON = Data(#"{"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":1,"dirEpoch":1,"cols":{"songId":["s1"],"reportedTotalEntries":[1],"localEntries":[1],"showTotals":[1],"rawMaxScore":[null],"leewayRemovedAbove":[null],"leewayExact":[null],"rowStart":[0],"rowCount":[1],"row":{"account":[1,2],"rank":[1,2],"apiRank":[1,2],"score":[100000,90000],"accuracy":[1000000,1000000],"fl":[223,223],"season":[1,1],"pct":[1000000,1000000]}}}"#.utf8)
        XCTAssertThrowsError(try OfflineShardCodec.decode(omittedJSON, ref: ref, domain: "offline-boards", dirEpoch: 1))
    }

    func testSubjectDocPreservesExactNumericPrecision() throws {
        let verbatimDoc = #"{"u64":18446744073709551615,"bigNeg":-18446744073709551615,"precise":0.12345678901234567890123456789,"floatZero":1.0,"huge":123456789012345678901234567890123456789012345}"#
        let shardText = #"{"fmt":"fstc/1","domain":"offline-subjects","shard":"p.rankings","pub":5,"dirEpoch":null,"doc":"# + verbatimDoc + #"}"#
        let shardJSON = Data(shardText.utf8)
        let ref = OfflineShardRef(shardKey: "p.rankings", sha256: String(repeating: "b", count: 64), wireBytes: 10, rawBytes: shardJSON.count, rows: 1)
        let shard = try OfflineShardCodec.decode(shardJSON, ref: ref, domain: "offline-subjects", dirEpoch: nil)
        XCTAssertEqual(try shard.docData(), Data(verbatimDoc.utf8))

        let decodedJSON = try JSONDecoder().decode(OfflineJSON.self, from: Data(#"{"u64":18446744073709551615,"precise":0.12345678901234567890123456789}"#.utf8))
        let reencoded = try String(decoding: decodedJSON.data(), as: UTF8.self)
        XCTAssertTrue(reencoded.contains("18446744073709551615"), reencoded)
        XCTAssertTrue(reencoded.contains("0.12345678901234567890123456789"), reencoded)
    }

    func testDirectoryAccountShardAllowsEmptySentinelAndRejectsMalformedId() throws {
        let validJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":2267,"dirEpoch":1,"cols":{"ord":[0,1],"id":["","0000496c86914ecb83b0a1ed52cfc976"],"name":["","gamefather2112"],"fold":["","gamefather2112"]}}"#.utf8)
        let validRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "a", count: 64), wireBytes: 10, rawBytes: validJSON.count, rows: 2)
        let shard = try OfflineShardCodec.decode(validJSON, ref: validRef, domain: "offline-dir", dirEpoch: 1)
        XCTAssertEqual(shard.cols.id, ["", "0000496c86914ecb83b0a1ed52cfc976"])

        let malformedJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":2267,"dirEpoch":1,"cols":{"ord":[0],"id":["NOT-HEX"],"name":["bad"],"fold":["bad"]}}"#.utf8)
        let malformedRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "b", count: 64), wireBytes: 10, rawBytes: malformedJSON.count, rows: 1)
        XCTAssertThrowsError(try OfflineShardCodec.decode(malformedJSON, ref: malformedRef, domain: "offline-dir", dirEpoch: 1))
    }
}
