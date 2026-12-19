import Darwin
import Foundation
import XCTest
@testable import FestivalCore
@testable import FestivalUI

@MainActor
final class OfflineSyncEngineTests: XCTestCase {
    private final class StubConnectivity: SyncConnectivitySource {
        var state: SyncConnectivityState = .online
    }

    private struct StubTransport: HTTPTransport {
        let handler: @Sendable (URLRequest) async throws -> HTTPResult
        func send(_ request: URLRequest) async throws -> HTTPResult {
            try await handler(request)
        }
    }

    private actor RequestCounter {
        private(set) var count = 0
        func increment() { count += 1 }
    }

    private static let testAppVersion = "2612.18.01"

    private func setDomain(_ setting: SyncDomainSettings, _ value: Bool) {
        UserDefaults.standard.set(value, forKey: setting.rawValue)
    }

    private func makeStubSession(
        connectivity: StubConnectivity = StubConnectivity(),
        offlineStore: OfflineSQLiteStore? = nil,
        debugSelectedPlayer: SelectedPlayerIdentity? = nil,
        handler: @escaping @Sendable (URLRequest) async throws -> HTTPResult
    ) throws -> FestivalSession {
        let api = try FestivalAPI(
            baseURL: URL(string: "https://festival.example.test")!,
            transport: StubTransport(handler: handler),
            appVersion: Self.testAppVersion
        )
        return FestivalSession(
            factory: { api },
            offlineStore: offlineStore,
            syncConnectivity: connectivity,
            debugSelectedPlayer: debugSelectedPlayer
        )
    }

    func testOfflineGlobalAndSubjectEnginesExposePerDomainFacadeStates() async throws {
        let api = try FestivalAPI(
            baseURL: URL(string: "https://festival.example.test")!,
            appVersion: Self.testAppVersion
        )
        let session = FestivalSession(factory: { api })
        let previous = SyncDomainSettings.topSongLeaderboards.value()
        defer { setDomain(.topSongLeaderboards, previous) }

        setDomain(.topSongLeaderboards, false)
        XCTAssertEqual(session.offlineGlobalSyncEngine.activity(for: .topSongLeaderboards), .disabled)

        setDomain(.topSongLeaderboards, true)
        XCTAssertNotEqual(session.offlineGlobalSyncEngine.activity(for: .topSongLeaderboards), .disabled)

        let suggestionsFacade = OfflineSuggestionsDomainFacade()
        let clearResult = await suggestionsFacade.clear()
        XCTAssertEqual(clearResult, .cleared)
    }

    func testBareSessionUsesInMemoryOfflineStoreWithoutDiskSideEffects() async throws {
        let api = try FestivalAPI(
            baseURL: URL(string: "https://festival.example.test")!,
            appVersion: Self.testAppVersion
        )
        let session = FestivalSession(factory: { api })
        XCTAssertNil(try session.offlineReadStore.meta("topN"))
        let cleared = await session.offlineStore.clear()
        XCTAssertTrue(cleared)
    }

    func testGlobalEngineReportsUnsupportedWhenOfflineProfilesMissing() async throws {
        let prevBoards = SyncDomainSettings.topSongLeaderboards.value()
        let prevRankings = SyncDomainSettings.topGlobalLeaderboards.value()
        defer {
            setDomain(.topSongLeaderboards, prevBoards)
            setDomain(.topGlobalLeaderboards, prevRankings)
        }
        setDomain(.topSongLeaderboards, true)
        setDomain(.topGlobalLeaderboards, true)

        let session = try makeStubSession { _ in
            let body = Data("""
            {
              "syncVersion":1,
              "appVersion":"2612.18.01",
              "cursor":"s1.e30",
              "domains":{
                "offline-meta":{"schemaVersion":1,"status":"ready","position":"e1.1","publicationId":1,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
                "offline-dir":{"schemaVersion":1,"status":"ready","position":"e1.1","publicationId":1,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
                "offline-boards":{"schemaVersion":1,"status":"ready","position":"e1.1","publicationId":1,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
                "offline-bandboards":{"schemaVersion":1,"status":"ready","position":"e1.1","publicationId":1,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
                "offline-rankings":{"schemaVersion":1,"status":"ready","position":"e1.1","publicationId":1,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]}
              }
            }
            """.utf8)
            return HTTPResult(status: 200, data: body, headers: ["Content-Type": "application/json"])
        }

        session.offlineGlobalSyncEngine.syncNow()
        for _ in 0..<40 where session.offlineGlobalSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(session.offlineGlobalSyncEngine.activity(for: .topSongLeaderboards), .paused(.unsupported))
        XCTAssertEqual(session.offlineGlobalSyncEngine.activity(for: .topGlobalLeaderboards), .paused(.unsupported))
    }

