#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Controlled song boards

/// The solo board has 500 ranks and an optional selected profile; band reads use the loopback fixture.
private actor AKSongBoardsTransport: HTTPTransport {
    private let solo: Bool
    private let rank: Int?
    private let fullPaging: Bool
    private let upstream = URLSessionHTTPTransport()
    private var held: [Int: [CheckedContinuation<Void, Never>]] = [:]
    private var failing = Set<Int>()
    private(set) var requested: [Int] = []

    init(solo: Bool, rank: Int? = nil, fullPaging: Bool = false) {
        self.solo = solo; self.rank = rank; self.fullPaging = fullPaging
    }

    func hold(_ page: Int) { if held[page] == nil { held[page] = [] } }
    func release(_ page: Int) {
        for continuation in held.removeValue(forKey: page) ?? [] { continuation.resume() }
    }
    func fail(_ page: Int) { failing.insert(page) }
    func recover(_ page: Int) { failing.remove(page) }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true
        else { throw FestivalAPIError.forbiddenRequestHeader }
        guard solo else {
            if fullPaging, url.path == "/api/rankings/Solo_Guitar" {
                let result = try await upstream.send(request)
                guard result.status == 200, var body = try JSONSerialization.jsonObject(with: result.data) as? [String: Any] else { return result }
                body["totalAccounts"] = 51
                let publication = result.header("X-FST-Publication-Id")
                return HTTPResult(status: result.status, data: try JSONSerialization.data(withJSONObject: body),
                                  headers: publication.map { ["X-FST-Publication-Id": $0] } ?? [:])
            }
            if url.path == "/api/leaderboard/fixture-pulse/bands/Band_Duets" {
                let page = (Int(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first {
                    $0.name == "offset"
                }?.value ?? "0") ?? 0) / 25 + 1
                requested.append(page)
                if held[page] != nil { await withCheckedContinuation { held[page, default: []].append($0) } }
                if failing.contains(page) { return HTTPResult(status: 503, data: Data()) }
            }
            return try await upstream.send(request)
        }
        let pinned = ["X-FST-Publication-Id": "13"]
        if url.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":13,"publishedScrapeId":42,"readyForPinning":true,
             "pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        if url.path == "/api/player/fixture-spotlight-player" {
            guard request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "13" else { throw FestivalAPIError.invalidPublication }
            let scores = rank.map { #"{"si":"fixture-pulse","ins":"01","sc":95000,"rk":\#($0),"te":500}"# } ?? ""
            return HTTPResult(status: 200, data: Data("""
            {"accountId":"fixture-spotlight-player","displayName":"Spotlight Player","totalScores":\(rank == nil ? 0 : 1),
             "scores":[\(scores)]}
            """.utf8), headers: pinned)
        }
        guard url.path == "/api/leaderboard/fixture-pulse/Solo_Guitar",
              request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "13" else { throw FestivalAPIError.invalidResource }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let top = query.first { $0.name == "top" }?.value.flatMap(Int.init) ?? 25
        let offset = query.first { $0.name == "offset" }?.value.flatMap(Int.init) ?? 0
        guard top == 25, (0..<500).contains(offset), offset % top == 0 else { throw FestivalAPIError.invalidResource }
        let page = offset / top + 1
        requested.append(page)
        if held[page] != nil { await withCheckedContinuation { held[page, default: []].append($0) } }
        if failing.contains(page) { return HTTPResult(status: 503, data: Data(), headers: pinned) }
        let rows = (offset + 1...offset + top).map { position in
            let account = position == rank ? "fixture-spotlight-player" : "fixture-other-\(position)"
            return #"{"accountId":"\#(account)","displayName":"Row \#(position)","score":\#(99_000 - position),"rank":\#(position)}"#
        }
        return HTTPResult(status: 200, data: Data("""
        {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":25,"localEntries":500,"totalEntries":500,
         "entries":[\(rows.joined(separator: ","))]}
        """.utf8), headers: pinned)
    }
}

@MainActor
private func akSongBoardsSession(_ transport: AKSongBoardsTransport, selected: Bool = false,
                                 account: String = "fixture-spotlight-player") async throws -> FestivalSession {
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: transport)
    let storage = try #require(UserDefaults(suiteName: "fst.tests.ak-song-boards.\(UUID().uuidString)"))
    let identity = selected ? try SelectedPlayerIdentity(searchResult: PlayerSearchResult(
        accountId: account, displayName: account == "fixture-spotlight-player" ? "Spotlight Player" : "Fixture Player 1"
    )) : nil
    let session = FestivalSession(factory: { client }, selectionStorage: storage, debugSelectedPlayer: identity)
    if selected { await session.refreshSelectedPlayer() }
    return session
}

@MainActor
private func akSongBoardsNodes(_ view: NSView) -> [AKJourneyAXNode] {
    view.layoutSubtreeIfNeeded()
    return akJourneyAX(view)
}

@MainActor
private func akSongBoardsIndex(_ nodes: [AKJourneyAXNode], _ id: String) throws -> Int {
    try #require(nodes.firstIndex { $0.id == id }, "\(id): \(nodes.map(\.id))")
}

@MainActor
private func akSongBoardsFooter(_ board: AKRankingsPage, _ prefix: String) -> NSButton? {
    qzNativeControl("\(prefix).spotlight-footer", in: board.view) as? NSButton
}

@MainActor
private func akSongBoardsPager(_ board: AKRankingsPage, _ prefix: String, _ action: String) throws -> NSButton {
    try #require(qzNativeControl("\(prefix).page-\(action)", in: board.view) as? NSButton)
}

