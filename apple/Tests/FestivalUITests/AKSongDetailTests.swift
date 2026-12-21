#if os(macOS)
import AppKit
import FestivalAppSupport
import Foundation
import ImageIO
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

@MainActor
private func akSong() throws -> Song {
    try JSONDecoder().decode(Song.self, from: Data("""
    {"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Synthetic Quartet","album":"Test Album",
     "year":2024,"durationSeconds":180,"difficulty":{"guitar":2,"bass":3},
     "pathArtifactGenerationId":"fixture-generation"}
    """.utf8))
}

private actor AKSongTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil else { throw FestivalAPIError.invalidResponse }
        let path = url.path
        if path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        if path == "/api/songs" {
            return HTTPResult(status: 200, data: Data("""
            {"count":1,"songs":[{"songId":"fixture-pulse","title":"Fixture Pulse","artist":"Synthetic Quartet",
             "album":"Test Album","year":2024,"durationSeconds":180,"difficulty":{"guitar":2,"bass":3},
             "pathArtifactGenerationId":"fixture-generation"}]}
            """.utf8), headers: ["X-FST-Publication-Id": "7"])
        }
        if path.hasPrefix("/api/leaderboard/fixture-pulse/") {
            if path.hasSuffix("/bands/all") {
                return HTTPResult(status: 200, data: Data("""
                {"songId":"fixture-pulse","bands":[]}
                """.utf8), headers: ["X-FST-Publication-Id": "7"])
            }
            let instrument = path.split(separator: "/").last.map(String.init) ?? ""
            let entry = instrument == Instrument.lead.rawValue ? """
            {"accountId":"p1","displayName":"Player One","rank":1,"score":12345,"accuracy":985000,"isFullCombo":true,"stars":5}
            """ : ""
            return HTTPResult(status: 200, data: Data("""
            {"songId":"fixture-pulse","instrument":"\(instrument)","count":\(entry.isEmpty ? 0 : 1),
             "totalEntries":\(entry.isEmpty ? 0 : 1),"showLeaderboardEntryTotals":true,"entries":[\(entry)]}
            """.utf8), headers: ["X-FST-Publication-Id": "7"])
        }
        if path == "/api/shop" {
            return HTTPResult(status: 200, data: Data("""
            {"count":0,"songs":[]}
            """.utf8), headers: ["X-FST-Publication-Id": "7"])
        }
        if path == "/api/paths/fixture-pulse/Solo_Guitar/expert/data" {
            return HTTPResult(status: 200, data: Data("""
            {"schemaVersion":2,"songName":"Fixture Pulse","artist":"Synthetic Quartet","charter":"Fixture",
             "difficulty":"expert","totalScore":12345,"pathSummary":"","activations":[],"notes":[]}
            """.utf8), headers: ["X-FST-Publication-Id": "7"])
        }
        if path == "/api/paths/fixture-pulse/Solo_Guitar/expert" {
            let bytes = NSMutableData()
            guard let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let destination = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil),
                  let image = context.makeImage() else { throw FestivalAPIError.invalidPathImage }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw FestivalAPIError.invalidPathImage }
            return HTTPResult(status: 200, data: bytes as Data, headers: ["X-FST-Publication-Id": "7"])
        }
        throw FestivalAPIError.invalidResource
    }
}

@MainActor
private func akContext() throws -> AKContext {
    let api = try FestivalAPI(baseURL: try #require(URL(string: "http://127.0.0.1:8181")), transport: AKSongTransport())
    let session = FestivalSession(factory: { api }, selectionStorage: nil)
    return AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, visibleInstruments: [.lead, .bass])
}

@MainActor
private func akElement(_ id: String, in root: NSView) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akElement(id, in: $0) }.first
}

@MainActor
private final class AKSongNavigator: AKNavigating {
    private var storedContext: AKContext?
    var context: AKContext {
        get { storedContext! }
        set { storedContext = newValue }
    }
    var pushed: [AppRoute] = []
    var details: [AppRoute] = []
    var selected: [FestivalSection] = []
    var sheet: NSViewController?