    func testGlobalEngineExcludesBuildingProfilesWithoutBlockingReadyBoards() async throws {
        let prevBoards = SyncDomainSettings.topSongLeaderboards.value()
        let prevRankings = SyncDomainSettings.topGlobalLeaderboards.value()
        defer {
            setDomain(.topSongLeaderboards, prevBoards)
            setDomain(.topGlobalLeaderboards, prevRankings)
        }
        setDomain(.topSongLeaderboards, true)
        setDomain(.topGlobalLeaderboards, false)

        let session = try makeStubSession { _ in
            let body = Data("""
            {
              "syncVersion":1,
              "appVersion":"2612.18.01",
              "cursor":"s1.e30",
              "domains":{
                "offline-meta":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
                "offline-dir":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
                "offline-profiles":{"schemaVersion":1,"status":"building","retryAfterSec":30,"shards":[]},
                "offline-boards":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
                "offline-bandboards":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]}
              }
            }
            """.utf8)
            return HTTPResult(status: 200, data: body, headers: ["Content-Type": "application/json", "ETag": "\"v9\""])
        }

        session.offlineGlobalSyncEngine.syncNow()
        for _ in 0..<40 where session.offlineGlobalSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        let coverage = try session.offlineReadStore.domainCoverage()
        XCTAssertEqual(coverage.domains["offline-boards"]?.publicationId, 9)
        XCTAssertNil(coverage.domains["offline-profiles"])
    }

    func testDisablingOneDomainClearsAndRestartsEnabledSiblingEvenOnBusyClear() async throws {
        let prevBoards = SyncDomainSettings.topSongLeaderboards.value()
        let prevRankings = SyncDomainSettings.topGlobalLeaderboards.value()
        defer {
            setDomain(.topSongLeaderboards, prevBoards)
            setDomain(.topGlobalLeaderboards, prevRankings)
        }
        setDomain(.topSongLeaderboards, false)
        setDomain(.topGlobalLeaderboards, true)

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("ws4-busy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("Sync/Offline/v1")
        let store = OfflineSQLiteStore(rootDirectory: root)
        let requests = RequestCounter()

        let session = try makeStubSession(offlineStore: store) { _ in
            await requests.increment()
            let body = Data("""
            {
              "syncVersion":1,
              "appVersion":"2612.18.01",
              "cursor":"s1.e30",
              "domains":{
                "offline-meta":{"schemaVersion":1,"status":"ready","position":"e1.3","publicationId":3,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
                "offline-dir":{"schemaVersion":1,"status":"ready","position":"e1.3","publicationId":3,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
                "offline-profiles":{"schemaVersion":1,"status":"ready","position":"e1.3","publicationId":3,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]},
                "offline-rankings":{"schemaVersion":1,"status":"ready","position":"e1.3","publicationId":3,"dirEpoch":1,"reset":false,"shards":[],"changed":[],"removed":[]}
              }
            }
            """.utf8)
            return HTTPResult(status: 200, data: body, headers: ["Content-Type": "application/json"])
        }

        // Hold the writer lock so clearing topSongLeaderboards returns .busy, then verify sibling still restarts.
        let lockURL = base.appendingPathComponent("Sync/.offline-writer.lock")
        let fd = Darwin.open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0)
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        let busyResult = await session.clearOfflineDomain(.topSongLeaderboards)
        flock(fd, LOCK_UN)
        Darwin.close(fd)

        XCTAssertFalse(busyResult)
        for _ in 0..<40 where session.offlineGlobalSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        let countAfterBusy = await requests.count
        XCTAssertGreaterThanOrEqual(countAfterBusy, 1)
        XCTAssertEqual(session.offlineGlobalSyncEngine.activity(for: .topSongLeaderboards), .disabled)
        XCTAssertNotEqual(session.offlineGlobalSyncEngine.activity(for: .topGlobalLeaderboards), .disabled)

        let cleared = await session.clearOfflineDomain(.topSongLeaderboards)
        XCTAssertTrue(cleared)
    }

    func testSubjectEnginePurgesUnselectedSubjectsAndRespectsRivalsOnly() async throws {
        let prevScores = SyncDomainSettings.selectedProfileScores.value()
        let prevRivals = SyncDomainSettings.selectedProfileRivals.value()
        defer {
            setDomain(.selectedProfileScores, prevScores)
            setDomain(.selectedProfileRivals, prevRivals)
        }
        setDomain(.selectedProfileScores, false)
        setDomain(.selectedProfileRivals, true)

        let session = try makeStubSession { _ in
            HTTPResult(status: 304, data: Data())
        }

        let staleKey = "p:00000000000000000000000000000009"
        _ = try await session.offlineStore.applySubjects(.init(
            manifests: [staleKey: .init(status: .building, position: nil, publicationId: nil, dirEpoch: nil, shards: [], retryAfterSec: 30)],
            shards: [:],
            wantedFamilies: [staleKey: [.rivals]],
            selected: [staleKey]
        ))
        let hadRivals = await session.offlineStore.hasStoredState(for: .selectedProfileRivals)
        XCTAssertTrue(hadRivals)

        session.offlineSubjectSyncEngine.syncNow()
        for _ in 0..<40 where session.offlineSubjectSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        let hasRivalsAfter = await session.offlineStore.hasStoredState(for: .selectedProfileRivals)
        XCTAssertFalse(hasRivalsAfter)
    }

