import Foundation

// MARK: - Offline reads

public enum OfflineReadError: Error, Equatable, Sendable { case unavailable, corrupt }
public enum OfflineRankSource: String, Sendable { case computed, choptExact, epic, localFiltered }
public enum OfflineSubjectStatus: String, Sendable { case ready, building, notRegistered = "not_registered" }
public enum SubjectFamily: String, CaseIterable, Sendable { case scores, rivals }

public struct OfflineCoverageSnapshot: Sendable {
    public let domains: [String: OfflineDomainCoverage]
    public let syncedSoloInstruments: Set<Instrument>
    public init(domains: [String: OfflineDomainCoverage] = [:], syncedSoloInstruments: Set<Instrument> = []) {
        self.domains = domains; self.syncedSoloInstruments = syncedSoloInstruments
    }
}
public struct OfflineDomainCoverage: Sendable {
    public let publicationId: Int
    public let dirEpoch: Int?
    public let position: String
    public init(publicationId: Int, dirEpoch: Int?, position: String) {
        self.publicationId = publicationId; self.dirEpoch = dirEpoch; self.position = position
    }
}

/// One subject document paired with its subject publication from a single SQLite read snapshot.
public struct OfflineSubjectDocumentSnapshot: Sendable, Equatable {
    public let publicationId: Int
    public let body: Data
    public init(publicationId: Int, body: Data) {
        self.publicationId = publicationId
        self.body = body
    }
}

/// One global player ranking row paired with its domain publication and total count from a single SQLite read snapshot.
public struct OfflinePlayerRankRowSnapshot: Sendable {
    public let publicationId: Int
    public let row: OfflineRankingRow
    public let totalRanked: Int
    public init(publicationId: Int, row: OfflineRankingRow, totalRanked: Int) {
        self.publicationId = publicationId
        self.row = row
        self.totalRanked = totalRanked
    }
}

