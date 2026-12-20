import XCTest
@testable import FestivalCore

final class BandProfileSummaryTests: XCTestCase {
    func testIdentifiersAndSummary() {
        let summary = BandProfileSummary(bandId: "b", rank: 2, score: 10)
        XCTAssertEqual(summary.rank, 2)
        XCTAssertEqual(summary.score, 10)
        XCTAssertEqual(BandProfileSummary.identifier(scope: "summary", tile: "rank"), "fst.band.stat.summary.rank")
    }
}