@MainActor
private func akSongBoardsBoard(_ session: FestivalSession, _ navigator: AKStateNavigator? = nil,
                               textScale: CGFloat = 1) throws -> AKSongLeaderboardViewController {
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator)
    navigator?.context = context
    return AKSongLeaderboardViewController(context: context, song: try spotlightFixtureSong(), instrument: .lead,
                                           page: 1, focus: false, textScale: textScale)
}

@MainActor
private func akSongBoardsRequested(_ transport: AKSongBoardsTransport, page: Int, count: Int = 1) async throws {
    var budget = NativeHostedPollBudget(.seconds(12))
    while await transport.requested.filter({ $0 == page }).count < count, !budget.isExhausted {
        try await budget.sleep(for: .milliseconds(20))
    }
    #expect(await transport.requested.filter { $0 == page }.count >= count)
}

@MainActor
private func akSongBoardsSpinner(_ root: NSView) -> NSProgressIndicator? {
    if let indicator = root as? NSProgressIndicator { return indicator }
    return root.subviews.lazy.compactMap(akSongBoardsSpinner).first
}

@MainActor
private func akSongBoardsCaption(_ board: AKRankingsPage, _ expected: String) throws {
    let nodes = akSongBoardsNodes(board.view).filter { $0.role == "AXHeading" && $0.id.hasSuffix(".header") }
    let node = try #require(nodes.first)
    let header = try #require(qzNativeControl(node.id, in: board.view) as? AKSongBoardHeader)
    let visible = "\(header.artist.stringValue) · \(header.boardLine.stringValue)"
    #expect(visible == expected || (expected == "Fixture Artist · Lead" && visible == "\(expected) · 500 entries"))
    #expect(!header.artist.isHiddenOrHasHiddenAncestor && !header.boardLine.isHiddenOrHasHiddenAncestor)
    #expect(nodes.count == 1 && node.value == visible)
}

// MARK: - Native song board equivalence

