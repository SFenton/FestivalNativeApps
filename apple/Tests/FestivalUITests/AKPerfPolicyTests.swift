#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalCore
@testable import FestivalUI

@Suite("Native Mac perf policy")
@MainActor
struct AKPerfPolicyTests {
    @Test func trackpadEvidenceSeparatesContactAndActualMomentum() {
        var contact = AKTrackpadPhase(momentum: false)
        var momentum = AKTrackpadPhase(momentum: true)
        let sequence: [(NSEvent.Phase, NSEvent.Phase, Bool)] = [
            ([], [], false), (.began, [], true), (.ended, [], false), (.changed, .began, false),
            (.changed, [], true), (.cancelled, [], false), (.ended, [], true), (.changed, [], false),
        ]
        for (finger, coast, expected) in sequence {
            let accepted = contact.record(contact: finger, coast: coast)
            #expect(accepted == expected)
        }
        #expect(contact.complete)
        let acceptsFinger = momentum.record(contact: .began, coast: [])
        #expect(!acceptsFinger)
        for phase in [NSEvent.Phase.began, .changed, .ended] {
            let accepted = momentum.record(contact: [], coast: phase)
            #expect(accepted)
        }
        #expect(momentum.complete && momentum.samples != contact.samples)
    }

    @Test func registryHasFixedAliasesAndRejectsUnknownNames() {
        #expect(AKPerfSurface.named("global-search") == .search)
        #expect(AKPerfSurface.named("songs-filter-sub:score.individual") == .songsFilterSub)
        #expect(AKPerfSurface.named("songs-filter-sub") == nil)
        #expect(AKPerfSurface.named("songs-filter-sub:arbitrary") == nil)
        #expect(AKPerfSurface.named("unknown") == nil)
        #expect(AKPerfSurface.allCases.count == 29)
    }

    @Test func compactMotionIsFixedToSearchAndTheShortPaginatedBoards() {
        let compact: Set<AKPerfSurface> = [.search, .songLeaderboard, .songBandLeaderboard,
                                             .fullRankings, .fullComboRankings, .bandRankings, .playerBands]
        #expect(Set(AKPerfSurface.allCases.filter(\.usesCompactMotion)) == compact)
        #expect(AKPerfSurface.named("global-search")?.usesCompactMotion == true)
        #expect(AKPerfSurface.named("search")?.usesCompactMotion == true)
        #expect(AKPerfSurface.named("songs-filter-sub:score.individual")?.usesCompactMotion == false)
        #expect(AKPerfSurface.allCases.filter { $0.probeSheetSize != nil } == [.search])
        let coast = (0..<AKPerfMotion.ticks).map { AKPerfMotion.coastDelta($0, compact: true) }
        #expect(coast.first ?? 0 > coast.last ?? 0)
        #expect(coast.allSatisfy { $0 > 0 })
        #expect(AKPerfMotion.velocity(Double(coast.reduce(0, +)), seconds: 1) >= AKPerfMotion.minimumVelocity)
    }

