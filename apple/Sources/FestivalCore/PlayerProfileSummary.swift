import Foundation

/// The committed leaderboard summary for a player with no registered subject pack.
public struct PlayerProfileSummary: Equatable, Sendable {
    public let accountId: String
    public let displayName: String?
    public let ranks: [Instrument: Int]
    public let scores: [Instrument: Int64]
    public let percentiles: [Instrument: Int]

    public init(accountId: String, displayName: String? = nil, ranks: [Instrument: Int] = [:],
                scores: [Instrument: Int64] = [:], percentiles: [Instrument: Int] = [:]) {
        self.accountId = accountId
        self.displayName = displayName
        self.ranks = ranks
        self.scores = scores
        self.percentiles = percentiles
    }

    public static func identifier(scope: String, tile: String) -> String { "fst.player.stat.\(scope).\(tile)" }

    /// R9: summary-only solo profiles retain these unfiltered rank tiles, never raw aggregates.
    public static let summaryTileIDs = ["global-rank", "total-score", "percentile"]

    public func showsTile(_ id: String, filterInvalidScores: Bool, summary: Bool) -> Bool {
        !summary || !filterInvalidScores || Self.summaryTileIDs.contains(id)
    }
}
