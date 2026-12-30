import Foundation
import SQLite3
import os
import XCTest
@testable import FestivalCore

final class OfflineSQLiteStoreTests: XCTestCase {
    func testMemoryStoreCanCommitReadAndClear() async throws {
        let store = OfflineSQLiteStore()
        let ref = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "a", count: 64), wireBytes: 1, rawBytes: 1, rows: 1)
        let shard = try JSONDecoder().decode(OfflineShard.self, from: Data("""
        {"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":1,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}
        """.utf8))
        let manifest = OfflineDomainManifest(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [ref])
        _ = try await store.applyGlobal(.init(manifests: ["offline-meta": manifest], shards: ["offline-meta": ["meta": shard]]))
        XCTAssertEqual(try store.readStore.meta("topN"), "200")
        XCTAssertEqual(try store.readStore.domainCoverage().domains["offline-meta"]?.publicationId, 1)
        let cleared = await store.clear()
        XCTAssertTrue(cleared)
        XCTAssertNil(try store.readStore.meta("topN"))
    }

    func testDiskStorageMetricsMatchActivePagesAndInvalidateAcrossGeneration() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("fna-storage-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = OfflineSQLiteStore(rootDirectory: root)
        let empty = await store.storageMetrics()
        XCTAssertTrue(empty.isEmpty)
        let ref = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "a", count: 64), wireBytes: 1, rawBytes: 1, rows: 1)
        let shard = try JSONDecoder().decode(OfflineShard.self, from: Data("""
        {"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":1,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}
        """.utf8))
        let commit = try await store.applyGlobal(.init(manifests: [
            "offline-meta": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [ref]),
            "offline-boards": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1),
            "offline-rankings": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1),
        ], shards: ["offline-meta": ["meta": shard]]))
        let metrics = await store.storageMetrics()
        let db = root.appendingPathComponent("gen-\(commit.generation.uuidString)").appendingPathComponent("festival.sqlite")
        let reader = try OfflineSQLiteConnection(path: db.path, flags: SQLITE_OPEN_READONLY)
        let size = try (reader.scalar("PRAGMA page_count") - reader.scalar("PRAGMA freelist_count")) * reader.scalar("PRAGMA page_size")
        let attributed = metrics.values.reduce(Int64(0)) { $0 + $1.bytes }
        XCTAssertEqual(attributed, size)
        XCTAssertGreaterThan(metrics[.topSongLeaderboards]?.bytes ?? 0, 0)
        XCTAssertGreaterThan(metrics[.topGlobalLeaderboards]?.bytes ?? 0, 0)
        if (try? reader.scalar("SELECT 1 FROM dbstat LIMIT 1")) != nil {
            let allocatedTables = try reader.scalar("SELECT SUM(d.pgsize) FROM dbstat d WHERE d.aggregate = TRUE")
            let pageSize = try reader.scalar("PRAGMA page_size")
            XCTAssertGreaterThanOrEqual(allocatedTables, size - pageSize)
        }
        let cleared = await store.clear()
        XCTAssertTrue(cleared)
        let after = await store.storageMetrics()
        XCTAssertTrue(after.isEmpty)
    }

    func testDDLContainsNormalizedTables() throws {
        let ddl = OfflineSQLiteSchema.ddl
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/offline-schema.sql")
        XCTAssertEqual(ddl, try String(contentsOf: fixture, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
        for table in ["domain_state", "meta", "account", "band", "band_member", "board", "solo_row", "band_row", "band_row_member", "scope", "player_stat", "band_stat", "subject", "subject_score", "subject_doc", "subject_rank_history", "shard"] {
            XCTAssertTrue(ddl.contains("CREATE TABLE \(table)("), table)
        }
        XCTAssertFalse(ddl.contains("AUTOINCREMENT"))
        XCTAssertEqual(ddl.components(separatedBy: "WITHOUT ROWID").count - 1, 6)
        XCTAssertTrue(ddl.contains("subject(key TEXT PRIMARY KEY, kind INTEGER NOT NULL, position TEXT NOT NULL, publication_id INTEGER NOT NULL, updated_at INTEGER NOT NULL)"))
    }

    func testDiskRebuildPreservesUnchangedShardsAndRotatesGeneration() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("fna-store-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        defer { try? FileManager.default.removeItem(at: tmp) }
        XCTAssertTrue(OfflineSQLiteStore.hasCanonicalOfflineLayout(root))

        let store = OfflineSQLiteStore(rootDirectory: root)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "a", count: 64), wireBytes: 1, rawBytes: 1, rows: 1)
        let metaShard = try JSONDecoder().decode(OfflineShard.self, from: Data("""
        {"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":1,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}
        """.utf8))
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "b", count: 64), wireBytes: 1, rawBytes: 1, rows: 1)
        let acctShard = try JSONDecoder().decode(OfflineShard.self, from: Data("""
        {"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[0],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}
        """.utf8))
        let c1 = try await store.applyGlobal(.init(
            manifests: [
                "offline-meta": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [metaRef]),
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [acctRef]),
            ],
            shards: ["offline-meta": ["meta": metaShard], "offline-dir": ["acct:0": acctShard]]
        ))
        let c2 = try await store.applyGlobal(.init(
            manifests: ["offline-meta": .init(status: .ready, position: "e1.2", publicationId: 2, dirEpoch: 1, reset: true, shards: [metaRef])],
            shards: ["offline-meta": ["meta": metaShard]],
            forceRebuild: true
        ))
        XCTAssertNotEqual(c1.generation, c2.generation)
        XCTAssertEqual(try store.readStore.meta("topN"), "200")
        XCTAssertEqual(try store.readStore.searchAccounts(query: "ali", limit: 10), ["00000000000000000000000000000001"])
    }

    func testExclusiveLeaseBlocksWriterAndCorruptionQuarantines() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("fna-lease-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = OfflineSQLiteStore(rootDirectory: root)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "a", count: 64), wireBytes: 1, rawBytes: 1, rows: 1)
        let metaShard = try JSONDecoder().decode(OfflineShard.self, from: Data("""
        {"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":1,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}
        """.utf8))
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-meta": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [metaRef])],
            shards: ["offline-meta": ["meta": metaShard]]
        ))
        if let lease = SyncRootLease.open(directory: tmp) {
            XCTAssertTrue(lease.tryExclusive())
            do {
                _ = try await store.applyGlobal(.init(manifests: [:], shards: [:]))
                XCTFail("Expected OfflineSQLiteStoreError.busy under exclusive SyncRootLease")
            } catch OfflineSQLiteStoreError.busy {}
        }
        let gen = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        try Data("NOT_A_VALID_SQLITE_HEADER_000000".utf8).write(to: root.appendingPathComponent(gen).appendingPathComponent("festival.sqlite"))
        let reopened = OfflineSQLiteStore(rootDirectory: root)
        do {
            _ = try await reopened.applyGlobal(.init(manifests: [:], shards: [:]))
            XCTFail("Expected OfflineSQLiteStoreError.corrupt")
        } catch OfflineSQLiteStoreError.corrupt {}
        _ = try await reopened.applyGlobal(.init(
            manifests: ["offline-meta": .init(status: .ready, position: "e1.2", publicationId: 2, dirEpoch: 1, shards: [metaRef])],
            shards: ["offline-meta": ["meta": metaShard]]
        ))
        XCTAssertEqual(try reopened.readStore.meta("topN"), "200")
    }

    func testClearDomainSeparatesScoresAndRivals() async throws {
        let store = OfflineSQLiteStore()
        let pScoresJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.scores","pub":1,"dirEpoch":null,"cols":{
            "songId":["song-1"],"instrument":[0],"apiOrd":[0],"score":[100000],"accuracy":[995000],"fl":[35],
            "season":[1],"rank":[2],"totalEntries":[50],"percentile":[0.96],"endTime":[null],"lastPlayedAt":[null],
            "minLeeway":[0.0],"validScores":["[{\\"acc\\":995,\\"sc\\":100000,\\"fc\\":true,\\"ml\\":0.0}]"],"isValid":[1],"validScore":[100000],
            "validAccuracy":[995000],"validIsFc":[1],"validStars":[5],"validRank":[2],"validTotalEntries":[50],"validLastPlayedAt":[null]
        }}
        """.utf8)
        let pRivalsAllJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.rivals_all","pub":1,"dirEpoch":null,"doc":{"combos":[
            {"above":[{"accountId":"r-1","displayName":"Alpha"}],"below":[{"accountId":"r-2","displayName":"Bravo"}]}
        ]}}
        """.utf8)
        let pRivalsLbJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.rivals_lb","pub":1,"dirEpoch":null,"doc":{"instruments":{
            "0":{"score":{"above":[{"accountId":"r-2","displayName":"Bravo"}],"below":[{"accountId":"r-3","displayName":"Charlie"}]}}
        }}}
        """.utf8)
        let sRef = OfflineShardRef(shardKey: "p.scores", sha256: String(repeating: "1", count: 64), wireBytes: 10, rawBytes: pScoresJSON.count, rows: 1)
        let rAllRef = OfflineShardRef(shardKey: "p.rivals_all", sha256: String(repeating: "2", count: 64), wireBytes: 10, rawBytes: pRivalsAllJSON.count, rows: 1)
        let rLbRef = OfflineShardRef(shardKey: "p.rivals_lb", sha256: String(repeating: "3", count: 64), wireBytes: 10, rawBytes: pRivalsLbJSON.count, rows: 1)
        let sShard = try OfflineShardCodec.decode(pScoresJSON, ref: sRef, domain: "offline-subjects", dirEpoch: nil)
        let rAllShard = try OfflineShardCodec.decode(pRivalsAllJSON, ref: rAllRef, domain: "offline-subjects", dirEpoch: nil)
        let rLbShard = try OfflineShardCodec.decode(pRivalsLbJSON, ref: rLbRef, domain: "offline-subjects", dirEpoch: nil)
        let manifest = OfflineDomainManifest(status: .ready, position: "s1.1", publicationId: 1, dirEpoch: nil, shards: [sRef, rAllRef, rLbRef])
        _ = try await store.applySubjects(.init(
            manifests: ["p:00000000000000000000000000000001": manifest],
            shards: ["p:00000000000000000000000000000001": [
                "p.scores": sShard,
                "p.rivals_all": rAllShard,
                "p.rivals_lb": rLbShard,
            ]],
            wantedFamilies: ["p:00000000000000000000000000000001": [.scores, .rivals]],
            selected: ["p:00000000000000000000000000000001"]
        ))
        let before = await store.storageMetrics()
        XCTAssertEqual(before[.selectedProfileScores]?.itemCount, 1)
        XCTAssertEqual(before[.selectedProfileRivals]?.itemCount, 3)
        XCTAssertGreaterThan(before[.selectedProfileRivals]?.bytes ?? 0, 100)
        try await store.clearDomain(.selectedProfileRivals)
        let after = await store.storageMetrics()
        XCTAssertEqual(after[.selectedProfileScores]?.itemCount, 1)
        XCTAssertNil(after[.selectedProfileRivals])
        XCTAssertNil(try store.readStore.meta("local:rivals_count:p:00000000000000000000000000000001"))
    }

    /// Every page's routing reads this store, so a commit in progress must not hold them up.
    func testReadsFinishWhileAGlobalCommitIsWriting() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("fna-read-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = OfflineSQLiteStore(rootDirectory: tmp.appendingPathComponent("Sync/Offline/v1"))
        func batch(_ topN: String, sha: String, publication: Int) throws -> OfflineGlobalBatch {
            let ref = OfflineShardRef(shardKey: "meta", sha256: String(repeating: sha, count: 64), wireBytes: 1, rawBytes: 1, rows: 1)
            let shard = try JSONDecoder().decode(OfflineShard.self, from: Data("""
            {"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":\(publication),"dirEpoch":1,"cols":{"key":["topN"],"value":["\(topN)"]}}
            """.utf8))
            return .init(
                manifests: ["offline-meta": .init(status: .ready, position: "e1.\(publication)", publicationId: publication, dirEpoch: 1, shards: [ref])],
                shards: ["offline-meta": ["meta": shard]]
            )
        }
        _ = try await store.applyGlobal(batch("200", sha: "a", publication: 1))
        let duringCommit = OSAllocatedUnfairLock<[String?]>(initialState: [])
        let readStore = store.readStore
        _ = try await store.applyGlobal(batch("300", sha: "b", publication: 2)) { _, _ in
            // Progress is reported from inside the write transaction.
            let done = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                let value = try? readStore.meta("topN")
                duringCommit.withLock { $0.append(value) }
                done.signal()
            }
            XCTAssertEqual(done.wait(timeout: .now() + 2), .success, "a read waited for the commit")
        }
        XCTAssertFalse(duringCommit.withLock { $0.isEmpty })
        XCTAssertEqual(duringCommit.withLock { $0.first }, "200")
        XCTAssertEqual(try readStore.meta("topN"), "300")
    }

    func testApplyGlobalReportsMonotonicShardProgress() async throws {
        let store = OfflineSQLiteStore()
        let metaJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":1,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}
        """.utf8)
        let acctJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}
        """.utf8)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "a", count: 64), wireBytes: 10, rawBytes: metaJSON.count, rows: 1)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "b", count: 64), wireBytes: 10, rawBytes: acctJSON.count, rows: 1)
        let metaShard = try OfflineShardCodec.decode(metaJSON, ref: metaRef, domain: "offline-meta", dirEpoch: 1)
        let acctShard = try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)

        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            private var pairs: [(Int, Int)] = []
            func append(_ pair: (Int, Int)) {
                lock.lock(); pairs.append(pair); lock.unlock()
            }
            func snapshot() -> [(Int, Int)] {
                lock.lock(); defer { lock.unlock() }; return pairs
            }
        }
        let collector = Collector()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-meta": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [metaRef]),
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [acctRef]),
            ],
            shards: [
                "offline-meta": ["meta": metaShard],
                "offline-dir": ["acct:0": acctShard],
            ]
        )) { done, total in
            collector.append((done, total))
        }
        let events = collector.snapshot()
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.first?.0, 1)
        XCTAssertEqual(events.first?.1, 2)
        XCTAssertEqual(events.last?.0, 2)
        XCTAssertEqual(events.last?.1, 2)
    }

    func testPurgeUnselectedSubjectsRemovesStatusOnlyMarkers() async throws {
        let store = OfflineSQLiteStore()
        let key = "p:00000000000000000000000000000002"
        let building = OfflineDomainManifest(status: .building, retryAfterSec: 30)
        _ = try await store.applySubjects(.init(
            manifests: [key: building],
            shards: [:],
            wantedFamilies: [key: [.scores]],
            selected: [key]
        ))
        XCTAssertEqual(try store.readStore.subjectStatus(key), .building)
        let purged = try await store.purgeUnselectedSubjects(keeping: [])
        XCTAssertTrue(purged)
        XCTAssertNil(try store.readStore.subjectStatus(key))
    }

    func testEmptyInstrumentShardAppearsInSyncedInventoryAndBandBoardRejectsComboFilter() async throws {
        let store = OfflineSQLiteStore()
        let emptyBoardJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-boards","shard":"inst:3:b0","pub":1,"dirEpoch":1,"cols":{
            "songId":[],"reportedTotalEntries":[],"localEntries":[],"showTotals":[],"rawMaxScore":[],"leewayExact":[],
            "leewayOffsets":[],"rowStart":[],"rowCount":[],"row":{"account":[],"rank":[],"score":[],"accuracy":[],"fl":[],"season":[],"pct":[],"endTime":[]}
        }}
        """.utf8)
        let emptyRef = OfflineShardRef(shardKey: "inst:3:b0", sha256: String(repeating: "3", count: 64), wireBytes: 10, rawBytes: emptyBoardJSON.count, rows: 0)
        let emptyShard = try OfflineShardCodec.decode(emptyBoardJSON, ref: emptyRef, domain: "offline-boards", dirEpoch: 1)
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [emptyRef])],
            shards: ["offline-boards": ["inst:3:b0": emptyShard]]
        ))
        let inventory = await store.syncedSoloBoardInstruments()
        XCTAssertTrue(inventory.contains(Instrument.allCases[3]))
        let storedBefore = await store.hasStoredState(for: .topSongLeaderboards)
        XCTAssertTrue(storedBefore)
        let coverage = try store.readStore.domainCoverage()
        XCTAssertTrue(coverage.syncedSoloInstruments.contains(Instrument.allCases[3]))
        XCTAssertNil(try store.readStore.bandBoard(songId: "song-1", bandType: .duets, comboId: "03", page: 1, pageSize: 25))
        try await store.clearDomain(.topSongLeaderboards)
        let storedAfter = await store.hasStoredState(for: .topSongLeaderboards)
        XCTAssertFalse(storedAfter)
    }

    func testRelaunchRecoversOrphanedOfflineTrashProtectedFromHygiene() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ws4-trash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("Sync/Offline/v1")
        let store1 = OfflineSQLiteStore(rootDirectory: root)
        let emptyBoardJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":42,"dirEpoch":1,"cols":{
            "songId":[],"reportedTotalEntries":[],"localEntries":[],"showTotals":[],"rawMaxScore":[],"leewayExact":[],
            "leewayOffsets":[],"rowStart":[],"rowCount":[],"row":{"account":[],"rank":[],"score":[],"accuracy":[],"fl":[],"season":[],"pct":[],"endTime":[]}
        }}
        """.utf8)
        let ref = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "c", count: 64), wireBytes: 8, rawBytes: emptyBoardJSON.count, rows: 0)
        let shard = try OfflineShardCodec.decode(emptyBoardJSON, ref: ref, domain: "offline-boards", dirEpoch: 1)
        _ = try await store1.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.42", publicationId: 42, dirEpoch: 1, shards: [ref])],
            shards: ["offline-boards": ["inst:0:b0": shard]],
            wantedSoloInstruments: [.lead]
        ))
        let offlineParent = base.appendingPathComponent("Sync/Offline")
        let trash = base.appendingPathComponent("Sync.trash-Offline-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: offlineParent, to: trash)
        let artworkStore = ArtworkDiskStore(rootDirectory: base.appendingPathComponent("Sync/Artwork/v2"))
        let report = await artworkStore.runStartupHygieneIfNeeded()
        XCTAssertEqual(report.removedTrashDirectories, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.path))
        let store2 = OfflineSQLiteStore(rootDirectory: root)
        let recovered = await store2.hasStoredState(for: .topSongLeaderboards)
        XCTAssertTrue(recovered)
        let coverage = try store2.readStore.domainCoverage()
        XCTAssertEqual(coverage.domains["offline-boards"]?.publicationId, 42)
        XCTAssertTrue(coverage.syncedSoloInstruments.contains(.lead))
    }

    func testClearingScoresPreservesRivalsOnlyStatusMarker() async throws {
        let store = OfflineSQLiteStore()
        let key = "p:00000000000000000000000000000003"
        _ = try await store.applySubjects(.init(
            manifests: [key: .init(status: .building, position: nil, publicationId: nil, dirEpoch: nil, shards: [], retryAfterSec: 30)],
            shards: [:],
            wantedFamilies: [key: [.rivals]],
            selected: [key]
        ))
        let hasScores = await store.hasStoredState(for: .selectedProfileScores)
        let hasRivals = await store.hasStoredState(for: .selectedProfileRivals)
        XCTAssertFalse(hasScores)
        XCTAssertTrue(hasRivals)
        try await store.clearDomain(.selectedProfileScores)
        let rivalsAfterScoresClear = await store.hasStoredState(for: .selectedProfileRivals)
        XCTAssertTrue(rivalsAfterScoresClear)
        let statusAfterScoresClear = try store.readStore.subjectStatus(key)
        XCTAssertEqual(statusAfterScoresClear, .building)
        try await store.clearDomain(.selectedProfileRivals)
        let rivalsAfterRivalsClear = await store.hasStoredState(for: .selectedProfileRivals)
        XCTAssertFalse(rivalsAfterRivalsClear)
    }

    func testBlockedOpenUnderWriterLockDoesNotPublishStalePointerAndRereadsCurrent() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ws4-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("Sync/Offline/v1")
        let store1 = OfflineSQLiteStore(rootDirectory: root)
        let boardJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":77,"dirEpoch":1,"cols":{
            "songId":[],"reportedTotalEntries":[],"localEntries":[],"showTotals":[],"rawMaxScore":[],"leewayExact":[],
            "leewayOffsets":[],"rowStart":[],"rowCount":[],"row":{"account":[],"rank":[],"score":[],"accuracy":[],"fl":[],"season":[],"pct":[],"endTime":[]}
        }}
        """.utf8)
        let ref = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "d", count: 64), wireBytes: 8, rawBytes: boardJSON.count, rows: 0)
        let shard = try OfflineShardCodec.decode(boardJSON, ref: ref, domain: "offline-boards", dirEpoch: 1)
        _ = try await store1.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.77", publicationId: 77, dirEpoch: 1, shards: [ref])],
            shards: ["offline-boards": ["inst:0:b0": shard]],
            wantedSoloInstruments: [.lead]
        ))
        let pointerBefore = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)

        let lockURL = base.appendingPathComponent("Sync/.offline-writer.lock")
        let fd = Darwin.open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0)
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)

        let store2 = OfflineSQLiteStore(rootDirectory: root)
        let pointerDuringLock = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
        XCTAssertEqual(pointerDuringLock, pointerBefore)
        flock(fd, LOCK_UN)
        Darwin.close(fd)

        // Read-only queries still see the committed database while writer was deferred; first write rereads current.
        let stored = await store2.hasStoredState(for: .topSongLeaderboards)
        XCTAssertTrue(stored)
        let ref2 = OfflineShardRef(shardKey: "inst:1:b0", sha256: String(repeating: "e", count: 64), wireBytes: 8, rawBytes: boardJSON.count, rows: 0)
        let board1JSON = Data("""
        {"fmt":"fstc/1","domain":"offline-boards","shard":"inst:1:b0","pub":78,"dirEpoch":1,"cols":{
            "songId":[],"reportedTotalEntries":[],"localEntries":[],"showTotals":[],"rawMaxScore":[],"leewayExact":[],
            "leewayOffsets":[],"rowStart":[],"rowCount":[],"row":{"account":[],"rank":[],"score":[],"accuracy":[],"fl":[],"season":[],"pct":[],"endTime":[]}
        }}
        """.utf8)
        let shard2 = try OfflineShardCodec.decode(board1JSON, ref: ref2, domain: "offline-boards", dirEpoch: 1)
        _ = try await store2.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.78", publicationId: 78, dirEpoch: 1, shards: [ref, ref2])],
            shards: ["offline-boards": ["inst:1:b0": shard2]],
            wantedSoloInstruments: [.lead, .bass]
        ))
        let pointerAfter = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
        XCTAssertEqual(pointerAfter, pointerBefore)
        let cov = try store2.readStore.domainCoverage()
        XCTAssertTrue(cov.syncedSoloInstruments.contains(.lead))
        XCTAssertTrue(cov.syncedSoloInstruments.contains(.bass))

        // Warm store1's pooled reader before store2 swaps generations.
        let covWarm = try store1.readStore.domainCoverage()
        XCTAssertEqual(covWarm.domains["offline-boards"]?.publicationId, 78)

        // Swapping current via another store's rebuild must evict pooled readers and be picked up by store1's reads & writes.
        _ = try await store2.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.79", publicationId: 79, dirEpoch: 1, shards: [ref, ref2])],
            shards: ["offline-boards": ["inst:0:b0": shard, "inst:1:b0": shard2]],
            wantedSoloInstruments: [.lead, .bass],
            forceRebuild: true
        ))
        let pointerSwapped = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
        XCTAssertNotEqual(pointerSwapped, pointerBefore)

        // store1's readStore, cursor, and shardSHA must immediately see the swapped generation without a prior write.
        let covAfterSwap = try store1.readStore.domainCoverage()
        XCTAssertEqual(covAfterSwap.domains["offline-boards"]?.publicationId, 79)
        let cursorAfterSwap = try await store1.globalCursor(wantedSoloInstruments: [.lead, .bass])
        XCTAssertEqual(try OfflineSyncCursor.decode(cursorAfterSwap)["offline-boards"], "e1.79")
        let shaAfterSwap = await store1.shardSHA(domain: "offline-boards", key: "inst:1:b0")
        XCTAssertEqual(shaAfterSwap, ref2.sha256)

        let ref3 = OfflineShardRef(shardKey: "inst:2:b0", sha256: String(repeating: "f", count: 64), wireBytes: 8, rawBytes: boardJSON.count, rows: 0)
        let board2JSON = Data("""
        {"fmt":"fstc/1","domain":"offline-boards","shard":"inst:2:b0","pub":80,"dirEpoch":1,"cols":{
            "songId":[],"reportedTotalEntries":[],"localEntries":[],"showTotals":[],"rawMaxScore":[],"leewayExact":[],
            "leewayOffsets":[],"rowStart":[],"rowCount":[],"row":{"account":[],"rank":[],"score":[],"accuracy":[],"fl":[],"season":[],"pct":[],"endTime":[]}
        }}
        """.utf8)
        let shard3 = try OfflineShardCodec.decode(board2JSON, ref: ref3, domain: "offline-boards", dirEpoch: 1)
        _ = try await store1.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.80", publicationId: 80, dirEpoch: 1, shards: [ref, ref2, ref3])],
            shards: ["offline-boards": ["inst:2:b0": shard3]],
            wantedSoloInstruments: [.lead, .bass, .drums]
        ))
        let pointerFinal = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
        XCTAssertEqual(pointerFinal, pointerSwapped)
        let covSwapped = try OfflineSQLiteStore(rootDirectory: root).readStore.domainCoverage()
        XCTAssertEqual(covSwapped.domains["offline-boards"]?.publicationId, 80)
        XCTAssertEqual(covSwapped.syncedSoloInstruments, [.lead, .bass, .drums])
    }

    func testMalformedSoloShardKeyDoesNotCrashGlobalApply() async throws {
        let store = OfflineSQLiteStore()
        let badRef = OfflineShardRef(shardKey: "inst:", sha256: String(repeating: "a", count: 64), wireBytes: 8, rawBytes: 8, rows: 0)
        let commit = try await store.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.5", publicationId: 5, dirEpoch: 1, shards: [badRef])],
            shards: [:],
            wantedSoloInstruments: [.lead]
        ))
        XCTAssertEqual(commit.domains, ["offline-boards"])
    }

    func testUnreadableCorruptStorageReportsHasStoredStateSoDisabledReconciliationClears() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ws4-corrupt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("Sync/Offline/v1")
        let gen = UUID()
        let genDir = root.appendingPathComponent("gen-\(gen.uuidString)")
        try FileManager.default.createDirectory(at: genDir, withIntermediateDirectories: true)
        try Data("not-a-valid-sqlite-database".utf8).write(to: genDir.appendingPathComponent("festival.sqlite"))
        try Data("gen-\(gen.uuidString)\n".utf8).write(to: root.appendingPathComponent("current"))

        let store = OfflineSQLiteStore(rootDirectory: root)
        let hasBoards = await store.hasStoredState(for: .topSongLeaderboards)
        let hasRankings = await store.hasStoredState(for: .topGlobalLeaderboards)
        let hasSuggestions = await store.hasStoredState(for: .offlineSuggestions)
        XCTAssertTrue(hasBoards)
        XCTAssertTrue(hasRankings)
        XCTAssertFalse(hasSuggestions)

        let cleared = await store.clear()
        XCTAssertTrue(cleared)
        let hasBoardsAfterClear = await store.hasStoredState(for: .topSongLeaderboards)
        XCTAssertFalse(hasBoardsAfterClear)
    }

    func testInMemoryForceRebuildReplacesStaleGlobalShardsWhilePreservingSubjects() async throws {
        let store = OfflineSQLiteStore()
        let subjectKey = "p:00000000000000000000000000000005"
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .building, retryAfterSec: 30)],
            shards: [:],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))
        let b0JSON = Data("""
        {"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":10,"dirEpoch":1,"cols":{
            "songId":[],"reportedTotalEntries":[],"localEntries":[],"showTotals":[],"rawMaxScore":[],"leewayExact":[],
            "leewayOffsets":[],"rowStart":[],"rowCount":[],"row":{"account":[],"rank":[],"score":[],"accuracy":[],"fl":[],"season":[],"pct":[],"endTime":[]}
        }}
        """.utf8)
        let b1JSON = Data("""
        {"fmt":"fstc/1","domain":"offline-boards","shard":"inst:1:b0","pub":11,"dirEpoch":1,"cols":{
            "songId":[],"reportedTotalEntries":[],"localEntries":[],"showTotals":[],"rawMaxScore":[],"leewayExact":[],
            "leewayOffsets":[],"rowStart":[],"rowCount":[],"row":{"account":[],"rank":[],"score":[],"accuracy":[],"fl":[],"season":[],"pct":[],"endTime":[]}
        }}
        """.utf8)
        let ref0 = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "1", count: 64), wireBytes: 8, rawBytes: b0JSON.count, rows: 0)
        let ref1 = OfflineShardRef(shardKey: "inst:1:b0", sha256: String(repeating: "2", count: 64), wireBytes: 8, rawBytes: b1JSON.count, rows: 0)
        let shard0 = try OfflineShardCodec.decode(b0JSON, ref: ref0, domain: "offline-boards", dirEpoch: 1)
        let shard1 = try OfflineShardCodec.decode(b1JSON, ref: ref1, domain: "offline-boards", dirEpoch: 1)
        let first = try await store.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [ref0])],
            shards: ["offline-boards": ["inst:0:b0": shard0]],
            wantedSoloInstruments: [.lead]
        ))
        // Force rebuild with only inst:1:b0 (and reset: false) must still drop stale inst:0:b0 and preserve subject state.
        let rebuilt = try await store.applyGlobal(.init(
            manifests: ["offline-boards": .init(status: .ready, position: "e1.11", publicationId: 11, dirEpoch: 1, reset: false, shards: [ref1])],
            shards: ["offline-boards": ["inst:1:b0": shard1]],
            wantedSoloInstruments: [.bass],
            forceRebuild: true
        ))
        XCTAssertNotEqual(rebuilt.generation, first.generation)
        let synced = await store.syncedSoloBoardInstruments()
        XCTAssertEqual(synced, [.bass])
        let staleSha = await store.shardSHA(domain: "offline-boards", key: "inst:0:b0")
        XCTAssertNil(staleSha)
        XCTAssertEqual(try store.readStore.subjectStatus(subjectKey), .building)
    }

    func testInMemoryForceRebuildSameEpochPreservesProfilesAndProfilesDoNotOverwriteRankingTotals() async throws {
        let store = OfflineSQLiteStore()
        let acctJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":10,"dirEpoch":1,"cols":{
            "ord":[1],"id":["00000000000000000000000000000001"],"name":["Alpha"],"fold":["alpha"]
        }}
        """.utf8)
        let rankJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-rankings","shard":"rank:0","pub":10,"dirEpoch":1,"cols":{
            "scopeKind":[0],"code":["lead"],"metric":[0],"totalRanked":[5000],"rowStart":[0],"rowCount":[1],
            "stat":{"subject":[1],"rank":[1],"score":[100000],"pct":[999000],"fc":[10],"played":[20],"payload":[null]}
        }}
        """.utf8)
        let profJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-profiles","shard":"prof:0","pub":9,"dirEpoch":1,"cols":{
            "scopeKind":[0],"code":["lead"],"metric":[0],"totalRanked":[4200],"rowStart":[0],"rowCount":[1],
            "stat":{"subject":[1],"rank":[2],"score":[95000],"pct":[998000],"fc":[9],"played":[19],"payload":[null]}
        }}
        """.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "a", count: 64), wireBytes: 8, rawBytes: acctJSON.count, rows: 1)
        let rankRef = OfflineShardRef(shardKey: "rank:0", sha256: String(repeating: "b", count: 64), wireBytes: 8, rawBytes: rankJSON.count, rows: 1)
        let profRef = OfflineShardRef(shardKey: "prof:0", sha256: String(repeating: "c", count: 64), wireBytes: 8, rawBytes: profJSON.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [acctRef]),
                "offline-rankings": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [rankRef]),
                "offline-profiles": .init(status: .ready, position: "e1.9", publicationId: 9, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)],
                "offline-rankings": ["rank:0": try OfflineShardCodec.decode(rankJSON, ref: rankRef, domain: "offline-rankings", dirEpoch: 1)],
                "offline-profiles": ["prof:0": try OfflineShardCodec.decode(profJSON, ref: profRef, domain: "offline-profiles", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))
        XCTAssertEqual(try store.readStore.rankings(scope: "lead", metric: 0, page: 1, pageSize: 10)?.totalRanked, 5000)

        // Same-epoch forceRebuild omitting lagging offline-profiles and unsupported offline-rankings must retain both.
        let acctJSON2 = Data("""
        {"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":11,"dirEpoch":1,"cols":{
            "ord":[1],"id":["00000000000000000000000000000001"],"name":["Alpha"],"fold":["alpha"]
        }}
        """.utf8)
        let acctRef2 = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "d", count: 64), wireBytes: 8, rawBytes: acctJSON2.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.11", publicationId: 11, dirEpoch: 1, shards: [acctRef2]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON2, ref: acctRef2, domain: "offline-dir", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead],
            forceRebuild: true
        ))
        XCTAssertNotNil(try store.readStore.playerSummary(accountId: "00000000000000000000000000000001"))
        XCTAssertEqual(try store.readStore.rankings(scope: "lead", metric: 0, page: 1, pageSize: 10)?.totalRanked, 5000)

        // Zero ranking total must clear the previous nonzero total so rankings falls back to row count.
        let zeroRankJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-rankings","shard":"rank:0","pub":12,"dirEpoch":1,"cols":{
            "scopeKind":[0],"code":["lead"],"metric":[0],"totalRanked":[0],"rowStart":[0],"rowCount":[1],
            "stat":{"subject":[1],"rank":[1],"score":[100000],"pct":[999000],"fc":[10],"played":[20],"payload":[null]}
        }}
        """.utf8)
        let zeroRankRef = OfflineShardRef(shardKey: "rank:0", sha256: String(repeating: "e", count: 64), wireBytes: 8, rawBytes: zeroRankJSON.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-rankings": .init(status: .ready, position: "e1.12", publicationId: 12, dirEpoch: 1, shards: [zeroRankRef]),
            ],
            shards: [
                "offline-rankings": ["rank:0": try OfflineShardCodec.decode(zeroRankJSON, ref: zeroRankRef, domain: "offline-rankings", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))
        XCTAssertEqual(try store.readStore.rankings(scope: "lead", metric: 0, page: 1, pageSize: 10)?.totalRanked, 1)
    }

    func testInitialFullResetTriggersBulkRebuildOnDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fna-init-reset-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineSQLiteStore(rootDirectory: root)
        let initialPointer = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let metaJSON = Data(#"{"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":1,"dirEpoch":1,"cols":{"key":["topN"],"value":["500"]}}"#.utf8)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "a", count: 64), wireBytes: 8, rawBytes: metaJSON.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-meta": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [metaRef])],
            shards: ["offline-meta": ["meta": try OfflineShardCodec.decode(metaJSON, ref: metaRef, domain: "offline-meta", dirEpoch: 1)]]
        ))
        let postResetPointer = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotEqual(initialPointer, postResetPointer)
    }

    func testStaleSoloBoardPolicyEpochAbortsApplyGlobalAfterShrink() async throws {
        let store = OfflineSQLiteStore()
        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 8, rawBytes: acctJSON.count, rows: 1)
        let leadJSON = Data(#"{"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":1,"dirEpoch":1,"cols":{"songId":["s1"],"reportedTotalEntries":[1],"localEntries":[1],"showTotals":[1],"rawMaxScore":[null],"leewayRemovedAbove":[null],"leewayExact":[null],"rowStart":[0],"rowCount":[1],"row":{"account":[1],"rank":[1],"apiRank":[1],"score":[100000],"accuracy":[1000000],"fl":[223],"season":[1],"pct":[1000000]}}}"#.utf8)
        let bassJSON = Data(#"{"fmt":"fstc/1","domain":"offline-boards","shard":"inst:1:b0","pub":1,"dirEpoch":1,"cols":{"songId":["s1"],"reportedTotalEntries":[1],"localEntries":[1],"showTotals":[1],"rawMaxScore":[null],"leewayRemovedAbove":[null],"leewayExact":[null],"rowStart":[0],"rowCount":[1],"row":{"account":[1],"rank":[1],"apiRank":[1],"score":[90000],"accuracy":[1000000],"fl":[223],"season":[1],"pct":[1000000]}}}"#.utf8)
        let leadRef = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "2", count: 64), wireBytes: 8, rawBytes: leadJSON.count, rows: 1)
        let bassRef = OfflineShardRef(shardKey: "inst:1:b0", sha256: String(repeating: "3", count: 64), wireBytes: 8, rawBytes: bassJSON.count, rows: 1)

        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [acctRef]),
                "offline-boards": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [leadRef, bassRef]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)],
                "offline-boards": [
                    "inst:0:b0": try OfflineShardCodec.decode(leadJSON, ref: leadRef, domain: "offline-boards", dirEpoch: 1),
                    "inst:1:b0": try OfflineShardCodec.decode(bassJSON, ref: bassRef, domain: "offline-boards", dirEpoch: 1),
                ],
            ],
            wantedSoloInstruments: [.lead, .bass]
        ))

        let staleEpoch = await store.currentSoloBoardPolicyEpoch()
        try await store.shrinkSoloBoards(keeping: [.lead])
        let afterShrink = await store.syncedSoloBoardInstruments()
        XCTAssertEqual(afterShrink, [.lead])

        let staleBatch = OfflineGlobalBatch(
            manifests: [
                "offline-boards": .init(status: .ready, position: "e1.2", publicationId: 2, dirEpoch: 1, shards: [leadRef, bassRef]),
            ],
            shards: [
                "offline-boards": [
                    "inst:0:b0": try OfflineShardCodec.decode(leadJSON, ref: leadRef, domain: "offline-boards", dirEpoch: 1),
                    "inst:1:b0": try OfflineShardCodec.decode(bassJSON, ref: bassRef, domain: "offline-boards", dirEpoch: 1),
                ],
            ],
            wantedSoloInstruments: [.lead, .bass],
            expectedSoloBoardPolicyEpoch: staleEpoch
        )
        do {
            _ = try await store.applyGlobal(staleBatch)
            XCTFail("Expected stale policy epoch to throw CancellationError")
        } catch is CancellationError {
            // Expected
        }
        let afterStale = await store.syncedSoloBoardInstruments()
        XCTAssertEqual(afterStale, [.lead])
    }

    func testExpandFromEmptySoloBoardsDoesNotRebuild() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fna-expand-empty-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineSQLiteStore(rootDirectory: root)
        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 8, rawBytes: acctJSON.count, rows: 1)
        let leadJSON = Data(#"{"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":1,"dirEpoch":1,"cols":{"songId":["s1"],"reportedTotalEntries":[1],"localEntries":[1],"showTotals":[1],"rawMaxScore":[null],"leewayRemovedAbove":[null],"leewayExact":[null],"rowStart":[0],"rowCount":[1],"row":{"account":[1],"rank":[1],"apiRank":[1],"score":[100000],"accuracy":[1000000],"fl":[223],"season":[1],"pct":[1000000]}}}"#.utf8)
        let leadRef = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "2", count: 64), wireBytes: 8, rawBytes: leadJSON.count, rows: 1)

        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [acctRef]),
                "offline-boards": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [leadRef]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)],
                "offline-boards": ["inst:0:b0": try OfflineShardCodec.decode(leadJSON, ref: leadRef, domain: "offline-boards", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))
        try await store.shrinkSoloBoards(keeping: [])
        let emptyInstruments = await store.syncedSoloBoardInstruments()
        XCTAssertTrue(emptyInstruments.isEmpty)
        let beforeExpandPointer = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-boards": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [leadRef]),
            ],
            shards: [
                "offline-boards": ["inst:0:b0": try OfflineShardCodec.decode(leadJSON, ref: leadRef, domain: "offline-boards", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))
        let afterExpandPointer = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(beforeExpandPointer, afterExpandPointer)
        let expandedInstruments = await store.syncedSoloBoardInstruments()
        XCTAssertEqual(expandedInstruments, [.lead])
    }

    func testCommittedNonBoardDomainGainingShardsTriggersBulkRebuildOnDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fna-nonboard-gain-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineSQLiteStore(rootDirectory: root)
        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 8, rawBytes: acctJSON.count, rows: 1)

        // Initially commit offline-rankings with 0 shards so domain_state has offline-rankings.
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [acctRef]),
                "offline-rankings": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: false, shards: []),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)],
            ]
        ))
        let beforeGainPointer = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Now offline-rankings gains a shard on reset: true (> 30% changed) and must trigger a bulk rebuild.
        let rankJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-rankings","shard":"rank:0","pub":2,"dirEpoch":1,"cols":{
            "scopeKind":[0],"code":["lead"],"metric":[0],"totalRanked":[100],"rowStart":[0],"rowCount":[1],
            "stat":{"subject":[1],"rank":[1],"score":[100000],"pct":[999000],"fc":[10],"played":[20],"payload":[null]}
        }}
        """.utf8)
        let rankRef = OfflineShardRef(shardKey: "rank:0", sha256: String(repeating: "2", count: 64), wireBytes: 8, rawBytes: rankJSON.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-rankings": .init(status: .ready, position: "e1.2", publicationId: 2, dirEpoch: 1, reset: true, shards: [rankRef]),
            ],
            shards: [
                "offline-rankings": ["rank:0": try OfflineShardCodec.decode(rankJSON, ref: rankRef, domain: "offline-rankings", dirEpoch: 1)],
            ]
        ))
        let afterGainPointer = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotEqual(beforeGainPointer, afterGainPointer)
    }

    func testPurgeAndApplySubjectsRollBackAtomicallyWhenCommitGuardCancels() async throws {
        let store = OfflineSQLiteStore()
        let subjectKey = "p:00000000000000000000000000000001"
        let docJSON = Data(#"{"fmt":"fstc/1","domain":"offline-subjects","shard":"p.rankings","pub":1,"dirEpoch":null,"doc":{"accountId":"00000000000000000000000000000001","rankings":[]}}"#.utf8)
        let ref = OfflineShardRef(shardKey: "p.rankings", sha256: String(repeating: "7", count: 64), wireBytes: 8, rawBytes: docJSON.count, rows: 1)
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "s1.1", publicationId: 1, shards: [ref])],
            shards: [subjectKey: ["p.rankings": try OfflineShardCodec.decode(docJSON, ref: ref, domain: "offline-subjects", dirEpoch: nil)]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))

        // Simulate selection changing right before SQLite COMMIT (pre-checks pass, commit call cancels).
        final class CancelAtCommit: @unchecked Sendable {
            var calls = 0
            func call(_ commit: () throws -> Void) throws {
                calls += 1
                if calls >= 4 { throw CancellationError() }
                try commit()
            }
        }
        let purgeCanceller = CancelAtCommit()
        do {
            _ = try await store.purgeUnselectedSubjects(keeping: [], commitGuard: { try purgeCanceller.call($0) })
            XCTFail("Expected CancellationError at commit time")
        } catch is CancellationError {
            // Expected rollback
        }
        XCTAssertEqual(try store.readStore.subjectStatus(subjectKey), .ready)

        let applyCanceller = CancelAtCommit()
        do {
            _ = try await store.applySubjects(.init(
                manifests: [:], shards: [:], wantedFamilies: [:], selected: [],
                commitGuard: { commit in
                    applyCanceller.calls += 1
                    if applyCanceller.calls >= 3 { throw CancellationError() }
                    try commit()
                }
            ))
            XCTFail("Expected CancellationError at applySubjects commit time")
        } catch is CancellationError {
            // Expected rollback
        }
        XCTAssertEqual(try store.readStore.subjectStatus(subjectKey), .ready)
    }

    func testClearDomainPreservesSharedGlobalDomainsWhenKeepSharedGlobalIsTrue() async throws {
        let store = OfflineSQLiteStore()
        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 8, rawBytes: acctJSON.count, rows: 1)
        let metaJSON = Data(#"{"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":1,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}"#.utf8)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "2", count: 64), wireBytes: 8, rawBytes: metaJSON.count, rows: 1)
        let leadJSON = Data(#"{"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":1,"dirEpoch":1,"cols":{"songId":["s1"],"reportedTotalEntries":[1],"localEntries":[1],"showTotals":[1],"rawMaxScore":[null],"leewayRemovedAbove":[null],"leewayExact":[null],"rowStart":[0],"rowCount":[1],"row":{"account":[1],"rank":[1],"apiRank":[1],"score":[100000],"accuracy":[1000000],"fl":[223],"season":[1],"pct":[1000000]}}}"#.utf8)
        let leadRef = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "3", count: 64), wireBytes: 8, rawBytes: leadJSON.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-meta": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [metaRef]),
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [acctRef]),
                "offline-boards": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [leadRef]),
            ],
            shards: [
                "offline-meta": ["meta": try OfflineShardCodec.decode(metaJSON, ref: metaRef, domain: "offline-meta", dirEpoch: 1)],
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)],
                "offline-boards": ["inst:0:b0": try OfflineShardCodec.decode(leadJSON, ref: leadRef, domain: "offline-boards", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))

        // Clearing topSongLeaderboards while sibling topGlobalLeaderboards is enabled (even without offline-rankings in domain_state) must retain shared domains.
        try await store.clearDomain(.topSongLeaderboards, keepSharedGlobal: true)
        XCTAssertEqual(try store.readStore.meta("topN"), "200")
        XCTAssertEqual(try store.readStore.searchAccounts(query: "alice", limit: 5), ["00000000000000000000000000000001"])
        let hasBoardsAfterFirstClear = await store.hasStoredState(for: .topSongLeaderboards)
        let hasRankingsAfterFirstClear = await store.hasStoredState(for: .topGlobalLeaderboards)
        let hasSharedAfterFirstClear = await store.hasStoredSharedGlobalState()
        XCTAssertFalse(hasBoardsAfterFirstClear)
        XCTAssertFalse(hasRankingsAfterFirstClear)
        XCTAssertTrue(hasSharedAfterFirstClear)

        // Clearing with keepSharedGlobal == false when no leaderboard positions remain must clear shared domains.
        try await store.clearDomain(.topGlobalLeaderboards, keepSharedGlobal: false)
        XCTAssertNil(try store.readStore.meta("topN"))
        XCTAssertEqual(try store.readStore.searchAccounts(query: "alice", limit: 5), [])
        let hasSharedAfterSecondClear = await store.hasStoredSharedGlobalState()
        XCTAssertFalse(hasSharedAfterSecondClear)
    }

    func testStorageMetricsReportsRetainedBytesWhenSQLiteIsCorrupt() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-corrupt-metrics-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        let genDir = root.appendingPathComponent("gen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: genDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try "\(genDir.lastPathComponent)\n".write(to: root.appendingPathComponent("current"), atomically: true, encoding: .utf8)
        let garbage = Data(repeating: 0xAB, count: 4096)
        try garbage.write(to: genDir.appendingPathComponent("festival.sqlite"))

        let store = OfflineSQLiteStore(rootDirectory: root)
        let corruptMetrics = await store.storageMetrics()
        for domain: SyncDomainID in [.topSongLeaderboards, .topGlobalLeaderboards, .selectedProfileScores, .selectedProfileRivals] {
            XCTAssertGreaterThan(corruptMetrics[domain]?.bytes ?? 0, 0)
        }
        let totalReported = corruptMetrics.values.reduce(0) { $0 + $1.bytes }
        XCTAssertGreaterThanOrEqual(totalReported, Int64(garbage.count))

        // Per-domain clear must recover the corrupt store and clear retained metrics.
        let recovered = try await store.clearDomain(.topSongLeaderboards)
        XCTAssertTrue(recovered)
        let afterClear = await store.storageMetrics()
        XCTAssertTrue(afterClear.isEmpty)
    }

    func testInMemoryRebuildRollsBackForeignKeyViolationWithoutClearingStore() async throws {
        let store = OfflineSQLiteStore()
        actor Counter {
            var calls = 0
            func increment() { calls += 1 }
        }
        let recoveryCounter = Counter()
        store.setCorruptRecoveryHandler { await recoveryCounter.increment() }

        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":10,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 10, rawBytes: acctJSON.count, rows: 1)
        let acctShard = try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)
        let metaJSON = Data(#"{"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":10,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}"#.utf8)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "2", count: 64), wireBytes: 10, rawBytes: metaJSON.count, rows: 1)
        let metaShard = try OfflineShardCodec.decode(metaJSON, ref: metaRef, domain: "offline-meta", dirEpoch: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-meta": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [metaRef]),
                "offline-dir": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [acctRef]),
            ],
            shards: ["offline-meta": ["meta": metaShard], "offline-dir": ["acct:0": acctShard]],
            wantedSoloInstruments: [.lead]
        ))

        let subjectKey = "p:00000000000000000000000000000001"
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "s1.10", publicationId: 10, dirEpoch: nil, shards: [])],
            shards: [subjectKey: [:]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))

        // Invalid rebuild batch: solo_row references account ordinal 999 which does not exist in offline-dir.
        let badBoardJSON = Data(#"{"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":11,"dirEpoch":1,"cols":{"songId":["s1"],"reportedTotalEntries":[1],"localEntries":[1],"showTotals":[1],"rawMaxScore":[null],"leewayRemovedAbove":[null],"leewayExact":[null],"rowStart":[0],"rowCount":[1],"row":{"account":[999],"rank":[1],"apiRank":[1],"score":[100000],"accuracy":[1000000],"fl":[223],"season":[1],"pct":[1000000]}}}"#.utf8)
        let badRef = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "3", count: 64), wireBytes: 10, rawBytes: badBoardJSON.count, rows: 1)
        let badShard = try OfflineShardCodec.decode(badBoardJSON, ref: badRef, domain: "offline-boards", dirEpoch: 1)

        do {
            _ = try await store.applyGlobal(.init(
                manifests: [
                    "offline-meta": .init(status: .ready, position: "e1.11", publicationId: 11, dirEpoch: 1, shards: [metaRef]),
                    "offline-dir": .init(status: .ready, position: "e1.11", publicationId: 11, dirEpoch: 1, shards: [acctRef]),
                    "offline-boards": .init(status: .ready, position: "e1.11", publicationId: 11, dirEpoch: 1, shards: [badRef]),
                ],
                shards: ["offline-boards": ["inst:0:b0": badShard]],
                wantedSoloInstruments: [.lead],
                forceRebuild: true
            ))
            XCTFail("Expected integrity error on foreign-key violation")
        } catch OfflineSQLiteStoreError.integrity {
            // Expected: invalid batch rolled back without clearing the store.
        }

        let recoveryCalls = await recoveryCounter.calls
        XCTAssertEqual(recoveryCalls, 0)
        XCTAssertEqual(try store.readStore.meta("topN"), "200")
        XCTAssertEqual(try store.readStore.searchAccounts(query: "alice", limit: 5), ["00000000000000000000000000000001"])
        XCTAssertEqual(try store.readStore.subjectStatus(subjectKey), .ready)
    }

    func testGlobalCursorRecoversAndThrowsCorruptInsteadOfReturningEmptyCursor() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-corrupt-cursor-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        let genDir = root.appendingPathComponent("gen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: genDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try "\(genDir.lastPathComponent)\n".write(to: root.appendingPathComponent("current"), atomically: true, encoding: .utf8)
        try Data(repeating: 0xCD, count: 4096).write(to: genDir.appendingPathComponent("festival.sqlite"))

        actor Counter {
            var calls = 0
            func increment() { calls += 1 }
        }
        let recoveryCounter = Counter()
        let store = OfflineSQLiteStore(rootDirectory: root)
        store.setCorruptRecoveryHandler { await recoveryCounter.increment() }

        do {
            _ = try await store.globalCursor(wantedSoloInstruments: [.lead])
            XCTFail("Expected corrupt error instead of empty cursor")
        } catch OfflineSQLiteStoreError.corrupt {
            // Expected.
        }

        let recoveryCalls = await recoveryCounter.calls
        XCTAssertEqual(recoveryCalls, 1)
        let recoveredCursor = try await store.globalCursor(wantedSoloInstruments: [.lead])
        XCTAssertEqual(recoveredCursor, OfflineSyncCursor.encode([:]))
    }

    func testMissingActiveGenerationEvictsPooledReadersAndFailsCursorRead() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-missing-gen-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let store = OfflineSQLiteStore(rootDirectory: root)
        let metaJSON = Data(#"{"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":10,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}"#.utf8)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "2", count: 64), wireBytes: 10, rawBytes: metaJSON.count, rows: 1)
        let metaShard = try OfflineShardCodec.decode(metaJSON, ref: metaRef, domain: "offline-meta", dirEpoch: 1)
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-meta": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [metaRef])],
            shards: ["offline-meta": ["meta": metaShard]],
            wantedSoloInstruments: [.lead]
        ))

        // Warm pooled reader via cursor read.
        let warmCursor = try await store.globalCursor(wantedSoloInstruments: [.lead])
        XCTAssertEqual(try OfflineSyncCursor.decode(warmCursor)["offline-meta"], "e1.10")

        // Point `current` at a missing generation; cursor read AND commits must fail instead of reusing stale readers or recreating an empty DB.
        let missingGen = "gen-\(UUID().uuidString)"
        let missingDB = root.appendingPathComponent(missingGen).appendingPathComponent("festival.sqlite")
        try "\(missingGen)\n".write(to: root.appendingPathComponent("current"), atomically: true, encoding: .utf8)
        do {
            _ = try await store.globalCursor(wantedSoloInstruments: [.lead])
            XCTFail("Expected database error when active generation file is missing")
        } catch OfflineSQLiteStoreError.database {
            // Expected.
        }
        do {
            _ = try await store.applyGlobal(.init(
                manifests: ["offline-meta": .init(status: .ready, position: "e1.11", publicationId: 11, dirEpoch: 1, shards: [metaRef])],
                shards: ["offline-meta": ["meta": metaShard]],
                wantedSoloInstruments: [.lead]
            ))
            XCTFail("Expected database error instead of silently recreating missing active DB during commit")
        } catch OfflineSQLiteStoreError.database {
            // Expected.
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: missingDB.path), "Commit must not silently recreate a missing active database")
    }

    func testStagedShardLoaderStreamsGlobalBatchWithoutPreloadingShards() async throws {
        let store = OfflineSQLiteStore()
        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":10,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 10, rawBytes: acctJSON.count, rows: 1)
        let metaJSON = Data(#"{"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":10,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}"#.utf8)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "2", count: 64), wireBytes: 10, rawBytes: metaJSON.count, rows: 1)

        final class LoadRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var _keys: [String] = []
            func record(_ key: String) {
                lock.lock()
                _keys.append(key)
                lock.unlock()
            }
            var keys: [String] {
                lock.lock()
                defer { lock.unlock() }
                return _keys
            }
        }
        let recorder = LoadRecorder()
        let result = try await store.applyGlobal(.init(
            manifests: [
                "offline-meta": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [metaRef]),
                "offline-dir": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [acctRef]),
            ],
            stagedShardKeys: [
                "offline-meta": ["meta"],
                "offline-dir": ["acct:0"],
            ],
            shardLoader: { domain, ref in
                recorder.record("\(domain)/\(ref.shardKey)")
                switch domain {
                case "offline-meta":
                    return try OfflineShardCodec.decode(metaJSON, ref: ref, domain: domain, dirEpoch: 1)
                case "offline-dir":
                    return try OfflineShardCodec.decode(acctJSON, ref: ref, domain: domain, dirEpoch: 1)
                default:
                    return nil
                }
            },
            wantedSoloInstruments: [.lead]
        ))

        XCTAssertEqual(result.domains, ["offline-meta", "offline-dir"])
        XCTAssertEqual(Set(recorder.keys), ["offline-meta/meta", "offline-dir/acct:0"])
        XCTAssertEqual(try store.readStore.meta("topN"), "200")
        XCTAssertEqual(try store.readStore.searchAccounts(query: "alice", limit: 5), ["00000000000000000000000000000001"])
    }

    func testMalformedOrUnreadableCurrentPointerPreservesDataWithoutQuarantineOrNewGeneration() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-bad-current-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            let currentURL = root.appendingPathComponent("current")
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: currentURL.path)
            try? FileManager.default.removeItem(at: tmp)
        }

        actor Counter {
            var calls = 0
            func inc() { calls += 1 }
        }
        let recovery = Counter()
        let store = OfflineSQLiteStore(rootDirectory: root)
        store.setCorruptRecoveryHandler { await recovery.inc() }
        let metaJSON = Data(#"{"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":10,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}"#.utf8)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "2", count: 64), wireBytes: 10, rawBytes: metaJSON.count, rows: 1)
        let metaShard = try OfflineShardCodec.decode(metaJSON, ref: metaRef, domain: "offline-meta", dirEpoch: 1)
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-meta": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [metaRef])],
            shards: ["offline-meta": ["meta": metaShard]],
            wantedSoloInstruments: [.lead]
        ))

        let currentURL = root.appendingPathComponent("current")
        let originalPointer = try String(contentsOf: currentURL, encoding: .utf8)
        let originalGens = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("gen-") }.sorted()
        XCTAssertEqual(originalGens.count, 1)

        // Malformed pointer must fail as unavailable (.database), never quarantine, conservatively report all instruments, and never create a new generation on restart.
        try "not-a-gen\n".write(to: currentURL, atomically: true, encoding: .utf8)
        let conservativeInstruments = await store.syncedSoloBoardInstruments()
        XCTAssertEqual(conservativeInstruments, Set(Instrument.allCases))
        do {
            _ = try await store.globalCursor(wantedSoloInstruments: [.lead])
            XCTFail("Expected database error on malformed current pointer")
        } catch OfflineSQLiteStoreError.database {
            // Expected.
        }
        let callsAfterMalformed = await recovery.calls
        XCTAssertEqual(callsAfterMalformed, 0)

        let restarted = OfflineSQLiteStore(rootDirectory: root)
        do {
            _ = try await restarted.globalCursor(wantedSoloInstruments: [.lead])
            XCTFail("Expected database error on restarted store with malformed current pointer")
        } catch OfflineSQLiteStoreError.database {
            // Expected.
        }
        let gensAfterRestart = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("gen-") }.sorted()
        XCTAssertEqual(gensAfterRestart, originalGens, "Restart with malformed current must not create a new generation")

        // Restoring the healthy pointer must recover access to the preserved generation.
        try originalPointer.write(to: currentURL, atomically: true, encoding: .utf8)
        let restoredCursor = try await restarted.globalCursor(wantedSoloInstruments: [.lead])
        XCTAssertEqual(try OfflineSyncCursor.decode(restoredCursor)["offline-meta"], "e1.10")

        // If `current` disappears and cannot be restored (read-only root), commit must fail instead of committing an unreachable generation.
        try FileManager.default.removeItem(at: currentURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }
        do {
            _ = try await store.applyGlobal(.init(
                manifests: ["offline-meta": .init(status: .ready, position: "e1.11", publicationId: 11, dirEpoch: 1, shards: [metaRef])],
                shards: ["offline-meta": ["meta": metaShard]],
                wantedSoloInstruments: [.lead]
            ))
            XCTFail("Expected commit failure when missing current pointer cannot be restored")
        } catch OfflineSQLiteStoreError.database {
            // Expected.
        }
    }

    func testExistingDatabaseWithUserVersionZeroRecoversViaRebuild() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-userver-zero-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let metaJSON = Data(#"{"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":10,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}"#.utf8)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "2", count: 64), wireBytes: 10, rawBytes: metaJSON.count, rows: 1)
        let metaShard = try OfflineShardCodec.decode(metaJSON, ref: metaRef, domain: "offline-meta", dirEpoch: 1)

        // 1. Existing v1 database whose user_version was reset to 0 must open without DDL failure and rebuild cleanly.
        let initialStore = OfflineSQLiteStore(rootDirectory: root)
        let c1 = try await initialStore.applyGlobal(.init(
            manifests: ["offline-meta": .init(status: .ready, position: "e1.10", publicationId: 10, dirEpoch: 1, shards: [metaRef])],
            shards: ["offline-meta": ["meta": metaShard]],
            wantedSoloInstruments: [.lead]
        ))
        let db1 = root.appendingPathComponent("gen-\(c1.generation.uuidString)").appendingPathComponent("festival.sqlite")
        let conn1 = try OfflineSQLiteConnection(path: db1.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX)
        try conn1.exec("PRAGMA user_version = 0;")

        let reopened = OfflineSQLiteStore(rootDirectory: root)
        let cursorBefore = try await reopened.globalCursor(wantedSoloInstruments: [.lead])
        XCTAssertEqual(cursorBefore, OfflineSyncCursor.encode([:]))
        let c2 = try await reopened.applyGlobal(.init(
            manifests: ["offline-meta": .init(status: .ready, position: "e1.11", publicationId: 11, dirEpoch: 1, shards: [metaRef])],
            shards: ["offline-meta": ["meta": metaShard]],
            wantedSoloInstruments: [.lead]
        ))
        XCTAssertNotEqual(c1.generation, c2.generation)
        XCTAssertEqual(try reopened.readStore.meta("topN"), "200")
        let db2 = root.appendingPathComponent("gen-\(c2.generation.uuidString)").appendingPathComponent("festival.sqlite")
        let conn2 = try OfflineSQLiteConnection(path: db2.path, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX)
        XCTAssertEqual(try conn2.scalar("PRAGMA user_version"), 1)

        // 2. Existing database with incompatible/legacy tables and user_version = 0 must also recover via rebuild.
        let legacyRoot = tmp.appendingPathComponent("SyncLegacy/Offline/v1")
        let legacyGen = UUID()
        let legacyDir = legacyRoot.appendingPathComponent("gen-\(legacyGen.uuidString)")
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        let legacyDB = legacyDir.appendingPathComponent("festival.sqlite")
        let legacyConn = try OfflineSQLiteConnection(path: legacyDB.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX)
        try legacyConn.exec("CREATE TABLE legacy_only(id INTEGER PRIMARY KEY); PRAGMA user_version = 0;")
        try "gen-\(legacyGen.uuidString)\n".write(to: legacyRoot.appendingPathComponent("current"), atomically: true, encoding: .utf8)

        let legacyStore = OfflineSQLiteStore(rootDirectory: legacyRoot)
        let c3 = try await legacyStore.applyGlobal(.init(
            manifests: ["offline-meta": .init(status: .ready, position: "e1.12", publicationId: 12, dirEpoch: 1, shards: [metaRef])],
            shards: ["offline-meta": ["meta": metaShard]],
            wantedSoloInstruments: [.lead]
        ))
        XCTAssertNotEqual(legacyGen, c3.generation)
        XCTAssertEqual(try legacyStore.readStore.meta("topN"), "200")
    }

    func testSubjectSyncRecoversLegacyUserVersionZeroWithoutGlobalSync() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-userver-zero-subject-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        let legacyGen = UUID()
        let legacyDir = root.appendingPathComponent("gen-\(legacyGen.uuidString)")
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let legacyDB = legacyDir.appendingPathComponent("festival.sqlite")
        let legacyConn = try OfflineSQLiteConnection(path: legacyDB.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX)
        try legacyConn.exec("CREATE TABLE legacy_only(id INTEGER PRIMARY KEY); PRAGMA user_version = 0;")
        try "gen-\(legacyGen.uuidString)\n".write(to: root.appendingPathComponent("current"), atomically: true, encoding: .utf8)

        let store = OfflineSQLiteStore(rootDirectory: root)
        let subjectKey = "p:00000000000000000000000000000001"
        // Initial subject purge must recover the legacy schema even when global sync never runs.
        let purged = try await store.purgeUnselectedSubjects(keeping: [subjectKey])
        XCTAssertFalse(purged)
        let commit = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "s1.10", publicationId: 10, dirEpoch: nil, shards: [])],
            shards: [subjectKey: [:]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))
        XCTAssertNotEqual(legacyGen, commit.generation)
        XCTAssertEqual(try store.readStore.subjectStatus(subjectKey), .ready)
        let dbURL = root.appendingPathComponent("gen-\(commit.generation.uuidString)").appendingPathComponent("festival.sqlite")
        let reopened = try OfflineSQLiteConnection(path: dbURL.path, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX)
        XCTAssertEqual(try reopened.scalar("PRAGMA user_version"), 1)
    }

    func testConcurrentDrainsAllResumeWithoutHanging() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-concurrent-drain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let dbURL = tmp.appendingPathComponent("festival.sqlite")
        let writer = try OfflineSQLiteConnection(path: dbURL.path, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX)
        try writer.exec("PRAGMA journal_mode = WAL; CREATE TABLE t(x INTEGER); INSERT INTO t VALUES (1);")
        let gate = OfflineSQLiteGate(memory: nil, writer: writer, dbURL: dbURL, rootDirectory: nil)

        let (enteredStream, enteredContinuation) = AsyncStream<Void>.makeStream()
        let releaseReader = DispatchSemaphore(value: 0)
        let entryTimeout = Task.detached {
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled {
                enteredContinuation.finish()
                releaseReader.signal()
            }
        }
        defer {
            entryTimeout.cancel()
            releaseReader.signal()
        }
        Task.detached {
            defer { enteredContinuation.finish() }
            _ = try? gate.withReader { db -> Int64 in
                enteredContinuation.yield(())
                enteredContinuation.finish()
                _ = releaseReader.wait(timeout: .now() + 15)
                return try db.scalar("SELECT COUNT(*) FROM t")
            }
        }
        var entered = false
        for await _ in enteredStream { entered = true; break }
        XCTAssertTrue(entered, "Reader did not enter the SQLite gate")
        guard entered else { return }
        entryTimeout.cancel()

        let (drainedStream, drainedContinuation) = AsyncStream<Void>.makeStream()
        let drainTimeout = Task.detached {
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { drainedContinuation.finish() }
        }
        defer {
            drainTimeout.cancel()
            drainedContinuation.finish()
        }
        Task.detached { await gate.drain(releaseHandles: false); _ = drainedContinuation.yield(()) }
        Task.detached { await gate.drain(releaseHandles: true); _ = drainedContinuation.yield(()) }
        try await Task.sleep(for: .milliseconds(50))
        releaseReader.signal()

        var drained = 0
        for await _ in drainedStream {
            drained += 1
            if drained == 2 { break }
        }
        XCTAssertEqual(drained, 2, "Concurrent drains did not both complete")
    }

    func testDirectoryShardRemovalAndReplacementDeletesRemovedAccountsAndBands() async throws {
        let store = OfflineSQLiteStore()
        let acct0JSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1,2],"id":["00000000000000000000000000000001","00000000000000000000000000000002"],"name":["Alpha","Beta"],"fold":["alpha","beta"]}}"#.utf8)
        let acct0Ref = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 10, rawBytes: acct0JSON.count, rows: 2)
        let acct1JSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:1","pub":1,"dirEpoch":1,"cols":{"ord":[3],"id":["00000000000000000000000000000003"],"name":["Gamma"],"fold":["gamma"]}}"#.utf8)
        let acct1Ref = OfflineShardRef(shardKey: "acct:1", sha256: String(repeating: "2", count: 64), wireBytes: 10, rawBytes: acct1JSON.count, rows: 1)
        let band0JSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"band:0","pub":1,"dirEpoch":1,"cols":{"ord":[10],"id":["f6cbe362-6e9f-507c-b2c3-81b571fd222e"],"type":[0],"teamKey":["a:b"],"name":["GammaCrew"],"fold":["gammacrew"],"memberStart":[0],"memberCount":[1],"member":{"slot":[0],"account":[3]}}}"#.utf8)
        let band0Ref = OfflineShardRef(shardKey: "band:0", sha256: String(repeating: "3", count: 64), wireBytes: 10, rawBytes: band0JSON.count, rows: 1)

        _ = try await store.applyGlobal(.init(
            manifests: ["offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [acct0Ref, acct1Ref, band0Ref])],
            shards: ["offline-dir": [
                "acct:0": try OfflineShardCodec.decode(acct0JSON, ref: acct0Ref, domain: "offline-dir", dirEpoch: 1),
                "acct:1": try OfflineShardCodec.decode(acct1JSON, ref: acct1Ref, domain: "offline-dir", dirEpoch: 1),
                "band:0": try OfflineShardCodec.decode(band0JSON, ref: band0Ref, domain: "offline-dir", dirEpoch: 1),
            ]]
        ))
        XCTAssertEqual(try store.readStore.searchAccounts(query: "gamma", limit: 5), ["00000000000000000000000000000003"])
        XCTAssertEqual(try store.readStore.searchBands(query: "gammacrew", limit: 5), ["f6cbe362-6e9f-507c-b2c3-81b571fd222e"])

        // Remove acct:1 and band:0 (passed with acct:1 before band:0 to verify band-before-account ordering)
        // and replace acct:0 without Beta.
        let acct0UpdatedJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":2,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alpha"],"fold":["alpha"]}}"#.utf8)
        let acct0UpdatedRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "4", count: 64), wireBytes: 10, rawBytes: acct0UpdatedJSON.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-dir": .init(status: .ready, position: "e1.2", publicationId: 2, dirEpoch: 1, shards: [acct0UpdatedRef], removed: ["acct:1", "band:0"])],
            shards: ["offline-dir": [
                "acct:0": try OfflineShardCodec.decode(acct0UpdatedJSON, ref: acct0UpdatedRef, domain: "offline-dir", dirEpoch: 1),
            ]]
        ))
        XCTAssertEqual(try store.readStore.searchAccounts(query: "alpha", limit: 5), ["00000000000000000000000000000001"])
        XCTAssertEqual(try store.readStore.searchAccounts(query: "beta", limit: 5), [])
        XCTAssertEqual(try store.readStore.searchAccounts(query: "gamma", limit: 5), [])
        XCTAssertEqual(try store.readStore.searchBands(query: "gammacrew", limit: 5), [])
    }

    func testRemovingDirectoryAccountWithLaggingProfilesPrunesStaleProfilesInsteadOfBlockingSync() async throws {
        let acctJSON1 = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1,2],"id":["00000000000000000000000000000001","00000000000000000000000000000002"],"name":["Alpha","Beta"],"fold":["alpha","beta"]}}"#.utf8)
        let acctRef1 = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 10, rawBytes: acctJSON1.count, rows: 2)
        let profJSON1 = Data(#"{"fmt":"fstc/1","domain":"offline-profiles","shard":"prof:0","pub":1,"dirEpoch":1,"cols":{"scopeKind":[0],"code":["lead"],"metric":[0],"totalRanked":[2],"rowStart":[0],"rowCount":[2],"stat":{"subject":[1,2],"rank":[1,2],"score":[100000,90000],"pct":[1000000,900000],"fc":[10,9],"played":[20,18],"payload":[null,null]}}}"#.utf8)
        let profRef1 = OfflineShardRef(shardKey: "prof:0", sha256: String(repeating: "2", count: 64), wireBytes: 10, rawBytes: profJSON1.count, rows: 2)
        let acctJSON2 = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":2,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alpha"],"fold":["alpha"]}}"#.utf8)
        let acctRef2 = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "3", count: 64), wireBytes: 10, rawBytes: acctJSON2.count, rows: 1)

        // 1. Disk rebuild path with omitted lagging offline-profiles referencing removed account ord 2.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-r33-lagging-prof-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let diskStore = OfflineSQLiteStore(rootDirectory: root)
        _ = try await diskStore.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [acctRef1]),
                "offline-profiles": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [profRef1]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON1, ref: acctRef1, domain: "offline-dir", dirEpoch: 1)],
                "offline-profiles": ["prof:0": try OfflineShardCodec.decode(profJSON1, ref: profRef1, domain: "offline-profiles", dirEpoch: 1)],
            ]
        ))
        _ = try await diskStore.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.2", publicationId: 2, dirEpoch: 1, shards: [acctRef2]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON2, ref: acctRef2, domain: "offline-dir", dirEpoch: 1)],
            ],
            forceRebuild: true
        ))
        XCTAssertNil(try diskStore.readStore.playerSummary(accountId: "00000000000000000000000000000002"))
        XCTAssertNil(try diskStore.readStore.domainCoverage().domains["offline-profiles"])
        let diskCursor = try await diskStore.globalCursor(wantedSoloInstruments: [.lead])
        XCTAssertNil(try OfflineSyncCursor.decode(diskCursor)["offline-profiles"])

        // 2. In-place path with omitted lagging offline-profiles referencing removed account ord 2.
        let memStore = OfflineSQLiteStore()
        _ = try await memStore.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [acctRef1]),
                "offline-profiles": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [profRef1]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON1, ref: acctRef1, domain: "offline-dir", dirEpoch: 1)],
                "offline-profiles": ["prof:0": try OfflineShardCodec.decode(profJSON1, ref: profRef1, domain: "offline-profiles", dirEpoch: 1)],
            ]
        ))
        _ = try await memStore.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.2", publicationId: 2, dirEpoch: 1, shards: [acctRef2]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON2, ref: acctRef2, domain: "offline-dir", dirEpoch: 1)],
            ]
        ))
        XCTAssertNil(try memStore.readStore.playerSummary(accountId: "00000000000000000000000000000002"))
        XCTAssertNil(try memStore.readStore.domainCoverage().domains["offline-profiles"])
    }

    func testStorageMetricsInvalidatesAfterConcurrentClearAndClearDomain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fna-concurrent-metrics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineSQLiteStore(rootDirectory: root)
        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 8, rawBytes: acctJSON.count, rows: 1)
        let leadJSON = Data(#"{"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":1,"dirEpoch":1,"cols":{"songId":["s1"],"reportedTotalEntries":[1],"localEntries":[1],"showTotals":[1],"rawMaxScore":[null],"leewayRemovedAbove":[null],"leewayExact":[null],"rowStart":[0],"rowCount":[1],"row":{"account":[1],"rank":[1],"apiRank":[1],"score":[100000],"accuracy":[1000000],"fl":[223],"season":[1],"pct":[1000000]}}}"#.utf8)
        let leadRef = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "2", count: 64), wireBytes: 8, rawBytes: leadJSON.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [acctRef]),
                "offline-boards": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [leadRef]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)],
                "offline-boards": ["inst:0:b0": try OfflineShardCodec.decode(leadJSON, ref: leadRef, domain: "offline-boards", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))
        let before = await store.storageMetrics()
        XCTAssertGreaterThan(before[.topSongLeaderboards]?.bytes ?? 0, 0)

        async let clearing = store.clear()
        for _ in 0..<8 { _ = await store.storageMetrics() }
        let cleared = await clearing
        XCTAssertTrue(cleared)
        let after = await store.storageMetrics()
        XCTAssertTrue(after.isEmpty, "storageMetrics() must not retain pre-clear cache after concurrent clear: \(after)")
    }

    func testStorageMetricsAllocatesBookkeepingBytesProportionally() async throws {
        let store = OfflineSQLiteStore()
        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1,2],"id":["00000000000000000000000000000001","00000000000000000000000000000002"],"name":["Alice","Bob"],"fold":["alice","bob"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 8, rawBytes: acctJSON.count, rows: 2)
        // Large meta bookkeeping table (~48 KB) alongside tiny song board (1 row) and large global rankings payload.
        let metaKeys = (0..<120).map { "\"k\($0)\"" }.joined(separator: ",")
        let metaVals = (0..<120).map { _ in "\"\(String(repeating: "m", count: 400))\"" }.joined(separator: ",")
        let metaJSON = Data("{\"fmt\":\"fstc/1\",\"domain\":\"offline-meta\",\"shard\":\"meta\",\"pub\":1,\"dirEpoch\":1,\"cols\":{\"key\":[\(metaKeys)],\"value\":[\(metaVals)]}}".utf8)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "2", count: 64), wireBytes: 8, rawBytes: metaJSON.count, rows: 120)
        let leadJSON = Data(#"{"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":1,"dirEpoch":1,"cols":{"songId":["s1"],"reportedTotalEntries":[1],"localEntries":[1],"showTotals":[1],"rawMaxScore":[null],"leewayRemovedAbove":[null],"leewayExact":[null],"rowStart":[0],"rowCount":[1],"row":{"account":[1],"rank":[1],"apiRank":[1],"score":[100000],"accuracy":[1000000],"fl":[223],"season":[1],"pct":[1000000]}}}"#.utf8)
        let leadRef = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "3", count: 64), wireBytes: 8, rawBytes: leadJSON.count, rows: 1)
        let payload = String(repeating: "g", count: 1600)
        let scopeKinds = Array(repeating: "0", count: 40).joined(separator: ",")
        let codes = (0..<40).map { i in "\"sc-\(i)\"" }.joined(separator: ",")
        let metricsCol = Array(repeating: "0", count: 40).joined(separator: ",")
        let totals = Array(repeating: "1", count: 40).joined(separator: ",")
        let starts = (0..<40).map(String.init).joined(separator: ",")
        let counts = Array(repeating: "1", count: 40).joined(separator: ",")
        let subjects = Array(repeating: "2", count: 40).joined(separator: ",")
        let ranks = Array(repeating: "1", count: 40).joined(separator: ",")
        let scores = Array(repeating: "100000", count: 40).joined(separator: ",")
        let pcts = Array(repeating: "999000", count: 40).joined(separator: ",")
        let fcs = Array(repeating: "10", count: 40).joined(separator: ",")
        let played = Array(repeating: "20", count: 40).joined(separator: ",")
        let payloads = Array(repeating: "\"\(payload)\"", count: 40).joined(separator: ",")
        let rankJSON = Data("{\"fmt\":\"fstc/1\",\"domain\":\"offline-rankings\",\"shard\":\"rank:0\",\"pub\":1,\"dirEpoch\":1,\"cols\":{\"scopeKind\":[\(scopeKinds)],\"code\":[\(codes)],\"metric\":[\(metricsCol)],\"totalRanked\":[\(totals)],\"rowStart\":[\(starts)],\"rowCount\":[\(counts)],\"stat\":{\"subject\":[\(subjects)],\"rank\":[\(ranks)],\"score\":[\(scores)],\"pct\":[\(pcts)],\"fc\":[\(fcs)],\"played\":[\(played)],\"payload\":[\(payloads)]}}}".utf8)
        let rankRef = OfflineShardRef(shardKey: "rank:0", sha256: String(repeating: "4", count: 64), wireBytes: 8, rawBytes: rankJSON.count, rows: 40)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-meta": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [metaRef]),
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [acctRef]),
                "offline-boards": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [leadRef]),
                "offline-rankings": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [rankRef]),
            ],
            shards: [
                "offline-meta": ["meta": try OfflineShardCodec.decode(metaJSON, ref: metaRef, domain: "offline-meta", dirEpoch: 1)],
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)],
                "offline-boards": ["inst:0:b0": try OfflineShardCodec.decode(leadJSON, ref: leadRef, domain: "offline-boards", dirEpoch: 1)],
                "offline-rankings": ["rank:0": try OfflineShardCodec.decode(rankJSON, ref: rankRef, domain: "offline-rankings", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))
        let metrics = await store.storageMetrics()
        let songBytes = metrics[.topSongLeaderboards]?.bytes ?? 0
        let globalBytes = metrics[.topGlobalLeaderboards]?.bytes ?? 0
        XCTAssertGreaterThan(songBytes, 0)
        XCTAssertGreaterThan(globalBytes, songBytes * 3, "Proportional bookkeeping must not inflate tiny song boards via 50/50 split (song=\(songBytes), global=\(globalBytes))")
    }

    func testStorageMetricsInvalidatesWhenAnotherStoreUpdatesOrReplacesDatabase() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fna-shared-root-metrics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store1 = OfflineSQLiteStore(rootDirectory: root)
        let store2 = OfflineSQLiteStore(rootDirectory: root)

        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 8, rawBytes: acctJSON.count, rows: 1)
        let leadJSON = Data(#"{"fmt":"fstc/1","domain":"offline-boards","shard":"inst:0:b0","pub":1,"dirEpoch":1,"cols":{"songId":["s1"],"reportedTotalEntries":[1],"localEntries":[1],"showTotals":[1],"rawMaxScore":[null],"leewayRemovedAbove":[null],"leewayExact":[null],"rowStart":[0],"rowCount":[1],"row":{"account":[1],"rank":[1],"apiRank":[1],"score":[100000],"accuracy":[1000000],"fl":[223],"season":[1],"pct":[1000000]}}}"#.utf8)
        let leadRef = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "2", count: 64), wireBytes: 8, rawBytes: leadJSON.count, rows: 1)
        let rankJSON = Data(#"{"fmt":"fstc/1","domain":"offline-rankings","shard":"rank:0","pub":2,"dirEpoch":1,"cols":{"scopeKind":[0],"code":["lead"],"metric":[0],"totalRanked":[1],"rowStart":[0],"rowCount":[1],"stat":{"subject":[1],"rank":[1],"score":[100000],"pct":[999000],"fc":[10],"played":[20],"payload":[null]}}}"#.utf8)
        let rankRef = OfflineShardRef(shardKey: "rank:0", sha256: String(repeating: "3", count: 64), wireBytes: 8, rawBytes: rankJSON.count, rows: 1)

        // 1. store1 commits song boards and warms its storageMetrics cache.
        _ = try await store1.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [acctRef]),
                "offline-boards": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [leadRef]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)],
                "offline-boards": ["inst:0:b0": try OfflineShardCodec.decode(leadJSON, ref: leadRef, domain: "offline-boards", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))
        let warm = await store1.storageMetrics()
        XCTAssertGreaterThan(warm[.topSongLeaderboards]?.bytes ?? 0, 0)
        XCTAssertNil(warm[.topGlobalLeaderboards])

        // 2. store2 updates the same generation in place with global rankings; store1 must see the update immediately.
        _ = try await store2.applyGlobal(.init(
            manifests: [
                "offline-rankings": .init(status: .ready, position: "e1.2", publicationId: 2, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-rankings": ["rank:0": try OfflineShardCodec.decode(rankJSON, ref: rankRef, domain: "offline-rankings", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))
        let afterInPlace = await store1.storageMetrics()
        XCTAssertGreaterThan(afterInPlace[.topGlobalLeaderboards]?.bytes ?? 0, 0)

        // 3. store2 clears a single domain; store1 must drop it immediately.
        try await store2.clearDomain(.topSongLeaderboards)
        let afterClearDomain = await store1.storageMetrics()
        XCTAssertNil(afterClearDomain[.topSongLeaderboards])
        XCTAssertGreaterThan(afterClearDomain[.topGlobalLeaderboards]?.bytes ?? 0, 0)

        // 4. An external writer (bypassing OfflineSQLiteStore and its in-process mutation counter)
        // modifies the active SQLite database directly; DiskStorageStamp must invalidate store1's cache.
        let currentGen = try String(contentsOf: root.appendingPathComponent("current"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let dbPath = root.appendingPathComponent(currentGen).appendingPathComponent("festival.sqlite").path
        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(dbPath, &rawDB, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close_v2(rawDB) }
        XCTAssertEqual(
            sqlite3_exec(
                rawDB,
                """
                BEGIN IMMEDIATE;
                DELETE FROM player_stat WHERE domain = 0;
                DELETE FROM band_stat WHERE domain = 0;
                DELETE FROM scope;
                DELETE FROM shard WHERE domain = 'offline-rankings';
                DELETE FROM domain_state WHERE domain = 'offline-rankings';
                COMMIT;
                """,
                nil,
                nil,
                nil
            ),
            SQLITE_OK
        )
        let afterExternalWrite = await store1.storageMetrics()
        XCTAssertNil(afterExternalWrite[.topGlobalLeaderboards], "DiskStorageStamp must invalidate cached metrics on external SQLite mutations")

        // 5. store2 replaces the generation via clear(); store1 must observe an empty store.
        let cleared = await store2.clear()
        XCTAssertTrue(cleared)
        let afterReplace = await store1.storageMetrics()
        XCTAssertTrue(afterReplace.isEmpty, "store1 must invalidate cached storageMetrics after store2 clears/replaces the database: \(afterReplace)")
    }

    func testStorageMetricsAttributesOfflineProfilesProportionallyAndNeverBillsInactiveGlobalDomain() async throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("fna-profiles-metrics-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let store = OfflineSQLiteStore(rootDirectory: root)

        let songCount = 40
        let allOrds = Array(1...(songCount + 1))
        let idsJSON = allOrds.map { String(format: "\"%032x\"", $0) }.joined(separator: ",")
        let namesJSON = allOrds.map { "\"Player\($0)\"" }.joined(separator: ",")
        let foldsJSON = allOrds.map { "\"player\($0)\"" }.joined(separator: ",")
        let acctJSON = Data("{\"fmt\":\"fstc/1\",\"domain\":\"offline-dir\",\"shard\":\"acct:0\",\"pub\":1,\"dirEpoch\":1,\"cols\":{\"ord\":[\(allOrds.map(String.init).joined(separator: ","))],\"id\":[\(idsJSON)],\"name\":[\(namesJSON)],\"fold\":[\(foldsJSON)]}}".utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 8, rawBytes: acctJSON.count, rows: allOrds.count)

        let songOrds = Array(1...songCount)
        let boardRows = songOrds.map(String.init).joined(separator: ",")
        let ranks = (1...songCount).map(String.init).joined(separator: ",")
        let scores = (1...songCount).map { String(100_000 - $0) }.joined(separator: ",")
        let accs = Array(repeating: "1000000", count: songCount).joined(separator: ",")
        let fls = Array(repeating: "223", count: songCount).joined(separator: ",")
        let seasons = Array(repeating: "1", count: songCount).joined(separator: ",")
        let leadJSON = Data("{\"fmt\":\"fstc/1\",\"domain\":\"offline-boards\",\"shard\":\"inst:0:b0\",\"pub\":1,\"dirEpoch\":1,\"cols\":{\"songId\":[\"s1\"],\"reportedTotalEntries\":[\(songCount)],\"localEntries\":[\(songCount)],\"showTotals\":[1],\"rawMaxScore\":[null],\"leewayRemovedAbove\":[null],\"leewayExact\":[null],\"rowStart\":[0],\"rowCount\":[\(songCount)],\"row\":{\"account\":[\(boardRows)],\"rank\":[\(ranks)],\"apiRank\":[\(ranks)],\"score\":[\(scores)],\"accuracy\":[\(accs)],\"fl\":[\(fls)],\"season\":[\(seasons)],\"pct\":[\(accs)]}}}".utf8)
        let leadRef = OfflineShardRef(shardKey: "inst:0:b0", sha256: String(repeating: "2", count: 64), wireBytes: 8, rawBytes: leadJSON.count, rows: songCount)

        // Build many `offline-profiles` rows with `payload = null` (domain = 1) across 4 instruments for the song-only accounts.
        let profInstruments = ["Solo_Guitar", "Solo_Bass", "Solo_Drums", "Solo_Vocals"]
        let profSubjects = Array(repeating: songOrds, count: profInstruments.count).flatMap { $0 }
        let profTotal = profSubjects.count
        let profRowStarts = profInstruments.indices.map { String($0 * songCount) }.joined(separator: ",")
        let profRowCounts = Array(repeating: String(songCount), count: profInstruments.count).joined(separator: ",")
        let profCodes = profInstruments.map { "\"\($0)\"" }.joined(separator: ",")
        let profKinds = Array(repeating: "0", count: profInstruments.count).joined(separator: ",")
        let profMetrics = Array(repeating: "0", count: profInstruments.count).joined(separator: ",")
        let profTotals = Array(repeating: String(songCount), count: profInstruments.count).joined(separator: ",")
        let profRanks = Array(repeating: ranks, count: profInstruments.count).joined(separator: ",")
        let profScores = Array(repeating: scores, count: profInstruments.count).joined(separator: ",")
        let profNulls = Array(repeating: "null", count: profTotal).joined(separator: ",")
        let profFcs = Array(repeating: "5", count: profTotal).joined(separator: ",")
        let profPlayed = Array(repeating: "10", count: profTotal).joined(separator: ",")
        let profJSON = Data("{\"fmt\":\"fstc/1\",\"domain\":\"offline-profiles\",\"shard\":\"prof:0\",\"pub\":1,\"dirEpoch\":1,\"cols\":{\"scopeKind\":[\(profKinds)],\"code\":[\(profCodes)],\"metric\":[\(profMetrics)],\"totalRanked\":[\(profTotals)],\"rowStart\":[\(profRowStarts)],\"rowCount\":[\(profRowCounts)],\"stat\":{\"subject\":[\(profSubjects.map(String.init).joined(separator: ","))],\"rank\":[\(profRanks)],\"score\":[\(profScores)],\"pct\":[\(profNulls)],\"fc\":[\(profFcs)],\"played\":[\(profPlayed)],\"payload\":[\(profNulls)]}}}".utf8)
        let profRef = OfflineShardRef(shardKey: "prof:0", sha256: String(repeating: "3", count: 64), wireBytes: 8, rawBytes: profJSON.count, rows: profTotal)

        // 1. Only Top Song Leaderboards + offline-profiles synced: Top Global must not appear or receive bytes.
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [acctRef]),
                "offline-boards": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [leadRef]),
                "offline-profiles": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [profRef]),
            ],
            shards: [
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)],
                "offline-boards": ["inst:0:b0": try OfflineShardCodec.decode(leadJSON, ref: leadRef, domain: "offline-boards", dirEpoch: 1)],
                "offline-profiles": ["prof:0": try OfflineShardCodec.decode(profJSON, ref: profRef, domain: "offline-profiles", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))
        let songOnly = await store.storageMetrics()
        XCTAssertNil(songOnly[.topGlobalLeaderboards])
        XCTAssertGreaterThan(songOnly[.topSongLeaderboards]?.bytes ?? 0, 0)

        // 2. Add a tiny Top Global ranking (1 account); the 160 null-payload offline-profiles rows for song-only accounts
        // must remain mostly attributed to Top Song Leaderboards rather than billed 100% to Top Global.
        let rankJSON = Data(#"{"fmt":"fstc/1","domain":"offline-rankings","shard":"solo:inst:0","pub":1,"dirEpoch":1,"cols":{"scopeKind":[0],"code":["Solo_Guitar"],"metric":[0],"totalRanked":[1],"rowStart":[0],"rowCount":[1],"stat":{"subject":[41],"rank":[1],"score":[100000],"pct":[null],"fc":[10],"played":[20],"payload":["{\"dn\":\"GlobalOne\"}"]}}}"#.utf8)
        let rankRef = OfflineShardRef(shardKey: "solo:inst:0", sha256: String(repeating: "4", count: 64), wireBytes: 8, rawBytes: rankJSON.count, rows: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-rankings": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-rankings": ["solo:inst:0": try OfflineShardCodec.decode(rankJSON, ref: rankRef, domain: "offline-rankings", dirEpoch: 1)],
            ],
            wantedSoloInstruments: [.lead]
        ))
        let both = await store.storageMetrics()
        let songBytes = both[.topSongLeaderboards]?.bytes ?? 0
        let globalBytes = both[.topGlobalLeaderboards]?.bytes ?? 0
        XCTAssertGreaterThan(globalBytes, 0)
        XCTAssertGreaterThan(songBytes, globalBytes, "Null-payload offline-profiles rows for song-only accounts must not be billed 100% to Top Global (song=\(songBytes), global=\(globalBytes))")
    }
}
