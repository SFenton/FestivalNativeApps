#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Fixture transport

/// Minimal keyless fixture transport for the Leaderboards feature's hosted renders:
/// publication plus `/api/rankings/*`, matching the service-safety rules enforced by
/// every other fixture transport in this target (no `X-API-Key`, no selected-profile
/// headers, publication-pinned reads).
actor HostedRankingsTransport: HTTPTransport {
    private let generation = 11
    /// When true, every rankings/band-rankings request returns zero entries
    /// (the "no ranked players yet" empty state).
    var empty = false
    /// Single-account spotlight fixture, keyed by `"<instrument>:<accountId>"`.
    /// Absent keys 404 (the honest "not ranked yet" state).
    var spotlightRanks: [String: Int] = [:]
    /// When true, every single-account spotlight request fails.
    var spotlightFails = false
    /// Artificial delay before answering a single-account spotlight request, to
    /// deterministically capture its loading state in a hosted screenshot.
    var spotlightDelayMs: UInt64 = 0
    /// Count of single-account spotlight reads actually sent, to prove the
    /// screen skips the read entirely when the row is already visible.
    private(set) var spotlightCalls = 0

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
        guard request.value(forHTTPHeaderField: "X-FST-Publication-Id")
                == String(generation) else {
            throw FestivalAPIError.invalidPublication
        }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = Dictionary(
            (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { a, _ in a }
        )
        let page = Int(query["page"] ?? "1") ?? 1
        let rankBy = query["rankBy"] ?? "totalscore"
        if url.pathComponents.count == 5, url.pathComponents[1] == "api",
           url.pathComponents[2] == "rankings", url.pathComponents[3] == "bands" {
            let bandType = url.pathComponents[4]
            return HTTPResult(
                status: 200,
                data: try bandRankingsBody(bandType: bandType, rankBy: rankBy, page: page),
                headers: ["X-FST-Publication-Id": String(generation)]
            )
        }
        if url.pathComponents.count == 5, url.pathComponents[1] == "api",
           url.pathComponents[2] == "rankings" {
            let instrument = url.pathComponents[3]
            let accountId = url.pathComponents[4]
            spotlightCalls += 1
            if spotlightDelayMs > 0 {
                try await Task.sleep(nanoseconds: spotlightDelayMs * 1_000_000)
            }
            if spotlightFails {
                throw FestivalAPIError.httpStatus(500)
            }
            guard let rank = spotlightRanks["\(instrument):\(accountId)"] else {
                throw FestivalAPIError.httpStatus(404)
            }
            return HTTPResult(
                status: 200,
                data: try singleAccountRankingBody(
                    instrument: instrument, accountId: accountId, rank: rank
                ),
                headers: ["X-FST-Publication-Id": String(generation)]
            )
        }
        if url.pathComponents.count == 4, url.pathComponents[1] == "api",
           url.pathComponents[2] == "rankings" {
            let instrument = url.pathComponents[3]
            return HTTPResult(
                status: 200,
                data: try rankingsBody(instrument: instrument, rankBy: rankBy, page: page),
                headers: ["X-FST-Publication-Id": String(generation)]
            )
        }
        throw FestivalAPIError.httpStatus(404)
    }

    /// Toggle whether subsequent requests describe an empty board.
    ///
    /// - Parameter value: True to serve zero entries for every instrument/band.
    func setEmpty(_ value: Bool) {
        empty = value
    }

    /// Register a fixture rank for one account's single-account spotlight read.
    ///
    /// - Parameters:
    ///   - instrument: Requested chart.
    ///   - accountId: Requested account.
    ///   - rank: Rank to serve for every metric (kept equal for simplicity).
    func setSpotlightRank(instrument: String, accountId: String, rank: Int) {
        spotlightRanks["\(instrument):\(accountId)"] = rank
    }

    /// Force every subsequent single-account spotlight read to fail.
    ///
    /// - Parameter value: True to throw a 500 for the spotlight endpoint.
    func setSpotlightFails(_ value: Bool) {
        spotlightFails = value
    }

    /// Delay every subsequent single-account spotlight read.
    ///
    /// - Parameter milliseconds: Artificial delay before responding.
    func setSpotlightDelay(_ milliseconds: UInt64) {
        spotlightDelayMs = milliseconds
    }

    private func singleAccountRankingBody(instrument: String, accountId: String, rank: Int) throws -> Data {
        let body: [String: Any] = [
            "accountId": accountId, "displayName": "Spotlight Player",
            "instrument": instrument, "totalRankedAccounts": 500,
            "songsPlayed": 30, "totalChartedSongs": 50, "coverage": 0.6,
            "rawSkillRating": 0.02, "adjustedSkillRating": 0.02, "adjustedSkillRank": rank,
            "weightedRating": 0.03, "weightedRank": rank, "fcRate": 0.5, "fcRateRank": rank,
            "totalScore": 40_000_000, "totalScoreRank": rank,
            "maxScorePercent": 0.9, "maxScorePercentRank": rank, "avgAccuracy": 0.9,
            "fullComboCount": 10, "avgStars": 4.2, "bestRank": rank, "avgRank": Double(rank),
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    private func rankingsBody(instrument: String, rankBy: String, page: Int) throws -> Data {
        let entries: [[String: Any]] = empty ? [] : (1...3).map { rank in
            [
                "accountId": "fixture-rank-\(rank)", "displayName": "Fixture Rank \(rank)",
                "songsPlayed": 40, "totalChartedSongs": 50, "coverage": 0.8,
                "rawSkillRating": 0.02, "adjustedSkillRating": 0.02, "adjustedSkillRank": rank,
                "weightedRating": 0.03, "weightedRank": rank, "fcRate": 0.5, "fcRateRank": rank,
                "totalScore": 90_000_000 - rank * 1000, "totalScoreRank": rank,
                "maxScorePercent": 0.97, "maxScorePercentRank": rank, "avgAccuracy": 0.98,
                "fullComboCount": 20, "avgStars": 4.8, "bestRank": 1, "avgRank": 2.5,
            ]
        }
        let body: [String: Any] = [
            "instrument": instrument, "rankBy": rankBy, "page": page, "pageSize": 10,
            "totalAccounts": entries.count, "entries": entries,
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    private func bandRankingsBody(bandType: String, rankBy: String, page: Int) throws -> Data {
        let entries: [[String: Any]] = empty ? [] : (1...2).map { rank in
            [
                "bandId": "fixture-band-\(rank)", "teamKey": "team-\(rank)",
                "teamMembers": [
                    ["accountId": "fixture-member-\(rank)a", "displayName": "Member \(rank)A"],
                    ["accountId": "fixture-member-\(rank)b", "displayName": "Member \(rank)B"],
                ],
                "songsPlayed": 30, "totalChartedSongs": 50, "coverage": 0.6,
                "rawSkillRating": 0.02, "adjustedSkillRating": 0.02, "adjustedSkillRank": rank,
                "weightedRating": 0.03, "weightedRank": rank, "fcRate": 0.4, "fcRateRank": rank,
                "totalScore": 50_000_000 - rank * 1000, "totalScoreRank": rank,
                "avgAccuracy": 0.95, "fullComboCount": 10, "avgStars": 4.5, "bestRank": 1,
                "avgRank": 3.1,
            ]
        }
        let body: [String: Any] = [
            "bandType": bandType, "rankBy": rankBy, "page": page, "pageSize": 10,
            "totalTeams": entries.count, "entries": entries,
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }
}

/// Build a fixture-backed session (no selected profile needed; rankings are public).
@MainActor
private func hostedRankingsSession(transport: HostedRankingsTransport) -> FestivalSession {
    let client = try! FestivalAPI(baseURL: URL(string: "http://localhost")!, transport: transport)
    return FestivalSession(factory: { client })
}

/// Build a fixture-backed session with a player already selected in memory
/// (`debugSelectedPlayer`), for the selected-player spotlight hosted renders —
/// never touches real `UserDefaults`.
///
/// - Parameters:
///   - transport: Shared rankings fixture transport.
///   - accountId: Selected player's fixture account id.
///   - displayName: Selected player's fixture display name.
/// - Returns: A session that already reports this player selected.
@MainActor
private func hostedRankingsSessionWithSelection(
    transport: HostedRankingsTransport, accountId: String, displayName: String
) throws -> FestivalSession {
    let client = try! FestivalAPI(baseURL: URL(string: "http://localhost")!, transport: transport)
    let result = try JSONDecoder().decode(PlayerSearchResult.self, from: Data("""
    {"accountId":"\(accountId)","displayName":"\(displayName)"}
    """.utf8))
    return FestivalSession(
        factory: { client },
        debugSelectedPlayer: try SelectedPlayerIdentity(searchResult: result)
    )
}

/// Where a full board is hosted for the wide-columns checks.
enum WideBoardPlacement: String, CaseIterable, CustomTestStringConvertible {
    /// A full-width Mac page wider than tall: two columns.
    case wide
    /// A full-width page taller than wide: one column.
    case tall
    /// The same wide page as a split's sub-page beside Leaderboards: one column.
    case splitTrailing

    var testDescription: String { rawValue }

    var size: CGSize {
        self == .tall ? CGSize(width: 760, height: 1000) : CGSize(width: 1100, height: 760)
    }

    var context: SplitPaneContext? {
        self == .splitTrailing ? SplitPaneContext(role: .trailing, besideList: .leaderboards) : nil
    }

    var columns: Int { self == .wide ? 2 : 1 }
}

/// A single-section page hides its Quick Links entry point (`hidden-single-section`).
@MainActor
@Test func quickLinksHiddenWithOnlyOneSection() {
    let controller = QuickLinksController()
    controller.configure(title: "Leaderboards Quick Links", explicit: [
        LeaderboardsScreen.quickLink(for: Instrument.lead),
    ])
    #expect(!controller.isAvailable)
}

/// Leaderboards' full instrument + band section list is available and jumpable
/// (`menu-closed` → `jumped` → `active-section`), mirroring `LeaderboardsScreen`'s
/// own `quickLinkSections` composition.
@MainActor
@Test func quickLinksAvailableAndJumpUpdatesActiveSection() {
    let controller = QuickLinksController()
    let sections = Instrument.allCases.map { LeaderboardsScreen.quickLink(for: $0) }
        + BandType.allCases.map { LeaderboardsScreen.quickLink(for: $0) }
    controller.configure(title: "Leaderboards Quick Links", explicit: sections)
    #expect(controller.isAvailable)
    // With no scroll geometry reported yet, the first section wins by default
    // (`QuickLinks.naturalActive`: "With no section past the line, the first wins").
    #expect(controller.activeSection?.id == sections.first?.id)
    guard let target = sections.last else {
        Issue.record("Leaderboards quick links must be non-empty")
        return
    }
    controller.jump(to: target.id)
    #expect(controller.jumpTarget == target.id)
    #expect(controller.jumpSerial == 1)
    #expect(controller.activeSection?.id == target.id)
    // Jumping to an id the page never declared is a no-op (ignored, not a crash).
    controller.jump(to: "not-a-real-section")
    #expect(controller.jumpSerial == 1)
}

/// A collapsing (zero-height) viewport during teardown must not republish the active
/// section; a real geometry report still recomputes it (Lane W1 rail jitter).
@MainActor
@Test func quickLinksTeardownViewportKeepsActiveSection() {
    let controller = QuickLinksController()
    let sections = Instrument.allCases.prefix(3).map { LeaderboardsScreen.quickLink(for: $0) }
    controller.configure(title: "Leaderboards Quick Links", explicit: Array(sections))
    controller.reportViewport(height: 600)
    for (index, section) in sections.enumerated() {
        let top = Double(index) * 400 - 500
        controller.report(section.id, frame: QuickLinkFrame(minY: top, maxY: top + 400))
    }
    let active = controller.activeID
    #expect(active == sections[1].id)
    controller.reportViewport(height: 0)
    #expect(controller.activeID == active)
    controller.report(sections[1].id, frame: nil)
    #expect(controller.activeID != sections[1].id)
}

/// Discovered sections survive the all-at-once disappearance of a page teardown, so the
/// toolbar menu is not removed mid-pop; a real replacement applies at once and a real
/// emptying applies after `emptyDiscoveryDelay`.
@MainActor
@Test func quickLinksDiscoveryDefersTeardown() async {
    let controller = QuickLinksController()
    controller.configure(title: "Quick Links", explicit: nil)
    let first = [
        QuickLinkSection(id: "a", title: "A", icon: nil), QuickLinkSection(id: "b", title: "B", icon: nil),
    ]
    controller.discover(first)
    #expect(controller.isAvailable)
    controller.discover([])
    #expect(controller.sections == first)
    let second = [first[1], QuickLinkSection(id: "c", title: "C", icon: nil)]
    controller.discover(second)
    #expect(controller.sections.map(\.id) == ["b", "c"])
    // The cancelled empty discovery never fires.
    await controller.settleDeferredDiscovery()
    #expect(controller.sections.map(\.id) == ["b", "c"])
    controller.discover([])
    #expect(controller.sections.map(\.id) == ["b", "c"])
    await controller.settleDeferredDiscovery()
    #expect(controller.sections.isEmpty)
    #expect(!controller.isAvailable)
}
#endif
