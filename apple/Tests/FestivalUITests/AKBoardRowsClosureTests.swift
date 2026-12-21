#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Native board rows

private struct AKBoardRowsTransport: HTTPTransport {
    let upstream = URLSessionHTTPTransport()

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        let full = url.path == "/api/rankings/Solo_Guitar"
        let band = url.path == "/api/rankings/bands/Band_Duets"
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if url.path == "/api/rankings/Solo_Guitar/fixture-rank-27" || url.path == "/api/player/fixture-rank-27" {
            var forwarded = request
            forwarded.url = url.deletingLastPathComponent().appendingPathComponent("fixture-player-2")
            let source = try await upstream.send(forwarded)
            guard source.status == 200, var body = try JSONSerialization.jsonObject(with: source.data) as? [String: Any] else { return source }
            body["accountId"] = "fixture-rank-27"
            body["displayName"] = "Fixture Rank 27"
            if url.path.contains("/rankings/") {
                for key in ["adjustedSkillRank", "weightedRank", "fcRateRank", "totalScoreRank", "maxScorePercentRank", "bestRank"] {
                    if body[key] != nil { body[key] = 27 }
                }
                body["avgRank"] = 27
                body["totalRankedAccounts"] = 51
            } else if var scores = body["scores"] as? [[String: Any]] {
                for index in scores.indices where scores[index]["si"] as? String == "fixture-pulse" && scores[index]["ins"] as? String == "01" {
                    scores[index]["rk"] = 27
                }
                body["scores"] = scores
            }
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body),
                              headers: source.header("X-FST-Publication-Id").map { ["X-FST-Publication-Id": $0] } ?? [:])
        }
        let result = try await upstream.send(request)
        guard result.status == 200, full || band, !query.contains(where: { $0.name == "teamKey" }),
              query.contains(where: { $0.name == "pageSize" && $0.value == "25" }),
              var body = try JSONSerialization.jsonObject(with: result.data) as? [String: Any],
              let entries = body["entries"] as? [[String: Any]], let template = entries.first else { return result }
        let rows = (0..<25).map { index -> [String: Any] in
            if entries.indices.contains(index) { return entries[index] }
            var row = template
            let rank = index + 1
            if full {
                row["accountId"] = "fixture-rank-\(rank)"
                row["displayName"] = "Fixture Rank \(rank)"
            } else {
                row["bandId"] = "fixture-band-\(rank)"
                row["teamKey"] = "fixture-team-\(rank)"
                row["teamMembers"] = ["A", "B"].map { suffix in
                    ["accountId": "fixture-band-\(rank)-\(suffix.lowercased())", "displayName": "Band \(rank) Member \(suffix)"]
                }
            }
            for key in ["adjustedSkillRank", "weightedRank", "fcRateRank", "totalScoreRank", "maxScorePercentRank", "bestRank"] {
                if row[key] != nil { row[key] = rank }
            }
            row["avgRank"] = rank
            return row
        }
        body["entries"] = rows
        body[full ? "totalAccounts" : "totalTeams"] = 51
        return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body),
                          headers: result.header("X-FST-Publication-Id").map { ["X-FST-Publication-Id": $0] } ?? [:])
    }
}

@MainActor
func akBoardRowsFixtureSession(player: String? = nil) async throws -> FestivalSession {
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: AKBoardRowsTransport())
    let storage = try #require(UserDefaults(suiteName: "fst.tests.ak-board-rows.\(UUID())"))
    let identity = try player.map { id in
        try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: id, displayName: id == "fixture-rank-27" ? "Fixture Rank 27" : "Fixture Player 1"))
    }
    let session = FestivalSession(factory: { client }, selectionStorage: storage, debugSelectedPlayer: identity)
    if identity != nil { await session.refreshSelectedPlayer() }
    return session
}

@MainActor
enum AKBoardRowsBoard: String, CaseIterable, Sendable {
    case solo, full, band, songBand

    var prefix: String {
        switch self {
        case .solo: "fst.song-leaderboard"
        case .full: "fst.full-rankings"
        case .band: "fst.band-rankings"
        case .songBand: "fst.song-band-leaderboard"
        }
    }

    var rowPrefix: String { self == .full ? "fst.rankings.row." : "\(prefix).row." }

    func rowID(_ rank: Int) -> String {
        switch self {
        case .solo: "\(rowPrefix)fixture-player-\(rank)"
        case .full: "\(rowPrefix)fixture-\(rank <= 2 ? "player" : "rank")-\(rank)"
        case .band, .songBand: "\(rowPrefix)fixture-team-\(rank)"
        }
    }

    func controller(_ session: FestivalSession, navigator: AKStateNavigator? = nil, surface: AKSurface = .page,
                    scale: CGFloat = 1) async throws -> AKRankingsPage {
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator,
                                section: .leaderboards, surface: surface)
        navigator?.context = context
        switch self {
        case .solo, .songBand:
            let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
            if self == .solo {
                return AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: false,
                    textScale: scale)
            }
            return AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue,
                page: 1, focus: nil, textScale: scale)
        case .full:
            return AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore", page: 1,
                                                focus: false, textScale: scale)
        case .band:
            return AKBandRankingsViewController(context: context, type: BandType.duets.rawValue, metric: "totalscore", page: 1,
                                                textScale: scale)
        }
    }
}

@MainActor
private func akBoardRowsTable(_ identifier: String = "fst.full-rankings.rows", width: CGFloat = 520,
                              height: CGFloat = 400, scale: CGFloat = 1, reduced: Bool = true) -> (AKRankingTable, NSScrollView, NSWindow) {
    let table = AKRankingTable(identifier: identifier, title: "Board rows", textScale: scale, reduceMotion: { reduced })
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = table
    table.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    let controller = NSViewController()
    controller.view = scroll
    let window = akJourneyWindow(controller, size: CGSize(width: width, height: height))
    scroll.layoutSubtreeIfNeeded()
    return (table, scroll, window)
}

@MainActor
private func akBoardRowsRank(_ index: Int, name: String = "Player", selected: Bool = false,
                             action: (() -> Void)? = {}) -> AKRankingRow {
    AKRankingRow(id: "board-\(index)", rank: index + 1, name: name, songs: "4 of 8 songs",
                 value: "120,000", detail: nil, selected: selected, action: action)
}

@MainActor
private func akBoardRowsScore(_ index: Int, name: String = "Player", season: Int? = 8, currentSeason: Int? = nil,
                              accuracy: Double? = 1_000_000, fullCombo: Bool = true, stars: Int? = 6) -> AKRankingRow {
    AKRankingRow.score(LeaderboardEntry(accountId: "score-\(index)", displayName: name, score: 118_633, rank: index + 1,
        localRank: nil, accuracy: accuracy, isFullCombo: fullCombo, stars: stars, season: season, difficulty: 3),
        selected: false, currentSeason: currentSeason) {}
}

@MainActor
private func akBoardRowsBand(_ index: Int, name: String, secondInstruments: [String] = ["Solo_Bass"],
                             currentSeason: Int? = nil, stars: Int = 5) throws -> AKRankingRow {
    let instruments = secondInstruments.map { "\"\($0)\"" }.joined(separator: ",")
    let data = Data("""
    {"bandId":"band-\(index)","bandType":"Band_Duets","teamKey":"team-\(index)",
     "members":[{"accountId":"member-\(index)","displayName":"\(name)","instruments":["Solo_Guitar"]},
                {"accountId":"partner-\(index)","displayName":"Partner","instruments":[\(instruments)]}],
     "score":900000,"rank":\(index + 1),"accuracy":980000,"isFullCombo":true,"stars":\(stars),"season":8,
     "difficulty":3,"percentile":0.1}
    """.utf8)
    return AKRankingRow.songBand(try JSONDecoder().decode(SongBandLeaderboardEntry.self, from: data),
                                 selected: index == 1, currentSeason: currentSeason) {}
}