    func testResumeIfPolicyAllowsRestartsPausedEnginesAfterBackgroundAndOffline() async throws {
        let prevBoards = SyncDomainSettings.topSongLeaderboards.value()
        let prevScores = SyncDomainSettings.selectedProfileScores.value()
        defer {
            setDomain(.topSongLeaderboards, prevBoards)
            setDomain(.selectedProfileScores, prevScores)
        }
        setDomain(.topSongLeaderboards, true)
        setDomain(.selectedProfileScores, true)

        let requests = RequestCounter()
        let connectivity = StubConnectivity()
        connectivity.state = .online
        let player = try JSONDecoder().decode(
            SelectedPlayerIdentity.self,
            from: Data(#"{"accountId":"00000000000000000000000000000001","displayName":"Player 1"}"#.utf8)
        )
        let session = try makeStubSession(
            connectivity: connectivity,
            debugSelectedPlayer: player
        ) { _ in
            await requests.increment()
            return HTTPResult(status: 304, data: Data())
        }

        // Start engines while backgrounded so observers are armed and both enter .paused(.backgrounded).
        session.syncActivity.sceneBackgrounded(true)
        session.startOfflineSync()
        for _ in 0..<40 where session.offlineGlobalSyncEngine.isRunning || session.offlineSubjectSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(session.offlineGlobalSyncEngine.activity(for: .topSongLeaderboards), .paused(.backgrounded))
        XCTAssertEqual(session.offlineSubjectSyncEngine.activity(for: .selectedProfileScores), .paused(.backgrounded))
        let requestsWhilePaused = await requests.count
        XCTAssertEqual(requestsWhilePaused, 0)

        // Returning to foreground triggers observable resume and performs sync requests.
        session.syncActivity.sceneBackgrounded(false)
        for _ in 0..<60 {
            let count = await requests.count
            if count >= 2 && !session.offlineGlobalSyncEngine.isRunning && !session.offlineSubjectSyncEngine.isRunning {
                break
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        let requestsAfterResume = await requests.count
        XCTAssertGreaterThanOrEqual(requestsAfterResume, 2)
        XCTAssertNotEqual(session.offlineGlobalSyncEngine.activity(for: .topSongLeaderboards), .paused(.backgrounded))
        XCTAssertNotEqual(session.offlineSubjectSyncEngine.activity(for: .selectedProfileScores), .paused(.backgrounded))
    }

    func testRateLimitDelayUsesJitteredExponentialBackoffAndRespectsRetryAfterFloor() {
        let now = Date(timeIntervalSince1970: 1_792_567_680) // Wed, 21 Oct 2026 07:28:00 GMT
        let d0 = OfflineGlobalSyncEngine.rateLimitDelayMs(retryAfter: nil, attempt: 0, randomUnit: 0.0, now: now)
        let d1 = OfflineGlobalSyncEngine.rateLimitDelayMs(retryAfter: nil, attempt: 1, randomUnit: 0.0, now: now)
        let d2 = OfflineGlobalSyncEngine.rateLimitDelayMs(retryAfter: nil, attempt: 2, randomUnit: 0.0, now: now)
        let d2Jittered = OfflineGlobalSyncEngine.rateLimitDelayMs(retryAfter: nil, attempt: 2, randomUnit: 1.0, now: now)
        let dHeaderFloor = OfflineGlobalSyncEngine.rateLimitDelayMs(retryAfter: "45", attempt: 0, randomUnit: 0.5, now: now)
        let dUncappedDelta = OfflineGlobalSyncEngine.rateLimitDelayMs(retryAfter: "600", attempt: 0, randomUnit: 0.0, now: now)
        let dHttpDate = OfflineGlobalSyncEngine.rateLimitDelayMs(retryAfter: "Wed, 21 Oct 2026 07:38:00 GMT", attempt: 0, randomUnit: 0.0, now: now)
        XCTAssertEqual(d0, 5_000)
        XCTAssertEqual(d1, 10_000)
        XCTAssertEqual(d2, 20_000)
        XCTAssertEqual(d2Jittered, 25_000)
        XCTAssertEqual(dHeaderFloor, 45_625)
        XCTAssertEqual(dUncappedDelta, 600_000)
        XCTAssertEqual(dHttpDate, 600_000)
    }

    func testGlobalSyncProgressMappingSpansDownloadAndApplyWithoutPinningAtOneHundredPercent() {
        let dlStart = OfflineGlobalSyncEngine.downloadPhaseProgress(completed: 0, total: 340)
        let dlHalf = OfflineGlobalSyncEngine.downloadPhaseProgress(completed: 170, total: 340)
        let dlDone = OfflineGlobalSyncEngine.downloadPhaseProgress(completed: 340, total: 340)
        XCTAssertEqual(dlStart.completed, 0)
        XCTAssertEqual(dlStart.total, 1_000)
        XCTAssertEqual(dlHalf.completed, 150)
        XCTAssertEqual(dlDone.completed, 300)

        let applyStart = OfflineGlobalSyncEngine.applyPhaseProgress(applied: 0, total: 340, hadDownloads: true)
        let applyHalf = OfflineGlobalSyncEngine.applyPhaseProgress(applied: 170, total: 340, hadDownloads: true)
        let applyDone = OfflineGlobalSyncEngine.applyPhaseProgress(applied: 340, total: 340, hadDownloads: true)
        XCTAssertEqual(applyStart.completed, 300)
        XCTAssertEqual(applyHalf.completed, 645)
        XCTAssertEqual(applyDone.completed, 990)
        XCTAssertLessThan(applyDone.completed, applyDone.total)

        let applyOnlyHalf = OfflineGlobalSyncEngine.applyPhaseProgress(applied: 5, total: 10, hadDownloads: false)
        XCTAssertEqual(applyOnlyHalf.completed, 495)
    }

    func testDualFacadeManualSyncCoalescesWithoutCancellingBackoffAndHintRespectsRetryAfter() async throws {
        let prevBoards = SyncDomainSettings.topSongLeaderboards.value()
        let prevRankings = SyncDomainSettings.topGlobalLeaderboards.value()
        let prevScores = SyncDomainSettings.selectedProfileScores.value()
        let prevRivals = SyncDomainSettings.selectedProfileRivals.value()
        defer {
            setDomain(.topSongLeaderboards, prevBoards)
            setDomain(.topGlobalLeaderboards, prevRankings)
            setDomain(.selectedProfileScores, prevScores)
            setDomain(.selectedProfileRivals, prevRivals)
        }
        setDomain(.topSongLeaderboards, true)
        setDomain(.topGlobalLeaderboards, true)
        setDomain(.selectedProfileScores, true)
        setDomain(.selectedProfileRivals, true)

        let globalRequests = RequestCounter()
        let subjectRequests = RequestCounter()
        let player = try JSONDecoder().decode(
            SelectedPlayerIdentity.self,
            from: Data(#"{"accountId":"00000000000000000000000000000001","displayName":"Player 1"}"#.utf8)
        )
        let session = try makeStubSession(debugSelectedPlayer: player) { request in
            let path = request.url?.path ?? ""
            let query = request.url?.query ?? ""
            if path.contains("/api/sync/subjects") {
                await subjectRequests.increment()
                let count = await subjectRequests.count
                if count == 1 {
                    return HTTPResult(status: 429, data: Data(), headers: ["Retry-After": "120"])
                }
                return HTTPResult(status: 304, data: Data())
            }
            if path.contains("/api/sync"), query.contains("offline-") {
                await globalRequests.increment()
                let count = await globalRequests.count
                if count == 1 {
                    return HTTPResult(status: 429, data: Data(), headers: ["Retry-After": "120"])
                }
                return HTTPResult(status: 304, data: Data())
            }
            return HTTPResult(status: 304, data: Data())
        }

        // Starting both sibling facades synchronously must coalesce into one fetch per engine and preserve 429 backoff.
        session.syncActivity.syncNow()
        for _ in 0..<40 where session.offlineGlobalSyncEngine.isRunning || session.offlineSubjectSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        let g1 = await globalRequests.count
        let s1 = await subjectRequests.count
        XCTAssertEqual(g1, 1)
        XCTAssertEqual(s1, 1)
        XCTAssertEqual(session.offlineGlobalSyncEngine.activity(for: .topSongLeaderboards), .paused(.backoff))
        XCTAssertEqual(session.offlineSubjectSyncEngine.activity(for: .selectedProfileScores), .paused(.backoff))

        // Automatic hints and scheduleResyncWhenOnline must NOT cancel active Retry-After backoff.
        let v2Frame = Data(#"{"v":2,"type":"sync_changed","seq":1,"publicationId":10,"spreadMs":0,"domains":{"offline-boards":"e1.10","offline-subjects":"s1.10"}}"#.utf8)
        let hint = try XCTUnwrap(SyncHint.parse(v2Frame))
        session.offlineGlobalSyncEngine.hint(hint)
        session.offlineSubjectSyncEngine.hint(hint)
        session.syncActivity.scheduleResyncWhenOnline(.topSongLeaderboards)
        session.syncActivity.scheduleResyncWhenOnline(.selectedProfileScores)
        try await Task.sleep(for: .milliseconds(320))
        let gAfterAuto = await globalRequests.count
        let sAfterAuto = await subjectRequests.count
        XCTAssertEqual(gAfterAuto, 1)
        XCTAssertEqual(sAfterAuto, 1)
        XCTAssertEqual(session.offlineGlobalSyncEngine.activity(for: .topSongLeaderboards), .paused(.backoff))
        XCTAssertEqual(session.offlineSubjectSyncEngine.activity(for: .selectedProfileScores), .paused(.backoff))

        // Manual syncNow() MUST bypass active Retry-After backoff immediately.
        session.offlineGlobalSyncEngine.syncNow()
        session.offlineSubjectSyncEngine.syncNow()
        for _ in 0..<40 where session.offlineGlobalSyncEngine.isRunning || session.offlineSubjectSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        let gAfterManual = await globalRequests.count
        let sAfterManual = await subjectRequests.count
        XCTAssertEqual(gAfterManual, 2)
        XCTAssertEqual(sAfterManual, 2)
        XCTAssertNotEqual(session.offlineGlobalSyncEngine.activity(for: .topSongLeaderboards), .paused(.backoff))
        XCTAssertNotEqual(session.offlineSubjectSyncEngine.activity(for: .selectedProfileScores), .paused(.backoff))
    }

    func testSelectionChangeRespectsActiveRetryAfterBackoff() async throws {
        let prevScores = SyncDomainSettings.selectedProfileScores.value()
        let prevRivals = SyncDomainSettings.selectedProfileRivals.value()
        defer {
            setDomain(.selectedProfileScores, prevScores)
            setDomain(.selectedProfileRivals, prevRivals)
        }
        setDomain(.selectedProfileScores, true)
        setDomain(.selectedProfileRivals, true)

        let subjectRequests = RequestCounter()
        let player = try JSONDecoder().decode(
            SelectedPlayerIdentity.self,
            from: Data(#"{"accountId":"00000000000000000000000000000001","displayName":"Player 1"}"#.utf8)
        )
        let session = try makeStubSession(debugSelectedPlayer: player) { request in
            if request.url?.path.contains("/api/sync/subjects") == true {
                await subjectRequests.increment()
                return HTTPResult(status: 429, data: Data(), headers: ["Retry-After": "120"])
            }
            return HTTPResult(status: 304, data: Data())
        }

        session.offlineSubjectSyncEngine.syncNow()
        for _ in 0..<40 where session.offlineSubjectSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        let beforeChange = await subjectRequests.count
        XCTAssertEqual(beforeChange, 1)
        XCTAssertEqual(session.offlineSubjectSyncEngine.activity(for: .selectedProfileScores), .paused(.backoff))

        // Selection change while backed off must NOT cancel Retry-After or issue a network request.
        session.deselectPlayer()
        try await Task.sleep(for: .milliseconds(100))
        let afterChange = await subjectRequests.count
        XCTAssertEqual(afterChange, 1)
        XCTAssertEqual(session.offlineSubjectSyncEngine.activity(for: .selectedProfileScores), .paused(.backoff))
    }

    func testReconcileDisabledOfflineDomainsClearsOrphanedSharedGlobalState() async throws {
        let prevBoards = SyncDomainSettings.topSongLeaderboards.value()
        let prevRankings = SyncDomainSettings.topGlobalLeaderboards.value()
        defer {
            setDomain(.topSongLeaderboards, prevBoards)
            setDomain(.topGlobalLeaderboards, prevRankings)
        }
        setDomain(.topSongLeaderboards, false)
        setDomain(.topGlobalLeaderboards, false)

        let session = try makeStubSession { _ in HTTPResult(status: 304, data: Data()) }
        let acctJSON = Data(#"{"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":1,"dirEpoch":1,"cols":{"ord":[1],"id":["00000000000000000000000000000001"],"name":["Alice"],"fold":["alice"]}}"#.utf8)
        let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: String(repeating: "1", count: 64), wireBytes: 8, rawBytes: acctJSON.count, rows: 1)
        let metaJSON = Data(#"{"fmt":"fstc/1","domain":"offline-meta","shard":"meta","pub":1,"dirEpoch":1,"cols":{"key":["topN"],"value":["200"]}}"#.utf8)
        let metaRef = OfflineShardRef(shardKey: "meta", sha256: String(repeating: "2", count: 64), wireBytes: 8, rawBytes: metaJSON.count, rows: 1)
        _ = try await session.offlineStore.applyGlobal(.init(
            manifests: [
                "offline-meta": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [metaRef]),
                "offline-dir": .init(status: .ready, position: "e1.1", publicationId: 1, dirEpoch: 1, reset: true, shards: [acctRef]),
            ],
            shards: [
                "offline-meta": ["meta": try OfflineShardCodec.decode(metaJSON, ref: metaRef, domain: "offline-meta", dirEpoch: 1)],
                "offline-dir": ["acct:0": try OfflineShardCodec.decode(acctJSON, ref: acctRef, domain: "offline-dir", dirEpoch: 1)],
            ]
        ))
        let hadSharedBefore = await session.offlineStore.hasStoredSharedGlobalState()
        XCTAssertTrue(hadSharedBefore)

        await session.reconcileDisabledOfflineDomains()
        let hadSharedAfter = await session.offlineStore.hasStoredSharedGlobalState()
        XCTAssertFalse(hadSharedAfter)
        XCTAssertNil(try session.offlineStore.readStore.meta("topN"))
    }

    func testReselectingSameAccountWithUpdatedDisplayNamePreservesInFlightSubjectSync() async throws {
        let prevScores = SyncDomainSettings.selectedProfileScores.value()
        let prevRivals = SyncDomainSettings.selectedProfileRivals.value()
        defer {
            setDomain(.selectedProfileScores, prevScores)
            setDomain(.selectedProfileRivals, prevRivals)
        }
        setDomain(.selectedProfileScores, true)
        setDomain(.selectedProfileRivals, false)

        actor SyncGate {
            var entered = false
            var enterContinuation: CheckedContinuation<Void, Never>?
            var releaseContinuation: CheckedContinuation<Void, Never>?
            var released = false
            func arriveAndWait() async {
                entered = true
                enterContinuation?.resume()
                enterContinuation = nil
                if !released {
                    await withCheckedContinuation { releaseContinuation = $0 }
                }
            }
            func waitUntilEntered() async {
                if entered { return }
                await withCheckedContinuation { enterContinuation = $0 }
            }
            func release() {
                released = true
                releaseContinuation?.resume()
                releaseContinuation = nil
            }
        }

        let accountId = "00000000000000000000000000000001"
        let subjectKey = "p:\(accountId)"
        let gate = SyncGate()
        let subjectRequests = RequestCounter()
        let publicationJSON = Data("""
        {"contractVersion":1,"publicationId":7,"publishedScrapeId":7,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
        """.utf8)
        let manifestJSON = Data("""
        {"syncVersion":1,"appVersion":"\(Self.testAppVersion)","cursor":"s1.7","subjects":{"\(subjectKey)":{"schemaVersion":1,"status":"ready","position":"s1.7","publicationId":7,"shards":[]}}}
        """.utf8)
        let profileJSON = Data("""
        {"accountId":"\(accountId)","displayName":"Updated Name","totalScores":0,"scores":[]}
        """.utf8)

        let initialPlayer = try JSONDecoder().decode(
            SelectedPlayerIdentity.self,
            from: Data(#"{"accountId":"00000000000000000000000000000001","displayName":"Initial Name"}"#.utf8)
        )
        let session = try makeStubSession(debugSelectedPlayer: initialPlayer) { request in
            let path = request.url?.path ?? ""
            if path == "/api/publication" {
                return HTTPResult(status: 200, data: publicationJSON, headers: ["Content-Type": "application/json"])
            }
            if path.contains("/api/player/") {
                return HTTPResult(
                    status: 200,
                    data: profileJSON,
                    headers: ["Content-Type": "application/json", "X-FST-Publication-Id": "7"]
                )
            }
            if path.contains("/api/sync/subjects") {
                await subjectRequests.increment()
                await gate.arriveAndWait()
                return HTTPResult(
                    status: 200,
                    data: manifestJSON,
                    headers: ["Content-Type": "application/json", "ETag": "\"s1.7\""]
                )
            }
            return HTTPResult(status: 304, data: Data())
        }

        // Start in-flight subject sync and wait until the HTTP call is suspended mid-flight.
        session.offlineSubjectSyncEngine.syncNow()
        await gate.waitUntilEntered()

        // Reselecting the SAME accountId with an updated display name increments selectionRevision
        // without changing the subject key or cancelling the in-flight sync.
        let updated = try JSONDecoder().decode(
            PlayerSearchResult.self,
            from: Data(#"{"accountId":"00000000000000000000000000000001","displayName":"Updated Name"}"#.utf8)
        )
        let viewed = try await session.viewPlayer(updated)
        try session.selectPlayer(updated, from: viewed)

        await gate.release()
        for _ in 0..<60 where session.offlineSubjectSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }

        let requests = await subjectRequests.count
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(try session.offlineStore.readStore.subjectStatus(subjectKey), .ready)
    }

    func testCorruptPerDomainClearResetsOppositeEngineETagsAndReschedulesAllEnabledDomains() async throws {
        let prevSong = SyncDomainSettings.topSongLeaderboards.value()
        let prevGlobal = SyncDomainSettings.topGlobalLeaderboards.value()
        let prevScores = SyncDomainSettings.selectedProfileScores.value()
        let prevRivals = SyncDomainSettings.selectedProfileRivals.value()
        defer {
            setDomain(.topSongLeaderboards, prevSong)
            setDomain(.topGlobalLeaderboards, prevGlobal)
            setDomain(.selectedProfileScores, prevScores)
            setDomain(.selectedProfileRivals, prevRivals)
        }
        setDomain(.topSongLeaderboards, true)
        setDomain(.topGlobalLeaderboards, false)
        setDomain(.selectedProfileScores, true)
        setDomain(.selectedProfileRivals, false)

        actor ETagRecorder {
            var subjectIfNoneMatch: [String?] = []
            func recordSubject(_ value: String?) { subjectIfNoneMatch.append(value) }
        }

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-r24-corrupt-clear-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let accountId = "00000000000000000000000000000001"
        let subjectKey = "p:\(accountId)"
        let recorder = ETagRecorder()
        let subjectManifest = Data("""
        {"syncVersion":1,"appVersion":"\(Self.testAppVersion)","cursor":"s1.9","subjects":{"\(subjectKey)":{"schemaVersion":1,"status":"ready","position":"s1.9","publicationId":9,"shards":[]}}}
        """.utf8)
        let player = try JSONDecoder().decode(
            SelectedPlayerIdentity.self,
            from: Data(#"{"accountId":"00000000000000000000000000000001","displayName":"Player 1"}"#.utf8)
        )
        let store = OfflineSQLiteStore(rootDirectory: root)
        let session = try makeStubSession(offlineStore: store, debugSelectedPlayer: player) { request in
            let path = request.url?.path ?? ""
            if path.contains("/api/sync/subjects") {
                await recorder.recordSubject(request.value(forHTTPHeaderField: "If-None-Match"))
                return HTTPResult(
                    status: 200,
                    data: subjectManifest,
                    headers: ["Content-Type": "application/json", "ETag": "\"s1.9\""]
                )
            }
            return HTTPResult(status: 304, data: Data())
        }

        // 1. Seed the subject engine with a cached ETag ("s1.9") on a healthy store.
        session.offlineSubjectSyncEngine.syncNow()
        for _ in 0..<60 where session.offlineSubjectSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        let initialRecorded = await recorder.subjectIfNoneMatch
        XCTAssertEqual(initialRecorded.count, 1)

        // 2. Point the store at a corrupt generation so per-domain global clear triggers full-store recovery.
        let corruptGenDir = root.appendingPathComponent("gen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: corruptGenDir, withIntermediateDirectories: true)
        try Data(repeating: 0xCD, count: 4096).write(to: corruptGenDir.appendingPathComponent("festival.sqlite"))
        try "\(corruptGenDir.lastPathComponent)\n".write(to: root.appendingPathComponent("current"), atomically: true, encoding: .utf8)

        // 3. Clearing a global domain replaces the whole store and must cancel/clear ETags
        //    on the subject engine and reschedule enabled subject domains with no stale If-None-Match.
        let cleared = await session.clearOfflineDomain(.topSongLeaderboards)
        XCTAssertTrue(cleared)
        for _ in 0..<60 where session.offlineGlobalSyncEngine.isRunning || session.offlineSubjectSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        let recorded = await recorder.subjectIfNoneMatch
        XCTAssertGreaterThanOrEqual(recorded.count, 2)
        XCTAssertNil(recorded[1])
        XCTAssertEqual(try session.offlineStore.readStore.subjectStatus(subjectKey), .ready)
    }

    func testCorruptGlobalCommitResetsSubjectEngineETagsAndRepopulatesBothEngines() async throws {
        let prevSong = SyncDomainSettings.topSongLeaderboards.value()
        let prevGlobal = SyncDomainSettings.topGlobalLeaderboards.value()
        let prevScores = SyncDomainSettings.selectedProfileScores.value()
        let prevRivals = SyncDomainSettings.selectedProfileRivals.value()
        defer {
            setDomain(.topSongLeaderboards, prevSong)
            setDomain(.topGlobalLeaderboards, prevGlobal)
            setDomain(.selectedProfileScores, prevScores)
            setDomain(.selectedProfileRivals, prevRivals)
        }
        setDomain(.topSongLeaderboards, true)
        setDomain(.topGlobalLeaderboards, false)
        setDomain(.selectedProfileScores, true)
        setDomain(.selectedProfileRivals, false)

        actor Recorder {
            var subjectIfNoneMatch: [String?] = []
            var globalCount = 0
            func recordSubject(_ value: String?) { subjectIfNoneMatch.append(value) }
            func incrementGlobal() -> Int { globalCount += 1; return globalCount }
        }

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-r25-corrupt-commit-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let accountId = "00000000000000000000000000000001"
        let subjectKey = "p:\(accountId)"
        let recorder = Recorder()
        let subjectManifest = Data("""
        {"syncVersion":1,"appVersion":"\(Self.testAppVersion)","cursor":"s1.9","subjects":{"\(subjectKey)":{"schemaVersion":1,"status":"ready","position":"s1.9","publicationId":9,"shards":[]}}}
        """.utf8)
        let globalManifest = Data("""
        {"syncVersion":1,"appVersion":"\(Self.testAppVersion)","cursor":"s1.9","domains":{"offline-meta":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"shards":[]},"offline-dir":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"shards":[]},"offline-profiles":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"shards":[]},"offline-boards":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"shards":[]},"offline-bandboards":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"shards":[]}}}
        """.utf8)
        let player = try JSONDecoder().decode(
            SelectedPlayerIdentity.self,
            from: Data(#"{"accountId":"00000000000000000000000000000001","displayName":"Player 1"}"#.utf8)
        )
        let store = OfflineSQLiteStore(rootDirectory: root)
        let session = try makeStubSession(offlineStore: store, debugSelectedPlayer: player) { request in
            let path = request.url?.path ?? ""
            let query = request.url?.query ?? ""
            if path.contains("/api/sync/subjects") {
                await recorder.recordSubject(request.value(forHTTPHeaderField: "If-None-Match"))
                return HTTPResult(
                    status: 200,
                    data: subjectManifest,
                    headers: ["Content-Type": "application/json", "ETag": "\"s1.9\""]
                )
            }
            if path.contains("/api/sync"), query.contains("offline-") {
                let callNumber = await recorder.incrementGlobal()
                if callNumber == 1 {
                    // Corrupt active generation AFTER globalCursor succeeded so applyGlobal exercises commit-time recovery.
                    let corruptGenDir = root.appendingPathComponent("gen-\(UUID().uuidString)")
                    try? FileManager.default.createDirectory(at: corruptGenDir, withIntermediateDirectories: true)
                    try? Data(repeating: 0xEF, count: 4096).write(to: corruptGenDir.appendingPathComponent("festival.sqlite"))
                    try? "\(corruptGenDir.lastPathComponent)\n".write(to: root.appendingPathComponent("current"), atomically: true, encoding: .utf8)
                }
                return HTTPResult(
                    status: 200,
                    data: globalManifest,
                    headers: ["Content-Type": "application/json", "ETag": "\"e1.9\""]
                )
            }
            return HTTPResult(status: 304, data: Data())
        }

        // 1. Seed subject engine with a cached ETag on a healthy DB.
        session.offlineSubjectSyncEngine.syncNow()
        for _ in 0..<60 where session.offlineSubjectSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        let initial = await recorder.subjectIfNoneMatch
        XCTAssertEqual(initial.count, 1)

        // 2. Trigger a global sync whose cursor read succeeds on the healthy DB and whose applyGlobal commit hits corruption.
        session.offlineGlobalSyncEngine.syncNow()
        for _ in 0..<80 where session.offlineGlobalSyncEngine.isRunning || session.offlineSubjectSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }

        // Both engines must have been reset (no stale ETag) and repopulated after corrupt commit recovery.
        let recorded = await recorder.subjectIfNoneMatch
        let globals = await recorder.globalCount
        XCTAssertGreaterThanOrEqual(recorded.count, 2)
        XCTAssertNil(recorded[1])
        XCTAssertGreaterThanOrEqual(globals, 2)
        XCTAssertEqual(try session.offlineStore.readStore.domainCoverage().domains["offline-meta"]?.publicationId, 9)
        XCTAssertEqual(try session.offlineStore.readStore.subjectStatus(subjectKey), .ready)
    }

    @MainActor
    func testCorruptGlobalCursorBypassesCached304AndRecoversStore() async throws {
        let saved: [(SyncDomainSettings, Bool)] = [
            (.topSongLeaderboards, SyncDomainSettings.topSongLeaderboards.value()),
            (.topGlobalLeaderboards, SyncDomainSettings.topGlobalLeaderboards.value()),
            (.selectedProfileScores, SyncDomainSettings.selectedProfileScores.value()),
            (.selectedProfileRivals, SyncDomainSettings.selectedProfileRivals.value()),
        ]
        defer {
            for (domain, value) in saved { setDomain(domain, value) }
        }
        setDomain(.topSongLeaderboards, true)
        setDomain(.topGlobalLeaderboards, false)
        setDomain(.selectedProfileScores, false)
        setDomain(.selectedProfileRivals, false)

        actor Recorder {
            var ifNoneMatch: [String?] = []
            var returned304 = 0
            func record(_ header: String?) { ifNoneMatch.append(header) }
            func mark304() { returned304 += 1 }
        }

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fna-r26-corrupt-304-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("Sync/Offline/v1")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let recorder = Recorder()
        let globalManifest = Data("""
        {"syncVersion":1,"appVersion":"\(Self.testAppVersion)","cursor":"s1.9","domains":{"offline-meta":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"shards":[]},"offline-dir":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"shards":[]},"offline-profiles":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"shards":[]},"offline-boards":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"shards":[]},"offline-bandboards":{"schemaVersion":1,"status":"ready","position":"e1.9","publicationId":9,"dirEpoch":1,"shards":[]}}}
        """.utf8)
        let store = OfflineSQLiteStore(rootDirectory: root)
        let session = try makeStubSession(offlineStore: store) { request in
            let path = request.url?.path ?? ""
            let query = request.url?.query ?? ""
            if path.contains("/api/sync"), query.contains("offline-") {
                let header = request.value(forHTTPHeaderField: "If-None-Match")
                await recorder.record(header)
                if header == "\"e1.9\"" {
                    await recorder.mark304()
                    return HTTPResult(status: 304, data: Data(), headers: ["ETag": "\"e1.9\""])
                }
                return HTTPResult(
                    status: 200,
                    data: globalManifest,
                    headers: ["Content-Type": "application/json", "ETag": "\"e1.9\""]
                )
            }
            return HTTPResult(status: 304, data: Data())
        }

        // 1. Initial sync from empty cursor caches ETag "\"e1.9\"" under the empty cursor.
        session.offlineGlobalSyncEngine.syncNow()
        for _ in 0..<60 where session.offlineGlobalSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(try session.offlineStore.readStore.domainCoverage().domains["offline-meta"]?.publicationId, 9)

        // 2. Corrupt the database generation on disk; next sync must NOT fall back to an empty cursor + cached 304.
        let corruptGenDir = root.appendingPathComponent("gen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: corruptGenDir, withIntermediateDirectories: true)
        try Data(repeating: 0xEE, count: 4096).write(to: corruptGenDir.appendingPathComponent("festival.sqlite"))
        try "\(corruptGenDir.lastPathComponent)\n".write(to: root.appendingPathComponent("current"), atomically: true, encoding: .utf8)

        session.offlineGlobalSyncEngine.syncNow()
        for _ in 0..<80 where session.offlineGlobalSyncEngine.isRunning {
            try await Task.sleep(for: .milliseconds(25))
        }

        let headers = await recorder.ifNoneMatch
        let count304 = await recorder.returned304
        XCTAssertEqual(count304, 0)
        XCTAssertGreaterThanOrEqual(headers.count, 2)
        XCTAssertNil(headers.last ?? "non-nil")
        XCTAssertEqual(try session.offlineStore.readStore.domainCoverage().domains["offline-meta"]?.publicationId, 9)
    }
}
