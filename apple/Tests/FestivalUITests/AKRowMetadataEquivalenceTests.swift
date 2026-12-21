#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

private actor AKRowMetadataTransport: HTTPTransport {
    enum ProfileMode: Equatable, Sendable { case available, failed, syncing }

    let duration: Int?
    let shop: Bool
    let profiles: [String: Data]
    private let mode: ProfileMode
    private let bands = HostedBandSongRowsTransport()
    private var blocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(duration: Int? = nil, shop: Bool = false, mode: ProfileMode = .available) throws {
        self.duration = duration
        self.shop = shop
        self.mode = mode
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("contracts/fixtures/player-demo.json"))
        let envelope = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let players = try #require(envelope["profiles"] as? [String: [String: Any]])
        profiles = try players.mapValues { try JSONSerialization.data(withJSONObject: $0) }
    }

    func blockIdentity() { blocked = true }

    func releaseIdentity() {
        blocked = false
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        func result(_ string: String, status: Int = 200) -> HTTPResult {
            HTTPResult(status: status, data: Data(string.utf8),
                       headers: url.path == "/api/publication" ? [:] : ["X-FST-Publication-Id": "7"])
        }
        switch url.path {
        case "/api/publication":
            return result("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,"readyForPinning":true,
             "pinningEnabled":true,"unreadySurfaces":[]}
            """)
        case "/api/songs":
            let timed = duration.map { ",\"durationSeconds\":\($0)" } ?? ""
            return result("""
            {"count":1,"currentSeason":9,"songs":[{"songId":"fixture-pulse","title":"Fixture Pulse",
             "artist":"Synthetic Quartet","year":2026,"difficulty":{"guitar":2,"bass":3,"drums":2}\(timed)}]}
            """)
        case "/api/shop":
            let offer = shop ? """
            {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Synthetic Quartet",
             "shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/fixture-pulse",
             "leavingTomorrow":false,"isNew":true}
            """ : ""
            return result("""
            {"count":\(shop ? 1 : 0),"songs":[\(offer)]}
            """)
        case "/api/leaderboard/fixture-pulse/Solo_Guitar":
            return result("""
            {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":3,"localEntries":3,"totalEntries":3,
             "showLeaderboardEntryTotals":true,"entries":[
              {"accountId":"p1","displayName":"Player One","score":99800,"rank":1,"season":9},
              {"accountId":"p2","displayName":"Player Two","score":98700,"rank":2,"season":8},
              {"accountId":"p3","displayName":"Player Three","score":97600,"rank":3}]}
            """)
        case "/api/leaderboard/fixture-pulse/bands/all":
            return result("""
            {"songId":"fixture-pulse","bands":[]}
            """)
        case "/api/player/fixture-player-1/history":
            let entries = (1...6).map { index in
                let season = index == 6 ? ",\"season\":9" : index == 5 ? ",\"season\":8" : ""
                return """
                {"songId":"fixture-pulse","instrument":"Solo_Guitar","newScore":\(index * 100000),
                 "newRank":\(7 - index),"accuracy":990000,"changedAt":"2024-01-0\(index)T00:00:00Z"\(season)}
                """
            }.joined(separator: ",")
            return result("""
            {"accountId":"fixture-player-1","count":6,"history":[\(entries)]}
            """)
        default:
            if url.path.hasPrefix("/api/rankings/bands/") {
                if blocked { await withCheckedContinuation { waiters.append($0) } }
                return try await bands.send(request)
            }
            let prefix = "/api/player/"
            guard url.path.hasPrefix(prefix), let data = profiles[String(url.path.dropFirst(prefix.count))] else {
                throw FestivalAPIError.invalidResource
            }
            if blocked {
                await withCheckedContinuation { waiters.append($0) }
            }
            switch mode {
            case .available: return HTTPResult(status: 200, data: data, headers: ["X-FST-Publication-Id": "7"])
            case .failed: return result(#"{"message":"fixture denied"}"#, status: 403)
            case .syncing: return result(#"{"accountId":"fixture-player-1","status":"syncing","notYetPublished":true,"totalScores":0,"scores":[]}"#, status: 202)
            }
        }
    }
}

@MainActor
private func akRowMetadataSession(_ transport: AKRowMetadataTransport, selected: String? = nil, band: String? = nil) throws -> FestivalSession {
    let client = try FestivalAPI(baseURL: try #require(URL(string: "http://127.0.0.1:8181")), transport: transport)
    let player = try selected.map {
        try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: $0, displayName: "Fixture Player \($0.suffix(1))"))
    }
    let band = band.map { SelectedBandIdentity(bandType: .duets, teamKey: $0, displayName: "Fixture Duo") }
    return FestivalSession(factory: { client }, selectionStorage: nil, debugSelectedPlayer: player, debugSelectedBand: band)
}

@MainActor
private func akRowMetadataView(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akRowMetadataView($0, id) }.first
}

@MainActor
private func akRowMetadataCard(_ page: AKSongsViewController, _ id: String = "fst.songs.row.fixture-pulse") throws -> NSView {
    try #require(akRowMetadataView(page.view, id))
}

@MainActor
private func akRowMetadataNode(_ root: NSView, _ id: String) -> AKJourneyAXNode? {
    akJourneyAX(root).first { $0.id == id && ($0.role == "AXButton" || $0.role == "AXStaticText") && !$0.name.isEmpty }
}

@MainActor
private func akRowMetadataPage(_ session: FestivalSession, visible: Set<Instrument> = [.lead, .bass, .drums],
                               scale: CGFloat = 1) -> AKSongsViewController {
    AKSongsViewController(context: AKContext(model: MacAppModel(session: session, storage: nil),
                                             navigator: nil, visibleInstruments: visible), textScale: scale)
}

@MainActor
private func akRowMetadataSelect(_ session: FestivalSession, _ id: String) async throws {
    _ = try await session.catalog()
    let player = PlayerSearchResult(accountId: id, displayName: "Fixture Player \(id.suffix(1))")
    try session.selectPlayer(player, from: await session.viewPlayer(player))
}

private func akRowMetadataDate(_ day: Int) throws -> String {
    let date = try #require(ISO8601DateFormatter().date(from: "2024-01-0\(day)T00:00:00Z"))
    return date.formatted(date: .abbreviated, time: .omitted)
}

@MainActor
private func akRowMetadataPanel(_ root: NSView) throws -> NSView {
    try #require(akRowMetadataView(root, "fst.songs.profile-panel.fixture-pulse"))
}

@MainActor
private func akRowMetadataPanelTiles(_ root: NSView) -> [AKJourneyAXNode] {
    akJourneyAX(root).filter {
        $0.id.hasPrefix("fst.songs.profile-panel.fixture-pulse.") && $0.role == "AXStaticText" && $0.isElement
    }
}

// MARK: - Native rows

@MainActor
@Suite(.serialized)
struct AKRowMetadataEquivalenceTests {
    @Test(arguments: [420, 900])
    func nativeRowsExposeSelectedProfilesAndDoNotInventAnonymousScores(width: Int) async throws {
        let transport = try AKRowMetadataTransport()
        let session = try akRowMetadataSession(transport)
        let page = akRowMetadataPage(session)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse") != nil }
        let anonymous = try #require(akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
        #expect(anonymous.role == "AXButton" && anonymous.name == "Fixture Pulse, Synthetic Quartet · 2026")
        try await akRowMetadataSelect(session, "fixture-player-1")
        try await akJourneyAwait { akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("Lead, scored") == true }
        let first = try #require(akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
        #expect(first.name.contains("Lead, scored, Bass, no score, Drums, no score"))
        #expect(!first.name.contains("full combo"))
        try await akRowMetadataSelect(session, "fixture-player-2")
        try await akJourneyAwait { akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("Lead, full combo") == true }
        let second = try #require(akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
        #expect(second.name.contains("Lead, full combo, Bass, no score, Drums, scored"))
        #expect(second.name.contains("Synthetic Quartet · 2026"))
        let card = try akRowMetadataCard(page)
        #expect(card.bounds.width > (width < 760 ? 350 : 360))
        #expect(card.bounds.height >= 44)
        let detail = try #require(card.subviews.compactMap { $0 as? NSTextField }.first {
            $0.stringValue.contains("Lead, full combo")
        })
        #expect(detail.toolTip == "Lead, full combo · Bass, no score · Drums, scored")
        #expect(!detail.isHidden && detail.frame.width > 0)
        #expect(akJourneyNamedControls(akJourneyAX(page.view)).isEmpty)
        let image = try akJourneyBitmap(window, name: "row-selected-\(width)")
        #expect(nativeHostedContent(image).inkFraction > 0)
        session.deselectPlayer()
        try await akJourneyAwait { akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name == anonymous.name }
    }

    @Test func nativeSelectedPlayerEnlargedTextKeepsTheWideRowUnsplittable() async throws {
        let session = try akRowMetadataSession(AKRowMetadataTransport())
        try await akRowMetadataSelect(session, "fixture-player-2")
        let page = akRowMetadataPage(session, scale: 1.75)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 620))
        defer { window.close() }
        try await akJourneyAwait { akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("Lead, full combo") == true }
        let card = try akRowMetadataCard(page)
        let panel = try akRowMetadataPanel(card)
        #expect(panel.isHiddenOrHasHiddenAncestor && panel.subviews.isEmpty)
        #expect(akRowMetadataPanelTiles(card).isEmpty)
        let node = try #require(akRowMetadataNode(card, "fst.songs.row.fixture-pulse"))
        #expect(node.role == "AXButton" && node.name.contains("Lead, full combo, Bass, no score, Drums, scored"))
        let detail = try #require(card.subviews.compactMap { $0 as? NSTextField }.first {
            $0.stringValue.contains("Lead, full combo")
        })
        #expect(detail.maximumNumberOfLines == 0 && detail.lineBreakMode == .byWordWrapping)
        #expect((detail.font?.pointSize ?? 0) > NSFont.preferredFont(forTextStyle: .caption1).pointSize * 1.6)
        #expect(card.bounds.height >= 90)
        #expect(nativeHostedContent(try nativeHostedImage(card)).inkFraction > 0)
    }

    @Test func nativeWideProfileCardsReadAfterTheSongLinkInTheirOwnOrder() async throws {
        for band in [false, true] {
            let session = try akRowMetadataSession(AKRowMetadataTransport(),
                band: band ? HostedBandSongRowsTransport.scoredTeam : nil)
            if !band { try await akRowMetadataSelect(session, "fixture-player-2") }
            else { _ = try await session.catalog() }
            let page = akRowMetadataPage(session)
            let window = akJourneyWindow(page, size: CGSize(width: 900, height: 520))
            defer { window.close() }
            let panelID = "fst.songs.profile-panel.fixture-pulse"
            let ids = band ? ["\(panelID).band"] : ["\(panelID).Solo_Guitar", "\(panelID).Solo_Drums"]
            try await akJourneyAwait { akRowMetadataPanelTiles(page.view).map(\.id) == ids }
            let card = try akRowMetadataCard(page)
            let panel = try akRowMetadataPanel(card)
            #expect(!panel.isHiddenOrHasHiddenAncestor)
            let nodes = akJourneyAX(card)
            let song = try #require(nodes.firstIndex { $0.id == "fst.songs.row.fixture-pulse" && $0.role == "AXButton" })
            let group = try #require(nodes.firstIndex { $0.id == panelID && $0.role == "AXGroup" })
            #expect(group > song)
            let tiles = akRowMetadataPanelTiles(card)
            #expect(tiles.map(\.id) == ids)
            #expect(tiles.allSatisfy { $0.isElement && $0.frame.width > 0 && $0.frame.height >= 44 })
            for (index, tile) in tiles.enumerated() {
                let position = try #require(nodes.firstIndex { $0.id == tile.id })
                #expect(position > group && position > song)
                if index > 0 { #expect(position > (try #require(nodes.firstIndex { $0.id == tiles[index - 1].id }))) }
            }
            if band {
                #expect(tiles.first?.name.hasPrefix("Fixture Duo, Duos band:") == true)
                #expect(tiles.first?.name.contains("Score 1,234,567") == true)
            } else {
                #expect(tiles.first?.name.hasPrefix("Lead:") == true)
                #expect(tiles.last?.name.hasPrefix("Drums:") == true)
                #expect(tiles.first?.name.contains("Score 99,800") == true && tiles.last?.name.contains("Score 88,800") == true)
            }
            #expect(akJourneyNamedControls(nodes).isEmpty)
        }
    }

    @Test func nativeRowsUseTheFirstSettingsVisibleChart() async throws {
        let session = try akRowMetadataSession(AKRowMetadataTransport())
        try await akRowMetadataSelect(session, "fixture-player-2")
        let page = akRowMetadataPage(session, visible: [.drums])
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("Drums, scored") == true }
        let node = try #require(akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
        #expect(node.name == "Fixture Pulse, Synthetic Quartet · 2026, Drums, scored")
        #expect(!node.name.contains("Lead") && !node.name.contains("Bass"))
        let other = try akRowMetadataSession(AKRowMetadataTransport())
        let change: [AnyHashable: Any] = ["instrument": Instrument.lead.rawValue]
        NotificationCenter.default.post(name: .akSongsPresetApplied, object: other, userInfo: change)
        #expect(akRowMetadataNode(page.view, node.id)?.name == node.name)
        #expect(akJourneyNamedControls(akJourneyAX(page.view)).isEmpty)
    }

    @Test(arguments: [420, 900])
    func nativeRowsKeepShopMembershipSeparateFromChartSpokenOrder(width: Int) async throws {
        var names: [String] = []
        var layouts: [CGRect] = []
        var chipFrames: [[CGRect]] = []
        for shop in [false, true] {
            let transport = try AKRowMetadataTransport(shop: shop)
            let session = try akRowMetadataSession(transport)
            try await akRowMetadataSelect(session, "fixture-player-2")
            let page = akRowMetadataPage(session)
            let window = akJourneyWindow(page, size: CGSize(width: width, height: 520))
            defer { window.close() }
            try await akJourneyAwait {
                let node = akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse")
                return node?.name.contains("Lead, full combo") == true && (!shop || node?.name.contains("Item Shop") == true)
            }
            let node = try #require(akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
            let card = try akRowMetadataCard(page)
            let detail = try #require(card.subviews.compactMap { $0 as? NSTextField }.first {
                $0.stringValue.contains("Lead, full combo")
            })
            names.append(node.name)
            layouts.append(detail.frame)
            let chips = akMetadataChips(card)
            if width < 600 {
                #expect(chips.count == 3 && chips.allSatisfy { $0.frame.width == 34 && !$0.isAccessibilityElement() })
                chipFrames.append(chips.map { CGRect(x: $0.frame.minX, y: card.bounds.height - $0.frame.maxY,
                                                      width: $0.frame.width, height: $0.frame.height) })
            } else {
                #expect(chips.isEmpty)
            }
        }
        #expect(names[0].contains("Lead, full combo, Bass, no score, Drums, scored"))
        #expect(names[1].hasPrefix(names[0]) && names[1].contains("Item Shop"))
        #expect(!names[0].contains("Item Shop"))
        #expect(layouts[0].minX == layouts[1].minX && layouts[0].minY == layouts[1].minY)
        #expect(layouts[0].height == layouts[1].height)
        if width < 600 { #expect(chipFrames[0] == chipFrames[1]) }
    }

    @Test(arguments: [420, 900])
    func nativeCatalogueDurationIsOnlyPaintedWhenSupplied(width: Int) async throws {
        var subtitles: [String] = []
        for duration in [nil, 366] as [Int?] {
            let session = try akRowMetadataSession(AKRowMetadataTransport(duration: duration))
            let page = akRowMetadataPage(session)
            let window = akJourneyWindow(page, size: CGSize(width: width, height: 520))
            defer { window.close() }
            try await akJourneyAwait { akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse") != nil }
            let card = try akRowMetadataCard(page)
            let subtitle = try #require(card.subviews.compactMap { $0 as? NSTextField }.first {
                $0.stringValue.contains("Synthetic Quartet")
            })
            subtitles.append(subtitle.stringValue)
            #expect(!subtitle.isHidden && subtitle.frame.width > 0)
            let node = try #require(akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
            #expect(node.name == "Fixture Pulse, \(subtitle.stringValue)")
            let image = try nativeHostedImage(card)
            #expect(nativeHostedContent(image).inkFraction > 0)
        }
        #expect(subtitles == ["Synthetic Quartet · 2026", "Synthetic Quartet · 2026 · 6:06"])
    }

    @Test(arguments: [420, 900])
    func nativeHistoryAndTopScoresSpeakPresentSeasonsWithoutPlaceholders(width: Int) async throws {
        let session = try akRowMetadataSession(AKRowMetadataTransport(), selected: "fixture-player-1")
        let payload = try await session.catalog()
        let song = try #require(payload.catalog.songs.first)
        let page = AKSongDetailPage(song: song, context: AKContext(model: MacAppModel(session: session, storage: nil),
                                                                   navigator: nil, visibleInstruments: [.lead]))
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 900))
        defer { window.close() }
        try await akJourneyAwait { akRowMetadataNode(page.view, "fst.song-detail.history.row.2") != nil }
        let nodes = akJourneyAX(page.view)
        for (index, expected) in [
            "\(try akRowMetadataDate(6)), current season 9, score 600,000",
            "\(try akRowMetadataDate(5)), season 8, score 500,000",
            "\(try akRowMetadataDate(4)), score 400,000",
        ].enumerated() {
            let node = try #require(nodes.first { $0.id == "fst.song-detail.history.row.\(index)" })
            #expect(node.role == "AXStaticText")
            if width >= 520 || index == 2 { #expect(node.name.hasPrefix(expected)) }
            else {
                let date = try akRowMetadataDate(6 - index)
                #expect(node.name.hasPrefix(date))
                #expect(node.name.contains("score \(((6 - index) * 100_000).formatted())"))
            }
            #expect(node.name.hasSuffix("best score") == (index == 0))
            if width >= 520 || index == 2 { #expect(node.name.contains("season") == (index < 2)) }
            let row = try #require(akRowMetadataView(page.view, node.id))
            #expect(row.bounds.height >= 44)
        }
        let top = try ["p1", "p2", "p3"].map { id in
            try #require(nodes.first { $0.id == "fst.song-detail.preview-row.Solo_Guitar.\(id)" })
        }
        #expect(top.map(\.role) == ["AXButton", "AXButton", "AXButton"])
        if width >= 520 {
            #expect(top[0].name.contains("Player One, current season 9, score 99,800"))
            #expect(top[1].name.contains("Player Two, season 8, score 98,700"))
            #expect(top[0].name.contains("season 9") && top[1].name.contains("season 8"))
        } else {
            #expect(top[0].name.contains("Player One, score 99,800"))
            #expect(top[1].name.contains("Player Two, score 98,700"))
            #expect(!top[0].name.contains("season") && !top[1].name.contains("season"))
        }
        #expect(top[2].name.contains("Player Three, score 97,600") && !top[2].name.contains("season"))
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test func nativeSelectedPlayerLoadingAndFailureNeverReadAsAnonymousSuccess() async throws {
        for mode in [AKRowMetadataTransport.ProfileMode.failed, .syncing] {
            let transport = try AKRowMetadataTransport(mode: mode)
            await transport.blockIdentity()
            let session = try akRowMetadataSession(transport, selected: "fixture-player-1")
            let page = akRowMetadataPage(session)
            let window = akJourneyWindow(page, size: CGSize(width: 900, height: 520))
            defer { window.close() }
            try await akJourneyAwait { akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("Loading Fixture Player 1's scores") == true }
            let loading = try #require(akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
            #expect(!loading.name.contains("Score 99,900") && !loading.name.contains("no score"))
            await transport.releaseIdentity()
            let target = mode == .failed ? "Player scores unavailable" : "Player scores are syncing"
            try await akJourneyAwait { akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains(target) == true }
            let terminal = try #require(akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
            #expect(!terminal.name.contains("Score 99,900") && !terminal.name.contains("no score"))
            let card = try akRowMetadataCard(page)
            let detail = try #require(card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == target })
            #expect(!detail.isHidden && detail.frame.width > 0)
            #expect(akJourneyNamedControls(akJourneyAX(page.view)).isEmpty)
        }
    }

    @Test(arguments: [600, 900, 1100])
    func nativeBandRowsDistinguishLoadingEmptyAndUnavailable(width: Int) async throws {
        for (team, expected) in [
            (HostedBandSongRowsTransport.scoredTeam, "Score 1,234,567"),
            (HostedBandSongRowsTransport.emptyTeam, ""),
            (HostedBandSongRowsTransport.unpublishedTeam, "Band scores unavailable"),
        ] {
            let transport = try AKRowMetadataTransport()
            await transport.blockIdentity()
            let session = try akRowMetadataSession(transport, band: team)
            _ = try await session.catalog()
            let page = akRowMetadataPage(session)
            let window = akJourneyWindow(page, size: CGSize(width: width + 51, height: 520))
            defer { window.close() }
            try await akJourneyAwait { akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name.contains("Loading Fixture Duo's scores") == true }
            let loading = try #require(akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
            #expect(!loading.name.contains("Score 1,234,567"))
            var host = CGFloat(width + 51)
            var card = try akRowMetadataCard(page)
            for _ in 0..<4 where abs(card.bounds.width - CGFloat(width)) >= 0.5 {
                host += CGFloat(width) - card.bounds.width
                page.preferredContentSize = CGSize(width: host, height: 520)
                window.setContentSize(page.preferredContentSize)
                page.view.frame = CGRect(origin: .zero, size: page.preferredContentSize)
                page.view.layoutSubtreeIfNeeded()
                card = try akRowMetadataCard(page)
            }
            #expect(abs(card.bounds.width - CGFloat(width)) < 1)
            let panel = try akRowMetadataPanel(card)
            #expect(panel.isHiddenOrHasHiddenAncestor && panel.subviews.isEmpty)
            #expect(akRowMetadataPanelTiles(card).isEmpty)
            await transport.releaseIdentity()
            try await akJourneyAwait {
                guard let name = akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse")?.name else { return false }
                return expected.isEmpty ? name == "Fixture Pulse, Synthetic Quartet · 2026" : name.contains(expected)
            }
            let terminal = try #require(akRowMetadataNode(page.view, "fst.songs.row.fixture-pulse"))
            #expect(!terminal.name.contains("Loading"))
            let scored = team == HostedBandSongRowsTransport.scoredTeam
            let mounted = scored && width >= 900
            #expect(panel.isHiddenOrHasHiddenAncestor == !mounted)
            #expect(panel.subviews.count == (mounted ? 1 : 0))
            let tiles = akRowMetadataPanelTiles(card)
            #expect(tiles.map(\.id) == (mounted ? ["fst.songs.profile-panel.fixture-pulse.band"] : []))
            if mounted {
                let tile = try #require(tiles.first)
                #expect(tile.name.hasPrefix("Fixture Duo, Duos band:") && tile.name.contains("Score 1,234,567"))
                #expect(tile.frame.width > 0 && tile.frame.height >= 44)
                let native = try #require(panel.subviews.first)
                let score = try #require(native.subviews.flatMap(\.subviews).compactMap { $0 as? NSTextField }.first {
                    $0.stringValue == "1,234,567"
                })
                #expect(!score.isHiddenOrHasHiddenAncestor && score.frame.width > 0)
                let image = try nativeHostedImage(native)
                #expect(nativeHostedContent(image).inkFraction > 0)
                let stars = try #require(native.subviews.first { $0.subviews.compactMap { $0 as? NSImageView }.count == 5 })
                #expect(stars.isHidden == (width == 900))
                if width == 1100 { #expect(nativeHostedStatusPixels(try nativeHostedImage(stars)).gold > 10) }
            }
            if scored { #expect(terminal.name.contains("5 gold stars") && terminal.name.contains("Score 1,234,567")) }
            if team == HostedBandSongRowsTransport.emptyTeam { #expect(!terminal.name.contains("Score") && !terminal.name.contains("unavailable")) }
            #expect(akJourneyNamedControls(akJourneyAX(page.view)).isEmpty)
        }
    }
}
#endif
