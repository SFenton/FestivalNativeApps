#if DEBUG && os(iOS)
import CryptoKit
import Foundation
import Testing
import UIKit
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

@MainActor
private final class UKTestNavigator: UKNavigating {
    var pushed: [AppRoute] = []
    func push(_ route: AppRoute) { pushed.append(route) }
    func pop() {}
    func replaceTop(with route: AppRoute) {}
    func select(_ section: FestivalSection) {}
    func openDrawer() {}
    func presentProfile() {}
    func selectDetail(_ route: AppRoute) { pushed.append(route) }
    @discardableResult func closeDetail() -> Bool { false }
    func presentSheet(_ controller: UIViewController, detents: [UISheetPresentationController.Detent]?) {}
    func openSearch() {}
    func presentNotifications() {}
    func openSyncSettings(focusRequest: SyncSettingsFocusRequest?) {}
}

private let ukSamplePlayerId = "00000000000000000000000000000001"
private let ukSamplePlayerIdB = "00000000000000000000000000000002"

private final class UKBlockingOfflineReadSource: OfflineReadSource, @unchecked Sendable {
    private let base: any OfflineReadSource
    private let condition = NSCondition()
    private var shouldSuspendNextSummary = false
    private var suspendedSummary = false
    private var completedSummaryCount = 0
    private var completedSubjectScoresCount = 0
    private var shouldSuspendNextDoc = false
    private var suspendedDoc = false
    private var suspendDocArtifact: String?
    private var shouldSuspendNextRankingsPage = false
    private var suspendedRankingsPage = false
    private var shouldSuspendNextBandRankingsPage = false
    private var suspendedBandRankingsPage = false
    private var shouldSuspendNextSoloBoard = false
    private var suspendedSoloBoard = false
    private var shouldSuspendNextBandBoard = false
    private var suspendedBandBoard = false
    private var rankingsPagesRead: [Int] = []
    private var bandRankingsPagesRead: [Int] = []
    private var soloBoardPagesRead: [Int] = []
    private var bandBoardPagesRead: [Int] = []
    private var suspendedPages: Set<Int> = []
    private var currentSuspendedPage: Int?

    init(_ base: any OfflineReadSource) { self.base = base }

    var recordedRankingsPages: [Int] {
        condition.lock(); defer { condition.unlock() }
        return rankingsPagesRead
    }

    var recordedBandRankingsPages: [Int] {
        condition.lock(); defer { condition.unlock() }
        return bandRankingsPagesRead
    }

    var recordedSoloBoardPages: [Int] {
        condition.lock(); defer { condition.unlock() }
        return soloBoardPagesRead
    }

    var recordedBandBoardPages: [Int] {
        condition.lock(); defer { condition.unlock() }
        return bandBoardPagesRead
    }

    var suspendedPage: Int? {
        condition.lock(); defer { condition.unlock() }
        return currentSuspendedPage
    }

    func setSuspendedPages(_ pages: Set<Int>) {
        condition.lock()
        suspendedPages = pages
        condition.unlock()
    }

    func resumeSuspendedPage() {
        condition.lock()
        currentSuspendedPage = nil
        condition.broadcast()
        condition.unlock()
    }

    func resetRecordedPages() {
        condition.lock()
        rankingsPagesRead.removeAll()
        bandRankingsPagesRead.removeAll()
        soloBoardPagesRead.removeAll()
        bandBoardPagesRead.removeAll()
        condition.unlock()
    }

    var isPlayerSummarySuspended: Bool {
        condition.lock(); defer { condition.unlock() }
        return suspendedSummary
    }

    var isSubjectDocumentSuspended: Bool {
        condition.lock(); defer { condition.unlock() }
        return suspendedDoc
    }

    var isRankingsPageSuspended: Bool {
        condition.lock(); defer { condition.unlock() }
        return suspendedRankingsPage
    }

    var isBandRankingsPageSuspended: Bool {
        condition.lock(); defer { condition.unlock() }
        return suspendedBandRankingsPage
    }

    var isSoloBoardSuspended: Bool {
        condition.lock(); defer { condition.unlock() }
        return suspendedSoloBoard
    }

    var isBandBoardSuspended: Bool {
        condition.lock(); defer { condition.unlock() }
        return suspendedBandBoard
    }

    var playerSummaryCompletions: Int {
        condition.lock(); defer { condition.unlock() }
        return completedSummaryCount
    }

    func suspendNextPlayerSummary() {
        condition.lock(); defer { condition.unlock() }
        shouldSuspendNextSummary = true
    }

    func resumePlayerSummary() {
        condition.lock()
        shouldSuspendNextSummary = false
        suspendedSummary = false
        condition.broadcast()
        condition.unlock()
    }

    func suspendNextSubjectDocument(artifact: String = "p.rank_history") {
        condition.lock(); defer { condition.unlock() }
        shouldSuspendNextDoc = true
        suspendDocArtifact = artifact
    }

    func resumeSubjectDocument() {
        condition.lock()
        shouldSuspendNextDoc = false
        suspendDocArtifact = nil
        suspendedDoc = false
        condition.broadcast()
        condition.unlock()
    }

    func suspendNextRankingsPage() {
        condition.lock(); defer { condition.unlock() }
        shouldSuspendNextRankingsPage = true
    }

    func resumeRankingsPage() {
        condition.lock()
        shouldSuspendNextRankingsPage = false
        suspendedRankingsPage = false
        condition.broadcast()
        condition.unlock()
    }

    func suspendNextBandRankingsPage() {
        condition.lock(); defer { condition.unlock() }
        shouldSuspendNextBandRankingsPage = true
    }

    func resumeBandRankingsPage() {
        condition.lock()
        shouldSuspendNextBandRankingsPage = false
        suspendedBandRankingsPage = false
        condition.broadcast()
        condition.unlock()
    }

    func suspendNextSoloBoard() {
        condition.lock(); defer { condition.unlock() }
        shouldSuspendNextSoloBoard = true
    }

    func resumeSoloBoard() {
        condition.lock()
        shouldSuspendNextSoloBoard = false
        suspendedSoloBoard = false
        condition.broadcast()
        condition.unlock()
    }

    func suspendNextBandBoard() {
        condition.lock(); defer { condition.unlock() }
        shouldSuspendNextBandBoard = true
    }

    func resumeBandBoard() {
        condition.lock()
        shouldSuspendNextBandBoard = false
        suspendedBandBoard = false
        condition.broadcast()
        condition.unlock()
    }

    func domainCoverage() throws -> OfflineCoverageSnapshot { try base.domainCoverage() }
    func soloBoard(songId: String, instrument: Instrument, leeway: Double?, page: Int, pageSize: Int) throws -> OfflineSoloBoardPage? {
        condition.lock()
        soloBoardPagesRead.append(page)
        if shouldSuspendNextSoloBoard {
            shouldSuspendNextSoloBoard = false
            suspendedSoloBoard = true
            while suspendedSoloBoard { condition.wait() }
        } else if suspendedPages.remove(page) != nil {
            currentSuspendedPage = page
            while currentSuspendedPage == page { condition.wait() }
        }
        condition.unlock()
        return try base.soloBoard(songId: songId, instrument: instrument, leeway: leeway, page: page, pageSize: pageSize)
    }
    func bandBoard(songId: String, bandType: BandType, comboId: String?, page: Int, pageSize: Int) throws -> OfflineBandBoardPage? {
        try bandBoard(songId: songId, bandType: bandType, comboId: comboId, page: page, pageSize: pageSize, accountId: nil)
    }
    func bandBoard(songId: String, bandType: BandType, comboId: String?, page: Int, pageSize: Int, accountId: String?) throws -> OfflineBandBoardPage? {
        condition.lock()
        bandBoardPagesRead.append(page)
        if shouldSuspendNextBandBoard {
            shouldSuspendNextBandBoard = false
            suspendedBandBoard = true
            while suspendedBandBoard { condition.wait() }
        } else if suspendedPages.remove(page) != nil {
            currentSuspendedPage = page
            while currentSuspendedPage == page { condition.wait() }
        }
        condition.unlock()
        return try base.bandBoard(songId: songId, bandType: bandType, comboId: comboId, page: page, pageSize: pageSize, accountId: accountId)
    }
    func rankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineRankingPage? {
        try base.rankings(scope: scope, metric: metric, page: page, pageSize: pageSize)
    }
    func rankingsWithPublication(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineRankingPageSnapshot? {
        condition.lock()
        rankingsPagesRead.append(page)
        if shouldSuspendNextRankingsPage {
            shouldSuspendNextRankingsPage = false
            suspendedRankingsPage = true
            while suspendedRankingsPage {
                condition.wait()
            }
        } else if suspendedPages.remove(page) != nil {
            currentSuspendedPage = page
            while currentSuspendedPage == page { condition.wait() }
        }
        condition.unlock()
        return try base.rankingsWithPublication(scope: scope, metric: metric, page: page, pageSize: pageSize)
    }
    func playerRankRow(scope: String, metric: Int, accountId: String) throws -> OfflineRankingRow? {
        try base.playerRankRow(scope: scope, metric: metric, accountId: accountId)
    }
    func playerRankRowWithPublication(scope: String, metric: Int, accountId: String) throws -> OfflinePlayerRankRowSnapshot? {
        try base.playerRankRowWithPublication(scope: scope, metric: metric, accountId: accountId)
    }
    func bandRankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineBandRankingPage? {
        try base.bandRankings(scope: scope, metric: metric, page: page, pageSize: pageSize)
    }
    func bandRankingsWithPublication(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineBandRankingPageSnapshot? {
        condition.lock()
        bandRankingsPagesRead.append(page)
        if shouldSuspendNextBandRankingsPage {
            shouldSuspendNextBandRankingsPage = false
            suspendedBandRankingsPage = true
            while suspendedBandRankingsPage { condition.wait() }
        } else if suspendedPages.remove(page) != nil {
            currentSuspendedPage = page
            while currentSuspendedPage == page { condition.wait() }
        }
        condition.unlock()
        return try base.bandRankingsWithPublication(scope: scope, metric: metric, page: page, pageSize: pageSize)
    }
    func playerPresence(accountId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence {
        try base.playerPresence(accountId: accountId, requiredArtifacts: requiredArtifacts)
    }
    func bandPresence(bandId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence {
        try base.bandPresence(bandId: bandId, requiredArtifacts: requiredArtifacts)
    }
    func bandId(bandType: String, teamKey: String) throws -> UUID? { try base.bandId(bandType: bandType, teamKey: teamKey) }
    func playerSummary(accountId: String) throws -> OfflinePlayerSummary? {
        condition.lock()
        if shouldSuspendNextSummary {
            shouldSuspendNextSummary = false
            suspendedSummary = true
            while suspendedSummary {
                condition.wait()
            }
        }
        condition.unlock()
        let result = try base.playerSummary(accountId: accountId)
        condition.lock()
        completedSummaryCount += 1
        condition.unlock()
        return result
    }
    func bandSummary(bandId: String) throws -> OfflineBandSummary? { try base.bandSummary(bandId: bandId) }
    func bandSummaryIdentity(bandId: String) throws -> (bandType: BandType, teamKey: String, members: [BandMember])? {
        try base.bandSummaryIdentity(bandId: bandId)
    }
    func searchAccounts(query: String, limit: Int) throws -> [String] { try base.searchAccounts(query: query, limit: limit) }
    func searchBands(query: String, limit: Int) throws -> [String] { try base.searchBands(query: query, limit: limit) }
    func subject(_ key: String) throws -> OfflineSubjectInfo? { try base.subject(key) }
    var subjectScoresReadCount: Int {
        condition.lock(); defer { condition.unlock() }
        return completedSubjectScoresCount
    }
    func subjectScores(accountId: String) throws -> [PlayerScore] {
        condition.lock()
        completedSubjectScoresCount += 1
        condition.unlock()
        return try base.subjectScores(accountId: accountId)
    }
    func subjectScoresWithPublication(accountId: String) throws -> OfflineSubjectScoresSnapshot? {
        condition.lock()
        completedSubjectScoresCount += 1
        condition.unlock()
        return try base.subjectScoresWithPublication(accountId: accountId)
    }
    private func waitIfSubjectDocumentSuspended(artifact: String) {
        condition.lock()
        if shouldSuspendNextDoc && (suspendDocArtifact == nil || suspendDocArtifact == artifact) {
            shouldSuspendNextDoc = false
            suspendDocArtifact = nil
            suspendedDoc = true
            while suspendedDoc {
                condition.wait()
            }
        }
        condition.unlock()
    }
    func subjectDocument(_ key: String, artifact: String) throws -> Data? {
        waitIfSubjectDocumentSuspended(artifact: artifact)
        return try base.subjectDocument(key, artifact: artifact)
    }
    func subjectDocumentWithPublication(_ key: String, artifact: String) throws -> OfflineSubjectDocumentSnapshot? {
        waitIfSubjectDocumentSuspended(artifact: artifact)
        return try base.subjectDocumentWithPublication(key, artifact: artifact)
    }
    func subjectStatus(_ key: String) throws -> OfflineSubjectStatus? { try base.subjectStatus(key) }
    func suggestionsSnapshot(mode: String, includeRivals: Bool) throws -> OfflineSuggestionsRawSnapshot {
        try base.suggestionsSnapshot(mode: mode, includeRivals: includeRivals)
    }
    func meta(_ key: String) throws -> String? { try base.meta(key) }
}

private final class UKTransitionTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [String] = []
    private var _failBandProfile = false
    private var _failBandSections = false
    private var _emptyExtremes = false
    private var _playerProfileVersion = 1
    private var _playerProfileOmitsDrums = false
    private var _returnPlayer202 = false
    private var _failPlayerProfile = false
    private var _failPlayerB = false
    private var _failPlayerRanking = false
    private var _returnPlayerRanking404 = false
    private var _failGlobalBoard = false
    private var _playerRankingPublicationOverride: Int?
    private var _liveLeadRank = 5
    private var _playerBScore = 88_000
    private var _publicationId = 123
    private var _unpinnedMode = false
    private var _suspendNextBandProfile = false
    private var _suspendedContinuation: CheckedContinuation<HTTPResult, Error>?
    private var _suspendNextPlayerProfile = false
    private var _suspendPlayerProfileAccountId = ukSamplePlayerId
    private var _suspendedPlayerContinuation: CheckedContinuation<HTTPResult, Error>?
    private var _suspendNextPlayerExtra = false
    private var _suspendedPlayerExtraContinuation: CheckedContinuation<HTTPResult, Error>?
    private var _songsJSON = ukSampleSongsJSON
    private var _shopJSON = #"{"count":0,"songs":[],"newSongs":[],"lastUpdated":null}"#

    var songsJSON: String {
        get { lock.lock(); defer { lock.unlock() }; return _songsJSON }
        set { lock.lock(); defer { lock.unlock() }; _songsJSON = newValue }
    }

    var shopJSON: String {
        get { lock.lock(); defer { lock.unlock() }; return _shopJSON }
        set { lock.lock(); defer { lock.unlock() }; _shopJSON = newValue }
    }

    var isSuspended: Bool {
        lock.lock(); defer { lock.unlock() }
        return _suspendedContinuation != nil
    }

    var isPlayerProfileSuspended: Bool {
        lock.lock(); defer { lock.unlock() }
        return _suspendedPlayerContinuation != nil
    }

    var isPlayerExtraSuspended: Bool {
        lock.lock(); defer { lock.unlock() }
        return _suspendedPlayerExtraContinuation != nil
    }

    var requests: [String] {
        lock.lock(); defer { lock.unlock() }
        return _requests
    }

    var failBandProfile: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _failBandProfile }
        set { lock.lock(); defer { lock.unlock() }; _failBandProfile = newValue }
    }

    var failBandSections: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _failBandSections }
        set { lock.lock(); defer { lock.unlock() }; _failBandSections = newValue }
    }

    var emptyExtremes: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _emptyExtremes }
        set { lock.lock(); defer { lock.unlock() }; _emptyExtremes = newValue }
    }

    var playerProfileVersion: Int {
        get { lock.lock(); defer { lock.unlock() }; return _playerProfileVersion }
        set { lock.lock(); defer { lock.unlock() }; _playerProfileVersion = newValue }
    }

    var playerProfileOmitsDrums: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _playerProfileOmitsDrums }
        set { lock.lock(); defer { lock.unlock() }; _playerProfileOmitsDrums = newValue }
    }

    var returnPlayer202: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _returnPlayer202 }
        set { lock.lock(); defer { lock.unlock() }; _returnPlayer202 = newValue }
    }

    var failPlayerProfile: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _failPlayerProfile }
        set { lock.lock(); defer { lock.unlock() }; _failPlayerProfile = newValue }
    }

    var failPlayerB: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _failPlayerB }
        set { lock.lock(); defer { lock.unlock() }; _failPlayerB = newValue }
    }

    var failPlayerRanking: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _failPlayerRanking }
        set { lock.lock(); defer { lock.unlock() }; _failPlayerRanking = newValue }
    }

    var returnPlayerRanking404: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _returnPlayerRanking404 }
        set { lock.lock(); defer { lock.unlock() }; _returnPlayerRanking404 = newValue }
    }

    var failGlobalBoard: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _failGlobalBoard }
        set { lock.lock(); defer { lock.unlock() }; _failGlobalBoard = newValue }
    }

    var playerRankingPublicationOverride: Int? {
        get { lock.lock(); defer { lock.unlock() }; return _playerRankingPublicationOverride }
        set { lock.lock(); defer { lock.unlock() }; _playerRankingPublicationOverride = newValue }
    }

    var liveLeadRank: Int {
        get { lock.lock(); defer { lock.unlock() }; return _liveLeadRank }
        set { lock.lock(); defer { lock.unlock() }; _liveLeadRank = newValue }
    }

    var playerBScore: Int {
        get { lock.lock(); defer { lock.unlock() }; return _playerBScore }
        set { lock.lock(); defer { lock.unlock() }; _playerBScore = newValue }
    }

    var publicationId: Int {
        get { lock.lock(); defer { lock.unlock() }; return _publicationId }
        set { lock.lock(); defer { lock.unlock() }; _publicationId = newValue }
    }

    var unpinnedMode: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _unpinnedMode }
        set { lock.lock(); defer { lock.unlock() }; _unpinnedMode = newValue }
    }

    func resetRequests() {
        lock.lock(); defer { lock.unlock() }
        _requests.removeAll()
    }

    func suspendNextBandProfile() {
        lock.lock(); defer { lock.unlock() }
        _suspendNextBandProfile = true
    }

    func resumeSuspendedBandProfile(throwing error: Error) {
        let cont: CheckedContinuation<HTTPResult, Error>? = lock.withLock {
            let c = _suspendedContinuation
            _suspendedContinuation = nil
            return c
        }
        cont?.resume(throwing: error)
    }

    func suspendNextPlayerProfile(accountId: String = ukSamplePlayerId) {
        lock.lock(); defer { lock.unlock() }
        _suspendNextPlayerProfile = true
        _suspendPlayerProfileAccountId = accountId
    }

    func resumeSuspendedPlayerProfile(returning result: HTTPResult) {
        let cont: CheckedContinuation<HTTPResult, Error>? = lock.withLock {
            let c = _suspendedPlayerContinuation
            _suspendedPlayerContinuation = nil
            return c
        }
        cont?.resume(returning: result)
    }

    func resumeSuspendedPlayerProfile(throwing error: Error) {
        let cont: CheckedContinuation<HTTPResult, Error>? = lock.withLock {
            let c = _suspendedPlayerContinuation
            _suspendedPlayerContinuation = nil
            return c
        }
        cont?.resume(throwing: error)
    }

    func suspendNextPlayerExtra() {
        lock.lock(); defer { lock.unlock() }
        _suspendNextPlayerExtra = true
    }

    func resumeSuspendedPlayerExtra(returning result: HTTPResult? = nil) {
        let cont: CheckedContinuation<HTTPResult, Error>? = lock.withLock {
            let c = _suspendedPlayerExtraContinuation
            _suspendedPlayerExtraContinuation = nil
            return c
        }
        cont?.resume(returning: result ?? ukOKJSON(ukSamplePlayerHistoryJSON(instrument: "Solo_Guitar")))
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        let path = request.url?.path ?? ""
        let (shouldFail, shouldFailSections, useEmptyExtremes, profileVersion, omitsDrums, player202, shouldFailPlayer, shouldFailPlayerB, playerBScore, pub, isUnpinned, shouldSuspendBand, shouldSuspendPlayer, shouldSuspendExtra, songsBody, shopBody) = lock.withLock {
            () -> (Bool, Bool, Bool, Int, Bool, Bool, Bool, Bool, Int, Int, Bool, Bool, Bool, Bool, String, String) in
            _requests.append(path)
            let suspendBand = _suspendNextBandProfile && path == "/api/rankings/bands/Band_Duets"
            if suspendBand { _suspendNextBandProfile = false }
            let suspendPlayer = _suspendNextPlayerProfile && path == "/api/player/\(_suspendPlayerProfileAccountId)"
            if suspendPlayer { _suspendNextPlayerProfile = false }
            let suspendExtra = _suspendNextPlayerExtra && path == "/api/rankings/Solo_Guitar/\(ukSamplePlayerId)/history"
            if suspendExtra { _suspendNextPlayerExtra = false }
            return (_failBandProfile, _failBandSections, _emptyExtremes, _playerProfileVersion, _playerProfileOmitsDrums, _returnPlayer202, _failPlayerProfile, _failPlayerB, _playerBScore, _publicationId, _unpinnedMode, suspendBand, suspendPlayer, suspendExtra, _songsJSON, _shopJSON)
        }
        if shouldSuspendBand {
            return try await withCheckedThrowingContinuation { continuation in
                lock.withLock { _suspendedContinuation = continuation }
            }
        }
        if shouldSuspendPlayer {
            return try await withCheckedThrowingContinuation { continuation in
                lock.withLock { _suspendedPlayerContinuation = continuation }
            }
        }
        if shouldSuspendExtra {
            return try await withCheckedThrowingContinuation { continuation in
                lock.withLock { _suspendedPlayerExtraContinuation = continuation }
            }
        }
        if path == "/api/publication" {
            if isUnpinned {
                return HTTPResult(
                    status: 200,
                    data: Data(#"{"contractVersion":1,"publicationId":\#(pub),"publishedScrapeId":\#(pub),"readyForPinning":false,"pinningEnabled":false,"unreadySurfaces":[]}"#.utf8),
                    headers: ["Content-Type": "application/json"]
                )
            }
            return ukOKJSON(#"{"contractVersion":1,"publicationId":\#(pub),"publishedScrapeId":\#(pub),"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#, publicationId: pub)
        }
        if path == "/api/songs" {
            if shouldFailSections {
                return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
            }
            return ukOKJSON(songsBody, publicationId: pub)
        }
        if path == "/api/shop" {
            return ukOKJSON(shopBody, publicationId: pub)
        }
        if path == "/api/player/\(ukSamplePlayerId)" {
            if shouldFailPlayer {
                throw URLError(.timedOut)
            }
            if player202 {
                return HTTPResult(
                    status: 202,
                    data: Data("""
                    {"accountId":"\(ukSamplePlayerId)","displayName":"Ana","totalScores":0,"scores":[],"status":"syncing","notYetPublished":true}
                    """.utf8),
                    headers: ["Content-Type": "application/json", "X-FST-Publication-Id": "\(pub)"]
                )
            }
            let body = omitsDrums
                ? ukSamplePlayerProfileNoDrumsJSON
                : (profileVersion >= 2 ? ukSamplePlayerProfileV2JSON : ukSamplePlayerProfileJSON)
            if isUnpinned {
                return HTTPResult(status: 200, data: Data(body.utf8), headers: ["Content-Type": "application/json"])
            }
            return ukOKJSON(body, publicationId: pub)
        }
        if path == "/api/player/\(ukSamplePlayerIdB)" {
            if shouldFailPlayerB {
                throw URLError(.timedOut)
            }
            return ukOKJSON("""
            {"accountId":"\(ukSamplePlayerIdB)","displayName":"Ben","totalScores":1,"scores":[
              {"si":"song-1","ins":"01","sc":\(playerBScore),"acc":970,"fc":false,"st":5,"dif":5,"sn":10,"pct":0.08,"rk":20,"te":200}
            ]}
            """, publicationId: pub)
        }
        if path == "/api/player/\(ukSamplePlayerId)/bands" {
            return ukOKJSON(#"{"accountId":"\#(ukSamplePlayerId)","totalCount":0,"entries":[]}"#)
        }
        if path == "/api/rankings/Solo_Guitar" {
            let failBoard = lock.withLock { _failGlobalBoard }
            if failBoard { throw URLError(.timedOut) }
            let benEntry = ukSamplePlayerRankingJSON(
                instrument: "Solo_Guitar",
                rank: 1,
                accountId: ukSamplePlayerIdB,
                displayName: "Ben"
            )
            return ukOKJSON(
                #"{"instrument":"Solo_Guitar","rankBy":"totalscore","page":1,"pageSize":25,"totalAccounts":500,"totalPages":20,"entries":[\#(benEntry)]}"#,
                publicationId: pub
            )
        }
        if path == "/api/rankings/Solo_Guitar/\(ukSamplePlayerId)" {
            let (failRank, return404, pubOverride, leadRank) = lock.withLock {
                (_failPlayerRanking, _returnPlayerRanking404, _playerRankingPublicationOverride, _liveLeadRank)
            }
            let effectivePub = pubOverride ?? pub
            if failRank { throw URLError(.timedOut) }
            if return404 {
                return HTTPResult(
                    status: 404,
                    data: Data(#"{"error":"not_found"}"#.utf8),
                    headers: ["Content-Type": "application/json", "X-FST-Publication-Id": "\(effectivePub)"]
                )
            }
            return ukOKJSON(ukSamplePlayerRankingJSON(instrument: "Solo_Guitar", rank: leadRank), publicationId: effectivePub)
        }
        if path == "/api/rankings/Solo_Bass/\(ukSamplePlayerId)" {
            let failRank = lock.withLock { _failPlayerRanking }
            if failRank { throw URLError(.timedOut) }
            return ukOKJSON(ukSamplePlayerRankingJSON(instrument: "Solo_Bass", rank: 8), publicationId: pub)
        }
        if path == "/api/rankings/Solo_Drums/\(ukSamplePlayerId)" {
            let failRank = lock.withLock { _failPlayerRanking }
            if failRank { throw URLError(.timedOut) }
            return ukOKJSON(ukSamplePlayerRankingJSON(instrument: "Solo_Drums", rank: 12), publicationId: pub)
        }
        if path == "/api/rankings/Solo_Vocals/\(ukSamplePlayerId)" {
            let failRank = lock.withLock { _failPlayerRanking }
            if failRank { throw URLError(.timedOut) }
            return ukOKJSON(ukSamplePlayerRankingJSON(instrument: "Solo_Vocals", rank: 15), publicationId: pub)
        }
        if path == "/api/rankings/Solo_Guitar/\(ukSamplePlayerId)/history" {
            return ukOKJSON(ukSamplePlayerHistoryJSON(instrument: "Solo_Guitar"))
        }
        if path == "/api/rankings/Solo_Bass/\(ukSamplePlayerId)/history" {
            return ukOKJSON(ukSamplePlayerHistoryJSON(instrument: "Solo_Bass"))
        }
        if path == "/api/rankings/Solo_Drums/\(ukSamplePlayerId)/history" {
            return ukOKJSON(ukSamplePlayerHistoryJSON(instrument: "Solo_Drums"))
        }
        if path == "/api/rankings/Solo_Vocals/\(ukSamplePlayerId)/history" {
            return ukOKJSON(ukSamplePlayerHistoryJSON(instrument: "Solo_Vocals"))
        }
        if path == "/api/rankings/bands/Band_Duets" {
            if shouldFail {
                return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
            }
            return ukOKJSON(
                #"{"bandType":"Band_Duets","rankBy":"totalscore","page":1,"pageSize":1,"totalTeams":100,"totalPages":4,"entries":[],"selectedBandEntry":\#(ukSampleBandDetailJSON)}"#
            )
        }
        if path.hasPrefix("/api/rankings/bands/Band_Duets/") && path.hasSuffix("/history") {
            if shouldFailSections {
                return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
            }
            return ukOKJSON(ukSampleBandHistoryJSON)
        }
        if path.hasPrefix("/api/rankings/bands/Band_Duets/") && path.hasSuffix("/songs") {
            if shouldFailSections {
                return HTTPResult(status: 503, data: Data(#"{"error":"unavailable"}"#.utf8), headers: ["Content-Type": "application/json"])
            }
            return ukOKJSON(useEmptyExtremes ? ukSampleEmptyExtremesJSON : ukSampleBandExtremesJSON)
        }
        throw URLError(.cannotFindHost)
    }
}

private let ukSampleBandId = "f6cbe362-6e9f-507c-b2c3-81b571fd222e"
private let ukSampleTeamKey = "a:b"

private let ukSampleBandDetailJSON = """
{"bandId":"\(ukSampleBandId)","comboId":null,"teamKey":"\(ukSampleTeamKey)",
 "members":[{"accountId":"a","displayName":"Ana","instruments":["Solo_Guitar","Solo_Drums"]},
            {"accountId":"b","displayName":"Ben","instruments":["Solo_Bass"]}],
 "configurations":[],"songsPlayed":1420,"totalChartedSongs":1640,"coverage":0.87,
 "rawSkillRating":0.03,"adjustedSkillRating":0.03,"adjustedSkillRank":7,
 "weightedRating":0.04,"weightedRank":26,"fcRate":0.125,"fcRateRank":51,
 "totalScore":123456789,"totalScoreRank":3,"avgAccuracy":988000,"fullComboCount":12,
 "avgStars":6,"bestRank":3,"avgRank":12.34,"rawWeightedRating":0.04,"computedAt":"2026-12-18T00:00:00Z"}
"""

private let ukSampleSongsJSON = """
{"count":1,"currentSeason":10,"songs":[{"songId":"song-1","title":"Pulse","artist":"Fixture Artist","year":2019,"difficulty":{"guitar":5}}]}
"""

private let ukSampleBandHistoryJSON = """
{"bandType":"Band_Duets","teamKey":"\(ukSampleTeamKey)","days":30,"history":[],"historyStatus":"ok","historyMessage":null}
"""

private let ukSampleBandExtremesJSON = """
{"bandType":"Band_Duets","teamKey":"\(ukSampleTeamKey)","limit":5,
 "best":[{"songId":"song-1","comboId":null,"rank":2,"totalEntries":200,"percentile":1.0,"score":95000,"accuracy":970000,"isFullCombo":true,"stars":5,"season":10,"endTime":null}],
 "worst":[]}
"""

private let ukSampleEmptyExtremesJSON = """
{"bandType":"Band_Duets","teamKey":"\(ukSampleTeamKey)","limit":5,"best":[],"worst":[]}
"""

private let ukSamplePlayerProfileJSON = """
{"accountId":"\(ukSamplePlayerId)","displayName":"Ana",
 "totalScores":4,"scores":[
   {"si":"song-1","ins":"01","sc":99900,"acc":995,"fc":true,"st":6,"dif":5,"sn":10,"pct":0.01,"rk":1,"te":200},
   {"si":"song-2","ins":"01","sc":95000,"acc":980,"fc":false,"st":5,"dif":5,"sn":10,"pct":0.05,"rk":10,"te":200},
   {"si":"song-1","ins":"04","sc":98000,"acc":990,"fc":true,"st":6,"dif":5,"sn":10,"pct":0.01,"rk":2,"te":200},
   {"si":"song-2","ins":"04","sc":92000,"acc":975,"fc":false,"st":5,"dif":5,"sn":10,"pct":0.05,"rk":12,"te":200}
 ]}
"""

private let ukSamplePlayerProfileNoDrumsJSON = """
{"accountId":"\(ukSamplePlayerId)","displayName":"Ana",
 "totalScores":2,"scores":[
   {"si":"song-1","ins":"01","sc":99900,"acc":995,"fc":true,"st":6,"dif":5,"sn":10,"pct":0.01,"rk":1,"te":200},
   {"si":"song-2","ins":"01","sc":95000,"acc":980,"fc":false,"st":5,"dif":5,"sn":10,"pct":0.05,"rk":10,"te":200}
 ]}
"""

private let ukSamplePlayerProfileV2JSON = """
{"accountId":"\(ukSamplePlayerId)","displayName":"Ana",
 "totalScores":6,"scores":[
   {"si":"song-1","ins":"01","sc":99900,"acc":995,"fc":true,"st":6,"dif":5,"sn":10,"pct":0.01,"rk":1,"te":200},
   {"si":"song-2","ins":"01","sc":95000,"acc":980,"fc":false,"st":5,"dif":5,"sn":10,"pct":0.05,"rk":10,"te":200},
   {"si":"song-3","ins":"01","sc":96000,"acc":985,"fc":true,"st":6,"dif":5,"sn":10,"pct":0.02,"rk":3,"te":200},
   {"si":"song-1","ins":"04","sc":98000,"acc":990,"fc":true,"st":6,"dif":5,"sn":10,"pct":0.01,"rk":2,"te":200},
   {"si":"song-2","ins":"04","sc":92000,"acc":975,"fc":false,"st":5,"dif":5,"sn":10,"pct":0.05,"rk":12,"te":200},
   {"si":"song-3","ins":"04","sc":94000,"acc":980,"fc":true,"st":6,"dif":5,"sn":10,"pct":0.03,"rk":4,"te":200}
 ]}
"""

private func ukSamplePlayerRankingJSON(
    instrument: String,
    rank: Int,
    accountId: String = ukSamplePlayerId,
    displayName: String = "Ana"
) -> String {
    """
    {"accountId":"\(accountId)","displayName":"\(displayName)","instrument":"\(instrument)",
     "songsPlayed":2,"totalChartedSongs":2,"coverage":1.0,"rawSkillRating":0.0041,
     "adjustedSkillRating":0.0041,"adjustedSkillRank":\(rank),"weightedRating":0.9,
     "weightedRank":\(rank),"fcRate":0.5,"fcRateRank":\(rank),"totalScore":194900,
     "totalScoreRank":\(rank),"maxScorePercent":0.99,"maxScorePercentRank":\(rank),
     "avgAccuracy":98.75,"fullComboCount":1,"avgStars":5.5,"bestRank":1,"avgRank":5.5,
     "rawMaxScorePercent":0.99,"rawWeightedRating":0.9,"computedAt":"2026-12-18T00:00:00Z",
     "totalRankedAccounts":500}
    """
}

private func ukSamplePlayerHistoryJSON(instrument: String) -> String {
    """
    {"instrument":"\(instrument)","accountId":"\(ukSamplePlayerId)","history":[
      {"snapshotDate":"2026-12-17","snapshotTakenAt":"2026-12-17T06:00:00Z",
       "adjustedSkillRank":6,"weightedRank":6,"fcRateRank":6,"totalScoreRank":6,
       "maxScorePercentRank":6,"adjustedSkillRating":0.01,"weightedRating":0.02,
       "fcRate":0.5,"totalScore":190000,"maxScorePercent":0.97,"songsPlayed":2,
       "coverage":1.0,"fullComboCount":1,"totalChartedSongs":2,"rankedAccountCount":500,
       "rawMaxScorePercent":0.97,"rawWeightedRating":0.02,"rawSkillRating":0.01},
      {"snapshotDate":"2026-12-18","snapshotTakenAt":"2026-12-18T06:00:00Z",
       "adjustedSkillRank":5,"weightedRank":5,"fcRateRank":5,"totalScoreRank":5,
       "maxScorePercentRank":5,"adjustedSkillRating":0.01,"weightedRating":0.02,
       "fcRate":0.5,"totalScore":194900,"maxScorePercent":0.99,"songsPlayed":2,
       "coverage":1.0,"fullComboCount":1,"totalChartedSongs":2,"rankedAccountCount":500,
       "rawMaxScorePercent":0.99,"rawWeightedRating":0.02,"rawSkillRating":0.01}
    ]}
    """
}

private func ukMakePlayerRankingShard(publicationId: Int = 123) throws -> (OfflineShardRef, OfflineShard) {
    let rawDict: [String: Any] = [
        "fmt": "fstc/1",
        "domain": "offline-rankings",
        "shard": "rankings/Solo_Guitar/totalscore",
        "pub": publicationId,
        "dirEpoch": 1,
        "cols": [
            "scopeKind": [0],
            "code": ["Solo_Guitar"],
            "metric": [2],
            "totalRanked": [500],
            "rowStart": [0],
            "rowCount": [1],
            "stat": [
                "subject": [0],
                "rank": [5],
                "score": [194900],
                "pct": [987500],
                "fc": [1],
                "played": [2],
                "payload": [ukSamplePlayerRankingJSON(instrument: "Solo_Guitar", rank: 5)],
            ],
        ],
    ]
    let raw = try JSONSerialization.data(withJSONObject: rawDict)
    let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
    let ref = OfflineShardRef(shardKey: "rankings/Solo_Guitar/totalscore", sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: 1)
    return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-rankings", dirEpoch: 1))
}

@MainActor
private func ukChevron(in view: UIView) -> UIImageView? {
    ukDescendants(view).compactMap { $0 as? UIImageView }.last
}

@MainActor
private func ukPrimaryLabel(in tile: UIView) -> UILabel? {
    ukDescendants(tile).compactMap { $0 as? UILabel }.first { !$0.isHidden }
}

@MainActor
private final class UKAccessibilityEventRecorder {
    private(set) var announcements: [String] = []
    private(set) var focusMoves: [(UIAccessibility.Notification, Any?)] = []
    private(set) var pageScrolls: [String] = []
    private weak var focusedElement: UIView?
    private let previousAnnouncer: (String) -> Void
    private let previousPost: (UIAccessibility.Notification, Any?) -> Void
    private let previousVoiceOverRunning: () -> Bool
    private let previousFocusedElement: () -> Any?
    private var active = true

    init() {
        previousAnnouncer = ServiceRetryScheduler.announcer
        previousPost = UKAccessibility.postNotification
        previousVoiceOverRunning = UKAccessibility.isVoiceOverRunning
        previousFocusedElement = UKAccessibility.focusedVoiceOverElement
        UKAccessibility.isVoiceOverRunning = { true }
        UKAccessibility.focusedVoiceOverElement = { [weak self] in self?.focusedElement }
        ServiceRetryScheduler.announcer = { [weak self] text in
            self?.announcements.append(text)
        }
        UKAccessibility.postNotification = { [weak self] notification, argument in
            guard let self else { return }
            if notification == .announcement {
                let text = (argument as? NSAttributedString)?.string ?? (argument as? String) ?? ""
                self.announcements.append(text)
            } else if notification == .pageScrolled {
                let text = (argument as? NSAttributedString)?.string ?? (argument as? String) ?? ""
                self.pageScrolls.append(text)
            } else if notification == .layoutChanged || notification == .screenChanged {
                self.focusMoves.append((notification, argument))
                if let target = argument as? UIView {
                    self.focusedElement = target
                }
            }
        }
    }

    func setFocus(_ view: UIView) {
        focusedElement = view
        #expect((UKAccessibility.focusedVoiceOverElement() as? UIView) === view)
    }

    func assertFocusedElement(
        _ expected: UIView,
        expectedID: ObjectIdentifier,
        in window: UIWindow,
        anchorY: CGFloat? = nil
    ) {
        #expect(UKAccessibility.isVoiceOverRunning())
        #expect((UKAccessibility.focusedVoiceOverElement() as? UIView) === expected)
        ukAssertMountedAccessibleElement(expected, expectedID: expectedID, in: window, anchorY: anchorY)
    }

    func stop() {
        guard active else { return }
        active = false
        ServiceRetryScheduler.announcer = previousAnnouncer
        UKAccessibility.postNotification = previousPost
        UKAccessibility.isVoiceOverRunning = previousVoiceOverRunning
        UKAccessibility.focusedVoiceOverElement = previousFocusedElement
    }

    func reset() {
        announcements.removeAll()
        focusMoves.removeAll()
    }
}

@MainActor
private func ukAssertMountedAccessibleElement(
    _ view: UIView,
    expectedID: ObjectIdentifier,
    in window: UIWindow,
    anchorY: CGFloat? = nil
) {
    #expect(ObjectIdentifier(view) == expectedID)
    #expect(view.window === window)
    #expect(view.isAccessibilityElement)
    var cursor: UIView? = view
    while let node = cursor {
        #expect(!node.isHidden)
        #expect(node.alpha > 0.01)
        #expect(!node.accessibilityElementsHidden)
        if node === window { break }
        cursor = node.superview
    }
    let windowFrame = view.convert(view.bounds, to: window)
    #expect(!windowFrame.isEmpty)
    #expect(!UIAccessibility.convertToScreenCoordinates(view.bounds, in: view).isEmpty)
    if let anchorY {
        #expect(abs(windowFrame.minY - anchorY) <= 1.0)
    }
}

@MainActor
private func ukSelectBarItem(in vc: UKPlayerProfileViewController) -> UIBarButtonItem? {
    let candidates = vc.ukPinnedBarItems + vc.ukPageTools.map(\.item) + (vc.navigationItem.rightBarButtonItems ?? [])
    return candidates.first { $0.accessibilityIdentifier?.hasPrefix("fst.player.select") == true }
}

private func ukOKJSON(_ json: String, publicationId: Int = 123) -> HTTPResult {
    HTTPResult(
        status: 200,
        data: Data(json.utf8),
        headers: [
            "Content-Type": "application/json",
            "X-FST-Publication-Id": "\(publicationId)",
        ]
    )
}

private func ukMakeDirShards(publicationId: Int = 123) throws -> [(OfflineShardRef, OfflineShard)] {
    let acctRaw = Data("""
    {"fmt":"fstc/1","domain":"offline-dir","shard":"acct:0","pub":\(publicationId),"dirEpoch":1,
     "cols":{"ord":[0,1],"id":["00000000000000000000000000000001","00000000000000000000000000000002"],"name":["Ana","Ben"],"fold":["ana","ben"]}}
    """.utf8)
    let acctSha = SHA256.hash(data: acctRaw).map { String(format: "%02x", $0) }.joined()
    let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: acctSha, wireBytes: acctRaw.count, rawBytes: acctRaw.count, rows: 2)
    let acctShard = try OfflineShardCodec.decode(acctRaw, ref: acctRef, domain: "offline-dir", dirEpoch: 1)

    let bandRaw = Data("""
    {"fmt":"fstc/1","domain":"offline-dir","shard":"band:0","pub":\(publicationId),"dirEpoch":1,
     "cols":{"ord":[0],"id":["\(ukSampleBandId)"],"type":[0],"teamKey":["\(ukSampleTeamKey)"],"name":["Ana & Ben"],"fold":["ana & ben"],"memberStart":[0],"memberCount":[2],"member":{"slot":[0,1],"account":[0,1]}}}
    """.utf8)
    let bandSha = SHA256.hash(data: bandRaw).map { String(format: "%02x", $0) }.joined()
    let bandRef = OfflineShardRef(shardKey: "band:0", sha256: bandSha, wireBytes: bandRaw.count, rawBytes: bandRaw.count, rows: 1)
    let bandShard = try OfflineShardCodec.decode(bandRaw, ref: bandRef, domain: "offline-dir", dirEpoch: 1)

    return [(acctRef, acctShard), (bandRef, bandShard)]
}

private func ukMakePlayerSummaryShard(
    publicationId: Int = 123,
    subject: Int = 0,
    accountId: String = ukSamplePlayerId,
    displayName: String = "Ana"
) throws -> (OfflineShardRef, OfflineShard) {
    let entries: [(String, Int, Int)] = [
        ("Solo_Guitar", 5, 194900),
        ("Solo_Bass", 8, 182000),
        ("Solo_Drums", 12, 175000),
        ("Solo_Vocals", 15, 168000),
    ]
    let rawDict: [String: Any] = [
        "fmt": "fstc/1",
        "domain": "offline-profiles",
        "shard": "profiles/player/\(subject)",
        "pub": publicationId,
        "dirEpoch": 1,
        "cols": [
            "scopeKind": entries.map { _ in 0 },
            "code": entries.map(\.0),
            "metric": entries.map { _ in 2 },
            "totalRanked": entries.map { _ in 500 },
            "rowStart": Array(entries.indices),
            "rowCount": entries.map { _ in 1 },
            "stat": [
                "subject": entries.map { _ in subject },
                "rank": entries.map(\.1),
                "score": entries.map(\.2),
                "pct": entries.map { _ in 987500 },
                "fc": entries.map { _ in 1 },
                "played": entries.map { _ in 2 },
                "payload": entries.map {
                    ukSamplePlayerRankingJSON(instrument: $0.0, rank: $0.1, accountId: accountId, displayName: displayName)
                },
            ],
        ],
    ]
    let raw = try JSONSerialization.data(withJSONObject: rawDict)
    let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
    let ref = OfflineShardRef(shardKey: "profiles/player/\(subject)", sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: entries.count)
    return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-profiles", dirEpoch: 1))
}

private func ukMakeBandSummaryShard(publicationId: Int = 123) throws -> (OfflineShardRef, OfflineShard) {
    let rawDict: [String: Any] = [
        "fmt": "fstc/1",
        "domain": "offline-profiles",
        "shard": "profiles/band/0",
        "pub": publicationId,
        "dirEpoch": 1,
        "cols": [
            "scopeKind": [1],
            "code": ["Band_Duets"],
            "metric": [2],
            "totalRanked": [1],
            "rowStart": [0],
            "rowCount": [1],
            "stat": [
                "subject": [0],
                "rank": [3],
                "score": [123456789],
                "pct": [988000],
                "fc": [12],
                "played": [1420],
                "payload": [ukSampleBandDetailJSON],
            ],
        ],
    ]
    let raw = try JSONSerialization.data(withJSONObject: rawDict)
    let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
    let ref = OfflineShardRef(shardKey: "profiles/band/0", sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: 1)
    return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-profiles", dirEpoch: 1))
}

private func ukMakeSubjectDocShard(artifactKey: String, scopedJSON: String, publicationId: Int = 123) throws -> (OfflineShardRef, OfflineShard) {
    let raw = Data("""
    {"fmt":"fstc/1","domain":"offline-subjects","shard":"\(artifactKey)","pub":\(publicationId),"dirEpoch":null,"doc":{"scopes":{"":\(scopedJSON)}}}
    """.utf8)
    let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
    let ref = OfflineShardRef(shardKey: artifactKey, sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: 1)
    return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-subjects", dirEpoch: nil))
}

private func ukMakeSeededSongsStore(publicationId: Int = 123) async throws -> (SongsSyncStore, URL) {
    let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("fst-uk-transitions-\(UUID().uuidString)", isDirectory: true)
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
private func ukDescendants(_ view: UIView) -> [UIView] {
    [view] + view.subviews.flatMap { ukDescendants($0) }
}

@MainActor
private func ukView(_ id: String, in root: UIView) -> UIView? {
    ukDescendants(root).first { $0.accessibilityIdentifier == id && !$0.isHidden }
}

@MainActor
private func ukWait(
    timeout: Duration = .seconds(10),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ predicate: @MainActor () -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if predicate() { return }
        try await Task.sleep(for: .milliseconds(30))
    }
    Issue.record("Timed out waiting for UIKit transition condition", sourceLocation: sourceLocation)
}

@MainActor
private func ukMount(_ vc: UIViewController, size: CGSize = CGSize(width: 393, height: 852)) -> UIWindow {
    let window = UIWindow(frame: CGRect(origin: .zero, size: size))
    let nav = UINavigationController(rootViewController: vc)
    window.rootViewController = nav
    window.makeKeyAndVisible()
    window.layoutIfNeeded()
    return window
}

// MARK: - Tests

@MainActor
@Suite("UIKit offline transitions", .serialized)
struct UKOfflineTransitionsTests {
    @Test func bandDetailFullToOfflinePreservesViewIdentityScrollAnchorAndGatesRows() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakeBandSummaryShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.full-to-offline.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let navigator = UKTestNavigator()
        let vc = UKBandDetailViewController(
            context: UKContext(session: session, navigator: navigator),
            bandId: ukSampleBandId,
            name: "Ana & Ben",
            bandType: BandType.duets.rawValue,
            teamKey: ukSampleTeamKey
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }

        try await ukWait {
            guard let row = ukView("fst.band.song-row.song-1", in: vc.view) else { return false }
            return row.isUserInteractionEnabled && !row.accessibilityTraits.contains(.notEnabled)
        }

        let initialStatGrid = try #require(ukDescendants(vc.view).first { $0 is UKStatGridView })
        let initialStatGridID = ObjectIdentifier(initialStatGrid)
        let initialScrollID = ObjectIdentifier(vc.scrollView)
        let anchorRow = try #require(ukView("fst.band.song-row.song-1", in: vc.view))
        let initialRowID = ObjectIdentifier(anchorRow)
        vc.view.layoutIfNeeded()
        vc.scrollView.contentOffset = CGPoint(x: 0, y: 120)
        vc.view.layoutIfNeeded()
        let initialAnchorY = anchorRow.convert(anchorRow.bounds, to: window).minY
        let recorder = UKAccessibilityEventRecorder()
        defer { recorder.stop() }
        recorder.setFocus(anchorRow)

        // Flip offline: retain full detail in place without tearing down views or losing scroll anchor, and gate song rows.
        transport.resetRequests()
        router.updateConnectivity(.offline)
        try await ukWait {
            guard let note = ukView("fst.band.offline-summary-note", in: vc.view), !note.isHidden,
                  let row = ukView("fst.band.song-row.song-1", in: vc.view) else { return false }
            return !row.isUserInteractionEnabled && row.accessibilityTraits.contains(.notEnabled)
        }
        #expect(transport.requests.isEmpty)
        let offlineStatGrid = try #require(ukDescendants(vc.view).first { $0 is UKStatGridView })
        let offlineRow = try #require(ukView("fst.band.song-row.song-1", in: vc.view))
        #expect(ObjectIdentifier(offlineStatGrid) == initialStatGridID)
        #expect(ObjectIdentifier(vc.scrollView) == initialScrollID)
        recorder.assertFocusedElement(offlineRow, expectedID: initialRowID, in: window)
        #expect(abs(vc.scrollView.contentOffset.y - 120) <= 1.0)
        #expect(recorder.announcements.isEmpty)
        #expect(recorder.focusMoves.isEmpty)

        // Flip back online: summary note hides and song row re-enables with 0 HTTP calls and the same mounted hierarchy + semantic anchor.
        router.updateConnectivity(.online)
        try await ukWait {
            let noteVisible = ukView("fst.band.offline-summary-note", in: vc.view) != nil
            guard let row = ukView("fst.band.song-row.song-1", in: vc.view) else { return false }
            return !noteVisible && row.isUserInteractionEnabled && !row.accessibilityTraits.contains(.notEnabled)
        }
        vc.view.layoutIfNeeded()
        #expect(transport.requests.isEmpty)
        let onlineStatGrid = try #require(ukDescendants(vc.view).first { $0 is UKStatGridView })
        let onlineRow = try #require(ukView("fst.band.song-row.song-1", in: vc.view))
        #expect(ObjectIdentifier(onlineStatGrid) == initialStatGridID)
        recorder.assertFocusedElement(onlineRow, expectedID: initialRowID, in: window, anchorY: initialAnchorY)
        #expect(recorder.announcements.isEmpty)
        #expect(recorder.focusMoves.isEmpty)
    }

    @Test func bandDetailOnlineSyncOnlyOfflineDataTokenWithFailedSectionsAndEmptyLookupDoesNotReload() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.failBandSections = true
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.band-failed-sections.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let navigator = UKTestNavigator()
        let vc = UKBandDetailViewController(
            context: UKContext(session: session, navigator: navigator),
            bandId: ukSampleBandId,
            name: "Ana & Ben",
            bandType: BandType.duets.rawValue,
            teamKey: ukSampleTeamKey
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }

        // Wait until Band Detail loads online with failed history/songs (503) and empty song lookup.
        try await ukWait {
            ukView("fst.band.rank-history.error", in: vc.view) != nil
                && ukView("fst.band.songs.best.error", in: vc.view) != nil
        }

        // Sync-only `.offlineData` bumps while already online must NOT retry failed sections or empty song lookup.
        transport.resetRequests()
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(150))
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(150))
        #expect(transport.requests.isEmpty)

        // Actual connectivity recovery (`.online -> .offline -> .online`) DOES recover failed sections and empty song lookup.
        transport.failBandSections = false
        router.updateConnectivity(.offline)
        try await ukWait { ukView("fst.band.offline-summary-note", in: vc.view) != nil }
        #expect(transport.requests.isEmpty)

        router.updateConnectivity(.online)
        try await ukWait {
            guard let row = ukView("fst.band.song-row.song-1", in: vc.view) else { return false }
            return row.isUserInteractionEnabled
        }
        #expect(transport.requests.contains("/api/songs"))
        #expect(transport.requests.contains { $0.hasSuffix("/history") })
        #expect(transport.requests.contains { $0.hasSuffix("/songs") })
    }

    @Test func bandDetailOnlineSyncOnlyOfflineDataTokenDoesNotReload() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.band-sync-only.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let navigator = UKTestNavigator()
        let vc = UKBandDetailViewController(
            context: UKContext(session: session, navigator: navigator),
            bandId: ukSampleBandId,
            name: "Ana & Ben",
            bandType: BandType.duets.rawValue,
            teamKey: ukSampleTeamKey
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }

        try await ukWait {
            guard let row = ukView("fst.band.song-row.song-1", in: vc.view) else { return false }
            return row.isUserInteractionEnabled
        }
        let statGrid = try #require(ukDescendants(vc.view).first { $0 is UKStatGridView })
        let songRow = try #require(ukView("fst.band.song-row.song-1", in: vc.view))
        let statGridID = ObjectIdentifier(statGrid)
        let songRowID = ObjectIdentifier(songRow)
        vc.view.layoutIfNeeded()
        let anchorY = songRow.convert(songRow.bounds, to: window).minY

        // The own initial catalogue read publishes `.songs` before rendering this row.
        // Let its queued observation settle before asserting offline-only bumps are inert.
        try await Task.sleep(for: .milliseconds(30))
        transport.resetRequests()
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(120))
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(120))

        #expect(transport.requests.isEmpty)
        #expect(ObjectIdentifier(try #require(ukDescendants(vc.view).first { $0 is UKStatGridView })) == statGridID)
        let afterRow = try #require(ukView("fst.band.song-row.song-1", in: vc.view))
        #expect(ObjectIdentifier(afterRow) == songRowID)
        #expect(abs(afterRow.convert(afterRow.bounds, to: window).minY - anchorY) <= 1.0)
    }

    @Test func playerProfileOnlineOfflineOnlinePreservesIdentityScrollAnchorGatingAndAccessibility() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (rankRef, rankShard) = try ukMakePlayerRankingShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-rankings": [rankRef.shardKey: rankShard],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.player-profile.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }

        try await ukWait {
            guard let overviewTile = ukView("fst.player.stat.overview.songs-played", in: vc.view) as? UIControl,
                  let leadRankTile = ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) as? UIControl,
                  let drumsRankTile = ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UIControl,
                  let percentileRow = ukView("fst.player.percentile-row.Solo_Guitar.1", in: vc.view) as? UIControl else {
                return false
            }
            let bandsLoaded = ukView("fst.player.bands.loading", in: vc.view) == nil && ukView("fst.player.bands.error", in: vc.view) == nil
            return bandsLoaded && overviewTile.isEnabled && leadRankTile.isEnabled && drumsRankTile.isEnabled && percentileRow.isEnabled
        }

        vc.view.layoutIfNeeded()
        let overviewTile = try #require(ukView("fst.player.stat.overview.songs-played", in: vc.view) as? UKStatTileView)
        let leadRankTile = try #require(ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) as? UKStatTileView)
        let drumsRankTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        let percentileCard = try #require(ukDescendants(vc.view).first { $0 is UKPlayerPercentileTableCardView })
        let percentileRow = try #require(ukView("fst.player.percentile-row.Solo_Guitar.1", in: vc.view) as? UIControl)
        let overviewGrid = try #require(ukDescendants(vc.view).first { $0 is UKStatGridView })

        let overviewGridID = ObjectIdentifier(overviewGrid)
        let overviewTileID = ObjectIdentifier(overviewTile)
        let leadRankTileID = ObjectIdentifier(leadRankTile)
        let drumsRankTileID = ObjectIdentifier(drumsRankTile)
        let percentileCardID = ObjectIdentifier(percentileCard)
        let percentileRowID = ObjectIdentifier(percentileRow)

        // Verify online state: chevrons visible, links active, Select toolbar item enabled.
        #expect(ukChevron(in: overviewTile)?.alpha == 1)
        #expect(ukChevron(in: leadRankTile)?.alpha == 1)
        #expect(ukChevron(in: drumsRankTile)?.alpha == 1)
        #expect(ukChevron(in: percentileRow)?.alpha == 1)
        #expect(overviewTile.accessibilityTraits.contains(.button) && !overviewTile.accessibilityTraits.contains(.notEnabled))
        #expect(drumsRankTile.accessibilityTraits.contains(.button) && !drumsRankTile.accessibilityTraits.contains(.notEnabled))
        #expect(percentileRow.accessibilityTraits.contains(.button) && !percentileRow.accessibilityTraits.contains(.notEnabled))
        let onlineSelectTool = try #require(ukSelectBarItem(in: vc))
        #expect(onlineSelectTool.isEnabled)

        // Scroll to a mid-page offset and capture the semantic viewport anchor of the mounted percentile row.
        vc.scrollView.contentOffset = CGPoint(x: 0, y: 180)
        vc.view.layoutIfNeeded()
        let initialAnchorY = percentileRow.convert(percentileRow.bounds, to: window).minY
        let recorder = UKAccessibilityEventRecorder()
        defer { recorder.stop() }

        // Positive controls: prove the injectable VoiceOver harness intercepts BOTH full-page announcements
        // AND VoiceOver-gated focus-move fallbacks (moving the focused element to a surviving sibling).
        let probeStatus = UKServiceStatusView(.offline, title: "Probe unavailable", scope: "probe.announcement", retry: {})
        window.addSubview(probeStatus)
        try await ukWait { !recorder.announcements.isEmpty }
        probeStatus.removeFromSuperview()

        let probeDeleted = UIView()
        let probeSurvivor = UIView()
        recorder.setFocus(probeDeleted)
        UKInPlaceRefresh.postFocusFallbackIfDeleted(
            focus: "deleted", old: ["deleted", "survivor"], new: ["survivor"],
            viewForItem: { $0 == "survivor" ? probeSurvivor : nil }
        )
        #expect(recorder.focusMoves.count == 1)
        #expect((UKAccessibility.focusedVoiceOverElement() as? UIView) === probeSurvivor)
        recorder.reset()

        // Place VoiceOver focus on ONE single element (the scrolled percentile row) before the transitions.
        recorder.setFocus(percentileRow)

        // Flip offline: 0 HTTP requests, same mounted views, semantic anchor preserved, committed Solo_Guitar stays enabled,
        // uncommitted Solo_Drums + overview + percentile row gate with hidden chevron, [.button, .notEnabled], localized hints,
        // non-dimmed value labels, disabled Select toolbar item, and silent VoiceOver.
        transport.resetRequests()
        router.updateConnectivity(.offline)
        try await ukWait {
            guard let row = ukView("fst.player.percentile-row.Solo_Guitar.1", in: vc.view) as? UIControl,
                  let drums = ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView else {
                return false
            }
            return !row.isEnabled && !drums.isEnabled
        }
        vc.view.layoutIfNeeded()
        #expect(transport.requests.isEmpty)
        #expect(ObjectIdentifier(try #require(ukDescendants(vc.view).first { $0 is UKStatGridView })) == overviewGridID)
        #expect(ObjectIdentifier(try #require(ukView("fst.player.stat.overview.songs-played", in: vc.view))) == overviewTileID)
        #expect(ObjectIdentifier(try #require(ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view))) == leadRankTileID)
        #expect(ObjectIdentifier(try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view))) == drumsRankTileID)
        #expect(ObjectIdentifier(try #require(ukDescendants(vc.view).first { $0 is UKPlayerPercentileTableCardView })) == percentileCardID)
        #expect(ObjectIdentifier(try #require(ukView("fst.player.percentile-row.Solo_Guitar.1", in: vc.view))) == percentileRowID)

        // Committed Solo_Guitar global rank stays active offline.
        #expect(leadRankTile.isEnabled)
        #expect(ukChevron(in: leadRankTile)?.alpha == 1)
        #expect(leadRankTile.accessibilityTraits.contains(.button) && !leadRankTile.accessibilityTraits.contains(.notEnabled))

        // Uncommitted Solo_Drums global rank gates in place with hidden chevron, non-dimmed value, traits & localized hint.
        #expect(!drumsRankTile.isEnabled)
        #expect(ukChevron(in: drumsRankTile)?.alpha == 0)
        #expect(ukPrimaryLabel(in: drumsRankTile)?.alpha == 1)
        #expect(drumsRankTile.accessibilityTraits.contains(.button) && drumsRankTile.accessibilityTraits.contains(.notEnabled))
        #expect(drumsRankTile.accessibilityHint == OfflineGateReason.rankingsNotSynced.hint)

        // Overview Songs Played tile gates in place.
        #expect(!overviewTile.isEnabled)
        #expect(ukChevron(in: overviewTile)?.alpha == 0)
        #expect(ukPrimaryLabel(in: overviewTile)?.alpha == 1)
        #expect(overviewTile.accessibilityTraits.contains(.button) && overviewTile.accessibilityTraits.contains(.notEnabled))
        #expect(overviewTile.accessibilityHint == OfflineGateReason.scoresOnlineOnly.hint)

        // Percentile row gates in place with hidden chevron, traits & localized hint.
        #expect(!percentileRow.isEnabled)
        #expect(ukChevron(in: percentileRow)?.alpha == 0)
        #expect(percentileRow.accessibilityTraits.contains(.button) && percentileRow.accessibilityTraits.contains(.notEnabled))
        #expect(percentileRow.accessibilityHint == OfflineGateReason.scoresOnlineOnly.hint)

        // Select toolbar item disables while offline.
        let offlineSelectTool = try #require(ukSelectBarItem(in: vc))
        #expect(!offlineSelectTool.isEnabled)

        // Semantic viewport anchor, scroll offset, injectable VoiceOver focus continuity on the single
        // focused element, mounted accessibility on sibling tiles, and notification silence.
        #expect(abs(vc.scrollView.contentOffset.y - 180) <= 1.0)
        recorder.assertFocusedElement(percentileRow, expectedID: percentileRowID, in: window, anchorY: initialAnchorY)
        ukAssertMountedAccessibleElement(drumsRankTile, expectedID: drumsRankTileID, in: window)
        ukAssertMountedAccessibleElement(overviewTile, expectedID: overviewTileID, in: window)
        ukAssertMountedAccessibleElement(leadRankTile, expectedID: leadRankTileID, in: window)
        #expect(recorder.announcements.isEmpty)
        #expect(recorder.focusMoves.isEmpty)

        // Flip back online: 0 HTTP requests, same mounted views, chevrons & Select button restored, anchor preserved.
        router.updateConnectivity(.online)
        try await ukWait {
            percentileRow.isEnabled && drumsRankTile.isEnabled && overviewTile.isEnabled
        }
        vc.view.layoutIfNeeded()
        #expect(transport.requests.isEmpty)
        #expect(ukChevron(in: overviewTile)?.alpha == 1)
        #expect(ukChevron(in: drumsRankTile)?.alpha == 1)
        #expect(ukChevron(in: percentileRow)?.alpha == 1)
        #expect(!drumsRankTile.accessibilityTraits.contains(.notEnabled))
        #expect(!percentileRow.accessibilityTraits.contains(.notEnabled))
        #expect(percentileRow.accessibilityHint == "Shows these songs in Songs")
        let restoredSelectTool = try #require(ukSelectBarItem(in: vc))
        #expect(restoredSelectTool.isEnabled)
        recorder.assertFocusedElement(percentileRow, expectedID: percentileRowID, in: window, anchorY: initialAnchorY)
        #expect(recorder.announcements.isEmpty)
        #expect(recorder.focusMoves.isEmpty)

        // Sync-only `.offlineData` bump while online: 0 HTTP requests and anchor/views/VoiceOver focus untouched.
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(150))
        #expect(transport.requests.isEmpty)
        let afterRow = try #require(ukView("fst.player.percentile-row.Solo_Guitar.1", in: vc.view))
        recorder.assertFocusedElement(afterRow, expectedID: percentileRowID, in: window, anchorY: initialAnchorY)
        #expect(recorder.announcements.isEmpty)
        #expect(recorder.focusMoves.isEmpty)
    }

    @Test func playerProfileCombinedOfflineAndDataRevisionReloadsUpdatedProfileData() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.player-combined-rev.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }

        try await ukWait {
            guard let overviewTile = ukView("fst.player.stat.overview.songs-played", in: vc.view) as? UKStatTileView else {
                return false
            }
            return overviewTile.accessibilityValue == "2"
        }
        let overviewTile = try #require(ukView("fst.player.stat.overview.songs-played", in: vc.view) as? UKStatTileView)
        let overviewTileID = ObjectIdentifier(overviewTile)

        // Commit a simultaneous `.offlineData` + `.selectedPlayerScores` revision with updated player data:
        // UKPlayerProfileViewController must NOT swallow the data revision behind the `.offlineData` branch.
        transport.playerProfileVersion = 2
        transport.resetRequests()
        session.bumpSyncRevisions([.offlineData, .selectedPlayerScores])

        try await ukWait {
            guard let tile = ukView("fst.player.stat.overview.songs-played", in: vc.view) as? UKStatTileView else {
                return false
            }
            return tile.accessibilityValue == "3"
        }
        let updatedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: vc.view) as? UKStatTileView)
        #expect(ObjectIdentifier(updatedTile) == overviewTileID)
        #expect(transport.requests.contains("/api/player/\(ukSamplePlayerId)"))
    }

    @Test func playerProfileSummaryToFullUpgradePreservesScrolledAnchorAndRestoresVoiceOverFocus() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        let (rankRef, rank) = try ukMakePlayerRankingShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
                "offline-rankings": [rankRef.shardKey: rank],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.player-summary-upgrade.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc, size: CGSize(width: 390, height: 600))
        defer { window.isHidden = true }

        // Cold offline launch mounts the multi-instrument summary with zero HTTP requests.
        try await ukWait {
            ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) != nil
                && ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil
                && ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil
        }
        #expect(transport.requests.isEmpty)
        vc.view.layoutIfNeeded()
        vc.scrollView.layoutIfNeeded()

        let summaryDrumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        // Scroll down past the top so the Solo_Drums summary tile sits comfortably inside the viewport (`wasAtTop == false`).
        let maxPreOffset = max(0, vc.scrollView.contentSize.height - vc.scrollView.bounds.height)
        let preOffset = min(maxPreOffset, max(80, summaryDrumsTile.convert(summaryDrumsTile.bounds, to: vc.scrollView).minY - 220))
        #expect(preOffset > 10)
        vc.scrollView.contentOffset = CGPoint(x: 0, y: preOffset)
        vc.view.layoutIfNeeded()
        let initialAnchorY = summaryDrumsTile.convert(summaryDrumsTile.bounds, to: window).minY

        let recorder = UKAccessibilityEventRecorder()
        defer { recorder.stop() }
        recorder.setFocus(summaryDrumsTile)

        // Reconnect online: summary upgrades in place to full profile without losing the scrolled
        // semantic viewport anchor or dropping VoiceOver focus from the focused logical tile.
        router.updateConnectivity(.online)
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
                && ukView("fst.player.percentile-row.Solo_Guitar.1", in: vc.view) != nil
        }
        vc.view.layoutIfNeeded()
        vc.scrollView.layoutIfNeeded()

        let upgradedDrumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        #expect(upgradedDrumsTile !== summaryDrumsTile)
        #expect(summaryDrumsTile.window == nil)
        #expect(upgradedDrumsTile.isEnabled)
        #expect(vc.scrollView.contentOffset.y > preOffset)
        recorder.assertFocusedElement(
            upgradedDrumsTile,
            expectedID: ObjectIdentifier(upgradedDrumsTile),
            in: window,
            anchorY: initialAnchorY
        )
        #expect(recorder.announcements.isEmpty)
        #expect(recorder.focusMoves.count == 1)
        #expect(recorder.focusMoves.first?.0 == .layoutChanged)
        #expect((recorder.focusMoves.first?.1 as? UIView) === upgradedDrumsTile)

        // Wait for the initial upgrade's background bands section load to finish before
        // asserting that a subsequent online-only `.offlineData` bump emits 0 HTTP requests.
        try await ukWait {
            ukView("fst.player.bands.loading", in: vc.view) == nil
                && ukView("fst.player.bands.error", in: vc.view) == nil
        }
        transport.resetRequests()
        recorder.reset()
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(150))
        #expect(transport.requests.isEmpty)
        recorder.assertFocusedElement(
            upgradedDrumsTile,
            expectedID: ObjectIdentifier(upgradedDrumsTile),
            in: window,
            anchorY: initialAnchorY
        )
        #expect(recorder.announcements.isEmpty)
        #expect(recorder.focusMoves.isEmpty)
    }

    @Test func playerProfileSummaryPromotionWithMissingFocusedTileFallsBackToAccessibleElement() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        let (rankRef, rank) = try ukMakePlayerRankingShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
                "offline-rankings": [rankRef.shardKey: rank],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.playerProfileOmitsDrums = true
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.player-missing-tile.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc, size: CGSize(width: 390, height: 600))
        defer { window.isHidden = true }

        try await ukWait {
            ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil
                && ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil
        }
        vc.view.layoutIfNeeded()
        vc.scrollView.layoutIfNeeded()

        let summaryDrumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        let recorder = UKAccessibilityEventRecorder()
        defer { recorder.stop() }
        recorder.setFocus(summaryDrumsTile)

        // Full profile omits Solo_Drums scores: the promoted Solo_Drums section renders an empty note
        // instead of the rank tile, so focus must land on a mounted, accessible element (never the
        // non-accessible `fst.player.instrument.Solo_Drums` container).
        router.updateConnectivity(.online)
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
                && ukView("fst.player.instrument-empty.Solo_Drums", in: vc.view) != nil
        }
        vc.view.layoutIfNeeded()

        #expect(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) == nil)
        let emptyNote = try #require(ukView("fst.player.instrument-empty.Solo_Drums", in: vc.view))
        #expect(recorder.announcements.isEmpty)
        #expect(recorder.focusMoves.count == 1)
        #expect(recorder.focusMoves.first?.0 == .layoutChanged)
        let restoredTarget = try #require(recorder.focusMoves.first?.1 as? UIView)
        #expect(restoredTarget.isAccessibilityElement)
        #expect(restoredTarget.window != nil)
        #expect(restoredTarget === emptyNote)
    }

    @Test func playerProfileSummaryPromotionWithoutVoiceOverAnchorsVisibleStatTile() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        let (rankRef, rank) = try ukMakePlayerRankingShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
                "offline-rankings": [rankRef.shardKey: rank],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.player-nonvo-anchor.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc, size: CGSize(width: 390, height: 600))
        defer { window.isHidden = true }

        // Ensure VoiceOver is OFF so anchoring follows ordinary scrolling (no focused VoiceOver ID).
        #expect(!UKAccessibility.isVoiceOverRunning())

        try await ukWait {
            ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) != nil
                && ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil
                && ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil
        }
        vc.view.layoutIfNeeded()
        vc.scrollView.layoutIfNeeded()

        // Scroll down so Solo_Drums's stat tile is the first visible semantic leaf tile while its
        // enclosing instrument container starts above the viewport top.
        let summaryDrumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        let drumsTileMinY = summaryDrumsTile.convert(summaryDrumsTile.bounds, to: vc.scrollView).minY
        let maxPreOffset = max(0, vc.scrollView.contentSize.height - vc.scrollView.bounds.height)
        let preOffset = min(maxPreOffset, max(80, drumsTileMinY - 12))
        #expect(preOffset > 10)
        vc.scrollView.contentOffset = CGPoint(x: 0, y: preOffset)
        vc.view.layoutIfNeeded()
        let initialTileY = summaryDrumsTile.convert(summaryDrumsTile.bounds, to: window).minY
        #expect(initialTileY >= 0 && initialTileY < window.bounds.height)

        router.updateConnectivity(.online)
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
                && ukView("fst.player.percentile-row.Solo_Drums.1", in: vc.view) != nil
        }
        vc.view.layoutIfNeeded()
        vc.scrollView.layoutIfNeeded()

        // In the full profile, Rank History precedes the Solo_Drums stat tiles inside
        // `fst.player.instrument.Solo_Drums`; leaf-level anchoring must keep the visible tile's
        // viewport Y pinned rather than anchoring the enclosing container's top.
        let upgradedDrumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        let upgradedTileY = upgradedDrumsTile.convert(upgradedDrumsTile.bounds, to: window).minY
        #expect(vc.scrollView.contentOffset.y > preOffset)
        #expect(abs(upgradedTileY - initialTileY) <= 1.0)
    }

    @Test func playerProfileSummaryPromotionDefersDuringDragAndDecelerationThenAdoptsNewestOnSettle() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.player-defer.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc, size: CGSize(width: 390, height: 600))
        defer { window.isHidden = true }

        try await ukWait {
            ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil
                && ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil
        }
        vc.view.layoutIfNeeded()
        vc.scrollView.layoutIfNeeded()

        let summaryDrumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        #expect(!summaryDrumsTile.isEnabled)
        let maxPreOffset = max(0, vc.scrollView.contentSize.height - vc.scrollView.bounds.height)
        let preOffset = min(maxPreOffset, max(80, summaryDrumsTile.convert(summaryDrumsTile.bounds, to: vc.scrollView).minY - 12))
        #expect(preOffset > 10)
        vc.scrollView.contentOffset = CGPoint(x: 0, y: preOffset)
        vc.view.layoutIfNeeded()
        let initialTileY = summaryDrumsTile.convert(summaryDrumsTile.bounds, to: window).minY

        // Active drag: reconnect online must defer structural summary promotion and preserve
        // contentOffset while immediately updating online link gating.
        vc.scrollViewWillBeginDragging(vc.scrollView)
        router.updateConnectivity(.online)
        try await ukWait {
            transport.requests.contains("/api/player/\(ukSamplePlayerId)")
        }
        try await Task.sleep(for: .milliseconds(150))
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(summaryDrumsTile.window != nil)
        #expect(summaryDrumsTile.isEnabled)
        #expect(try #require(ukSelectBarItem(in: vc)).isEnabled)
        #expect(abs(vc.scrollView.contentOffset.y - preOffset) <= 0.5)

        // End dragging WITH deceleration: promotion must remain deferred while decelerating, and
        // a newer v2 profile payload arriving mid-deceleration must replace the pending v1 upgrade.
        vc.scrollViewDidEndDragging(vc.scrollView, willDecelerate: true)
        transport.playerProfileVersion = 2
        let requestsBeforeV2 = transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count
        session.bumpSyncRevisions([SyncRefreshDomain.selectedPlayerScores])
        try await ukWait {
            transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count > requestsBeforeV2
        }
        try await Task.sleep(for: .milliseconds(150))
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(summaryDrumsTile.window != nil)
        #expect(abs(vc.scrollView.contentOffset.y - preOffset) <= 0.5)

        // Once deceleration settles, the newest (v2) full profile adopts in place with its
        // visible stat tile viewport anchor preserved.
        vc.scrollViewDidEndDecelerating(vc.scrollView)
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
        }
        vc.view.layoutIfNeeded()
        vc.scrollView.layoutIfNeeded()

        let overviewTile = try #require(ukView("fst.player.stat.overview.songs-played", in: vc.view) as? UKStatTileView)
        #expect(overviewTile.accessibilityValue == "3")
        #expect(summaryDrumsTile.window == nil)
        let upgradedDrumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        let upgradedTileY = upgradedDrumsTile.convert(upgradedDrumsTile.bounds, to: window).minY
        #expect(abs(upgradedTileY - initialTileY) <= 1.0)
    }

    @Test func playerProfileDataRevisionDuringSuspendedInitialLoadTriggersFollowUpRead() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.suspendNextPlayerProfile()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.profile-suspended-rev.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        let ctx = UKContext(session: session, navigator: UKTestNavigator())
        let vc = UKPlayerProfileViewController(context: ctx, accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }

        try await ukWait { transport.isPlayerProfileSuspended }

        // An independent data revision arrives while the initial player load is still in flight.
        transport.playerProfileVersion = 2
        session.bumpSyncRevisions([SyncRefreshDomain.selectedPlayerScores])
        try await Task.sleep(for: .milliseconds(50))

        // Release the suspended v1 initial response; completion must flush the unapplied
        // revision and automatically fetch v2 without any further revision signal.
        transport.resumeSuspendedPlayerProfile(returning: ukOKJSON(ukSamplePlayerProfileJSON))

        try await ukWait {
            guard let tile = ukView("fst.player.stat.overview.songs-played", in: vc.view) as? UKStatTileView else {
                return false
            }
            return tile.accessibilityValue == "3"
        }
        let playerFetches = transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count
        #expect(playerFetches >= 2)
    }

    @Test func playerProfileColdSummarySettingsChangesUpdateVisibleInstrumentsAndInvalidScoreNote() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let prevLead = UserDefaults.standard.object(forKey: "fst.settings.showLead")
        let prevFilter = UserDefaults.standard.object(forKey: "fst.settings.filterInvalidScores")
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: "fst.settings.showLead")
        UserDefaults.standard.set(false, forKey: "fst.settings.filterInvalidScores")
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            if let prevLead { UserDefaults.standard.set(prevLead, forKey: "fst.settings.showLead") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.showLead") }
            if let prevFilter { UserDefaults.standard.set(prevFilter, forKey: "fst.settings.filterInvalidScores") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.filterInvalidScores") }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.cold-summary-settings.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let ctx = UKContext(session: session, navigator: UKTestNavigator())
        let vc = UKPlayerProfileViewController(context: ctx, accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }

        try await ukWait {
            ukView("fst.player.instrument.Solo_Guitar", in: vc.view) != nil
                && ukView("fst.player.instrument.Solo_Drums", in: vc.view) != nil
        }
        #expect(ukView("fst.player.offline-summary-note", in: vc.view) == nil)
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)

        UserDefaults.standard.set(false, forKey: "fst.settings.showLead")
        UserDefaults.standard.set(true, forKey: "fst.settings.filterInvalidScores")
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)

        try await ukWait {
            ukView("fst.player.instrument.Solo_Guitar", in: vc.view) == nil
                && ukView("fst.player.offline-summary-note", in: vc.view) != nil
        }
        vc.view.layoutIfNeeded()
        let note = try #require(ukView("fst.player.offline-summary-note", in: vc.view) as? UILabel)
        #expect(note.isAccessibilityElement)
        #expect(note.text == "Only unfiltered global ranking statistics are available offline.")
        #expect(ukView("fst.player.instrument.Solo_Drums", in: vc.view) != nil)
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(ukView("fst.player.instrument-empty.Solo_Drums", in: vc.view) == nil)
    }

    @Test func playerProfileFullToSummaryAccountSwitchSettingsChangePreservesSummaryWithoutSyntheticUpgrade() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let prevLead = UserDefaults.standard.object(forKey: "fst.settings.showLead")
        let prevFilter = UserDefaults.standard.object(forKey: "fst.settings.filterInvalidScores")
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: "fst.settings.showLead")
        UserDefaults.standard.set(false, forKey: "fst.settings.filterInvalidScores")
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            if let prevLead { UserDefaults.standard.set(prevLead, forKey: "fst.settings.showLead") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.showLead") }
            if let prevFilter { UserDefaults.standard.set(prevFilter, forKey: "fst.settings.filterInvalidScores") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.filterInvalidScores") }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRefB, profB) = try ukMakePlayerSummaryShard(
            publicationId: 123, subject: 1, accountId: ukSamplePlayerIdB, displayName: "Ben"
        )
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRefB]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRefB.shardKey: profB],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.full-to-summary-switch.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let benResult = PlayerSearchResult(accountId: ukSamplePlayerIdB, displayName: "Ben")
        try session.selectPlayer(anaResult, from: try await session.viewPlayer(anaResult))

        let ctx = UKContext(session: session, navigator: UKTestNavigator())
        let vc = UKPlayerProfileViewController(context: ctx, accountId: nil, displayName: nil, statistics: true)
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }

        // Load full profile for Ana online so renderedSignature is populated on the long-lived Statistics VC.
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
        }
        vc.view.layoutIfNeeded()
        let fullQuickLinkIDs = vc.quickLinks?.controller.sections.map(\.id) ?? []
        #expect(fullQuickLinkIDs.contains("global"))
        #expect(fullQuickLinkIDs.contains("bands"))

        // Go offline and switch the selected player to Ben, who only has an offline summary.
        let benPreview = try await session.viewPlayer(benResult)
        router.updateConnectivity(.offline)
        try session.selectPlayer(benResult, from: benPreview)

        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil
                && ukView("fst.player.instrument.Solo_Guitar", in: vc.view) != nil
                && ukView("fst.player.instrument.Solo_Drums", in: vc.view) != nil
        }
        vc.view.layoutIfNeeded()
        let summaryQuickLinkIDs = vc.quickLinks?.controller.sections.map(\.id) ?? []
        #expect(!summaryQuickLinkIDs.contains("global"))
        #expect(!summaryQuickLinkIDs.contains("bands"))
        #expect(summaryQuickLinkIDs == ["instrument:Solo_Guitar", "instrument:Solo_Bass", "instrument:Solo_Drums", "instrument:Solo_Vocals"])
        #expect(vc.quickLinks?.controller.isAvailable == true)
        #expect(vc.quickLinks?.controller.activeID == "instrument:Solo_Guitar")

        // Changing settings while Ben's summary is mounted must update summary rows in place
        // and never promote the synthetic empty summary payload into full-profile views.
        UserDefaults.standard.set(false, forKey: "fst.settings.showLead")
        UserDefaults.standard.set(true, forKey: "fst.settings.filterInvalidScores")
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)

        try await ukWait {
            ukView("fst.player.instrument.Solo_Guitar", in: vc.view) == nil
                && ukView("fst.player.offline-summary-note", in: vc.view) != nil
        }
        vc.view.layoutIfNeeded()
        #expect(vc.quickLinks?.controller.sections.map(\.id) == ["instrument:Solo_Bass", "instrument:Solo_Drums", "instrument:Solo_Vocals"])
        #expect(ukView("fst.player.instrument.Solo_Drums", in: vc.view) != nil)
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(ukView("fst.player.instrument-empty.Solo_Drums", in: vc.view) == nil)
    }

    @Test func playerProfileColdSummaryEnablingHiddenInstrumentRefreshesRankingCoverageAndQuickLinks() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let prevLead = UserDefaults.standard.object(forKey: "fst.settings.showLead")
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(false, forKey: "fst.settings.showLead")
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            if let prevLead { UserDefaults.standard.set(prevLead, forKey: "fst.settings.showLead") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.showLead") }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        let (rankRef, rank) = try ukMakePlayerRankingShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
                "offline-rankings": [rankRef.shardKey: rank],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.summary-enable-lead.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let ctx = UKContext(session: session, navigator: navigator)
        let vc = UKPlayerProfileViewController(context: ctx, accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }

        // Cold summary loads while Lead is hidden; only Bass/Drums/Vocals are shown and Lead's
        // committed ranking scope was not queried yet.
        try await ukWait {
            ukView("fst.player.instrument.Solo_Drums", in: vc.view) != nil
                && ukView("fst.player.instrument.Solo_Guitar", in: vc.view) == nil
        }
        vc.view.layoutIfNeeded()
        #expect(vc.quickLinks?.controller.sections.map(\.id) == ["instrument:Solo_Bass", "instrument:Solo_Drums", "instrument:Solo_Vocals"])
        let drumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        #expect(!drumsTile.isEnabled)
        #expect(!drumsTile.isUserInteractionEnabled)
        #expect(drumsTile.accessibilityTraits.contains(.notEnabled))

        // Enabling Lead in Settings must mount Lead's summary card, publish its Quick Link, and
        // recompute offline ranking coverage so Lead's committed Global Rank link is enabled.
        UserDefaults.standard.set(true, forKey: "fst.settings.showLead")
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)

        try await ukWait {
            guard let leadTile = ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) as? UKStatTileView else {
                return false
            }
            return leadTile.isEnabled && leadTile.isUserInteractionEnabled
        }
        vc.view.layoutIfNeeded()
        let leadTile = try #require(ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) as? UKStatTileView)
        #expect(leadTile.isEnabled && leadTile.isUserInteractionEnabled)
        #expect(!leadTile.accessibilityTraits.contains(.notEnabled))
        #expect(vc.quickLinks?.controller.sections.map(\.id) == ["instrument:Solo_Guitar", "instrument:Solo_Bass", "instrument:Solo_Drums", "instrument:Solo_Vocals"])
        #expect(vc.quickLinks?.controller.isAvailable == true)
        #expect(vc.quickLinks?.controller.activeID == "instrument:Solo_Guitar")
        #expect(!drumsTile.isEnabled)
        #expect(!drumsTile.isUserInteractionEnabled)
        #expect(drumsTile.accessibilityTraits.contains(.notEnabled))
        _ = navigator
    }

    @Test func playerProfileSettingsEnabledDuringSuspendedColdLoadRefreshesRankingCoverage() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let prevLead = UserDefaults.standard.object(forKey: "fst.settings.showLead")
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(false, forKey: "fst.settings.showLead")
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            if let prevLead { UserDefaults.standard.set(prevLead, forKey: "fst.settings.showLead") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.showLead") }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        let (rankRef, rank) = try ukMakePlayerRankingShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
                "offline-rankings": [rankRef.shardKey: rank],
            ]
        ))

        let blockingSource = UKBlockingOfflineReadSource(store.readStore)
        blockingSource.suspendNextPlayerSummary()
        defer { blockingSource.resumePlayerSummary() }
        let router = DataSourceRouter(source: blockingSource, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.cold-load-settings.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let ctx = UKContext(session: session, navigator: navigator)
        let vc = UKPlayerProfileViewController(context: ctx, accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }

        // Cold load starts while Lead is hidden and pauses inside playerSummary().
        try await ukWait {
            blockingSource.isPlayerSummarySuspended
                && ukView("fst.player.loading", in: vc.view) != nil
        }

        // Enable Lead in Settings while still loading (settingsChanged returns early).
        UserDefaults.standard.set(true, forKey: "fst.settings.showLead")
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        try await Task.sleep(for: .milliseconds(50))

        // Release the cold load; adopting it must detect the instrument mismatch and refresh
        // ranking coverage so Lead's committed Global Rank tile enables.
        blockingSource.resumePlayerSummary()
        try await ukWait {
            guard let leadTile = ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) as? UKStatTileView else {
                return false
            }
            return leadTile.isEnabled && leadTile.isUserInteractionEnabled
        }
        vc.view.layoutIfNeeded()
        let leadTile = try #require(ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) as? UKStatTileView)
        let drumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        #expect(!leadTile.accessibilityTraits.contains(.notEnabled))
        #expect(!drumsTile.isEnabled)
        #expect(vc.quickLinks?.controller.sections.map(\.id) == ["instrument:Solo_Guitar", "instrument:Solo_Bass", "instrument:Solo_Drums", "instrument:Solo_Vocals"])
        _ = navigator
    }

    @Test func playerProfileBackgroundLoadStartedBeforeSettingsEnablePreservesUpdatedRankingCoverage() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let prevLead = UserDefaults.standard.object(forKey: "fst.settings.showLead")
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(false, forKey: "fst.settings.showLead")
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            if let prevLead { UserDefaults.standard.set(prevLead, forKey: "fst.settings.showLead") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.showLead") }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        let (rankRef, rank) = try ukMakePlayerRankingShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
                "offline-rankings": [rankRef.shardKey: rank],
            ]
        ))

        let blockingSource = UKBlockingOfflineReadSource(store.readStore)
        defer { blockingSource.resumePlayerSummary() }
        let router = DataSourceRouter(source: blockingSource, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.bg-load-settings.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let ctx = UKContext(session: session, navigator: navigator)
        let vc = UKPlayerProfileViewController(context: ctx, accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }

        // Initial cold summary finishes with Lead hidden.
        try await ukWait {
            ukView("fst.player.instrument.Solo_Drums", in: vc.view) != nil
                && ukView("fst.player.instrument.Solo_Guitar", in: vc.view) == nil
                && vc.loadCompletionCountForTesting >= 1
        }
        let completionsBeforeBg = vc.loadCompletionCountForTesting

        // Trigger a background summary load while Lead is still hidden, and pause it in flight.
        blockingSource.suspendNextPlayerSummary()
        session.bumpSyncRevisions([.offlineData])
        try await ukWait { blockingSource.isPlayerSummarySuspended }

        // Enable Lead in Settings while the background load is suspended; wait for settingsChanged's
        // coverage refresh to finish and enable Lead's Global Rank link BEFORE the background load returns.
        UserDefaults.standard.set(true, forKey: "fst.settings.showLead")
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        try await ukWait {
            guard let leadTile = ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) as? UKStatTileView else {
                return false
            }
            return leadTile.isEnabled && leadTile.isUserInteractionEnabled
        }

        // Release the older background load (which captured loadInstruments without Lead);
        // wait deterministically for controller adoption and confirm it does NOT overwrite newer coverage.
        blockingSource.resumePlayerSummary()
        try await ukWait { vc.loadCompletionCountForTesting > completionsBeforeBg }

        let leadTile = try #require(ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) as? UKStatTileView)
        let drumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        #expect(leadTile.isEnabled && leadTile.isUserInteractionEnabled)
        #expect(!leadTile.accessibilityTraits.contains(.notEnabled))
        #expect(!drumsTile.isEnabled)
        _ = navigator
    }

    @Test func playerProfileSummaryReconnect202PreservesSummaryAcrossSettingsAndOfflineRefresh() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let prevLead = UserDefaults.standard.object(forKey: "fst.settings.showLead")
        let prevFilter = UserDefaults.standard.object(forKey: "fst.settings.filterInvalidScores")
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: "fst.settings.showLead")
        UserDefaults.standard.set(false, forKey: "fst.settings.filterInvalidScores")
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            if let prevLead { UserDefaults.standard.set(prevLead, forKey: "fst.settings.showLead") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.showLead") }
            if let prevFilter { UserDefaults.standard.set(prevFilter, forKey: "fst.settings.filterInvalidScores") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.filterInvalidScores") }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        let (rankRef, rank) = try ukMakePlayerRankingShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
                "offline-rankings": [rankRef.shardKey: rank],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.returnPlayer202 = true
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.summary-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let ctx = UKContext(session: session, navigator: navigator)
        let vc = UKPlayerProfileViewController(context: ctx, accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }

        // Initial cold summary mounts offline.
        try await ukWait {
            ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) != nil
                && ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 1
        }
        let completionsBeforeReconnect = vc.loadCompletionCountForTesting

        // Reconnect online while server returns HTTP 202 (syncing). The background load must
        // preserve the coherent mounted summary without discarding its model OR enabling selection
        // from the synthetic summary placeholder.
        router.updateConnectivity(.online)
        try await ukWait {
            transport.requests.contains("/api/player/\(ukSamplePlayerId)")
                && vc.loadCompletionCountForTesting > completionsBeforeReconnect
        }
        vc.view.layoutIfNeeded()
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(ukView("fst.player.syncing", in: vc.view) == nil)
        let summaryNotice = try #require(ukView("fst.player.syncing-notice", in: vc.view))
        let summaryRetry = try #require(ukView("fst.player.syncing-notice.retry", in: summaryNotice) as? UIButton)
        #expect(summaryRetry.isEnabled)
        #expect(summaryNotice.accessibilityElements?.contains { ($0 as AnyObject) === summaryRetry } == true)
        let selectItem = try #require(ukSelectBarItem(in: vc))
        #expect(!selectItem.isEnabled)
        #expect(selectItem.accessibilityIdentifier == "fst.player.select.pending")
        selectItem.primaryAction?.performWithSender(selectItem, target: nil)
        #expect(session.selectedPlayer == nil)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(session.selectedPlayerScoreObservation == nil)
        #expect(session.playerLoadState == .none)

        // Session boundary itself must reject synthetic summary payloads even when called directly.
        let syntheticPayload = PlayerProfilePayload(
            profile: PlayerProfileResponse(accountId: ukSamplePlayerId, displayName: "Ana", scores: []),
            state: .available, publicationId: 123, observedPublicationId: 123, isSummaryPlaceholder: true
        )
        #expect(throws: FestivalAPIError.invalidPublication) {
            try session.selectPlayer(PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana"), from: syntheticPayload)
        }
        #expect(session.selectedPlayer == nil)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(session.playerLoadState == .none)

        let onlineDrumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        #expect(onlineDrumsTile.isEnabled && onlineDrumsTile.isUserInteractionEnabled)

        // A subsequent Settings change must update the retained summary in place rather than
        // promoting the synthetic empty payload into full-profile views.
        UserDefaults.standard.set(false, forKey: "fst.settings.showLead")
        UserDefaults.standard.set(true, forKey: "fst.settings.filterInvalidScores")
        NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        try await ukWait {
            ukView("fst.player.instrument.Solo_Guitar", in: vc.view) == nil
                && ukView("fst.player.offline-summary-note", in: vc.view) != nil
        }
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(ukView("fst.player.instrument-empty.Solo_Drums", in: vc.view) == nil)
        #expect(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil)

        // Dropping back offline and bumping `.offlineData` must keep the summary mounted and
        // re-gate uncommitted Drums links without synthetic promotion.
        router.updateConnectivity(.offline)
        session.bumpSyncRevisions([.offlineData])
        try await ukWait {
            guard let tile = ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView else {
                return false
            }
            return !tile.isEnabled && !tile.isUserInteractionEnabled
        }
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(ukView("fst.player.instrument-empty.Solo_Drums", in: vc.view) == nil)
        #expect(ukView("fst.player.syncing-notice", in: vc.view) == nil)
        _ = navigator
    }

    @Test func playerProfileCold202RecoversToCommittedSummaryWhenGoingOffline() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let prevLead = UserDefaults.standard.object(forKey: "fst.settings.showLead")
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: "fst.settings.showLead")
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            if let prevLead { UserDefaults.standard.set(prevLead, forKey: "fst.settings.showLead") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.showLead") }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        let (rankRef, rank) = try ukMakePlayerRankingShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
                "offline-rankings": [rankRef.shardKey: rank],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.returnPlayer202 = true
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.cold-202-summary.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let navigator = UKTestNavigator()
        let ctx = UKContext(session: session, navigator: navigator)
        let vc = UKPlayerProfileViewController(context: ctx, accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }

        // Cold online load receives HTTP 202 and mounts the syncing state.
        try await ukWait {
            ukView("fst.player.syncing", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 1
        }
        let completionsBeforeOffline = vc.loadCompletionCountForTesting

        // Dropping offline publishes only `.offlineData`; controller must recover from `.syncing`
        // to the committed offline summary instead of remaining on "Scores Are Syncing".
        router.updateConnectivity(.offline)
        try await ukWait {
            vc.loadCompletionCountForTesting > completionsBeforeOffline
                && ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) != nil
        }
        #expect(ukView("fst.player.syncing", in: vc.view) == nil)
        #expect(ukView("fst.player.error", in: vc.view) == nil)
        let leadTile = try #require(ukView("fst.player.stat.Solo_Guitar.global-rank", in: vc.view) as? UKStatTileView)
        let drumsTile = try #require(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) as? UKStatTileView)
        #expect(leadTile.isEnabled && leadTile.isUserInteractionEnabled)
        #expect(!drumsTile.isEnabled && !drumsTile.isUserInteractionEnabled)
        _ = navigator
    }

    @Test func playerProfileCold202TransitionsToOfflineUnavailableWhenNoSnapshotExists() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }

        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.returnPlayer202 = true
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.cold-202-empty.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let navigator = UKTestNavigator()
        let ctx = UKContext(session: session, navigator: navigator)
        let vc = UKPlayerProfileViewController(context: ctx, accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }

        // Cold online load receives HTTP 202 and mounts the syncing state.
        try await ukWait {
            ukView("fst.player.syncing", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 1
        }
        let completionsBeforeOffline = vc.loadCompletionCountForTesting

        // Dropping offline with no committed snapshot must replace `.syncing` with an offline error state.
        router.updateConnectivity(.offline)
        try await ukWait {
            vc.loadCompletionCountForTesting > completionsBeforeOffline
                && ukView("fst.player.error", in: vc.view) != nil
        }
        #expect(ukView("fst.player.syncing", in: vc.view) == nil)
        let completionsBeforeOnline = vc.loadCompletionCountForTesting

        // Returning online when the profile is ready recovers cleanly to the full profile.
        transport.returnPlayer202 = false
        router.updateConnectivity(.online)
        try await ukWait {
            vc.loadCompletionCountForTesting > completionsBeforeOnline
                && ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
        }
        #expect(ukView("fst.player.error", in: vc.view) == nil)
        #expect(ukView("fst.player.syncing", in: vc.view) == nil)
        _ = navigator
    }

    @Test func playerProfileDeferredSummaryPromotionSelectsValidatedFullPayload() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.deferred-select.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc, size: CGSize(width: 390, height: 600))
        defer { window.isHidden = true; window.rootViewController = nil }

        // Cold offline summary mounts with Select disabled.
        try await ukWait {
            ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 1
        }
        #expect(try !#require(ukSelectBarItem(in: vc)).isEnabled)
        let completionsBeforeReconnect = vc.loadCompletionCountForTesting

        // Begin dragging so visual summary-to-full promotion is deferred on reconnect.
        vc.scrollViewWillBeginDragging(vc.scrollView)
        router.updateConnectivity(.online)
        try await ukWait {
            transport.requests.contains("/api/player/\(ukSamplePlayerId)")
                && vc.loadCompletionCountForTesting > completionsBeforeReconnect
        }
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        let selectItem = try #require(ukSelectBarItem(in: vc))
        #expect(selectItem.isEnabled)
        #expect(selectItem.accessibilityIdentifier == "fst.player.select")

        // Activating Select while visual promotion is deferred must install the validated full
        // payload's score index (not the synthetic summary's empty score array).
        selectItem.primaryAction?.performWithSender(selectItem, target: nil)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerId)
        #expect(session.playerLoadState == .available)
        #expect(session.selectedPlayerScoreObservation == 123)
        #expect(!session.selectedPlayerScoreSourceIsLocal)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 99_900)
        #expect(session.selectedPlayerScores["song-1"]?[.drums]?.score == 98_000)
        #expect(session.selectedPlayerScores["song-2"]?[.lead]?.score == 95_000)
        #expect(session.selectedPlayerScores["song-2"]?[.drums]?.score == 92_000)
        _ = navigator
    }

    @Test func playerProfileDeferredFullUpgradeInvalidatedByNewer202() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.deferred-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc, size: CGSize(width: 390, height: 600))
        defer { window.isHidden = true; window.rootViewController = nil }

        // 1. Cold offline summary mounts with Select disabled.
        try await ukWait {
            ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 1
        }
        #expect(try !#require(ukSelectBarItem(in: vc)).isEnabled)
        let completionsBeforeReconnect = vc.loadCompletionCountForTesting

        // 2. Begin dragging so reconnect's full profile read is stored in pendingSummaryUpgrade.
        vc.scrollViewWillBeginDragging(vc.scrollView)
        router.updateConnectivity(.online)
        try await ukWait {
            transport.requests.contains("/api/player/\(ukSamplePlayerId)")
                && vc.loadCompletionCountForTesting > completionsBeforeReconnect
        }
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(try #require(ukSelectBarItem(in: vc)).isEnabled)
        let completionsBefore202 = vc.loadCompletionCountForTesting

        // 3. While still dragging, a newer background refresh returns HTTP 202.
        // The retained summary stays mounted, but the stale pending full upgrade must be
        // invalidated so Select disables and cannot install the earlier score index.
        transport.returnPlayer202 = true
        session.bumpSyncRevisions([.selectedPlayerScores])
        try await ukWait { vc.loadCompletionCountForTesting > completionsBefore202 }
        vc.view.layoutIfNeeded()

        #expect(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil)
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(ukView("fst.player.syncing", in: vc.view) == nil)
        let selectAfter202 = try #require(ukSelectBarItem(in: vc))
        #expect(!selectAfter202.isEnabled)
        #expect(selectAfter202.accessibilityIdentifier == "fst.player.select.pending")
        selectAfter202.primaryAction?.performWithSender(selectAfter202, target: nil)
        #expect(session.selectedPlayer == nil)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(session.selectedPlayerScoreObservation == nil)
        #expect(session.playerLoadState == .none)

        // 4. Settling scroll must NOT visually promote the invalidated earlier full payload.
        vc.scrollViewDidEndDragging(vc.scrollView, willDecelerate: false)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil)
        #expect(try !#require(ukSelectBarItem(in: vc)).isEnabled)
        _ = navigator
    }

    @Test func playerProfileLocalSelectedPackCannotSelectAfterSwitchingToAnotherPlayer() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let prevLead = UserDefaults.standard.object(forKey: "fst.settings.showLead")
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: "fst.settings.showLead")
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            if let prevLead { UserDefaults.standard.set(prevLead, forKey: "fst.settings.showLead") }
            else { UserDefaults.standard.removeObject(forKey: "fst.settings.showLead") }
            NotificationCenter.default.post(name: UKSettings.didChange, object: nil)
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0))],
            shards: ["offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) })]
        ))
        let pScoresJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.scores","pub":123,"dirEpoch":null,"cols":{
            "songId":["song-1"],"instrument":[0],"apiOrd":[0],"score":[77700],"accuracy":[990000],"fl":[35],
            "season":[1],"rank":[5],"totalEntries":[50],"percentile":[0.90],"endTime":[null],"lastPlayedAt":[null],
            "minLeeway":[0.0],"validScores":["[{\\"acc\\":990,\\"sc\\":77700,\\"fc\\":true,\\"ml\\":0.0}]"],"isValid":[1],"validScore":[77700],
            "validAccuracy":[990000],"validIsFc":[1],"validStars":[5],"validRank":[5],"validTotalEntries":[50],"validLastPlayedAt":[null]
        }}
        """.utf8)
        let pScoresSha = SHA256.hash(data: pScoresJSON).map { String(format: "%02x", $0) }.joined()
        let pScoresRef = OfflineShardRef(shardKey: "p.scores", sha256: pScoresSha, wireBytes: pScoresJSON.count, rawBytes: pScoresJSON.count, rows: 1)
        let pScoresShard = try OfflineShardCodec.decode(pScoresJSON, ref: pScoresRef, domain: "offline-subjects", dirEpoch: nil)
        let (pRankingsRef, pRankingsShard) = try ukMakeSubjectDocShard(artifactKey: "p.rankings", scopedJSON: "{}")
        let (pHistoryRef, pHistoryShard) = try ukMakeSubjectDocShard(artifactKey: "p.rank_history", scopedJSON: "{}")
        let (pBandsRef, pBandsShard) = try ukMakeSubjectDocShard(artifactKey: "p.bands", scopedJSON: #"{"bands":[],"total":0}"#)
        let subjectKey = "p:\(ukSamplePlayerId)"
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "s1.123", publicationId: 123, dirEpoch: nil, shards: [pScoresRef, pRankingsRef, pHistoryRef, pBandsRef])],
            shards: [subjectKey: ["p.scores": pScoresShard, "p.rankings": pRankingsShard, "p.rank_history": pHistoryShard, "p.bands": pBandsShard]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.local-pack-select.\(UUID().uuidString)"))
        let anaIdentity = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana"))
        let session = FestivalSession(
            factory: { api },
            songsStore: songsStore,
            dataRouter: router,
            selectionStorage: defaults,
            debugSelectedPlayer: anaIdentity
        )
        router.updateConnectivity(.offline)

        // Capture a locally sourced viewPlayer read while Ana is selected offline.
        let localAnaPayload = try await session.viewPlayer(accountId: ukSamplePlayerId)
        #expect(localAnaPayload.isLocal)
        #expect(!localAnaPayload.isSelectionEligible)
        #expect(localAnaPayload.observedPublicationId == 123)
        #expect(transport.requests.isEmpty)

        // Mount Ana's profile controller while offline so it displays the locally sourced pack.
        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 1
        }
        #expect(transport.requests.isEmpty)

        // Reconnect and switch selected profile to Ben using a response-proven live read.
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        let liveBenPayload = try await session.viewPlayer(accountId: ukSamplePlayerIdB)
        #expect(!liveBenPayload.isLocal)
        #expect(liveBenPayload.isSelectionEligible)
        try session.selectPlayer(PlayerSearchResult(accountId: ukSamplePlayerIdB, displayName: "Ben"), from: liveBenPayload)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.selectedPlayerScoreObservation == 123)
        #expect(!session.selectedPlayerScoreSourceIsLocal)
        let benLeadScore = try #require(session.selectedPlayerScores["song-1"]?[.lead]?.score)

        // Ana's retained local profile must keep Switch disabled and never select from local data.
        try await ukWait {
            guard let item = ukSelectBarItem(in: vc) else { return false }
            return !item.isEnabled && item.accessibilityIdentifier == "fst.player.select.pending"
        }
        let switchItem = try #require(ukSelectBarItem(in: vc))
        switchItem.primaryAction?.performWithSender(switchItem, target: nil)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == benLeadScore)
        #expect(!session.selectedPlayerScoreSourceIsLocal)

        // Session boundary must also reject selecting Ana from the locally sourced payload.
        #expect(throws: FestivalAPIError.invalidPublication) {
            try session.selectPlayer(PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana"), from: localAnaPayload)
        }
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == benLeadScore)
        #expect(session.selectedPlayerScoreObservation == 123)
        #expect(!session.selectedPlayerScoreSourceIsLocal)
        #expect(session.playerLoadState == .available)
        _ = navigator
    }

    @Test func playerProfileMountedFullProfilePausedByBackground202AndRecoversOn200() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.full-bg-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let navigator = UKTestNavigator()
        let shell = UKShellState()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator).with { $0.shell = shell },
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc)
        defer { window.isHidden = true; window.rootViewController = nil }

        // 1. Mount full profile online; Select is enabled.
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 1
        }
        let initialSelect = try #require(ukSelectBarItem(in: vc))
        #expect(initialSelect.isEnabled)
        #expect(initialSelect.accessibilityIdentifier == "fst.player.select")
        let completionsBefore202 = vc.loadCompletionCountForTesting

        // 2. Background refresh returns HTTP 202: keep coherent content mounted, but pause selection.
        transport.returnPlayer202 = true
        session.bumpSyncRevisions([.selectedPlayerScores])
        try await ukWait { vc.loadCompletionCountForTesting > completionsBefore202 }
        vc.view.layoutIfNeeded()

        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil)
        #expect(ukView("fst.player.syncing", in: vc.view) == nil)
        let notice = try #require(ukView("fst.player.syncing-notice", in: vc.view))
        let noticeTitle = try #require(ukView("fst.player.syncing-notice.title", in: notice) as? UILabel)
        let noticeMessage = try #require(ukView("fst.player.syncing-notice.message", in: notice) as? UILabel)
        let retryButton = try #require(ukView("fst.player.syncing-notice.retry", in: notice) as? UIButton)
        #expect(noticeTitle.text == "Scores Are Syncing")
        #expect(noticeMessage.text?.contains("Ana") == true)
        #expect(noticeMessage.text?.contains("still syncing") == true)
        #expect(retryButton.isEnabled)
        #expect(notice.accessibilityElements?.contains { ($0 as AnyObject) === retryButton } == true)
        #expect(retryButton.bounds.width >= 44 && retryButton.bounds.height >= 44)
        let pausedSelect = try #require(ukSelectBarItem(in: vc))
        #expect(!pausedSelect.isEnabled)
        #expect(pausedSelect.accessibilityIdentifier == "fst.player.select.pending")
        pausedSelect.primaryAction?.performWithSender(pausedSelect, target: nil)
        #expect(session.selectedPlayer == nil)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(session.selectedPlayerScoreObservation == nil)
        #expect(session.playerLoadState == .none)

        // Vertical rail layout must keep the disabled Select action visible
        // instead of omitting it while paused by HTTP 202.
        shell.layout = DeviceLayout.resolve(LayoutSignals(
            size: CGSize(width: 951, height: 669), widthClass: .regular,
            verticalBarEdge: .trailing, hinge: .fullyOpen
        ))
        try await ukWait {
            ukSelectBarItem(in: vc)?.accessibilityIdentifier == "fst.player.select.rail"
        }
        let railSelect = try #require(ukSelectBarItem(in: vc))
        #expect(!railSelect.isEnabled)
        shell.layout = nil
        try await ukWait {
            ukSelectBarItem(in: vc)?.accessibilityIdentifier == "fst.player.select.pending"
        }

        // 3. User-initiated Retry button recovers to validated 200 without any external sync bump.
        let completionsBefore200 = vc.loadCompletionCountForTesting
        let requestsBeforeRetry = transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count
        transport.returnPlayer202 = false
        let liveRetry = try #require(ukView("fst.player.syncing-notice.retry", in: vc.view) as? UIButton)
        liveRetry.sendActions(for: .primaryActionTriggered)
        try await ukWait { vc.loadCompletionCountForTesting > completionsBefore200 }
        vc.view.layoutIfNeeded()

        #expect(transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count == requestsBeforeRetry + 1)
        #expect(ukView("fst.player.syncing-notice", in: vc.view) == nil)
        let recoveredSelect = try #require(ukSelectBarItem(in: vc))
        #expect(recoveredSelect.isEnabled)
        #expect(recoveredSelect.accessibilityIdentifier == "fst.player.select")
        recoveredSelect.primaryAction?.performWithSender(recoveredSelect, target: nil)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerId)
        #expect(session.playerLoadState == .available)
        #expect(session.selectedPlayerScoreObservation == 123)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 99_900)
        _ = navigator
    }

    @Test func playerProfileSelectedPlayerBackground202PropagatesSyncingToSessionAndSongsAndRecoversOnRetry() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.selected-bg-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // 1. Select Ana from a live response-proven read on publication 123.
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let initialAna = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: initialAna)
        #expect(session.playerLoadState == .available)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 99_900)

        // 2. Mount both Ana's profile and UKSongsViewController (sharing the session).
        let navigator = UKTestNavigator()
        let profileVC = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let songsVC = UKSongsViewController(context: UKContext(session: session, navigator: navigator))
        let profileWindow = ukMount(profileVC)
        let songsWindow = ukMount(songsVC)
        defer {
            songsVC.cancelTasks()
            profileWindow.isHidden = true
            profileWindow.rootViewController = nil
            songsWindow.isHidden = true
            songsWindow.rootViewController = nil
        }

        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: profileVC.view) != nil
                && profileVC.loadCompletionCountForTesting >= 1
                && songsVC.state.isLoaded
        }
        profileVC.view.layoutIfNeeded()
        songsVC.view.layoutIfNeeded()

        let initialPlayedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect(initialPlayedTile.isUserInteractionEnabled)
        #expect(initialPlayedTile.accessibilityTraits.contains(.button))
        #expect(!songsVC.disclosures.contains {
            if case let .freshness(_, _, id) = $0 { return id == "fst.songs.profile-status" }
            return false
        })
        let songsPayload = try #require(session.committedCatalogPayload)
        let initialPipeline = SongsPipeline(
            session: session, payload: songsPayload, settings: SongsSettings(),
            instrument: .lead, visibleInstruments: Set(Instrument.allCases)
        )
        #expect(initialPipeline.scoreFilterAvailable)

        // 3. Background refresh of Ana's selected profile receives HTTP 202:
        //    - keeps coherent profile UI mounted with inline syncing notice + Retry
        //    - propagates `.syncing` and clears stale selectedPlayerScores in FestivalSession
        //    - disables score-dependent profile links while keeping Global Rank + Deselect active
        //    - updates Songs to stop showing old scores/filters and show syncing status
        //    - does NOT trigger a self-reload loop.
        let completionsBefore202 = profileVC.loadCompletionCountForTesting
        let requestsBefore202 = transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count
        transport.returnPlayer202 = true
        session.bumpSyncRevisions([.publication])
        try await ukWait {
            profileVC.loadCompletionCountForTesting > completionsBefore202
                && session.playerLoadState == .syncing
                && songsVC.disclosures.contains {
                    if case let .freshness(_, _, id) = $0 { return id == "fst.songs.profile-status" }
                    return false
                }
        }
        try await Task.sleep(for: .milliseconds(80))
        profileVC.view.layoutIfNeeded()
        songsVC.view.layoutIfNeeded()

        #expect(transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count == requestsBefore202 + 1)
        #expect(profileVC.loadCompletionCountForTesting == completionsBefore202 + 1)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerId)
        #expect(session.playerLoadState == .syncing)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(session.selectedPlayerScoreObservation == nil)
        #expect(ukView("fst.player.syncing", in: profileVC.view) == nil)
        #expect(ukView("fst.player.syncing-notice", in: profileVC.view) != nil)
        let pausedPlayedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        let globalRankTile = try #require(ukView("fst.player.stat.Solo_Guitar.global-rank", in: profileVC.view) as? UKStatTileView)
        #expect(!pausedPlayedTile.isUserInteractionEnabled)
        #expect(!pausedPlayedTile.accessibilityTraits.contains(.button))
        #expect(globalRankTile.isUserInteractionEnabled)
        let syncingPipeline = SongsPipeline(
            session: session, payload: songsPayload, settings: SongsSettings(),
            instrument: .lead, visibleInstruments: Set(Instrument.allCases)
        )
        #expect(!syncingPipeline.scoreFilterAvailable)

        // 4. User-initiated Retry recovers both the profile and Songs without any external bump or reload loop.
        let completionsBeforeRetry = profileVC.loadCompletionCountForTesting
        let requestsBeforeRetry = transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count
        transport.returnPlayer202 = false
        let retryButton = try #require(ukView("fst.player.syncing-notice.retry", in: profileVC.view) as? UIButton)
        #expect(retryButton.isEnabled)
        #expect(retryButton.bounds.width >= 44 && retryButton.bounds.height >= 44)
        retryButton.sendActions(for: .primaryActionTriggered)
        try await ukWait {
            profileVC.loadCompletionCountForTesting > completionsBeforeRetry
                && session.playerLoadState == .available
                && ukView("fst.player.syncing-notice", in: profileVC.view) == nil
                && !songsVC.disclosures.contains {
                    if case let .freshness(_, _, id) = $0 { return id == "fst.songs.profile-status" }
                    return false
                }
        }
        try await Task.sleep(for: .milliseconds(80))
        profileVC.view.layoutIfNeeded()

        #expect(transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count == requestsBeforeRetry + 1)
        #expect(profileVC.loadCompletionCountForTesting == completionsBeforeRetry + 1)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 99_900)
        #expect(session.selectedPlayerScoreObservation == 123)
        let recoveredPlayedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect(recoveredPlayedTile.isUserInteractionEnabled)
        #expect(recoveredPlayedTile.accessibilityTraits.contains(.button))
        let recoveredPipeline = SongsPipeline(
            session: session, payload: songsPayload, settings: SongsSettings(),
            instrument: .lead, visibleInstruments: Set(Instrument.allCases)
        )
        #expect(recoveredPipeline.scoreFilterAvailable)

        // 5. Stale out-of-order 202 read started before switching to Ben must NOT clobber Ben's live scores.
        transport.suspendNextPlayerProfile()
        let staleAnaRead = Task { try await session.viewPlayer(accountId: ukSamplePlayerId) }
        try await ukWait { transport.isPlayerProfileSuspended }
        let benResult = PlayerSearchResult(accountId: ukSamplePlayerIdB, displayName: "Ben")
        let benPayload = try await session.viewPlayer(benResult)
        try session.selectPlayer(benResult, from: benPayload)
        let benLeadScore = try #require(session.selectedPlayerScores["song-1"]?[.lead]?.score)
        transport.resumeSuspendedPlayerProfile(returning: HTTPResult(
            status: 202,
            data: Data("""
            {"accountId":"\(ukSamplePlayerId)","displayName":"Ana","totalScores":0,"scores":[],"status":"syncing","notYetPublished":true}
            """.utf8),
            headers: ["Content-Type": "application/json", "X-FST-Publication-Id": "123"]
        ))
        let stalePayload = try await staleAnaRead.value
        #expect(stalePayload.state == .syncing)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.playerLoadState == .available)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == benLeadScore)
        _ = navigator
    }

    @Test func selectedPlayerRefresh200AndFailureAfterNewerProfile202CannotOverwriteSyncing() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.refresh-after-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // 1. Select Ana with available scores and mount Songs.
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let initialPayload = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: initialPayload)
        let navigator = UKTestNavigator()
        let songsVC = UKSongsViewController(context: UKContext(session: session, navigator: navigator))
        let songsWindow = ukMount(songsVC)
        defer { songsWindow.isHidden = true; songsWindow.rootViewController = nil }

        try await ukWait {
            session.committedCatalogPayload != nil && session.playerLoadState == .available
        }
        let songsPayload = try #require(session.committedCatalogPayload)
        let hasProfileStatus: () -> Bool = {
            songsVC.disclosures.contains {
                if case let .freshness(_, _, id) = $0 { return id == "fst.songs.profile-status" }
                return false
            }
        }
        #expect(!hasProfileStatus())

        // 2. Part A (200-after-202): hold an earlier refreshSelectedPlayer() HTTP 200,
        //    complete a later live viewPlayer(accountId:) HTTP 202, then release the old 200.
        transport.suspendNextPlayerProfile()
        let staleRefresh200Task = Task { await session.refreshSelectedPlayer() }
        try await ukWait { transport.isPlayerProfileSuspended }

        transport.returnPlayer202 = true
        let newer202 = try await session.viewPlayer(accountId: ukSamplePlayerId)
        #expect(newer202.state == .syncing)
        try await ukWait { session.playerLoadState == .syncing && hasProfileStatus() }
        let revAfterFirst202 = session.selectedPlayerScoresSyncRevision
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(session.selectedPlayerScoreObservation == nil)
        #expect(!SongsPipeline(
            session: session, payload: songsPayload, settings: SongsSettings(),
            instrument: .lead, visibleInstruments: Set(Instrument.allCases)
        ).scoreFilterAvailable)

        transport.resumeSuspendedPlayerProfile(returning: ukOKJSON(ukSamplePlayerProfileJSON))
        await staleRefresh200Task.value
        try await Task.sleep(for: .milliseconds(50))

        #expect(session.playerLoadState == .syncing)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(session.selectedPlayerScoreObservation == nil)
        #expect(session.selectedPlayerScoresSyncRevision == revAfterFirst202)
        #expect(hasProfileStatus())
        #expect(!SongsPipeline(
            session: session, payload: songsPayload, settings: SongsSettings(),
            instrument: .lead, visibleInstruments: Set(Instrument.allCases)
        ).scoreFilterAvailable)

        // 3. Recover to available scores before testing failure-after-202.
        transport.returnPlayer202 = false
        let recoveredPayload = try await session.viewPlayer(accountId: ukSamplePlayerId)
        #expect(recoveredPayload.state == .available)
        try await ukWait { session.playerLoadState == .available && !hasProfileStatus() }
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 99_900)

        // 4. Part B (failure-after-202): hold an earlier refreshSelectedPlayer() failure,
        //    complete a later live viewPlayer(accountId:) HTTP 202, then release the old failure.
        transport.suspendNextPlayerProfile()
        let staleRefreshFailTask = Task { await session.refreshSelectedPlayer() }
        try await ukWait { transport.isPlayerProfileSuspended }

        transport.returnPlayer202 = true
        let second202 = try await session.viewPlayer(accountId: ukSamplePlayerId)
        #expect(second202.state == .syncing)
        try await ukWait { session.playerLoadState == .syncing && hasProfileStatus() }
        let revAfterSecond202 = session.selectedPlayerScoresSyncRevision

        transport.resumeSuspendedPlayerProfile(throwing: URLError(.timedOut))
        await staleRefreshFailTask.value
        try await Task.sleep(for: .milliseconds(50))

        #expect(session.playerLoadState == .syncing)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(session.selectedPlayerScoreObservation == nil)
        #expect(session.selectedPlayerScoresSyncRevision == revAfterSecond202)
        #expect(hasProfileStatus())
        #expect(!SongsPipeline(
            session: session, payload: songsPayload, settings: SongsSettings(),
            instrument: .lead, visibleInstruments: Set(Instrument.allCases)
        ).scoreFilterAvailable)
        _ = navigator
    }

    @Test func selectedProfileMountedStale200AfterNewer202AndFailingFollowUpKeepsSyncingNoticeAndPausedLinks() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.stale-200-after-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // 1. Select Ana and mount Ana's Profile page.
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let initialPayload = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: initialPayload)
        let navigator = UKTestNavigator()
        let profileVC = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(profileVC)
        defer { window.isHidden = true; window.rootViewController = nil }

        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: profileVC.view) != nil
                && profileVC.loadCompletionCountForTesting >= 1
        }
        profileVC.view.layoutIfNeeded()
        #expect(ukView("fst.player.syncing-notice", in: profileVC.view) == nil)
        let initialPlayedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect(initialPlayedTile.isUserInteractionEnabled)
        #expect(initialPlayedTile.accessibilityTraits.contains(.button))

        // 2. Start a Profile background refresh whose HTTP 200 is held.
        let completionsBeforeRace = profileVC.loadCompletionCountForTesting
        transport.suspendNextPlayerProfile()
        session.bumpSyncRevisions([.publication])
        try await ukWait { transport.isPlayerProfileSuspended }

        // 3. While Profile's older 200 is held, a newer selected-player refresh returns HTTP 202.
        transport.returnPlayer202 = true
        await session.refreshSelectedPlayer()
        #expect(session.playerLoadState == .syncing)
        #expect(session.selectedPlayerScores.isEmpty)

        // 4. Configure the follow-up background read (queued for when the old load finishes)
        //    to FAIL, then release the held older HTTP 200.
        transport.returnPlayer202 = false
        transport.failPlayerProfile = true
        let requestsBeforeRelease = transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count
        transport.resumeSuspendedPlayerProfile(returning: ukOKJSON(ukSamplePlayerProfileJSON))

        // Wait for both the superseded old load and the failing follow-up read to finish.
        try await ukWait {
            profileVC.loadCompletionCountForTesting >= completionsBeforeRace + 2
                && transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count >= requestsBeforeRelease + 1
        }
        try await Task.sleep(for: .milliseconds(60))
        profileVC.view.layoutIfNeeded()

        // 5. Neither the superseded 200 nor the failing follow-up may clear the syncing notice
        //    or re-enable score-dependent links.
        #expect(session.playerLoadState == .syncing)
        #expect(session.selectedPlayerScores.isEmpty)
        let notice = try #require(ukView("fst.player.syncing-notice", in: profileVC.view))
        let retryButton = try #require(ukView("fst.player.syncing-notice.retry", in: notice) as? UIButton)
        #expect(retryButton.isEnabled)
        #expect(notice.accessibilityElements?.contains { ($0 as AnyObject) === retryButton } == true)
        #expect(retryButton.bounds.width >= 44 && retryButton.bounds.height >= 44)
        let pausedPlayedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        let globalRankTile = try #require(ukView("fst.player.stat.Solo_Guitar.global-rank", in: profileVC.view) as? UKStatTileView)
        #expect(!pausedPlayedTile.isUserInteractionEnabled)
        #expect(!pausedPlayedTile.accessibilityTraits.contains(.button))
        #expect(globalRankTile.isUserInteractionEnabled)
        pausedPlayedTile.sendActions(for: .touchUpInside)
        #expect(navigator.pushed.isEmpty)

        // 6. User-initiated Retry recovers cleanly once the service returns HTTP 200.
        let completionsBeforeRetry = profileVC.loadCompletionCountForTesting
        transport.failPlayerProfile = false
        retryButton.sendActions(for: .primaryActionTriggered)
        try await ukWait {
            profileVC.loadCompletionCountForTesting > completionsBeforeRetry
                && session.playerLoadState == .available
                && ukView("fst.player.syncing-notice", in: profileVC.view) == nil
        }
        profileVC.view.layoutIfNeeded()
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 99_900)
        let recoveredPlayedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect(recoveredPlayedTile.isUserInteractionEnabled)
        #expect(recoveredPlayedTile.accessibilityTraits.contains(.button))
    }

    @Test func selectedProfileHeldExtraAfterNewer202AndLoadingFailureKeepsSyncingNoticeAndPausedLinks() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.held-extra-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // 1. Select Ana and mount Ana's Profile page.
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let initialPayload = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: initialPayload)
        let navigator = UKTestNavigator()
        let profileVC = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(profileVC)
        defer { window.isHidden = true; window.rootViewController = nil }

        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: profileVC.view) != nil
                && profileVC.loadCompletionCountForTesting >= 1
        }
        profileVC.view.layoutIfNeeded()
        #expect(ukView("fst.player.syncing-notice", in: profileVC.view) == nil)

        // 2. Start a background Profile load whose HTTP 200 completes, but hold its
        //    Solo_Guitar rank-history extra request.
        let completionsBeforeRace = profileVC.loadCompletionCountForTesting
        transport.suspendNextPlayerExtra()
        session.bumpSyncRevisions([.publication])
        try await ukWait { transport.isPlayerExtraSuspended }

        // 3. While the extra is held, complete a newer refreshSelectedPlayer() HTTP 202.
        transport.returnPlayer202 = true
        await session.refreshSelectedPlayer()
        #expect(session.playerLoadState == .syncing)
        #expect(session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores.isEmpty)

        // 4. Start another refreshSelectedPlayer() that moves session.playerLoadState to
        //    .loading while held, then release the older Profile load's extra.
        transport.returnPlayer202 = false
        transport.suspendNextPlayerProfile()
        let failingRefreshTask = Task { await session.refreshSelectedPlayer() }
        try await ukWait { transport.isPlayerProfileSuspended }
        #expect(session.playerLoadState == .loading)
        #expect(session.selectedPlayerSyncingPaused)

        // Configure automatic follow-up Profile read to FAIL once the held extra completes.
        transport.failPlayerProfile = true
        let requestsBeforeRelease = transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count
        transport.resumeSuspendedPlayerExtra()

        // Wait for the superseded load to finish AND fail the in-flight refreshSelectedPlayer().
        try await ukWait { profileVC.loadCompletionCountForTesting >= completionsBeforeRace + 1 }
        transport.resumeSuspendedPlayerProfile(throwing: URLError(.timedOut))
        await failingRefreshTask.value
        try await ukWait {
            profileVC.loadCompletionCountForTesting >= completionsBeforeRace + 2
                && transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count >= requestsBeforeRelease + 1
        }
        try await Task.sleep(for: .milliseconds(60))
        profileVC.view.layoutIfNeeded()

        // 5. Even after .syncing -> .loading -> .failed and a failing Profile follow-up,
        //    the superseded older load must NOT have cleared the syncing notice or re-enabled
        //    score-dependent links.
        guard case .failed = session.playerLoadState else {
            Issue.record("Expected failed playerLoadState after failing retry, got \(session.playerLoadState)")
            return
        }
        #expect(session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores.isEmpty)
        let notice = try #require(ukView("fst.player.syncing-notice", in: profileVC.view))
        let retryButton = try #require(ukView("fst.player.syncing-notice.retry", in: notice) as? UIButton)
        #expect(retryButton.isEnabled)
        #expect(notice.accessibilityElements?.contains { ($0 as AnyObject) === retryButton } == true)
        #expect(retryButton.bounds.width >= 44 && retryButton.bounds.height >= 44)
        let pausedPlayedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        let globalRankTile = try #require(ukView("fst.player.stat.Solo_Guitar.global-rank", in: profileVC.view) as? UKStatTileView)
        #expect(!pausedPlayedTile.isUserInteractionEnabled)
        #expect(!pausedPlayedTile.accessibilityTraits.contains(.button))
        #expect(globalRankTile.isUserInteractionEnabled)
        pausedPlayedTile.sendActions(for: .touchUpInside)
        #expect(navigator.pushed.isEmpty)

        // 6. User-initiated Retry recovers cleanly once the service returns HTTP 200.
        let completionsBeforeRetry = profileVC.loadCompletionCountForTesting
        transport.failPlayerProfile = false
        retryButton.sendActions(for: .primaryActionTriggered)
        try await ukWait {
            profileVC.loadCompletionCountForTesting > completionsBeforeRetry
                && session.playerLoadState == .available
                && !session.selectedPlayerSyncingPaused
                && ukView("fst.player.syncing-notice", in: profileVC.view) == nil
        }
        profileVC.view.layoutIfNeeded()
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 99_900)
        let recoveredPlayedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect(recoveredPlayedTile.isUserInteractionEnabled)
        #expect(recoveredPlayedTile.accessibilityTraits.contains(.button))
    }

    @Test func selectedProfileHeldExtraSupersededByNewer200AndFailingFollowUpDoesNotAdoptStaleData() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.held-extra-newer-200.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // 1. Part A (mounted coherent V2): select Ana at V2 (6 scores) and mount Profile.
        transport.playerProfileVersion = 2
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let initialV2 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: initialV2)
        let navigator = UKTestNavigator()
        let profileVC = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(profileVC)
        defer { window.isHidden = true; window.rootViewController = nil }

        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: profileVC.view) != nil
                && profileVC.loadCompletionCountForTesting >= 1
        }
        profileVC.view.layoutIfNeeded()
        let v2Tile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        let v2ValueLabel = try #require(v2Tile.accessibilityValue ?? v2Tile.accessibilityLabel)
        #expect(v2ValueLabel == "3")

        // 2. Start a background Profile load that returns older V1 (2 unique songs) and holds its extra.
        let completionsBeforeRace = profileVC.loadCompletionCountForTesting
        transport.playerProfileVersion = 1
        transport.suspendNextPlayerExtra()
        session.bumpSyncRevisions([.publication])
        try await ukWait { transport.isPlayerExtraSuspended }

        // 3. While V1's extra is held, a newer selected-player refresh commits V2 (3 unique songs).
        transport.playerProfileVersion = 2
        await session.refreshSelectedPlayer()
        #expect(session.playerLoadState == .available)
        #expect(session.selectedPlayerScores["song-3"]?[.lead]?.score == 96_000)

        // 4. Configure follow-up Profile reload to FAIL, then release V1's held extra.
        transport.failPlayerProfile = true
        let requestsBeforeRelease = transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count
        transport.resumeSuspendedPlayerExtra()
        try await ukWait {
            profileVC.loadCompletionCountForTesting >= completionsBeforeRace + 2
                && transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count >= requestsBeforeRelease + 1
        }
        try await Task.sleep(for: .milliseconds(60))
        profileVC.view.layoutIfNeeded()

        // 5. Mounted Profile must retain V2 (3 songs) and never regress to superseded V1 (2 songs).
        let afterTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        let afterValueLabel = try #require(afterTile.accessibilityValue ?? afterTile.accessibilityLabel)
        #expect(afterValueLabel == "3")
        #expect(session.selectedPlayerScores["song-3"]?[.lead]?.score == 96_000)

        // 6. Part B (initial mount): stale V1 load held in extra, superseded by newer V2 +
        //    failing follow-up must NOT render stale V1.
        transport.failPlayerProfile = false
        transport.playerProfileVersion = 1
        transport.suspendNextPlayerExtra()
        let freshVC = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let freshWindow = ukMount(freshVC)
        defer { freshWindow.isHidden = true; freshWindow.rootViewController = nil }
        try await ukWait { transport.isPlayerExtraSuspended }

        transport.playerProfileVersion = 2
        await session.refreshSelectedPlayer()
        #expect(session.selectedPlayerScores["song-3"]?[.lead]?.score == 96_000)

        transport.failPlayerProfile = true
        transport.resumeSuspendedPlayerExtra()
        try await ukWait { freshVC.loadCompletionCountForTesting >= 2 }
        try await Task.sleep(for: .milliseconds(60))
        freshVC.view.layoutIfNeeded()

        #expect(ukView("fst.player.stat.overview.songs-played", in: freshVC.view) == nil)
        #expect(session.selectedPlayerScores["song-3"]?[.lead]?.score == 96_000)
        _ = navigator
    }

    @Test func partialPlayerPackHttp202PauseSurvivesSongsRetryAndOfflineFallbackUntilLive200() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0))],
            shards: ["offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) })]
        ))
        // Seed a partial selected-player pack with ONLY `p.scores` at pub 123 so Songs routes local while Profile routes live.
        let pScoresJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.scores","pub":123,"dirEpoch":null,"cols":{
            "songId":["song-1"],"instrument":[0],"apiOrd":[0],"score":[77700],"accuracy":[990000],"fl":[35],
            "season":[1],"rank":[5],"totalEntries":[50],"percentile":[0.90],"endTime":[null],"lastPlayedAt":[null],
            "minLeeway":[0.0],"validScores":["[{\\"acc\\":990,\\"sc\\":77700,\\"fc\\":true,\\"ml\\":0.0}]"],"isValid":[1],"validScore":[77700],
            "validAccuracy":[990000],"validIsFc":[1],"validStars":[5],"validRank":[5],"validTotalEntries":[50],"validLastPlayedAt":[null]
        }}
        """.utf8)
        let pScoresSha = SHA256.hash(data: pScoresJSON).map { String(format: "%02x", $0) }.joined()
        let pScoresRef = OfflineShardRef(shardKey: "p.scores", sha256: pScoresSha, wireBytes: pScoresJSON.count, rawBytes: pScoresJSON.count, rows: 1)
        let pScoresShard = try OfflineShardCodec.decode(pScoresJSON, ref: pScoresRef, domain: "offline-subjects", dirEpoch: nil)
        let subjectKey = "p:\(ukSamplePlayerId)"
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "s1.123", publicationId: 123, dirEpoch: nil, shards: [pScoresRef])],
            shards: [subjectKey: ["p.scores": pScoresShard]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.partial-pack-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // 1. Select Ana from live V1 and mount Profile.
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let initialPayload = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: initialPayload)
        let navigator = UKTestNavigator()
        let profileVC = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(profileVC)
        defer { window.isHidden = true; window.rootViewController = nil }

        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: profileVC.view) != nil
                && profileVC.loadCompletionCountForTesting >= 1
        }

        // 2. Profile refresh returns HTTP 202 (partial pack routes Profile live) -> enters syncing pause.
        let completionsBefore202 = profileVC.loadCompletionCountForTesting
        transport.returnPlayer202 = true
        session.bumpSyncRevisions([.publication])
        try await ukWait {
            profileVC.loadCompletionCountForTesting > completionsBefore202
                && session.selectedPlayerSyncingPaused
                && session.playerLoadState == .syncing
        }
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(!session.hasCurrentPlayerScores(forCatalogue: 123))
        let pausedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect(!pausedTile.isUserInteractionEnabled)

        // 3. Songs Retry online while server still returns 202: must hit live (NOT local p.scores) and remain paused.
        let reqsBeforeRetry = transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count
        await session.refreshSelectedPlayer()
        #expect(transport.requests.filter { $0 == "/api/player/\(ukSamplePlayerId)" }.count == reqsBeforeRetry + 1)
        #expect(session.playerLoadState == .syncing)
        #expect(session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(!session.hasCurrentPlayerScores(forCatalogue: 123))

        // 4. Songs Retry online when live transport fails: must NOT fall back to local p.scores.
        transport.failPlayerProfile = true
        await session.refreshSelectedPlayer()
        #expect(session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(!session.hasCurrentPlayerScores(forCatalogue: 123))
        profileVC.view.layoutIfNeeded()
        #expect(!pausedTile.isUserInteractionEnabled)

        // 5. Songs Retry while offline: must stay `.syncing` paused and NOT resurrect local p.scores.
        router.updateConnectivity(.offline)
        await session.refreshSelectedPlayer()
        #expect(session.playerLoadState == .syncing)
        #expect(session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(!session.hasCurrentPlayerScores(forCatalogue: 123))

        // 6. Live HTTP 200 recovery clears the pause and restores scores and Profile links.
        let completionsBefore200 = profileVC.loadCompletionCountForTesting
        transport.returnPlayer202 = false
        transport.failPlayerProfile = false
        transport.playerProfileVersion = 2
        router.updateConnectivity(.online)
        await session.refreshSelectedPlayer()
        try await ukWait {
            profileVC.loadCompletionCountForTesting > completionsBefore200
                && !session.selectedPlayerSyncingPaused
                && session.playerLoadState == .available
        }
        profileVC.view.layoutIfNeeded()
        #expect(session.selectedPlayerScores["song-3"]?[.lead]?.score == 96_000)
        #expect(session.hasCurrentPlayerScores(forCatalogue: 123))
        let recoveredTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect(recoveredTile.isUserInteractionEnabled)
        #expect(recoveredTile.accessibilityTraits.contains(.button))
        _ = navigator
    }

    @Test func localSelectedProfileReadSupersededDuringHeldExtrasCannotOverwriteNewerLive200Or202() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0))],
            shards: ["offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) })]
        ))
        // Seed a full 4-artifact local selected-player pack at pub 123 with 1 unique song (score 77_700).
        let pScoresJSON = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.scores","pub":123,"dirEpoch":null,"cols":{
            "songId":["song-1"],"instrument":[0],"apiOrd":[0],"score":[77700],"accuracy":[990000],"fl":[35],
            "season":[1],"rank":[5],"totalEntries":[50],"percentile":[0.90],"endTime":[null],"lastPlayedAt":[null],
            "minLeeway":[0.0],"validScores":["[{\\"acc\\":990,\\"sc\\":77700,\\"fc\\":true,\\"ml\\":0.0}]"],"isValid":[1],"validScore":[77700],
            "validAccuracy":[990000],"validIsFc":[1],"validStars":[5],"validRank":[5],"validTotalEntries":[50],"validLastPlayedAt":[null]
        }}
        """.utf8)
        let pScoresSha = SHA256.hash(data: pScoresJSON).map { String(format: "%02x", $0) }.joined()
        let pScoresRef = OfflineShardRef(shardKey: "p.scores", sha256: pScoresSha, wireBytes: pScoresJSON.count, rawBytes: pScoresJSON.count, rows: 1)
        let pScoresShard = try OfflineShardCodec.decode(pScoresJSON, ref: pScoresRef, domain: "offline-subjects", dirEpoch: nil)
        let (pRankingsRef, pRankingsShard) = try ukMakeSubjectDocShard(artifactKey: "p.rankings", scopedJSON: "{}")
        let (pHistoryRef, pHistoryShard) = try ukMakeSubjectDocShard(artifactKey: "p.rank_history", scopedJSON: "{}")
        let (pBandsRef, pBandsShard) = try ukMakeSubjectDocShard(artifactKey: "p.bands", scopedJSON: #"{"bands":[],"total":0}"#)
        let subjectKey = "p:\(ukSamplePlayerId)"
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "s1.123", publicationId: 123, dirEpoch: nil, shards: [pScoresRef, pRankingsRef, pHistoryRef, pBandsRef])],
            shards: [subjectKey: ["p.scores": pScoresShard, "p.rankings": pRankingsShard, "p.rank_history": pHistoryShard, "p.bands": pBandsShard]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))

        let blockingSource = UKBlockingOfflineReadSource(store.readStore)
        defer { blockingSource.resumeSubjectDocument() }
        let router = DataSourceRouter(source: blockingSource, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.local-profile-supersede.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // 1. Mount Profile with live V1 (2 unique songs).
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        transport.playerProfileVersion = 1
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let initialV1 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: initialV1)
        let navigator = UKTestNavigator()
        let profileVC = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(profileVC)
        defer { window.isHidden = true; window.rootViewController = nil }

        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: profileVC.view) != nil
                && profileVC.loadCompletionCountForTesting >= 1
        }
        let v1Tile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect((v1Tile.accessibilityValue ?? v1Tile.accessibilityLabel) == "2")

        // 2. Part A: Start a direct `.local` Profile load (1 song) and hold it in local extras (`subjectDocument`).
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let completionsBeforeLocal = profileVC.loadCompletionCountForTesting
        blockingSource.suspendNextSubjectDocument()
        session.bumpSyncRevisions([.publication])
        try await ukWait { blockingSource.isSubjectDocumentSuspended }

        // 3. While local (1 song) is suspended, disable local scores and commit a newer live V2 refresh (3 songs),
        //    then fail the follow-up Profile reload before releasing the held local load.
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        transport.playerProfileVersion = 2
        await session.refreshSelectedPlayer()
        #expect(session.playerLoadState == .available)
        #expect(session.selectedPlayerScores["song-3"]?[.lead]?.score == 96_000)

        transport.failPlayerProfile = true
        blockingSource.resumeSubjectDocument()
        try await ukWait { profileVC.loadCompletionCountForTesting >= completionsBeforeLocal + 2 }
        try await Task.sleep(for: .milliseconds(60))
        profileVC.view.layoutIfNeeded()

        // Mounted Profile must retain its coherent V1 ("2") and never regress to the superseded local snapshot ("1").
        let retainedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect((retainedTile.accessibilityValue ?? retainedTile.accessibilityLabel) == "2")

        // 4. Part B: Start another direct `.local` Profile load and supersede it with live HTTP 202 + failing follow-up.
        transport.failPlayerProfile = false
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let completionsBefore202Race = profileVC.loadCompletionCountForTesting
        blockingSource.suspendNextSubjectDocument()
        session.bumpSyncRevisions([.publication])
        try await ukWait { blockingSource.isSubjectDocumentSuspended }

        UserDefaults.standard.set(false, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        transport.returnPlayer202 = true
        await session.refreshSelectedPlayer()
        #expect(session.playerLoadState == .syncing)
        #expect(session.selectedPlayerSyncingPaused)

        transport.returnPlayer202 = false
        transport.failPlayerProfile = true
        blockingSource.resumeSubjectDocument()
        try await ukWait { profileVC.loadCompletionCountForTesting >= completionsBefore202Race + 2 }
        try await Task.sleep(for: .milliseconds(60))
        profileVC.view.layoutIfNeeded()

        // Mounted Profile must keep retained coherent data ("2"), show the inline syncing pause notice, and keep links paused.
        let pausedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect((pausedTile.accessibilityValue ?? pausedTile.accessibilityLabel) == "2")
        #expect(ukView("fst.player.syncing-notice", in: profileVC.view) != nil)
        #expect(!pausedTile.isUserInteractionEnabled)
        #expect(!pausedTile.accessibilityTraits.contains(.button))
        _ = navigator
    }

    @Test func publicationStagingSwitchPlayerDuringHeld202DoesNotPoisonNewSelection() async throws {
        // Part A: Switch A -> B while A's pub-124 staging request is held, release A's HTTP 202,
        // and confirm staging restages B for pub 124 instead of marking B syncing/paused.
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.staging-switch-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        _ = try await session.catalog()
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let benResult = PlayerSearchResult(accountId: ukSamplePlayerIdB, displayName: "Ben")
        let ana123 = try await session.viewPlayer(anaResult)
        let ben123 = try await session.viewPlayer(benResult)
        try session.selectPlayer(anaResult, from: ana123)
        #expect(session.publicationId == 123)

        transport.publicationId = 124
        transport.playerBScore = 91_500
        transport.suspendNextPlayerProfile()
        try await session.observe(publicationId: 124)
        try await ukWait { transport.isPlayerProfileSuspended }

        // Switch to Ben using Ben's already loaded pub-123 profile while Ana's pub-124 request is held.
        try session.selectPlayer(benResult, from: ben123)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 88_000)

        // Release Ana's pub-124 HTTP 202.
        transport.resumeSuspendedPlayerProfile(returning: HTTPResult(
            status: 202,
            data: Data("""
            {"accountId":"\(ukSamplePlayerId)","displayName":"Ana","totalScores":0,"scores":[],"status":"syncing","notYetPublished":true}
            """.utf8),
            headers: ["Content-Type": "application/json", "X-FST-Publication-Id": "124"]
        ))
        await session.awaitPublicationStaging()

        #expect(session.publicationId == 124)
        #expect(session.pendingPublicationId == nil)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.playerLoadState == .available)
        #expect(!session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 91_500)
        #expect(session.hasCurrentPlayerScores(forCatalogue: 124))

        // Part B: Same switch while Ben's pub-125 restage fails -> must keep coherent pub 124
        // for Ben without applying Ana's 202 or advancing the catalogue.
        let ana124 = try await session.viewPlayer(anaResult)
        let ben124 = try await session.viewPlayer(benResult)
        try session.selectPlayer(anaResult, from: ana124)

        transport.publicationId = 125
        transport.failPlayerB = true
        transport.suspendNextPlayerProfile()
        try await session.observe(publicationId: 125)
        try await ukWait { transport.isPlayerProfileSuspended }

        try session.selectPlayer(benResult, from: ben124)
        transport.resumeSuspendedPlayerProfile(returning: HTTPResult(
            status: 202,
            data: Data("""
            {"accountId":"\(ukSamplePlayerId)","displayName":"Ana","totalScores":0,"scores":[],"status":"syncing","notYetPublished":true}
            """.utf8),
            headers: ["Content-Type": "application/json", "X-FST-Publication-Id": "125"]
        ))
        await session.awaitPublicationStaging()

        #expect(session.publicationId == 124)
        #expect(session.pendingPublicationId == nil)
        #expect(session.pausedPublicationId == 125)
        #expect(session.unresolvedPublicationId == 125)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.playerLoadState == .available)
        #expect(!session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 91_500)
        #expect(session.hasCurrentPlayerScores(forCatalogue: 124))
    }

    @Test func publicationStagingSwitchPlayerDuringHeld200RestagesOrRetainsCoherentGeneration() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.staging-switch-200.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        _ = try await session.catalog()
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let benResult = PlayerSearchResult(accountId: ukSamplePlayerIdB, displayName: "Ben")
        let ana123 = try await session.viewPlayer(anaResult)
        let ben123 = try await session.viewPlayer(benResult)
        try session.selectPlayer(anaResult, from: ana123)
        #expect(session.publicationId == 123)

        // Part A: Hold Ana's pub-124 HTTP 200, switch to Ben (pub 123), fail Ben's pub-124 restage,
        // then release Ana's 200 -> must NOT commit pub 124 with Ben's old pub-123 score index,
        // and must preserve the paused publication-124 boundary.
        transport.publicationId = 124
        transport.failPlayerB = true
        transport.suspendNextPlayerProfile()
        try await session.observe(publicationId: 124)
        try await ukWait { transport.isPlayerProfileSuspended }

        try session.selectPlayer(benResult, from: ben123)
        transport.resumeSuspendedPlayerProfile(returning: ukOKJSON(ukSamplePlayerProfileJSON, publicationId: 124))
        await session.awaitPublicationStaging()

        #expect(session.publicationId == 123)
        #expect(session.pendingPublicationId == nil)
        #expect(session.pausedPublicationId == 124)
        #expect(session.unresolvedPublicationId == 124)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.playerLoadState == .available)
        #expect(!session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 88_000)
        #expect(session.hasCurrentPlayerScores(forCatalogue: 123))

        // Part B: Switch A -> B during held Ana pub-124 HTTP 200 when Ben's restage succeeds ->
        // must restage Ben and atomically commit pub 124 with Ben's pub-124 score (93_000)
        // and clear the paused publication boundary.
        try session.selectPlayer(anaResult, from: ana123)
        transport.failPlayerB = false
        transport.playerBScore = 93_000
        transport.suspendNextPlayerProfile()
        try await session.observe(publicationId: 124, retryPaused: true)
        try await ukWait { transport.isPlayerProfileSuspended }

        try session.selectPlayer(benResult, from: ben123)
        transport.resumeSuspendedPlayerProfile(returning: ukOKJSON(ukSamplePlayerProfileJSON, publicationId: 124))
        await session.awaitPublicationStaging()

        #expect(session.publicationId == 124)
        #expect(session.pendingPublicationId == nil)
        #expect(session.pausedPublicationId == nil)
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.playerLoadState == .available)
        #expect(!session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 93_000)
        #expect(session.hasCurrentPlayerScores(forCatalogue: 124))
    }

    @Test func publicationStagingSameIdentityHeld200SupersededByNewer202() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.staging-same-200-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        _ = try await session.catalog()
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let ana123 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: ana123)
        #expect(session.publicationId == 123)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == 99_900)

        let navigator = UKTestNavigator()
        let profileVC = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(profileVC, size: CGSize(width: 390, height: 600))
        defer { window.isHidden = true; window.rootViewController = nil }
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: profileVC.view) != nil
                && profileVC.loadCompletionCountForTesting >= 1
        }

        // Hold stagePublication's older pub-124 request for Ana (will return HTTP 200).
        transport.publicationId = 124
        transport.suspendNextPlayerProfile(accountId: ukSamplePlayerId)
        try await session.observe(publicationId: 124)
        try await ukWait { transport.isPlayerProfileSuspended }

        // While staging's request is held, a newer viewPlayerWithSyncInfo for Ana returns pub-124 HTTP 202.
        transport.returnPlayer202 = true
        let newer202 = try await session.viewPlayerWithSyncInfo(accountId: ukSamplePlayerId)
        #expect(newer202.payload.state == .syncing)
        #expect(!newer202.supersededSelectedRead)

        // Release the older staging request with HTTP 200 and fail any subsequent Profile reload.
        transport.failPlayerProfile = true
        transport.resumeSuspendedPlayerProfile(returning: ukOKJSON(ukSamplePlayerProfileJSON, publicationId: 124))
        await session.awaitPublicationStaging()

        // The newer 202 must win at commit time; Songs cannot expose the older 200 index.
        #expect(session.publicationId == 124)
        #expect(session.pendingPublicationId == nil)
        #expect(session.pausedPublicationId == nil)
        #expect(session.playerLoadState == .syncing)
        #expect(session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(!session.hasCurrentPlayerScores(forCatalogue: 124))

        // A failed follow-up refresh must preserve the syncing pause and keep Profile links disabled.
        let completionsBeforeFailedReload = profileVC.loadCompletionCountForTesting
        await session.refreshSelectedPlayer()
        session.bumpSyncRevisions([.selectedPlayerScores])
        try await ukWait { profileVC.loadCompletionCountForTesting > completionsBeforeFailedReload }
        profileVC.view.layoutIfNeeded()
        #expect(session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(!session.hasCurrentPlayerScores(forCatalogue: 124))
        let pausedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: profileVC.view) as? UKStatTileView)
        #expect(!pausedTile.isUserInteractionEnabled)
        #expect(!pausedTile.accessibilityTraits.contains(.button))
        _ = navigator
    }

    @Test func publicationStagingSameIdentityHeld202SupersededByNewer200() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.staging-same-202-200.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        _ = try await session.catalog()
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let ana123 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: ana123)
        #expect(session.publicationId == 123)

        // Hold stagePublication's older pub-124 request for Ana (will return HTTP 202).
        transport.publicationId = 124
        transport.suspendNextPlayerProfile(accountId: ukSamplePlayerId)
        try await session.observe(publicationId: 124)
        try await ukWait { transport.isPlayerProfileSuspended }

        // While staging's request is held, a newer viewPlayerWithSyncInfo returns pub-124 HTTP 200 V2 (3 songs).
        transport.playerProfileVersion = 2
        let newer200 = try await session.viewPlayerWithSyncInfo(accountId: ukSamplePlayerId)
        #expect(newer200.payload.state == .available)
        #expect(!newer200.supersededSelectedRead)

        // Release the older staging request with HTTP 202 and fail any subsequent reload.
        transport.failPlayerProfile = true
        transport.resumeSuspendedPlayerProfile(returning: HTTPResult(
            status: 202,
            data: Data("""
            {"accountId":"\(ukSamplePlayerId)","displayName":"Ana","totalScores":0,"scores":[],"status":"syncing","notYetPublished":true}
            """.utf8),
            headers: ["Content-Type": "application/json", "X-FST-Publication-Id": "124"]
        ))
        await session.awaitPublicationStaging()

        // The newer HTTP 200 V2 must win at commit time instead of regressing to stale HTTP 202.
        #expect(session.publicationId == 124)
        #expect(session.pendingPublicationId == nil)
        #expect(session.pausedPublicationId == nil)
        #expect(session.playerLoadState == .available)
        #expect(!session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores["song-3"]?[.lead]?.score == 96_000)
        #expect(session.hasCurrentPlayerScores(forCatalogue: 124))

        // A failed subsequent reload retains the coherent pub-124 V2 scores cleanly.
        await session.refreshSelectedPlayer()
        #expect(session.playerLoadState == .available)
        #expect(!session.selectedPlayerSyncingPaused)
        #expect(session.selectedPlayerScores["song-3"]?[.lead]?.score == 96_000)
        #expect(session.hasCurrentPlayerScores(forCatalogue: 124))
    }

    @Test func publicationStagingFailureAndRetryExhaustionPauseSongsDisclosuresFiltersAndBadges() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.songsJSON = """
        {"count":2,"currentSeason":10,"songs":[
          {"songId":"song-1","title":"Pulse","artist":"Fixture Artist","year":2019,"difficulty":{"guitar":5,"drums":4}},
          {"songId":"song-2","title":"Orbit","artist":"Fixture Artist","year":2021,"difficulty":{"guitar":4,"drums":3}}
        ]}
        """
        transport.shopJSON = """
        {"count":1,"songs":[
          {"songId":"song-1","title":"Pulse","artist":"Fixture Artist","shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/song-1","leavingTomorrow":false,"isNew":false}
        ],"newSongs":[],"lastUpdated":"2026-12-18T00:00:00Z"}
        """
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.staging-songs-paused.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let catalog123 = try await session.catalog(preferCommitted: false, forceLive: true)
        _ = try await session.shop()
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let benResult = PlayerSearchResult(accountId: ukSamplePlayerIdB, displayName: "Ben")
        let ana123 = try await session.viewPlayer(anaResult)
        let ben123 = try await session.viewPlayer(benResult)
        try session.selectPlayer(anaResult, from: ana123)
        #expect(session.publicationId == 123)

        var settings = SongsSettings()
        settings.sortMode = .shop
        settings.generalFilterData = try SongGeneralFilter(shop: .availableOnly).encoded()
        settings.playerScoreFilterData = try SongPlayerScoreFilter(hasScores: [.lead]).encoded()

        // Baseline at coherent pub 123: Shop badge, Shop filter, Shop sort and score filter are active.
        let baseline = SongsPipeline(
            session: session, payload: catalog123, settings: settings,
            instrument: nil, visibleInstruments: Set(Instrument.allCases)
        )
        #expect(!baseline.publicationPaused)
        #expect(baseline.shopOffersForCurrentSongs?["song-1"] != nil)
        #expect(baseline.scoreFilterAvailable)
        #expect(baseline.effectiveSortMode == .shop)
        #expect(try baseline.visibleSongs(in: catalog123, search: "").get().map(\.songId) == ["song-1"])
        #expect(!baseline.disclosures(refreshFailure: nil, shopRefreshFailure: nil).contains {
            if case .freshness(_, _, "fst.songs.publication-paused") = $0 { return true }
            return false
        })

        // Mount actual UKSongsViewController so we verify real UIKit disclosures as well.
        let navigator = UKTestNavigator()
        let songsVC = UKSongsViewController(context: UKContext(session: session, navigator: navigator))
        let window = ukMount(songsVC, size: CGSize(width: 390, height: 700))
        defer { window.isHidden = true; window.rootViewController = nil }
        try await ukWait { songsVC.state.isLoaded && songsVC.gate.showsContent }

        // Part A: Restage failure (switch Ana -> Ben during held pub-124 staging, Ben fails).
        transport.publicationId = 124
        transport.failPlayerB = true
        transport.suspendNextPlayerProfile(accountId: ukSamplePlayerId)
        try await session.observe(publicationId: 124)
        try await ukWait { transport.isPlayerProfileSuspended }

        try session.selectPlayer(benResult, from: ben123)
        transport.resumeSuspendedPlayerProfile(returning: ukOKJSON(ukSamplePlayerProfileJSON, publicationId: 124))
        await session.awaitPublicationStaging()
        // Wait for any selection-driven Shop read started by UKSongsViewController to settle
        // before verifying that no passive auto-retry loop runs afterward.
        try await Task.sleep(for: .milliseconds(80))

        #expect(session.publicationId == 123)
        #expect(session.pendingPublicationId == nil)
        #expect(session.pausedPublicationId == 124)

        // Confirm no automatic staging retry loop spins after staging fails.
        let stagingRequestCount: () -> Int = {
            transport.requests.filter { $0 == "/api/songs" || $0.hasPrefix("/api/player/") }.count
        }
        let stagingCountAfterFailure = stagingRequestCount()
        try await Task.sleep(for: .milliseconds(120))
        #expect(stagingRequestCount() == stagingCountAfterFailure)
        #expect(session.pendingPublicationId == nil)
        #expect(session.pausedPublicationId == 124)

        // SongsPipeline must disable Shop badges/filters/sorts & score filters and emit paused disclosures.
        let pausedAfterFailure = SongsPipeline(
            session: session, payload: catalog123, settings: settings,
            instrument: nil, visibleInstruments: Set(Instrument.allCases)
        )
        #expect(pausedAfterFailure.publicationPaused)
        #expect(pausedAfterFailure.shopPublicationMismatch)
        #expect(pausedAfterFailure.profilePublicationMismatch)
        #expect(pausedAfterFailure.shopOffersForCurrentSongs == nil)
        #expect(!pausedAfterFailure.scoreFilterAvailable)
        #expect(pausedAfterFailure.effectiveSortMode == .title)
        #expect(try pausedAfterFailure.visibleSongs(in: catalog123, search: "").get().map(\.songId).sorted() == ["song-1", "song-2"])
        let failureDisclosureIDs = pausedAfterFailure.disclosures(refreshFailure: nil, shopRefreshFailure: nil).compactMap { disclosure -> String? in
            if case let .freshness(_, _, id) = disclosure { return id }
            return nil
        }
        #expect(failureDisclosureIDs.contains("fst.songs.publication-paused"))
        #expect(failureDisclosureIDs.contains("fst.songs.score-filter-paused"))
        #expect(failureDisclosureIDs.contains("fst.songs.sort-paused"))
        #expect(failureDisclosureIDs.contains("fst.songs.filter-paused"))

        let visibleNotice: () -> UIView? = {
            songsVC.view.layoutIfNeeded()
            for cell in songsVC.collectionView.visibleCells {
                if let match = ukView("fst.songs.publication-paused", in: cell) {
                    return match
                }
            }
            return nil
        }

        // Mounted UKSongsViewController must surface the publication-paused notice without crashing or spinning.
        try await ukWait {
            songsVC.disclosures.contains {
                if case .freshness(_, _, "fst.songs.publication-paused") = $0 { return true }
                return false
            } && visibleNotice() != nil
        }
        #expect(visibleNotice() != nil)

        // Part B: Explicit retry recovers cleanly to pub 124 and removes paused state.
        transport.failPlayerB = false
        transport.playerBScore = 94_000
        _ = try await session.refreshPublication()
        #expect(session.publicationId == 124)
        #expect(session.pendingPublicationId == nil)
        #expect(session.pausedPublicationId == nil)
        let catalog124 = try #require(session.committedCatalogPayload)
        let recovered = SongsPipeline(
            session: session, payload: catalog124, settings: settings,
            instrument: nil, visibleInstruments: Set(Instrument.allCases)
        )
        #expect(!recovered.publicationPaused)
        #expect(recovered.shopOffersForCurrentSongs?["song-1"] != nil)
        #expect(recovered.scoreFilterAvailable)
        #expect(recovered.effectiveSortMode == .shop)
        try await ukWait {
            !songsVC.disclosures.contains {
                if case .freshness(_, _, "fst.songs.publication-paused") = $0 { return true }
                return false
            } && visibleNotice() == nil
        }

        // Part C: 3x selection-change retry exhaustion during pub-125 staging must also preserve
        // pausedPublicationId == 125, pause Songs Shop/score filters/badges/sorts, and avoid auto-retry loops.
        let ana124 = try await session.viewPlayer(anaResult)
        let ben124 = try await session.viewPlayer(benResult)
        try session.selectPlayer(anaResult, from: ana124)

        transport.publicationId = 125
        transport.suspendNextPlayerProfile(accountId: ukSamplePlayerId)
        try await session.observe(publicationId: 125)
        try await ukWait { transport.isPlayerProfileSuspended }

        // Change 1: Ana -> Ben while Ana's pub-125 request is held; suspend Ben's restage next.
        try session.selectPlayer(benResult, from: ben124)
        transport.suspendNextPlayerProfile(accountId: ukSamplePlayerIdB)
        transport.resumeSuspendedPlayerProfile(returning: ukOKJSON(ukSamplePlayerProfileJSON, publicationId: 125))
        try await ukWait { transport.isPlayerProfileSuspended }

        // Change 2: Ben -> Ana while Ben's pub-125 request is held; suspend Ana's restage next.
        try session.selectPlayer(anaResult, from: ana124)
        transport.suspendNextPlayerProfile(accountId: ukSamplePlayerId)
        transport.resumeSuspendedPlayerProfile(returning: ukOKJSON(
            """
            {"accountId":"\(ukSamplePlayerIdB)","displayName":"Ben","totalScores":1,"scores":[{"si":"song-1","ins":"01","sc":94000,"acc":990,"fc":true,"st":6,"dif":5,"sn":10,"pct":0.02,"rk":2,"te":200}]}
            """,
            publicationId: 125
        ))
        try await ukWait { transport.isPlayerProfileSuspended }

        // Change 3: Ana -> Ben while Ana's second pub-125 request is held -> exhausts the 3-retry limit.
        try session.selectPlayer(benResult, from: ben124)
        transport.resumeSuspendedPlayerProfile(returning: ukOKJSON(ukSamplePlayerProfileJSON, publicationId: 125))
        await session.awaitPublicationStaging()
        try await Task.sleep(for: .milliseconds(80))

        #expect(session.publicationId == 124)
        #expect(session.pendingPublicationId == nil)
        #expect(session.pausedPublicationId == 125)

        let stagingCountAfterExhaustion = stagingRequestCount()
        try await Task.sleep(for: .milliseconds(120))
        #expect(stagingRequestCount() == stagingCountAfterExhaustion)
        #expect(session.pendingPublicationId == nil)
        #expect(session.pausedPublicationId == 125)

        let pausedAfterExhaustion = SongsPipeline(
            session: session, payload: catalog124, settings: settings,
            instrument: nil, visibleInstruments: Set(Instrument.allCases)
        )
        #expect(pausedAfterExhaustion.publicationPaused)
        #expect(pausedAfterExhaustion.shopOffersForCurrentSongs == nil)
        #expect(!pausedAfterExhaustion.scoreFilterAvailable)
        #expect(pausedAfterExhaustion.effectiveSortMode == .title)
        let exhaustionDisclosureIDs = pausedAfterExhaustion.disclosures(refreshFailure: nil, shopRefreshFailure: nil).compactMap { disclosure -> String? in
            if case let .freshness(_, _, id) = disclosure { return id }
            return nil
        }
        #expect(exhaustionDisclosureIDs.contains("fst.songs.publication-paused"))
        #expect(exhaustionDisclosureIDs.contains("fst.songs.score-filter-paused"))
        #expect(exhaustionDisclosureIDs.contains("fst.songs.sort-paused"))
        #expect(exhaustionDisclosureIDs.contains("fst.songs.filter-paused"))
        try await ukWait {
            songsVC.disclosures.contains {
                if case .freshness(_, _, "fst.songs.publication-paused") = $0 { return true }
                return false
            } && visibleNotice() != nil
        }

        // Explicit pull-to-refresh (forceLive: true) retries staging pub 125 and recovers cleanly.
        _ = try await session.catalog(preferCommitted: false, forceLive: true)
        await session.awaitPublicationStaging()
        #expect(session.publicationId == 125)
        #expect(session.pausedPublicationId == nil)
        #expect(session.pendingPublicationId == nil)
        try await ukWait {
            !songsVC.disclosures.contains {
                if case .freshness(_, _, "fst.songs.publication-paused") = $0 { return true }
                return false
            } && visibleNotice() == nil
        }
        _ = navigator
    }

    @Test func playerProfileDeferredUpgradeSettlesBeforeInFlight202CompletesPausesSelection() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakePlayerSummaryShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.settled-before-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc, size: CGSize(width: 390, height: 600))
        defer { window.isHidden = true; window.rootViewController = nil }

        // 1. Offline summary mounts, then reconnect while dragging defers full upgrade.
        try await ukWait {
            ukView("fst.player.stat.Solo_Drums.global-rank", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 1
        }
        let completionsBeforeReconnect = vc.loadCompletionCountForTesting
        vc.scrollViewWillBeginDragging(vc.scrollView)
        router.updateConnectivity(.online)
        try await ukWait {
            transport.requests.contains("/api/player/\(ukSamplePlayerId)")
                && vc.loadCompletionCountForTesting > completionsBeforeReconnect
        }
        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) == nil)
        #expect(try #require(ukSelectBarItem(in: vc)).isEnabled)

        // 2. Start a newer background refresh and suspend it in flight while still dragging.
        let completionsBefore202 = vc.loadCompletionCountForTesting
        transport.suspendNextPlayerProfile()
        session.bumpSyncRevisions([.selectedPlayerScores])
        try await ukWait { transport.isPlayerProfileSuspended }

        // 3. Scroll settles BEFORE the in-flight 202 returns, promoting pendingSummaryUpgrade to mounted full UI.
        vc.scrollViewDidEndDragging(vc.scrollView, willDecelerate: false)
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
        }
        #expect(try #require(ukSelectBarItem(in: vc)).isEnabled)

        // 4. Now the in-flight request resolves with HTTP 202: mounted full UI stays coherent,
        // but selection must pause immediately even though pendingSummaryUpgrade is already nil.
        transport.resumeSuspendedPlayerProfile(returning: HTTPResult(
            status: 202,
            data: Data("""
            {"accountId":"\(ukSamplePlayerId)","displayName":"Ana","totalScores":0,"scores":[],"status":"syncing","notYetPublished":true}
            """.utf8),
            headers: ["Content-Type": "application/json", "X-FST-Publication-Id": "123"]
        ))
        try await ukWait { vc.loadCompletionCountForTesting > completionsBefore202 }
        vc.view.layoutIfNeeded()

        #expect(ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil)
        #expect(ukView("fst.player.syncing", in: vc.view) == nil)
        let pausedSelect = try #require(ukSelectBarItem(in: vc))
        #expect(!pausedSelect.isEnabled)
        #expect(pausedSelect.accessibilityIdentifier == "fst.player.select.pending")
        pausedSelect.primaryAction?.performWithSender(pausedSelect, target: nil)
        #expect(session.selectedPlayer == nil)
        #expect(session.selectedPlayerScores.isEmpty)
        #expect(session.playerLoadState == .none)
        _ = navigator
    }

    @Test func playerProfileSwitchConfirmationRejectsHeaderlessReplacementPayload() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.switch-headerless-toctou.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // 1. Select player B using a response-proven pinned read on publication 123.
        let benResult = PlayerSearchResult(accountId: ukSamplePlayerIdB, displayName: "Ben")
        let benPayload = try await session.viewPlayer(benResult)
        #expect(benPayload.publicationId == 123)
        try session.selectPlayer(benResult, from: benPayload)
        let benLeadScore = try #require(session.selectedPlayerScores["song-1"]?[.lead]?.score)

        // 2. Mount player A in pinned mode so Switch is enabled, and open the Switch confirmation alert.
        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc)
        defer {
            vc.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 1
        }
        let switchItem = try #require(ukSelectBarItem(in: vc))
        #expect(switchItem.isEnabled)
        #expect(switchItem.accessibilityIdentifier == "fst.player.select")
        switchItem.primaryAction?.performWithSender(switchItem, target: nil)
        let confirmAction = try #require(vc.pendingConfirmationActionForTesting)
        #expect(vc.presentedViewController is UIAlertController)

        // 3. Before the user confirms, a background refresh replaces A's mounted payload with a
        // headerless response (publicationId == nil, observedPublicationId == 123).
        let completionsBeforeHeaderless = vc.loadCompletionCountForTesting
        transport.unpinnedMode = true
        _ = try await session.refreshPublication()
        session.bumpSyncRevisions([.selectedPlayerScores])
        try await ukWait { vc.loadCompletionCountForTesting > completionsBeforeHeaderless }
        vc.view.layoutIfNeeded()

        let disabledSwitch = try #require(ukSelectBarItem(in: vc))
        #expect(!disabledSwitch.isEnabled)
        #expect(disabledSwitch.accessibilityIdentifier == "fst.player.select.pending")

        // 4. Confirming the already-open Switch alert must revalidate response-header proof and
        // refuse to switch away from Ben.
        confirmAction()
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == benLeadScore)
        #expect(session.selectedPlayerScoreObservation == 123)
        #expect(session.playerLoadState == .available)

        // 5. Session boundary must also reject a headerless payload on a generation that already
        // proved pinning (both with default parameters and with requireResponseProof: true).
        let headerlessAna = try await session.viewPlayer(accountId: ukSamplePlayerId)
        #expect(headerlessAna.publicationId == nil)
        #expect(headerlessAna.observedPublicationId == 123)
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        #expect(throws: FestivalAPIError.invalidPublication) {
            try session.selectPlayer(anaResult, from: headerlessAna)
        }
        #expect(throws: FestivalAPIError.invalidPublication) {
            try session.selectPlayer(anaResult, from: headerlessAna, requireResponseProof: true)
        }
        #expect(session.selectedPlayer?.accountId == ukSamplePlayerIdB)
        #expect(session.selectedPlayerScores["song-1"]?[.lead]?.score == benLeadScore)
        _ = navigator
    }

    @Test func bandDetailSummaryReconnect503PreservesSummaryThenEmptyExtremesReplacesOfflineNotice() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let dirs = try ukMakeDirShards()
        let (profRef, prof) = try ukMakeBandSummaryShard()
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-profiles": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [profRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-profiles": [profRef.shardKey: prof],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.failBandProfile = true
        transport.emptyExtremes = true
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.summary-503-empty.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let vc = UKBandDetailViewController(
            context: UKContext(session: session),
            bandId: ukSampleBandId,
            name: "Ana & Ben",
            bandType: BandType.duets.rawValue,
            teamKey: ukSampleTeamKey
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }

        try await ukWait {
            ukView("fst.band.offline-summary-note", in: vc.view) != nil
                && ukView("fst.band.extremes.offline", in: vc.view) != nil
        }
        #expect(transport.requests.isEmpty)

        // Reconnect while band profile returns HTTP 503: summary notice & offline extremes must remain intact.
        router.updateConnectivity(.online)
        try await ukWait {
            transport.requests.contains("/api/rankings/bands/Band_Duets")
        }
        try await Task.sleep(for: .milliseconds(150))
        #expect(ukView("fst.band.offline-summary-note", in: vc.view) != nil)
        #expect(ukView("fst.band.extremes.offline", in: vc.view) != nil)

        // Recover with 200 OK and empty song extremes: offline notices must be replaced by empty-state views.
        transport.failBandProfile = false
        session.bumpSyncRevisions([.offlineData])
        try await ukWait {
            ukView("fst.band.offline-summary-note", in: vc.view) == nil
                && ukView("fst.band.extremes.offline", in: vc.view) == nil
                && ukView("fst.band.best-songs-empty", in: vc.view) != nil
                && ukView("fst.band.worst-songs-empty", in: vc.view) != nil
        }
    }

    @Test func bandDetailFlushesInFlightSyncTokenAfterFailedOfflineLoad() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
        }

        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.suspendNextBandProfile()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.inflight-flush.\(UUID().uuidString)"))
        let session = FestivalSession(
            factory: { api },
            songsStore: songsStore,
            dataRouter: router,
            selectionStorage: defaults,
            debugSelectedBand: SelectedBandIdentity(bandType: .duets, teamKey: ukSampleTeamKey, displayName: "Ana & Ben")
        )
        router.updateConnectivity(.online)

        let vc = UKBandDetailViewController(
            context: UKContext(session: session),
            bandId: ukSampleBandId,
            name: "Ana & Ben",
            bandType: BandType.duets.rawValue,
            teamKey: ukSampleTeamKey
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }

        // Wait until the initial load is suspended in `.loading`.
        try await ukWait { transport.isSuspended }

        // While `.loading`, switch offline and commit the selected band into real SQLite so the sync token arrives mid-flight.
        router.updateConnectivity(.offline)
        let subjectKey = "b:\(ukSampleBandId)"
        let dirs = try ukMakeDirShards()
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0))],
            shards: ["offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) })]
        ))
        let (profRef, prof) = try ukMakeSubjectDocShard(artifactKey: "b.profile", scopedJSON: ukSampleBandDetailJSON)
        let (rowsRef, rows) = try ukMakeSubjectDocShard(artifactKey: "b.song_rows", scopedJSON: #"{"bandType":"Band_Duets","teamKey":"a:b","rows":[]}"#)
        let (extRef, ext) = try ukMakeSubjectDocShard(artifactKey: "b.extremes", scopedJSON: ukSampleBandExtremesJSON)
        let (histRef, hist) = try ukMakeSubjectDocShard(artifactKey: "b.rank_history", scopedJSON: ukSampleBandHistoryJSON)
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: nil, shards: [profRef, rowsRef, extRef, histRef])],
            shards: [subjectKey: [profRef.shardKey: prof, rowsRef.shardKey: rows, extRef.shardKey: ext, histRef.shardKey: hist]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))
        session.bumpSyncRevisions([.offlineData])
        try await Task.sleep(for: .milliseconds(60))

        // Finish the suspended load with an offline network error; flushIfNeeded must immediately recover from SQLite with no second token bump.
        transport.resumeSuspendedBandProfile(throwing: URLError(.notConnectedToInternet))
        try await ukWait {
            guard let row = ukView("fst.band.song-row.song-1", in: vc.view) else { return false }
            return row.isUserInteractionEnabled
        }
    }

    @Test func reduceMotionUsesZeroDurationAndVoiceOverRemainsSilentOnNormalInPlaceRefresh() {
        let motion = InPlaceRefreshMotion.resolve(
            reason: .backgroundSync, hasLoadedContent: true, reduceMotion: true,
            stillBackground: false, keepFades: false, fadeInEnabled: true
        )
        #expect(!motion.animatesDifferences)
        #expect(motion.layoutDuration == 0)

        let stack = UIStackView()
        let reconciler = UKInPlaceStackReconciler<String>()
        reconciler.reconcile(["a", "b"], in: stack, make: { _ in UIView() }, update: { _, _ in }, motion: motion)
        let surviving = reconciler.view(for: "b")
        reconciler.reconcile(["b", "c"], in: stack, make: { _ in UIView() }, update: { _, _ in }, motion: motion)
        #expect(reconciler.view(for: "b") === surviving)

        var announcements = 0
        let board = UKBoardView(gateKey: 0, isLoading: false, spinnerLabel: "Loading", spinnerIdentifier: nil,
                                retainsFrame: false, shell: nil)
        let makeRow: (String, Int) -> (id: String, row: UKLeaderboardRow) = { id, score in
            (id, UKLeaderboardRow(kind: .song, make: { UKSongScoreRowView() }, apply: { _ in }, bindingSignature: "\(id):\(score)"))
        }
        board.setContent(headViews: [], rowItems: [makeRow("a", 1), makeRow("b", 1)], refreshReason: .initialLoad)
        board.setFocusedRow("b")
        board.setAccessibilityPost { _ in announcements += 1 }
        board.setVoiceOverForTest(true) { _ in UIView() }
        board.setContent(headViews: [], rowItems: [makeRow("a", 1), makeRow("b", 2)], refreshReason: .backgroundSync)
        #expect(announcements == 0)
        board.setContent(headViews: [], rowItems: [makeRow("a", 1)], refreshReason: .backgroundSync)
        #expect(announcements == 1)
    }

    private func ukMakeRawSubjectDocShard(
        artifactKey: String,
        docJSON: String,
        publicationId: Int = 123
    ) throws -> (OfflineShardRef, OfflineShard) {
        let raw = Data("""
        {"fmt":"fstc/1","domain":"offline-subjects","shard":"\(artifactKey)","pub":\(publicationId),"dirEpoch":null,"doc":\(docJSON)}
        """.utf8)
        let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
        let ref = OfflineShardRef(shardKey: artifactKey, sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: 1)
        return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-subjects", dirEpoch: nil))
    }

    private func seedLocalSelectedPlayerPack(
        in store: OfflineSQLiteStore,
        publicationId: Int = 123,
        leadRank: Int? = 50,
        includeScores: Bool = true
    ) async throws {
        let dirs = try ukMakeDirShards(publicationId: publicationId)
        _ = try await store.applyGlobal(.init(
            manifests: ["offline-dir": .init(status: .ready, position: "e1.\(publicationId)", publicationId: publicationId, dirEpoch: 1, shards: dirs.map(\.0))],
            shards: ["offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) })]
        ))
        let pScoresJSON: Data
        let pScoresRows: Int
        if includeScores {
            pScoresRows = 1
            pScoresJSON = Data("""
            {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.scores","pub":\(publicationId),"dirEpoch":null,"cols":{
                "songId":["song-1"],"instrument":[0],"apiOrd":[0],"score":[77700],"accuracy":[990000],"fl":[35],
                "season":[1],"rank":[5],"totalEntries":[50],"percentile":[0.90],"endTime":[null],"lastPlayedAt":[null],
                "minLeeway":[0.0],"validScores":["[{\\"acc\\":990,\\"sc\\":77700,\\"fc\\":true,\\"ml\\":0.0}]"],"isValid":[1],"validScore":[77700],
                "validAccuracy":[990000],"validIsFc":[1],"validStars":[5],"validRank":[5],"validTotalEntries":[50],"validLastPlayedAt":[null]
            }}
            """.utf8)
        } else {
            pScoresRows = 0
            pScoresJSON = Data("""
            {"fmt":"fstc/1","domain":"offline-subjects","shard":"p.scores","pub":\(publicationId),"dirEpoch":null,"cols":{
                "songId":[],"instrument":[],"apiOrd":[],"score":[],"accuracy":[],"fl":[],
                "season":[],"rank":[],"totalEntries":[],"percentile":[],"endTime":[],"lastPlayedAt":[],
                "minLeeway":[],"validScores":[],"isValid":[],"validScore":[],
                "validAccuracy":[],"validIsFc":[],"validStars":[],"validRank":[],"validTotalEntries":[],"validLastPlayedAt":[]
            }}
            """.utf8)
        }
        let pScoresSha = SHA256.hash(data: pScoresJSON).map { String(format: "%02x", $0) }.joined()
        let pScoresRef = OfflineShardRef(shardKey: "p.scores", sha256: pScoresSha, wireBytes: pScoresJSON.count, rawBytes: pScoresJSON.count, rows: pScoresRows)
        let pScoresShard = try OfflineShardCodec.decode(pScoresJSON, ref: pScoresRef, domain: "offline-subjects", dirEpoch: nil)
        let rankingsDoc: String
        if let leadRank {
            rankingsDoc = #"{"instruments":{"Solo_Guitar":\#(ukSamplePlayerRankingJSON(instrument: "Solo_Guitar", rank: leadRank))}}"#
        } else {
            rankingsDoc = #"{"instruments":{}}"#
        }
        let (pRankingsRef, pRankingsShard) = try ukMakeRawSubjectDocShard(artifactKey: "p.rankings", docJSON: rankingsDoc, publicationId: publicationId)
        let (pHistoryRef, pHistoryShard) = try ukMakeRawSubjectDocShard(artifactKey: "p.rank_history", docJSON: #"{"instruments":{}}"#, publicationId: publicationId)
        let (pBandsRef, pBandsShard) = try ukMakeRawSubjectDocShard(artifactKey: "p.bands", docJSON: #"{"groups":{}}"#, publicationId: publicationId)
        let subjectKey = "p:\(ukSamplePlayerId)"
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "s1.\(publicationId)", publicationId: publicationId, dirEpoch: nil, shards: [pScoresRef, pRankingsRef, pHistoryRef, pBandsRef])],
            shards: [subjectKey: ["p.scores": pScoresShard, "p.rankings": pRankingsShard, "p.rank_history": pHistoryShard, "p.bands": pBandsShard]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))
    }

    @Test func playerProfileColdOfflineAfterStagingFailurePending200SettlesAndRecoversOnReconnect() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
        }

        let store = OfflineSQLiteStore()
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 123, leadRank: 50)
        let counting = UKBlockingOfflineReadSource(store.readStore)
        let router = DataSourceRouter(source: counting, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.cold-offline-pending-200.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // Commit pub 123 and select Ana.
        _ = try await session.catalog(preferCommitted: false)
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let ana123 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: ana123)
        #expect(session.publicationId == 123)

        // Advance to pub 124 with /api/songs failing; observe pub 124 so staging starts (and fails
        // on /api/songs), while a live profile read for Ana at pub 124 records a pending 200 read
        // in latestPendingSelectedPlayerRead.
        transport.publicationId = 124
        transport.playerProfileVersion = 2
        transport.liveLeadRank = 2
        transport.failBandSections = true
        try await session.observe(publicationId: 124)
        let live124 = try await session.viewPlayerWithSyncInfo(accountId: ukSamplePlayerId)
        #expect(live124.payload.observedPublicationId == 124)
        await session.awaitPublicationStaging()
        #expect(session.publicationId == 123)
        #expect(session.pausedPublicationId == 124)
        #expect(!session.isSelectedPlayerPendingSyncing(accountId: ukSamplePlayerId))

        // Transition offline and mount a COLD Profile for Ana.
        router.updateConnectivity(.offline)
        transport.resetRequests()

        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }

        try await ukWait {
            ukView("fst.player.global-rank.Solo_Guitar.available", in: vc.view) != nil
                && ukView("fst.player.global-rank.Solo_Guitar.stale", in: vc.view) != nil
        }
        #expect(!transport.requests.contains("/api/player/\(ukSamplePlayerId)"))
        #expect(!transport.requests.contains("/api/rankings/Solo_Guitar/\(ukSamplePlayerId)"))

        // Confirm zero retry loop: local SQLite score reads stay flat after settling.
        let readsAfterSettle = counting.subjectScoresReadCount
        try await Task.sleep(for: .milliseconds(160))
        #expect(counting.subjectScoresReadCount == readsAfterSettle)

        // Confirm pending read ordering was preserved across the cold offline load: a fresh local
        // read is still marked superseded solely by the pending pub-124 .available read.
        let localProbe = try await session.viewPlayerWithSyncInfo(accountId: ukSamplePlayerId)
        #expect(localProbe.payload.isLocal)
        #expect(localProbe.supersededSelectedRead)
        let probeStamp = try #require(localProbe.selectedReadStamp)
        #expect(session.isSelectedPlayerReadSuperseded(probeStamp))
        #expect(session.isLocalReadSupersededOnlyByPendingAvailable(probeStamp))

        // Reconnect with /api/songs healthy: Profile refreshes live to pub 124 and clears stale rank notice.
        transport.failBandSections = false
        router.updateConnectivity(.online)
        try await ukWait {
            transport.requests.contains("/api/player/\(ukSamplePlayerId)")
                && ukView("fst.player.global-rank.Solo_Guitar.available", in: vc.view) != nil
                && ukView("fst.player.global-rank.Solo_Guitar.stale", in: vc.view) == nil
        }
        _ = try await session.refreshPublication()
        #expect(session.publicationId == 124)
        #expect(session.pausedPublicationId == nil)
    }

    @Test func playerProfileColdOfflineAfterStagingFailurePending202SettlesSyncingWithoutLoop() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
        }

        let store = OfflineSQLiteStore()
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 123, leadRank: 50)
        let counting = UKBlockingOfflineReadSource(store.readStore)
        let router = DataSourceRouter(source: counting, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.cold-offline-pending-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        _ = try await session.catalog(preferCommitted: false)
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let ana123 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: ana123)

        // Advance to pub 124 where Ana returns HTTP 202 syncing and /api/songs fails so pub 124 pauses
        // with a pending 202 read recorded in latestPendingSelectedPlayerRead.
        transport.publicationId = 124
        transport.returnPlayer202 = true
        transport.failBandSections = true
        try await session.observe(publicationId: 124)
        let live202 = try await session.viewPlayerWithSyncInfo(accountId: ukSamplePlayerId)
        #expect(live202.payload.state == .syncing)
        await session.awaitPublicationStaging()
        #expect(session.publicationId == 123)
        #expect(session.pausedPublicationId == 124)
        #expect(session.isSelectedPlayerPendingSyncing(accountId: ukSamplePlayerId))

        // Transition offline and mount a COLD Profile for Ana: must settle on `.syncing` without looping.
        router.updateConnectivity(.offline)
        transport.resetRequests()

        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }

        try await ukWait {
            ukView("fst.player.syncing", in: vc.view) != nil
        }
        #expect(!transport.requests.contains("/api/player/\(ukSamplePlayerId)"))
        #expect(!transport.requests.contains("/api/rankings/Solo_Guitar/\(ukSamplePlayerId)"))

        let readsAfterSettle = counting.subjectScoresReadCount
        try await Task.sleep(for: .milliseconds(160))
        #expect(counting.subjectScoresReadCount == readsAfterSettle)

        // Reconnect once syncing finishes and staging succeeds: Profile recovers cleanly to `.available`.
        transport.returnPlayer202 = false
        transport.failBandSections = false
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        _ = try await session.refreshPublication()
        #expect(session.publicationId == 124)
        try await ukWait {
            ukView("fst.player.syncing", in: vc.view) == nil
                && ukView("fst.player.global-rank.Solo_Guitar.available", in: vc.view) != nil
        }
    }

    @Test func selectedPlayerInstrumentRankingRespectsFreshnessRoutingAndProvenance() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 123, leadRank: 50)
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.liveLeadRank = 2
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.ranking-freshness.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // Commit pub 123 and select Ana.
        _ = try await session.catalog(preferCommitted: false)
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let ana123 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: ana123)

        // Part A: Coherent offline pub 123 reads SQLite p.rankings with isStale == false and no stale disclosure.
        router.updateConnectivity(.offline)
        transport.resetRequests()
        let offlineCoherent = try await session.playerInstrumentRanking(instrument: .lead, accountId: ukSamplePlayerId)
        #expect(offlineCoherent.ranking?.entry.adjustedSkillRank == 50)
        #expect(!offlineCoherent.isStale)
        #expect(offlineCoherent.publicationId == 123)
        #expect(offlineCoherent.observedPublicationId == 123)
        #expect(!transport.requests.contains("/api/rankings/Solo_Guitar/\(ukSamplePlayerId)"))
        #expect(!transport.requests.contains("/api/player/\(ukSamplePlayerId)"))

        let offlineVC = UKPlayerProfileViewController(
            context: UKContext(session: session),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let offlineWindow = ukMount(offlineVC)
        try await ukWait {
            ukView("fst.player.global-rank.Solo_Guitar.available", in: offlineVC.view) != nil
        }
        #expect(ukView("fst.player.global-rank.Solo_Guitar.stale", in: offlineVC.view) == nil)
        offlineWindow.isHidden = true

        // Part B: Online pub 124 with stale pub-123 SQLite p.rankings MUST bypass SQLite and fetch live pub-124 rank (#2).
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        transport.publicationId = 124
        transport.liveLeadRank = 2
        _ = try await session.refreshPublication()
        #expect(session.publicationId == 124)

        transport.resetRequests()
        let live124 = try await session.playerInstrumentRanking(instrument: .lead, accountId: ukSamplePlayerId)
        #expect(transport.requests.contains("/api/rankings/Solo_Guitar/\(ukSamplePlayerId)"))
        #expect(live124.ranking?.entry.adjustedSkillRank == 2)
        #expect(!live124.isStale)
        #expect(live124.publicationId == 124)
        #expect(live124.observedPublicationId == 124)

        let liveVC = UKPlayerProfileViewController(
            context: UKContext(session: session),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let liveWindow = ukMount(liveVC)
        try await ukWait {
            ukView("fst.player.global-rank.Solo_Guitar.available", in: liveVC.view) != nil
        }
        #expect(ukView("fst.player.global-rank.Solo_Guitar.stale", in: liveVC.view) == nil)
        liveWindow.isHidden = true

        // Part C: Live ranking transport failure falls back to stale SQLite pub-123 rank (#50) with disclosure.
        transport.failPlayerRanking = true
        let fallback123 = try await session.playerInstrumentRanking(instrument: .lead, accountId: ukSamplePlayerId)
        #expect(fallback123.ranking?.entry.adjustedSkillRank == 50)
        #expect(fallback123.isStale)
        #expect(fallback123.publicationId == 123)
        #expect(fallback123.observedPublicationId == 123)

        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        let fallbackVC = UKPlayerProfileViewController(
            context: UKContext(session: session),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let fallbackWindow = ukMount(fallbackVC)
        try await ukWait {
            ukView("fst.player.global-rank.Solo_Guitar.available", in: fallbackVC.view) != nil
                && ukView("fst.player.global-rank.Solo_Guitar.stale", in: fallbackVC.view) != nil
        }
        fallbackWindow.isHidden = true

        // Part D: Live rank response carrying a newer publication (125) on a pub-124 mounted
        // Profile card (while /api/songs pauses pub 125) surfaces the provenance mismatch disclosure.
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        transport.failPlayerRanking = false
        transport.failBandSections = true
        transport.publicationId = 125
        transport.liveLeadRank = 7
        _ = try? await session.refreshPublication()
        await session.awaitPublicationStaging()
        #expect(session.publicationId == 124)
        #expect(session.pausedPublicationId == 125)

        let cardHost = UIViewController()
        let mismatchedCard = UKInstrumentStatsCardView(
            session: session,
            accountId: ukSamplePlayerId,
            instrument: .lead,
            tiles: [],
            preloaded: nil,
            expectedPublicationId: 124,
            linkFilter: { $0 },
            layoutProvider: { .standardPhone },
            onSelect: { _ in }
        )
        cardHost.view.addSubview(mismatchedCard)
        let mismatchedWindow = ukMount(cardHost)
        try await ukWait {
            ukView("fst.player.global-rank.Solo_Guitar.available", in: cardHost.view) != nil
                && ukView("fst.player.global-rank.Solo_Guitar.stale", in: cardHost.view) != nil
        }
        mismatchedWindow.isHidden = true
        transport.failBandSections = false

        // Direct provenance check for an older rank publication (123) against a newer profile (124).
        let olderRankPhase = ProfileExtrasLoader.rankPhase(
            .success(PlayerInstrumentRankingPayload(
                ranking: fallback123.ranking, state: .available,
                publicationId: 123, observedPublicationId: 123, isStale: false
            )),
            expectedPublicationId: 124
        )
        if case let .available(_, provenance) = olderRankPhase {
            #expect(provenance.publicationMismatch)
            #expect(provenance.needsDisclosure)
        } else {
            Issue.record("Expected .available phase with publicationMismatch provenance")
        }

        // Part E: With both ranking offline domains disabled while offline, p.rankings is NOT read.
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        router.updateConnectivity(.offline)
        await #expect(throws: OfflineRoutingError.self) {
            _ = try await session.playerInstrumentRanking(instrument: .lead, accountId: ukSamplePlayerId)
        }
    }

    @Test func playerProfileColdOfflinePending202SettlesSyncingWhenPackDisabledOrAbsent() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        // Case 1: Selected pack disabled AND no summary in SQLite.
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let emptyStore = OfflineSQLiteStore()
        let router = DataSourceRouter(source: emptyStore.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.p2-1-cold-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        _ = try await session.catalog(preferCommitted: false)
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let ana123 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: ana123)

        transport.publicationId = 124
        transport.returnPlayer202 = true
        transport.failBandSections = true
        try await session.observe(publicationId: 124)
        let pending202 = try await session.viewPlayerWithSyncInfo(accountId: ukSamplePlayerId)
        #expect(pending202.payload.state == .syncing)
        await session.awaitPublicationStaging()
        #expect(session.pausedPublicationId == 124)
        #expect(session.isSelectedPlayerPendingSyncing(accountId: ukSamplePlayerId))

        // Cold offline mount with disabled sync + absent pack MUST settle on `.syncing` (never `.failed`).
        router.updateConnectivity(.offline)
        transport.resetRequests()
        let vc1 = UKPlayerProfileViewController(context: UKContext(session: session), accountId: ukSamplePlayerId, displayName: "Ana")
        let w1 = ukMount(vc1)
        try await ukWait { ukView("fst.player.syncing", in: vc1.view) != nil }
        #expect(ukView("fst.player.error", in: vc1.view) == nil)
        #expect(!transport.requests.contains("/api/player/\(ukSamplePlayerId)"))
        w1.isHidden = true
        w1.rootViewController = nil

        // Case 2: Even when a global summary IS seeded in SQLite while selected sync is disabled,
        // pending 202 takes precedence over summary fallback and still settles on `.syncing`.
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let dirs = try ukMakeDirShards(publicationId: 123)
        let (summaryRef, summaryShard) = try ukMakePlayerSummaryShard(publicationId: 123)
        _ = try await emptyStore.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs.map(\.0)),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [summaryRef]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                "offline-rankings": [summaryRef.shardKey: summaryShard],
            ]
        ))
        let vc2 = UKPlayerProfileViewController(context: UKContext(session: session), accountId: ukSamplePlayerId, displayName: "Ana")
        let w2 = ukMount(vc2)
        defer { w2.isHidden = true }
        try await ukWait { ukView("fst.player.syncing", in: vc2.view) != nil }
        #expect(ukView("fst.player.available", in: vc2.view) == nil)
        #expect(ukView("fst.player.error", in: vc2.view) == nil)

        // Reconnect once syncing completes: recovers live to `.available`.
        transport.returnPlayer202 = false
        transport.failBandSections = false
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        _ = try await session.refreshPublication()
        #expect(session.publicationId == 124)
        try await ukWait {
            ukView("fst.player.syncing", in: vc2.view) == nil
                && ukView("fst.player.available", in: vc2.view) != nil
        }
    }

    @Test func playerProfileMountedReceivesPending202ImmediatelyShowsSyncingNotice() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore()
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.p2-2-mounted-pending-202.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        _ = try await session.catalog(preferCommitted: false)
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let ana123 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: ana123)

        let navigator = UKTestNavigator()
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session, navigator: navigator),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }
        try await ukWait {
            ukView("fst.player.stat.overview.songs-played", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 1
        }
        let initialTile = try #require(ukView("fst.player.stat.overview.songs-played", in: vc.view) as? UKStatTileView)
        #expect(initialTile.isUserInteractionEnabled)
        #expect(ukView("fst.player.syncing-notice", in: vc.view) == nil)

        // Advance to pub 124 with /api/songs failing so staging pauses; then an external read for Ana
        // records a pending 202 read without bumping any sync domain revision.
        transport.publicationId = 124
        transport.returnPlayer202 = true
        transport.failBandSections = true
        try await session.observe(publicationId: 124)
        await session.awaitPublicationStaging()
        #expect(session.pausedPublicationId == 124)

        let completionsBeforeExternal202 = vc.loadCompletionCountForTesting
        let external202 = try await session.viewPlayerWithSyncInfo(accountId: ukSamplePlayerId)
        #expect(external202.payload.state == .syncing)
        #expect(session.isSelectedPlayerPendingSyncing(accountId: ukSamplePlayerId))

        // Already-mounted Profile MUST react immediately, show fst.player.syncing-notice, and pause
        // score-dependent links without waiting for any other revision or triggering a reload loop.
        try await ukWait {
            ukView("fst.player.syncing-notice", in: vc.view) != nil
        }
        let pausedTile = try #require(ukView("fst.player.stat.overview.songs-played", in: vc.view) as? UKStatTileView)
        #expect(!pausedTile.isUserInteractionEnabled)
        #expect(vc.loadCompletionCountForTesting == completionsBeforeExternal202)
        _ = navigator
    }

    @Test func coldOfflineLaunchMarksMismatchedOrMissingCatalogPublicationStale() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        // Seed subject pack at pub 123 while Songs disk snapshot is at pub 124 (cold mismatch).
        let store = OfflineSQLiteStore()
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 123, leadRank: 50)
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.publicationId = 124
        transport.liveLeadRank = 3
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore124, songsRoot124) = try await ukMakeSeededSongsStore(publicationId: 124)
        defer { try? FileManager.default.removeItem(at: songsRoot124) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.p2-3-cold-mismatch.\(UUID().uuidString)"))
        let savedIdentity = try JSONEncoder().encode(
            try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana"))
        )
        defaults.set(savedIdentity, forKey: SelectedPlayerIdentity.storageKey)
        let session = FestivalSession(factory: { api }, songsStore: songsStore124, dataRouter: router, selectionStorage: defaults)
        #expect(session.publicationId == nil)
        #expect(session.unresolvedPublicationId == nil)

        // Cold offline: mismatched catalog (124) vs subject (123) MUST be marked stale for both Profile and Ranking.
        router.updateConnectivity(.offline)
        let coldProfile = try await session.viewPlayerWithSyncInfo(accountId: ukSamplePlayerId)
        #expect(coldProfile.payload.isLocal)
        #expect(coldProfile.payload.isStale)
        #expect(coldProfile.payload.publicationId == 123)
        let coldRank = try await session.playerInstrumentRanking(instrument: .lead, accountId: ukSamplePlayerId)
        #expect(coldRank.isStale)
        #expect(coldRank.publicationId == 123)

        let vc = UKPlayerProfileViewController(context: UKContext(session: session), accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        try await ukWait {
            ukView("fst.player.stale-disclosure", in: vc.view) != nil
                && ukView("fst.player.global-rank.Solo_Guitar.stale", in: vc.view) != nil
        }
        window.isHidden = true

        // Cold online: mismatched catalog (124) vs subject (123) MUST bypass SQLite and fetch live pub 124.
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        transport.resetRequests()
        let liveRank = try await session.playerInstrumentRanking(instrument: .lead, accountId: ukSamplePlayerId)
        #expect(transport.requests.contains("/api/rankings/Solo_Guitar/\(ukSamplePlayerId)"))
        #expect(!liveRank.isStale)
        #expect(liveRank.publicationId == 124)
        #expect(liveRank.ranking?.entry.adjustedSkillRank == 3)

        // Cold offline with MISSING songs catalog (nil): subject 123 MUST also be marked stale.
        let emptySongsRoot = FileManager.default.temporaryDirectory.appendingPathComponent("fst-empty-songs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: emptySongsRoot) }
        let emptySongsStore = SongsSyncStore(rootDirectory: emptySongsRoot)
        let routerMissing = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        routerMissing.updateConnectivity(.offline)
        let sessionMissing = FestivalSession(factory: { api }, songsStore: emptySongsStore, dataRouter: routerMissing, selectionStorage: defaults)
        let missingCatalogRank = try await sessionMissing.playerInstrumentRanking(instrument: .lead, accountId: ukSamplePlayerId)
        #expect(missingCatalogRank.isStale)
        #expect(missingCatalogRank.publicationId == 123)
    }

    @Test func selectedPlayerRankingAtomicSnapshotPreservesProvenanceUnderConcurrentCommit() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        let store = OfflineSQLiteStore()
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 123, leadRank: 50)
        let blocking = UKBlockingOfflineReadSource(store.readStore)
        let router = DataSourceRouter(source: blocking, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.p2-4-atomic-rank.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        _ = try await session.catalog(preferCommitted: false)
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let ana123 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: ana123)
        #expect(session.publicationId == 123)

        // Go offline at pub 123 and suspend the atomic p.rankings snapshot read AFTER routing sees pub 123.
        router.updateConnectivity(.offline)
        blocking.suspendNextSubjectDocument(artifact: "p.rankings")
        let readTask = Task {
            try await session.playerInstrumentRanking(instrument: .lead, accountId: ukSamplePlayerId)
        }
        try await ukWait { blocking.isSubjectDocumentSuspended }

        // While suspended between routing (123) and reading p.rankings, commit pub 124 (rank #7) in SQLite.
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 124, leadRank: 7)
        blocking.resumeSubjectDocument()

        let result = try await readTask.value
        // Returned rank (#7) MUST carry its atomic SQLite publication (124) and be marked stale against live pub 123.
        #expect(result.ranking?.entry.adjustedSkillRank == 7)
        #expect(result.publicationId == 124)
        #expect(result.observedPublicationId == 124)
        #expect(result.isStale)
    }

    @Test func playerProfileRetainedStaleWithoutPlayedVisibleInstrumentsShowsPageFreshnessDisclosure() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
        }

        // Seed a selected pack at pub 123 with NO scores and NO rankings (so no instrument rank card mounts).
        let store = OfflineSQLiteStore()
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 123, leadRank: nil, includeScores: false)
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.p2-5-page-disclosure.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        _ = try await session.catalog(preferCommitted: false)
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let ana123 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: ana123)

        // Pause pub 124 with a pending 200 read, then go offline and mount a cold Profile.
        transport.publicationId = 124
        transport.failBandSections = true
        try await session.observe(publicationId: 124)
        _ = try await session.viewPlayerWithSyncInfo(accountId: ukSamplePlayerId)
        await session.awaitPublicationStaging()
        #expect(session.pausedPublicationId == 124)

        router.updateConnectivity(.offline)
        let vc = UKPlayerProfileViewController(context: UKContext(session: session), accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        defer { window.isHidden = true }

        // Even with zero played instruments and zero rank cards, page-level fst.player.stale-disclosure MUST show.
        try await ukWait {
            ukView("fst.player.available", in: vc.view) != nil
                && ukView("fst.player.stale-disclosure", in: vc.view) != nil
        }
        #expect(ukView("fst.player.global-rank.Solo_Guitar.available", in: vc.view) == nil)
        #expect(ukView("fst.player.global-rank.Solo_Guitar.stale", in: vc.view) == nil)

        // Reconnect and commit pub 124: page-level stale disclosure clears once live data arrives.
        transport.failBandSections = false
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        _ = try await session.refreshPublication()
        #expect(session.publicationId == 124)
        try await ukWait {
            ukView("fst.player.stale-disclosure", in: vc.view) == nil
                && ukView("fst.player.available", in: vc.view) != nil
        }
    }

    @Test func leaderboardsAndFullRankingsSpotlightsDisclosePublicationMismatchAndGateJump() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        // Seed Ana's selected subject pack at pub 123 (Lead rank #50), then seed Top 200 global rankings
        // at pub 124 containing ONLY Ben (subject 1) so Ana is excluded from the pub-124 global table.
        let store = OfflineSQLiteStore()
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 123, leadRank: 50)
        let dirs124 = try ukMakeDirShards(publicationId: 124)
        let benPayload = ukSamplePlayerRankingJSON(
            instrument: "Solo_Guitar",
            rank: 1,
            accountId: "00000000000000000000000000000002",
            displayName: "Ben"
        )
        let rankDict124: [String: Any] = [
            "fmt": "fstc/1", "domain": "offline-rankings", "shard": "rankings/Solo_Guitar/totalscore",
            "pub": 124, "dirEpoch": 1,
            "cols": [
                "scopeKind": [0], "code": ["Solo_Guitar"], "metric": [2],
                "totalRanked": [500], "rowStart": [0], "rowCount": [1],
                "stat": [
                    "subject": [1], "rank": [1], "score": [250000], "pct": [995000],
                    "fc": [8], "played": [10], "payload": [benPayload],
                ],
            ],
        ]
        let rankRaw124 = try JSONSerialization.data(withJSONObject: rankDict124)
        let rankSha124 = SHA256.hash(data: rankRaw124).map { String(format: "%02x", $0) }.joined()
        let rankRef124 = OfflineShardRef(shardKey: "rankings/Solo_Guitar/totalscore", sha256: rankSha124, wireBytes: rankRaw124.count, rawBytes: rankRaw124.count, rows: 1)
        let rankShard124 = try OfflineShardCodec.decode(rankRaw124, ref: rankRef124, domain: "offline-rankings", dirEpoch: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.124", publicationId: 124, dirEpoch: 1, shards: dirs124.map(\.0)),
                "offline-rankings": .init(status: .ready, position: "e1.124", publicationId: 124, dirEpoch: 1, shards: [rankRef124]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs124.map { ($0.0.shardKey, $0.1) }),
                "offline-rankings": [rankRef124.shardKey: rankShard124],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.publicationId = 124
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore124, songsRoot124) = try await ukMakeSeededSongsStore(publicationId: 124)
        defer { try? FileManager.default.removeItem(at: songsRoot124) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.p2-6-spotlight.\(UUID().uuidString)"))
        let savedIdentity = try JSONEncoder().encode(
            try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana"))
        )
        defaults.set(savedIdentity, forKey: SelectedPlayerIdentity.storageKey)
        let session = FestivalSession(factory: { api }, songsStore: songsStore124, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        // 1. UIKit Leaderboards overview card surfaces the mismatched spotlight disclosure.
        let overviewVC = UKLeaderboardsViewController(context: UKContext(session: session))
        let overviewWindow = ukMount(overviewVC)
        defer { overviewWindow.isHidden = true }
        try await ukWait {
            ukView("fst.leaderboards.card.Solo_Guitar.spotlight", in: overviewVC.view) != nil
                && ukView("fst.leaderboards.card.Solo_Guitar.spotlight.stale", in: overviewVC.view) != nil
        }

        // 2. UIKit Full Rankings surfaces the spotlight footer disclosure AND disables jump on mismatch
        //    (even though rank #50 is inside the Top 200 offline page limit).
        let fullVC = UKFullRankingsViewController(
            context: UKContext(session: session),
            instrument: .lead,
            rankBy: RankingMetric.totalscore.rawValue,
            page: 1,
            focusSelected: false
        )
        let fullWindow = ukMount(fullVC)
        defer { fullWindow.isHidden = true }
        try await ukWait {
            ukView("fst.full-rankings.spotlight-footer", in: fullVC.view) != nil
                && ukView("fst.full-rankings.spotlight-footer.stale", in: fullVC.view) != nil
        }
        let jumpControl = try #require(ukView("fst.full-rankings.spotlight-jump", in: fullVC.view) as? UIControl)
        #expect(!jumpControl.isEnabled)
    }

    @Test func boardPageAtomicSnapshotCommits124BetweenRoutingAndReadingDisclosesMismatchAndGatesJump() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        func seedGlobalRankings(in store: OfflineSQLiteStore, publicationId: Int, benScore: Int) async throws {
            let dirs = try ukMakeDirShards(publicationId: publicationId)
            let benPayload = ukSamplePlayerRankingJSON(
                instrument: "Solo_Guitar",
                rank: 1,
                accountId: ukSamplePlayerIdB,
                displayName: "Ben"
            )
            let rankDict: [String: Any] = [
                "fmt": "fstc/1", "domain": "offline-rankings", "shard": "rankings/Solo_Guitar/totalscore",
                "pub": publicationId, "dirEpoch": 1,
                "cols": [
                    "scopeKind": [0], "code": ["Solo_Guitar"], "metric": [2],
                    "totalRanked": [500], "rowStart": [0], "rowCount": [1],
                    "stat": [
                        "subject": [1], "rank": [1], "score": [benScore], "pct": [995000],
                        "fc": [8], "played": [10], "payload": [benPayload],
                    ],
                ],
            ]
            let rankRaw = try JSONSerialization.data(withJSONObject: rankDict)
            let rankSha = SHA256.hash(data: rankRaw).map { String(format: "%02x", $0) }.joined()
            let rankRef = OfflineShardRef(shardKey: "rankings/Solo_Guitar/totalscore", sha256: rankSha, wireBytes: rankRaw.count, rawBytes: rankRaw.count, rows: 1)
            let rankShard = try OfflineShardCodec.decode(rankRaw, ref: rankRef, domain: "offline-rankings", dirEpoch: 1)
            _ = try await store.applyGlobal(.init(
                manifests: [
                    "offline-dir": .init(status: .ready, position: "e1.\(publicationId)", publicationId: publicationId, dirEpoch: 1, shards: dirs.map(\.0)),
                    "offline-rankings": .init(status: .ready, position: "e1.\(publicationId)", publicationId: publicationId, dirEpoch: 1, shards: [rankRef]),
                ],
                shards: [
                    "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                    "offline-rankings": [rankRef.shardKey: rankShard],
                ]
            ))
        }

        let store = OfflineSQLiteStore()
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 123, leadRank: 50)
        try await seedGlobalRankings(in: store, publicationId: 123, benScore: 250000)

        let blocking = UKBlockingOfflineReadSource(store.readStore)
        let router = DataSourceRouter(source: blocking, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.r26-p2-1-board-atomic.\(UUID().uuidString)"))
        let savedIdentity = try JSONEncoder().encode(
            try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana"))
        )
        defaults.set(savedIdentity, forKey: SelectedPlayerIdentity.storageKey)
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        // Hold the SQLite board page read AFTER routing observed pub 123, commit pub 124 while held, then release.
        blocking.suspendNextRankingsPage()
        let boardTask = Task {
            try await session.rankings(instrument: .lead, rankBy: .totalscore, page: 1, pageSize: 25)
        }
        try await ukWait { blocking.isRankingsPageSuspended }
        try await seedGlobalRankings(in: store, publicationId: 124, benScore: 300000)
        blocking.resumeRankingsPage()

        let boardResult = try await boardTask.value
        #expect(boardResult.publicationId == 124)
        #expect(boardResult.observedPublicationId == 124)
        #expect(boardResult.isStale)

        // Now verify Full Rankings discloses the mismatch and disables spotlight jump when board commits pub 124
        // between routing (123) and reading while Ana's spotlight pack stays at pub 123.
        try await seedGlobalRankings(in: store, publicationId: 123, benScore: 250000)
        blocking.suspendNextRankingsPage()
        let fullVC = UKFullRankingsViewController(
            context: UKContext(session: session),
            instrument: .lead,
            rankBy: RankingMetric.totalscore.rawValue,
            page: 1,
            focusSelected: false
        )
        let fullWindow = ukMount(fullVC)
        defer { fullWindow.isHidden = true }
        try await ukWait { blocking.isRankingsPageSuspended }
        try await seedGlobalRankings(in: store, publicationId: 124, benScore: 300000)
        blocking.resumeRankingsPage()

        try await ukWait {
            ukView("fst.full-rankings.spotlight-footer", in: fullVC.view) != nil
                && ukView("fst.full-rankings.spotlight-footer.stale", in: fullVC.view) != nil
        }
        let jumpControl = try #require(ukView("fst.full-rankings.spotlight-jump", in: fullVC.view) as? UIControl)
        #expect(!jumpControl.isEnabled)
    }

    @Test func mountedLiveProfileRetainsPausedDisclosureWhenGoingOfflineAndClearsOnRecovery() async throws {
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        transport.publicationId = 123
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.r26-p2-2-live-offline.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // Mount a live, non-stale pub-123 Profile for the selected player while online.
        _ = try await session.catalog(preferCommitted: false)
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let ana123 = try await session.viewPlayer(anaResult)
        try session.selectPlayer(anaResult, from: ana123)

        let vc = UKPlayerProfileViewController(context: UKContext(session: session), accountId: ukSamplePlayerId, displayName: "Ana")
        let window = ukMount(vc)
        defer { window.isHidden = true }
        try await ukWait {
            ukView("fst.player.available", in: vc.view) != nil
                && ukView("fst.player.syncing-notice", in: vc.view) == nil
                && ukView("fst.player.stale-disclosure", in: vc.view) == nil
        }

        // Advance to pub 124 with pending 202 and blocked staging: online shows syncing-notice.
        transport.publicationId = 124
        transport.failBandSections = true
        transport.returnPlayer202 = true
        try await session.observe(publicationId: 124)
        _ = try await session.viewPlayerWithSyncInfo(accountId: ukSamplePlayerId)
        await session.awaitPublicationStaging()
        #expect(session.isSelectedPlayerPendingSyncing(accountId: ukSamplePlayerId))
        try await ukWait {
            ukView("fst.player.syncing-notice", in: vc.view) != nil
        }

        // Go offline: syncing-notice must yield to fst.player.stale-disclosure (never silently drop disclosure).
        router.updateConnectivity(.offline)
        try await ukWait {
            ukView("fst.player.available", in: vc.view) != nil
                && ukView("fst.player.syncing-notice", in: vc.view) == nil
                && ukView("fst.player.stale-disclosure", in: vc.view) != nil
        }

        // Reconnect and recover pub 124: stale-disclosure clears once live pub-124 Profile arrives.
        transport.returnPlayer202 = false
        transport.failBandSections = false
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        _ = try await session.refreshPublication()
        #expect(session.publicationId == 124)
        try await ukWait {
            ukView("fst.player.available", in: vc.view) != nil
                && ukView("fst.player.stale-disclosure", in: vc.view) == nil
                && ukView("fst.player.syncing-notice", in: vc.view) == nil
        }
    }

    @Test func unrankedSpotlightAndProfileCardDisclosePublicationMismatchInsteadOfUnqualifiedUnranked() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        // Seed pub-123 selected player pack (Ana) + pub-123 global Lead board (Ben only, excluding Ana).
        let store = OfflineSQLiteStore()
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 123, leadRank: 50)
        let dirs123 = try ukMakeDirShards(publicationId: 123)
        let benPayload123 = ukSamplePlayerRankingJSON(
            instrument: "Solo_Guitar",
            rank: 1,
            accountId: ukSamplePlayerIdB,
            displayName: "Ben"
        )
        let rankDict123: [String: Any] = [
            "fmt": "fstc/1", "domain": "offline-rankings", "shard": "rankings/Solo_Guitar/totalscore",
            "pub": 123, "dirEpoch": 1,
            "cols": [
                "scopeKind": [0], "code": ["Solo_Guitar"], "metric": [2],
                "totalRanked": [500], "rowStart": [0], "rowCount": [1],
                "stat": [
                    "subject": [1], "rank": [1], "score": [250000], "pct": [995000],
                    "fc": [8], "played": [10], "payload": [benPayload123],
                ],
            ],
        ]
        let rankRaw123 = try JSONSerialization.data(withJSONObject: rankDict123)
        let rankSha123 = SHA256.hash(data: rankRaw123).map { String(format: "%02x", $0) }.joined()
        let rankRef123 = OfflineShardRef(shardKey: "rankings/Solo_Guitar/totalscore", sha256: rankSha123, wireBytes: rankRaw123.count, rawBytes: rankRaw123.count, rows: 1)
        let rankShard123 = try OfflineShardCodec.decode(rankRaw123, ref: rankRef123, domain: "offline-rankings", dirEpoch: 1)
        _ = try await store.applyGlobal(.init(
            manifests: [
                "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: dirs123.map(\.0)),
                "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [rankRef123]),
            ],
            shards: [
                "offline-dir": Dictionary(uniqueKeysWithValues: dirs123.map { ($0.0.shardKey, $0.1) }),
                "offline-rankings": [rankRef123.shardKey: rankShard123],
            ]
        ))

        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = UKTransitionTransport()
        // Service is now on pub 124; live profile & global board fail (falling back to pub-123 local data)
        // while live per-instrument ranking returns HTTP 404 (.unranked) at pub 124.
        transport.publicationId = 124
        transport.failPlayerProfile = true
        transport.failGlobalBoard = true
        transport.returnPlayerRanking404 = true
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 124)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.r26-p2-3-unranked-mismatch.\(UUID().uuidString)"))
        let savedIdentity = try JSONEncoder().encode(
            try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana"))
        )
        defaults.set(savedIdentity, forKey: SelectedPlayerIdentity.storageKey)
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // 1. Profile InstrumentStatsCard (end-to-end via UKPlayerProfileViewController):
        //    retained pub-123 Profile + live pub-124 HTTP 404 (.unranked) MUST render paused + stale disclosure
        //    and NOT unqualified "Unranked".
        let mismatchRank = try await session.playerInstrumentRanking(instrument: .lead, accountId: ukSamplePlayerId)
        #expect(mismatchRank.ranking == nil)
        #expect(mismatchRank.state == .unranked)
        #expect(mismatchRank.observedPublicationId == 124)
        let phase = try #require(ProfileExtrasLoader.rankPhase(.success(mismatchRank), expectedPublicationId: 123))
        #expect(phase.provenance?.publicationMismatch == true)
        #expect(PlayerProfileTiles.rankPhaseIdentifier(phase) == "paused")

        let profileVC = UKPlayerProfileViewController(context: UKContext(session: session), accountId: ukSamplePlayerId, displayName: "Ana")
        let profileWindow = ukMount(profileVC)
        defer { profileWindow.isHidden = true }
        try await ukWait {
            ukView("fst.player.available", in: profileVC.view) != nil
                && ukView("fst.player.global-rank.Solo_Guitar.paused", in: profileVC.view) != nil
                && ukView("fst.player.global-rank.Solo_Guitar.stale", in: profileVC.view) != nil
        }
        #expect(ukView("fst.player.global-rank.Solo_Guitar.unranked", in: profileVC.view) == nil)
        func collectLabelTexts(in root: UIView) -> [String] {
            var texts: [String] = []
            if let label = root as? UILabel, let text = label.text { texts.append(text) }
            for sub in root.subviews { texts.append(contentsOf: collectLabelTexts(in: sub)) }
            return texts
        }
        let pausedTile = try #require(ukView("fst.player.global-rank.Solo_Guitar.paused", in: profileVC.view))
        #expect(!collectLabelTexts(in: pausedTile).contains("Unranked"))

        // 2. Leaderboards overview card: pub-123 fallback board + live pub-124 HTTP 404 (.unranked) spotlight
        //    MUST disclose mismatch (.stale) instead of unqualified "Not yet ranked" (.unranked).
        let overviewVC = UKLeaderboardsViewController(context: UKContext(session: session))
        let overviewWindow = ukMount(overviewVC)
        defer { overviewWindow.isHidden = true }
        try await ukWait {
            ukView("fst.leaderboards.card.Solo_Guitar.spotlight.stale", in: overviewVC.view) != nil
        }
        #expect(ukView("fst.leaderboards.card.Solo_Guitar.spotlight.unranked", in: overviewVC.view) == nil)
        #expect(ukView("fst.leaderboards.card.Solo_Guitar.spotlight", in: overviewVC.view) == nil)

        // 3. Full Rankings footer: pub-123 fallback board + live pub-124 HTTP 404 (.unranked) spotlight
        //    MUST disclose mismatch (.stale) instead of unqualified "Not yet ranked" (.unranked).
        let fullVC = UKFullRankingsViewController(
            context: UKContext(session: session),
            instrument: .lead,
            rankBy: RankingMetric.totalscore.rawValue,
            page: 1,
            focusSelected: false
        )
        let fullWindow = ukMount(fullVC)
        defer { fullWindow.isHidden = true }
        try await ukWait {
            ukView("fst.full-rankings.spotlight-footer.stale", in: fullVC.view) != nil
        }
        #expect(ukView("fst.full-rankings.spotlight-footer.unranked", in: fullVC.view) == nil)
        #expect(ukView("fst.full-rankings.spotlight-footer", in: fullVC.view) == nil)
    }
    @Test("WS-6: profile negative provenance remains paused without a board publication")
    func ws6NegativeRankProvenance() throws {
        let unverified = PlayerInstrumentRankingPayload(ranking: nil, state: .unranked, publicationId: nil,
            observedPublicationId: 123, negativeProvenance: .unverified(observed: 123))
        let verified = PlayerInstrumentRankingPayload(ranking: nil, state: .unranked, publicationId: 123,
            observedPublicationId: 123, negativeProvenance: .verified(publicationId: 123))
        for expected in [nil, 123, 124] as [Int?] {
            let phase = try #require(ProfileExtrasLoader.rankPhase(.success(unverified), expectedPublicationId: expected))
            #expect(phase.provenance?.publicationMismatch == true)
            #expect(PlayerProfileTiles.rankPhaseIdentifier(phase) == "paused")
        }
        let phase = try #require(ProfileExtrasLoader.rankPhase(.success(verified), expectedPublicationId: nil))
        #expect(phase.provenance?.publicationMismatch == false)
        #expect(InstrumentStatsCard.RankProvenance.spotlightDisclosure(for: verified, boardPublicationId: nil, isOffline: false) == nil)
        #expect(InstrumentStatsCard.RankProvenance.spotlightDisclosure(for: unverified, boardPublicationId: nil, isOffline: false)?.publicationMismatch == true)
        let available = PlayerInstrumentRankingPayload(ranking: nil, state: .available, publicationId: nil, observedPublicationId: 123)
        #expect(ProfileExtrasLoader.rankPhase(.success(available), expectedPublicationId: 123)?.provenance?.publicationMismatch == false)
    }

    @Test("WS-6: publication-store projections wake only for observable changes")
    func ws6PublicationStoreProjections() async throws {
        let store = PublicationSessionStore()
        let player = try SelectedPlayerIdentity(searchResult: .init(accountId: ukSamplePlayerId, displayName: "Ana"))
        store.dispatch(.acceptInitialCatalogPublication(123))
        store.dispatch(.selectPlayer(identity: player, observedPublicationId: 123, provenPublicationId: 123))
        store.dispatch(.observePublication(124, retryPaused: false))
        var revisions: [Int] = []
        let observations = UKObservationBag()
        observations.observe {
            _ = store.isSelectedPlayerPendingSyncing(accountId: ukSamplePlayerId)
            revisions.append(store.pendingSelectedPlayerReadRevision)
        }
        #expect(revisions == [0])
        guard case let .profileReadStarted(seq, selection, _, _) = store.dispatch(.beginProfileRead(accountId: ukSamplePlayerId)) else {
            Issue.record("Expected profile read stamp"); return
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(revisions == [0])
        let payload = PlayerProfilePayload(profile: .init(accountId: ukSamplePlayerId, displayName: "Ana", scores: []),
            state: .syncing, publicationId: 124, observedPublicationId: 124)
        store.dispatch(.recordPendingSelectedPlayerRead(accountId: ukSamplePlayerId, payload: payload,
            startedIdentity: player, startedSelectionRevision: selection, startedReadSeq: seq))
        try await ukWait { revisions.contains(1) }
        #expect(store.isSelectedPlayerPendingSyncing(accountId: ukSamplePlayerId))
        store.dispatch(.commitPublication(target: 124, expectedSelectionRevision: selection, playerIdentity: player,
            playerState: .syncing, playerHasValidScores: false, playerReadSeq: seq, bandIdentity: nil, bandHasValidScores: false))
        try await ukWait { revisions.contains(2) }
        #expect(!store.isSelectedPlayerPendingSyncing(accountId: ukSamplePlayerId))
        observations.removeAll()
    }

    @Test("WS-6: held-read instrument, combo, and band rankings preserve live-first and reconciled clamped fallback")
    func ws6HeldReadRankingsLiveFirstAndReconciledFallback() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        final class ClosureTransport: HTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var handler: @Sendable (URLRequest) async throws -> HTTPResult
            init(_ handler: @escaping @Sendable (URLRequest) async throws -> HTTPResult) { self.handler = handler }
            func setHandler(_ handler: @escaping @Sendable (URLRequest) async throws -> HTTPResult) {
                lock.lock(); self.handler = handler; lock.unlock()
            }
            private func currentHandler() -> @Sendable (URLRequest) async throws -> HTTPResult {
                lock.lock(); defer { lock.unlock() }; return handler
            }
            func send(_ request: URLRequest) async throws -> HTTPResult {
                try await currentHandler()(request)
            }
        }

        func bandEntryJSON(score: Int = 420_000) -> String {
            """
            {"bandId":"\(ukSampleBandId)","teamKey":"\(ukSampleTeamKey)","teamMembers":[
             {"accountId":"\(ukSamplePlayerId)","displayName":"Ana","instruments":["Solo_Guitar"]},
             {"accountId":"\(ukSamplePlayerIdB)","displayName":"Ben","instruments":["Solo_Bass"]}
            ],"songsPlayed":10,"totalChartedSongs":10,"coverage":1.0,"rawSkillRating":0.95,
             "adjustedSkillRating":0.95,"adjustedSkillRank":1,"weightedRating":0.95,"weightedRank":1,
             "fcRate":0.8,"fcRateRank":1,"totalScore":\(score),"totalScoreRank":1,"avgAccuracy":99.0,
             "fullComboCount":8,"avgStars":5.0,"bestRank":1,"avgRank":1.0}
            """
        }

        func comboEntryJSON(score: Int = 310_000) -> String {
            """
            {"rank":1,"accountId":"\(ukSamplePlayerId)","displayName":"Ana","adjustedRating":0.9,
             "weightedRating":0.9,"fcRate":0.8,"totalScore":\(score),"maxScorePercent":0.99,
             "songsPlayed":10,"totalChartedSongs":10,"fullComboCount":8,"computedAt":"2026-10-10T00:00:00Z"}
            """
        }

        func seedAllRankings(in store: OfflineSQLiteStore, publicationId: Int, localCount: Int = 1) async throws {
            let dirs = try ukMakeDirShards(publicationId: publicationId)
            let soloPayload = ukSamplePlayerRankingJSON(instrument: "Solo_Guitar", rank: 1, accountId: ukSamplePlayerId, displayName: "Ana")
            let comboPayload = comboEntryJSON()
            let bandPayload = bandEntryJSON()
            let subjects = Array(repeating: 0, count: localCount)
            let ranks = Array(1...localCount)
            let scores = Array(repeating: 250_000, count: localCount)
            let pcts = Array(repeating: 995_000, count: localCount)
            let fcs = Array(repeating: 8, count: localCount)
            let played = Array(repeating: 10, count: localCount)

            func makeShard(key: String, scopeKind: Int, code: String, payload: String) throws -> (OfflineShardRef, OfflineShard) {
                let dict: [String: Any] = [
                    "fmt": "fstc/1", "domain": "offline-rankings", "shard": key,
                    "pub": publicationId, "dirEpoch": 1,
                    "cols": [
                        "scopeKind": [scopeKind], "code": [code], "metric": [2],
                        "totalRanked": [500], "rowStart": [0], "rowCount": [localCount],
                        "stat": [
                            "subject": subjects, "rank": ranks, "score": scores, "pct": pcts,
                            "fc": fcs, "played": played, "payload": Array(repeating: payload, count: localCount),
                        ],
                    ],
                ]
                let raw = try JSONSerialization.data(withJSONObject: dict)
                let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
                let ref = OfflineShardRef(shardKey: key, sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: localCount)
                return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-rankings", dirEpoch: 1))
            }

            let solo = try makeShard(key: "rankings/Solo_Guitar/totalscore", scopeKind: 0, code: "Solo_Guitar", payload: soloPayload)
            let combo = try makeShard(key: "rankings/03/totalscore", scopeKind: 0, code: "03", payload: comboPayload)
            let band = try makeShard(key: "rankings/Band_Duets/totalscore", scopeKind: 1, code: "Band_Duets", payload: bandPayload)
            _ = try await store.applyGlobal(.init(
                manifests: [
                    "offline-dir": .init(status: .ready, position: "e1.\(publicationId)", publicationId: publicationId, dirEpoch: 1, shards: dirs.map(\.0)),
                    "offline-rankings": .init(status: .ready, position: "e1.\(publicationId)", publicationId: publicationId, dirEpoch: 1, shards: [solo.0, combo.0, band.0]),
                ],
                shards: [
                    "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                    "offline-rankings": [solo.0.shardKey: solo.1, combo.0.shardKey: combo.1, band.0.shardKey: band.1],
                ]
            ))
        }

        let store = OfflineSQLiteStore()
        try await seedAllRankings(in: store, publicationId: 123, localCount: 1)
        let blocking = UKBlockingOfflineReadSource(store.readStore)
        let router = DataSourceRouter(source: blocking, settleInterval: .milliseconds(30))
        let transport = ClosureTransport { req in
            let path = req.url?.path ?? ""
            if path == "/api/publication" {
                return HTTPResult(status: 200, data: Data(#"{"contractVersion":1,"publicationId":124,"publishedScrapeId":124,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8))
            }
            throw URLError(.timedOut)
        }
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-held-rankings.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        // Advance session to pub 124 while a clamped page-2 read (initial route = .localClampedPage(1)) is suspended.
        // Live HTTP times out -> MUST preserve fallbackPage=1 and serve stale clamped page 1 (NOT drop fallback as .none).
        let combo = try #require(RankingCombo(instruments: [.lead, .bass]))
        blocking.suspendNextRankingsPage()
        let soloTask = Task { try await session.rankings(instrument: .lead, rankBy: .totalscore, page: 2, pageSize: 25) }
        try await ukWait { blocking.isRankingsPageSuspended }
        try await session.observe(publicationId: 124)
        blocking.resumeRankingsPage()
        let soloFallback = try await soloTask.value
        #expect(soloFallback.page == 1)
        #expect(soloFallback.isStale)
        #expect(soloFallback.publicationId == 123)
        #expect(soloFallback.rankings.totalAccounts == 1)

        // Same initial .localClampedPage -> stale mid-read -> live timeout fallback for COMBO rankings.
        let session2 = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        blocking.suspendNextRankingsPage()
        let comboTask = Task { try await session2.rankings(scope: .combo(combo), rankBy: .totalscore, page: 2, pageSize: 25) }
        try await ukWait { blocking.isRankingsPageSuspended }
        try await session2.observe(publicationId: 124)
        blocking.resumeRankingsPage()
        let comboFallback = try await comboTask.value
        #expect(comboFallback.page == 1)
        #expect(comboFallback.isStale)
        #expect(comboFallback.publicationId == 123)
        #expect(comboFallback.rankings.totalAccounts == 1)

        // Same initial .localClampedPage -> stale mid-read -> live timeout fallback for BAND rankings.
        let session3 = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        blocking.suspendNextBandRankingsPage()
        let bandTask = Task { try await session3.bandRankings(bandType: .duets, rankBy: .totalscore, page: 2, pageSize: 25) }
        try await ukWait { blocking.isBandRankingsPageSuspended }
        try await session3.observe(publicationId: 124)
        blocking.resumeBandRankingsPage()
        let bandFallback = try await bandTask.value
        #expect(bandFallback.page == 1)
        #expect(bandFallback.isStale)
        #expect(bandFallback.publicationId == 123)
        #expect(bandFallback.rankings.totalTeams == 1)

        // Live-first verification: when live HTTP succeeds after mid-read publication advance, live pub-124 wins.
        let liveBandWire = #"{"bandType":"Band_Duets","rankBy":"totalscore","page":2,"pageSize":25,"totalTeams":50,"entries":[\#(bandEntryJSON(score: 999_000))]}"#
        transport.setHandler { req in
            let path = req.url?.path ?? ""
            if path == "/api/publication" {
                return HTTPResult(status: 200, data: Data(#"{"contractVersion":1,"publicationId":124,"publishedScrapeId":124,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8))
            }
            if path == "/api/rankings/bands/Band_Duets" {
                return HTTPResult(status: 200, data: Data(liveBandWire.utf8), headers: ["X-FST-Publication-Id": "124"])
            }
            throw URLError(.badServerResponse)
        }
        let session4 = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        blocking.suspendNextBandRankingsPage()
        let liveBandTask = Task { try await session4.bandRankings(bandType: .duets, rankBy: .totalscore, page: 2, pageSize: 25) }
        try await ukWait { blocking.isBandRankingsPageSuspended }
        try await session4.observe(publicationId: 124)
        blocking.resumeBandRankingsPage()
        let liveBand = try await liveBandTask.value
        #expect(liveBand.page == 2)
        #expect(!liveBand.isStale)
        #expect(liveBand.publicationId == 124)
        #expect(liveBand.rankings.entries.first?.totalScore == 999_000)
    }

    @Test("WS-6: song solo and band boards reconcile atomic rollover shrinkage and leeway truncation")
    func ws6SongSoloAndBandBoardAtomicRollover() async throws {
        let prevBoards = UserDefaults.standard.object(forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        defer {
            if let prevBoards { UserDefaults.standard.set(prevBoards, forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
        }

        final class TimeoutTransport: HTTPTransport, @unchecked Sendable {
            func send(_ request: URLRequest) async throws -> HTTPResult {
                if request.url?.path == "/api/publication" {
                    return HTTPResult(status: 200, data: Data(#"{"contractVersion":1,"publicationId":125,"publishedScrapeId":125,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8))
                }
                throw URLError(.timedOut)
            }
        }

        func seedSongBoards(
            in store: OfflineSQLiteStore,
            publicationId: Int,
            soloRowCount: Int,
            soloLocalEntries: Int,
            bandRowCount: Int,
            bandLocalEntries: Int
        ) async throws {
            let dirs = try ukMakeDirShards(publicationId: publicationId)
            let soloDict: [String: Any] = [
                "fmt": "fstc/1", "domain": "offline-boards", "shard": "inst:0:b0",
                "pub": publicationId, "dirEpoch": 1,
                "cols": [
                    "songId": ["song-1"], "reportedTotalEntries": [soloLocalEntries], "localEntries": [soloLocalEntries],
                    "showTotals": [1], "rawMaxScore": [NSNull()], "leewayRemovedAbove": [NSNull()], "leewayExact": [NSNull()],
                    "rowStart": [0], "rowCount": [soloRowCount],
                    "row": [
                        "account": Array(repeating: 0, count: soloRowCount),
                        "rank": Array(1...soloRowCount),
                        "apiRank": Array(repeating: NSNull(), count: soloRowCount),
                        "score": (0..<soloRowCount).map { 100_000 - $0 },
                        "accuracy": Array(repeating: 99, count: soloRowCount),
                        "fl": Array(repeating: 2, count: soloRowCount),
                        "season": Array(repeating: NSNull(), count: soloRowCount),
                        "pct": Array(repeating: NSNull(), count: soloRowCount),
                    ],
                ],
            ]
            let soloRaw = try JSONSerialization.data(withJSONObject: soloDict)
            let soloSha = SHA256.hash(data: soloRaw).map { String(format: "%02x", $0) }.joined()
            let soloRef = OfflineShardRef(shardKey: "inst:0:b0", sha256: soloSha, wireBytes: soloRaw.count, rawBytes: soloRaw.count, rows: soloRowCount)
            let soloShard = try OfflineShardCodec.decode(soloRaw, ref: soloRef, domain: "offline-boards", dirEpoch: 1)

            let bandRowCols: [String: Any] = [
                "band": Array(repeating: 0, count: bandRowCount),
                "rank": Array(1...bandRowCount),
                "score": (0..<bandRowCount).map { 200_000 - $0 },
                "accuracy": Array(repeating: 99, count: bandRowCount),
                "fl": Array(repeating: 34, count: bandRowCount),
                "season": Array(repeating: NSNull(), count: bandRowCount),
                "pct": Array(repeating: NSNull(), count: bandRowCount),
                "memberStart": Array(0..<bandRowCount),
                "memberCount": Array(repeating: 1, count: bandRowCount),
            ]
            let bandMemberCols: [String: Any] = [
                "slot": Array(repeating: 0, count: bandRowCount),
                "account": Array(repeating: 0, count: bandRowCount),
                "instrument": Array(repeating: 0, count: bandRowCount),
                "score": Array(repeating: 100_000, count: bandRowCount),
                "accuracy": Array(repeating: 99, count: bandRowCount),
                "fl": Array(repeating: 28, count: bandRowCount),
                "season": Array(repeating: NSNull(), count: bandRowCount),
            ]
            let bandCols: [String: Any] = [
                "songId": ["song-1"], "reportedTotalEntries": [bandLocalEntries], "localEntries": [bandLocalEntries],
                "showTotals": [1], "rowStart": [0], "rowCount": [bandRowCount],
                "row": bandRowCols,
                "member": bandMemberCols,
            ]
            let bandDict: [String: Any] = [
                "fmt": "fstc/1", "domain": "offline-bandboards", "shard": "band:0:b0",
                "pub": publicationId, "dirEpoch": 1,
                "cols": bandCols,
            ]
            let bandRaw = try JSONSerialization.data(withJSONObject: bandDict)
            let bandSha = SHA256.hash(data: bandRaw).map { String(format: "%02x", $0) }.joined()
            let bandRef = OfflineShardRef(shardKey: "band:0:b0", sha256: bandSha, wireBytes: bandRaw.count, rawBytes: bandRaw.count, rows: bandRowCount)
            let bandShard = try OfflineShardCodec.decode(bandRaw, ref: bandRef, domain: "offline-bandboards", dirEpoch: 1)

            _ = try await store.applyGlobal(.init(
                manifests: [
                    "offline-dir": .init(status: .ready, position: "e1.\(publicationId)", publicationId: publicationId, dirEpoch: 1, shards: dirs.map(\.0)),
                    "offline-boards": .init(status: .ready, position: "e1.\(publicationId)", publicationId: publicationId, dirEpoch: 1, shards: [soloRef]),
                    "offline-bandboards": .init(status: .ready, position: "e1.\(publicationId)", publicationId: publicationId, dirEpoch: 1, shards: [bandRef]),
                ],
                shards: [
                    "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                    "offline-boards": [soloRef.shardKey: soloShard],
                    "offline-bandboards": [bandRef.shardKey: bandShard],
                ]
            ))
        }

        let store = OfflineSQLiteStore()
        try await seedSongBoards(in: store, publicationId: 123, soloRowCount: 30, soloLocalEntries: 30, bandRowCount: 30, bandLocalEntries: 30)
        let blocking = UKBlockingOfflineReadSource(store.readStore)
        let router = DataSourceRouter(source: blocking, settleInterval: .milliseconds(30))
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: TimeoutTransport())
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-song-boards.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        // 1. Direct local solo board rollover: routing sees 30 rows (pub 123, page 2 valid); while suspended,
        //    SQLite shrinks to 10 exhausted rows at pub 124 -> MUST clamp to page 1 with atomic publicationId 124.
        blocking.suspendNextSoloBoard()
        let soloTask = Task { try await session.leaderboard(songId: "song-1", instrument: .lead, page: 2, top: 25, leeway: nil) }
        try await ukWait { blocking.isSoloBoardSuspended }
        try await seedSongBoards(in: store, publicationId: 124, soloRowCount: 10, soloLocalEntries: 10, bandRowCount: 30, bandLocalEntries: 30)
        blocking.resumeSoloBoard()
        let soloResult = try await soloTask.value
        #expect(soloResult.page == 1)
        #expect(soloResult.publicationId == 124)
        #expect(soloResult.leaderboard.entries.count == 10)

        // 2. Direct local band board rollover: routing sees 30 rows (pub 124, page 2 valid); while suspended,
        //    SQLite shrinks to 8 exhausted rows at pub 125 -> MUST clamp to page 1 with atomic publicationId 125.
        blocking.suspendNextBandBoard()
        let bandTask = Task { try await session.songBandLeaderboard(songId: "song-1", bandType: .duets, page: 2, pageSize: 25) }
        try await ukWait { blocking.isBandBoardSuspended }
        try await seedSongBoards(in: store, publicationId: 125, soloRowCount: 10, soloLocalEntries: 10, bandRowCount: 8, bandLocalEntries: 8)
        blocking.resumeBandBoard()
        let bandResult = try await bandTask.value
        #expect(bandResult.page == 1)
        #expect(bandResult.publicationId == 125)
        #expect(bandResult.leaderboard.entries.count == 8)

        // 3. Online transport-failure fallback with non-exhausted truncated solo board (10 stored < 50 localEntries):
        //    routing sees pub 125, live times out -> MUST NOT clamp truncated board; MUST rethrow transport error.
        try await seedSongBoards(in: store, publicationId: 125, soloRowCount: 10, soloLocalEntries: 50, bandRowCount: 8, bandLocalEntries: 8)
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        await #expect(throws: URLError.self) {
            _ = try await session.leaderboard(songId: "song-1", instrument: .lead, page: 2, top: 25, leeway: nil)
        }

        // 4. Online transport-failure fallback for songBandLeaderboard across a rollover:
        //    session observes pub 126 while local band board is pub 125 with 8 exhausted rows ->
        //    live times out -> MUST fall back to clamped page 1 with atomic publicationId 125 and isStale == true.
        session.setPublicationForTesting(publicationId: 125, pendingPublicationId: 126)
        let bandFallback = try await session.songBandLeaderboard(songId: "song-1", bandType: .duets, page: 2, pageSize: 25)
        #expect(bandFallback.page == 1)
        #expect(bandFallback.publicationId == 125)
        #expect(bandFallback.isStale == true)
        #expect(bandFallback.leaderboard.entries.count == 8)

        // 5. Online transport-failure fallback for non-exhausted truncated songBandLeaderboard (8 stored < 50 localEntries):
        //    live times out -> MUST NOT clamp truncated board; MUST rethrow transport error.
        try await seedSongBoards(in: store, publicationId: 125, soloRowCount: 10, soloLocalEntries: 50, bandRowCount: 8, bandLocalEntries: 50)
        await #expect(throws: URLError.self) {
            _ = try await session.songBandLeaderboard(songId: "song-1", bandType: .duets, page: 2, pageSize: 25)
        }
    }

    @Test("WS-6: combined Song Detail band previews reconcile post-read state and show UIKit freshness disclosure")
    func ws6CombinedSongDetailBandPreviewsReconciliationAndDisclosure() async throws {
        let prevBoards = UserDefaults.standard.object(forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        defer {
            if let prevBoards { UserDefaults.standard.set(prevBoards, forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
        }

        final class CombinedBandTransport: HTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var _fail = false
            private var _pub = 124
            private var _hits = 0
            var fail: Bool {
                get { lock.withLock { _fail } }
                set { lock.withLock { _fail = newValue } }
            }
            var pub: Int {
                get { lock.withLock { _pub } }
                set { lock.withLock { _pub = newValue } }
            }
            var hits: Int { lock.withLock { _hits } }

            func send(_ request: URLRequest) async throws -> HTTPResult {
                let (shouldFail, p) = lock.withLock {
                    if request.url?.path != "/api/publication" { _hits += 1 }
                    return (_fail, _pub)
                }
                if request.url?.path == "/api/publication" {
                    return HTTPResult(status: 200, data: Data(#"{"contractVersion":1,"publicationId":\#(p),"publishedScrapeId":\#(p),"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8))
                }
                if shouldFail { throw URLError(.timedOut) }
                let body = """
                {"songId":"song-1","bands":[
                  {"bandType":"Band_Duets","entries":[],"count":0,"totalEntries":0,"showTotals":true},
                  {"bandType":"Band_Trios","entries":[],"count":0,"totalEntries":0,"showTotals":true},
                  {"bandType":"Band_Quad","entries":[],"count":0,"totalEntries":0,"showTotals":true}
                ]}
                """
                return ukOKJSON(body, publicationId: p)
            }
        }

        func seedAllBandPreviews(in store: OfflineSQLiteStore, publicationId: Int, triosRowCount: Int = 3, triosLocalEntries: Int = 3) async throws {
            let dirs = try ukMakeDirShards(publicationId: publicationId)
            var refs: [OfflineShardRef] = []
            var shards: [String: OfflineShard] = [:]
            for (index, band) in BandType.allCases.enumerated() {
                let rows = band == .trios ? triosRowCount : 3
                let localEntries = band == .trios ? triosLocalEntries : 3
                let key = "band:\(index):b0"
                let bandRowCols: [String: Any] = [
                    "band": Array(repeating: 0, count: rows),
                    "rank": Array(1...rows),
                    "score": (0..<rows).map { 200_000 - $0 },
                    "accuracy": Array(repeating: 99, count: rows),
                    "fl": Array(repeating: 34, count: rows),
                    "season": Array(repeating: NSNull(), count: rows),
                    "pct": Array(repeating: NSNull(), count: rows),
                    "memberStart": Array(0..<rows),
                    "memberCount": Array(repeating: 1, count: rows),
                ]
                let bandMemberCols: [String: Any] = [
                    "slot": Array(repeating: 0, count: rows),
                    "account": Array(repeating: 0, count: rows),
                    "instrument": Array(repeating: 0, count: rows),
                    "score": Array(repeating: 100_000, count: rows),
                    "accuracy": Array(repeating: 99, count: rows),
                    "fl": Array(repeating: 28, count: rows),
                    "season": Array(repeating: NSNull(), count: rows),
                ]
                let bandCols: [String: Any] = [
                    "songId": ["song-1"], "reportedTotalEntries": [localEntries], "localEntries": [localEntries],
                    "showTotals": [1], "rowStart": [0], "rowCount": [rows],
                    "row": bandRowCols,
                    "member": bandMemberCols,
                ]
                let dict: [String: Any] = [
                    "fmt": "fstc/1", "domain": "offline-bandboards", "shard": key,
                    "pub": publicationId, "dirEpoch": 1, "cols": bandCols,
                ]
                let raw = try JSONSerialization.data(withJSONObject: dict)
                let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
                let ref = OfflineShardRef(shardKey: key, sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: rows)
                refs.append(ref)
                shards[key] = try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-bandboards", dirEpoch: 1)
            }
            _ = try await store.applyGlobal(.init(
                manifests: [
                    "offline-dir": .init(status: .ready, position: "e1.\(publicationId)", publicationId: publicationId, dirEpoch: 1, shards: dirs.map(\.0)),
                    "offline-bandboards": .init(status: .ready, position: "e1.\(publicationId)", publicationId: publicationId, dirEpoch: 1, shards: refs),
                ],
                shards: [
                    "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                    "offline-bandboards": shards,
                ]
            ))
        }

        let store = OfflineSQLiteStore()
        try await seedAllBandPreviews(in: store, publicationId: 123)
        let blocking = UKBlockingOfflineReadSource(store.readStore)
        let router = DataSourceRouter(source: blocking, settleInterval: .milliseconds(30))
        let transport = CombinedBandTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-combined-bands.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: nil)
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }

        // 1. Held read: pre-route sees fresh local pub 123; while suspended, pub 124 becomes pending ->
        //    post-read reconciliation MUST retry live first and return pub 124 fresh!
        blocking.suspendNextBandBoard()
        let liveTask = Task { try await session.songBandLeaderboards(songId: "song-1", accountId: nil) }
        try await ukWait { blocking.isBandBoardSuspended }
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: 124)
        blocking.resumeBandBoard()
        let livePayload = try await liveTask.value
        #expect(livePayload.publicationId == 124)
        #expect(livePayload.isStale == false)
        #expect(transport.hits == 1)

        // 2. Same held-read rollover when live transport fails -> falls back to reconciled stale local pub 123.
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: nil)
        transport.fail = true
        blocking.suspendNextBandBoard()
        let fallbackTask = Task { try await session.songBandLeaderboards(songId: "song-1", accountId: nil) }
        try await ukWait { blocking.isBandBoardSuspended }
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: 124)
        blocking.resumeBandBoard()
        let stalePayload = try await fallbackTask.value
        #expect(stalePayload.publicationId == 123)
        #expect(stalePayload.isStale == true)
        #expect(stalePayload.response.bands.count == 3)

        // 3. Non-exhausted < 10 coverage on Trios (4 stored < 50 localEntries): MUST NOT be accepted offline or as fallback!
        try await seedAllBandPreviews(in: store, publicationId: 123, triosRowCount: 4, triosLocalEntries: 50)
        await #expect(throws: URLError.self) {
            _ = try await session.songBandLeaderboards(songId: "song-1", accountId: nil)
        }
        router.updateConnectivity(.offline)
        await #expect(throws: OfflineRoutingError.self) {
            _ = try await session.songBandLeaderboards(songId: "song-1", accountId: nil)
        }

        // 4. Mounted UKSongBandPreviewView retains payload freshness & reactively updates disclosure across staging, commit, and offline flip!
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: nil)
        let song = try JSONDecoder().decode(Song.self, from: Data(#"{"songId":"song-1","title":"Song One","artist":"Artist"}"#.utf8))
        let freshPub123 = SongBandLeaderboardsPayload(response: stalePayload.response, publicationId: 123, observedPublicationId: 123, isStale: false)
        let host = UIViewController()
        let preview = UKSongBandPreviewView(song: song, bandType: .duets, state: .loaded(freshPub123), context: UKContext(session: session), onRetry: {})
        host.view.addSubview(preview)
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            preview.topAnchor.constraint(equalTo: host.view.topAnchor),
        ])
        let window = ukMount(host)
        defer { window.isHidden = true }

        #expect(ukView("fst.song-detail.band-stale.Band_Duets", in: preview) == nil)
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: 124)
        try await ukWait {
            ukView("fst.song-detail.band-stale.Band_Duets", in: preview)?.accessibilityLabel
                == "Scores are from an earlier publication while updates load."
        }
        session.setPublicationForTesting(publicationId: 124, pendingPublicationId: nil)
        try await ukWait {
            ukView("fst.song-detail.band-stale.Band_Duets", in: preview)?.accessibilityLabel
                == "Scores are from an earlier publication while updates load."
        }
        router.updateConnectivity(.offline)
        let expectedOffline = OfflineDisclosure.label(.scores, publicationId: 123)
        try await ukWait {
            ukView("fst.song-detail.band-stale.Band_Duets", in: preview)?.accessibilityLabel == expectedOffline
        }
    }

    @Test("WS-6: mounted Song Detail band previews retain freshness and capability updates after failed player-change read across rollover, offline-data sync, and pending reconnect")
    func ws6SongDetailRetainedBandPreviewsUpdateFreshnessAfterFailedPlayerChange() async throws {
        let prevSongBoards = UserDefaults.standard.object(forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        defer {
            if let prevSongBoards { UserDefaults.standard.set(prevSongBoards, forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
        }

        enum BandMode: Sendable { case succeed, fail, hang }

        actor SongDetailBandTransport: HTTPTransport {
            static let absentBandId = "00000000-0000-4000-8000-000000000001"
            static let syncedLaterBandId = "00000000-0000-4000-8000-000000000002"
            static let footerBandId = "00000000-0000-4000-8000-000000000099"

            private var mode: BandMode = .succeed
            private var hangingContinuations: [UUID: CheckedContinuation<HTTPResult, Error>] = [:]
            private var cancelledIds: Set<UUID> = []
            private var released = false

            func setMode(_ next: BandMode) { mode = next }
            func activeHangingBandCount() -> Int { hangingContinuations.count }

            private func store(_ continuation: CheckedContinuation<HTTPResult, Error>, id: UUID) {
                if released || cancelledIds.remove(id) != nil {
                    continuation.resume(throwing: URLError(.cancelled))
                } else {
                    hangingContinuations[id] = continuation
                }
            }

            private func cancelOne(_ id: UUID) {
                if let continuation = hangingContinuations.removeValue(forKey: id) {
                    continuation.resume(throwing: URLError(.cancelled))
                } else {
                    cancelledIds.insert(id)
                }
            }

            func releaseAll() {
                released = true
                let waiting = Array(hangingContinuations.values)
                hangingContinuations.removeAll()
                for c in waiting { c.resume(throwing: URLError(.cancelled)) }
            }

            func send(_ request: URLRequest) async throws -> HTTPResult {
                let path = request.url?.path ?? ""
                if path == "/api/publication" {
                    return HTTPResult(
                        status: 200,
                        data: Data(#"{"contractVersion":1,"publicationId":123,"publishedScrapeId":123,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8),
                        headers: ["X-FST-Publication-Id": "123"]
                    )
                }
                if path == "/api/leaderboard/song-1/bands/all" {
                    switch mode {
                    case .succeed:
                        let body = """
                        {"songId":"song-1","bands":[
                          {"bandType":"Band_Duets","count":2,"totalEntries":25,"entries":[
                            {"bandId":"\(Self.absentBandId)","bandType":"Band_Duets","teamKey":"team-1","members":[],
                             "score":200000,"rank":1,"accuracy":990,"isFullCombo":true,"stars":5,"season":1,"difficulty":0,"percentile":1},
                            {"bandId":"\(Self.syncedLaterBandId)","bandType":"Band_Duets","teamKey":"team-2","members":[],
                             "score":195000,"rank":2,"accuracy":985,"isFullCombo":false,"stars":5,"season":1,"difficulty":0,"percentile":2}
                          ],
                          "selectedPlayerEntry":{
                            "bandId":"\(Self.footerBandId)","bandType":"Band_Duets","teamKey":"team-99","members":[],
                            "score":150000,"rank":20,"accuracy":950,"isFullCombo":false,"stars":4,"season":1,"difficulty":0,"percentile":80
                          }},
                          {"bandType":"Band_Trios","count":0,"totalEntries":0,"entries":[]},
                          {"bandType":"Band_Quad","count":0,"totalEntries":0,"entries":[]}
                        ]}
                        """
                        return HTTPResult(status: 200, data: Data(body.utf8), headers: ["X-FST-Publication-Id": "123"])
                    case .fail:
                        throw URLError(.timedOut)
                    case .hang:
                        if released { throw URLError(.cancelled) }
                        let id = UUID()
                        return try await withTaskCancellationHandler {
                            try await withCheckedThrowingContinuation { continuation in
                                Task { self.store(continuation, id: id) }
                            }
                        } onCancel: {
                            Task { await self.cancelOne(id) }
                        }
                    }
                }
                if path.contains("/history") {
                    return HTTPResult(status: 200, data: Data(#"{"accountId":"\#(ukSamplePlayerId)","history":[]}"#.utf8), headers: ["X-FST-Publication-Id": "123"])
                }
                if path.hasPrefix("/api/player/") {
                    return ukOKJSON(ukSamplePlayerProfileJSON, publicationId: 123)
                }
                if path == "/api/shop" {
                    return HTTPResult(status: 200, data: Data(#"{"count":0,"songs":[]}"#.utf8), headers: ["X-FST-Publication-Id": "123"])
                }
                let instrument = request.url?.lastPathComponent ?? "Solo_Guitar"
                return HTTPResult(
                    status: 200,
                    data: Data(#"{"songId":"song-1","instrument":"\#(instrument)","count":0,"totalEntries":0,"entries":[]}"#.utf8),
                    headers: ["X-FST-Publication-Id": "123"]
                )
            }
        }

        let transport = SongDetailBandTransport()
        defer { Task { await transport.releaseAll() } }
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-detail-retained-band.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: nil)
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }

        let navigator = UKTestNavigator()
        let song = try JSONDecoder().decode(Song.self, from: Data(#"{"songId":"song-1","title":"Song One","artist":"Artist","difficulty":{"guitar":4}}"#.utf8))
        let page = UKSongDetailViewController(song: song, context: UKContext(session: session, navigator: navigator))
        let window = ukMount(page)
        defer { window.isHidden = true }

        // 1. Initial load succeeds at pub 123: rows and selected footer render online with enabled navigation and no stale disclosure.
        try await ukWait { ukView("fst.song-detail.band-row.Band_Duets.0", in: page.view) != nil }
        let duetsSection = try #require(ukView("fst.song-detail.band.Band_Duets", in: page.view) as? UKSongBandPreviewView)
        let absentRow = try #require(ukView("fst.song-detail.band-row.Band_Duets.0", in: page.view) as? UKSongBandRowView)
        let syncedLaterRow = try #require(ukView("fst.song-detail.band-row.Band_Duets.1", in: page.view) as? UKSongBandRowView)
        let footerRow = try #require(ukView("fst.song-detail.band-selected.Band_Duets", in: page.view) as? UKSongBandRowView)
        #expect(ukView("fst.song-detail.band-stale.Band_Duets", in: page.view) == nil)
        #expect(absentRow.allowsBand == true)
        #expect(absentRow.isUserInteractionEnabled == true)
        #expect(absentRow.accessibilityTraits.contains(.button))
        #expect(ukChevron(in: absentRow)?.alpha == 1)
        #expect(footerRow.allowsBand == true)
        #expect(footerRow.accessibilityTraits.contains(.button))
        #expect(ukChevron(in: footerRow)?.alpha == 1)

        // 2. Selected-player change triggers a non-forced band read that fails -> wait until mounted view actually receives .failed.
        let anaResult = PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana")
        let anaProfile = try await session.viewPlayer(anaResult)
        await transport.setMode(.fail)
        try session.selectPlayer(anaResult, from: anaProfile)
        try await ukWait {
            if case .failed = duetsSection.state { return true }
            return false
        }
        #expect((ukView("fst.song-detail.band-row.Band_Duets.0", in: page.view) as? UKSongBandRowView) === absentRow)
        #expect((ukView("fst.song-detail.band-row.Band_Duets.1", in: page.view) as? UKSongBandRowView) === syncedLaterRow)
        #expect((ukView("fst.song-detail.band-selected.Band_Duets", in: page.view) as? UKSongBandRowView) === footerRow)

        // 3. Switch band reads to hang, then roll publication over to 124 -> retained preview immediately discloses mismatch!
        await transport.setMode(.hang)
        session.setPublicationForTesting(publicationId: 124, pendingPublicationId: nil)
        try await ukWait {
            ukView("fst.song-detail.band-stale.Band_Duets", in: page.view)?.accessibilityLabel
                == "Scores are from an earlier publication while updates load."
        }
        let rolloverBanner = try #require(ukView("fst.song-detail.band-stale.Band_Duets", in: page.view))
        #expect(rolloverBanner.isAccessibilityElement == true)
        #expect((ukView("fst.song-detail.band-row.Band_Duets.0", in: page.view) as? UKSongBandRowView) === absentRow)

        // 4. Online -> offline: disclosure switches to offline label, absent normal rows disable in place, selected footer stays active.
        router.updateConnectivity(.offline)
        try await ukWait { router.connectivity == .offline }
        try await ukWait {
            ukView("fst.song-detail.band-stale.Band_Duets", in: page.view)?.accessibilityLabel
                == OfflineDisclosure.label(.scores, publicationId: 123)
            && !absentRow.allowsBand
            && !syncedLaterRow.allowsBand
        }
        let offlineBanner = try #require(ukView("fst.song-detail.band-stale.Band_Duets", in: page.view))
        #expect(offlineBanner.isAccessibilityElement == true)
        #expect((ukView("fst.song-detail.band-row.Band_Duets.0", in: page.view) as? UKSongBandRowView) === absentRow)
        #expect(absentRow.isUserInteractionEnabled == false)
        #expect(!absentRow.accessibilityTraits.contains(.button))
        #expect(absentRow.accessibilityHint == nil)
        #expect(ukChevron(in: absentRow)?.alpha == 0)
        navigator.pushed.removeAll()
        absentRow.onTap?()
        #expect(navigator.pushed.isEmpty)

        // Selected footer retains its song-band-leaderboard navigation offline without replacing the row.
        #expect((ukView("fst.song-detail.band-selected.Band_Duets", in: page.view) as? UKSongBandRowView) === footerRow)
        #expect(footerRow.allowsBand == true)
        #expect(footerRow.isUserInteractionEnabled == true)
        #expect(footerRow.accessibilityTraits.contains(.button))
        #expect(ukChevron(in: footerRow)?.alpha == 1)
        footerRow.onTap?()
        #expect(navigator.pushed.count == 1)
        if case .songBandLeaderboard? = navigator.pushed.last {} else {
            Issue.record("Expected selected footer tap to open songBandLeaderboard, got \(String(describing: navigator.pushed.last))")
        }

        // 5. Offline-data capability update while still offline and .failed re-enables the newly synced band in place via async lookup.
        let subjectKey = "b:\(SongDetailBandTransport.syncedLaterBandId)"
        let (profRef, prof) = try ukMakeSubjectDocShard(artifactKey: "b.profile", scopedJSON: ukSampleBandDetailJSON)
        let (rowsRef, rows) = try ukMakeSubjectDocShard(artifactKey: "b.song_rows", scopedJSON: #"{"bandType":"Band_Duets","teamKey":"team-2","rows":[]}"#)
        let (extRef, ext) = try ukMakeSubjectDocShard(artifactKey: "b.extremes", scopedJSON: ukSampleBandExtremesJSON)
        let (histRef, hist) = try ukMakeSubjectDocShard(artifactKey: "b.rank_history", scopedJSON: ukSampleBandHistoryJSON)
        _ = try await store.applySubjects(.init(
            manifests: [subjectKey: .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: nil, shards: [profRef, rowsRef, extRef, histRef])],
            shards: [subjectKey: [profRef.shardKey: prof, rowsRef.shardKey: rows, extRef.shardKey: ext, histRef.shardKey: hist]],
            wantedFamilies: [subjectKey: [.scores]],
            selected: [subjectKey]
        ))
        session.bumpSyncRevisions([.offlineData])
        try await ukWait { syncedLaterRow.allowsBand }
        #expect((ukView("fst.song-detail.band-row.Band_Duets.1", in: page.view) as? UKSongBandRowView) === syncedLaterRow)
        #expect(syncedLaterRow.isUserInteractionEnabled == true)
        #expect(syncedLaterRow.accessibilityTraits.contains(.button))
        #expect(ukChevron(in: syncedLaterRow)?.alpha == 1)
        #expect(absentRow.allowsBand == false)
        #expect(ukChevron(in: absentRow)?.alpha == 0)

        // 6. Offline -> online while replacement refresh remains suspended restores earlier-publication disclosure AND re-enables absent row in place.
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }
        try await ukWait {
            ukView("fst.song-detail.band-stale.Band_Duets", in: page.view)?.accessibilityLabel
                == "Scores are from an earlier publication while updates load."
            && absentRow.allowsBand
        }
        let reconnectBanner = try #require(ukView("fst.song-detail.band-stale.Band_Duets", in: page.view))
        #expect(reconnectBanner.isAccessibilityElement == true)
        #expect((ukView("fst.song-detail.band-row.Band_Duets.0", in: page.view) as? UKSongBandRowView) === absentRow)
        #expect(absentRow.isUserInteractionEnabled == true)
        #expect(absentRow.accessibilityTraits.contains(.button))
        #expect(absentRow.accessibilityHint != nil)
        #expect(ukChevron(in: absentRow)?.alpha == 1)
        navigator.pushed.removeAll()
        absentRow.onTap?()
        #expect(navigator.pushed.count == 1)
        var pendingActive = false
        for _ in 0..<100 {
            if await transport.activeHangingBandCount() >= 1 {
                pendingActive = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(pendingActive == true)
    }

    @Test("WS-6: ranking boards reactively disclose staging, retained commit, connectivity flips, and empty cards")
    func ws6RankingBoardReactiveDisclosuresAndRetainedCommit() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let toggleKeys = [
            "fst.settings.showLead", "fst.settings.showBass", "fst.settings.showDrums",
            "fst.settings.showVocals", "fst.settings.showProLead", "fst.settings.showProBass",
            "fst.settings.showKaraoke", "fst.settings.showProCymbals",
        ]
        let prevToggles = toggleKeys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        UserDefaults.standard.set(false, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        for key in toggleKeys {
            UserDefaults.standard.set(key == "fst.settings.showLead" || key == "fst.settings.showBass", forKey: key)
        }
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            for (key, prev) in prevToggles {
                if let prev { UserDefaults.standard.set(prev, forKey: key) }
                else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }

        final class BoardTransport: HTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var _failBoards = false
            private var _failSongs = false
            private var _pub = 123
            var failBoards: Bool {
                get { lock.lock(); defer { lock.unlock() }; return _failBoards }
                set { lock.lock(); _failBoards = newValue; lock.unlock() }
            }
            var failSongs: Bool {
                get { lock.lock(); defer { lock.unlock() }; return _failSongs }
                set { lock.lock(); _failSongs = newValue; lock.unlock() }
            }
            var pub: Int {
                get { lock.lock(); defer { lock.unlock() }; return _pub }
                set { lock.lock(); _pub = newValue; lock.unlock() }
            }
            func send(_ request: URLRequest) async throws -> HTTPResult {
                let path = request.url?.path ?? ""
                let p = pub
                let headers = ["X-FST-Publication-Id": "\(p)"]
                if path == "/api/publication" {
                    return HTTPResult(status: 200, data: Data(#"{"contractVersion":1,"publicationId":\#(p),"publishedScrapeId":\#(p),"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8))
                }
                if path == "/api/songs" {
                    if failSongs { throw URLError(.timedOut) }
                    return HTTPResult(status: 200, data: Data(ukSampleSongsJSON.utf8), headers: headers)
                }
                if path == "/api/shop" {
                    return HTTPResult(status: 200, data: Data(#"{"count":0,"songs":[],"newSongs":[],"lastUpdated":null}"#.utf8), headers: headers)
                }
                if path == "/api/player/\(ukSamplePlayerId)" {
                    return HTTPResult(status: 200, data: Data(#"{"accountId":"\#(ukSamplePlayerId)","displayName":"Ana","totalScores":0,"scores":[]}"#.utf8), headers: headers)
                }
                if failBoards { throw URLError(.timedOut) }
                if path == "/api/rankings/Solo_Guitar" {
                    let row = ukSamplePlayerRankingJSON(instrument: "Solo_Guitar", rank: 1, accountId: ukSamplePlayerId, displayName: "Ana")
                    return HTTPResult(status: 200, data: Data(#"{"instrument":"Solo_Guitar","rankBy":"totalscore","page":1,"pageSize":25,"totalAccounts":1,"entries":[\#(row)]}"#.utf8), headers: headers)
                }
                if path == "/api/rankings/Solo_Bass" {
                    return HTTPResult(status: 200, data: Data(#"{"instrument":"Solo_Bass","rankBy":"totalscore","page":1,"pageSize":25,"totalAccounts":0,"entries":[]}"#.utf8), headers: headers)
                }
                if path == "/api/rankings/Solo_Guitar/\(ukSamplePlayerId)" {
                    return HTTPResult(status: 200, data: Data(ukSamplePlayerRankingJSON(instrument: "Solo_Guitar", rank: 1, accountId: ukSamplePlayerId, displayName: "Ana").utf8), headers: headers)
                }
                if path == "/api/rankings/Solo_Bass/\(ukSamplePlayerId)" {
                    return HTTPResult(status: 404, data: Data(#"{"error":"not_found"}"#.utf8), headers: headers)
                }
                if path.hasPrefix("/api/rankings/bands/") {
                    let bandType = path.components(separatedBy: "/").last ?? "Band_Duets"
                    let entry = """
                    {"bandId":"\(ukSampleBandId)","teamKey":"\(ukSampleTeamKey)","teamMembers":[
                     {"accountId":"\(ukSamplePlayerId)","displayName":"Ana","instruments":["Solo_Guitar"]},
                     {"accountId":"\(ukSamplePlayerIdB)","displayName":"Ben","instruments":["Solo_Bass"]}
                    ],"songsPlayed":10,"totalChartedSongs":10,"coverage":1.0,"rawSkillRating":0.95,
                     "adjustedSkillRating":0.95,"adjustedSkillRank":1,"weightedRating":0.95,"weightedRank":1,
                     "fcRate":0.8,"fcRateRank":1,"totalScore":420000,"totalScoreRank":1,"avgAccuracy":99.0,
                     "fullComboCount":8,"avgStars":5.0,"bestRank":1,"avgRank":1.0}
                    """
                    return HTTPResult(status: 200, data: Data(#"{"bandType":"\#(bandType)","rankBy":"totalscore","page":1,"pageSize":25,"totalTeams":1,"entries":[\#(entry)]}"#.utf8), headers: headers)
                }
                return HTTPResult(status: 404, data: Data("{}".utf8), headers: headers)
            }
        }

        let transport = BoardTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let store = OfflineSQLiteStore()
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-board-reactive.\(UUID().uuidString)"))
        let savedIdentity = try JSONEncoder().encode(
            try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana"))
        )
        defaults.set(savedIdentity, forKey: SelectedPlayerIdentity.storageKey)
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.online)

        let overviewVC = UKLeaderboardsViewController(context: UKContext(session: session))
        let fullVC = UKFullRankingsViewController(context: UKContext(session: session), instrument: .lead, rankBy: RankingMetric.totalscore.rawValue, page: 1, focusSelected: false)
        let bandVC = UKBandRankingsViewController(context: UKContext(session: session), bandType: BandType.duets.rawValue, rankBy: BandRankingMetric.totalscore.rawValue, page: 1)
        let w1 = ukMount(overviewVC), w2 = ukMount(fullVC), w3 = ukMount(bandVC)
        defer { w1.isHidden = true; w2.isHidden = true; w3.isHidden = true }

        // Initial pub-123 load: all 3 VCs settle cleanly with NO board-stale banner; empty Bass card renders unranked spotlight.
        try await ukWait {
            session.publicationId == 123
                && ukView("fst.leaderboards.card.Solo_Guitar", in: overviewVC.view) != nil
                && ukView("fst.leaderboards.card.Solo_Bass.spotlight.unranked", in: overviewVC.view) != nil
                && ukView("fst.leaderboards.band-card.Band_Duets", in: overviewVC.view) != nil
                && ukView("fst.leaderboards.band-card.Band_Quad", in: overviewVC.view) != nil
                && ukView("fst.full-rankings.ranked-count", in: fullVC.view) != nil
                && ukView("fst.band-rankings.ranked-count", in: bandVC.view) != nil
        }
        #expect(ukView("fst.leaderboards.card.Solo_Guitar.board-stale", in: overviewVC.view) == nil)
        #expect(ukView("fst.leaderboards.card.Solo_Bass.board-stale", in: overviewVC.view) == nil)
        #expect(ukView("fst.leaderboards.band-card.Band_Duets.board-stale", in: overviewVC.view) == nil)
        #expect(ukView("fst.full-rankings.board-stale", in: fullVC.view) == nil)
        #expect(ukView("fst.band-rankings.board-stale", in: bandVC.view) == nil)

        // Stage pub 124 while songs & board refreshes fail -> unresolvedPublicationId == 124, ALL 3 VCs reactively show board-stale!
        transport.pub = 124
        transport.failSongs = true
        transport.failBoards = true
        try await session.observe(publicationId: 124)

        try await ukWait {
            session.unresolvedPublicationId == 124
                && session.pausedPublicationId == 124
                && session.pendingPublicationId == nil
                && ukView("fst.leaderboards.card.Solo_Guitar.board-stale", in: overviewVC.view) != nil
                && ukView("fst.leaderboards.card.Solo_Bass.board-stale", in: overviewVC.view) != nil
                && ukView("fst.leaderboards.band-card.Band_Duets.board-stale", in: overviewVC.view) != nil
                && ukView("fst.full-rankings.board-stale", in: fullVC.view) != nil
                && ukView("fst.band-rankings.board-stale", in: bandVC.view) != nil
        }
        // Empty Bass card still preserves its spotlight unranked row alongside board-stale.
        #expect(ukView("fst.leaderboards.card.Solo_Bass.spotlight.unranked", in: overviewVC.view) != nil)

        // Commit pub 124 (session.publicationId == 124, session.unresolvedPublicationId == nil) while board refresh
        // still fails -> retained pub-123 boards MUST KEEP their board-stale disclosure on ALL 3 VCs (P2-3)!
        transport.failSongs = false
        try await session.observe(publicationId: 124, retryPaused: true)
        try await ukWait { session.publicationId == 124 && session.unresolvedPublicationId == nil }
        try await Task.sleep(for: .milliseconds(80))
        #expect(ukView("fst.leaderboards.card.Solo_Guitar.board-stale", in: overviewVC.view) != nil)
        #expect(ukView("fst.leaderboards.band-card.Band_Duets.board-stale", in: overviewVC.view) != nil)
        #expect(ukView("fst.full-rankings.board-stale", in: fullVC.view) != nil)
        #expect(ukView("fst.band-rankings.board-stale", in: bandVC.view) != nil)
        let onlineBanner = try #require(ukView("fst.full-rankings.board-stale", in: fullVC.view))
        #expect(onlineBanner.accessibilityLabel == "Rankings are from an earlier publication while updates load.")

        // Flip connectivity to offline -> ALL 3 VCs reactively switch disclosure copy to offline cached label!
        router.updateConnectivity(.offline)
        let expectedOffline = OfflineDisclosure.label(.rankings, publicationId: 123)
        try await ukWait {
            ukView("fst.full-rankings.board-stale", in: fullVC.view)?.accessibilityLabel == expectedOffline
                && ukView("fst.band-rankings.board-stale", in: bandVC.view)?.accessibilityLabel == expectedOffline
                && ukView("fst.leaderboards.card.Solo_Guitar.board-stale", in: overviewVC.view)?.accessibilityLabel == expectedOffline
        }
    }

    @Test("WS-6: full and band rankings adopt clamped pages in place without reload flicker")
    func ws6FullAndBandRankingsInPlaceClampedPageAdoption() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
        }

        func makeDirShards(pub: Int, count: Int) throws -> [(OfflineShardRef, OfflineShard)] {
            let n = max(2, count)
            let acctDict: [String: Any] = [
                "fmt": "fstc/1", "domain": "offline-dir", "shard": "acct:0", "pub": pub, "dirEpoch": 1,
                "cols": [
                    "ord": Array(0..<n),
                    "id": (0..<n).map { String(format: "%032x", $0 + 1) },
                    "name": (0..<n).map { "Player \($0 + 1)" },
                    "fold": (0..<n).map { "player \($0 + 1)" },
                ],
            ]
            let acctRaw = try JSONSerialization.data(withJSONObject: acctDict)
            let acctSha = SHA256.hash(data: acctRaw).map { String(format: "%02x", $0) }.joined()
            let acctRef = OfflineShardRef(shardKey: "acct:0", sha256: acctSha, wireBytes: acctRaw.count, rawBytes: acctRaw.count, rows: n)
            let acctShard = try OfflineShardCodec.decode(acctRaw, ref: acctRef, domain: "offline-dir", dirEpoch: 1)

            let b = max(1, count)
            let bandDict: [String: Any] = [
                "fmt": "fstc/1", "domain": "offline-dir", "shard": "band:0", "pub": pub, "dirEpoch": 1,
                "cols": [
                    "ord": Array(0..<b),
                    "id": (0..<b).map { "f6cbe362-6e9f-507c-b2c3-\(String(format: "%012d", $0 + 1))" },
                    "type": Array(repeating: 0, count: b),
                    "teamKey": (0..<b).map { "team-\($0 + 1)" },
                    "name": (0..<b).map { "Band \($0 + 1)" },
                    "fold": (0..<b).map { "band \($0 + 1)" },
                    "memberStart": (0..<b).map { $0 * 2 },
                    "memberCount": Array(repeating: 2, count: b),
                    "member": [
                        "slot": (0..<b).flatMap { _ in [0, 1] },
                        "account": (0..<b).flatMap { _ in [0, 1] },
                    ],
                ],
            ]
            let bandRaw = try JSONSerialization.data(withJSONObject: bandDict)
            let bandSha = SHA256.hash(data: bandRaw).map { String(format: "%02x", $0) }.joined()
            let bandRef = OfflineShardRef(shardKey: "band:0", sha256: bandSha, wireBytes: bandRaw.count, rawBytes: bandRaw.count, rows: b)
            let bandShard = try OfflineShardCodec.decode(bandRaw, ref: bandRef, domain: "offline-dir", dirEpoch: 1)
            return [(acctRef, acctShard), (bandRef, bandShard)]
        }

        func makeRankingShard(pub: Int, key: String, scopeKind: Int, code: String, rowCount: Int, totalRanked: Int, isBand: Bool) throws -> (OfflineShardRef, OfflineShard) {
            let payloads: [String] = (1...rowCount).map { rank in
                if isBand {
                    return """
                    {"bandId":"f6cbe362-6e9f-507c-b2c3-\(String(format: "%012d", rank))","teamKey":"team-\(rank)","teamMembers":[
                     {"accountId":"\(ukSamplePlayerId)","displayName":"Ana","instruments":["Solo_Guitar"]},
                     {"accountId":"\(ukSamplePlayerIdB)","displayName":"Ben","instruments":["Solo_Bass"]}
                    ],"songsPlayed":10,"totalChartedSongs":10,"coverage":1.0,"rawSkillRating":0.95,
                     "adjustedSkillRating":0.95,"adjustedSkillRank":\(rank),"weightedRating":0.95,"weightedRank":\(rank),
                     "fcRate":0.8,"fcRateRank":\(rank),"totalScore":\(420_000 - rank),"totalScoreRank":\(rank),"avgAccuracy":99.0,
                     "fullComboCount":8,"avgStars":5.0,"bestRank":\(rank),"avgRank":1.0}
                    """
                }
                return ukSamplePlayerRankingJSON(
                    instrument: code, rank: rank,
                    accountId: String(format: "%032x", rank),
                    displayName: "Player \(rank)"
                )
            }
            let dict: [String: Any] = [
                "fmt": "fstc/1", "domain": "offline-rankings", "shard": key,
                "pub": pub, "dirEpoch": 1,
                "cols": [
                    "scopeKind": [scopeKind], "code": [code], "metric": [2],
                    "totalRanked": [totalRanked], "rowStart": [0], "rowCount": [rowCount],
                    "stat": [
                        "subject": Array(0..<rowCount),
                        "rank": Array(1...rowCount),
                        "score": (0..<rowCount).map { 250_000 - $0 },
                        "pct": Array(repeating: 995_000, count: rowCount),
                        "fc": Array(repeating: 8, count: rowCount),
                        "played": Array(repeating: 10, count: rowCount),
                        "payload": payloads,
                    ],
                ],
            ]
            let raw = try JSONSerialization.data(withJSONObject: dict)
            let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
            let ref = OfflineShardRef(shardKey: key, sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: rowCount)
            return (ref, try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-rankings", dirEpoch: 1))
        }

        func seedRankings(in store: OfflineSQLiteStore, pub: Int, rowCount: Int, totalRanked: Int) async throws {
            let dirs = try makeDirShards(pub: pub, count: rowCount)
            let solo = try makeRankingShard(pub: pub, key: "rankings/Solo_Guitar/totalscore", scopeKind: 0, code: "Solo_Guitar", rowCount: rowCount, totalRanked: totalRanked, isBand: false)
            let band = try makeRankingShard(pub: pub, key: "rankings/Band_Duets/totalscore", scopeKind: 1, code: "Band_Duets", rowCount: rowCount, totalRanked: totalRanked, isBand: true)
            _ = try await store.applyGlobal(.init(
                manifests: [
                    "offline-dir": .init(status: .ready, position: "e1.\(pub)", publicationId: pub, dirEpoch: 1, shards: dirs.map(\.0)),
                    "offline-rankings": .init(status: .ready, position: "e1.\(pub)", publicationId: pub, dirEpoch: 1, shards: [solo.0, band.0]),
                ],
                shards: [
                    "offline-dir": Dictionary(uniqueKeysWithValues: dirs.map { ($0.0.shardKey, $0.1) }),
                    "offline-rankings": [solo.0.shardKey: solo.1, band.0.shardKey: band.1],
                ]
            ))
        }

        let store = OfflineSQLiteStore()
        try await seedRankings(in: store, pub: 123, rowCount: 1, totalRanked: 500)
        let blocking = UKBlockingOfflineReadSource(store.readStore)
        let router = DataSourceRouter(source: blocking, settleInterval: .milliseconds(30))
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: UKTransitionTransport())
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-clamped-adoption.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        router.updateConnectivity(.offline)

        let recorder = UKAccessibilityEventRecorder()
        defer { recorder.stop() }

        // Phase 1: Initial clamped mount (page 2 against 1-row snapshot).
        // Verify served page 1, EXACTLY 1 read each (no recursive startLoad), and .layoutChanged posted (unfocused).
        let fullVC = UKFullRankingsViewController(context: UKContext(session: session), instrument: .lead, rankBy: RankingMetric.totalscore.rawValue, page: 2, focusSelected: false)
        let bandVC = UKBandRankingsViewController(context: UKContext(session: session), bandType: BandType.duets.rawValue, rankBy: BandRankingMetric.totalscore.rawValue, page: 2)
        let w1 = ukMount(fullVC), w2 = ukMount(bandVC)
        defer { w1.isHidden = true; w2.isHidden = true }

        try await ukWait {
            ukView("fst.full-rankings.ranked-count", in: fullVC.view) != nil
                && ukView("fst.band-rankings.ranked-count", in: bandVC.view) != nil
                && ukDescendants(fullVC.view).compactMap({ $0 as? UKPagerBadge }).first?.accessibilityValue == "1 of 1"
                && ukDescendants(bandVC.view).compactMap({ $0 as? UKPagerBadge }).first?.accessibilityValue == "1 of 1"
        }
        let fullCount = try #require(ukView("fst.full-rankings.ranked-count", in: fullVC.view) as? UILabel)
        let bandCount = try #require(ukView("fst.band-rankings.ranked-count", in: bandVC.view) as? UILabel)
        #expect(fullCount.text?.contains("1") == true)
        #expect(bandCount.text?.contains("1") == true)
        #expect(blocking.recordedRankingsPages == [1])
        #expect(blocking.recordedBandRankingsPages == [1])
        #expect(recorder.focusMoves.filter { $0.0 == .layoutChanged }.count >= 2)

        // Phase 2: Background rollover clamp while ALREADY mounted & displaying page 2 (30 rows -> shrinks to 1 row).
        // Verify in-place adoption on BOTH controllers: single refresh read, zero UKReloadGate reload reset,
        // preserved UICollectionView identity, updated pager badge ("1 of 1"), and .pageScrolled("Page 1")
        // when VoiceOver focus is inside each controller's boardView.
        w1.isHidden = true
        w2.isHidden = true

        // 2a. Full Rankings focused background clamp.
        try await seedRankings(in: store, pub: 124, rowCount: 30, totalRanked: 30)
        blocking.resetRecordedPages()
        let fullVC2 = UKFullRankingsViewController(context: UKContext(session: session), instrument: .lead, rankBy: RankingMetric.totalscore.rawValue, page: 2, focusSelected: false)
        let wf = ukMount(fullVC2)
        defer { wf.isHidden = true }
        try await ukWait {
            ukDescendants(fullVC2.view).compactMap({ $0 as? UKPagerBadge }).first?.accessibilityValue == "2 of 2"
                && ukDescendants(fullVC2.view).compactMap({ $0 as? UKReloadGate }).first?.showsContent == true
        }
        let fullGate = try #require(ukDescendants(fullVC2.view).compactMap({ $0 as? UKReloadGate }).first)
        let fullCollection = try #require(ukView("fst.full-rankings.rows", in: fullVC2.view))
        let fullCollectionID = ObjectIdentifier(fullCollection)
        var fullGateReset = false
        let prevFullReveal = fullGate.onReveal
        fullGate.onReveal = {
            fullGateReset = true
            prevFullReveal?()
        }
        recorder.setFocus(fullCollection)
        let scrollsBeforeFull = recorder.pageScrolls.count
        blocking.resetRecordedPages()

        try await seedRankings(in: store, pub: 125, rowCount: 1, totalRanked: 1)
        session.bumpSyncRevisions([.offlineData])
        try await ukWait {
            ukDescendants(fullVC2.view).compactMap({ $0 as? UKPagerBadge }).first?.accessibilityValue == "1 of 1"
                && (ukView("fst.full-rankings.ranked-count", in: fullVC2.view) as? UILabel)?.text?.contains("1") == true
        }
        #expect(blocking.recordedRankingsPages == [1])
        #expect(fullGate.showsContent == true)
        #expect(fullGateReset == false)
        #expect(ObjectIdentifier(try #require(ukView("fst.full-rankings.rows", in: fullVC2.view))) == fullCollectionID)
        #expect(recorder.pageScrolls.dropFirst(scrollsBeforeFull).contains("Page 1"))
        wf.isHidden = true

        // 2b. Band Rankings focused background clamp.
        try await seedRankings(in: store, pub: 126, rowCount: 30, totalRanked: 30)
        blocking.resetRecordedPages()
        let bandVC2 = UKBandRankingsViewController(context: UKContext(session: session), bandType: BandType.duets.rawValue, rankBy: BandRankingMetric.totalscore.rawValue, page: 2)
        let wb = ukMount(bandVC2)
        defer { wb.isHidden = true }
        try await ukWait {
            ukDescendants(bandVC2.view).compactMap({ $0 as? UKPagerBadge }).first?.accessibilityValue == "2 of 2"
                && ukDescendants(bandVC2.view).compactMap({ $0 as? UKReloadGate }).first?.showsContent == true
        }
        let bandGate = try #require(ukDescendants(bandVC2.view).compactMap({ $0 as? UKReloadGate }).first)
        let bandCollection = try #require(ukView("fst.band-rankings.rows", in: bandVC2.view))
        let bandCollectionID = ObjectIdentifier(bandCollection)
        var bandGateReset = false
        let prevBandReveal = bandGate.onReveal
        bandGate.onReveal = {
            bandGateReset = true
            prevBandReveal?()
        }
        recorder.setFocus(bandCollection)
        let scrollsBeforeBand = recorder.pageScrolls.count
        blocking.resetRecordedPages()

        try await seedRankings(in: store, pub: 127, rowCount: 1, totalRanked: 1)
        session.bumpSyncRevisions([.offlineData])
        try await ukWait {
            ukDescendants(bandVC2.view).compactMap({ $0 as? UKPagerBadge }).first?.accessibilityValue == "1 of 1"
                && (ukView("fst.band-rankings.ranked-count", in: bandVC2.view) as? UILabel)?.text?.contains("1") == true
        }
        #expect(blocking.recordedBandRankingsPages == [1])
        #expect(bandGate.showsContent == true)
        #expect(bandGateReset == false)
        #expect(ObjectIdentifier(try #require(ukView("fst.band-rankings.rows", in: bandVC2.view))) == bandCollectionID)
        #expect(recorder.pageScrolls.dropFirst(scrollsBeforeBand).contains("Page 1"))
    }

    @Test("WS-6: local song band boards preserve show_totals and selectedPlayerEntry across previews and full boards")
    func ws6SongBandLocalPreservesShowTotalsAndSelectedPlayer() async throws {
        let prevSongBoards = UserDefaults.standard.object(forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        defer {
            if let prevSongBoards { UserDefaults.standard.set(prevSongBoards, forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
        }

        final class CountingLiveBandTransport: HTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var _hits = 0
            private var _fail = false
            var hits: Int { lock.lock(); defer { lock.unlock() }; return _hits }
            var fail: Bool {
                get { lock.lock(); defer { lock.unlock() }; return _fail }
                set { lock.lock(); _fail = newValue; lock.unlock() }
            }
            func resetHits() { lock.lock(); _hits = 0; lock.unlock() }
            func send(_ request: URLRequest) async throws -> HTTPResult {
                let path = request.url?.path ?? ""
                let headers = ["X-FST-Publication-Id": "123"]
                if path == "/api/publication" {
                    return HTTPResult(status: 200, data: Data(#"{"contractVersion":1,"publicationId":123,"publishedScrapeId":123,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8), headers: headers)
                }
                let shouldFail: Bool = lock.withLock { _hits += 1; return _fail }
                if shouldFail { throw URLError(.timedOut) }
                let entryJSON = #"{"bandId":"00000000-0000-4000-8000-000000000999","bandType":"Band_Duets","teamKey":"live-team","members":[{"accountId":"\#(ukSamplePlayerIdB)","displayName":"Ben","instruments":["Solo_Guitar"]}],"score":90000,"rank":105,"accuracy":98,"isFullCombo":false,"stars":5,"season":8,"difficulty":3,"percentile":0.5}"#
                if path == "/api/leaderboard/song-1/bands/all" {
                    let body = """
                    {"songId":"song-1","showLeaderboardEntryTotals":true,"bands":[
                      {"bandType":"Band_Duets","count":1,"totalEntries":150,"localEntries":150,"entries":[\(entryJSON)],"selectedPlayerEntry":\(entryJSON)},
                      {"bandType":"Band_Trios","count":0,"totalEntries":150,"localEntries":150,"entries":[]},
                      {"bandType":"Band_Quad","count":0,"totalEntries":150,"localEntries":150,"entries":[]}
                    ]}
                    """
                    return HTTPResult(status: 200, data: Data(body.utf8), headers: headers)
                }
                if path.hasPrefix("/api/leaderboard/song-1/bands/") {
                    let body = """
                    {"songId":"song-1","bandType":"Band_Duets","count":1,"totalEntries":150,"localEntries":150,"showLeaderboardEntryTotals":true,"entries":[\(entryJSON)],"selectedPlayerEntry":\(entryJSON)}
                    """
                    return HTTPResult(status: 200, data: Data(body.utf8), headers: headers)
                }
                return HTTPResult(status: 404, data: Data("{}".utf8), headers: headers)
            }
        }

        // Seed 15 accounts (ord 0..14) and 15 bands (ord 0..14):
        //   - hexAccountId ("0000...00ab") is a member of band at rank 12 (0-based index 11, outside top-10 preview!)
        //   - account ord 1 ("0000...0003") is a member of band at rank 2 (0-based index 1, inside top-10 preview!)
        //   - ukSamplePlayerIdB ("0000...0002") is NOT in any of the 15 local bands.
        let top10AccountId = "00000000000000000000000000000003"
        let selectedRank12AccountId = "000000000000000000000000000000ab"
        let selectedRank12MixedCaseAccountId = "000000000000000000000000000000AB"
        let absentAccountId = ukSamplePlayerIdB

        func seedBandBoards(in store: OfflineSQLiteStore, showTotals: Bool, localEntries: Int) async throws {
            let rowCount = 15
            let accountIds: [String] = (0..<rowCount).map { idx in
                if idx == 1 { return top10AccountId }
                if idx == 11 { return selectedRank12AccountId }
                return String(format: "%032x", idx + 100)
            }
            let dirAccountsRaw = try JSONSerialization.data(withJSONObject: [
                "fmt": "fstc/1", "domain": "offline-dir", "shard": "acct:0",
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "ord": Array(0..<rowCount),
                    "id": accountIds,
                    "name": (0..<rowCount).map { "Player \($0 + 1)" },
                    "fold": (0..<rowCount).map { "player \($0 + 1)" },
                ],
            ])
            let accSha = SHA256.hash(data: dirAccountsRaw).map { String(format: "%02x", $0) }.joined()
            let accRef = OfflineShardRef(shardKey: "acct:0", sha256: accSha, wireBytes: dirAccountsRaw.count, rawBytes: dirAccountsRaw.count, rows: rowCount)
            let accShard = try OfflineShardCodec.decode(dirAccountsRaw, ref: accRef, domain: "offline-dir", dirEpoch: 1)

            let dirBandsRaw = try JSONSerialization.data(withJSONObject: [
                "fmt": "fstc/1", "domain": "offline-dir", "shard": "band:0",
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "ord": Array(0..<rowCount),
                    "id": (0..<rowCount).map { String(format: "00000000-0000-4000-8000-%012x", $0 + 1) },
                    "type": Array(repeating: BandType.duets.offlineCode, count: rowCount),
                    "teamKey": (0..<rowCount).map { "team-\($0 + 1)" },
                    "name": (0..<rowCount).map { "Band \($0 + 1)" },
                    "fold": (0..<rowCount).map { "band \($0 + 1)" },
                    "memberStart": Array(0..<rowCount),
                    "memberCount": Array(repeating: 1, count: rowCount),
                    "member": [
                        "slot": Array(repeating: 0, count: rowCount),
                        "account": Array(0..<rowCount),
                    ],
                ],
            ])
            let bandDirSha = SHA256.hash(data: dirBandsRaw).map { String(format: "%02x", $0) }.joined()
            let bandDirRef = OfflineShardRef(shardKey: "band:0", sha256: bandDirSha, wireBytes: dirBandsRaw.count, rawBytes: dirBandsRaw.count, rows: rowCount)
            let bandDirShard = try OfflineShardCodec.decode(dirBandsRaw, ref: bandDirRef, domain: "offline-dir", dirEpoch: 1)

            var refs: [OfflineShardRef] = []
            var shards: [String: OfflineShard] = [:]
            for band in BandType.allCases {
                let key = "band:\(band.offlineCode):0"
                let dict: [String: Any] = [
                    "fmt": "fstc/1", "domain": "offline-bandboards", "shard": key,
                    "pub": 123, "dirEpoch": 1,
                    "cols": [
                        "songId": ["song-1"],
                        "reportedTotalEntries": [localEntries],
                        "localEntries": [localEntries],
                        "showTotals": [showTotals ? 1 : 0],
                        "rowStart": [0],
                        "rowCount": [rowCount],
                        "row": [
                            "band": Array(0..<rowCount),
                            "rank": (1...rowCount).map { $0 },
                            "score": (0..<rowCount).map { 200_000 - $0 * 1000 },
                            "accuracy": Array(repeating: 99, count: rowCount),
                            "fl": Array(repeating: 28, count: rowCount),
                            "season": Array(repeating: NSNull(), count: rowCount),
                            "pct": Array(repeating: 990_000, count: rowCount),
                            "memberStart": Array(0..<rowCount),
                            "memberCount": Array(repeating: 1, count: rowCount),
                        ],
                        "member": [
                            "slot": Array(repeating: 0, count: rowCount),
                            "account": Array(0..<rowCount),
                            "instrument": Array(repeating: 0, count: rowCount),
                            "score": Array(repeating: 100_000, count: rowCount),
                            "accuracy": Array(repeating: 99, count: rowCount),
                            "fl": Array(repeating: 28, count: rowCount),
                            "season": Array(repeating: NSNull(), count: rowCount),
                        ],
                    ],
                ]
                let raw = try JSONSerialization.data(withJSONObject: dict)
                let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
                let ref = OfflineShardRef(shardKey: key, sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: rowCount)
                refs.append(ref)
                shards[key] = try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-bandboards", dirEpoch: 1)
            }
            _ = try await store.applyGlobal(.init(
                manifests: [
                    "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [accRef, bandDirRef]),
                    "offline-bandboards": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: refs),
                ],
                shards: [
                    "offline-dir": [accRef.shardKey: accShard, bandDirRef.shardKey: bandDirShard],
                    "offline-bandboards": shards,
                ]
            ))
        }

        let store = OfflineSQLiteStore()
        try await seedBandBoards(in: store, showTotals: true, localEntries: 150)
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let transport = CountingLiveBandTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-band-totals-selected.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: nil)
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }

        // 1. Selected player at rank 12 (outside top-10 preview, inside local top-N) + showTotals == true:
        //    combined preview & single board BOTH serve locally (even with uppercase/mixed-case accountId) with rank 12 & subtitle!
        let combinedRank12 = try await session.songBandLeaderboards(songId: "song-1", accountId: selectedRank12MixedCaseAccountId)
        #expect(transport.hits == 0)
        #expect(combinedRank12.response.showLeaderboardEntryTotals == true)
        #expect(SongDetailPlan.bandSubtitle(combinedRank12.response, bandType: .duets) == "150 bands")
        let duetsPreview = combinedRank12.response.preview(for: .duets)
        #expect(duetsPreview.entries.count == 10)
        #expect(duetsPreview.selectedPlayerEntry?.rank == 12)
        #expect(duetsPreview.footerEntry?.rank == 12)

        let singleRank12 = try await session.songBandLeaderboard(songId: "song-1", bandType: .duets, page: 1, pageSize: 10, accountId: selectedRank12MixedCaseAccountId)
        #expect(transport.hits == 0)
        #expect(singleRank12.leaderboard.showLeaderboardEntryTotals == true)
        #expect(singleRank12.leaderboard.selectedPlayerEntry?.rank == 12)

        // 2. Selected player inside top-10 (rank 2) -> highlight populated locally with footerEntry == nil (already in top 10).
        let combinedRank2 = try await session.songBandLeaderboards(songId: "song-1", accountId: top10AccountId)
        #expect(transport.hits == 0)
        #expect(combinedRank2.response.preview(for: .duets).selectedPlayerEntry?.rank == 2)
        #expect(combinedRank2.response.preview(for: .duets).footerEntry == nil)

        // 3. Selected player absent from NON-exhausted local board (15 < 150) online -> routes live for rank 101+ footer!
        let liveCombined = try await session.songBandLeaderboards(songId: "song-1", accountId: absentAccountId)
        #expect(transport.hits == 1)
        #expect(liveCombined.response.preview(for: .duets).selectedPlayerEntry?.rank == 105)

        let liveSingle = try await session.songBandLeaderboard(songId: "song-1", bandType: .duets, page: 1, pageSize: 10, accountId: absentAccountId)
        #expect(transport.hits == 2)
        #expect(liveSingle.leaderboard.selectedPlayerEntry?.rank == 105)

        // 4. Online transport timeout on absent selected player falls back cleanly to stale local top-10 preview.
        transport.fail = true
        let fallbackCombined = try await session.songBandLeaderboards(songId: "song-1", accountId: absentAccountId)
        #expect(fallbackCombined.isStale == true)
        #expect(fallbackCombined.response.showLeaderboardEntryTotals == true)
        #expect(fallbackCombined.response.preview(for: .duets).entries.count == 10)
        #expect(fallbackCombined.response.preview(for: .duets).selectedPlayerEntry == nil)

        // 5. showTotals == false + EXHAUSTED local board (15 == 15): absent selected player serves locally (0 live hits),
        //    mixed-case present selected player still matches locally, and bandSubtitle respects showLeaderboardEntryTotals == false.
        transport.resetHits()
        transport.fail = false
        try await seedBandBoards(in: store, showTotals: false, localEntries: 15)
        let exhaustedHiddenTotals = try await session.songBandLeaderboards(songId: "song-1", accountId: absentAccountId)
        #expect(transport.hits == 0)
        #expect(exhaustedHiddenTotals.response.showLeaderboardEntryTotals == false)
        #expect(SongDetailPlan.bandSubtitle(exhaustedHiddenTotals.response, bandType: .duets) == nil)
        #expect(exhaustedHiddenTotals.response.preview(for: .duets).selectedPlayerEntry == nil)

        let exhaustedMixedCase = try await session.songBandLeaderboards(songId: "song-1", accountId: selectedRank12MixedCaseAccountId)
        #expect(transport.hits == 0)
        #expect(exhaustedMixedCase.response.preview(for: .duets).selectedPlayerEntry?.rank == 12)
    }

    @Test("WS-6: UKSongBandLeaderboardViewController discloses stale fallback rows, empty boards, and accessibility state")
    func ws6SongBandLeaderboardDisclosesStaleFallbackAndEmptyBoard() async throws {
        let prevSongBoards = UserDefaults.standard.object(forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        defer {
            if let prevSongBoards { UserDefaults.standard.set(prevSongBoards, forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
        }

        final class FailingBandBoardTransport: HTTPTransport, @unchecked Sendable {
            func send(_ request: URLRequest) async throws -> HTTPResult {
                if request.url?.path == "/api/publication" {
                    return HTTPResult(
                        status: 200,
                        data: Data(#"{"contractVersion":1,"publicationId":123,"publishedScrapeId":123,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8),
                        headers: ["X-FST-Publication-Id": "123"]
                    )
                }
                throw URLError(.timedOut)
            }
        }

        func seedDuetsBoard(in store: OfflineSQLiteStore, rowCount: Int, localEntries: Int) async throws {
            let accCount = max(1, rowCount)
            let dirAccountsRaw = try JSONSerialization.data(withJSONObject: [
                "fmt": "fstc/1", "domain": "offline-dir", "shard": "acct:0",
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "ord": Array(0..<accCount),
                    "id": (0..<accCount).map { String(format: "%032x", $0 + 100) },
                    "name": (0..<accCount).map { "Player \($0 + 1)" },
                    "fold": (0..<accCount).map { "player \($0 + 1)" },
                ],
            ])
            let accSha = SHA256.hash(data: dirAccountsRaw).map { String(format: "%02x", $0) }.joined()
            let accRef = OfflineShardRef(shardKey: "acct:0", sha256: accSha, wireBytes: dirAccountsRaw.count, rawBytes: dirAccountsRaw.count, rows: accCount)
            let accShard = try OfflineShardCodec.decode(dirAccountsRaw, ref: accRef, domain: "offline-dir", dirEpoch: 1)

            let dirBandsRaw = try JSONSerialization.data(withJSONObject: [
                "fmt": "fstc/1", "domain": "offline-dir", "shard": "band:0",
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "ord": Array(0..<accCount),
                    "id": (0..<accCount).map { String(format: "00000000-0000-4000-8000-%012x", $0 + 1) },
                    "type": Array(repeating: BandType.duets.offlineCode, count: accCount),
                    "teamKey": (0..<accCount).map { "team-\($0 + 1)" },
                    "name": (0..<accCount).map { "Band \($0 + 1)" },
                    "fold": (0..<accCount).map { "band \($0 + 1)" },
                    "memberStart": Array(0..<accCount),
                    "memberCount": Array(repeating: 1, count: accCount),
                    "member": ["slot": Array(repeating: 0, count: accCount), "account": Array(0..<accCount)],
                ],
            ])
            let bandDirSha = SHA256.hash(data: dirBandsRaw).map { String(format: "%02x", $0) }.joined()
            let bandDirRef = OfflineShardRef(shardKey: "band:0", sha256: bandDirSha, wireBytes: dirBandsRaw.count, rawBytes: dirBandsRaw.count, rows: accCount)
            let bandDirShard = try OfflineShardCodec.decode(dirBandsRaw, ref: bandDirRef, domain: "offline-dir", dirEpoch: 1)

            let key = "band:\(BandType.duets.offlineCode):0"
            let bbDict: [String: Any] = [
                "fmt": "fstc/1", "domain": "offline-bandboards", "shard": key,
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "songId": ["song-1"],
                    "reportedTotalEntries": [localEntries],
                    "localEntries": [localEntries],
                    "showTotals": [1],
                    "rowStart": [0],
                    "rowCount": [rowCount],
                    "row": [
                        "band": Array(0..<rowCount),
                        "rank": rowCount > 0 ? Array(1...rowCount) : [],
                        "score": (0..<rowCount).map { 200_000 - $0 * 1000 },
                        "accuracy": Array(repeating: 99, count: rowCount),
                        "fl": Array(repeating: 28, count: rowCount),
                        "season": Array(repeating: NSNull(), count: rowCount),
                        "pct": Array(repeating: 990_000, count: rowCount),
                        "memberStart": Array(0..<rowCount),
                        "memberCount": Array(repeating: 1, count: rowCount),
                    ],
                    "member": [
                        "slot": Array(repeating: 0, count: rowCount),
                        "account": Array(0..<rowCount),
                        "instrument": Array(repeating: 0, count: rowCount),
                        "score": Array(repeating: 100_000, count: rowCount),
                        "accuracy": Array(repeating: 99, count: rowCount),
                        "fl": Array(repeating: 28, count: rowCount),
                        "season": Array(repeating: NSNull(), count: rowCount),
                    ],
                ],
            ]
            let raw = try JSONSerialization.data(withJSONObject: bbDict)
            let sha = SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined()
            let ref = OfflineShardRef(shardKey: key, sha256: sha, wireBytes: raw.count, rawBytes: raw.count, rows: rowCount)
            let shard = try OfflineShardCodec.decode(raw, ref: ref, domain: "offline-bandboards", dirEpoch: 1)
            _ = try await store.applyGlobal(.init(
                manifests: [
                    "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [accRef, bandDirRef]),
                    "offline-bandboards": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [ref]),
                ],
                shards: [
                    "offline-dir": [accRef.shardKey: accShard, bandDirRef.shardKey: bandDirShard],
                    "offline-bandboards": [key: shard],
                ]
            ))
        }

        let store = OfflineSQLiteStore()
        try await seedDuetsBoard(in: store, rowCount: 25, localEntries: 150)
        let router = DataSourceRouter(source: store.readStore, settleInterval: .milliseconds(30))
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: FailingBandBoardTransport())
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-band-board-stale.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: nil)
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }

        let song = try JSONDecoder().decode(Song.self, from: Data(#"{"songId":"song-1","title":"Song One","artist":"Artist"}"#.utf8))
        let firstRowID = "fst.song-band-leaderboard.row.00000000-0000-4000-8000-000000000001:1"

        // 1. Fresh local board (no selected player) -> loads rows with NO stale disclosure.
        let freshVC = UKSongBandLeaderboardViewController(context: UKContext(session: session), song: song, bandType: BandType.duets.rawValue, page: 1, focus: nil)
        let freshWindow = ukMount(freshVC)
        defer { freshWindow.isHidden = true }
        try await ukWait { ukView("fst.song-band-leaderboard.header", in: freshVC.view) != nil && ukView(firstRowID, in: freshVC.view) != nil }
        #expect(ukView("fst.song-band-leaderboard.board-stale", in: freshVC.view) == nil)

        // Staging pub 124 reactively discloses the retained pub-123 board.
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: 124)
        try await ukWait {
            ukView("fst.song-band-leaderboard.board-stale", in: freshVC.view)?.accessibilityLabel
                == "Scores are from an earlier publication while updates load."
        }
        let stagedBanner = try #require(ukView("fst.song-band-leaderboard.board-stale", in: freshVC.view))
        #expect(stagedBanner.isAccessibilityElement == true)

        // 2. Online transport timeout on selected-player-missing live-first path -> renders stale local rows WITH disclosure.
        let staleDefaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-band-board-stale-selected.\(UUID().uuidString)"))
        let savedIdentity = try JSONEncoder().encode(
            try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: ukSamplePlayerIdB, displayName: "Ben"))
        )
        staleDefaults.set(savedIdentity, forKey: SelectedPlayerIdentity.storageKey)
        let staleSession = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: staleDefaults)
        staleSession.setPublicationForTesting(publicationId: 123, pendingPublicationId: nil)
        let staleVC = UKSongBandLeaderboardViewController(context: UKContext(session: staleSession), song: song, bandType: BandType.duets.rawValue, page: 1, focus: nil)
        let staleWindow = ukMount(staleVC)
        defer { staleWindow.isHidden = true }
        try await ukWait {
            ukView("fst.song-band-leaderboard.board-stale", in: staleVC.view) != nil
                && ukView(firstRowID, in: staleVC.view) != nil
        }
        let staleBanner = try #require(ukView("fst.song-band-leaderboard.board-stale", in: staleVC.view))
        #expect(staleBanner.isAccessibilityElement == true)
        #expect(staleBanner.accessibilityLabel == OfflineDisclosure.label(.scores, publicationId: 123))

        // 3. Stale empty board fallback -> shows "No band scores found" ALONGSIDE canonical freshness disclosure.
        try await seedDuetsBoard(in: store, rowCount: 0, localEntries: 0)
        staleSession.setPublicationForTesting(publicationId: 124, pendingPublicationId: nil)
        let emptyVC = UKSongBandLeaderboardViewController(context: UKContext(session: staleSession), song: song, bandType: BandType.duets.rawValue, page: 1, focus: nil)
        let emptyWindow = ukMount(emptyVC)
        defer { emptyWindow.isHidden = true }
        try await ukWait {
            ukView("fst.song-band-leaderboard.empty", in: emptyVC.view) != nil
                && ukView("fst.song-band-leaderboard.board-stale", in: emptyVC.view) != nil
        }
        let emptyBanner = try #require(ukView("fst.song-band-leaderboard.board-stale", in: emptyVC.view))
        #expect(emptyBanner.isAccessibilityElement == true)
        #expect(emptyBanner.accessibilityLabel == "Scores are from an earlier publication while updates load.")

        // 4. Connectivity change while a background live refresh is held pending immediately updates the disclosure.
        actor HangingBandBoardTransport: HTTPTransport {
            private var continuations: [UUID: CheckedContinuation<HTTPResult, Error>] = [:]
            private var cancelledIds: Set<UUID> = []
            private var requestCount = 0
            private var released = false

            func pendingRequests() -> Int { requestCount }
            func activePendingCount() -> Int { continuations.count }

            private func store(_ continuation: CheckedContinuation<HTTPResult, Error>, id: UUID) {
                if released || cancelledIds.remove(id) != nil {
                    continuation.resume(throwing: URLError(.cancelled))
                } else {
                    continuations[id] = continuation
                }
            }

            private func cancelOne(_ id: UUID) {
                if let continuation = continuations.removeValue(forKey: id) {
                    continuation.resume(throwing: URLError(.cancelled))
                } else {
                    cancelledIds.insert(id)
                }
            }

            func releaseAll() {
                released = true
                let waiting = Array(continuations.values)
                continuations.removeAll()
                for c in waiting { c.resume(throwing: URLError(.cancelled)) }
            }

            func send(_ request: URLRequest) async throws -> HTTPResult {
                requestCount += 1
                if released { throw URLError(.cancelled) }
                let id = UUID()
                return try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { continuation in
                        Task { self.store(continuation, id: id) }
                    }
                } onCancel: {
                    Task { await self.cancelOne(id) }
                }
            }
        }

        let liveStore = OfflineSQLiteStore()
        try await seedDuetsBoard(in: liveStore, rowCount: 25, localEntries: 150)
        let liveRouter = DataSourceRouter(source: liveStore.readStore, settleInterval: .milliseconds(30))
        let hangingTransport = HangingBandBoardTransport()
        defer { Task { await hangingTransport.releaseAll() } }
        let hangingApi = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: hangingTransport)
        let liveDefaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-band-board-conn.\(UUID().uuidString)"))
        let liveSession = FestivalSession(factory: { hangingApi }, songsStore: songsStore, dataRouter: liveRouter, selectionStorage: liveDefaults)
        liveSession.setPublicationForTesting(publicationId: 124, pendingPublicationId: nil)
        liveRouter.updateConnectivity(.offline)
        try await ukWait { liveRouter.connectivity == .offline }

        let connVC = UKSongBandLeaderboardViewController(context: UKContext(session: liveSession), song: song, bandType: BandType.duets.rawValue, page: 1, focus: nil)
        let connWindow = ukMount(connVC)
        defer { connWindow.isHidden = true }
        try await ukWait {
            ukView(firstRowID, in: connVC.view) != nil
                && ukView("fst.song-band-leaderboard.board-stale", in: connVC.view)?.accessibilityLabel
                    == OfflineDisclosure.label(.scores, publicationId: 123)
        }

        // Reconnect while pub-123 board is retained under pub-124 -> background live request hangs,
        // yet accessible disclosure updates immediately without waiting for the live request.
        liveRouter.updateConnectivity(.online)
        try await ukWait { liveRouter.connectivity == .online }
        try await ukWait {
            ukView("fst.song-band-leaderboard.board-stale", in: connVC.view)?.accessibilityLabel
                == "Scores are from an earlier publication while updates load."
        }
        let onlineBanner = try #require(ukView("fst.song-band-leaderboard.board-stale", in: connVC.view))
        #expect(onlineBanner.isAccessibilityElement == true)
        var pendingActive = false
        for _ in 0..<100 {
            if await hangingTransport.pendingRequests() >= 1, await hangingTransport.activePendingCount() >= 1 {
                pendingActive = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(pendingActive == true)

        // Reverse transition back to offline immediately restores the cached/offline disclosure.
        liveRouter.updateConnectivity(.offline)
        try await ukWait { liveRouter.connectivity == .offline }
        try await ukWait {
            ukView("fst.song-band-leaderboard.board-stale", in: connVC.view)?.accessibilityLabel
                == OfflineDisclosure.label(.scores, publicationId: 123)
        }
        let offlineBanner = try #require(ukView("fst.song-band-leaderboard.board-stale", in: connVC.view))
        #expect(offlineBanner.isAccessibilityElement == true)
    }

    @Test("WS-6: exhausted reread budget prohibits renewed local fallback on live failure across public board callers")
    func ws6ExhaustedRereadProhibitsRenewedFallbackAcrossPublicBoardCallers() async throws {
        let prevGlobal = UserDefaults.standard.object(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        let prevSongBoards = UserDefaults.standard.object(forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.topSongLeaderboards.rawValue)
        defer {
            if let prevGlobal { UserDefaults.standard.set(prevGlobal, forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topGlobalLeaderboards.rawValue) }
            if let prevSongBoards { UserDefaults.standard.set(prevSongBoards, forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.topSongLeaderboards.rawValue) }
        }

        final class FailingLiveTransport: HTTPTransport, @unchecked Sendable {
            private let lock = NSLock()
            private var _hits = 0
            var hits: Int { lock.lock(); defer { lock.unlock() }; return _hits }
            func resetHits() { lock.lock(); _hits = 0; lock.unlock() }
            func send(_ request: URLRequest) async throws -> HTTPResult {
                if request.url?.path == "/api/publication" {
                    return HTTPResult(status: 200, data: Data(#"{"contractVersion":1,"publicationId":123,"publishedScrapeId":123,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8))
                }
                lock.withLock { _hits += 1 }
                throw URLError(.timedOut)
            }
        }

        func seedAllBoards(in store: OfflineSQLiteStore, rowCount: Int) async throws {
            let accRaw = try JSONSerialization.data(withJSONObject: [
                "fmt": "fstc/1", "domain": "offline-dir", "shard": "acct:0",
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "ord": Array(0..<rowCount),
                    "id": (0..<rowCount).map { String(format: "%032x", $0 + 1) },
                    "name": (0..<rowCount).map { "Player \($0 + 1)" },
                    "fold": (0..<rowCount).map { "player \($0 + 1)" },
                ],
            ])
            let accSha = SHA256.hash(data: accRaw).map { String(format: "%02x", $0) }.joined()
            let accRef = OfflineShardRef(shardKey: "acct:0", sha256: accSha, wireBytes: accRaw.count, rawBytes: accRaw.count, rows: rowCount)
            let accShard = try OfflineShardCodec.decode(accRaw, ref: accRef, domain: "offline-dir", dirEpoch: 1)

            let bandDirRaw = try JSONSerialization.data(withJSONObject: [
                "fmt": "fstc/1", "domain": "offline-dir", "shard": "band:0",
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "ord": Array(0..<rowCount),
                    "id": (0..<rowCount).map { String(format: "00000000-0000-4000-8000-%012x", $0 + 1) },
                    "type": Array(repeating: BandType.duets.offlineCode, count: rowCount),
                    "teamKey": (0..<rowCount).map { "team-\($0 + 1)" },
                    "name": (0..<rowCount).map { "Band \($0 + 1)" },
                    "fold": (0..<rowCount).map { "band \($0 + 1)" },
                    "memberStart": Array(0..<rowCount),
                    "memberCount": Array(repeating: 1, count: rowCount),
                    "member": [
                        "slot": Array(repeating: 0, count: rowCount),
                        "account": Array(0..<rowCount),
                    ],
                ],
            ])
            let bandDirSha = SHA256.hash(data: bandDirRaw).map { String(format: "%02x", $0) }.joined()
            let bandDirRef = OfflineShardRef(shardKey: "band:0", sha256: bandDirSha, wireBytes: bandDirRaw.count, rawBytes: bandDirRaw.count, rows: rowCount)
            let bandDirShard = try OfflineShardCodec.decode(bandDirRaw, ref: bandDirRef, domain: "offline-dir", dirEpoch: 1)

            let soloRankPayloads: [String] = (0..<rowCount).map { idx in
                ukSamplePlayerRankingJSON(instrument: "Solo_Guitar", rank: idx + 1, accountId: String(format: "%032x", idx + 1), displayName: "Player \(idx + 1)")
            }
            let soloRankRaw = try JSONSerialization.data(withJSONObject: [
                "fmt": "fstc/1", "domain": "offline-rankings", "shard": "rankings/Solo_Guitar/totalscore",
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "scopeKind": [0], "code": ["Solo_Guitar"], "metric": [2],
                    "rowStart": [0], "rowCount": [rowCount], "totalRanked": [rowCount],
                    "stat": [
                        "subject": Array(0..<rowCount), "rank": (1...rowCount).map { $0 },
                        "score": (0..<rowCount).map { 250_000 - $0 },
                        "pct": Array(repeating: 995_000, count: rowCount),
                        "fc": Array(repeating: 8, count: rowCount),
                        "played": Array(repeating: 10, count: rowCount),
                        "payload": soloRankPayloads,
                    ],
                ],
            ])
            let soloRankSha = SHA256.hash(data: soloRankRaw).map { String(format: "%02x", $0) }.joined()
            let soloRankRef = OfflineShardRef(shardKey: "rankings/Solo_Guitar/totalscore", sha256: soloRankSha, wireBytes: soloRankRaw.count, rawBytes: soloRankRaw.count, rows: rowCount)
            let soloRankShard = try OfflineShardCodec.decode(soloRankRaw, ref: soloRankRef, domain: "offline-rankings", dirEpoch: 1)

            let bandRankPayloads: [String] = (0..<rowCount).map { idx in
                let bid = String(format: "00000000-0000-4000-8000-%012x", idx + 1)
                return """
                {"bandId":"\(bid)","teamKey":"team-\(idx + 1)","teamMembers":[{"accountId":"\(String(format: "%032x", idx + 1))","displayName":"Player \(idx + 1)","instruments":["Solo_Guitar"]}],"songsPlayed":10,"totalChartedSongs":10,"coverage":1.0,"rawSkillRating":0.95,"adjustedSkillRating":0.95,"adjustedSkillRank":\(idx + 1),"weightedRating":0.95,"weightedRank":\(idx + 1),"fcRate":0.8,"fcRateRank":\(idx + 1),"totalScore":\(420_000 - idx),"totalScoreRank":\(idx + 1),"avgAccuracy":99.0,"fullComboCount":8,"avgStars":5.0,"bestRank":1,"avgRank":1.0}
                """
            }
            let bandRankRaw = try JSONSerialization.data(withJSONObject: [
                "fmt": "fstc/1", "domain": "offline-rankings", "shard": "rankings/Band_Duets/totalscore",
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "scopeKind": [1], "code": ["Band_Duets"], "metric": [2],
                    "rowStart": [0], "rowCount": [rowCount], "totalRanked": [rowCount],
                    "stat": [
                        "subject": Array(0..<rowCount), "rank": (1...rowCount).map { $0 },
                        "score": (0..<rowCount).map { 250_000 - $0 },
                        "pct": Array(repeating: 995_000, count: rowCount),
                        "fc": Array(repeating: 8, count: rowCount),
                        "played": Array(repeating: 10, count: rowCount),
                        "payload": bandRankPayloads,
                    ],
                ],
            ])
            let bandRankSha = SHA256.hash(data: bandRankRaw).map { String(format: "%02x", $0) }.joined()
            let bandRankRef = OfflineShardRef(shardKey: "rankings/Band_Duets/totalscore", sha256: bandRankSha, wireBytes: bandRankRaw.count, rawBytes: bandRankRaw.count, rows: rowCount)
            let bandRankShard = try OfflineShardCodec.decode(bandRankRaw, ref: bandRankRef, domain: "offline-rankings", dirEpoch: 1)

            let soloBoardRaw = try JSONSerialization.data(withJSONObject: [
                "fmt": "fstc/1", "domain": "offline-boards", "shard": "inst:0:0",
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "songId": ["song-1"], "reportedTotalEntries": [rowCount], "localEntries": [rowCount],
                    "showTotals": [1], "rawMaxScore": [NSNull()], "leewayRemovedAbove": [NSNull()], "leewayExact": [NSNull()],
                    "rowStart": [0], "rowCount": [rowCount],
                    "row": [
                        "account": Array(0..<rowCount), "rank": (1...rowCount).map { $0 },
                        "apiRank": (1...rowCount).map { $0 },
                        "score": (0..<rowCount).map { 250_000 - $0 * 100 },
                        "accuracy": Array(repeating: 99, count: rowCount),
                        "fl": Array(repeating: 28, count: rowCount),
                        "season": Array(repeating: NSNull(), count: rowCount),
                        "pct": Array(repeating: 990_000, count: rowCount),
                    ],
                ],
            ])
            let soloBoardSha = SHA256.hash(data: soloBoardRaw).map { String(format: "%02x", $0) }.joined()
            let soloBoardRef = OfflineShardRef(shardKey: "inst:0:0", sha256: soloBoardSha, wireBytes: soloBoardRaw.count, rawBytes: soloBoardRaw.count, rows: rowCount)
            let soloBoardShard = try OfflineShardCodec.decode(soloBoardRaw, ref: soloBoardRef, domain: "offline-boards", dirEpoch: 1)

            let bandBoardRaw = try JSONSerialization.data(withJSONObject: [
                "fmt": "fstc/1", "domain": "offline-bandboards", "shard": "band:0:0",
                "pub": 123, "dirEpoch": 1,
                "cols": [
                    "songId": ["song-1"], "reportedTotalEntries": [rowCount], "localEntries": [rowCount],
                    "showTotals": [1], "rowStart": [0], "rowCount": [rowCount],
                    "row": [
                        "band": Array(0..<rowCount), "rank": (1...rowCount).map { $0 },
                        "score": (0..<rowCount).map { 250_000 - $0 * 100 },
                        "accuracy": Array(repeating: 99, count: rowCount),
                        "fl": Array(repeating: 28, count: rowCount),
                        "season": Array(repeating: NSNull(), count: rowCount),
                        "pct": Array(repeating: 990_000, count: rowCount),
                        "memberStart": Array(0..<rowCount), "memberCount": Array(repeating: 1, count: rowCount),
                    ],
                    "member": [
                        "slot": Array(repeating: 0, count: rowCount),
                        "account": Array(0..<rowCount),
                        "instrument": Array(repeating: 0, count: rowCount),
                        "score": Array(repeating: 100_000, count: rowCount),
                        "accuracy": Array(repeating: 99, count: rowCount),
                        "fl": Array(repeating: 28, count: rowCount),
                        "season": Array(repeating: NSNull(), count: rowCount),
                    ],
                ],
            ])
            let bandBoardSha = SHA256.hash(data: bandBoardRaw).map { String(format: "%02x", $0) }.joined()
            let bandBoardRef = OfflineShardRef(shardKey: "band:0:0", sha256: bandBoardSha, wireBytes: bandBoardRaw.count, rawBytes: bandBoardRaw.count, rows: rowCount)
            let bandBoardShard = try OfflineShardCodec.decode(bandBoardRaw, ref: bandBoardRef, domain: "offline-bandboards", dirEpoch: 1)

            _ = try await store.applyGlobal(.init(
                manifests: [
                    "offline-dir": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [accRef, bandDirRef]),
                    "offline-rankings": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [soloRankRef, bandRankRef]),
                    "offline-boards": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [soloBoardRef]),
                    "offline-bandboards": .init(status: .ready, position: "e1.123", publicationId: 123, dirEpoch: 1, shards: [bandBoardRef]),
                ],
                shards: [
                    "offline-dir": [accRef.shardKey: accShard, bandDirRef.shardKey: bandDirShard],
                    "offline-rankings": [soloRankRef.shardKey: soloRankShard, bandRankRef.shardKey: bandRankShard],
                    "offline-boards": [soloBoardRef.shardKey: soloBoardShard],
                    "offline-bandboards": [bandBoardRef.shardKey: bandBoardShard],
                ]
            ))
        }

        let store = OfflineSQLiteStore()
        let blocking = UKBlockingOfflineReadSource(store.readStore)
        let router = DataSourceRouter(source: blocking, settleInterval: .milliseconds(30))
        let transport = FailingLiveTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.ws6-exhausted-reread.\(UUID().uuidString)"))
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)
        session.setPublicationForTesting(publicationId: 123, pendingPublicationId: nil)
        router.updateConnectivity(.online)
        try await ukWait { router.connectivity == .online }

        func assertTwoRolloversProhibitFallback(
            expectedPages: [Int],
            readPages: () -> [Int],
            invoke: @escaping @MainActor () async throws -> Void
        ) async throws {
            // Initial 40 rows (2 pages, exhausted) -> request page 3 clamps to page 2.
            // Rollover #1 before page 2 read grows to 60 rows (3 pages) -> consumes the 1-reread budget to read page 3.
            // Rollover #2 before page 3 read shrinks to 20 rows (1 page) -> exhausts reread budget ->
            // .fallthroughLive(.prohibited) -> live transport throws URLError(.timedOut) with ZERO extra local fallback reads!
            try await seedAllBoards(in: store, rowCount: 40)
            blocking.resetRecordedPages()
            transport.resetHits()
            blocking.setSuspendedPages([2])
            let task = Task<Void, Error> { try await invoke() }
            try await ukWait { blocking.suspendedPage == 2 }
            try await seedAllBoards(in: store, rowCount: 60)
            blocking.setSuspendedPages([3])
            blocking.resumeSuspendedPage()
            try await ukWait { blocking.suspendedPage == 3 }
            try await seedAllBoards(in: store, rowCount: 20)
            blocking.resumeSuspendedPage()
            do {
                try await task.value
                Issue.record("Expected URLError after exhausted reread budget on live failure")
            } catch {
                #expect(error is URLError)
            }
            #expect(transport.hits == 1)
            // Must contain ONLY the pre-route probe (if any) + the 2 reconciled reads (page 2, then page 3) — zero renewed fallback read after live failed!
            #expect(readPages() == expectedPages)
        }

        try await assertTwoRolloversProhibitFallback(expectedPages: [2, 3], readPages: { blocking.recordedRankingsPages }) {
            _ = try await session.rankings(instrument: .lead, rankBy: .totalscore, page: 3, pageSize: 25)
        }
        try await assertTwoRolloversProhibitFallback(expectedPages: [2, 3], readPages: { blocking.recordedBandRankingsPages }) {
            _ = try await session.bandRankings(bandType: .duets, rankBy: .totalscore, page: 3, pageSize: 25)
        }
        try await assertTwoRolloversProhibitFallback(expectedPages: [3, 2, 3], readPages: { blocking.recordedSoloBoardPages }) {
            _ = try await session.leaderboard(songId: "song-1", instrument: .lead, page: 3, top: 25, leeway: nil)
        }
        try await assertTwoRolloversProhibitFallback(expectedPages: [3, 2, 3], readPages: { blocking.recordedBandBoardPages }) {
            _ = try await session.songBandLeaderboard(songId: "song-1", bandType: .duets, page: 3, pageSize: 25)
        }
    }

    @Test func coldOfflineProfileReloadsWhenConcurrentRefreshSelectedPlayerAdvancesReadSeq() async throws {
        let prevScores = UserDefaults.standard.object(forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        UserDefaults.standard.set(true, forKey: SyncDomainSettings.selectedProfileScores.rawValue)
        defer {
            if let prevScores { UserDefaults.standard.set(prevScores, forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
            else { UserDefaults.standard.removeObject(forKey: SyncDomainSettings.selectedProfileScores.rawValue) }
        }

        let store = OfflineSQLiteStore()
        try await seedLocalSelectedPlayerPack(in: store, publicationId: 123, leadRank: 50)
        let blocking = UKBlockingOfflineReadSource(store.readStore)
        let router = DataSourceRouter(source: blocking, settleInterval: .milliseconds(30))
        router.updateConnectivity(.offline)
        let transport = UKTransitionTransport()
        let api = try FestivalAPI(baseURL: URL(string: "https://example.invalid")!, transport: transport)
        let (songsStore, songsRoot) = try await ukMakeSeededSongsStore(publicationId: 123)
        defer { try? FileManager.default.removeItem(at: songsRoot) }
        let defaults = try #require(UserDefaults(suiteName: "fst.uktests.cold-offline-refresh-race.\(UUID().uuidString)"))
        let savedIdentity = try JSONEncoder().encode(
            try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: ukSamplePlayerId, displayName: "Ana"))
        )
        defaults.set(savedIdentity, forKey: SelectedPlayerIdentity.storageKey)
        let session = FestivalSession(factory: { api }, songsStore: songsStore, dataRouter: router, selectionStorage: defaults)

        // Suspend the initial Profile's extras read AFTER it has captured stamp(readSeq: 0, isLocal: true).
        blocking.suspendNextSubjectDocument(artifact: "p.rank_history")
        let vc = UKPlayerProfileViewController(
            context: UKContext(session: session),
            accountId: ukSamplePlayerId,
            displayName: "Ana"
        )
        let window = ukMount(vc)
        defer { window.isHidden = true }
        try await ukWait { blocking.isSubjectDocumentSuspended }

        // Concurrent cold-launch refreshSelectedPlayer() commits local scores and advances committedSelectedProfileReadSeq (0 -> 1).
        await session.refreshSelectedPlayer()
        #expect(session.playerLoadState == .available)
        blocking.resumeSubjectDocument()

        // Profile MUST reload cleanly against the new committed read generation instead of rendering `.failed(.offline)`.
        try await ukWait {
            ukView("fst.player.global-rank.Solo_Guitar.available", in: vc.view) != nil
                && vc.loadCompletionCountForTesting >= 2
        }
        #expect(ukView("fst.player.error", in: vc.view) == nil)
        #expect(!transport.requests.contains("/api/player/\(ukSamplePlayerId)"))
        // Wait briefly for any single background refresh triggered by refreshSelectedPlayer()'s
        // selectedPlayerScores sync-revision bump, then verify reads stay flat (zero retry loop).
        try await Task.sleep(for: .milliseconds(80))
        let readsAfterSettle = blocking.subjectScoresReadCount
        try await Task.sleep(for: .milliseconds(160))
        #expect(blocking.subjectScoresReadCount == readsAfterSettle)
    }
}
#endif
