import Foundation
import XCTest
@testable import FestivalCore

final class SyncAPIOfflineTests: XCTestCase {
    func testRankingsSchemaTwoIsScopedToRankings() throws {
        for version in [1, 2, 3] {
            for domain in ["offline-rankings", "offline-boards"] {
                let manifest = Data("""
                {"syncVersion":1,"appVersion":"2612.18.01","cursor":"s1.e1","domains":{
                  "\(domain)":{"schemaVersion":\(version),"status":"ready","position":"e1.1","publicationId":1,"dirEpoch":1,"shards":[]}
                }}
                """.utf8)
                let decoded = try JSONDecoder().decode(SyncManifest.self, from: manifest)
                if version == 1 || (version == 2 && domain == "offline-rankings") {
                    XCTAssertNoThrow(try decoded.validate(expectedAppVersion: "2612.18.01"))
                } else {
                    XCTAssertThrowsError(try decoded.validate(expectedAppVersion: "2612.18.01"))
                }
            }
        }
    }

    func testOfflineSyncManifestDecodeAndStatusRules() throws {
        let ready = try JSONDecoder().decode(OfflineDomainManifest.self, from: Data("""
        {"status":"ready","position":"e1.2","publicationId":123,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]}
        """.utf8))
        XCTAssertEqual(ready.status, .ready)
        XCTAssertEqual(ready.position, "e1.2")
        try ready.validate(isSubject: false)

        let building = try JSONDecoder().decode(OfflineDomainManifest.self, from: Data("""
        {"status":"building","retryAfterSec":30,"shards":[]}
        """.utf8))
        XCTAssertEqual(building.status, .building)
        try building.validate(isSubject: false)

        let notRegistered = try JSONDecoder().decode(OfflineDomainManifest.self, from: Data("""
        {"status":"not_registered","purge":true,"shards":[]}
        """.utf8))
        XCTAssertEqual(notRegistered.status, .not_registered)
        try notRegistered.validate(isSubject: true)
        XCTAssertThrowsError(try notRegistered.validate(isSubject: false))

        let missingDirEpoch = try JSONDecoder().decode(OfflineDomainManifest.self, from: Data("""
        {"status":"ready","position":"e1.2","publicationId":123,"shards":[]}
        """.utf8))
        XCTAssertThrowsError(try missingDirEpoch.validate(isSubject: false))
    }

    func testOfflineSyncPoliciesAndHintsURLSupportV2Fallback() throws {
        XCTAssertTrue(SyncRequestPolicy.offlineManifest.allowsExpensive)
        XCTAssertTrue(SyncRequestPolicy.offlineManifest.allowsConstrained)
        XCTAssertEqual(SyncRequestPolicy.offlineManifest.maxBytes, 4_194_304)
        XCTAssertFalse(SyncRequestPolicy.offlineBlob(allowsCellular: false, allowsConstrained: false).allowsExpensive)
        XCTAssertTrue(SyncRequestPolicy.offlineBlob(allowsCellular: true, allowsConstrained: true).allowsConstrained)

        let api = try FestivalAPI(baseURL: URL(string: "https://festival.example.test")!)
        let v2 = try api.syncHintsURL(version: 2)
        let v1 = try api.syncHintsURL(version: 1)
        XCTAssertEqual(v2.absoluteString, "wss://festival.example.test/api/sync/ws?v=2")
        XCTAssertEqual(v1.absoluteString, "wss://festival.example.test/api/sync/ws?v=1")
        XCTAssertThrowsError(try api.syncHintsURL(version: 3))
    }

    func testSubjectKeyValidationRequires32LowercaseHexForPlayersAndLowercaseUUIDForBands() {
        XCTAssertTrue(OfflineSyncCursor.validSubject("p:0000000000000000000000000000000a"))
        XCTAssertFalse(OfflineSyncCursor.validSubject("p:acc1"))
        XCTAssertFalse(OfflineSyncCursor.validSubject("p:0000000000000000000000000000000A"))
        XCTAssertTrue(OfflineSyncCursor.validSubject("b:11111111-2222-3333-4444-555555555555"))
        XCTAssertFalse(OfflineSyncCursor.validSubject("b:11111111-2222-3333-4444-55555555555A"))
    }

