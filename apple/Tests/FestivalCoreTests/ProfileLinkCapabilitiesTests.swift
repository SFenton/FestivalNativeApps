import XCTest
@testable import FestivalCore

final class ProfileLinkCapabilitiesTests: XCTestCase {
    func testTierAndRankingBoundaries() {
        let resolve = ProfileLinkCapabilities.resolve(tier: .leaderboardSummary, connectivity: .offline, globalBoardsLocal: true)
        XCTAssertEqual(resolve(.songs(.overall(.hasFCs, visible: [.lead]))), .gated(.songs(.overall(.hasFCs, visible: [.lead])), .scoresOnlineOnly))
        XCTAssertEqual(resolve(.fullRankings(.lead, rankBy: "totalscore")), .enabled(.fullRankings(.lead, rankBy: "totalscore")))
        XCTAssertEqual(resolve(.bandRankings(.duets, rankBy: .totalscore, page: 9)),
                       .gated(.bandRankings(.duets, rankBy: .totalscore, page: 9), .rankingsBeyondTopN(limit: 200)))
        XCTAssertFalse(ProfileLinkCapabilities.allowsProfile(presence: .absent, connectivity: .offline))
        XCTAssertTrue(ProfileLinkCapabilities.allowsProfile(presence: .summary, connectivity: .offline))
        XCTAssertEqual(OfflineProfileTier.resolve(isSelectedSubject: true, presence: .selectedPack(artifacts: [])), .selectedSynced)
    }

    func testAllTiersAndConnectivity() {
        let link = PlayerStatLink.songs(.overall(.hasFCs, visible: [.lead]))
        for tier in [OfflineProfileTier.selectedSynced, .selectedUnsynced, .leaderboardSummary, .unknown] {
            for connectivity in [SyncConnectivityState.online, .unknown] {
                XCTAssertEqual(ProfileLinkCapabilities.resolve(tier: tier, connectivity: connectivity, globalBoardsLocal: false)(link), .enabled(link))
            }
            let offline = ProfileLinkCapabilities.resolve(tier: tier, connectivity: .offline, globalBoardsLocal: false)(link)
            XCTAssertEqual(offline, tier == .selectedSynced ? .enabled(link) : .gated(link, .scoresOnlineOnly))
        }
        let ranking = PlayerStatLink.bandRankings(.duets, rankBy: .totalscore, page: 8)
        XCTAssertEqual(ProfileLinkCapabilities.resolve(tier: .unknown, connectivity: .offline, globalBoardsLocal: false)(ranking),
                       .gated(ranking, .rankingsNotSynced))
        XCTAssertEqual(ProfileLinkCapabilities.resolve(tier: .unknown, connectivity: .offline, globalBoardsLocal: true)(ranking), .enabled(ranking))
    }
}