@MainActor
@Suite(.serialized)
struct AKSongBoardsEquivalenceTests {
    @Test func soloEndScrollKeepsTheLastRowAndAnonymousPagerReachable() async throws {
        let transport = AKSongBoardsTransport(solo: true)
        let session = try await akSongBoardsSession(transport)
        let board = try akSongBoardsBoard(session)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 650))
        defer { window.close() }
        try await akJourneyAwait {
            board.view.layoutSubtreeIfNeeded()
            return board.table.rows.count == 25 && !board.pager.isHidden && akBoardRowReady(board.table, 0)
        }
        board.table.selectedIndex = 24
        board.table.scrollSelectionToVisible()
        try await akJourneyAwait { akBoardRowReady(board.table, 24) }
        let last = try #require(board.table.view(atColumn: 0, row: 24, makeIfNecessary: true))
        let pager = try akSongBoardsPager(board, "fst.song-leaderboard", "first")
        let lastFrame = last.convert(last.bounds, to: board.view)
        let chrome = pager.convert(pager.bounds, to: board.view)
        #expect(abs(lastFrame.minY - chrome.maxY - 8) <= 1.5, "row \(lastFrame), chrome \(chrome)")
        #expect(board.scroll.contentView.layer?.mask == nil)
        #expect(lastFrame.height >= 48 && last.accessibilityRole() == .button)
        #expect(last.accessibilityLabel()?.contains("Row 25") == true)
        #expect(akSongBoardsFooter(board, "fst.song-leaderboard") == nil)
        let nodes = akSongBoardsNodes(board.view)
        let lastIndex = try akSongBoardsIndex(nodes, "fst.song-leaderboard.row.fixture-other-25")
        #expect(try akSongBoardsIndex(nodes, "fst.song-leaderboard.page-first") > lastIndex)
        let image = try akJourneyBitmap(window, name: "song-boards-solo-end")
        #expect(nativeHostedContent(image).inkFraction > 0)
    }

    @Test(arguments: [3, 57])
    func soloSelectedFooterKeepsTheEndGapAndLastRowReadable(rank: Int) async throws {
        let transport = AKSongBoardsTransport(solo: true, rank: rank)
        let session = try await akSongBoardsSession(transport, selected: true)
        let board = try akSongBoardsBoard(session)
        let size = CGSize(width: 402, height: 700)
        let window = akJourneyWindow(board, size: size)
        defer { window.close() }
        try await akJourneyAwait {
            board.table.rows.count == 25 && akBoardRowReady(board.table, 0)
                && akSongBoardsFooter(board, "fst.song-leaderboard") != nil
        }
        let footer = try #require(akSongBoardsFooter(board, "fst.song-leaderboard"))
        let pager = try akSongBoardsPager(board, "fst.song-leaderboard", "first")
        for surface in AKRankingsEquivalenceSurface.allCases {
            board.scroll.surfaceSettings = { surface.settings }
            board.table.surfaceSettings = { surface.settings }
            board.footerSurfaceSettings = { surface.settings }
            board.table.selectedIndex = 24
            board.table.scrollSelectionToVisible()
            let end = max(0, (board.scroll.documentView?.frame.height ?? 0) - board.scroll.contentView.bounds.height)
            board.scroll.contentView.scroll(to: NSPoint(x: 0, y: end))
            board.scroll.reflectScrolledClipView(board.scroll.contentView)
            board.view.layoutSubtreeIfNeeded()
            try await akJourneyAwait { akBoardRowReady(board.table, 23) && akBoardRowReady(board.table, 24) }
            #expect(board.scroll.contentView.layer?.mask == nil)
            let last = try #require(board.table.view(atColumn: 0, row: 24, makeIfNecessary: true))
            let previous = try #require(board.table.view(atColumn: 0, row: 23, makeIfNecessary: true))
            let lastFrame = try #require(nativeHostedAccessibilityFrame(of: last, in: board.view))
            let previousFrame = try #require(nativeHostedAccessibilityFrame(of: previous, in: board.view))
            let footerFrame = try #require(nativeHostedAccessibilityFrame(of: footer, in: board.view))
            let pagerFrame = try #require(nativeHostedAccessibilityFrame(of: pager, in: board.view))
            let chrome = akRankingsEquivalenceFrame(board.scroll, in: board.view).maxY
            let aligned = footer.convert(footer.alignmentRect(forFrame: footer.bounds), to: board.view)
            let footerTop = board.view.bounds.height - aligned.maxY
            #expect(lastFrame.maxY <= chrome + 0.5 && abs(footerTop - lastFrame.maxY - board.stack.edgeInsets.bottom) <= 0.5,
                    "last \(lastFrame), chrome \(chrome), footer \(footerFrame), pager \(pagerFrame)")
            #expect(abs(pagerFrame.minY - footerFrame.maxY - 6) <= 1.5)
            #expect(footerTop >= chrome - 0.5 && footerFrame.height >= 48 && footerFrame.minY > lastFrame.maxY)
            #expect(last.accessibilityRole() == .button && last.isAccessibilityEnabled() && last.accessibilityLabel()?.contains("Row 25") == true)
            #expect(footer.accessibilityRole() == .button && footer.accessibilityLabel() == (rank == 3
                ? "Your rank, 3rd. Open your statistics." : "Your rank, 57th. Jump to your position."))
            let image = try akJourneyBitmap(window, name: "song-boards-solo-selected-\(rank)-\(surface.rawValue)")
            let lastBright = nativeHostedBrightSamples(in: lastFrame, of: image, hostSize: size, threshold: 100)
            let previousBright = nativeHostedBrightSamples(in: previousFrame, of: image, hostSize: size, threshold: 100)
            #expect(previousBright > 0 && Double(lastBright) >= Double(previousBright) * 0.85)
            let nodes = akJourneyAX(board.view, includeSubviews: false)
            let lastIndex = try akSongBoardsIndex(nodes, "fst.song-leaderboard.row.fixture-other-25")
            let footerIndex = try akSongBoardsIndex(nodes, "fst.song-leaderboard.spotlight-footer")
            let pagerIndex = try akSongBoardsIndex(nodes, "fst.song-leaderboard.page-first")
            #expect(lastIndex < footerIndex && footerIndex < pagerIndex)
            let gap = CGRect(x: 0, y: lastFrame.maxY + 1, width: size.width,
                             height: max(0, footerFrame.minY - lastFrame.maxY - 2))
            #expect(gap.height > 0)
            let strays = nodes.filter { node in
                let frame = akRankingsEquivalenceAXFrame(node, in: board.view)
                return node.isElement && gap.contains(CGPoint(x: frame.midX, y: frame.midY))
            }
            #expect(strays.isEmpty, "\(surface) end gap: \(strays.map(\.id))")
        }
    }

    @Test func soloHeaderRetainsItsNativeHeadingAndContrast() throws {
        let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:48123")), transport: AKSongBoardsTransport(solo: true))
        let board = try akSongBoardsBoard(FestivalSession(factory: { client }))
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        for appearance in [NSAppearance.Name.darkAqua, .accessibilityHighContrastDarkAqua] {
            window.appearance = NSAppearance(named: appearance)
            let nodes = akSongBoardsNodes(board.view)
            let heading = nodes.filter { $0.id == "fst.song-leaderboard.header" }
            #expect(heading.count == 1 && heading.first?.role == "AXHeading")
            #expect(heading.first?.name == "Fixture Pulse")
            try akSongBoardsCaption(board, "Fixture Artist · Lead")
            #expect(!nodes.contains { $0.role == "AXImage" })
            let field = try #require(qzNativeControl("fst.song-leaderboard.header", in: board.view) as? AKSongBoardHeader)
            #expect(!field.isHidden && field.frame.height > 0)
            let image = try akJourneyBitmap(window, name: "song-boards-solo-heading-\(appearance.rawValue)")
            #expect(nativeHostedContent(image).inkFraction > 0)
        }
    }

    @Test func soloPagingRetainsNativeControlsAndReplacesStaleRows() async throws {
        let transport = AKSongBoardsTransport(solo: true)
        let session = try await akSongBoardsSession(transport)
        let board = try akSongBoardsBoard(session)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        try await akJourneyAwait { board.table.rows.count == 25 && akBoardRowReady(board.table, 0) }
        await transport.hold(2)
        try akJourneyPress(akSongBoardsPager(board, "fst.song-leaderboard", "next"))
        try await akSongBoardsRequested(transport, page: 2)
        #expect(board.table.rows.isEmpty)
        #expect(qzNativeControl("fst.song-leaderboard.loading", in: board.view) != nil)
        var nodes = akSongBoardsNodes(board.view)
        let heading = try akSongBoardsIndex(nodes, "fst.song-leaderboard.header")
        let loading = try akSongBoardsIndex(nodes, "fst.song-leaderboard.loading")
        let pager = try akSongBoardsIndex(nodes, "fst.song-leaderboard.page-info")
        #expect(heading < loading && loading < pager)
        #expect(nodes[pager].value == "2 of 20")
        await transport.release(2)
        try await akJourneyAwait { board.table.rows.first?.rank == 26 }
        #expect(board.table.rows.map(\.rank) == (26...50).map(Optional.some))
        await transport.hold(1)
        try akJourneyPress(akSongBoardsPager(board, "fst.song-leaderboard", "previous"))
        try await akSongBoardsRequested(transport, page: 1, count: 2)
        #expect(board.table.rows.isEmpty)
        await transport.release(1)
        try await akJourneyAwait { board.table.rows.first?.rank == 1 }
        try await akJourneyAwait { board.table.view(atColumn: 0, row: 0, makeIfNecessary: true)?.accessibilityIdentifier()
            == "fst.song-leaderboard.row.fixture-other-1" }
        nodes = akSongBoardsNodes(board.view)
        #expect(try akSongBoardsIndex(nodes, "fst.song-leaderboard.header") < akSongBoardsIndex(nodes, "fst.song-leaderboard.row.fixture-other-1"))
        board.table.scrollRowToVisible(24)
        try await akJourneyAwait {
            board.table.view(atColumn: 0, row: 24, makeIfNecessary: true)?.accessibilityIdentifier()
                == "fst.song-leaderboard.row.fixture-other-25"
                && akSongBoardsNodes(board.view).contains { $0.id == "fst.song-leaderboard.row.fixture-other-25" }
        }
        nodes = akSongBoardsNodes(board.view)
        #expect(try akSongBoardsIndex(nodes, "fst.song-leaderboard.row.fixture-other-25") < akSongBoardsIndex(nodes, "fst.song-leaderboard.page-info"))
    }

    @Test func soloLaterPageFailureReadsErrorThenRetryAndRetriesTheSamePage() async throws {
        let transport = AKSongBoardsTransport(solo: true)
        let session = try await akSongBoardsSession(transport)
        let board = try akSongBoardsBoard(session)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        try await akJourneyAwait { board.table.rows.count == 25 }
        await transport.fail(2)
        try akJourneyPress(akSongBoardsPager(board, "fst.song-leaderboard", "next"))
        try await akJourneyAwait { qzNativeControl("fst.song-leaderboard.error", in: board.view) != nil }
        #expect(board.table.rows.isEmpty)
        let nodes = akSongBoardsNodes(board.view)
        let heading = try akSongBoardsIndex(nodes, "fst.song-leaderboard.header")
        let error = try akSongBoardsIndex(nodes, "fst.song-leaderboard.error")
        let retry = try akSongBoardsIndex(nodes, "fst.status.retry")
        #expect(heading < error)
        #expect(nodes[retry].role == "AXButton" && nodes[retry].name == "Retry")
        let state = try #require(qzNativeControl("fst.song-leaderboard.error", in: board.view))
        let title = try #require(qzNativeControl("fst.status.title", in: state))
        let retryControl = try #require(qzNativeControl("fst.status.retry", in: state))
        #expect(akJourneyAX(state).contains { $0.id == "fst.status.title" && $0.role == "AXHeading" })
        #expect(title.convert(title.bounds, to: state).maxY > retryControl.convert(retryControl.bounds, to: state).maxY)
        #expect(retryControl.bounds.height >= 44)
        let pageInfo = try akSongBoardsIndex(nodes, "fst.song-leaderboard.page-info")
        #expect(!board.pager.isHidden && retry < pageInfo && nodes[pageInfo].value == "2 of 20")
        #expect(try akSongBoardsPager(board, "fst.song-leaderboard", "previous").isEnabled)
        #expect(try akSongBoardsPager(board, "fst.song-leaderboard", "next").isEnabled)
        await transport.recover(2)
        await transport.hold(2)
        let button = try #require(qzNativeControl("fst.status.retry", in: board.view) as? NSButton)
        try akJourneyPress(button)
        try await akSongBoardsRequested(transport, page: 2, count: 2)
        #expect(qzNativeControl("fst.song-leaderboard.loading", in: board.view) != nil)
        #expect(!board.pager.isHidden && akSongBoardsNodes(board.view).contains {
            $0.id == "fst.song-leaderboard.page-info" && $0.value == "2 of 20"
        })
        #expect(board.table.rows.isEmpty)
        await transport.release(2)
        try await akJourneyAwait { board.table.rows.first?.rank == 26 }
        #expect(akSongBoardsNodes(board.view).contains { $0.id == "fst.song-leaderboard.page-info" && $0.value == "2 of 20" })
        #expect(qzNativeControl("fst.song-leaderboard.error", in: board.view) == nil)
    }

    @Test(arguments: [nil, 3, 57] as [Int?])
    func soloSpotlightUsesTheRealBoardAndJumpsOnlyWhenOffPage(rank: Int?) async throws {
        let transport = AKSongBoardsTransport(solo: true, rank: rank)
        let session = try await akSongBoardsSession(transport, selected: rank != nil)
        let board = try akSongBoardsBoard(session)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        try await akJourneyAwait { board.table.rows.count == 25 }
        let footer = akSongBoardsFooter(board, "fst.song-leaderboard")
        if let rank {
            let button = try #require(footer)
            #expect(button.accessibilityLabel()?.contains("Your rank, \(rank == 3 ? "3rd" : "57th")") == true)
            #expect(button.accessibilityLabel()?.contains("Jump") == (rank == 57))
            #expect(board.table.rows.contains { $0.selected } == (rank == 3))
            if rank == 3 { #expect(!akSongBoardsNodes(board.view).contains { $0.name.contains("Jump") }) }
            if rank == 57 {
                try akJourneyPress(button)
                try await akJourneyAwait { board.table.rows.first?.rank == 51 }
                #expect(board.table.rows.contains { $0.id == "fixture-spotlight-player" && $0.rank == 57 && $0.selected })
                #expect(akSongBoardsFooter(board, "fst.song-leaderboard")?.accessibilityLabel()?.contains("Open") == true)
            }
        } else {
            #expect(footer == nil && !board.table.rows.contains { $0.selected })
            #expect(!akSongBoardsNodes(board.view).contains { $0.name.hasPrefix("Your rank") || $0.name.contains("Jump") })
        }
    }

    @Test func oversizedSoloBandAndFullFootersFollowTheRowsAboveTheNativePager() async throws {
        let soloTransport = AKSongBoardsTransport(solo: true, rank: 3)
        let soloSession = try await akSongBoardsSession(soloTransport, selected: true)
        let transport = AKSongBoardsTransport(solo: false, fullPaging: true)
        let session = try await akSongBoardsSession(transport, selected: true, account: "fixture-player-1")
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator)
        navigator.context = context
        let solo = try akSongBoardsBoard(soloSession, textScale: 2)
        let band = AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue,
                                                       page: 1, focus: nil, textScale: 2)
        let full = AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore",
                                                page: 1, focus: false, textScale: 2)
        let boards: [(AKRankingsPage, String)] = [(solo, "fst.song-leaderboard"), (band, "fst.song-band-leaderboard"),
                                                   (full, "fst.full-rankings")]
        for (board, prefix) in boards {
            let window = akJourneyWindow(board, size: CGSize(width: 340, height: 210))
            defer { window.close() }
            try await akJourneyAwait {
                !board.table.rows.isEmpty && akBoardRowReady(board.table, 0)
                    && akSongBoardsFooter(board, prefix) != nil && !board.pager.isHidden
            }
            let button = try #require(akSongBoardsFooter(board, prefix))
            let height = button.fittingSize.height
            #expect(!SelectedRowPinning.pins(isAccessibilitySize: true, rowHeight: height, boardHeight: board.view.bounds.height),
                    "\(prefix): footer \(height), board \(board.view.bounds.height)")
            #expect(button.superview === board.stack && button.superview !== board.pager.superview)
            #expect(board.stack.arrangedSubviews.last === button)
            #expect(button.accessibilityRole() == .button && button.accessibilityLabel()?.contains("Your") == true)
            let initial = board.scroll.contentView.bounds.origin
            board.view.layoutSubtreeIfNeeded()
            #expect(button.superview === board.stack && board.scroll.contentView.bounds.origin == initial)
            let end = max(0, (board.scroll.documentView?.frame.height ?? 0) - board.scroll.contentView.bounds.height)
            board.scroll.contentView.scroll(to: NSPoint(x: 0, y: end))
            board.scroll.reflectScrolledClipView(board.scroll.contentView)
            board.view.layoutSubtreeIfNeeded()
            let index = board.table.rows.count - 1
            try await akJourneyAwait { akBoardRowReady(board.table, index) }
            let last = try #require(board.table.view(atColumn: 0, row: index, makeIfNecessary: true))
            let lastFrame = last.convert(last.bounds, to: board.stack)
            let footerFrame = button.convert(button.bounds, to: board.stack)
            #expect(lastFrame.maxY <= footerFrame.minY + 0.5)
            #expect(button.bounds.width == board.table.bounds.width)
            let nodes = akSongBoardsNodes(board.view)
            let rowIndex = try akSongBoardsIndex(nodes, board.table.rows[index].identifier)
            let footerIndex = try akSongBoardsIndex(nodes, "\(prefix).spotlight-footer")
            let pagerIndex = try akSongBoardsIndex(nodes, "\(prefix).page-info")
            #expect(rowIndex < footerIndex && footerIndex < pagerIndex)
            #expect(nodes.filter { $0.id == "\(prefix).spotlight-footer" }.count == 1)
            #expect(try akSongBoardsPager(board, prefix, "first").isEnabled == false)
            let image = try akJourneyBitmap(window, name: "oversized-\(prefix)")
            #expect(nativeHostedContent(image).inkFraction > 0)
        }
    }

    @Test func soloSelectedPlayerWithoutAScoreHasRowsButNoSpotlight() async throws {
        let transport = AKSongBoardsTransport(solo: true)
        let session = try await akSongBoardsSession(transport, selected: true)
        let board = try akSongBoardsBoard(session)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        try await akJourneyAwait { board.table.rows.count == 25 }
        #expect(session.selectedPlayerScores["fixture-pulse"] == nil)
        #expect(akSongBoardsFooter(board, "fst.song-leaderboard") == nil)
        #expect(!board.table.rows.contains { $0.selected })
    }

    @Test func bandFooterIsOneNamedNativeActionAndOpensTheSelectedBand() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator)
        navigator.context = context
        let board = AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue, page: 1, focus: nil)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        try await akJourneyAwait {
            window.layoutIfNeeded()
            board.view.layoutSubtreeIfNeeded()
            return akSongBoardsFooter(board, "fst.song-band-leaderboard") != nil && akBoardRowReady(board.table, 0)
        }
        let button = try #require(akSongBoardsFooter(board, "fst.song-band-leaderboard"))
        let nodes = akSongBoardsNodes(board.view)
        #expect(nodes.filter { $0.id == "fst.song-band-leaderboard.spotlight-footer" }.count == 1)
        #expect(button.accessibilityRole() == .button && button.accessibilityLabel()?.contains("Jump") == true)
        #expect(!nodes.contains { $0.name == "chevron.forward" || $0.name == "Forward" || $0.name == "star.fill" || $0.name == "Star" })
        let header = try akSongBoardsIndex(nodes, "fst.song-band-leaderboard.header")
        let row = try akSongBoardsIndex(nodes, "fst.song-band-leaderboard.row.fixture-team-1")
        let footer = try akSongBoardsIndex(nodes, "fst.song-band-leaderboard.spotlight-footer")
        let pager = try akSongBoardsIndex(nodes, "fst.song-band-leaderboard.page-info")
        #expect(header < row && row < footer && footer < pager)
        #expect(abs(button.bounds.width - board.table.bounds.width) <= 1,
                "footer \(button.frame), table \(board.table.frame), page \(board.view.bounds)")
        #expect(button.bounds.width >= 320 && button.bounds.height >= 48)
        let pagerButton = try akSongBoardsPager(board, "fst.song-band-leaderboard", "first")
        #expect(button.convert(button.bounds, to: board.view).minY >= pagerButton.convert(pagerButton.bounds, to: board.view).maxY - 1)
        try akJourneyPress(button)
        try await akJourneyAwait { board.table.rows.contains { $0.rank == 29 } && akBoardRowReady(board.table, 3) }
        let rank = try #require(board.table.rows.first { $0.rank == 29 })
        #expect(rank.selected && rank.name.contains("Fixture Player 1"))
        #expect(akSongBoardsFooter(board, "fst.song-band-leaderboard") === button)
        #expect(button.accessibilityLabel() == "Your band's rank, 29th. Open band.")
        #expect(!akSongBoardsNodes(board.view).contains { $0.name.contains("Jump") && $0.id.hasPrefix("fst.song-band-leaderboard.spotlight") })
        try akJourneyPress(button)
        guard case let .band(_, name, type, team) = navigator.pushed.last else {
            Issue.record("Open band did not push Band Detail")
            return
        }
        #expect(type == BandType.duets.rawValue && team?.isEmpty == false && name?.contains("Fixture Player 1") == true)
    }

    @Test func bandFooterGrowsAndKeepsItsNativePagerReachableAtAX5() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)
        let size = CGSize(width: 402, height: 900)
        var standardHeight: CGFloat = 0
        for scale in [CGFloat(1), 2] {
            let board = AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue,
                                                            page: 1, focus: nil, textScale: scale)
            let window = akJourneyWindow(board, size: size)
            defer { window.close() }
            try await akJourneyAwait {
                board.view.layoutSubtreeIfNeeded()
                return board.table.rows.count == 25 && akBoardRowReady(board.table, 0)
                    && akSongBoardsFooter(board, "fst.song-band-leaderboard") != nil
            }
            let footer = try #require(akSongBoardsFooter(board, "fst.song-band-leaderboard"))
            let frame = try #require(nativeHostedAccessibilityFrame(of: footer, in: board.view))
            #expect(frame.minY >= 0 && frame.maxY <= size.height + 0.5)
            #expect(frame.width >= size.width - 33 && frame.height >= 48)
            #expect(footer.accessibilityRole() == .button && footer.accessibilityLabel() == "Your band's rank, 29th. Jump to your band's position.")
            if scale == 1 { standardHeight = frame.height }
            else { #expect(frame.height > standardHeight + 10) }
            let nodes = akSongBoardsNodes(board.view)
            let footerIndex = try akSongBoardsIndex(nodes, "fst.song-band-leaderboard.spotlight-footer")
            var order: [Int] = []
            for suffix in ["first", "previous", "info", "next", "last"] {
                let id = "fst.song-band-leaderboard.page-\(suffix)"
                let index = try akSongBoardsIndex(nodes, id)
                let control = try #require(qzNativeControl(id, in: board.view))
                let controlFrame = try #require(nativeHostedAccessibilityFrame(of: control, in: board.view))
                #expect(index > footerIndex && controlFrame.minY >= frame.maxY - 0.5 && controlFrame.maxY <= size.height + 0.5)
                #expect(controlFrame.width >= 44 && controlFrame.height >= 44)
                order.append(index)
            }
            #expect(order == order.sorted())
            #expect(nodes.filter { $0.id == "fst.song-band-leaderboard.spotlight-footer" }.count == 1)
            #expect(akJourneyNamedControls(nodes).isEmpty)
            let image = try akJourneyBitmap(window, name: "song-band-footer-scale-\(scale)")
            #expect(nativeHostedContent(image).inkFraction > 0)
        }
    }

    @Test func failedBandPageKeepsPreviousAvailableWithoutStaleRows() async throws {
        let transport = AKSongBoardsTransport(solo: false)
        let session = try await akSongBoardsSession(transport)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)
        let board = AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue, page: 1, focus: nil)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        let prefix = "fst.song-band-leaderboard"
        try await akJourneyAwait { board.table.rows.count == 25 && !board.pager.isHidden }
        await transport.fail(2)
        try akJourneyPress(akSongBoardsPager(board, prefix, "next"))
        try await akJourneyAwait { qzNativeControl("\(prefix).error", in: board.view) != nil }
        let nodes = akSongBoardsNodes(board.view)
        let retry = try akSongBoardsIndex(nodes, "fst.status.retry")
        let info = try akSongBoardsIndex(nodes, "\(prefix).page-info")
        #expect(retry < info && nodes[info].value == "2 of 2")
        #expect(board.table.rows.isEmpty && board.copyText == nil)
        #expect(!nodes.contains { $0.id.hasPrefix("\(prefix).row.") })
        let previous = try akSongBoardsPager(board, prefix, "previous")
        #expect(previous.isEnabled)
        try akJourneyPress(previous)
        try await akJourneyAwait { board.table.rows.first?.rank == 1 }
        #expect(qzNativeControl("\(prefix).error", in: board.view) == nil)
        #expect(akSongBoardsNodes(board.view).contains { $0.id == "\(prefix).page-info" && $0.value == "1 of 2" })
    }

    @Test func bandRevealLoadingHasNoRowsAndTheFocusedNativeRowHasItsOwnRank() async throws {
        let transport = AKSongBoardsTransport(solo: false)
        let session = try await akSongBoardsSession(transport)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let selected = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1"))
        let client = try FestivalAPI(baseURL: await RivalsMockService.shared.baseURL(), transport: transport)
        let storage = try #require(UserDefaults(suiteName: "fst.tests.ak-song-boards.reveal.\(UUID().uuidString)"))
        let playerSession = FestivalSession(factory: { client }, selectionStorage: storage, debugSelectedPlayer: selected)
        let context = AKContext(model: MacAppModel(session: playerSession, storage: nil), navigator: nil)
        await transport.hold(2)
        let focus = SongBandRowFocus(bandId: "fixture-band-fixture-player-1", bandType: BandType.duets.rawValue,
                                     teamKey: "fixture-team-fixture-player-1")
        let board = AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue, page: 2, focus: focus)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 700))
        defer { window.close() }
        try await akSongBoardsRequested(transport, page: 2)
        #expect(board.table.rows.isEmpty)
        let loading = try #require(qzNativeControl("fst.song-band-leaderboard.loading", in: board.view))
        #expect(loading.accessibilityLabel() == "Loading band scores")
        #expect(akSongBoardsSpinner(loading)?.accessibilityLabel() == "Loading band scores")
        #expect(!akSongBoardsNodes(board.view).contains { $0.id.hasPrefix("fst.song-band-leaderboard.row.") })
        await transport.release(2)
        try await akJourneyAwait { board.table.rows.contains { $0.rank == 29 } && akBoardRowReady(board.table, 3) }
        let row = try #require(board.table.rows.first { $0.rank == 29 })
        #expect(row.selected && row.accessibilityLabel.contains("29th") && row.accessibilityLabel.contains("Fixture Player 1"))
        #expect(board.table.selectedIndex == 3)
        let cell = try #require(board.table.view(atColumn: 0, row: 3, makeIfNecessary: true))
        #expect(cell.isAccessibilitySelected())
        #expect(akSongBoardsNodes(board.view).contains { $0.id == "fst.song-band-leaderboard.row.fixture-team-fixture-player-1" && $0.role == "AXButton" })
        #expect(qzNativeControl("fst.song-band-leaderboard.loading", in: board.view) == nil)
    }

    @Test func bandHeadersKeepTheChosenSizeAndNativeFirstHeading() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)
        for type in BandType.allCases {
            let board = AKSongBandLeaderboardViewController(context: context, song: song, type: type.rawValue, page: 1, focus: nil)
            let window = akJourneyWindow(board, size: CGSize(width: 402, height: 700))
            defer { window.close() }
            try await akJourneyAwait { !board.table.rows.isEmpty || qzNativeControl("fst.song-band-leaderboard.empty", in: board.view) != nil }
            let nodes = akSongBoardsNodes(board.view)
            let heading = try #require(nodes.first { $0.id == "fst.song-band-leaderboard.header" })
            #expect(heading.role == "AXHeading" && heading.name == song.title)
            try akSongBoardsCaption(board, "\(song.artist) · \(type.label)" + (type == .duets ? " · 29 entries" : ""))
            #expect(nodes.filter { $0.role == "AXHeading" }.first?.id == heading.id)
            #expect(!nodes.contains { $0.name.contains("Scores") && $0.role == "AXHeading" })
            if type == .duets {
                try await akJourneyAwait { akBoardRowReady(board.table, 0) }
                let nodes = akSongBoardsNodes(board.view)
                let row = try akSongBoardsIndex(nodes, "fst.song-band-leaderboard.row.fixture-team-1")
                let pager = try akSongBoardsIndex(nodes, "fst.song-band-leaderboard.page-info")
                #expect(try akSongBoardsIndex(nodes, heading.id) < row && row < pager)
                let field = try #require(qzNativeControl(heading.id, in: board.view))
                let rowView = try #require(qzNativeControl("fst.song-band-leaderboard.row.fixture-team-1", in: board.view))
                #expect(field.convert(field.bounds, to: board.view).minY >= rowView.convert(rowView.bounds, to: board.view).maxY - 1)
            }
        }
        let board = AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue, page: 1, focus: nil)
        let window = akJourneyWindow(board)
        defer { window.close() }
        try await akJourneyAwait { !board.table.rows.isEmpty }
        let command = try #require(board.pageMenus.bandSize)
        command.select(.trios)
        try await akJourneyAwait { qzNativeControl("fst.song-band-leaderboard.empty", in: board.view) != nil }
        try akSongBoardsCaption(board, "\(song.artist) · Trios")
        #expect(!akSongBoardsNodes(board.view).contains { $0.name.contains("Duos") })
    }

    @Test func bandFooterStandardMaterialIsTranslucentOverNativeBackdrops() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let page = AKRankingsPage(context: AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil),
                                  identifier: "fst.song-band-leaderboard.rows", title: "Fixture Pulse")
        _ = page.view
        page.setFooter(AKRankingRow(id: "band", rank: 29, name: "Fixture Player 1 + Fixture Player 2", songs: "99% accuracy",
                                    value: "308,610", detail: "5 stars", selected: true, action: nil),
                       identifier: "fst.song-band-leaderboard.spotlight-footer")
        let button = try #require(akSongBoardsFooter(page, "fst.song-band-leaderboard"))
        let size = CGSize(width: 402, height: 200)
        let root = NSView(frame: CGRect(origin: .zero, size: size))
        root.wantsLayer = true
        page.view.frame = root.bounds
        page.view.autoresizingMask = [.width, .height]
        root.addSubview(page.view)
        let window = nativeHostedWindow(root, size: size)
        defer { window.close() }
        for surface in AKRankingsEquivalenceSurface.allCases {
            let distance = try akRankingsEquivalenceFooterDistance(page, root, button, surface)
            if surface.opaque { #expect(distance <= 3.0 / 255, "\(surface): \(distance)") }
            else { #expect(distance > 0.08, "\(surface): \(distance)") }
        }
    }

    @Test func bandSplitLinksOpenTheirNativeRoutesAndKeepSongArtworkStatic() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let model = MacAppModel(session: session, storage: nil, initial: .songs)
        let controller = AKMainWindowController(model: model)
        let window = try #require(controller.window)
        window.setFrameAutosaveName("")
        window.setContentSize(MacWindowMetrics.defaultSize)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        defer { withExtendedLifetime(controller) { window.close() } }
        let root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
        controller.push(.songDetail(song))
        var budget = NativeHostedPollBudget(.seconds(12))
        while !budget.isExhausted {
            root.layoutSubtreeIfNeeded()
            if qzNativeControl("fst.song-detail.band-leaderboard.Band_Duets", in: root) != nil,
               qzNativeControl("fst.song-detail.band-selected.Band_Duets", in: root) != nil { break }
            try await budget.sleep(for: .milliseconds(40))
        }
        if budget.isExhausted {
            let visible = akSongBoardsNodes(root).filter(\.isElement).map { $0.id + ":" + $0.name }
            Issue.record("Selected band unavailable in \(window.title): \(visible.prefix(30))")
            return
        }
        controller.selectDetail(.songLeaderboard(song, .lead, 1))
        try await akJourneyAwait {
            root.layoutSubtreeIfNeeded()
            return qzNativeControl("fst.split.trailing", in: root) != nil
                && qzNativeControl("fst.song-leaderboard.rows", in: root) != nil
        }
        let cta = try #require(qzNativeControl("fst.song-detail.band-leaderboard.Band_Duets", in: root) as? NSButton)
        let selected = try #require(qzNativeControl("fst.song-detail.band-selected.Band_Duets", in: root) as? NSButton)
        #expect(cta.accessibilityRole() == .button && cta.accessibilityLabel() == "View Full Leaderboard, Duos")
        #expect(selected.accessibilityRole() == .button && selected.accessibilityLabel()?.contains("29") == true)
        #expect(cta.bounds.height >= 44 && selected.bounds.height >= 44)
        let nodes = akSongBoardsNodes(root)
        let bandHeading = try akSongBoardsIndex(nodes, "fst.song-detail.band-header.Band_Duets")
        let ordinary = try akSongBoardsIndex(nodes, "fst.song-detail.band-row.Band_Duets.0")
        let selectedIndex = try akSongBoardsIndex(nodes, "fst.song-detail.band-selected.Band_Duets")
        let ctaIndex = try akSongBoardsIndex(nodes, "fst.song-detail.band-leaderboard.Band_Duets")
        let paneIndex = try akSongBoardsIndex(nodes, "fst.split.trailing")
        #expect(bandHeading < ordinary && ordinary < selectedIndex && selectedIndex < ctaIndex && ctaIndex < paneIndex)
        let pane = try #require(qzNativeControl("fst.split.trailing", in: root))
        #expect(cta.convert(cta.bounds, to: root).maxX <= pane.convert(pane.bounds, to: root).minX + 1)
        #expect(selected.convert(selected.bounds, to: root).maxX <= pane.convert(pane.bounds, to: root).minX + 1)
        #expect(cta.accessibilityPerformPress())
        try await akJourneyAwait {
            model.navigation.paths[.songs]?.last == .songBandLeaderboard(song, bandType: BandType.duets.rawValue)
                && qzNativeControl("fst.song-band-leaderboard.rows", in: pane) != nil
        }
        #expect(model.navigation.paths[.songs]?.count == 2)
        #expect(window.title == "Duos")
        #expect(session.backgroundCoordinator.resolvedMode == .song(song.albumArt))
        #expect(!akSongBoardsNodes(pane).contains { $0.role == "AXImage" })
        #expect(selected.isEnabled && selected.accessibilityPerformPress())
        try await akJourneyAwait {
            guard case let .songBandLeaderboard(_, _, page, focus) = model.navigation.paths[.songs]?.last else { return false }
            return page == 2 && focus?.teamKey == "fixture-team-fixture-player-1"
        }
        #expect(qzNativeControl("fst.split.trailing", in: root) === pane)
    }
}
#endif