    func testShardRefAcceptsExact16MiBRawBytesAndRejectsOverflow() throws {
        let exact = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "a", count: 64), wireBytes: 4_194_304, rawBytes: 16_777_216, rows: 1)
        try exact.validate()
        let tooBig = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "a", count: 64), wireBytes: 4_194_304, rawBytes: 16_777_217, rows: 1)
        XCTAssertThrowsError(try tooBig.validate())
    }

    func testSyncHintV2ParseCoversOfflineGlobalAndSubjectsAndRejectsBadEpochs() throws {
        let payload = Data("""
        {"type":"sync_changed","v":2,"seq":7,"publicationId":42,"spreadMs":500,"domains":{"songs":"e1.3","offline-boards":"e1.5","offline-subjects":"s1.9"},"changed":["offline-boards"]}
        """.utf8)
        let hint = try XCTUnwrap(SyncHint.parse(payload))
        XCTAssertEqual(hint.version, 2)
        XCTAssertEqual(hint.seq, 7)
        XCTAssertEqual(hint.positions["offline-boards"]?.rawValue, "e1.5")
        XCTAssertEqual(hint.positions["offline-subjects"]?.rawValue, "s1.9")
        XCTAssertTrue(hint.changed.contains("offline-boards"))

        let badEpoch = Data("""
        {"type":"sync_changed","v":2,"seq":8,"publicationId":42,"spreadMs":0,"domains":{"offline-subjects":"e1.9"}}
        """.utf8)
        XCTAssertNil(SyncHint.parse(badEpoch))

        let unknownNonString = Data("""
        {"type":"sync_changed","v":2,"seq":9,"publicationId":42,"spreadMs":0,"domains":{"songs":"e1.4","future_obj":{"v":1},"future_num":7,"future_null":null,"offline-future":123,"offline-future-bad":"not-a-position"}}
        """.utf8)
        let parsedUnknown = try XCTUnwrap(SyncHint.parse(unknownNonString))
        XCTAssertEqual(parsedUnknown.positions["songs"]?.rawValue, "e1.4")
        XCTAssertEqual(parsedUnknown.positions.count, 1)
    }

    func testSyncManifestIgnoresUnknownOfflineDomainsAndRejectsOfflineSubjects() throws {
        let withUnknown = Data("""
        {
          "syncVersion": 1,
          "appVersion": "2612.18.01",
          "cursor": "s1.e1",
          "domains": {
            "offline-meta": {"status":"ready","position":"e1.1","publicationId":1,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
            "offline-future": {"unexpected": 42},
            "offline-future-scalar": 99
          }
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(SyncManifest.self, from: withUnknown)
        try decoded.validate(expectedAppVersion: "2612.18.01")
        XCTAssertEqual(Set(decoded.domains.offline.keys), ["offline-meta"])

        let withSubjects = Data("""
        {
          "syncVersion": 1,
          "appVersion": "2612.18.01",
          "cursor": "s1.e1",
          "domains": {
            "offline-subjects": {"status":"ready","position":"s1.1","publicationId":1,"shards":[]}
          }
        }
        """.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(SyncManifest.self, from: withSubjects))
    }

    func testStructured429And503PreserveRetryAfterBeforeActionError() async throws {
        struct StubTransport: HTTPTransport {
            let status: Int
            let body: Data
            let retryAfter: String
            func send(_ request: URLRequest) async throws -> HTTPResult {
                HTTPResult(status: status, data: body, headers: ["Retry-After": retryAfter, "Content-Type": "application/json"])
            }
        }
        let actionBody = Data(#"{"errorCode":1000,"errorKey":"rate_limited","action":"show_unexpected_error"}"#.utf8)
        let api429 = try FestivalAPI(
            baseURL: URL(string: "https://festival.example.test")!,
            transport: StubTransport(status: 429, body: actionBody, retryAfter: "95"),
            appVersion: "2612.18.01"
        )
        do {
            _ = try await api429.syncManifest(appVersion: "2612.18.01", cursor: nil, etag: nil, domains: ["offline-meta"], policy: .offlineManifest)
            XCTFail("Expected ArtworkHTTPError")
        } catch let error as ArtworkHTTPError {
            XCTAssertEqual(error.status, 429)
            XCTAssertEqual(error.retryAfter, "95")
        }
        do {
            _ = try await api429.syncSubjects(appVersion: "2612.18.01", subjects: ["p:00000000000000000000000000000001"], cursor: nil, etag: nil)
            XCTFail("Expected ArtworkHTTPError")
        } catch let error as ArtworkHTTPError {
            XCTAssertEqual(error.status, 429)
            XCTAssertEqual(error.retryAfter, "95")
        }
        let api503 = try FestivalAPI(
            baseURL: URL(string: "https://festival.example.test")!,
            transport: StubTransport(status: 503, body: actionBody, retryAfter: "45"),
            appVersion: "2612.18.01"
        )
        do {
            _ = try await api503.syncOfflineShard(sha256: String(repeating: "a", count: 64), wireBytes: 16, rawBytes: 32, policy: .offlineBlob(allowsCellular: true, allowsConstrained: true))
            XCTFail("Expected ArtworkHTTPError")
        } catch let error as ArtworkHTTPError {
            XCTAssertEqual(error.status, 503)
            XCTAssertEqual(error.retryAfter, "45")
        }
    }
}