/// Selected player scores paired with their subject publication from a single SQLite read snapshot.
public struct OfflineSubjectScoresSnapshot: Sendable {
    public let publicationId: Int
    public let scores: [PlayerScore]
    public init(publicationId: Int, scores: [PlayerScore]) {
        self.publicationId = publicationId
        self.scores = scores
    }
}
public struct OfflineBoardCoverage: Equatable, Sendable {
    public let hasCommittedRow: Bool
    public let validRowCount: Int
    public let isExhausted: Bool
    public init(hasCommittedRow: Bool, validRowCount: Int, isExhausted: Bool) {
        self.hasCommittedRow = hasCommittedRow; self.validRowCount = validRowCount; self.isExhausted = isExhausted
    }
}
public enum OfflineEntityPresence: Equatable, Sendable {
    case selectedPack(artifacts: Set<String>)
    case summary
    case absent
}
public struct OfflineSoloBoardPage: Sendable {
    public let response: LeaderboardResponse
    public let rankSources: [OfflineRankSource]
    public let coverage: OfflineBoardCoverage
    public let publicationId: Int?
    public init(response: LeaderboardResponse, rankSources: [OfflineRankSource], coverage: OfflineBoardCoverage, publicationId: Int? = nil) {
        self.response = response; self.rankSources = rankSources; self.coverage = coverage; self.publicationId = publicationId
    }
}
public struct OfflineBandBoardPage: Sendable {
    public let response: SongBandLeaderboardResponse
    public let coverage: OfflineBoardCoverage
    public let publicationId: Int?
    /// True when the selected player's `p.band_song_scores` artifact matched this board's
    /// publication so an absent `selectedPlayerEntry` is authoritative rather than unknown.
    public let hasSelectedPlayerBandScores: Bool
    public init(
        response: SongBandLeaderboardResponse,
        coverage: OfflineBoardCoverage,
        publicationId: Int? = nil,
        hasSelectedPlayerBandScores: Bool = false
    ) {
        self.response = response
        self.coverage = coverage
        self.publicationId = publicationId
        self.hasSelectedPlayerBandScores = hasSelectedPlayerBandScores
    }
}
public struct OfflineRankingRow: Sendable {
    public let subject: String
    public let rank: Int
    public let score: Int64?
    public let pct: Int?
    public let fc: Int?
    public let played: Int?
    public let payload: String?
    public let scope: String?
    public let displayName: String?
    public let memberDisplayNames: [String: String]
    public let teamKey: String?
    public let memberAccountIds: [String]
    public init(subject: String, rank: Int, score: Int64?, pct: Int?, fc: Int?, played: Int?, payload: String?, scope: String? = nil, displayName: String? = nil, memberDisplayNames: [String: String] = [:], teamKey: String? = nil, memberAccountIds: [String] = []) {
        self.subject = subject; self.rank = rank; self.score = score; self.pct = pct
        self.fc = fc; self.played = played; self.payload = payload; self.scope = scope
        self.displayName = displayName; self.memberDisplayNames = memberDisplayNames
        self.teamKey = teamKey; self.memberAccountIds = memberAccountIds
    }
}
public struct OfflineRankingPage: Sendable {
    public let rows: [OfflineRankingRow]
    public let totalRanked: Int
    public init(rows: [OfflineRankingRow], totalRanked: Int) {
        self.rows = rows; self.totalRanked = totalRanked
    }
}
/// Atomic snapshot of one global/combo rankings page, its local/reported totals, and the
/// `offline-rankings` domain publication read inside a single SQLite reader transaction.
public struct OfflineRankingPageSnapshot: Sendable {
    public let publicationId: Int
    public let rows: [OfflineRankingRow]
    public let totalRanked: Int
    public let localRowCount: Int
    public init(publicationId: Int, rows: [OfflineRankingRow], totalRanked: Int, localRowCount: Int) {
        self.publicationId = publicationId
        self.rows = rows
        self.totalRanked = totalRanked
        self.localRowCount = localRowCount
    }
}
public struct OfflineBandRankingPage: Sendable {
    public let rows: [OfflineRankingRow]
    public let totalRanked: Int
    public init(rows: [OfflineRankingRow], totalRanked: Int) {
        self.rows = rows; self.totalRanked = totalRanked
    }
}
/// Atomic snapshot of one global band-rankings page, its local/reported totals, and the
/// `offline-rankings` domain publication read inside a single SQLite reader transaction.
public struct OfflineBandRankingPageSnapshot: Sendable {
    public let publicationId: Int
    public let rows: [OfflineRankingRow]
    public let totalRanked: Int
    public let localRowCount: Int
    public init(publicationId: Int, rows: [OfflineRankingRow], totalRanked: Int, localRowCount: Int) {
        self.publicationId = publicationId
        self.rows = rows
        self.totalRanked = totalRanked
        self.localRowCount = localRowCount
    }
}
public struct OfflinePlayerSummary: Sendable {
    public let rows: [OfflineRankingRow]
    public init(rows: [OfflineRankingRow]) { self.rows = rows }
}
public struct OfflineBandSummary: Sendable {
    public let rows: [OfflineRankingRow]
    public init(rows: [OfflineRankingRow]) { self.rows = rows }
}
public struct OfflineSubjectInfo: Sendable {
    public let key: String
    public let kind: Int
    public let position: String
    public let publicationId: Int
    public init(key: String, kind: Int, position: String, publicationId: Int) {
        self.key = key; self.kind = kind; self.position = position; self.publicationId = publicationId
    }
}
public struct OfflineSuggestionsRawSnapshot: Sendable {
    public let subjectKey: String?
    public let subjectStatus: OfflineSubjectStatus?
    public let publicationId: Int?
    public let hasCommittedScoresShard: Bool
    public let playerScores: [PlayerScore]
    public let playerRankingsDoc: Data?
    public let scoreHistoryDoc: Data?
    public let rivalsAllDoc: Data?
    public let rivalsLeaderboardDoc: Data?
    public let bandProfileDoc: Data?
    public let bandSongRowsDoc: Data?
    public let bandExtremesDoc: Data?
    public let songMaxScoresMetaJSON: String?
    public let seasonsMetaJSON: String?
    public let bandCombosMetaJSON: String?