    @Test func realViewportMustBePopulatedVisibleAndIdentified() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 500))
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 500, height: 2_000))
        scroll.documentView = table
        window.contentView?.addSubview(scroll)
        table.setAccessibilityIdentifier("fst.songs.list")
        #expect(!AKPerfSurface.songs.owns(scroll))
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("id")))
        let source = Rows()
        table.dataSource = source
        table.reloadData()
        #expect(AKPerfSurface.songs.owns(scroll))
        table.setAccessibilityIdentifier("wrong")
        #expect(!AKPerfSurface.songs.owns(scroll))
    }

    @Test func ancestorAndNestedTableIdentifiersAreMatchedWithoutAcceptingOtherLists() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 500))
        root.setAccessibilityIdentifier("fst.leaderboards")
        window.contentView?.addSubview(root)
        let scroll = NSScrollView(frame: root.bounds)
        root.addSubview(scroll)
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 2_000))
        let table = NSTableView(frame: document.bounds)
        let source = Rows()
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("id")))
        table.dataSource = source
        table.reloadData()
        table.setAccessibilityIdentifier("fst.leaderboards.Solo_Guitar.rows")
        document.addSubview(table)
        scroll.documentView = document
        #expect(AKPerfSurface.leaderboards.owns(scroll))
        #expect(!AKPerfSurface.songLeaderboard.owns(scroll))
        root.setAccessibilityIdentifier("wrong")
        #expect(!AKPerfSurface.leaderboards.owns(scroll))
        root.setAccessibilityIdentifier("fst.global-search.results")
        scroll.documentView = table
        #expect(AKPerfSurface.search.owns(scroll))
        root.setAccessibilityIdentifier("fst.profile.results")
        #expect(!AKPerfSurface.search.owns(scroll))
    }

    @Test func realSearchResultsFitTheCompactGestureOnlyInTheResizableNarrowSheet() async throws {
        let origin = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: origin, transport: SearchTransport())
        let session = FestivalSession(factory: { client })
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, surface: .sheet)
        let sheet = try #require(AKSheets.search(context: context) as? AKSearchSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 880, height: 640))
        defer { window.close() }
        #expect(sheet.resizable)
        let field = try #require(find("fst.global-search.field", in: sheet.view) as? NSSearchField)
        let table = try #require(find("fst.sheet.results", in: sheet.view) as? AKSheetsTable)
        field.stringValue = "the"
        sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        try await akJourneyAwait { !table.isHidden && table.rows.filter(\.activatable).count == 20 && !sheet.model.isSearching }
        sheet.view.layoutSubtreeIfNeeded()
        #expect(sheet.model.songs.map(\.songId) == (1...20).map { "fixture-song-\($0)" })
        #expect(table.table.tableColumns.count == 2)
        #expect(table.table.numberOfRows == 11)
        let wideRange = AKPerfMotion.range(documentHeight: Double(table.table.frame.height),
                                           viewportHeight: Double(table.scroll.contentSize.height))
        #expect(wideRange < Double(AKPerfMotion.plannedTravel(compact: true)))

        try await akJourneyAwait { AKPerfSurface.search.prepareSheet(window, controller: sheet) }
        sheet.view.layoutSubtreeIfNeeded()
        #expect(window.contentLayoutRect.size == NSSize(width: 620, height: 520))
        #expect(sheet.preferredContentSize == window.contentLayoutRect.size)
        #expect(window.styleMask.contains(.resizable))
        #expect(table.table.tableColumns.count == 1)
        #expect(table.table.numberOfRows == 21)
        #expect(table.rows.filter(\.activatable).count == 20)
        let narrowRange = AKPerfMotion.range(documentHeight: Double(table.table.frame.height),
                                             viewportHeight: Double(table.scroll.contentSize.height))
        #expect(narrowRange >= Double(AKPerfMotion.plannedTravel(compact: true)))
        #expect(narrowRange < Double(AKPerfMotion.plannedTravel(compact: false)))
        #expect(AKPerfSurface.search.owns(table.scroll))
    }

    @Test func motionTravelIsFiniteAndBounded() {
        let coast = (0..<AKPerfMotion.ticks).reduce(0) { $0 + AKPerfMotion.coastDelta($1) }
        #expect(!AKPerfMotion.completed(304.5, planned: coast))
        #expect(AKPerfMotion.completed(Double(coast) - 0.5, planned: coast))
        #expect(!AKPerfMotion.completed(Double(coast) - 1, planned: coast))
        #expect(!AKPerfMotion.completed(.nan, planned: coast))
        #expect(AKPerfMotion.travel(10, 130) == 120)
        #expect(AKPerfMotion.travel(.nan, 130) == 0)
        #expect(AKPerfMotion.velocity(300, seconds: 1) == 300)
        #expect(AKPerfMotion.velocity(300, seconds: 0) == 0)
        #expect(AKPerfMotion.range(documentHeight: 800, viewportHeight: 600) == 200)
        #expect(AKPerfMotion.range(documentHeight: 400, viewportHeight: 600) == 0)
        #expect(AKPerfMotion.range(documentHeight: .nan, viewportHeight: 600) == 0)
        #expect((0..<AKPerfMotion.ticks).allSatisfy { AKPerfMotion.contactDelta($0) > 0 })
        #expect(AKPerfMotion.coastDelta(0) > AKPerfMotion.coastDelta(63))
    }

    private func find(_ identifier: String, in root: NSView) -> NSView? {
        if root.accessibilityIdentifier() == identifier { return root }
        return root.subviews.lazy.compactMap { find(identifier, in: $0) }.first
    }

    /// Keep the loopback publication and search responses, but supply enough songs to hit the search cap.
    private actor SearchTransport: HTTPTransport {
        private let upstream = URLSessionHTTPTransport()

        func send(_ request: URLRequest) async throws -> HTTPResult {
            let response = try await upstream.send(request)
            guard request.url?.path == "/api/songs" else { return response }
            let count = GlobalSearch.songLimit + 1
            let songs = (1...count).map { id in
                """
                {"songId":"fixture-song-\(id)","title":"Theory \(id)","artist":"Synthetic Artist"}
                """
            }.joined(separator: ",")
            let headers = ["X-FST-Publication-Id", "ETag", "Cache-Control"].reduce(into: [String: String]()) {
                if let value = response.header($1) { $0[$1] = value }
            }
            return HTTPResult(status: response.status, data: Data("""
            {"count":\(count),"currentSeason":9,"songs":[\(songs)]}
            """.utf8), headers: headers)
        }
    }

    private final class Rows: NSObject, NSTableViewDataSource {
        func numberOfRows(in tableView: NSTableView) -> Int { 50 }
    }
}
#endif
