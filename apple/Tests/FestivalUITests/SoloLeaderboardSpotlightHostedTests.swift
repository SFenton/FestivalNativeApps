#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

/// Keyless fixture transport for `SoloLeaderboardScreen` spotlight hosted renders:
/// publication plus a minimal `/api/player/{accountId}` compact profile envelope,
/// matching the same service-safety rules as `HostedRankingsTransport`.
private actor HostedSoloSpotlightTransport: HTTPTransport {
    private let generation = 13

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        if url.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(generation),"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        let prefix = "/api/player/"
        guard url.path.hasPrefix(prefix),
              request.value(forHTTPHeaderField: "X-FST-Publication-Id") == String(generation)
        else {
            throw FestivalAPIError.invalidPlayerProfile
        }
        let accountId = String(url.path.dropFirst(prefix.count))
        guard accountId == "fixture-spotlight-player" else {
            throw FestivalAPIError.invalidPlayerProfile
        }
        return HTTPResult(status: 200, data: Data("""
        {"accountId":"fixture-spotlight-player","displayName":"Spotlight Player",
         "totalScores":1,
         "scores":[{"si":"fixture-pulse","ins":"01","sc":95000,"rk":57,"te":500}]}
        """.utf8), headers: ["X-FST-Publication-Id": String(generation)])
    }
}

/// Decode a minimal charted song without network-dependent artwork.
func spotlightFixtureSong() throws -> Song {
    try JSONDecoder().decode(Song.self, from: Data("""
    {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Fixture Artist",
     "year":2026,"difficulty":{"guitar":3,"bass":3}}
    """.utf8))
}

/// Build a 25-row Lead chart page, optionally including the spotlighted account.
///
/// - Parameter spotlightRank: The rank whose row is `fixture-spotlight-player` (their
///   row is then on this page), or nil to leave them off it.
/// - Returns: A validated, freshly-pinned chart page.
func spotlightFixtureLeaderboard(spotlightRank: Int?) throws -> LeaderboardPayload {
    let rows: [String] = (1...25).map { rank in
        let accountId = rank == spotlightRank
            ? "fixture-spotlight-player" : "fixture-other-\(rank)"
        return #"{"accountId":"\#(accountId)","displayName":"Row \#(rank)","score":\#(99_000 - rank),"rank":\#(rank)}"#
    }
    let data = Data("""
    {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":25,
     "localEntries":500,"totalEntries":500,"entries":[\(rows.joined(separator: ","))]}
    """.utf8)
    let result = try JSONDecoder().decode(LeaderboardResponse.self, from: data)
    try result.validate(songId: "fixture-pulse", instrument: .lead)
    return LeaderboardPayload(
        page: 1, leaderboard: result, publicationId: 13, observedPublicationId: 13, isStale: false
    )
}

@MainActor
func spotlightSelectedSession() async throws -> FestivalSession {
    let transport = HostedSoloSpotlightTransport()
    let origin = try #require(URL(string: "http://127.0.0.1:48123"))
    let client = try FestivalAPI(baseURL: origin, transport: transport)
    let session = FestivalSession(factory: { client })
    let result = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
    {"accountId":"fixture-spotlight-player","displayName":"Spotlight Player"}
    """.utf8))
    try session.selectPlayer(result, from: await session.viewPlayer(result))
    #expect(session.playerLoadState == .available)
    return session
}
#endif
