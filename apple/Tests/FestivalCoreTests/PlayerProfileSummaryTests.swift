import XCTest
@testable import FestivalCore

final class PlayerProfileSummaryTests: XCTestCase {
    func testR9RetainsOnlyUnfilteredSummaryTiles() {
        let summary = PlayerProfileSummary(accountId: "a")
        for id in ["global-rank", "total-score", "percentile"] {
            XCTAssertTrue(summary.showsTile(id, filterInvalidScores: true, summary: true))
            XCTAssertEqual(PlayerProfileSummary.identifier(scope: "lead", tile: id), "fst.player.stat.lead.\(id)")
        }
        for id in ["full-combos", "songs-played", "avg-accuracy"] {
            XCTAssertFalse(summary.showsTile(id, filterInvalidScores: true, summary: true))
            XCTAssertTrue(summary.showsTile(id, filterInvalidScores: false, summary: true))
        }
    }
}
