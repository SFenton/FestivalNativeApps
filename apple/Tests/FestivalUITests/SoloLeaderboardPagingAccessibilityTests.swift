#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

/// Keyless 500-entry board, with page requests held or failed independently.
actor SoloPagingTransport: HTTPTransport {
    static let generation = 13
    static let boardPath = "/api/leaderboard/fixture-pulse/Solo_Guitar"
    private var held: Set<Int> = []
    private var failing: Set<Int> = []
    private(set) var requested: [Int] = []

    func hold(_ page: Int) { held.insert(page) }
    func release(_ page: Int) { held.remove(page) }
    func fail(_ page: Int) { failing.insert(page) }
    func recover(_ page: Int) { failing.remove(page) }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        if url.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(Self.generation),"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let top = query.first { $0.name == "top" }?.value.flatMap(Int.init)
        let offset = query.first { $0.name == "offset" }?.value.flatMap(Int.init) ?? 0
        guard url.path == Self.boardPath,
              request.value(forHTTPHeaderField: "X-FST-Publication-Id") == String(Self.generation),
              let top, top == 25, offset >= 0, offset % top == 0 else {
            throw FestivalAPIError.invalidResource
        }
        let page = offset / top + 1
        requested.append(page)
        while held.contains(page) { try await Task.sleep(for: .milliseconds(20)) }
        let pinned = ["X-FST-Publication-Id": String(Self.generation)]
        if failing.contains(page) {
            return HTTPResult(status: 500, data: Data(#"{"status":"fixture_page_failed"}"#.utf8), headers: pinned)
        }
        let rows = (offset + 1...offset + top).map { rank in
            #"{"accountId":"fixture-other-\#(rank)","displayName":"Row \#(rank)","score":\#(99_000 - rank),"rank":\#(rank)}"#
        }
        return HTTPResult(status: 200, data: Data("""
        {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":\(top),
         "localEntries":500,"totalEntries":500,"entries":[\(rows.joined(separator: ","))]}
        """.utf8), headers: pinned)
    }
}

@MainActor
@Suite(.serialized)
struct SoloLeaderboardPagingAccessibilityTests {
    private func board(_ transport: SoloPagingTransport) throws -> AKSongLeaderboardViewController {
        let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:48123")), transport: transport)
        let session = FestivalSession(factory: { client })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .songs)
        return AKSongLeaderboardViewController(context: context, song: try spotlightFixtureSong(), instrument: .lead, page: 1, focus: false)
    }

    @Test func nativeSoloPagingKeepsTheHeaderPagerAndRankOrder() async throws {
        let transport = SoloPagingTransport()
        let page = try board(transport)
        let window = akJourneyWindow(page, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        try await akJourneyAwait { page.table.rows.count == 25 }
        #expect(page.table.rows.first?.rank == 1)
        #expect(page.table.rows.last?.rank == 25)
        #expect(page.table.rows.map(\.id) == (1...25).map { "fixture-other-\($0)" })
        let nodes = akJourneyAX(page.view)
        #expect(nodes.contains { $0.id == "fst.song-leaderboard.header" && $0.role == "AXHeading" && $0.name == "Fixture Pulse" })
        #expect(nodes.contains { $0.id == "fst.song-leaderboard.header" && $0.value == "Fixture Artist · Lead" })
        #expect(nodes.contains { $0.id == "fst.song-leaderboard.page-next" && $0.enabled })
        #expect(nodes.contains { $0.id == "fst.song-leaderboard.page-previous" && !$0.enabled })
        await transport.hold(2)
        let next = try #require(qzNativeControl("fst.song-leaderboard.page-next", in: page.view) as? NSButton)
        next.performClick(nil)
        var budget = NativeHostedPollBudget(.seconds(5))
        while await !transport.requested.contains(2), !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(20))
        }
        #expect(await transport.requested.contains(2))
        #expect(!page.pager.isHidden)
        #expect(qzNativeControl("fst.song-leaderboard.header", in: page.view) != nil)
        await transport.release(2)
        try await akJourneyAwait { page.table.rows.first?.rank == 26 }
        let label = try #require(qzNativeControl("fst.song-leaderboard.page-info", in: page.view) as? NSTextField)
        #expect(label.stringValue == "2 / 20" && label.accessibilityValue() == "2 of 20")
        #expect(!label.isHiddenOrHasHiddenAncestor && !label.visibleRect.isEmpty)
        #expect(page.table.rows.last?.rank == 50)
        #expect(page.table.rows.map(\.rank) == (26...50).map(Optional.some))
        #expect(qzNativeControl("fst.song-leaderboard.header", in: page.view) != nil)
    }

    @Test func nativeSoloPagingFailureOffersAnExplicitRetry() async throws {
        let transport = SoloPagingTransport()
        await transport.fail(1)
        let page = try board(transport)
        let window = akJourneyWindow(page, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        try await akJourneyAwait { qzNativeControl("fst.song-leaderboard.error", in: page.view) != nil }
        let error = try #require(qzNativeControl("fst.song-leaderboard.error", in: page.view))
        let retry = try #require(error.subviews.first?.subviews.compactMap { $0 as? NSButton }.first)
        #expect(retry.title == "Retry" && !retry.isHidden)
        #expect(page.table.rows.isEmpty)
        #expect(page.pager.isHidden && page.pager.onChange == nil)
        #expect(qzNativeControl("fst.song-leaderboard.header", in: page.view) != nil)
        await transport.recover(1)
        retry.performClick(nil)
        try await akJourneyAwait { page.table.rows.count == 25 }
        #expect(qzNativeControl("fst.song-leaderboard.error", in: page.view) == nil)
    }
}
#endif