    func push(_ route: AppRoute) { pushed.append(route) }
    func pop() {}
    func select(_ section: FestivalSection) { selected.append(section) }
    func replaceTop(with route: AppRoute) { pushed.append(route) }
    func selectDetail(_ route: AppRoute) { details.append(route) }
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) { sheet = controller }
    func dismissSheet() { sheet = nil }
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {}
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {}
}

// MARK: - Native feature tests

@MainActor
@Suite(.serialized)
struct AKSongDetailTests {
    @Test func songGridDoesNotReflowForProvisionalCardWidths() throws {
        let scroll = AKSongScroll("fst.song-detail.scroll")
        let controller = NSViewController()
        controller.view = scroll
        let window = akJourneyWindow(controller, size: CGSize(width: 900, height: 700))
        defer { window.close() }
        let cards = ["Lead", "Bass", "Drums"].map { name in
            AKSongViews.button(name, id: "fst.test.grid.\(name)") {}
        }
        let grid = AKSongSectionGrid(cards, split: false)
        scroll.document.add(grid)
        scroll.layoutSubtreeIfNeeded()
        try #require(grid.numberOfColumns == 2)
        let original = grid.row(at: 0)
        for width in [CGFloat(0), 640, 700, 852] {
            grid.setFrameSize(NSSize(width: width, height: grid.frame.height))
            grid.layout()
            #expect(grid.numberOfColumns == 2 && grid.row(at: 0) === original)
        }
        for (height, columns) in [(CGFloat(900), 1), (700, 2), (900, 1), (700, 2)] {
            controller.preferredContentSize = NSSize(width: 900, height: height)
            window.setContentSize(controller.preferredContentSize)
            scroll.frame.size = controller.preferredContentSize
            window.layoutIfNeeded()
            scroll.layoutSubtreeIfNeeded()
            #expect(abs(scroll.contentSize.height - height) < 1)
            #expect(grid.numberOfColumns == columns)
            #expect(grid.cell(atColumnIndex: 0, rowIndex: 0).contentView === cards[0])
            #expect(akJourneyReachableAX(grid).filter { $0.role == "AXButton" }.map(\.name) == ["Lead", "Bass", "Drums"])
        }
    }

    @Test func akSongDetailRoutesOnlyOwnSongDetail() throws {
        let context = try akContext()
        let song = try akSong()
        #expect(AKSongDetailRoutes.make(.songDetail(song), context: context) is AKSongDetailPage)
        #expect(AKSongDetailRoutes.make(.songLeaderboard(song, .lead, 1), context: context) == nil)
        #expect(AKSongDetailRoutes.paths(song: song, context: context) is AKSongPathsController)
    }

