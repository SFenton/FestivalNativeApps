#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Fixture session
//
// Reuses the shared real loopback `tools/mock_service.py` process
// (`RivalsMockService`) rather than an in-memory `HTTPTransport` actor: this
// lane extended the fixture server itself with `/api/player/{id}/bands`,
// `/api/rankings/bands/{bandType}/{teamKey}/history`,
// `/api/rankings/bands/{bandType}/{teamKey}/songs`,
// `/api/leaderboard/{songId}/bands/{bandType}` and the `teamKey`-filtered
// `/api/rankings/bands/{bandType}` (`selectedBandEntry`) routes — see
// `tools/mock_service.py`'s `_band_detail`/`_player_band_entry`/
// `_song_band_leaderboard_entry` helpers and `.agents/testing/fixtures.md`.

@MainActor
func bandsFixtureSession(
    selected accountId: String? = nil
) async throws -> (session: FestivalSession, storage: UserDefaults?, suite: String?) {
    let baseURL = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: baseURL, transport: URLSessionHTTPTransport())
    guard let accountId else {
        return (FestivalSession(factory: { client }), nil, nil)
    }
    let suite = "fst.tests.bands.\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suite))
    let identity: [String: String] = ["accountId": accountId, "displayName": "Fixture Player 1"]
    storage.set(try JSONSerialization.data(withJSONObject: identity), forKey: SelectedPlayerIdentity.storageKey)
    let session = FestivalSession(factory: { client }, selectionStorage: storage)
    return (session, storage, suite)
}


// MARK: - BandsScreen (landing)



// MARK: - BandDetailScreen







// MARK: - PlayerBandsScreen



// MARK: - SongBandLeaderboardScreen

@MainActor
private func fixtureSong(_ session: FestivalSession, songId: String) async throws -> Song {
    let payload = try await session.catalog()
    return try #require(payload.catalog.songs.first { $0.songId == songId })
}


private let songBandHeaderID = "fst.song-band-leaderboard.header"


/// The header's board line names the board and adds the entry total only when the
/// service asks for totals, for the solo and band boards alike (issue #317).
@Test func songLeaderboardBoardLineAddsTotalsOnlyWhenAsked() {
    #expect(SongLeaderboardBoardLine.text(name: "Duos", totalEntries: 1234, showsTotals: true)
        == "Duos · \(1234.formatted()) entries")
    #expect(SongLeaderboardBoardLine.text(name: "Quads", totalEntries: 1234, showsTotals: false) == "Quads")
    #expect(SongLeaderboardBoardLine.text(name: "Lead", totalEntries: 7, showsTotals: nil) == "Lead")
    // A band size just picked, before its first response: the name alone.
    #expect(SongLeaderboardBoardLine.text(name: "Trios", totalEntries: nil, showsTotals: nil) == "Trios")
    #expect(SongLeaderboardBoardLine.text(name: "Trios", totalEntries: nil, showsTotals: true) == "Trios")
}

private let songBandFooterID = "fst.song-band-leaderboard.spotlight-footer"










// MARK: - Song Detail band previews

@MainActor
private func songBandPreviewsFixture() throws -> SongBandLeaderboardsResponse {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appendingPathComponent(
        "contracts/fixtures/song-band-leaderboards-demo.json"
    ))
    return try JSONDecoder().decode(SongBandLeaderboardsResponse.self, from: data)
}





@MainActor
@Test func songBandPreviewSpokenLabelReadsRankMembersScoreAndAccuracy() throws {
    let duos = try songBandPreviewsFixture().preview(for: .duets)
    let top = try #require(duos.entries.first)
    #expect(SongBandPreviewText.spokenLabel(top, selected: false)
        == "Rank 1, Fixture Rank One + Unknown User, score 999,999, 5 stars, full combo, accuracy 99%")
    let footer = try #require(duos.footerEntry)
    #expect(SongBandPreviewText.spokenLabel(footer, selected: true).hasPrefix("Your band, Rank 14, "))
}

@MainActor
@Test func songBandPreviewsLoaderReadsTheMockAllRoute() async throws {
    let (session, storage, suite) = try await bandsFixtureSession(selected: "fixture-player-1")
    defer { if let suite { storage?.removePersistentDomain(forName: suite) } }
    let state = await SongBandPreviewLoader.load(
        session: session, songId: "fixture-pulse", accountId: "fixture-player-1"
    )
    guard case let .loaded(response)? = state else {
        Issue.record("Expected loaded band previews, got \(String(describing: state))")
        return
    }
    #expect(response.preview(for: .duets).entries.count == 2)
    #expect(response.preview(for: .duets).footerEntry?.rank == 29)
    #expect(response.preview(for: .trios).entries.isEmpty)
}
// MARK: - Profile bands preview (issue #312)

@MainActor
@Test func playerBandsPreviewReadsSixPerGroupWithTotals() async throws {
    let (session, _, _) = try await bandsFixtureSession()
    let preview = try await session.playerBandsPreview(accountId: "fixture-player-1")
    #expect(preview.groups.map(\.group) == [.duos, .trios, .quads])
    #expect(preview.groups.map(\.entries.count) == [6, 6, 4])
    #expect(preview.groups.map(\.totalCount) == [18, 8, 4])
    #expect(preview.groups.map(\.hasMore) == [true, true, false])
    #expect(preview.groups[0].entries.allSatisfy { $0.bandType == "Band_Duets" })

    let empty = try await session.playerBandsPreview(accountId: "fixture-player-2")
    #expect(empty.groups.allSatisfy { $0.entries.isEmpty && !$0.hasMore })
}




// MARK: - Song Detail band preview columns (#366)




@Test func playerBandsRouteDefaultsToAllAndCarriesGroup() {
    #expect(AppRoute.playerBands(accountId: "a", displayName: nil)
        == .playerBands(accountId: "a", displayName: nil, group: .all))
    #expect(AppRoute.playerBands(accountId: "a", displayName: nil, group: .duos)
        != .playerBands(accountId: "a", displayName: nil))
}

#endif
