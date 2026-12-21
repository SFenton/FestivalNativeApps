#if os(macOS)
import AppKit
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI
import Testing

// MARK: - Native board reading order and keyboard clearance

@MainActor
@Suite(.serialized)
struct BoardBottomChromeReadingOrderTests {
    enum Board: String, CaseIterable {
        case solo = "song-leaderboard"
        case songBand = "song-band-leaderboard"
        case full = "full-rankings"
        case bands = "band-rankings"
        case playerBands = "player-bands"

        var prefix: String { "fst.\(rawValue)" }
        var rowPrefix: String { self == .full ? "fst.rankings.row." : "\(prefix).row." }
        var pinned: Bool { self == .solo || self == .songBand || self == .full }
    }

    private func page(_ board: Board, navigator: AKStateNavigator) async throws -> AKPageController {
        _ = NSApplication.shared
        let session: FestivalSession
        let route: AppRoute
        switch board {
        case .full, .bands:
            let transport: any HTTPTransport = board == .full ? LongRankingsTransport() : LongBandBoardsTransport()
            let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:48123")), transport: transport)
            let selected = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(
                accountId: LongRankingsTransport.selectedAccount, displayName: "Reveal Player"
            ))
            session = FestivalSession(factory: { client }, debugSelectedPlayer: board == .full ? selected : nil)
            route = board == .full ? .fullRankings(instrument: .lead, rankBy: "totalscore")
                : .bandRankings(bandType: BandType.duets.rawValue)
        case .solo, .songBand:
            session = try await akJourneySession(player: true)
            let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
            await session.refreshSelectedPlayer()
            route = board == .solo ? .songLeaderboard(song, .lead, 1)
                : .songBandLeaderboard(song, bandType: BandType.duets.rawValue)
        case .playerBands:
            session = try await akJourneySession()
            route = .playerBands(accountId: "fixture-player-1", displayName: "Fixture Player 1")
        }
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator)
        navigator.context = context
        return try #require(AKRouteDestination.make(route, context: context) as? AKPageController)
    }

    @Test(arguments: Board.allCases)
    func rowsReadBeforeThePinnedRowAndPager(board: Board) async throws {
        let navigator = AKStateNavigator()
        let page = try await page(board, navigator: navigator)
        let window = akJourneyWindow(page, size: CGSize(width: 402, height: 650))
        defer { window.close() }
        let footerID = "\(board.prefix).spotlight-footer"
        let pagerIDs = ["first", "previous", "info", "next", "last"].map { "\(board.prefix).page-\($0)" }
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            return page.primaryList?.selectionCount == 25 &&
                qzNativeControl(pagerIDs[3], in: page.view)?.isHiddenOrHasHiddenAncestor == false &&
                (!board.pinned || qzNativeControl(footerID, in: page.view) != nil) &&
                akJourneyAX(page.view, includeSubviews: false).contains { $0.isElement && $0.id.hasPrefix(board.rowPrefix) && $0.role == "AXButton" }
        }
        let nodes = akJourneyAX(page.view, includeSubviews: false).filter(\.isElement)
        let rowIndices = nodes.indices.filter { nodes[$0].id.hasPrefix(board.rowPrefix) }
        #expect(rowIndices.allSatisfy { nodes[$0].role == "AXButton" })
        let last = try #require(rowIndices.last)
        let chromeIDs = (board.pinned ? [footerID] : []) + pagerIDs
        let order = try chromeIDs.map { id in
            let matches = nodes.indices.filter { nodes[$0].id == id }
            #expect(matches.count == 1, "\(board): \(id)")
            return try #require(matches.first)
        }
        #expect(order == order.sorted() && order.allSatisfy { $0 > last })
        let pager = order.suffix(5).map { nodes[$0] }
        #expect(pager.map(\.name) == ["First Page", "Previous Page", "Page", "Next Page", "Last Page"])
        #expect(pager[2].value == (board == .bands || board == .full ? "1 of 3" : "1 of 2"))
        #expect(!pager[0].enabled && !pager[1].enabled && pager[3].enabled && pager[4].enabled)
        for index in [0, 1, 3, 4] {
            let control = try #require(qzNativeControl(pagerIDs[index], in: page.view))
            #expect(pager[index].role == "AXButton" && control.bounds.width >= 28 && control.bounds.height >= 28)
            let duplicates = nodes.filter { node in
                node.isElement && node.id != pagerIDs[index]
                    && node.name.localizedCaseInsensitiveCompare(pager[index].name) == .orderedSame
            }
            #expect(duplicates.isEmpty, "\(board): a second \(pager[index].name): \(duplicates)")
        }
        if board.pinned {
            let node = nodes[order[0]]
            #expect(node.enabled && node.role == "AXButton" && node.name.contains("rank"))
            #expect(node.value.hasPrefix(board == .songBand ? "Your band, " : "Your rank, "))
        }
        let scroll = try #require(page.activeScrollView)
        let firstChrome = try #require(qzNativeControl(chromeIDs[0], in: page.view))
        let viewport = scroll.convert(scroll.contentView.frame, to: nil)
        #expect(viewport.minY >= firstChrome.convert(firstChrome.bounds, to: nil).maxY - 1)
        _ = try akJourneyBitmap(window, name: "board-order-\(board.rawValue)")

        let rowIDs: [String]
        if let ranked = page as? AKRankingsPage {
            rowIDs = ranked.table.rows.map(\.identifier)
        } else {
            rowIDs = ["fst.player-bands.row.fixture-band-1"]
                + (2...18).map { "fst.player-bands.row.fixture-pband-duo-\($0)" }
                + (1...7).map { "fst.player-bands.row.fixture-pband-trio-\($0)" }
        }
        #expect(rowIDs.count == 25)
        let midID = try #require(rowIDs.dropFirst(5).first)
        let lastID = try #require(rowIDs.last)
        let document = try #require(scroll.documentView)
        let maximum = max(0, document.frame.height - scroll.contentView.bounds.height)
        #expect(maximum > 300)
        for (position, offset) in [("mid", min(300, maximum)), ("end", maximum)] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            page.view.layoutSubtreeIfNeeded()
            try await akJourneyAwait {
                let current = akJourneyAX(page.view, includeSubviews: false).filter { $0.isElement && rowIDs.contains($0.id) }
                return abs(scroll.contentView.bounds.minY - offset) < 1 && current.count >= 2
                    && current.contains { $0.id == (position == "end" ? lastID : midID) }
            }
            let scrolled = akJourneyAX(page.view, includeSubviews: false).filter(\.isElement)
            let rows = scrolled.filter { $0.isElement && rowIDs.contains($0.id) }
            let rankOrder = rows.compactMap { node in rowIDs.firstIndex(of: node.id) }
            #expect(rankOrder.count == rows.count && rankOrder == rankOrder.sorted(),
                    "\(board) \(position): \(rankOrder)")
            #expect(rows.allSatisfy { $0.role == "AXButton" && $0.enabled && !$0.name.isEmpty })
            let rowPositions = rows.compactMap { node in scrolled.firstIndex { $0.id == node.id } }
            let chromePositions = try chromeIDs.map { id in
                let matches = scrolled.indices.filter { scrolled[$0].id == id && scrolled[$0].isElement }
                #expect(matches.count == 1, "\(board) \(position): \(id)")
                return try #require(matches.first)
            }
            #expect(chromePositions == chromePositions.sorted())
            #expect(rowPositions.allSatisfy { $0 < (chromePositions.first ?? -1) },
                    "\(board) \(position): rows \(rowPositions) before chrome \(chromePositions)")
            if position == "end" {
                let last = try #require(rows.first { $0.id == lastID })
                let lastControl = try #require(qzNativeControl(last.id, in: page.view))
                let lastFrame = lastControl.convert(lastControl.bounds, to: nil)
                #expect(lastFrame.minY >= firstChrome.convert(firstChrome.bounds, to: nil).maxY - 1)
            }
        }
    }

    @Test(arguments: [false, true], [false, true])
    func bandBoardKeyboardHighlightStaysAbovePager(songBoard: Bool, highContrast: Bool) async throws {
        let navigator = AKStateNavigator()
        let board: AKRankingsPage
        if songBoard {
            let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:48123")), transport: LongBandBoardsTransport())
            let session = FestivalSession(factory: { client })
            let song = try #require(try await session.catalog().catalog.songs.first)
            let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator)
            navigator.context = context
            board = AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue, page: 1, focus: nil)
        } else {
            board = try #require(try await page(.bands, navigator: navigator) as? AKRankingsPage)
        }
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 480))
        defer { window.close() }
        window.appearance = NSAppearance(named: highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
        try await akJourneyAwait { board.table.selectionCount == 25 && !board.pager.isHidden }
        let table = board.table
        board.view.layoutSubtreeIfNeeded()
        try #require(window.makeFirstResponder(table))
        func key(_ code: UInt16, _ character: Int) throws {
            let text = String(try #require(UnicodeScalar(character)))
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: code == 36 ? [] : [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }
        func checkFocus(_ index: Int) async throws {
            board.view.layoutSubtreeIfNeeded()
            try #require(table.selectedIndex == index && window.firstResponder === table)
            try await akJourneyAwait { akBoardRowReady(table, index) }
            let row = try #require(table.view(atColumn: 0, row: index, makeIfNecessary: true))
            let frame = row.convert(row.bounds, to: nil)
            let clip = board.scroll.contentView
            let visible = clip.convert(clip.bounds, to: nil)
            #expect(row.accessibilityRole() == .button && row.isAccessibilityEnabled())
            #expect(row.isAccessibilitySelected())
            let member = songBoard ? "Band \(index + 1) Member A" : "Member \(index + 1)A"
            #expect(row.accessibilityLabel()?.contains(member) == true)
            #expect(frame.height >= 48 && frame.maxY <= visible.maxY + 1 && frame.minY >= visible.minY - 1)
            #expect(frame.minY >= board.pager.convert(board.pager.bounds, to: nil).maxY - 1)
        }
        table.selectedIndex = 0
        for index in 1...12 {
            try key(125, NSDownArrowFunctionKey)
            try await checkFocus(index)
        }
        #expect(board.scroll.contentView.bounds.minY > 0)
        try key(119, NSEndFunctionKey)
        try await checkFocus(24)
        try key(115, NSHomeFunctionKey)
        try await checkFocus(0)
        try key(119, NSEndFunctionKey)
        try await checkFocus(24)
        let last = try #require(table.view(atColumn: 0, row: 24, makeIfNecessary: false))
        let image = try nativeHostedImage(last)
        #expect(nativeHostedBrightSamples(in: last.bounds, of: image, hostSize: last.bounds.size) > 0)
        try key(36, 13)
        guard case let .band(_, _, type, team) = navigator.pushed.last else {
            Issue.record("Return did not open the highlighted band")
            return
        }
        #expect(type == BandType.duets.rawValue && team == "fade-team-25")
    }
}
#endif