    public init(subjectKey: String?, subjectStatus: OfflineSubjectStatus?, publicationId: Int?,
                hasCommittedScoresShard: Bool, playerScores: [PlayerScore], playerRankingsDoc: Data?,
                scoreHistoryDoc: Data?, rivalsAllDoc: Data?, rivalsLeaderboardDoc: Data?,
                bandProfileDoc: Data?, bandSongRowsDoc: Data?, bandExtremesDoc: Data?,
                songMaxScoresMetaJSON: String?, seasonsMetaJSON: String?, bandCombosMetaJSON: String?) {
        self.subjectKey = subjectKey; self.subjectStatus = subjectStatus; self.publicationId = publicationId
        self.hasCommittedScoresShard = hasCommittedScoresShard; self.playerScores = playerScores
        self.playerRankingsDoc = playerRankingsDoc; self.scoreHistoryDoc = scoreHistoryDoc
        self.rivalsAllDoc = rivalsAllDoc; self.rivalsLeaderboardDoc = rivalsLeaderboardDoc
        self.bandProfileDoc = bandProfileDoc; self.bandSongRowsDoc = bandSongRowsDoc
        self.bandExtremesDoc = bandExtremesDoc; self.songMaxScoresMetaJSON = songMaxScoresMetaJSON
        self.seasonsMetaJSON = seasonsMetaJSON; self.bandCombosMetaJSON = bandCombosMetaJSON
    }
}

