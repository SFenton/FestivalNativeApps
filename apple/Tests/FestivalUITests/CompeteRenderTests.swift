#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Your rank under a preview (#370)

/// The policy behind the viewer's own preview row: rank 45 opens page 2 (25 rows a page)
/// with the row revealed, rank 26 page 2, rank 6 page 1; a row with no usable rank opens
/// Statistics, as the full board's pinned footer does (#370).
@Test(arguments: [(45, 2), (26, 2), (25, 1), (6, 1)])
func competePreviewSpotlightOpensThePageWithTheRank(rank: Int, page: Int) throws {
    let entry = try competeSpotlightEntry(rank: rank)
    #expect(CompetePreviewSpotlight.route(for: entry, instrument: .bass)
        == .fullRankings(instrument: .bass, rankBy: "totalscore", page: page, focusSelected: true))
    #expect(CompetePreviewSpotlight.action(for: entry).footerLabel(for: .player, rank: rank).hasSuffix(
        "Jump to your position."
    ))
}

@Test func competePreviewSpotlightWithoutRankOpensStatistics() throws {
    #expect(CompetePreviewSpotlight.route(for: try competeSpotlightEntry(rank: 0), instrument: .lead) == .statistics)
}

/// A viewer's ranking row at `rank` on every metric.
private func competeSpotlightEntry(rank: Int) throws -> AccountRankingEntry {
    let body: [String: Any] = [
        "accountId": "fixture-riv", "displayName": "Fixture Viewer", "songsPlayed": 40, "totalChartedSongs": 50,
        "coverage": 0.8, "rawSkillRating": 0.02, "adjustedSkillRating": 0.02, "adjustedSkillRank": rank,
        "weightedRating": 0.03, "weightedRank": rank, "fcRate": 0.5, "fcRateRank": rank, "totalScore": 1000,
        "totalScoreRank": rank, "maxScorePercent": 0.9, "maxScorePercentRank": rank, "avgAccuracy": 0.9,
        "fullComboCount": 2, "avgStars": 4.5, "bestRank": 1, "avgRank": 2.5,
    ]
    return try JSONDecoder().decode(AccountRankingEntry.self, from: JSONSerialization.data(withJSONObject: body))
}

#endif
