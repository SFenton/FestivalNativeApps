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
    public init(response: LeaderboardResponse, rankSources: [OfflineRankSource], coverage: OfflineBoardCoverage) {
        self.response = response; self.rankSources = rankSources; self.coverage = coverage
    }
}
public struct OfflineBandBoardPage: Sendable {
    public let response: SongBandLeaderboardResponse
    public let coverage: OfflineBoardCoverage
}
public struct OfflineRankingRow: Sendable {
    public let subject: String
    public let rank: Int
    public let score: Int64?
    public let pct: Int?
    public let fc: Int?
    public let played: Int?
    public let payload: String?
}
public struct OfflineRankingPage: Sendable {
    public let rows: [OfflineRankingRow]
    public let totalRanked: Int
}
public struct OfflineBandRankingPage: Sendable {
    public let rows: [OfflineRankingRow]
    public let totalRanked: Int
}
public struct OfflinePlayerSummary: Sendable { public let rows: [OfflineRankingRow] }
public struct OfflineBandSummary: Sendable { public let rows: [OfflineRankingRow] }
public struct OfflineSubjectInfo: Sendable {
    public let key: String
    public let kind: Int
    public let position: String
    public let publicationId: Int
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
}

/// The off-main-actor read boundary used by WS-6 and WS-8.
public protocol OfflineReadSource: Sendable {
    func domainCoverage() throws -> OfflineCoverageSnapshot
    func soloBoard(songId: String, instrument: Instrument, leeway: Double?, page: Int, pageSize: Int) throws -> OfflineSoloBoardPage?
    func bandBoard(songId: String, bandType: BandType, comboId: String?, page: Int, pageSize: Int) throws -> OfflineBandBoardPage?
    func rankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineRankingPage?
    func playerRankRow(scope: String, metric: Int, accountId: String) throws -> OfflineRankingRow?
    func bandRankings(scope: String, metric: Int, page: Int, pageSize: Int) throws -> OfflineBandRankingPage?
    func playerPresence(accountId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence
    func bandPresence(bandId: String, requiredArtifacts: Set<String>) throws -> OfflineEntityPresence
    func bandId(bandType: String, teamKey: String) throws -> UUID?
    func playerSummary(accountId: String) throws -> OfflinePlayerSummary?
    func bandSummary(bandId: String) throws -> OfflineBandSummary?
    func searchAccounts(query: String, limit: Int) throws -> [String]
    func searchBands(query: String, limit: Int) throws -> [String]
    func subject(_ key: String) throws -> OfflineSubjectInfo?
    func subjectScores(accountId: String) throws -> [PlayerScore]
    func subjectDocument(_ key: String, artifact: String) throws -> Data?
    func subjectStatus(_ key: String) throws -> OfflineSubjectStatus?
    func suggestionsSnapshot(mode: String, includeRivals: Bool) throws -> OfflineSuggestionsRawSnapshot
    func meta(_ key: String) throws -> String?
}