/// The off-main-actor read boundary used by WS-6 and WS-8.
public protocol OfflineReadSource: Sendable {
    func domainCoverage() throws -> OfflineCoverageSnapshot
    func soloBoard(songId: String, instrument: Instrument, leeway: Double?, page: Int, pageSize: Int) throws -> OfflineSoloBoardPage?
    func bandBoard(songId: String, bandType: BandType, comboId: String?, page: Int, pageSize: Int) throws -> OfflineBandBoardPage?
    func bandBoard(songId: String, bandType: BandType, comboId: String?, page: Int, pageSize: Int, accountId: String?) throws -> OfflineBandBoardPage?
    func rankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineRankingPage?
    func rankingsWithPublication(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineRankingPageSnapshot?
    func playerRankRow(scope: String, metric: Int, accountId: String) throws -> OfflineRankingRow?
    func playerRankRowWithPublication(scope: String, metric: Int, accountId: String) throws -> OfflinePlayerRankRowSnapshot?
    func bandRankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineBandRankingPage?
    func bandRankingsWithPublication(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineBandRankingPageSnapshot?
    func playerPresence(accountId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence
    func bandPresence(bandId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence
    func bandId(bandType: String, teamKey: String) throws -> UUID?
    func bandMembers(bandType: BandType, teamKey: String) throws -> [BandMember]?
    func playerSummary(accountId: String) throws -> OfflinePlayerSummary?
    func bandSummary(bandId: String) throws -> OfflineBandSummary?
    func bandSummaryIdentity(bandId: String) throws -> (bandType: BandType, teamKey: String, members: [BandMember])?
    func searchAccounts(query: String, limit: Int) throws -> [String]
    func searchBands(query: String, limit: Int) throws -> [String]
    func subject(_ key: String) throws -> OfflineSubjectInfo?
    func subjectScores(accountId: String) throws -> [PlayerScore]
    func subjectScoresWithPublication(accountId: String) throws -> OfflineSubjectScoresSnapshot?
    func cachedPlayerScores(accountId: String) throws -> OfflineSubjectScoresSnapshot?
    func subjectDocument(_ key: String, artifact: String) throws -> Data?
    func subjectDocumentWithPublication(_ key: String, artifact: String) throws -> OfflineSubjectDocumentSnapshot?
    func subjectStatus(_ key: String) throws -> OfflineSubjectStatus?
    func suggestionsSnapshot(mode: String, includeRivals: Bool) throws -> OfflineSuggestionsRawSnapshot
    func meta(_ key: String) throws -> String?
    func playerNotifications(accountId: String) throws -> (envelope: ImprovementNotificationsEnvelope, publicationId: Int?, isSyncedArtifact: Bool)?
    func comboTotalChartedSongs(instruments: [Instrument]) throws -> Int
}

public extension OfflineReadSource {
    func cachedPlayerScores(accountId: String) throws -> OfflineSubjectScoresSnapshot? { nil }
    func playerNotifications(accountId: String) throws -> (envelope: ImprovementNotificationsEnvelope, publicationId: Int?, isSyncedArtifact: Bool)? { nil }
    func comboTotalChartedSongs(instruments: [Instrument]) throws -> Int { 0 }
    func bandMembers(bandType: BandType, teamKey: String) throws -> [BandMember]? { nil }
    func bandBoard(songId: String, bandType: BandType, comboId: String?, page: Int, pageSize: Int, accountId: String?) throws -> OfflineBandBoardPage? {
        try bandBoard(songId: songId, bandType: bandType, comboId: comboId, page: page, pageSize: pageSize)
    }

    func bandSummaryIdentity(bandId: String) throws -> (bandType: BandType, teamKey: String, members: [BandMember])? { nil }

    func rankingsWithPublication(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineRankingPageSnapshot? {
        guard let publication = try domainCoverage().domains["offline-rankings"]?.publicationId,
              let board = try rankings(scope: scope, metric: metric, page: page, pageSize: pageSize) else { return nil }
        let localCount = try rankings(scope: scope, metric: metric, page: 1, pageSize: OfflineSyncLimits.topN)?.rows.count ?? board.rows.count
        return .init(publicationId: publication, rows: board.rows, totalRanked: board.totalRanked, localRowCount: localCount)
    }

    func bandRankingsWithPublication(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineBandRankingPageSnapshot? {
        guard let publication = try domainCoverage().domains["offline-rankings"]?.publicationId,
              let board = try bandRankings(scope: scope, metric: metric, page: page, pageSize: pageSize) else { return nil }
        let localCount = try bandRankings(scope: scope, metric: metric, page: 1, pageSize: OfflineSyncLimits.topN)?.rows.count ?? board.rows.count
        return .init(publicationId: publication, rows: board.rows, totalRanked: board.totalRanked, localRowCount: localCount)
    }

    func playerRankRowWithPublication(scope: String, metric: Int, accountId: String) throws -> OfflinePlayerRankRowSnapshot? {
        guard let publication = try domainCoverage().domains["offline-rankings"]?.publicationId,
              let row = try playerRankRow(scope: scope, metric: metric, accountId: accountId) else { return nil }
        let total = try rankings(scope: scope, metric: metric, page: 1, pageSize: 1)?.totalRanked ?? 0
        return .init(publicationId: publication, row: row, totalRanked: total)
    }

    func subjectScoresWithPublication(accountId: String) throws -> OfflineSubjectScoresSnapshot? {
        guard let publication = try subject("p:\(accountId)")?.publicationId else { return nil }
        return .init(publicationId: publication, scores: try subjectScores(accountId: accountId))
    }

    func subjectDocumentWithPublication(_ key: String, artifact: String) throws -> OfflineSubjectDocumentSnapshot? {
        guard let publication = try subject(key)?.publicationId,
              let body = try subjectDocument(key, artifact: artifact) else { return nil }
        return .init(publicationId: publication, body: body)
    }
}