@MainActor
private func akBoardRowsCell(_ table: AKRankingTable, _ row: Int) throws -> NSView {
    try #require(table.view(atColumn: 0, row: row, makeIfNecessary: true))
}

@MainActor
private func akBoardRowsFields(_ view: NSView) -> [NSTextField] { view.subviews.compactMap { $0 as? NSTextField } }

@MainActor
private func akBoardRowsColor(_ view: NSView, x: CGFloat, y: CGFloat) throws -> NSColor {
    let image = try nativeHostedImage(view)
    let bitmap = NSBitmapImageRep(cgImage: image)
    return try #require(bitmap.colorAt(x: Int(x * CGFloat(image.width) / view.bounds.width),
                                      y: Int(y * CGFloat(image.height) / view.bounds.height))?.usingColorSpace(.sRGB))
}

@MainActor
private func akBoardRowsKey(_ window: NSWindow, _ table: AKRankingTable, _ key: UInt16) throws {
    try #require(window.makeFirstResponder(table))
    let characters = switch key { case 36: "\r"; case 123: "\u{F702}"; case 124: "\u{F703}"; case 125: "\u{F701}"; default: "\u{F700}" }
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: key))
        window.sendEvent(event)
    }
}

@MainActor
private func akBoardRowsNodes(_ board: AKRankingsPage, _ kind: AKBoardRowsBoard) -> [AKJourneyAXNode] {
    board.view.layoutSubtreeIfNeeded()
    return akJourneyAX(board.view, includeSubviews: false).filter { $0.isElement && $0.id.hasPrefix(kind.rowPrefix) }
}

@MainActor
private func akBoardRowsReady(_ board: AKRankingsPage, _ kind: AKBoardRowsBoard) -> Bool {
    board.view.layoutSubtreeIfNeeded()
    guard board.table.rows.count >= 6 else { return false }
    let nodes = akBoardRowsNodes(board, kind)
    return (1...6).allSatisfy { rank in
        nodes.contains { $0.id == kind.rowID(rank) && $0.role == "AXButton" && !$0.name.isEmpty }
    }
}

@MainActor
private func akBoardRowsTop(_ view: NSView, _ root: NSView) -> CGFloat {
    root.bounds.height - view.convert(view.bounds, to: root).maxY
}

@MainActor
private func akBoardRowsRoute(_ route: AppRoute?, _ kind: AKBoardRowsBoard) -> Bool {
    guard let route else { return false }
    switch (kind, route) {
    case (.full, let .player(account, _)): return account == "fixture-player-2"
    case (.band, let .band(band, _, type, team)): return band == "fixture-band-2" && type == "Band_Duets" && team == "fixture-team-2"
    default: return false
    }
}

