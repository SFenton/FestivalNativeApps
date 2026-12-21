#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Board closure fixtures

@MainActor
private final class AKPagerBackdrop: NSView {
    let color = NSColor(srgbRed: 0.85, green: 0.3, blue: 0.2, alpha: 1)

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        dirtyRect.fill()
    }
}

/// Records requests and exposes the fixture's totals; opt-in long charts reuse its populated Lead rows.
private actor AKBoardsClosureTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private let populatedLongCharts: Bool
    private var requests: [String: [String]] = [:]

    init(populatedLongCharts: Bool = false) { self.populatedLongCharts = populatedLongCharts }

    func metrics(_ path: String) -> [String] { requests[path, default: []] }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        let path = url.path
        let metric = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "rankBy" }?.value ?? ""
        requests[path, default: []].append(metric)
        let populatedChart = populatedLongCharts && (path.hasSuffix("Solo_PeripheralVocals") || path.hasSuffix("Solo_PeripheralCymbals"))
        var forwarded = request
        if populatedChart {
            var components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            components.path = "/api/leaderboard/fixture-pulse/Solo_Guitar"
            forwarded.url = try #require(components.url)
        }
        let response = try await upstream.send(forwarded)
        guard response.status == 200, path.hasPrefix("/api/leaderboard/fixture-pulse"),
              var body = try JSONSerialization.jsonObject(with: response.data) as? [String: Any] else { return response }
        if populatedChart {
            body["instrument"] = url.lastPathComponent
            body["showLeaderboardEntryTotals"] = true
            body["totalEntries"] = 26
        } else if path.hasSuffix("Band_Trios") || path.hasSuffix("Solo_Guitar") {
            body["showLeaderboardEntryTotals"] = true
            if path.hasSuffix("Band_Trios") { body["totalEntries"] = 0 }
            if path.hasSuffix("Solo_Guitar") { body["totalEntries"] = 51 }
        }
        if populatedChart || path.hasSuffix("Band_Trios") || path.hasSuffix("Solo_Guitar") {
            let publication = response.header("X-FST-Publication-Id")
            return HTTPResult(status: response.status, data: try JSONSerialization.data(withJSONObject: body),
                              headers: publication.map { ["X-FST-Publication-Id": $0] } ?? [:])
        }
        return response
    }
}

@MainActor
private func akBoardsClosureContext(_ transport: AKBoardsClosureTransport, defaults: UserDefaults? = nil,
                                    navigator: (any AKNavigating)? = nil, surface: AKSurface = .page) async throws -> AKContext {
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: transport)
    let storage = try #require(UserDefaults(suiteName: "fst.tests.ak-boards-closure.\(UUID())"))
    let session = FestivalSession(factory: { client }, selectionStorage: storage)
    return AKContext(model: MacAppModel(session: session, storage: defaults), navigator: navigator, section: .songs, surface: surface)
}

@MainActor
private func akBoardsClosureHeading(_ board: AKRankingsPage, _ id: String) throws -> NSTextField {
    func fields(_ view: NSView) -> [NSTextField] {
        let own = (view as? NSTextField).map { [$0] } ?? []
        return own + view.subviews.flatMap(fields)
    }
    return try #require(fields(board.view).first { $0.accessibilityIdentifier() == id })
}

/// Verifies a realized first row below the heading, inside the native scroll clip and AX tree.
@MainActor
private func akBoardsClosureRowBelow(_ board: AKRankingsPage, _ heading: NSView, prefix: String) throws {
    let row = try #require(board.table.view(atColumn: 0, row: 0, makeIfNecessary: true))
    let headingFrame = heading.convert(heading.bounds, to: board.view)
    let rowFrame = row.convert(row.bounds, to: board.view)
    #expect(!headingFrame.isEmpty && !rowFrame.isEmpty)
    #expect(headingFrame.minY >= rowFrame.maxY)
    let document = try #require(board.scroll.documentView)
    #expect(board.scroll.contentView.documentVisibleRect.intersects(row.convert(row.bounds, to: document)))
    #expect(akJourneyAX(board.view).contains { $0.id.hasPrefix("\(prefix).row.") && $0.isElement && $0.role == "AXButton" })
}

/// Waits for realization and the native AX entrance without changing its motion schedule.
@MainActor
func akBoardRowReady(_ table: AKRankingTable, _ index: Int) -> Bool {
    guard table.rows.indices.contains(index),
          let row = table.view(atColumn: 0, row: index, makeIfNecessary: true) else { return false }
    return row.isAccessibilityElement() && row.accessibilityRole() == .button
}

@MainActor
private func akBoardsClosureMetrics(_ transport: AKBoardsClosureTransport, _ path: String, _ value: String) async throws {
    var budget = NativeHostedPollBudget(.seconds(12))
    while await transport.metrics(path).contains(value) == false, !budget.isExhausted {
        try await budget.sleep(for: .milliseconds(40))
    }
    #expect(await transport.metrics(path).contains(value))
}

@MainActor
private func akBoardsClosureLastMetric(_ transport: AKBoardsClosureTransport, _ path: String, _ value: String) async throws {
    var budget = NativeHostedPollBudget(.seconds(12))
    while await transport.metrics(path).last != value, !budget.isExhausted {
        try await budget.sleep(for: .milliseconds(40))
    }
    #expect(await transport.metrics(path).last == value)
}

@MainActor
private func akBoardsClosureTable(width: CGFloat, scale: CGFloat = 1) -> (AKRankingTable, NSWindow) {
    let table = AKRankingTable(identifier: "fst.song-leaderboard.rows", title: "Board rows", textScale: scale, reduceMotion: { true })
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 520))
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = table
    table.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    let controller = NSViewController()
    controller.view = scroll
    let window = akJourneyWindow(controller, size: CGSize(width: width, height: 520))
    scroll.layoutSubtreeIfNeeded()
    return (table, window)
}

@MainActor
private func akBoardsClosureScore(_ index: Int, season: Int?, current: Int? = nil) -> AKRankingRow {
    AKRankingRow.score(LeaderboardEntry(accountId: "score-\(index)", displayName: "Player \(index)", score: 123_456, rank: index + 1,
        localRank: nil, accuracy: 1_000_000, isFullCombo: true, stars: 5, season: season, difficulty: 3),
        selected: false, currentSeason: current) {}
}

// MARK: - Native board closure

