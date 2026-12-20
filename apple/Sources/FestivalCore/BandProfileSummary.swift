import Foundation

/// The committed leaderboard summary for a band without a registered subject pack.
public struct BandProfileSummary: Equatable, Sendable {
    public let bandId: String
    public let teamKey: String?
    public let bandType: BandType?
    public let members: [BandMember]
    public let rank: Int?
    public let score: Int64?
    public let percentile: Int?

    public init(bandId: String, teamKey: String? = nil, bandType: BandType? = nil,
                members: [BandMember] = [], rank: Int? = nil, score: Int64? = nil, percentile: Int? = nil) {
        self.bandId = bandId
        self.teamKey = teamKey
        self.bandType = bandType
        self.members = members
        self.rank = rank
        self.score = score
        self.percentile = percentile
    }

    public static func identifier(scope: String, tile: String) -> String { "fst.band.stat.\(scope).\(tile)" }
}