@MainActor
@Suite(.serialized)
struct AKBoardRowsClosureTests {
    @Test(arguments: ["fst.full-rankings.rows", "fst.song-leaderboard.rows", "fst.song-band-leaderboard.rows", "fst.band-rankings.rows"],
          [CGFloat(520), 140])
    func groupedNativeRowsAbutDrawAHairlineAndFillTheSelectedBand(identifier: String, width: CGFloat) throws {
        let (table, _, window) = akBoardRowsTable(identifier, width: width)
        defer { window.close() }
        table.setRows((0..<3).map { akBoardRowsRank($0, selected: $0 == 1) })
        table.layoutSubtreeIfNeeded()
        let cells = try (0..<3).map { try akBoardRowsCell(table, $0) }
        let frames = cells.map { $0.convert($0.bounds, to: table) }
        #expect(abs(frames[0].maxY - frames[1].minY) < 1 || abs(frames[0].minY - frames[1].maxY) < 1)
        #expect(abs(frames[1].maxY - frames[2].minY) < 1 || abs(frames[1].minY - frames[2].maxY) < 1)
        #expect(cells.allSatisfy { $0.bounds.height >= 48 && $0.accessibilityRole() == .button },
                "\(identifier), \(width): \(cells.map(\.bounds))")
        let ordinary = try akBoardRowsColor(cells[0], x: 2, y: 24)
        let selected = try akBoardRowsColor(cells[1], x: 2, y: 24)
        #expect(selected.blueComponent - selected.greenComponent > ordinary.blueComponent - ordinary.greenComponent + 0.1)
        for (x, y) in [(CGFloat(2), CGFloat(2)), (cells[1].bounds.width - 2, 2),
                       (2, cells[1].bounds.height - 2), (cells[1].bounds.width - 2, cells[1].bounds.height - 2)] {
            let corner = try akBoardRowsColor(cells[1], x: x, y: y)
            #expect(corner.blueComponent - corner.greenComponent > 0.1, "\(identifier), \(width), \(x), \(y): \(corner)")
            #expect(max(corner.redComponent, corner.greenComponent, corner.blueComponent) < 0.7,
                    "\(identifier), \(width), \(x), \(y): \(corner)")
        }
        let reference = AKCardView()
        reference.frame = NSRect(x: 0, y: 0, width: width, height: 48)
        let controller = NSViewController()
        controller.view = reference
        let referenceWindow = akJourneyWindow(controller, size: CGSize(width: width, height: 48))
        defer { referenceWindow.close() }
        let card = try akBoardRowsColor(reference, x: 2, y: 24)
        #expect(abs(card.greenComponent - ordinary.greenComponent) < 0.04)
        let seam = try akBoardRowsColor(cells[1], x: 100, y: 0.5)
        let interior = try akBoardRowsColor(cells[1], x: 100, y: 12)
        #expect(abs(seam.greenComponent - interior.greenComponent) > 0.02)
        let leadingSeam = try akBoardRowsColor(cells[1], x: 3, y: 0.5)
        let leadingInterior = try akBoardRowsColor(cells[1], x: 3, y: 12)
        #expect(abs(leadingSeam.greenComponent - leadingInterior.greenComponent) < 0.04)
        let firstTop = try akBoardRowsColor(cells[0], x: 100, y: 0.5)
        let firstInterior = try akBoardRowsColor(cells[0], x: 100, y: 12)
        #expect(abs(firstTop.greenComponent - firstInterior.greenComponent) < 0.04)
        #expect(akJourneyAX(table).filter { $0.isElement && $0.id.hasPrefix("fst.rankings.row.") }.map(\.id)
                == (0..<3).map { "fst.rankings.row.board-\($0)" })
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func waitingNativeRowsAreOutOfAXUntilTheirStartAndScrollReleasesThem(scale: CGFloat) async throws {
        let (table, scroll, window) = akBoardRowsTable("fst.test.boardrows.stagger", width: 500, height: 300,
                                                       scale: scale, reduced: false)
        defer { window.close() }
        table.wantsLayer = true
        table.setRows((0..<25).map { akBoardRowsRank($0) })
        scroll.layoutSubtreeIfNeeded()
        let cells = try (0..<5).map { try akBoardRowsCell(table, $0) }
        #expect(cells[0].isAccessibilityElement() == false && cells[3].isAccessibilityElement() == false)
        #expect(cells[4].isAccessibilityElement() == false)
        #expect(cells[4].accessibilityIdentifier() == "fst.rankings.row.board-4")
        #expect(cells[4].accessibilityRole() == .button)
        #expect(akJourneyAX(table).filter { $0.id.hasPrefix("fst.rankings.row.") && $0.isElement }.isEmpty)
        #expect(akJourneyAX(table).filter { $0.id == "fst.rankings.row.board-4" && $0.isElement }.isEmpty)
        let fade = try #require(cells[4].layer?.animation(forKey: AKNativeEntrance.key) as? CABasicAnimation)
        #expect(fade.beginTime > (cells[4].layer?.convertTime(CACurrentMediaTime(), from: nil) ?? 0))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 100))
        scroll.reflectScrolledClipView(scroll.contentView)
        #expect(cells[4].isAccessibilityElement(), "the scroll update exposes the waiting native row without another turn")
        #expect(cells[4].accessibilityLabel()?.contains("Player") == true)
        #expect(cells[4].accessibilityRole() == .button)
        #expect(cells[4].bounds.height >= 48 && cells[4].bounds.width >= 44)
        #expect(akJourneyAX(table).filter { $0.id == "fst.rankings.row.board-4" && $0.isElement }.count == 1)
        let native = try await akBoardRowsFixtureSession()
        let board = try await AKBoardRowsBoard.full.controller(native, scale: scale)
        let boardWindow = akJourneyWindow(board, size: CGSize(width: 500, height: 1200))
        defer { boardWindow.close() }
        let heading = try #require(qzNativeControl("fst.full-rankings.title", in: board.view))
        #expect(heading.isAccessibilityElement() && heading.accessibilityLabel() == "Lead Rankings")
        try await akJourneyAwait { akBoardRowsReady(board, .full) }
        let nodes = akJourneyAX(board.view)
        let title = try #require(nodes.first { $0.id == "fst.full-rankings.title" && $0.isElement })
        #expect(title.role == "AXHeading" && title.name == "Lead Rankings")
        let firstRow = try akBoardRowsCell(board.table, 0)
        #expect(akBoardRowsTop(heading, board.view) < akBoardRowsTop(firstRow, board.view))
        let index = try #require(nodes.firstIndex { $0.id == title.id })
        let first = try #require(nodes.firstIndex { $0.id == AKBoardRowsBoard.full.rowID(1) && $0.isElement })
        #expect(index < first)
    }

    @Test func nativeSongDetailHeadingAndGridReadInVisualOrder() async throws {
        let session = try await akBoardRowsFixtureSession()
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil,
                                section: .songs, visibleInstruments: [.lead, .bass])
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        let ids = ["fst.song-detail.hero-title", "fst.song-detail.intensity.heading",
                   "fst.song-detail.card-header.Solo_Guitar", "fst.song-detail.card-header.Solo_Bass"]
        try await akJourneyAwait {
            let nodes = akJourneyAX(page.view, includeSubviews: false)
            return ids.allSatisfy { id in nodes.contains { $0.id == id && $0.isElement } }
                && qzNativeControl("fst.song-detail.card.Solo_Guitar", in: page.view) != nil
                && qzNativeControl("fst.song-detail.card.Solo_Bass", in: page.view) != nil
        }
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        let indices = try ids.map { id in try #require(nodes.firstIndex { $0.id == id && $0.isElement }) }
        #expect(indices == indices.sorted(), "\(indices)")
        #expect(nodes[indices[1]].name == "Intensity" && nodes[indices[1]].role == "AXHeading")
        #expect(nodes[indices[2]].name == "Lead" && nodes[indices[3]].name == "Bass")
        let heading = try #require(qzNativeControl(ids[0], in: page.view))
        let section = try #require(qzNativeControl(ids[1], in: page.view))
        let lead = try #require(qzNativeControl("fst.song-detail.card.Solo_Guitar", in: page.view))
        let bass = try #require(qzNativeControl("fst.song-detail.card.Solo_Bass", in: page.view))
        let leadFrame = lead.convert(lead.bounds, to: page.view), bassFrame = bass.convert(bass.bounds, to: page.view)
        #expect(akBoardRowsTop(heading, page.view) < akBoardRowsTop(section, page.view))
        #expect(akBoardRowsTop(section, page.view) < akBoardRowsTop(lead, page.view))
        #expect(abs(leadFrame.maxY - bassFrame.maxY) < 1 && leadFrame.maxX < bassFrame.minX)
        #expect(leadFrame.width >= 44 && leadFrame.height >= 44 && bassFrame.width >= 44 && bassFrame.height >= 44)
        #expect(!akJourneyNamedControls(nodes).contains { $0.hasPrefix("fst.song-detail.") })
    }

    @Test func nativeScoreSeasonIsWidthGatedAndOrdinaryNamesDoNotGrowTheRow() throws {
        let long = "GingerNINZ-IN_JPN The Extremely Long Display Name Of Doom"
        for width in [CGFloat(300), 390, 520, 820] {
            let (table, _, window) = akBoardRowsTable("fst.test.boardrows.score", width: width)
            defer { window.close() }
            table.setRows([akBoardRowsScore(0, name: "Short"), akBoardRowsScore(1, name: long)])
            table.layoutSubtreeIfNeeded()
            let short = try akBoardRowsCell(table, 0), extended = try akBoardRowsCell(table, 1)
            let field = akBoardRowsFields(extended)[1]
            #expect(abs(short.bounds.height - extended.bounds.height) < 1)
            #expect(field.maximumNumberOfLines == 1 && field.lineBreakMode == .byTruncatingTail)
            #expect(field.frame.maxX <= extended.bounds.maxX)
            #expect(extended.accessibilityLabel()?.contains(long) == true)
            let season = akBoardRowsFields(extended)[4]
            #expect(season.stringValue.contains("Season 8") == (width >= 520))
            #expect(extended.subviews.contains { $0 is AKStarRating } == (width >= 768))
            #expect(extended.accessibilityLabel()?.contains("5 gold stars") == true)
        }
    }

    @Test(arguments: ["solo", "band", "history"])
    func scoreRatingsUseTheEarnedArtworkAndOneSpokenCount(surface: String) throws {
        let (table, _, window) = akBoardRowsTable("fst.test.boardratings", width: 860, height: 460)
        defer { window.close() }
        for (raw, expected, spoken) in [(6, 5, "5 gold stars"), (0, 0, ""), (1, 1, "1 star"), (5, 5, "5 stars"), (7, 5, "5 gold stars")] {
            let row: AKRankingRow
            switch surface {
            case "band": row = try akBoardRowsBand(0, name: "Band Player", stars: raw)
            case "history":
                let entry = ScoreHistoryEntry(songId: "fixture-pulse", instrument: "Solo_Guitar", newScore: 123_456,
                                              newRank: 1, stars: raw, season: 8, changedAt: "2026-02-08T00:00:00Z")
                row = .history(entry, index: 0, best: false)
            default: row = akBoardRowsScore(0, stars: raw)
            }
            table.setRows([row])
            table.layoutSubtreeIfNeeded()
            let cell = try akBoardRowsCell(table, 0)
            let labels = try #require(cell.accessibilityLabel()).components(separatedBy: ", ")
            #expect(labels.filter { $0.contains("star") } == (expected == 0 ? [] : [spoken]))
            let stops = akJourneyAX(table, includeSubviews: false).filter { $0.isElement && $0.id.hasPrefix(row.identifier) }
            #expect(stops.map(\.id) == [row.identifier])
            #expect(stops.first?.role == (surface == "history" ? "AXStaticText" : "AXButton"))
            let rating = cell.subviews.compactMap { $0 as? AKStarRating }.first
            if expected == 0 {
                #expect(rating == nil)
                continue
            }
            let strip = try #require(rating)
            let images = strip.arrangedSubviews.compactMap { $0 as? NSImageView }
            #expect(images.count == expected && strip.toolTip == spoken)
            #expect(!strip.isHiddenOrHasHiddenAncestor && cell.bounds.contains(strip.frame))
            let asset = try #require(StarRating.image(gold: raw >= 6)?.tiffRepresentation)
            for image in images {
                #expect(image.image?.tiffRepresentation == asset && !image.isAccessibilityElement())
                #expect(image.bounds.width >= 14 && image.bounds.height >= 14)
            }
            let pill = try #require(qzNativeControl(row.identifier + ".season", in: cell))
            #expect(!pill.isHidden && !strip.frame.intersects(pill.frame))
            #expect(nativeHostedContent(try nativeHostedImage(strip)).inkFraction > 0)
        }
    }

    @Test func nativeScoreBadgesSeparateCurrentSeasonAndMissingFCAccuracy() throws {
        let (table, _, window) = akBoardRowsTable("fst.song-leaderboard.rows", width: 620)
        defer { window.close() }
        table.setRows([akBoardRowsScore(0, season: 9, currentSeason: 9),
                       akBoardRowsScore(1, season: 8, currentSeason: 9),
                       akBoardRowsScore(2, season: nil, currentSeason: 9, accuracy: nil),
                       akBoardRowsScore(3, season: nil, currentSeason: 9, accuracy: 0, fullCombo: false)])
        table.layoutSubtreeIfNeeded()
        let current = try akBoardRowsCell(table, 0), older = try akBoardRowsCell(table, 1),
            missing = try akBoardRowsCell(table, 2), graded = try akBoardRowsCell(table, 3)
        let currentBadge = try #require(current.subviews.first { $0.accessibilityIdentifier() == "fst.song-leaderboard.row.score-0.season" })
        let olderBadge = try #require(older.subviews.first { $0.accessibilityIdentifier() == "fst.song-leaderboard.row.score-1.season" })
        #expect((currentBadge.subviews.first as? NSTextField)?.stringValue == "S9")
        #expect((olderBadge.subviews.first as? NSTextField)?.stringValue == "S8")
        let currentFill = try akBoardRowsColor(currentBadge, x: 12, y: 12)
        let olderFill = try akBoardRowsColor(olderBadge, x: 12, y: 12)
        #expect(currentFill.redComponent > olderFill.redComponent + 0.3)
        #expect(currentFill.greenComponent > olderFill.greenComponent + 0.3)
        #expect(current.accessibilityLabel()?.contains("Current season 9") == true)
        #expect(older.accessibilityLabel()?.contains("Season 8") == true)
        #expect(current.accessibilityLabel()?.contains("Full combo, accuracy 100%") == true)
        #expect(missing.accessibilityLabel()?.contains("Full combo; accuracy unavailable") == true)
        #expect(missing.accessibilityLabel()?.contains("FC") == false)
        #expect(akBoardRowsFields(missing)[2].stringValue == "FC")
        #expect(akBoardRowsFields(current)[2].stringValue == "100%")
        #expect(graded.accessibilityLabel()?.contains("0% accuracy") == true)
        #expect(graded.accessibilityLabel()?.contains("Full combo") == false)
        for cell in [current, missing] {
            let badge = try #require(cell.subviews.first { $0.accessibilityIdentifier().hasSuffix(".accuracy") })
            #expect(!badge.isHidden && !badge.isAccessibilityElement())
            let stroke = try akBoardRowsColor(badge, x: 8, y: 1)
            #expect(stroke.redComponent > 0.6 && stroke.greenComponent > 0.4 && stroke.blueComponent < 0.4)
        }
        let gradedBadge = try #require(graded.subviews.first { $0.accessibilityIdentifier().hasSuffix(".accuracy") })
        let tint = try akBoardRowsColor(gradedBadge, x: gradedBadge.bounds.width - 3, y: 10)
        #expect(tint.redComponent > tint.greenComponent + 0.1)
        #expect(akJourneyAX(table).filter { $0.isElement && $0.id.hasPrefix("fst.song-leaderboard.row.") }.count == 4)
        #expect(!akJourneyAX(table).contains { $0.isElement && ($0.id.hasSuffix(".season") || $0.id.hasSuffix(".accuracy")) })
    }

    @Test func nativeBandMembersKeepTheirOwnInstrumentsAndNamesOnReuse() throws {
        let (table, _, window) = akBoardRowsTable("fst.song-band-leaderboard.rows", width: 620)
        defer { window.close() }
        table.setRows([try akBoardRowsBand(0, name: "First"), try akBoardRowsBand(1, name: "Second", currentSeason: 8)])
        table.layoutSubtreeIfNeeded()
        let row = try akBoardRowsCell(table, 1)
        let prefix = "fst.song-band-leaderboard.row.team-1.member."
        let first = try #require(qzNativeControl(prefix + "member-1", in: row) as? NSTextField)
        let partner = try #require(qzNativeControl(prefix + "partner-1", in: row) as? NSTextField)
        #expect(first.stringValue == "Second" && partner.stringValue == "Partner")
        #expect(first.convert(first.bounds, to: row).midY < partner.convert(partner.bounds, to: row).midY)
        let lead = try #require(qzNativeControl(prefix + "member-1.instrument.Solo_Guitar", in: row) as? NSImageView)
        let bass = try #require(qzNativeControl(prefix + "partner-1.instrument.Solo_Bass", in: row) as? NSImageView)
        #expect(lead.image != nil && bass.image != nil && !lead.isAccessibilityElement() && !bass.isAccessibilityElement())
        #expect(row.accessibilityLabel()?.contains("Second, Lead + Partner, Bass") == true)
        #expect(row.accessibilityLabel()?.contains("Current season 8") == true)
        #expect(akBoardRowsFields(row)[1].stringValue == "Second + Partner")
        #expect(!akJourneyAX(table).contains { $0.isElement && $0.id.contains(".instrument.") })
        table.setRows([try akBoardRowsBand(0, name: "First"), try akBoardRowsBand(1, name: "Changed", secondInstruments: ["Solo_Drums"])])
        table.layoutSubtreeIfNeeded()
        let changed = try akBoardRowsCell(table, 1)
        #expect(qzNativeControl(prefix + "member-1", in: changed) === first && first.stringValue == "Changed")
        #expect(qzNativeControl(prefix + "partner-1.instrument.Solo_Drums", in: changed) === bass)
        #expect(bass.image?.tiffRepresentation == InstrumentIcon.menuPlatformImage(for: .drums, keyboard: false, side: 22)?.tiffRepresentation)
        #expect(changed.accessibilityLabel()?.contains("Changed, Lead + Partner, Drums") == true)
        table.setRows([try akBoardRowsBand(0, name: "First"), try akBoardRowsBand(1, name: "Renamed", secondInstruments: ["Solo_Drums", "Solo_Vocals"])])
        table.layoutSubtreeIfNeeded()
        let reused = try akBoardRowsCell(table, 1)
        #expect(reused.accessibilityLabel()?.contains("Renamed, Lead + Partner, Drums, Tap Vocals") == true)
        #expect(reused.accessibilityLabel()?.contains("Bass") == false)
        #expect(qzNativeControl(prefix + "partner-1.instrument.Solo_Bass", in: reused) == nil)
        for id in ["member-1.instrument.Solo_Guitar", "partner-1.instrument.Solo_Drums", "partner-1.instrument.Solo_Vocals"] {
            let image = try #require(qzNativeControl(prefix + id, in: reused) as? NSImageView)
            #expect(image.image != nil && !image.isAccessibilityElement())
        }
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func songBandMemberScoreStaysWithItsOwnNameAndCharts(scale: CGFloat) throws {
        let (table, _, window) = akBoardRowsTable("fst.song-band-leaderboard.rows", width: 380, height: 620, scale: scale)
        defer { window.close() }
        var model = try akBoardRowsBand(0, name: "Member")
        model.members = try JSONDecoder().decode([BandMember].self, from: Data("""
        [{"accountId":"a","displayName":"Member","score":123456,"instruments":["Solo_Drums","Solo_Bass"]},
         {"accountId":"b","displayName":"Partner","instruments":["Solo_Guitar"]}]
        """.utf8))
        table.setRows([model])
        table.layoutSubtreeIfNeeded()
        let row = try akBoardRowsCell(table, 0)
        let prefix = model.identifier + ".member."
        let score = try #require(qzNativeControl(prefix + "a.score", in: row) as? NSTextField)
        #expect(score.stringValue == "123,456")
        #expect(qzNativeControl(prefix + "b.score", in: row) == nil)
        let name = try #require(qzNativeControl(prefix + "a", in: row))
        let partner = try #require(qzNativeControl(prefix + "b", in: row))
        let icon = try #require(qzNativeControl(prefix + "a.instrument.Solo_Drums", in: row))
        let scoreFrame = score.convert(score.bounds, to: row)
        let iconFrame = icon.convert(icon.bounds, to: row)
        #expect(scoreFrame.width > 0 && scoreFrame.maxX <= iconFrame.minX)
        #expect(iconFrame.maxY <= partner.convert(partner.bounds, to: row).minY + 1)
        if scale > 1 { #expect(name.convert(name.bounds, to: row).maxY <= scoreFrame.minY + 1) }
        let stops = akJourneyAX(table, includeSubviews: false).filter { $0.isElement && $0.id.hasPrefix(model.identifier) }
        #expect(stops.map(\.id) == [model.identifier])
        #expect(stops.first?.name.contains("Member, Drums, Bass, score 123,456 + Partner, Lead") == true)
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func unequalSongBandRostersStayAlignedAndAccessibleThroughReflowAndReuse(scale: CGFloat) throws {
        let (table, scroll, window) = akBoardRowsTable("fst.song-band-leaderboard.rows", width: 1400, height: 950, scale: scale)
        defer { window.close() }
        let short = Data("""
        [{"accountId":"a","displayName":"Avery","score":123456,"instruments":["Solo_Guitar"]},
         {"accountId":"b","displayName":"Blair","score":234567,"instruments":["Solo_Bass"]}]
        """.utf8)
        let long = Data("""
        [{"accountId":"c","displayName":"Casey","score":345678,"instruments":["Solo_Drums"]},
         {"accountId":"d","displayName":"Devon","score":456789,"instruments":["Solo_Vocals"]},
         {"accountId":"e","displayName":"Emery","score":567890,"instruments":["Solo_Guitar"]},
         {"accountId":"f","displayName":"Finley","score":678901,"instruments":["Solo_Bass"]}]
        """.utf8)
        func row(_ index: Int, roster: Data, total: Int) throws -> AKRankingRow {
            let members = try #require(JSONSerialization.jsonObject(with: roster) as? [[String: Any]])
            let entry: [String: Any] = [
                "bandId": "band-\(index)", "bandType": "Band_Quad", "teamKey": "team-\(index)",
                "members": members, "score": total, "rank": index + 1, "accuracy": 980000,
                "isFullCombo": true, "stars": 5, "season": 8, "difficulty": 3, "percentile": 0.1
            ]
            let data = try JSONSerialization.data(withJSONObject: entry)
            return AKRankingRow.songBand(try JSONDecoder().decode(SongBandLeaderboardEntry.self, from: data), selected: false) {}
        }
        var rows = try [row(0, roster: short, total: 358023), row(1, roster: long, total: 2049258),
                        row(2, roster: short, total: 358023)]
        table.setRows(rows)

        func check(_ expected: [AKRankingRow], wide: Bool) throws -> [NSView] {
            scroll.layoutSubtreeIfNeeded()
            table.layoutSubtreeIfNeeded()
            #expect(table.numberOfColumns == (wide ? 2 : 1))
            let cells = try (0..<3).map { try akBoardRowsCell(table, $0) }
            cells.forEach { $0.layoutSubtreeIfNeeded() }
            let frames = cells.map { $0.convert($0.bounds, to: table) }
            #expect(frames.allSatisfy { $0.width >= 44 && $0.height >= 48 })
            if wide {
                #expect(frames[0].maxX < frames[1].minX)
                #expect(abs(frames[0].minY - frames[1].minY) < 1 && abs(frames[0].maxY - frames[1].maxY) < 1)
            } else {
                #expect(abs(frames[0].minX - frames[1].minX) < 1)
            }
            for index in frames.indices {
                for other in frames.indices where other > index {
                    let overlap = frames[index].insetBy(dx: 0.5, dy: 0.5).intersection(frames[other].insetBy(dx: 0.5, dy: 0.5))
                    #expect(overlap.isNull || overlap.isEmpty)
                }
            }
            var rosterExtents: [CGFloat] = []
            for index in 0..<2 {
                let cell = cells[index]
                let model = expected[index]
                var memberFrames: [NSRect] = []
                for member in model.members {
                    let prefix = "\(model.identifier).member.\(member.accountId)"
                    let name = try #require(qzNativeControl(prefix, in: cell) as? NSTextField)
                    let score = try #require(qzNativeControl(prefix + ".score", in: cell) as? NSTextField)
                    let instrument = try #require(member.instruments.first)
                    let icon = try #require(qzNativeControl(prefix + ".instrument.\(instrument)", in: cell) as? NSImageView)
                    #expect(name.stringValue == member.resolvedName && score.stringValue == member.score?.formatted())
                    #expect(icon.image != nil)
                    let views: [NSView] = [name, score, icon]
                    let parts = views.map { $0.convert($0.bounds, to: cell) }
                    #expect(parts.allSatisfy { cell.bounds.insetBy(dx: -1, dy: -1).contains($0) })
                    memberFrames.append(parts.dropFirst().reduce(parts[0]) { $0.union($1) })
                }
                for pair in zip(memberFrames, memberFrames.dropFirst()) {
                    #expect(pair.0.maxY <= pair.1.minY + 1)
                }
                let roster = try #require(cell.subviews.compactMap { $0 as? AKBandMemberLines }.first)
                rosterExtents.append(roster.fittingSize.height)
                #expect(roster.bounds.height + 1 >= roster.fittingSize.height)
                #expect(cell.accessibilityRole() == .button && cell.accessibilityLabel() == model.accessibilityLabel)
                let spoken = model.members.count == 2
                    ? "Avery, Lead, score 123,456 + Blair, Bass, score 234,567"
                    : "Casey, Drums, score 345,678 + Devon, Tap Vocals, score 456,789 + Emery, Lead, score 567,890 + Finley, Bass, score 678,901"
                #expect(cell.accessibilityLabel()?.contains(spoken) == true)
            }
            #expect(expected[0].members.count < expected[1].members.count
                    ? rosterExtents[0] < rosterExtents[1] : rosterExtents[1] < rosterExtents[0])
            let nodes = akJourneyAX(table, includeSubviews: false).filter {
                $0.isElement && $0.id.hasPrefix("fst.song-band-leaderboard.row.")
            }
            #expect(Array(nodes.prefix(2)).map(\.id) == expected.prefix(2).map(\.identifier))
            #expect(Array(nodes.prefix(2)).map(\.name) == expected.prefix(2).map(\.accessibilityLabel))
            #expect(nodes.prefix(2).allSatisfy { $0.role == "AXButton" })
            return cells
        }

        _ = try check(rows, wide: true)
        table.usesWideColumns = false
        _ = try check(rows, wide: false)
        table.usesWideColumns = true
        let beforeReuse = try check(rows, wide: true)
        rows[0] = try row(0, roster: long, total: 2049258)
        rows[1] = try row(1, roster: short, total: 358023)
        table.setRows(rows)
        let afterReuse = try check(rows, wide: true)
        #expect(afterReuse[0] === beforeReuse[0] && afterReuse[1] === beforeReuse[1])
        #expect(qzNativeControl(rows[0].identifier + ".member.a", in: afterReuse[0]) == nil)
        #expect(qzNativeControl(rows[1].identifier + ".member.f.score", in: afterReuse[1]) == nil)
        table.usesWideColumns = false
        _ = try check(rows, wide: false)
    }

    @Test(arguments: [false, true])
    func nativeRankingNameStaysOnOneLineAtOrdinaryNarrowWidth(selected: Bool) throws {
        let long = "GingerNINZ-IN_JPN The Extremely Long Display Name Of Doom"
        let (table, _, window) = akBoardRowsTable("fst.test.boardrows.ranking", width: 320)
        defer { window.close() }
        table.setRows([akBoardRowsRank(0, name: "Short", selected: selected), akBoardRowsRank(1, name: long, selected: selected)])
        table.layoutSubtreeIfNeeded()
        let short = try akBoardRowsCell(table, 0), extended = try akBoardRowsCell(table, 1)
        let field = akBoardRowsFields(extended)[1]
        #expect(abs(short.bounds.height - extended.bounds.height) < 1)
        #expect(field.maximumNumberOfLines == 1 && field.lineBreakMode == .byTruncatingTail)
        #expect(field.frame.maxX <= extended.bounds.maxX)
        #expect(extended.accessibilityLabel()?.contains(long) == true)
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func scrolledNativeRowsAreImmediatelyNamedAndNeverReplay(scale: CGFloat) throws {
        let (table, scroll, window) = akBoardRowsTable("fst.test.boardrows.scroll", width: 500, height: 250, scale: scale)
        defer { window.close() }
        table.setRows((0..<25).map { akBoardRowsRank($0) })
        scroll.layoutSubtreeIfNeeded()
        let end = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: end))
        scroll.reflectScrolledClipView(scroll.contentView)
        table.layoutSubtreeIfNeeded()
        let last = try akBoardRowsCell(table, 24)
        #expect(last.isAccessibilityElement() && last.accessibilityLabel()?.contains("25th") == true)
        #expect(last.layer?.animation(forKey: AKNativeEntrance.key) == nil)
        #expect(last.bounds.height >= 48)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        table.layoutSubtreeIfNeeded()
        let first = try akBoardRowsCell(table, 0)
        #expect(first.isAccessibilityElement() && first.accessibilityLabel()?.contains("1st") == true)
        #expect(first.layer?.animation(forKey: AKNativeEntrance.key) == nil)
    }

    @Test func nativeHistorySpeaksBestScoreAndBandSpeaksYourBand() throws {
        let data = Data("""
        [{"songId":"fixture-pulse","instrument":"Solo_Guitar","newScore":123456,"newRank":4,
          "accuracy":990000,"changedAt":"2026-02-08T00:00:00Z"}]
        """.utf8)
        let entry = try #require(JSONDecoder().decode([ScoreHistoryEntry].self, from: data).first)
        let (table, _, window) = akBoardRowsTable("fst.history.rows")
        defer { window.close() }
        table.setRows([AKRankingRow.history(entry, index: 0, best: true)])
        let cell = try akBoardRowsCell(table, 0)
        #expect(cell.accessibilityLabel()?.contains("score 123,456") == true)
        #expect(cell.accessibilityLabel()?.hasSuffix(", best score") == true)
        #expect(cell.accessibilityLabel()?.contains("Your rank") == false)
        let band = try akBoardRowsBand(1, name: "Member")
        #expect(band.accessibilityLabel.hasPrefix("Your band, 2nd"))
    }

    @Test func nativeHistoryMissingFCAccuracyIsSpokenOnceAndNonpositiveSeasonIsAbsent() throws {
        let data = Data("""
        {"songId":"fixture-pulse","instrument":"Solo_Guitar","newScore":123456,"newRank":4,
         "isFullCombo":true,"season":0,"changedAt":"2026-02-08T00:00:00Z"}
        """.utf8)
        let entry = try JSONDecoder().decode(ScoreHistoryEntry.self, from: data)
        let (table, _, window) = akBoardRowsTable("fst.history.rows", width: 620)
        defer { window.close() }
        table.setRows([AKRankingRow.history(entry, index: 0, best: true, currentSeason: 9)])
        let cell = try akBoardRowsCell(table, 0)
        #expect(cell.accessibilityLabel()?.contains("Full combo; accuracy unavailable") == true)
        #expect(cell.accessibilityLabel()?.contains("FC") == false && cell.accessibilityLabel()?.contains("Season") == false)
        #expect(akBoardRowsFields(cell)[2].stringValue == "FC")
        #expect(cell.subviews.first { $0.accessibilityIdentifier() == "fst.history.row.0.season" }?.isHidden == true)
    }

    @Test func nativeBandFittingNamesKeepTheBaselineWhileLongNamesWrap() throws {
        var heights: [CGFloat] = []
        for width in [CGFloat(420), 820] {
            let (table, _, window) = akBoardRowsTable("fst.song-band-leaderboard.rows", width: width)
            defer { window.close() }
            table.setRows([try akBoardRowsBand(0, name: "Band Member"), try akBoardRowsBand(1, name: "Band Member")])
            table.layoutSubtreeIfNeeded()
            let cells = try (0..<2).map { try akBoardRowsCell(table, $0) }
            heights.append(cells[1].bounds.height)
        }
        #expect(heights == [48, 48])
        let (table, _, window) = akBoardRowsTable("fst.song-band-leaderboard.rows", width: 420)
        defer { window.close() }
        table.setRows([try akBoardRowsBand(0, name: "Band Member"),
                       try akBoardRowsBand(1, name: "GingerNINZ-IN_JPN The Extremely Long Display Name Of Doom")])
        table.layoutSubtreeIfNeeded()
        let long = try akBoardRowsCell(table, 1)
        #expect(long.bounds.height > 48)
        #expect(akBoardRowsFields(long)[1].maximumNumberOfLines == 0)
        #expect(long.accessibilityLabel()?.contains("GingerNINZ-IN_JPN") == true)
    }

    @Test func pairedPointerActivationUsesLogicalRankAcrossReorderingAndReflow() throws {
        let (table, _, window) = akBoardRowsTable(width: 900, height: 450)
        defer { window.close() }
        var opened: [Int] = []
        let rows = (0..<5).map { index in
            akBoardRowsRank(index, name: "Player \(index)", action: { opened.append(index) })
        }
        table.setRows(rows)
        table.layoutSubtreeIfNeeded()
        func click(_ index: Int) throws {
            let frame = table.rectForRank(at: index)
            let location = table.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
            let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
            table.mouseDown(with: event)
            #expect(window.firstResponder === table && table.selectedIndex == index)
            let cell = try akBoardRowsCell(table, index)
            #expect(cell.isAccessibilitySelected() && cell.accessibilityRole() == .button)
        }
        try #require(table.numberOfColumns == 2)
        try click(3)
        #expect(opened == [3] && table.copyText == "Player 3")
        table.setRows(Array(rows.reversed()))
        table.layoutSubtreeIfNeeded()
        #expect(table.selectedIndex == 1 && table.copyText == "Player 3")
        try click(4)
        #expect(opened == [3, 0] && table.copyText == "Player 0")
        table.usesWideColumns = false
        table.layoutSubtreeIfNeeded()
        #expect(table.selectedIndex == 4 && table.copyText == "Player 0")
        table.nextSection(false)
        #expect(table.selectedIndex == 3 && table.copyText == "Player 1")
        table.nextSection(true)
        #expect(table.selectedIndex == 4 && opened == [3, 0])
        try click(1)
        #expect(opened == [3, 0, 3])
        table.usesWideColumns = true
        table.layoutSubtreeIfNeeded()
        #expect(table.numberOfColumns == 2 && table.selectedIndex == 1 && table.copyText == "Player 3")
        #expect(try akBoardRowsCell(table, 1).isAccessibilitySelected())
    }

    @Test func readerScrollCancelsPendingSelectedRankReveal() async throws {
        let (table, scroll, window) = akBoardRowsTable(width: 460, height: 260, reduced: false)
        defer { window.close() }
        table.setRows((0..<25).map { akBoardRowsRank($0, name: "Player \($0)", selected: $0 == 21) })
        scroll.layoutSubtreeIfNeeded()
        table.selectedIndex = 21
        let destination = table.rectForRank(at: 21)
        try #require(!scroll.contentView.documentVisibleRect.intersects(destination))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 145))
        scroll.reflectScrolledClipView(scroll.contentView)
        let reader = scroll.contentView.bounds.origin
        try #require(reader.y > 0)
        let wait = SelectedRowReveal.wait(staggerIndex: BoardCardEntrance.index, animates: true)
        try await Task.sleep(for: wait + .seconds(SelectedRowReveal.scrollDuration))
        #expect(scroll.contentView.bounds.origin == reader)
        #expect(!scroll.contentView.documentVisibleRect.intersects(destination))
        #expect(table.selectedIndex == 21 && table.copyText == "Player 21")
        table.scrollSelectionToVisible()
        #expect(scroll.contentView.documentVisibleRect.intersects(destination))
        #expect(try akBoardRowsCell(table, 21).isAccessibilitySelected())
    }

    @Test func wideNativeRowsKeepRankOrderLogicalSelectionAndArrowNavigation() throws {
        let (table, _, window) = akBoardRowsTable(width: 900, height: 450)
        defer { window.close() }
        var opened: [Int] = []
        table.setRows((0..<6).map { index in akBoardRowsRank(index, action: { opened.append(index) }) })
        table.layoutSubtreeIfNeeded()
        let cells = try (0..<6).map { try akBoardRowsCell(table, $0) }
        let frames = cells.map { $0.convert($0.bounds, to: table) }
        #expect(frames[0].maxX < frames[1].minX && abs(frames[0].midY - frames[1].midY) < 1)
        #expect(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= table.bounds.maxX })
        #expect(abs(frames[0].minX - (table.bounds.maxX - frames[1].maxX)) <= 1)
        #expect(frames[2].maxY < frames[0].minY || frames[2].minY > frames[0].maxY, "\(frames)")
        #expect(cells.allSatisfy { $0.accessibilityRole() == .button && $0.bounds.height >= 48 })
        #expect(akJourneyAX(table).filter { $0.isElement && $0.id.hasPrefix("fst.rankings.row.") }.map(\.id)
                == (0..<6).map { "fst.rankings.row.board-\($0)" })
        table.selectedIndex = 0
        try akBoardRowsKey(window, table, 125)
        #expect(table.selectedIndex == 2)
        try akBoardRowsKey(window, table, 124)
        #expect(table.selectedIndex == 3)
        try akBoardRowsKey(window, table, 123)
        #expect(table.selectedIndex == 2)
        try akBoardRowsKey(window, table, 126)
        #expect(table.selectedIndex == 0)
        try akBoardRowsKey(window, table, 36)
        #expect(opened == [0])
        table.usesWideColumns = false
        table.layoutSubtreeIfNeeded()
        let one = try akBoardRowsCell(table, 1)
        #expect(abs(one.frame.minX - (try akBoardRowsCell(table, 0)).frame.minX) < 1)
    }

    @Test func wideNativeRowsKeepReadingOrderAndTargetsAtAccessibilityScale() throws {
        let (table, _, window) = akBoardRowsTable(width: 900, height: 450, scale: 1.75)
        defer { window.close() }
        table.setRows((0..<6).map { akBoardRowsRank($0) })
        table.layoutSubtreeIfNeeded()
        let cells = try (0..<6).map { try akBoardRowsCell(table, $0) }
        let frames = cells.map { $0.convert($0.bounds, to: table) }
        #expect(frames[0].maxX < frames[1].minX && abs(frames[0].midY - frames[1].midY) < 1)
        for cell in cells {
            #expect(cell.bounds.height >= 48 && cell.accessibilityRole() == .button)
            let fields = akBoardRowsFields(cell).filter { !$0.isHidden && !$0.stringValue.isEmpty }
            let name = try #require(fields.first { $0.stringValue == "Player" })
            #expect(try #require(name.font).pointSize >= NSFont.preferredFont(forTextStyle: .body).pointSize * 1.75)
            #expect(fields.allSatisfy { cell.bounds.contains($0.alignmentRect(forFrame: $0.frame)) })
        }
        #expect(akJourneyAX(table).filter { $0.isElement && $0.id.hasPrefix("fst.rankings.row.") }.map(\.id)
                == (0..<6).map { "fst.rankings.row.board-\($0)" })
    }

    @Test(arguments: AKBoardRowsBoard.allCases, [CGFloat(1), 1.75])
    func realBoardsKeepWideNamedTargetsAndTheSameSingleColumnSequence(kind: AKBoardRowsBoard, scale: CGFloat) async throws {
        let identity = kind == .songBand ? "fixture-player-1" : kind == .band ? nil : "fixture-rank-27"
        let session = try await akBoardRowsFixtureSession(player: identity)
        let board = try await kind.controller(session, scale: scale)
        // At large text the song heading can consume half the viewport. Scroll the
        // ranks into view before checking the visible accessibility sequence.
        let size = kind == .songBand && scale > 1 ? CGSize(width: 1440, height: 1100)
            : CGSize(width: 900, height: scale > 1 ? 850 : 650)
        let window = akJourneyWindow(board, size: size)
        defer { window.close() }
        try await akJourneyAwait { board.table.rows.count >= 6 && (identity == nil ||
            qzNativeControl("\(kind.prefix).spotlight-footer", in: board.view) != nil) }
        board.view.layoutSubtreeIfNeeded()
        board.table.scrollToVisible(board.table.rectForRank(at: 0).union(board.table.rectForRank(at: 5)))
        try #require(board.table.visibleRect.intersects(board.table.rectForRank(at: 5)),
                     "\(kind): visible \(board.table.visibleRect), sixth \(board.table.rectForRank(at: 5))")
        try await akJourneyAwait { akBoardRowsReady(board, kind) }
        let rows = try (0..<6).map { try akBoardRowsCell(board.table, $0) }
        let frames = rows.map { $0.convert($0.bounds, to: board.view) }
        #expect(board.table.tableColumns.count == 2)
        #expect(abs(frames[0].midY - frames[1].midY) < 1 && frames[0].maxX < frames[1].minX)
        for left in stride(from: 0, to: frames.count, by: 2) {
            #expect(abs(frames[left].minY - frames[left + 1].minY) < 1)
            #expect(abs(frames[left].maxY - frames[left + 1].maxY) < 1)
        }
        #expect(abs(frames[0].minX - frames[2].minX) < 1 && frames[2].maxY < frames[0].minY)
        #expect(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= board.view.bounds.maxX })
        for (index, frame) in frames.enumerated() {
            #expect(frame.width >= 44 && frame.height >= 44)
            #expect(rows[index].accessibilityRole() == .button && rows[index].accessibilityLabel()?.isEmpty == false)
            for other in frames[(index + 1)...] {
                let overlap = frame.insetBy(dx: 0.5, dy: 0.5).intersection(other.insetBy(dx: 0.5, dy: 0.5))
                #expect(overlap.isNull || overlap.isEmpty, "\(kind): \(frame) overlaps \(other)")
            }
        }
        if scale > 1 {
            let name = try #require(akBoardRowsFields(rows[0]).first { $0.stringValue == board.table.rows[0].name })
            #expect(try #require(name.font).pointSize >= NSFont.preferredFont(forTextStyle: .body).pointSize * scale)
        }
        let wide = akBoardRowsNodes(board, kind)
        #expect(Array(wide.prefix(6)).map(\.id) == (1...6).map(kind.rowID))
        #expect(wide.prefix(6).allSatisfy { $0.isElement && $0.role == "AXButton" && !$0.name.isEmpty && !$0.name.contains("fst.") })
        let last = try #require(wide.firstIndex { $0.id == kind.rowID(6) })
        let chrome = akJourneyAX(board.view, includeSubviews: false).filter { $0.isElement && $0.id.hasPrefix("\(kind.prefix).page-") }
        #expect(chrome.map(\.id) == ["first", "previous", "info", "next", "last"].map { "\(kind.prefix).page-\($0)" })
        let nodes = akJourneyAX(board.view, includeSubviews: false)
        let lastIndex = try #require(nodes.firstIndex { $0.id == kind.rowID(6) && $0.isElement })
        let page = try #require(nodes.firstIndex { $0.id == "\(kind.prefix).page-info" && $0.isElement })
        #expect(lastIndex < page)
        let allRows = nodes.indices.filter { nodes[$0].isElement && nodes[$0].id.hasPrefix(kind.rowPrefix) }
        #expect(allRows.allSatisfy { $0 < page })
        if identity != nil {
            let footer = try #require(nodes.firstIndex { $0.id == "\(kind.prefix).spotlight-footer" && $0.isElement })
            #expect(lastIndex < footer && footer < page)
        }
        #expect(last < wide.count)
        let single = try await kind.controller(session, surface: .trailingPane, scale: scale)
        let singleWindow = akJourneyWindow(single, size: CGSize(width: 900, height: kind == .songBand && scale > 1 ? 1800 : 1200))
        defer { singleWindow.close() }
        try await akJourneyAwait { single.table.rows.count >= 6 }
        single.view.layoutSubtreeIfNeeded()
        single.table.scrollToVisible(single.table.rectForRank(at: 0).union(single.table.rectForRank(at: 5)))
        try await akJourneyAwait { akBoardRowsReady(single, kind) }
        #expect(single.table.tableColumns.count == 1)
        let first = try akBoardRowsCell(single.table, 0), second = try akBoardRowsCell(single.table, 1)
        #expect(abs(first.frame.minX - second.frame.minX) < 1)
        #expect(akBoardRowsTop(second, single.view) >= akBoardRowsTop(first, single.view) + first.bounds.height - 1)
        let singleNodes = akBoardRowsNodes(single, kind)
        #expect(singleNodes.prefix(6).map { "\($0.id)|\($0.role)|\($0.name)" } == wide.prefix(6).map { "\($0.id)|\($0.role)|\($0.name)" })
    }

    @Test(arguments: [AKBoardRowsBoard.full, .band])
    func realFullAndBandBoardsNavigateTheGridAndRouteReturn(kind: AKBoardRowsBoard) async throws {
        let session = try await akBoardRowsFixtureSession()
        let navigator = AKStateNavigator()
        let board = try await kind.controller(session, navigator: navigator)
        let window = akJourneyWindow(board, size: CGSize(width: 900, height: 650))
        defer { window.close() }
        try await akJourneyAwait { akBoardRowsReady(board, kind) }
        #expect(board.table.tableColumns.count == 2)
        board.table.selectedIndex = 0
        try akBoardRowsKey(window, board.table, 125)
        #expect(board.table.selectedIndex == 2)
        try akBoardRowsKey(window, board.table, 124)
        #expect(board.table.selectedIndex == 3)
        try akBoardRowsKey(window, board.table, 123)
        #expect(board.table.selectedIndex == 2)
        try akBoardRowsKey(window, board.table, 126)
        #expect(board.table.selectedIndex == 0)
        try akBoardRowsKey(window, board.table, 124)
        #expect(board.table.selectedIndex == 1)
        #expect(akBoardRowsNodes(board, kind).filter(\.selected).map(\.id) == [kind.rowID(2)])
        try akBoardRowsKey(window, board.table, 36)
        #expect(navigator.pushed.count == 1 && akBoardRowsRoute(navigator.pushed.first, kind))
        board.context.surface = .trailingPane
        board.view.needsLayout = true
        board.view.layoutSubtreeIfNeeded()
        #expect(board.table.tableColumns.count == 1)
        board.table.selectedIndex = nil
        try akBoardRowsKey(window, board.table, 125)
        try akBoardRowsKey(window, board.table, 125)
        #expect(board.table.selectedIndex == 1)
        #expect(akBoardRowsNodes(board, kind).filter(\.selected).map(\.id) == [kind.rowID(2)])
    }

    @Test func wideNativeRowsRejectTheGutterAndAnOddTrailingIndex() throws {
        let (table, _, window) = akBoardRowsTable(width: 900, height: 450)
        defer { window.close() }
        table.setRows((0..<3).map { index in
            var row = akBoardRowsRank(index)
            row.contextMenu = .player(accountId: "board-\(index)", displayName: "Player \(index)")
            return row
        })
        table.layoutSubtreeIfNeeded()
        #expect(table.numberOfRows == 2)
        #expect(table.menu(for: 0) != nil && table.menu(for: 1) != nil)
        let right = try #require(table.tableColumns.last)
        #expect(table.tableView(table, viewFor: right, row: -1) == nil)
        #expect(table.tableView(table, viewFor: right, row: 1) == nil)
        #expect(table.view(atColumn: 0, row: 3, makeIfNecessary: true) == nil)
        let frame = table.rectForRank(at: 0)
        let point = NSPoint(x: frame.maxX + WideColumns.spacing / 2, y: frame.midY)
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: table.convert(point, to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1))
        #expect(table.menu(for: event) == nil)
        table.selectedIndex = 2
        #expect(table.selectedIndex == 2)
        table.selectedIndex = nil
        #expect(table.selectedIndex == nil)
    }

    @Test func realFocusedBoardsKeepTheNativeEntranceAndNamedSelection() async throws {
        let session = try await akJourneySession(player: true)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)
        let boards: [AKRankingsPage] = [
            AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore", page: 1, focus: true),
            AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: true,
                                            reduceMotion: { false }),
            AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue, page: 1,
                focus: SongBandRowFocus(bandId: "fixture-band-1", bandType: BandType.duets.rawValue, teamKey: "fixture-team-1"),
                reduceMotion: { false }),
        ]
        for (index, board) in boards.enumerated() {
            let window = akJourneyWindow(board, size: CGSize(width: 520, height: 650))
            defer { window.close() }
            board.table.wantsLayer = true
            let clock = try #require(board.table.layer)
            clock.timeOffset = clock.convertTime(CACurrentMediaTime(), from: nil)
            clock.speed = 0
            try await akJourneyAwait {
                guard board.table.rows.contains(where: { $0.selected }), let selected = board.table.selectedIndex else { return false }
                return board.table.view(atColumn: 0, row: selected, makeIfNecessary: true)?.isAccessibilityElement() == true
            }
            let selected = try #require(board.table.selectedIndex)
            let row = try akBoardRowsCell(board.table, selected)
            #expect(row.accessibilityLabel()?.contains(index == 2 ? "Your band" : "Your rank") == true)
            #expect(row.isAccessibilitySelected())
            #expect(row.accessibilityRole() == .button)
            if index > 0 || !AKLayout.reduceMotion {
                let fade = try #require(row.layer?.animation(forKey: AKNativeEntrance.key) as? CABasicAnimation)
                #expect(fade.keyPath == "opacity" && fade.duration == FestivalFadeIn.duration)
            }
        }
    }
}
#endif