@MainActor
@Suite(.serialized)
struct AKBoardsClosureTests {
    @Test(arguments: [CGFloat(1), 1.5, 2])
    func seasonBadgesKeepMinimumSemiboldScaledGeometryAndOneAccessibleRow(scale: CGFloat) throws {
        let (table, window) = akBoardsClosureTable(width: 620, scale: scale)
        defer { window.close() }
        table.setRows([akBoardsClosureScore(0, season: 9, current: 9), akBoardsClosureScore(1, season: 8, current: 9),
                       akBoardsClosureScore(2, season: nil, current: 9)])
        table.layoutSubtreeIfNeeded()
        let base = NSFont.preferredFont(forTextStyle: .body).pointSize * scale
        let expected = NSFont.systemFont(ofSize: base, weight: .semibold)
        var previous: CGRect?
        for index in 0..<3 {
            let cell = try #require(table.view(atColumn: 0, row: index, makeIfNecessary: true))
            let badge = try #require(qzNativeControl("fst.song-leaderboard.row.score-\(index).season", in: cell))
            let label = try #require(badge.subviews.first as? NSTextField)
            let fields = cell.subviews.compactMap { $0 as? NSTextField }
            let score = try #require(fields.first { $0.stringValue == "123,456" })
            let name = try #require(fields.first { $0.stringValue == "Player \(index)" })
            #expect(cell.isAccessibilityElement() && cell.accessibilityRole() == .button)
            #expect(!badge.isAccessibilityElement() && !label.isAccessibilityElement())
            if index == 2 {
                #expect(badge.isHidden && cell.accessibilityLabel()?.contains("season") == false)
                continue
            }
            #expect(!badge.isHidden && badge.bounds.width >= 48 && badge.bounds.height >= 24 * scale)
            #expect(label.font == expected && label.maximumNumberOfLines == 1 && label.lineBreakMode == .byClipping)
            #expect(label.stringValue == (scale > 1 ? "Season \(index == 0 ? 9 : 8)" : "S\(index == 0 ? 9 : 8)"))
            let text = (label.stringValue as NSString).size(withAttributes: [.font: expected])
            #expect(badge.bounds.width >= ceil(text.width) + 12)
            #expect(label.frame.minX >= 6 && label.frame.maxX <= badge.bounds.maxX - 6)
            #expect(label.frame.minY >= 0 && label.frame.maxY <= badge.bounds.height)
            #expect(cell.bounds.contains(badge.frame) && !badge.frame.intersects(score.frame) && !badge.frame.intersects(name.frame))
            #expect(cell.accessibilityLabel()?.contains(index == 0 ? "Current season 9" : "Season 8") == true)
            if let previous { #expect(abs(previous.minX - badge.frame.minX) <= 1 && previous.width == badge.frame.width) }
            previous = badge.frame
        }
        let nodes = akJourneyAX(table).filter { $0.isElement && $0.id.hasPrefix("fst.song-leaderboard.row.") }
        #expect(nodes.map(\.id) == ["fst.song-leaderboard.row.score-0", "fst.song-leaderboard.row.score-1", "fst.song-leaderboard.row.score-2"])
        #expect(!nodes.contains { $0.id.hasSuffix(".season") })
    }

    @Test func seasonBadgesUseEightPointCornersAndShareWidestPinnedSeasonWithoutOverlappingStarsOrScore() throws {
        let (table, window) = akBoardsClosureTable(width: 900)
        defer { window.close() }
        table.setRows([akBoardsClosureScore(0, season: 9, current: 9), akBoardsClosureScore(1, season: 8, current: 9)])
        table.layoutSubtreeIfNeeded()
        let row = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let badge = try #require(qzNativeControl("fst.song-leaderboard.row.score-0.season", in: row))
        let bitmap = NSBitmapImageRep(cgImage: try nativeHostedImage(badge))
        let xScale = CGFloat(bitmap.pixelsWide) / badge.bounds.width
        let yScale = CGFloat(bitmap.pixelsHigh) / badge.bounds.height
        let corner = try #require(bitmap.colorAt(x: Int(4 * xScale), y: Int(3 * yScale))?.usingColorSpace(.sRGB))
        let fill = try #require(bitmap.colorAt(x: Int(10 * xScale), y: Int(12 * yScale))?.usingColorSpace(.sRGB))
        #expect(fill.redComponent > corner.redComponent + 0.3 && fill.greenComponent > corner.greenComponent + 0.3)
        #expect(badge.bounds.width == 48 && badge.bounds.height == 24)

        let button = NSButton()
        button.frame = NSRect(x: 0, y: 0, width: 900, height: 48)
        table.pin(akBoardsClosureScore(3, season: 123_456, current: 123_456), in: button)
        table.layoutSubtreeIfNeeded()
        for index in 0..<2 {
            let cell = try #require(table.view(atColumn: 0, row: index, makeIfNecessary: true))
            let pill = try #require(qzNativeControl("fst.song-leaderboard.row.score-\(index).season", in: cell))
            let stars = try #require(cell.subviews.first { $0 is AKStarRating })
            let score = try #require(cell.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "123,456" })
            #expect(pill.bounds.width > 48 && pill.frame.minX >= stars.frame.maxX)
            #expect(!pill.frame.intersects(stars.frame) && !pill.frame.intersects(score.frame))
            #expect(cell.bounds.contains(pill.frame))
        }
    }

    @Test func standaloneSongHeadersOpenTheCurrentSongFromArtTextKeyboardAndAccessibility() async throws {
        let (session, _) = try akArtworkEquivalenceSession()
        let raw = "/__fixture__/art/pulse.png"
        try await akArtworkEquivalenceSeed(session, raw: raw)
        _ = try await session.preparedArtwork(raw: raw, maxPixels: ArtworkTile.decodedEdge(for: 80), allowNetwork: false)
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Pulse","artist":"Fixture Artist","albumArt":"\(raw)"}
        """.utf8))
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator)
        navigator.context = context
        let pages: [(AKRankingsPage, String, String)] = [
            (AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: false),
             "fst.song-leaderboard.header", "Lead"),
            (AKSongBandLeaderboardViewController(context: context, song: song, type: "Band_Trios", page: 1, focus: nil),
             "fst.song-band-leaderboard.header", "Trios"),
            (AKPlayerHistoryViewController(context: context, song: song, instrument: .lead),
             "fst.history.header", "Lead · Score History"),
        ]
        for (page, id, board) in pages {
            let window = akJourneyWindow(page, size: CGSize(width: 420, height: 660))
            defer { window.close() }
            let header = try #require(qzNativeControl(id, in: page.view) as? AKSongBoardHeader)
            let nodes = akJourneyAX(page.view, includeSubviews: false).filter { $0.id == id }
            #expect(nodes.count == 1 && nodes.first?.role == "AXHeading")
            #expect(nodes.first?.name == song.title && nodes.first?.value == "\(song.artist) · \(board)")
            #expect(!header.artwork.isAccessibilityElement())
            #expect(try akMountedArtwork(#require(header.artwork.layer)) != nil)
            #expect(header.artwork.bounds.height >= 44 && header.artwork.bounds.width == header.artwork.bounds.height)
            _ = try akJourneyBitmap(window, name: "header-\(id)")
            for view in [header.artwork, header.songTitle, header.artist, header.boardLine] as [NSView] {
                let frame = view.convert(view.alignmentRect(forFrame: view.bounds), to: header.superview)
                #expect(!frame.isEmpty && header.frame.contains(frame))
                #expect(header.hitTest(NSPoint(x: frame.midX, y: frame.midY)) === header)
            }
            navigator.pushed.removeAll()
            #expect(header.accessibilityPerformPress())
            let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: window.windowNumber, context: nil, characters: "\r",
                                                   charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            header.keyDown(with: key)
            #expect(navigator.pushed == [.songDetail(song), .songDetail(song)])
        }
    }

    @Test func songBoardSplitUsesAUniqueChartHeadingAndStandaloneNamesTheSongOnce() async throws {
        let transport = AKBoardsClosureTransport(populatedLongCharts: true)
        let context = try await akBoardsClosureContext(transport)
        let song = try spotlightFixtureSong()
        let solo = AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: false)
        let standalone = akJourneyWindow(solo, size: CGSize(width: 700, height: 650))
        defer { standalone.close() }
        let heading = try #require(qzNativeControl("fst.song-leaderboard.header", in: solo.view) as? AKSongBoardHeader)
        #expect(heading.accessibilityLabel() == "Fixture Pulse")
        #expect(heading.accessibilityRoleDescription() == "heading")
        #expect(akJourneyAX(solo.view).filter { $0.id == "fst.song-leaderboard.header" }.count == 1)
        #expect(akJourneyAX(solo.view).filter { $0.isElement && $0.name == "Fixture Pulse" }.count == 1)
        #expect(akJourneyAX(solo.view).contains { $0.value.hasPrefix("Fixture Artist · Lead") && $0.role == "AXHeading" })
        let caption = heading.boardLine
        let line = try #require(caption.superview)
        let icon = try #require(line.subviews.first as? NSImageView)
        #expect(icon.image != nil && icon.imageScaling == .scaleProportionallyUpOrDown)
        #expect(line.subviews.first === icon && line.subviews.contains { $0 === caption })
        let iconFrame = icon.convert(icon.bounds, to: line)
        let captionFrame = caption.alignmentRect(forFrame: caption.frame)
        #expect(iconFrame.width > 0 && iconFrame.height == iconFrame.width)
        #expect(abs(iconFrame.width - (caption.font?.pointSize ?? 0)) <= 1)
        #expect(abs(captionFrame.minX - iconFrame.maxX - 6) <= 1)
        #expect(abs(iconFrame.midY - captionFrame.midY) <= 1)
        #expect(!icon.isAccessibilityElement() && icon.cell?.isAccessibilityElement() != true)
        #expect(!akJourneyAX(heading).contains { $0.role == "AXImage" })
        #expect(nativeHostedContent(try nativeHostedImage(icon)).nonBackgroundFraction > 0)

        let splitContext = try await akBoardsClosureContext(transport, surface: .trailingPane)
        let standard = AKSongLeaderboardViewController(context: splitContext, song: song, instrument: .proCymbals, page: 1, focus: false)
        let standardWindow = akJourneyWindow(standard, size: CGSize(width: 360, height: 650))
        defer { standardWindow.close() }
        try await akJourneyAwait { akBoardRowReady(standard.table, 0) }
        let standardHeading = try akBoardsClosureHeading(standard, "fst.song-leaderboard.board-title")
        let short = AKSongLeaderboardViewController(context: splitContext, song: song, instrument: .lead, page: 1, focus: false, textScale: 2)
        let shortWindow = akJourneyWindow(short, size: CGSize(width: 360, height: 650))
        defer { shortWindow.close() }
        try await akJourneyAwait { akBoardRowReady(short.table, 0) }
        let shortHeading = try akBoardsClosureHeading(short, "fst.song-leaderboard.board-title")
        let split = AKSongLeaderboardViewController(context: splitContext, song: song, instrument: .proCymbals, page: 1, focus: false, textScale: 2)
        let splitWindow = akJourneyWindow(split, size: CGSize(width: 360, height: 650))
        defer { splitWindow.close() }
        try await akJourneyAwait { akBoardRowReady(split.table, 0) }
        let splitHeading = try akBoardsClosureHeading(split, "fst.song-leaderboard.board-title")
        #expect(splitHeading.stringValue == "Pro Drums + Cymbals")
        #expect(splitHeading.accessibilityLabel() == "Pro Drums + Cymbals, 26 entries")
        #expect(splitHeading.accessibilityLabel() == standardHeading.accessibilityLabel())
        #expect(splitHeading.maximumNumberOfLines == 0)
        #expect(splitHeading.bounds.width < 360 && splitHeading.bounds.height > standardHeading.bounds.height * 1.3)
        #expect(splitHeading.bounds.height > shortHeading.bounds.height * 1.3)
        let titleFrame = splitHeading.convert(splitHeading.bounds, to: split.view)
        #expect(titleFrame.minX >= 0 && titleFrame.maxX <= 360 && titleFrame.minY >= 0 && titleFrame.maxY <= 650)
        try akBoardsClosureRowBelow(split, splitHeading, prefix: "fst.song-leaderboard")
        #expect(nativeHostedContent(try akJourneyBitmap(splitWindow, name: "split-long-chart")).inkFraction > 0)
        #expect(akJourneyAX(split.view).filter { $0.id == "fst.song-leaderboard.board-title" }.count == 1)
        #expect(!akJourneyAX(split.view).contains { $0.name.contains("Fixture Pulse") })
        #expect(!akJourneyAX(split.view).contains { $0.role == "AXImage" })
    }

    @Test func splitSoloHeadingsNameEachChartBeforeItsPositiveServiceTotal() async throws {
        let transport = AKBoardsClosureTransport(populatedLongCharts: true)
        let context = try await akBoardsClosureContext(transport, surface: .trailingPane)
        for (instrument, total) in [(Instrument.lead, 51), (.karaoke, 26), (.proCymbals, 26)] {
            let board = AKSongLeaderboardViewController(context: context, song: try spotlightFixtureSong(),
                                                        instrument: instrument, page: 1, focus: false)
            let window = akJourneyWindow(board, size: CGSize(width: 520, height: 650))
            defer { window.close() }
            try await akJourneyAwait { akBoardRowReady(board.table, 0) }
            let heading = try akBoardsClosureHeading(board, "fst.song-leaderboard.board-title")
            let nodes = akJourneyAX(board.view)
            let title = try #require(nodes.first { $0.id == "fst.song-leaderboard.board-title" })
            #expect(heading.stringValue == instrument.label)
            #expect(title.role == "AXHeading" && title.name == "\(instrument.label), \(total) entries")
            #expect(nodes.filter { $0.id == title.id }.count == 1)
            #expect(nodes.filter { $0.isElement && $0.role == "AXHeading" && $0.name.contains(instrument.label) }.count == 1)
            #expect(!nodes.contains { $0.id == "fst.song-leaderboard.header" || $0.name.contains("Fixture Pulse")
                || $0.name.contains("Fixture Artist") || ($0.isElement && $0.role == "AXImage") })
        }
    }

    @Test func bandBoardSplitUsesBandSizeAndOmitsTheZeroTotalForTheCurrentBoard() async throws {
        let transport = AKBoardsClosureTransport()
        let context = try await akBoardsClosureContext(transport, surface: .trailingPane)
        let board = AKSongBandLeaderboardViewController(context: context, song: try spotlightFixtureSong(),
                                                        type: "Band_Trios", page: 1, focus: nil)
        let window = akJourneyWindow(board, size: CGSize(width: 360, height: 650))
        defer { window.close() }
        try await akJourneyAwait { qzNativeControl("fst.song-band-leaderboard.empty", in: board.view) != nil }
        let heading = try akBoardsClosureHeading(board, "fst.song-band-leaderboard.board-title")
        #expect(heading.stringValue == "Trios")
        #expect(heading.accessibilityLabel() == "Trios")
        #expect(!akJourneyAX(board.view).contains { $0.name.contains("0 entries") || $0.value.contains("0 entries") })
        #expect(akJourneyAX(board.view).filter { $0.id == "fst.song-band-leaderboard.board-title" }.count == 1)
        #expect(!akJourneyAX(board.view).contains { $0.name.contains("Fixture Pulse") || $0.role == "AXImage" })
    }

    @Test func populatedBandSplitNamesTheBandSizeAndServiceTotalWithoutRepeatingTheSong() async throws {
        let context = try await akBoardsClosureContext(AKBoardsClosureTransport())
        let song = try spotlightFixtureSong()
        let stack = AKSectionStack(section: .songs, context: context)
        let window = akJourneyWindow(stack, size: CGSize(width: 1100, height: 760))
        defer { window.close() }
        context.model.navigation.paths[.songs] = [.songDetail(song), .songBandLeaderboard(song, bandType: BandType.duets.rawValue)]
        stack.apply(width: 1100)
        let board = try #require(stack.top as? AKSongBandLeaderboardViewController)
        #expect(stack.columnViews.leading != nil && stack.columnViews.trailing === board.view)
        try await akJourneyAwait { akBoardRowReady(board.table, 0) }
        let heading = try akBoardsClosureHeading(board, "fst.song-band-leaderboard.board-title")
        let nodes = akJourneyAX(board.view)
        let title = try #require(nodes.first { $0.id == "fst.song-band-leaderboard.board-title" })
        #expect(heading.stringValue == "Duos" && title.role == "AXHeading" && title.name == "Duos, 29 entries")
        #expect(nodes.filter { $0.id == title.id }.count == 1)
        #expect(!nodes.contains { $0.id == "fst.song-band-leaderboard.header" || $0.name.contains("Fixture Pulse")
            || $0.name.contains("Fixture Artist") || ($0.isElement && $0.role == "AXImage") })
        #expect(board.table.rows.count == 25 && board.table.rows.first?.rank == 1)
        try akBoardsClosureRowBelow(board, heading, prefix: "fst.song-band-leaderboard")
    }

    @Test func sectionStackSuppressesOnlyTheTrailingSongHeaderAndRestoresItWhenPushed() async throws {
        let context = try await akBoardsClosureContext(AKBoardsClosureTransport())
        let song = try spotlightFixtureSong()
        let stack = AKSectionStack(section: .songs, context: context)
        let window = akJourneyWindow(stack, size: CGSize(width: 1100, height: 760))
        defer { window.close() }
        context.model.navigation.paths[.songs] = [.songDetail(song), .songLeaderboard(song, .lead, 1)]
        stack.apply(width: 1100)
        let board = try #require(stack.top as? AKSongLeaderboardViewController)
        try await akJourneyAwait { qzNativeControl("fst.song-leaderboard.board-title", in: board.view) != nil }
        #expect(stack.columnViews.leading != nil && stack.columnViews.trailing === board.view)
        let heading = try akBoardsClosureHeading(board, "fst.song-leaderboard.board-title")
        #expect(heading.stringValue == "Lead")
        #expect(!akJourneyAX(board.view).contains { $0.name.contains("Fixture Pulse") })

        stack.apply(width: 500)
        try await akJourneyAwait {
            stack.view.layoutSubtreeIfNeeded()
            return qzNativeControl("fst.song-leaderboard.header", in: board.view) is AKSongBoardHeader
        }
        #expect(stack.columnViews.trailing == nil)
        let action = try #require(qzNativeControl("fst.song-leaderboard.header", in: board.view) as? AKSongBoardHeader)
        #expect(action.accessibilityLabel() == "Fixture Pulse")
        #expect(akJourneyAX(board.view).contains { $0.value.hasPrefix("Fixture Artist · Lead") && $0.role == "AXHeading" })
        stack.apply(width: 1100)
        try await akJourneyAwait { qzNativeControl("fst.song-leaderboard.board-title", in: board.view) != nil }
        #expect(stack.top === board)
        #expect(action.window == nil && !action.accessibilityPerformPress())
    }

    @Test func onlyTheTrailingRootBorrowsSongIdentityEvenWhenTheVisiblePagesStayTheSame() async throws {
        let navigator = AKStateNavigator()
        let context = try await akBoardsClosureContext(AKBoardsClosureTransport(), navigator: navigator)
        navigator.context = context
        let song = try spotlightFixtureSong()
        let stack = AKSectionStack(section: .songs, context: context)
        let window = akJourneyWindow(stack, size: CGSize(width: 1100, height: 760))
        defer { window.close() }
        let solo = AppRoute.songLeaderboard(song, .lead, 1)
        let history = AppRoute.playerHistory(song, .lead)
        let band = AppRoute.songBandLeaderboard(song, bandType: BandType.duets.rawValue)
        for (route, prefix) in [(history, "fst.history"), (solo, "fst.song-leaderboard"), (band, "fst.song-band-leaderboard")] {
            let root = [AppRoute.songDetail(song), route]
            context.model.navigation.paths[.songs] = root
            stack.apply(width: 1100)
            let page = try #require(stack.top as? AKRankingsPage)
            page.view.layoutSubtreeIfNeeded()
            let title = try akBoardsClosureHeading(page, "\(prefix).board-title")
            #expect(qzNativeControl("\(prefix).header", in: page.view) == nil)
            if route == history {
                #expect(title.stringValue == "Lead" && page.title == "Lead")
                let subtitle = try #require(title.superview?.superview?.subviews.compactMap { $0 as? NSTextField }
                    .first { $0.stringValue == "Score History" })
                let top = title.convert(title.bounds, to: page.view)
                let bottom = subtitle.convert(subtitle.bounds, to: page.view)
                #expect(top.minY >= bottom.maxY && !bottom.isEmpty)
                #expect(!subtitle.isAccessibilityElement())
                _ = try akJourneyBitmap(window, name: "history-root-split")
            }
            context.model.navigation.paths[.songs] = [.songDetail(song), route == history ? solo : history, route]
            stack.apply(width: 1100)
            page.view.layoutSubtreeIfNeeded()
            #expect(stack.top === page && stack.hasDetailPane)
            let header = try #require(qzNativeControl("\(prefix).header", in: page.view) as? AKSongBoardHeader)
            #expect(header.accessibilityLabel() == song.title && page.title == song.title)
            #expect(qzNativeControl("\(prefix).board-title", in: page.view) == nil)
            navigator.pushed.removeAll()
            #expect(header.accessibilityPerformPress())
            #expect(navigator.pushed == [.songDetail(song)])
            context.model.navigation.paths[.songs] = root
            stack.apply(width: 1100)
            page.view.layoutSubtreeIfNeeded()
            #expect(qzNativeControl("\(prefix).board-title", in: page.view) === title)
            #expect(header.window == nil && !header.accessibilityPerformPress())
        }
    }

    @Test func standaloneLongSongTitleUsesThePageWidthAndWrapsAtLargeText() async throws {
        let context = try await akBoardsClosureContext(AKBoardsClosureTransport())
        let title = "A very long fixture title that must remain readable across the native song board without clipping its ending"
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"\(title)","artist":"Fixture Artist","year":2026}
        """.utf8))
        let short = try spotlightFixtureSong()
        for scale: CGFloat in [1, 2] {
            let standard = AKSongLeaderboardViewController(context: context, song: short, instrument: .lead, page: 1, focus: false, textScale: scale)
            let standardWindow = akJourneyWindow(standard, size: CGSize(width: 700, height: 650))
            defer { standardWindow.close() }
            let standardHeading = try #require(qzNativeControl("fst.song-leaderboard.header", in: standard.view) as? AKSongBoardHeader)
            let board = AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: false, textScale: scale)
            let window = akJourneyWindow(board, size: CGSize(width: 700, height: 650))
            defer { window.close() }
            let action = try #require(qzNativeControl("fst.song-leaderboard.header", in: board.view) as? AKSongBoardHeader)
            let heading = action.songTitle
            let textWidth = heading.alignmentRect(forFrame: heading.frame).width
            #expect(abs(textWidth + action.artwork.bounds.width + 12 - action.bounds.width) <= 1,
                    "title \(heading.frame), art \(action.artwork.frame), header \(action.bounds)")
            #expect(heading.maximumNumberOfLines == (scale == 1 ? 1 : 0))
            #expect(heading.font == standardHeading.songTitle.font)
            if scale == 1 {
                #expect(abs(heading.bounds.height - standardHeading.songTitle.bounds.height) <= 1)
            } else {
                #expect(heading.bounds.height > standardHeading.songTitle.bounds.height * 1.3)
                #expect(action.bounds.height > standardHeading.bounds.height * 1.3)
                #expect(nativeHostedContent(try akJourneyBitmap(window, name: "standalone-wrapped-title")).inkFraction > 0)
            }
            let group = try #require(heading.marquee)
            group.active = { _ in true }
            group.reduceMotion = { false }
            group.refresh()
            let track = heading.layer?.sublayers?.first { $0.animation(forKey: AKSongHeaderField.animationKey) != nil }
            #expect((track != nil) == (scale == 1))
            #expect(action.accessibilityLabel() == title)
            #expect(akJourneyAX(board.view).contains { $0.value.hasPrefix("Fixture Artist · Lead") && $0.role == "AXHeading" })
        }
    }

    @Test func bandBoardLongSongAndArtistWrapAtLargeTextAndKeepRowsReachable() async throws {
        let context = try await akBoardsClosureContext(AKBoardsClosureTransport())
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"A very long fixture song title that must remain fully readable across the native band board",
         "artist":"A very long fixture artist name that must remain readable beneath the native band board song title"}
        """.utf8))
        for scale: CGFloat in [1, 2] {
            let board = AKSongBandLeaderboardViewController(context: context, song: song, type: "Band_Duets",
                                                            page: 1, focus: nil, textScale: scale)
            let window = akJourneyWindow(board, size: CGSize(width: 500, height: 700))
            defer { window.close() }
            try await akJourneyAwait { akBoardRowReady(board.table, 0) }
            let header = try #require(qzNativeControl("fst.song-band-leaderboard.header", in: board.view) as? AKSongBoardHeader)
            let title = try #require(akJourneyAX(board.view).first { $0.id == "fst.song-band-leaderboard.header" })
            #expect(title.role == "AXHeading" && title.name == song.title)
            #expect(title.value == "\(song.artist) · Duos · 29 entries")
            #expect(header.songTitle.maximumNumberOfLines == (scale == 1 ? 1 : 0))
            #expect(header.artist.maximumNumberOfLines == (scale == 1 ? 1 : 0))
            #expect(header.artist.bounds.width == header.songTitle.bounds.width)
            if scale == 2 {
                #expect(header.songTitle.bounds.height > (header.songTitle.font?.pointSize ?? 0) * 1.3)
                #expect(header.artist.bounds.height > (header.artist.font?.pointSize ?? 0) * 1.3)
            }
            #expect(header.boardLine.superview?.subviews.compactMap { $0 as? NSImageView }.isEmpty == true)
            try akBoardsClosureRowBelow(board, header, prefix: "fst.song-band-leaderboard")
            #expect(nativeHostedContent(try akJourneyBitmap(window, name: "band-long-\(Int(scale))")).inkFraction > 0)
        }
    }

    @Test func bandAndHistoryHeadingsShareMarqueeAndSpeakTheUncutTitle() async throws {
        let context = try await akBoardsClosureContext(AKBoardsClosureTransport())
        let title = String(repeating: "Fixture Pulse and Orbit ", count: 6)
        let song = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"\(title)","artist":"Fixture Artist"}
        """.utf8))
        let pages: [(AKRankingsPage, String)] = [
            (AKSongBandLeaderboardViewController(context: context, song: song, type: "Band_Trios", page: 1, focus: nil),
             "fst.song-band-leaderboard.header"),
            (AKPlayerHistoryViewController(context: context, song: song, instrument: .lead), "fst.history.header"),
        ]
        for (page, id) in pages {
            let window = akJourneyWindow(page, size: CGSize(width: 500, height: 680))
            defer { window.close() }
            let action = try #require(qzNativeControl(id, in: page.view) as? AKSongBoardHeader)
            let heading = action.songTitle
            let group = try #require(heading.marquee)
            group.active = { _ in true }
            group.reduceMotion = { false }
            group.refresh()
            #expect(heading.bounds.width > 340 && heading.bounds.width == action.artist.bounds.width,
                    "\(id): title \(heading.frame), art \(action.artwork.frame), header \(action.bounds)")
            #expect(heading.layer?.sublayers?.contains { $0.animation(forKey: AKSongHeaderField.animationKey) != nil } == true)
            #expect(akJourneyAX(page.view).filter { $0.id == id && $0.name == title }.count == 1)
        }
    }

    @Test func splitChartHeadingPrecedesRealRowsAndPagerUnderBothMotionModes() async throws {
        let transport = AKBoardsClosureTransport()
        let context = try await akBoardsClosureContext(transport, surface: .trailingPane)
        for reduced in [false, true] {
            let board = AKSongLeaderboardViewController(context: context, song: try spotlightFixtureSong(),
                                                        instrument: .lead, page: 1, focus: false, reduceMotion: { reduced })
            let window = akJourneyWindow(board, size: CGSize(width: 430, height: 700))
            defer { window.close() }
            try await akJourneyAwait {
                !board.table.rows.isEmpty && !board.pager.isHidden
                    && akJourneyAX(board.view).contains { $0.id.hasPrefix("fst.song-leaderboard.row.") }
            }
            let nodes = akJourneyAX(board.view)
            let heading = try #require(nodes.firstIndex { $0.id == "fst.song-leaderboard.board-title" })
            let row = try #require(nodes.firstIndex { $0.id.hasPrefix("fst.song-leaderboard.row.") })
            let pager = try #require(nodes.firstIndex { $0.id == "fst.song-leaderboard.page-info" })
            #expect(heading < row && row < pager)
            #expect(nodes[heading].name == "Lead, 51 entries")
        }
    }

    @Test func fullAndBandBoardsFollowTheIsolatedLiveExperimentalGate() async throws {
        let transport = AKBoardsClosureTransport()
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.ak-boards-closure.gate.\(UUID())"))
        let context = try await akBoardsClosureContext(transport, defaults: defaults)
        let full = AKFullRankingsViewController(context: context, instrument: .lead, metric: "weighted", page: 1, focus: false, defaults: defaults)
        let band = AKBandRankingsViewController(context: context, type: "Band_Duets", metric: "fcrate", page: 1, defaults: defaults)
        let fullWindow = akJourneyWindow(full, size: CGSize(width: 700, height: 650))
        let bandWindow = akJourneyWindow(band, size: CGSize(width: 700, height: 650))
        defer { fullWindow.close(); bandWindow.close() }
        try await akJourneyAwait { !full.table.rows.isEmpty && !band.table.rows.isEmpty }
        #expect(full.pageMenus.rankBy?.selected == "totalscore")
        #expect(band.pageMenus.rankBy?.selected == "totalscore")
        #expect(full.pageMenus.rankBy?.options.contains { $0.id == "maxscore" } == false)
        #expect(band.pageMenus.rankBy?.options.contains { $0.id == "maxscore" } == false)
        let rankBy = "fst.rankings.rank-by-menu"
        #expect(!full.toolbarActions.contains { $0.identifier.rawValue == rankBy })
        #expect(!band.toolbarActions.contains { $0.identifier.rawValue == rankBy })

        defaults.set(true, forKey: ExperimentalRanks.storageKey)
        try await akJourneyAwait { full.pageMenus.rankBy?.selected == "weighted" && band.pageMenus.rankBy?.selected == "fcrate" }
        #expect(full.pageMenus.rankBy?.options.contains { $0.id == "maxscore" } == true)
        #expect(band.pageMenus.rankBy?.options.contains { $0.id == "maxscore" } == false)
        #expect(full.toolbarActions.filter { $0.identifier.rawValue == rankBy }.map(\.title) == ["Rank By"])
        #expect(band.toolbarActions.filter { $0.identifier.rawValue == rankBy }.map(\.title) == ["Rank By"])
        #expect(full.toolbarActions.first { $0.identifier.rawValue == rankBy }?.isEnabled == true)
        #expect(band.toolbarActions.first { $0.identifier.rawValue == rankBy }?.isEnabled == true)
        #expect(full.pageMenus.rankBy?.options.map(\.id) == ["totalscore", "adjusted", "weighted", "fcrate", "maxscore"])
        #expect(band.pageMenus.rankBy?.options.map(\.id) == ["totalscore", "adjusted", "weighted", "fcrate"])
        full.pageMenus.rankBy?.select("maxscore")
        band.pageMenus.rankBy?.select("fcrate")
        try await akBoardsClosureMetrics(transport, "/api/rankings/Solo_Guitar", "maxscore")
        try await akBoardsClosureMetrics(transport, "/api/rankings/bands/Band_Duets", "fcrate")
        defaults.set(false, forKey: ExperimentalRanks.storageKey)
        try await akJourneyAwait { full.pageMenus.rankBy?.selected == "totalscore" && band.pageMenus.rankBy?.selected == "totalscore" }
        #expect(!full.toolbarActions.contains { $0.identifier.rawValue == rankBy })
        #expect(!band.toolbarActions.contains { $0.identifier.rawValue == rankBy })
        try await akBoardsClosureLastMetric(transport, "/api/rankings/Solo_Guitar", "totalscore")
        try await akBoardsClosureLastMetric(transport, "/api/rankings/bands/Band_Duets", "totalscore")
    }

    @Test func pagerActionsUseTheSharedCardAndKeepTheirNativeTargets() throws {
        let pager = AKRankingsPager()
        pager.show(RankingsPagerState(page: 2, totalPages: 4), prefix: "fst.full-rankings")
        let host = NSViewController()
        host.view = pager
        let window = akJourneyWindow(host, size: CGSize(width: 400, height: 70))
        defer { window.close() }
        for action in ["first", "previous", "next", "last"] {
            let button = try #require(qzNativeControl("fst.full-rankings.page-\(action)", in: pager) as? NSButton)
            let card = try #require(button.superview as? AKCardView)
            #expect(button.bounds.width >= 44 && button.bounds.height >= 44)
            #expect(button.alignmentRect(forFrame: button.frame) == card.bounds)
            #expect(button.frame == card.bounds)
            #expect(button.isEnabled)
            #expect(akJourneyAX(pager).contains { $0.id == "fst.full-rankings.page-\(action)" && $0.role == "AXButton" })
        }
        let badge = try #require(qzNativeControl("fst.full-rankings.page-info", in: pager))
        #expect(badge.superview is AKCardView)
    }

    @Test(arguments: AKRankingsEquivalenceSurface.allCases)
    func pagerAccessibilityFramesMatchEveryDrawnCardOnAllEdges(surface: AKRankingsEquivalenceSurface) throws {
        let host = NSViewController()
        let canvas = AKPagerBackdrop(frame: CGRect(x: 0, y: 0, width: 402, height: 140))
        host.view = canvas
        let pager = AKRankingsPager()
        pager.show(RankingsPagerState(page: 2, totalPages: 4), prefix: "fst.full-rankings")
        host.view.addSubview(pager)
        NSLayoutConstraint.activate([
            pager.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            pager.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            pager.bottomAnchor.constraint(equalTo: host.view.bottomAnchor, constant: -20),
            pager.heightAnchor.constraint(equalToConstant: 60),
        ])
        let window = akJourneyWindow(host, size: CGSize(width: 402, height: 140))
        defer { window.close() }
        let suffixes = ["first", "previous", "info", "next", "last"]
        let cards = try suffixes.map { suffix in
            let control = try #require(qzNativeControl("fst.full-rankings.page-\(suffix)", in: pager))
            let card = try #require(control.superview as? AKCardView)
            card.surfaceSettings = { surface.settings }
            return (suffix, control, card)
        }
        host.view.layoutSubtreeIfNeeded()
        let bitmap = NSBitmapImageRep(cgImage: try akJourneyBitmap(window, name: "pager-cards-\(surface.rawValue)"))
        let xScale = CGFloat(bitmap.pixelsWide) / host.view.bounds.width
        let yScale = CGFloat(bitmap.pixelsHigh) / host.view.bounds.height
        // Sample the painted reference through the same display profile as the pager.
        let backdrop = try #require(bitmap.colorAt(x: Int(8 * xScale), y: Int(8 * yScale))?.usingColorSpace(.sRGB))
        #expect(backdrop.alphaComponent == 1 && backdrop.redComponent > 0.75 && backdrop.greenComponent < 0.5)
        func distance(_ point: CGPoint) throws -> CGFloat {
            let pixel = try #require(bitmap.colorAt(x: Int(point.x * xScale), y: Int(point.y * yScale))?.usingColorSpace(.sRGB))
            return max(abs(pixel.redComponent - backdrop.redComponent), abs(pixel.greenComponent - backdrop.greenComponent),
                       abs(pixel.blueComponent - backdrop.blueComponent))
        }
        var previous: CGRect?
        for (suffix, control, card) in cards {
            let frame = try #require(nativeHostedAccessibilityFrame(of: control, in: host.view))
            let drawn = akRankingsEquivalenceFrame(card, in: host.view)
            #expect(frame.width >= 44 && frame.height >= 44, "\(surface) \(suffix): \(frame)")
            #expect(abs(frame.minX - drawn.minX) <= 1 && abs(frame.maxX - drawn.maxX) <= 1
                    && abs(frame.minY - drawn.minY) <= 1 && abs(frame.maxY - drawn.maxY) <= 1,
                    "\(surface) \(suffix): AX \(frame), card \(drawn)")
            let inside = [
                CGPoint(x: frame.minX + 2, y: frame.midY), CGPoint(x: frame.maxX - 2, y: frame.midY),
                CGPoint(x: frame.midX, y: frame.minY + 2), CGPoint(x: frame.midX, y: frame.maxY - 2),
            ]
            let outside = [
                CGPoint(x: frame.minX - 2.5, y: frame.midY), CGPoint(x: frame.maxX + 2.5, y: frame.midY),
                CGPoint(x: frame.midX, y: frame.minY - 2.5), CGPoint(x: frame.midX, y: frame.maxY + 2.5),
            ]
            for point in inside { #expect(try distance(point) > 0.09, "\(surface) \(suffix) outside at \(point)") }
            for point in outside { #expect(try distance(point) < 0.09, "\(surface) \(suffix) reaches \(point)") }
            if let previous {
                #expect(frame.minX - previous.maxX >= 8)
                let gap = CGPoint(x: (previous.maxX + frame.minX) / 2, y: frame.midY)
                #expect(try distance(gap) < 0.09, "\(surface) \(suffix) gap \(gap)")
            }
            previous = frame
        }
    }

    @Test func wideFullBoardPairsRowsButAnExplicitSplitKeepsOneColumn() async throws {
        let transport = AKBoardsClosureTransport()
        let context = try await akBoardsClosureContext(transport)
        let wide = AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let split = AKFullRankingsViewController(context: context.with(surface: .trailingPane),
                                                 instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let size = CGSize(width: 1000, height: 700)
        let wideWindow = akJourneyWindow(wide, size: size)
        let splitWindow = akJourneyWindow(split, size: size)
        defer { wideWindow.close(); splitWindow.close() }
        try await akJourneyAwait {
            wide.table.rows.count == 3 && wide.table.tableColumns.count == 2 && (0..<3).allSatisfy { akBoardRowReady(wide.table, $0) }
                && split.table.rows.count == 3 && split.table.tableColumns.count == 1 && (0..<3).allSatisfy { akBoardRowReady(split.table, $0) }
        }
        let pair = try (0..<3).map { try #require(wide.table.view(atColumn: 0, row: $0, makeIfNecessary: true)) }
        let frames = pair.map { $0.convert($0.bounds, to: wide.table) }
        #expect(frames[0].maxX < frames[1].minX && abs(frames[0].midY - frames[1].midY) < 1)
        #expect(frames[2].minY != frames[0].minY && abs(frames[2].minX - frames[0].minX) < 1)
        let single = try (0..<3).map { try #require(split.table.view(atColumn: 0, row: $0, makeIfNecessary: true)) }
        #expect(single.allSatisfy { abs($0.frame.minX - single[0].frame.minX) < 1 })
        #expect(akJourneyAX(wide.view).filter { $0.id.hasPrefix("fst.rankings.row.") && $0.isElement }.count == 3)
        #expect(akJourneyAX(split.view).filter { $0.id.hasPrefix("fst.rankings.row.") && $0.isElement }.count == 3)
    }

    @Test func pinnedFooterUsesAnOpaqueBackingOnlyWhenRequested() async throws {
        let context = try await akBoardsClosureContext(AKBoardsClosureTransport())
        let board = AKRankingsPage(context: context, identifier: "fst.full-rankings.rows", title: "Lead Rankings")
        let window = akJourneyWindow(board, size: CGSize(width: 700, height: 650))
        defer { window.close() }
        let row = AKRankingRow(id: "fixture", rank: 3, name: "Fixture Player", songs: nil, value: "123", detail: nil, selected: true) {}
        board.setFooter(row, identifier: "fst.full-rankings.spotlight-footer")
        let button = try #require(qzNativeControl("fst.full-rankings.spotlight-footer", in: board.view) as? NSButton)
        board.footerSurfaceSettings = { (false, false, false, false) }
        button.layoutSubtreeIfNeeded()
        let standard = try nativeHostedImage(button)
        board.footerSurfaceSettings = { (false, false, true, false) }
        button.layoutSubtreeIfNeeded()
        let opaque = try nativeHostedImage(button)
        #expect(standard.width == opaque.width && standard.height == opaque.height)
        #expect(standard.width > 0 && opaque.width > 0)
        let standardColor = try #require(NSBitmapImageRep(cgImage: standard).colorAt(x: 10, y: 10))
        let opaqueColor = try #require(NSBitmapImageRep(cgImage: opaque).colorAt(x: 10, y: 10))
        #expect(standardColor != opaqueColor)
    }

    @Test func oversizedFooterReparentsOnResizeWithoutReplacingFocusSelectionOrPager() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, surface: .trailingPane)
        let board = AKRankingsPage(context: context, identifier: "fst.full-rankings.rows", title: "Lead Rankings", textScale: 2)
        let window = akJourneyWindow(board, size: CGSize(width: 402, height: 900))
        defer { window.close() }
        board.table.setRows((1...25).map { (index: Int) in
            AKRankingRow(id: "fixture-\(index)", rank: index, name: "Fixture \(index)", songs: "20 songs",
                         value: "100,000", detail: nil, selected: false) {}
        })
        var actions = 0
        let row = AKRankingRow(id: "selected", rank: 29,
                               name: "A deliberately long fixture name for the selected player that wraps over several lines",
                               songs: "20 songs", value: "100,000", detail: "A deliberately long detail that wraps too",
                               selected: true) {}
        board.setFooter(row, identifier: "fst.full-rankings.spotlight-footer", label: "Your rank, 29th. Open your statistics.") { actions += 1 }
        board.setPager(RankingsPagerState(page: 2, totalPages: 4)) { _ in }
        board.pager.show(RankingsPagerState(page: 2, totalPages: 4), prefix: "fst.full-rankings")
        board.view.layoutSubtreeIfNeeded()
        let button = try #require(qzNativeControl("fst.full-rankings.spotlight-footer", in: board.view) as? NSButton)
        let pager = try #require(qzNativeControl("fst.full-rankings.page-info", in: board.view))
        #expect(button.superview === board.pager.superview)
        #expect(SelectedRowPinning.pins(isAccessibilitySize: true, rowHeight: button.fittingSize.height, boardHeight: 900))
        board.table.selectedIndex = 2
        board.scroll.contentView.scroll(to: NSPoint(x: 0, y: 150))
        board.scroll.reflectScrolledClipView(board.scroll.contentView)
        board.view.layoutSubtreeIfNeeded()
        let origin = board.scroll.contentView.bounds.origin
        func resize(_ width: CGFloat, _ height: CGFloat) {
            board.preferredContentSize = NSSize(width: width, height: height)
            window.setContentSize(board.preferredContentSize)
            window.layoutIfNeeded()
            board.view.layoutSubtreeIfNeeded()
            #expect(board.view.bounds.size == board.preferredContentSize)
        }
        resize(340, 320)
        #expect(button.superview === board.stack && button.superview !== board.pager.superview,
                "board \(board.view.bounds), row \(board.table.rowHeight), footer \(button.fittingSize)")
        #expect(!SelectedRowPinning.pins(isAccessibilitySize: true, rowHeight: button.fittingSize.height, boardHeight: 320))
        #expect(board.table.selectedIndex == 2 && board.scroll.contentView.bounds.origin == origin,
                "before \(origin), after \(board.scroll.contentView.bounds.origin)")
        #expect(board.scroll.hasPinnedControls() && !board.pager.isHidden)
        #expect(qzNativeControl("fst.full-rankings.page-info", in: board.view) === pager)
        #expect(pager.accessibilityValue() as? String == "2 of 4")
        try #require(window.makeFirstResponder(button))
        let enter = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        window.sendEvent(enter)
        #expect(actions == 1 && window.firstResponder === button)
        resize(402, 900)
        #expect(button.superview === board.pager.superview && window.firstResponder === button)
        #expect(board.table.selectedIndex == 2 && qzNativeControl("fst.full-rankings.page-info", in: board.view) === pager)
        #expect(button.accessibilityLabel() == "Your rank, 29th. Open your statistics.")
        try akJourneyPress(button)
        #expect(actions == 2)
        resize(340, 320)
        #expect(button.superview === board.stack && window.firstResponder === button)
        #expect(qzNativeControl("fst.full-rankings.spotlight-footer", in: board.view) === button)
        #expect(akJourneyAX(board.view).filter { $0.id == "fst.full-rankings.spotlight-footer" }.count == 1)
        board.setFooter(nil, identifier: "fst.full-rankings.spotlight-footer")
        board.view.layoutSubtreeIfNeeded()
        #expect(qzNativeControl("fst.full-rankings.spotlight-footer", in: board.view) == nil)
        #expect(qzNativeControl("fst.full-rankings.page-info", in: board.view) === pager)
    }

    @Test func regularTextKeepsEvenAnOversizedRowPinned() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)
        let board = AKRankingsPage(context: context, identifier: "fst.full-rankings.rows", title: "Lead Rankings")
        let window = akJourneyWindow(board, size: CGSize(width: 340, height: 100))
        defer { window.close() }
        let row = AKRankingRow(id: "fixture", rank: 3, name: "A regular size fixture row", songs: nil,
                               value: "123", detail: nil, selected: true) {}
        board.setFooter(row, identifier: "fst.full-rankings.spotlight-footer")
        board.view.layoutSubtreeIfNeeded()
        let button = try #require(qzNativeControl("fst.full-rankings.spotlight-footer", in: board.view) as? NSButton)
        #expect(button.fittingSize.height > board.view.bounds.height / 3)
        #expect(button.superview === board.pager.superview && !board.stack.arrangedSubviews.contains { $0 === button })
        #expect(board.scroll.hasPinnedControls())
    }

    @Test func boardMaskTracksScrollAndSettingsWithoutMaskingTheScrollerOrPinnedControls() throws {
        let session = FestivalSession(factory: { throw URLError(.unsupportedURL) })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, surface: .trailingPane)
        let board = AKRankingsPage(context: context, identifier: "fst.full-rankings.rows", title: "Lead Rankings")
        let window = akJourneyWindow(board, size: CGSize(width: 420, height: 650))
        defer { window.close() }
        board.table.setRows((1...25).map { (index: Int) in
            AKRankingRow(id: "fixture-\(index)", rank: index, name: "Fixture \(index)", songs: nil,
                         value: "\(index)", detail: nil, selected: false) {}
        })
        board.view.layoutSubtreeIfNeeded()
        let scroll = board.scroll
        let clip = scroll.contentView
        let layer = try #require(clip.layer)
        let scroller = try #require(scroll.verticalScroller)
        let height = clip.bounds.height
        let maximum = try #require(scroll.documentView).frame.maxY - clip.bounds.maxY
        #expect(height > 0 && maximum > 100)
        #expect(layer.mask == nil && scroll.layer?.mask == nil && scroller.layer?.mask == nil && board.view.layer?.mask == nil)
        #expect(scroll.hasPinnedControls() == false)

        func position(_ y: CGFloat) {
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
            board.view.layoutSubtreeIfNeeded()
        }
        func mask() throws -> CAGradientLayer {
            let mask = try #require(layer.mask as? CAGradientLayer)
            #expect(scroll.layer?.mask == nil && scroller.layer?.mask == nil && board.view.layer?.mask == nil)
            #expect(board.pager.layer?.mask == nil)
            #expect(mask.bounds.size == clip.bounds.size)
            let start = clip.convert(NSPoint(x: clip.bounds.midX, y: clip.bounds.minY + mask.startPoint.y * clip.bounds.height), to: nil)
            let end = clip.convert(NSPoint(x: clip.bounds.midX, y: clip.bounds.minY + mask.endPoint.y * clip.bounds.height), to: nil)
            #expect(start.y > end.y)
            #expect(abs(end.y - board.pager.convert(board.pager.bounds, to: nil).maxY) < 1)
            #expect(mask.locations?.count == 2)
            return mask
        }
        board.setPager(RankingsPagerState(page: 2, totalPages: 4)) { _ in }
        board.view.layoutSubtreeIfNeeded()
        #expect(scroll.hasPinnedControls() && !board.pager.isHidden)
        let pinnedMaximum = try #require(scroll.documentView).frame.maxY - clip.bounds.maxY
        #expect(pinnedMaximum > maximum)
        let pager = try #require(qzNativeControl("fst.rankings.page-next", in: board.pager) as? NSButton)
        #expect(pager.isEnabled && pager.bounds.height >= 44 && pager.bounds.width >= 44)
        #expect(pager.layer?.mask == nil)
        let initial = try mask()
        let topDistance = (1 - (try #require(initial.locations?.first?.doubleValue))) * Double(clip.bounds.height)
        #expect(abs(topDistance - ScrollEdgeFade.distance) < 0.5)
        #expect(initial.locations?.last?.doubleValue == 1)
        position(20)
        let moved = try mask()
        #expect(moved === initial)
        #expect(abs((1 - (try #require(moved.locations?.first?.doubleValue))) * Double(clip.bounds.height) - ScrollEdgeFade.distance) < 0.5)
        position(pinnedMaximum - 15)
        let near = try mask()
        #expect(near === initial)
        #expect(abs((1 - (try #require(near.locations?.first?.doubleValue))) * Double(clip.bounds.height) - 15) < 0.5)
        #expect(near.locations?.last?.doubleValue == 1)
        position(pinnedMaximum)
        #expect(layer.mask == nil && scroll.hasPinnedControls())
        #expect(!board.pager.isHidden && pager.layer?.mask == nil)
        #expect(pager.isEnabled && pager.accessibilityRole() == .button)
        position(0)
        #expect(try mask() === initial)

        for surface in AKRankingsEquivalenceSurface.allCases where surface != .standard {
            scroll.surfaceSettings = { surface.settings }
            #expect(layer.mask == nil, "\(surface)")
            #expect(!board.pager.isHidden && pager.isEnabled && pager.layer?.mask == nil)
            scroll.surfaceSettings = { AKRankingsEquivalenceSurface.standard.settings }
            #expect(try mask() === initial, "\(surface)")
        }
        board.setPager(nil) { _ in }
        board.view.layoutSubtreeIfNeeded()
        #expect(!scroll.hasPinnedControls() && layer.mask == nil)
        let row = AKRankingRow(id: "fixture-selected", rank: 3, name: "Fixture Selected", songs: nil,
                               value: "123", detail: nil, selected: true) {}
        board.setFooter(row, identifier: "fst.full-rankings.spotlight-footer")
        board.view.layoutSubtreeIfNeeded()
        let footer = try #require(qzNativeControl("fst.full-rankings.spotlight-footer", in: board.view) as? NSButton)
        #expect(scroll.hasPinnedControls() && footer.isEnabled && footer.layer?.mask == nil)
        #expect(try mask() === initial)
        for surface in AKRankingsEquivalenceSurface.allCases where surface != .standard {
            scroll.surfaceSettings = { surface.settings }
            #expect(layer.mask == nil && footer.layer?.mask == nil, "\(surface)")
        }
        scroll.surfaceSettings = { AKRankingsEquivalenceSurface.standard.settings }
        #expect(try mask() === initial && footer.layer?.mask == nil)
        board.setFooter(nil, identifier: "fst.full-rankings.spotlight-footer")
        board.view.layoutSubtreeIfNeeded()
        #expect(!scroll.hasPinnedControls() && layer.mask == nil)
        #expect(footer.window == nil)
        board.setFooterMessage("Fixture status", identifier: "fst.full-rankings.footer-message") {}
        board.view.layoutSubtreeIfNeeded()
        let message = try #require(qzNativeControl("fst.full-rankings.footer-message", in: board.view))
        let retry = try #require(message.superview?.subviews.compactMap { $0 as? NSButton }.first)
        #expect(scroll.hasPinnedControls() && message.layer?.mask == nil && retry.layer?.mask == nil)
        #expect(retry.title == "Retry" && retry.isEnabled && !retry.isHiddenOrHasHiddenAncestor)
        #expect(try mask() === initial)
        board.setFooter(nil, identifier: "fst.full-rankings.spotlight-footer")
        board.view.layoutSubtreeIfNeeded()
        #expect(!scroll.hasPinnedControls() && layer.mask == nil && message.window == nil)
    }
}
#endif
