#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Fixture transport

/// Keyless fixture transport for two long band boards with no selected player (issue
/// #305): a 60-team Band Rankings board and a 60-band Song Band leaderboard, 25 rows a
/// page so each page scrolls behind its pager. Rejects the privileged key,
/// selected-profile headers, writes and any other route.
actor LongBandBoardsTransport: HTTPTransport {
    private let generation = 23
    static let songId = "fade-song"
    static let total = 60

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
        guard request.value(forHTTPHeaderField: "X-FST-Publication-Id") == String(generation) else {
            throw FestivalAPIError.invalidPublication
        }
        let pinned = ["X-FST-Publication-Id": String(generation)]
        let parts = url.pathComponents
        if url.path == "/api/songs" {
            return HTTPResult(status: 200, data: Data("""
            {"count":1,"currentSeason":40,"songs":[
              {"songId":"\(Self.songId)","title":"Fade Anthem","artist":"The Fixtures",
               "album":null,"year":2024,"durationSeconds":180,"albumArt":null,
               "difficulty":null,"pathArtifactGenerationId":null}
            ]}
            """.utf8), headers: pinned)
        }
        if parts.count == 5, parts[1] == "api", parts[2] == "rankings", parts[3] == "bands" {
            return HTTPResult(status: 200, data: try bandRankingsBody(bandType: parts[4], url: url), headers: pinned)
        }
        if parts.count == 6, parts[1] == "api", parts[2] == "leaderboard", parts[3] == Self.songId, parts[4] == "bands" {
            return HTTPResult(status: 200, data: try songBandBody(bandType: parts[5], url: url), headers: pinned)
        }
        throw FestivalAPIError.httpStatus(404)
    }

    private func query(_ url: URL) -> [String: String] {
        Dictionary(
            (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func bandRankingsBody(bandType: String, url: URL) throws -> Data {
        let query = query(url)
        let page = Int(query["page"] ?? "1") ?? 1
        let pageSize = Int(query["pageSize"] ?? "25") ?? 25
        let first = (page - 1) * pageSize + 1
        let entries: [[String: Any]] = (first..<min(first + pageSize, Self.total + 1)).map { rank in
            [
                "bandId": "fade-band-\(rank)", "teamKey": "fade-team-\(rank)",
                "teamMembers": [
                    ["accountId": "fade-member-\(rank)a", "displayName": "Member \(rank)A"],
                    ["accountId": "fade-member-\(rank)b", "displayName": "Member \(rank)B"],
                ],
                "songsPlayed": 30, "totalChartedSongs": 50, "coverage": 0.6,
                "rawSkillRating": 0.02, "adjustedSkillRating": 0.02, "adjustedSkillRank": rank,
                "weightedRating": 0.03, "weightedRank": rank, "fcRate": 0.4, "fcRateRank": rank,
                "totalScore": 50_000_000 - rank * 1000, "totalScoreRank": rank,
                "avgAccuracy": 0.95, "fullComboCount": 10, "avgStars": 4.5, "bestRank": 1, "avgRank": 3.1,
            ]
        }
        return try JSONSerialization.data(withJSONObject: [
            "bandType": bandType, "rankBy": query["rankBy"] ?? "totalscore", "page": page,
            "pageSize": pageSize, "totalTeams": Self.total, "entries": entries,
        ] as [String: Any])
    }

    private func songBandBody(bandType: String, url: URL) throws -> Data {
        let query = query(url)
        let top = Int(query["top"] ?? "25") ?? 25
        let offset = Int(query["offset"] ?? "0") ?? 0
        let entries: [[String: Any]] = ((offset + 1)..<min(offset + top + 1, Self.total + 1)).map { rank in
            [
                "bandId": "fade-band-\(rank)", "bandType": bandType, "teamKey": "fade-team-\(rank)",
                "comboId": NSNull(),
                "members": [
                    ["accountId": "fade-band-\(rank)-a", "displayName": "Band \(rank) Member A",
                     "instruments": ["Solo_Guitar"], "score": 95_000 - rank * 500, "accuracy": 970_000,
                     "isFullCombo": false, "stars": 5, "difficulty": 4, "season": 10],
                    ["accountId": "fade-band-\(rank)-b", "displayName": "Band \(rank) Member B",
                     "instruments": ["Solo_Bass"], "score": 94_500 - rank * 500, "accuracy": 960_000,
                     "isFullCombo": false, "stars": 5, "difficulty": 4, "season": 10],
                ],
                "score": 95_000 - rank * 500, "rank": rank, "accuracy": 965_000, "isFullCombo": false,
                "stars": 5, "season": 10, "difficulty": 4, "percentile": 0.01 * Double(rank), "endTime": NSNull(),
            ]
        }
        return try JSONSerialization.data(withJSONObject: [
            "songId": Self.songId, "bandType": bandType, "count": entries.count,
            "totalEntries": Self.total, "localEntries": Self.total, "entries": entries,
        ] as [String: Any])
    }
}

/// The shared board fixture rejects privileged credentials and selected-profile activity headers.
@Test func longBandBoardsFixtureRejectsPrivilegedAndSelectedHeaders() async throws {
    let transport = LongBandBoardsTransport()
    let url = try #require(URL(string: "http://127.0.0.1:9/api/publication"))
    for header in ["X-API-Key", "X-FST-Selected-Account"] {
        var request = URLRequest(url: url)
        request.setValue("fixture", forHTTPHeaderField: header)
        do {
            _ = try await transport.send(request)
            Issue.record("fixture accepted \(header)")
        } catch let error as FestivalAPIError {
            #expect(error == .invalidResponse)
        }
    }
    let response = try await transport.send(URLRequest(url: url))
    #expect(response.status == 200)
}

#endif
