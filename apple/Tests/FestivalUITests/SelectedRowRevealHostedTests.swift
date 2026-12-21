#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

/// Keyless fixture transport for a 60-account Lead Full Rankings board (25 a page) with
/// the selected player at rank 45, on page 2, plus their single-account spotlight read.
/// Rejects the privileged key, selected-profile headers, writes and any other route.
actor LongRankingsTransport: HTTPTransport {
    private let generation = 31
    static let selectedAccount = "fixture-reveal-player"
    static let selectedRank = 45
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
        guard parts.count >= 4, parts[1] == "api", parts[2] == "rankings", parts[3] != "bands" else {
            throw FestivalAPIError.httpStatus(404)
        }
        let instrument = parts[3]
        if parts.count == 5 {
            guard parts[4] == Self.selectedAccount else { throw FestivalAPIError.httpStatus(404) }
            var body = Self.entry(rank: Self.selectedRank)
            body["instrument"] = instrument
            body["totalRankedAccounts"] = Self.total
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: pinned)
        }
        let query = Dictionary(
            (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
        let page = Int(query["page"] ?? "1") ?? 1
        let pageSize = Int(query["pageSize"] ?? "25") ?? 25
        let first = (page - 1) * pageSize + 1
        let entries = (first..<min(first + pageSize, Self.total + 1)).map(Self.entry(rank:))
        return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: [
            "instrument": instrument, "rankBy": query["rankBy"] ?? "totalscore", "page": page,
            "pageSize": pageSize, "totalAccounts": Self.total, "entries": entries,
        ] as [String: Any]), headers: pinned)
    }

    /// The selected player's row, as Compete shows it under a preview.
    static func selectedEntry() throws -> AccountRankingEntry {
        try JSONDecoder().decode(
            AccountRankingEntry.self, from: JSONSerialization.data(withJSONObject: entry(rank: selectedRank))
        )
    }

    /// One account row: the selected player at their rank, a fixture account elsewhere.
    private static func entry(rank: Int) -> [String: Any] {
        let selected = rank == selectedRank
        return [
            "accountId": selected ? selectedAccount : "fixture-ranked-\(rank)",
            "displayName": selected ? "Reveal Player" : "Ranked \(rank)",
            "songsPlayed": 40, "totalChartedSongs": 50, "coverage": 0.8,
            "rawSkillRating": 0.02, "adjustedSkillRating": 0.02, "adjustedSkillRank": rank,
            "weightedRating": 0.03, "weightedRank": rank, "fcRate": 0.5, "fcRateRank": rank,
            "totalScore": 90_000_000 - rank * 1000, "totalScoreRank": rank,
            "maxScorePercent": 0.97, "maxScorePercentRank": rank, "avgAccuracy": 0.98,
            "fullComboCount": 20, "avgStars": 4.8, "bestRank": 1, "avgRank": 2.5,
        ]
    }
}
#endif