    /// Detail includes hidden charts and converts their raw difficulties exactly once.
    @Test func intensityMetersFollowChartOrderAndSpeakDisplayedValues() async throws {
        let context = try akContext()
        context.visibleInstruments = [.lead]
        let page = AKSongDetailPage(song: try akSong(), context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 951, height: 669))
        defer { window.close() }
        try await akJourneyAwait { akElement("fst.song-detail.intensity", in: page.view) != nil }
        let card = try #require(akElement("fst.song-detail.intensity", in: page.view))
        for width in [951, 360] {
            window.setContentSize(NSSize(width: width, height: 669))
            window.layoutIfNeeded()
            page.view.layoutSubtreeIfNeeded()
            let meters = akJourneyReachableAX(card).filter { $0.id == "fst.songs.difficulty-meter" }
            try #require(meters.count == 2)
            #expect(meters.map(\.name) == ["Lead, Difficulty 3 of 7", "Bass, Difficulty 4 of 7"])
            #expect(meters.allSatisfy { $0.role == "AXImage" && $0.frame.width >= 62 && $0.frame.height >= 20 })
            #expect(!meters[0].frame.intersects(meters[1].frame))
            #expect(akElement("fst.song-detail.card.Solo_Bass", in: page.view) == nil)
        }
    }

    @Test func akSongDetailNativeGateAndReadingOrder() async throws {
        let context = try akContext()
        let page = AKSongDetailPage(song: try akSong(), context: context)
        page.view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        page.view.layoutSubtreeIfNeeded()
        #expect(akElement("fst.song-detail.loading", in: page.view) != nil)
        #expect(page.toolbarActions.isEmpty)
        try await akJourneyAwait { akElement("fst.song-detail.hero-title", in: page.view) != nil }
        page.view.layoutSubtreeIfNeeded()
        #expect(akElement("fst.song-detail.intensity", in: page.view) != nil)
        #expect(akElement("fst.song-detail.card.Solo_Guitar", in: page.view) != nil)
        #expect(akElement("fst.song-detail.preview-row.Solo_Guitar.p1", in: page.view)?.accessibilityLabel()?.contains("full combo") == true)
        let viewAll = try #require(akElement("fst.song-detail.leaderboard.Solo_Guitar", in: page.view) as? AKViewAllButton)
        #expect(viewAll.accessibilityRole() == .button)
        #expect(viewAll.accessibilityLabel() == "View Full Leaderboard, Lead")
        #expect(viewAll.bounds.height >= 48)
        #expect(akElement("fst.song-detail.band-header.Band_Duets", in: page.view) != nil)
        #expect(page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" })
        #expect(page.pageMenus.song?.paths != nil)
        #expect(page.quickLinks?.sections.first?.id == "intensity")
        page.jumpToSection("band-Band_Quad")
        #expect(page.quickLinks?.activeID == "band-Band_Quad")
        #expect(page.selectionCount > 0)
    }

    @Test func akSongDetailNativeRowsUsePushAndDetailSeams() async throws {
        let navigator = AKSongNavigator()
        let context = try akContext()
        navigator.context = context
        context.navigator = navigator
        let page = AKSongDetailPage(song: try akSong(), context: context)
        page.view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        try await akJourneyAwait { page.selectionCount >= 2 }
        page.selectedIndex = 0
        page.activateSelection()
        #expect(navigator.pushed.first == .player(accountId: "p1", displayName: "Player One"))
        page.selectedIndex = 1
        page.activateSelection()
        #expect(navigator.details.first == .songLeaderboard(try akSong(), .lead, 1))
    }

    @Test func akSongHistoryAxesReadDatesAndScalesBeforeNativeSelectablePoints() throws {
        let rows = [
            ScoreHistoryEntry(songId: "fixture-pulse", instrument: "Solo_Guitar", newScore: 12_000,
                              accuracy: 975_000, changedAt: "2026-02-03T12:00:00Z"),
            ScoreHistoryEntry(songId: "fixture-pulse", instrument: "Solo_Guitar", newScore: 15_000,
                              accuracy: 990_000, changedAt: "2026-02-05T12:00:00Z"),
        ]
        var selected: [ScoreHistoryEntry] = []
        let chart = AKSongHistoryChart(rows: rows, instrument: .lead, firstIndex: 4) { selected.append($0) }
        let window = nativeHostedWindow(chart, size: CGSize(width: 340, height: 150))
        defer { window.close() }
        let prefix = "fst.song-detail.history"
        let nodes = akJourneyAX(chart, includeSubviews: false)
        #expect(nodes.filter { $0.isElement }.map(\.id) == [
            "\(prefix).chart", "\(prefix).chart.axis.leading", "\(prefix).chart.axis.trailing",
            "\(prefix).chart.axis.bottom", "\(prefix).bar.4", "\(prefix).bar.5",
        ])
        #expect(nodes.filter { $0.id.contains(".axis.") }.map(\.name) == [
            "Score scale, 0 to 17k", "Accuracy scale, 0% to 100%", "Dates, 2/3/26 to 2/5/26",
        ])
        #expect(nodes.filter { $0.id.contains(".axis.") }.allSatisfy { $0.role == "AXStaticText" && $0.isElement })
        #expect(nodes.filter { $0.id.contains(".bar.") }.map(\.name) == [
            "2/3/26, score 12,000, accuracy 97.5 percent", "2/5/26, score 15,000, accuracy 99 percent",
        ])
        #expect(nodes.filter { $0.id.contains(".bar.") }.allSatisfy { $0.role == "AXButton" && $0.isElement && !$0.selected })
        let first = try #require(akElement("\(prefix).bar.4", in: chart) as? NSButton)
        let second = try #require(akElement("\(prefix).bar.5", in: chart) as? NSButton)
        #expect(first.accessibilityPerformPress())
        #expect(selected == [rows[0]])
        #expect(first.isAccessibilitySelected() && !second.isAccessibilitySelected())
        second.performClick(nil)
        #expect(selected == rows)
        let after = akJourneyAX(chart, includeSubviews: false)
        #expect(after.filter { $0.isElement }.map(\.id) == [
            "\(prefix).chart", "\(prefix).chart.axis.leading", "\(prefix).chart.axis.trailing",
            "\(prefix).chart.axis.bottom", "\(prefix).bar.4", "\(prefix).bar.5", "\(prefix).detail",
        ])
        #expect(after.contains { $0.id == "\(prefix).bar.5" && $0.selected })
        #expect(after.contains { $0.id == "\(prefix).detail" && $0.name.contains("15,000") })
        let axis = try #require(chart.accessibilityChildren()?.first as? NSAccessibilityElement)
        #expect(axis.accessibilityFrame().width > 0 && axis.accessibilityFrame().height > 0)
        #expect(axis.accessibilityFrame().maxX <= first.accessibilityFrame().minX + 1)

        let single = AKSongHistoryChart(rows: [rows[0]], instrument: .lead)
        let singleWindow = nativeHostedWindow(single, size: CGSize(width: 340, height: 150))
        defer { singleWindow.close() }
        #expect(akJourneyAX(single).first { $0.id == "\(prefix).chart.axis.bottom" }?.name == "Dates, 2/3/26")
    }

    @Test(arguments: PathDisplayMode.allCases)
    func akPathsNativeControlsAndIndependentPanes(initial: PathDisplayMode) async throws {
        let context = try akContext()
        let page = AKSongPathsController(song: try akSong(), context: context.with(surface: .sheet),
                                         instruments: [.lead, .bass], first: .lead, defaultDisplay: initial,
                                         warnAboutKaraoke: false)
        let window = akJourneyWindow(page, size: CGSize(width: 1000, height: 700))
        defer { window.close() }
        #expect(akElement("fst.paths.close", in: page.view)?.accessibilityRole() == .button)
        #expect(akElement("fst.paths.instrument", in: page.view)?.accessibilityLabel()?.contains("Lead") == true)
        #expect(akElement("fst.paths.difficulty", in: page.view)?.accessibilityLabel()?.contains("Expert") == true)
        let firstID = initial == .image ? "fst.paths.image" : "fst.paths.text.Solo_Guitar.expert"
        try await akJourneyAwait { akElement(firstID, in: page.view) != nil }
        let first = try #require(akElement(firstID, in: page.view))
        let mode = try #require(akElement("fst.paths.view", in: page.view) as? NSPopUpButton)
        mode.selectItem(at: try #require(PathViewMode.allCases.firstIndex(of: .sideBySide)))
        #expect(mode.sendAction(mode.action, to: mode.target))
        try await akJourneyAwait {
            akElement("fst.paths.image", in: page.view) != nil
                && akElement("fst.paths.text.Solo_Guitar.expert", in: page.view) != nil
        }
        #expect(akElement(firstID, in: page.view) === first)
        #expect(akElement("fst.paths.close", in: page.view)?.isHidden == false)
    }
}
#endif
