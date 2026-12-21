#if os(macOS)
import AppKit
import FestivalAppSupport
import Foundation
import ImageIO
import QuartzCore
import Testing
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

/// Controls only named loopback reads; the real fixture supplies catalogue and rankings.
private actor AKDetailTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private let image: Data
    private let text: Data
    private var held: Set<String> = []
    private var failures: Set<String> = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var requests: [String: Int] = [:]
    private var completed: [String: Int] = [:]
    private var requestWaiters: [String: [Int: [CheckedContinuation<Void, Never>]]] = [:]
    private var completionWaiters: [String: [Int: [CheckedContinuation<Void, Never>]]] = [:]
    private var publication: Int?
    private var removed = false
    private var songTitle: String?
    private var chartLeeways: [String] = []

    init(image: Data, text: Data) {
        self.image = image
        self.text = text
    }

    func hold(_ key: String) { held.insert(key) }
    func fail(_ key: String) { failures.insert(key) }
    func recover(_ key: String) { failures.remove(key) }
    func count(_ key: String) -> Int { requests[key, default: 0] }
    func finished(_ key: String) -> Int { completed[key, default: 0] }
    func leeways() -> [String] { chartLeeways }

    func setPublication(_ value: Int, removing: Bool = false) {
        publication = value
        removed = removing
    }

    func setSongTitle(_ value: String) { songTitle = value }

    func waitForRequest(_ key: String, _ minimum: Int) async {
        if count(key) >= minimum { return }
        await withCheckedContinuation { requestWaiters[key, default: [:]][minimum, default: []].append($0) }
    }

    func waitForCompletion(_ key: String, _ minimum: Int) async {
        if finished(key) >= minimum { return }
        await withCheckedContinuation { completionWaiters[key, default: [:]][minimum, default: []].append($0) }
    }

    func cancelWaiters(_ key: String) {
        let pending = (requestWaiters.removeValue(forKey: key)?.values.flatMap { $0 } ?? [])
            + (completionWaiters.removeValue(forKey: key)?.values.flatMap { $0 } ?? [])
        pending.forEach { $0.resume() }
    }

    func release(_ key: String) {
        held.remove(key)
        waiting.removeValue(forKey: key)?.forEach { $0.resume() }
    }

    func releasePending(_ key: String) {
        waiting.removeValue(forKey: key)?.forEach { $0.resume() }
    }

    func releaseAll() {
        let keys = held
        for key in keys { release(key) }
    }

    private func key(_ path: String) -> String {
        if path.hasPrefix("/api/leaderboard/fixture-pulse/"), !path.hasSuffix("/bands/all") { return "charts" }
        return path
    }

    private func notify(_ waiters: inout [String: [Int: [CheckedContinuation<Void, Never>]]], _ key: String, _ count: Int) {
        guard let thresholds = waiters[key]?.keys else { return }
        let ready = thresholds.filter { $0 <= count }
        for minimum in ready { waiters[key]?.removeValue(forKey: minimum)?.forEach { $0.resume() } }
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true
        else { throw FestivalAPIError.forbiddenRequestHeader }
        let key = key(url.path)
        requests[key, default: 0] += 1
        notify(&requestWaiters, key, requests[key, default: 0])
        if key == "charts" {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            chartLeeways.append(query.first { $0.name == "leeway" }?.value ?? "none")
        }
        defer {
            completed[key, default: 0] += 1
            notify(&completionWaiters, key, completed[key, default: 0])
        }
        let holdKey = held.contains(url.path) ? url.path : key
        if held.contains(holdKey) {
            await withCheckedContinuation { waiting[holdKey, default: []].append($0) }
        }
        if failures.contains(key) { return HTTPResult(status: 503, data: Data()) }
        if key == "/api/publication", let publication {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(publication),"publishedScrapeId":\(publication + 35),
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        if key == "/api/shop" {
            return HTTPResult(status: 200, data: Data("""
            {"count":1,"songs":[{"songId":"fixture-pulse","title":"Fixture Pulse","artist":"The Fixtures",
             "shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/fixture-pulse","leavingTomorrow":false,"isNew":false}]}
            """.utf8), headers: ["X-FST-Publication-Id": "\(publication ?? 7)"])
        }
        if key == "/api/paths/fixture-pulse/Solo_Guitar/expert" {
            return HTTPResult(status: 200, data: image, headers: ["X-FST-Publication-Id": "\(publication ?? 7)"])
        }
        if key == "/api/paths/fixture-pulse/Solo_Guitar/expert/data" {
            return HTTPResult(status: 200, data: text, headers: ["X-FST-Publication-Id": "\(publication ?? 7)"])
        }
        var fixture = request
        if publication != nil { fixture.setValue(nil, forHTTPHeaderField: "X-FST-Publication-Id") }
        if key == "/api/songs", songTitle != nil { fixture.setValue(nil, forHTTPHeaderField: "If-None-Match") }
        let result = try await upstream.send(fixture)
        guard let publication else { return result }
        var headers: [String: String] = [:]
        for name in ["ETag", "Retry-After", "X-FST-Public-Read-Freeze-Reason", "X-FST-Publication-Id"] {
            if let value = result.header(name) { headers[name] = value }
        }
        if headers["X-FST-Publication-Id"] != nil { headers["X-FST-Publication-Id"] = "\(publication)" }
        if key == "/api/songs", removed || songTitle != nil, result.status == 200 {
            var payload = try #require(try JSONSerialization.jsonObject(with: result.data) as? [String: Any])
            let songs = try #require(payload["songs"] as? [[String: Any]])
            let remaining = songs.compactMap { song -> [String: Any]? in
                guard song["songId"] as? String == "fixture-pulse" else { return song }
                if removed { return nil }
                var updated = song
                if let songTitle { updated["title"] = songTitle }
                return updated
            }
            payload["songs"] = remaining
            payload["count"] = remaining.count
            return HTTPResult(status: result.status, data: try JSONSerialization.data(withJSONObject: payload), headers: headers)
        }
        return HTTPResult(status: result.status, data: result.data, headers: headers)
    }
}

@MainActor
private func akDetailFixture() throws -> AKDetailTransport {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("contracts/fixtures/path-demo.json")
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(data: nil, width: 96, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 1, green: 0.38, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 96, height: 60))
    let image = try #require(context.makeImage())
    let bytes = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return try AKDetailTransport(image: bytes as Data, text: Data(contentsOf: fixture))
}

@MainActor
private func akDetailSession(_ transport: AKDetailTransport, player: Bool = false, account: String = "fixture-player-1") async throws -> FestivalSession {
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: transport)
    let storage = try #require(UserDefaults(suiteName: "fst.tests.ak-detail.\(UUID().uuidString)"))
    if player {
        let name = account == "fixture-player-1" ? "Fixture Player 1" : "Fixture Player"
        let identity = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: account, displayName: name))
        storage.set(try JSONEncoder().encode(identity), forKey: SelectedPlayerIdentity.storageKey)
    }
    return FestivalSession(factory: { client }, selectionStorage: storage)
}

@MainActor
private func akDetailContext(_ session: FestivalSession) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, visibleInstruments: [.lead, .bass])
}

@MainActor
private func akDetailSong(_ session: FestivalSession) async throws -> Song {
    try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
}

@MainActor
private func akDetailView(_ root: NSView, _ id: String) -> NSView? {
    root.layoutSubtreeIfNeeded()
    return qzNativeControl(id, in: root)
}

@MainActor
private func akDetailIndex(_ nodes: [AKJourneyAXNode], _ id: String) throws -> Int {
    try #require(nodes.firstIndex { $0.id == id }, "\(id) missing: \(nodes.map(\.id))")
}

@MainActor
private func akDetailSpinners(_ view: NSView) -> [NSProgressIndicator] {
    let own = (view as? NSProgressIndicator).map { [$0] } ?? []
    return own + view.subviews.flatMap(akDetailSpinners)
}

@MainActor
private func akDetailBusy(_ view: NSView) -> [String] {
    akDetailSpinners(view).filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap { $0.accessibilityLabel() }
}

@MainActor
private func akDetailFields(_ view: NSView) -> [NSTextField] {
    let own = (view as? NSTextField).map { [$0] } ?? []
    return own + view.subviews.flatMap(akDetailFields)
}

@MainActor
private func akDetailEvent(_ transport: AKDetailTransport, _ key: String, _ wait: @escaping @MainActor () async -> Void) async throws {
    var completed = false
    let task = Task { @MainActor in
        await wait()
        completed = true
    }
    defer {
        if !completed {
            task.cancel()
            Task { await transport.cancelWaiters(key) }
        }
    }
    try await akJourneyAwait { completed }
}

@MainActor
private func akDetailCount(_ transport: AKDetailTransport, _ key: String, _ minimum: Int) async throws {
    try await akDetailEvent(transport, key) { await transport.waitForRequest(key, minimum) }
    #expect(await transport.count(key) >= minimum, "\(key) did not reach \(minimum)")
}

@MainActor
private func akDetailFinished(_ transport: AKDetailTransport, _ key: String, _ minimum: Int) async throws {
    try await akDetailEvent(transport, key) { await transport.waitForCompletion(key, minimum) }
    #expect(await transport.finished(key) >= minimum, "\(key) did not finish \(minimum)")
}

@MainActor
private func akDetailLeeway(_ transport: AKDetailTransport, _ value: String) async throws {
    var budget = NativeHostedPollBudget(.seconds(12))
    while !(await transport.leeways().contains(value)), !budget.isExhausted {
        try await budget.sleep(for: .milliseconds(40))
    }
    #expect(await transport.leeways().contains(value), "chart did not send leeway \(value)")
}

@MainActor
private func akDetailPaths(_ context: AKContext, song: Song, mode: PathDisplayMode,
                           reduceMotion: @escaping @MainActor () -> Bool = { AKLayout.reduceMotion }) -> AKSongPathsController {
    AKSongPathsController(song: song, context: context, instruments: [.lead], first: .lead,
                          defaultDisplay: mode, warnAboutKaraoke: false, reduceMotion: reduceMotion)
}

@MainActor
private func akDetailImagePane(_ view: NSView) throws -> NSScrollView {
    let image = try #require(akDetailView(view, "fst.paths.image"))
    var parent = image.superview
    while let candidate = parent {
        if let scroll = candidate as? NSScrollView { return scroll }
        parent = candidate.superview
    }
    throw NSError(domain: "AKDetailEquivalenceTests", code: 1)
}

@MainActor
private func akDetailButtons(_ root: NSView) -> [NSButton] {
    let own = (root as? NSButton).map { [$0] } ?? []
    return own + root.subviews.flatMap(akDetailButtons)
}

@MainActor
private func akDetailRetry(_ root: NSView) throws -> NSButton {
    try #require(akDetailButtons(root).first { $0.title == "Retry" && $0.isEnabled })
}

@MainActor
private func akDetailAlertButton(_ window: NSWindow, _ title: String) throws -> NSButton {
    let root = try #require(window.contentView)
    return try #require(akDetailButtons(root).first { $0.title == title })
}

@MainActor
private final class AKDetailNavigator: AKNavigating {
    var context: AKContext
    private(set) var sheet: NSViewController?
    private(set) var details: [AppRoute] = []
    private(set) var pushed: [AppRoute] = []
    private(set) var selections: [FestivalSection] = []

    init(_ context: AKContext) { self.context = context }

    func push(_ route: AppRoute) { pushed.append(route) }
    func pop() {}
    func select(_ section: FestivalSection) { selections.append(section) }
    func replaceTop(with route: AppRoute) {}
    func selectDetail(_ route: AppRoute) { details.append(route) }
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) { sheet = controller }
    func dismissSheet() { sheet = nil }
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {}
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {}
}

// MARK: - Native equivalence

@MainActor
@Suite(.serialized)
struct AKDetailEquivalenceTests {
    @Test func hiddenInitialGateCancelsAllReadsAndResumesWithoutCommittingLateResults() async throws {
        let transport = try akDetailFixture()
        let history = "/api/player/fixture-player-1/history"
        let bands = "/api/leaderboard/fixture-pulse/bands/all"
        let shop = "/api/shop"
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport, player: true)
        let song = try await akDetailSong(session)
        for key in ["charts", history, bands, shop] { await transport.hold(key) }
        let page = AKSongDetailPage(song: song, context: akDetailContext(session))
        let window = akJourneyWindow(page)
        defer { window.close() }
        for key in ["charts", history, bands, shop] { try await akDetailCount(transport, key, 1) }
        try await akDetailCount(transport, "charts", 2)
        #expect(akDetailBusy(page.view) == ["Loading Fixture Pulse"])
        page.viewDidDisappear()
        for key in ["charts", history, bands, shop] { await transport.releasePending(key) }
        for key in [history, bands, shop] { try await akDetailFinished(transport, key, 1) }
        try await akDetailFinished(transport, "charts", 2)
        #expect(page.toolbarActions.isEmpty)
        #expect(akDetailView(page.view, "fst.song-detail.card.Solo_Guitar") == nil)
        #expect(akDetailView(page.view, "fst.song-detail.history.row.0") == nil)
        page.viewDidAppear()
        for key in [history, bands, shop] { try await akDetailCount(transport, key, 2) }
        try await akDetailCount(transport, "charts", 4)
        #expect(page.toolbarActions.isEmpty)
        for key in ["charts", history, bands, shop] { await transport.release(key) }
        try await akJourneyAwait {
            akDetailView(page.view, "fst.song-detail.history.row.0") != nil
                && akDetailView(page.view, "fst.song-detail.band-leaderboard.Band_Duets") != nil
                && page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.shop" }
        }
        #expect(akDetailBusy(page.view).isEmpty)
        #expect(akDetailView(page.view, "fst.song-detail.leaderboard.Solo_Guitar") != nil)
    }

    @Test(arguments: [false, true], [false, true])
    func initialPreviewCompletionCannotReplaceAnUnavailableSong(catalogueFirst: Bool, failed: Bool) async throws {
        let transport = try akDetailFixture()
        defer { Task { await transport.releaseAll() } }
        await transport.setPublication(7, removing: !failed)
        if failed { await transport.fail("/api/songs") }
        let session = try await akDetailSession(transport)
        _ = try await session.refreshPublication()
        let song = try await akDetailSong(akJourneySession())
        await transport.hold("/api/songs")
        await transport.hold("charts")
        let page = AKSongDetailPage(song: song, context: akDetailContext(session))
        page.route = .songDetail(song)
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akDetailCount(transport, "/api/songs", 1)
        try await akDetailCount(transport, "charts", 2)
        if !catalogueFirst {
            await transport.release("charts")
            try await akDetailFinished(transport, "charts", 2)
            #expect(akDetailBusy(page.view) == ["Loading Fixture Pulse"])
            #expect(page.toolbarActions.isEmpty && page.selectionCount == 0)
        }
        await transport.release("/api/songs")
        try await akJourneyAwait {
            akJourneyAX(page.view, includeSubviews: false).contains { $0.isElement && $0.name == "Song unavailable" }
        }
        await transport.release("charts")
        try await akDetailFinished(transport, "charts", 2)
        #expect(page.route == .songDetail(song))
        #expect(page.activeScrollView?.isHidden == true && page.toolbarActions.isEmpty)
        #expect(page.quickLinks == nil && page.primaryList == nil && page.copyText == nil && page.selectionCount == 0)
        let error = akJourneyAX(page.view, includeSubviews: false).filter(\.isElement)
        #expect(error.contains { $0.role == "AXHeading" && $0.name == "Song unavailable" })
        #expect(error.contains { $0.role == "AXButton" && $0.name == "Retry" })
        #expect(!error.contains { $0.id.hasPrefix("fst.song-detail.preview-row") })
        await transport.setPublication(7)
        await transport.recover("/api/songs")
        await transport.setSongTitle("Recovered Pulse")
        await transport.hold("/api/songs")
        let chartCount = await transport.count("charts")
        try akDetailRetry(page.view).performClick(nil)
        try await akDetailCount(transport, "/api/songs", 2)
        #expect(await transport.count("charts") == chartCount)
        #expect(page.toolbarActions.isEmpty && page.primaryList == nil && page.copyText == nil)
        await transport.release("/api/songs")
        try await akJourneyAwait {
            page.activeScrollView?.isHidden == false && page.selectionCount > 0
                && page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" }
        }
        #expect(page.route?.song?.songId == song.songId)
        #expect(page.copyText == "Recovered Pulse")
    }

    @Test func hiddenSongResolutionInvalidatesItsReadAndResumesOnTheSameRoute() async throws {
        let transport = try akDetailFixture()
        await transport.setPublication(7)
        defer { Task { await transport.releaseAll() } }
        let song = try await akDetailSong(akJourneySession())
        let session = try await akDetailSession(transport)
        _ = try await session.refreshPublication()
        await transport.hold("/api/songs")
        await transport.hold("charts")
        let page = AKSongDetailPage(song: song, context: akDetailContext(session))
        page.route = .songDetail(song)
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akDetailCount(transport, "/api/songs", 1)
        try await akDetailCount(transport, "charts", 2)
        page.viewDidDisappear()
        await transport.releasePending("/api/songs")
        await transport.releasePending("charts")
        try await akDetailFinished(transport, "/api/songs", 1)
        try await akDetailFinished(transport, "charts", 2)
        #expect(session.committedCatalogPayload == nil)
        #expect(page.song == song && page.toolbarActions.isEmpty)
        page.viewDidAppear()
        try await akDetailCount(transport, "/api/songs", 2)
        try await akDetailCount(transport, "charts", 4)
        #expect(page.toolbarActions.isEmpty)
        await transport.release("/api/songs")
        await transport.release("charts")
        try await akJourneyAwait {
            page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" }
                && akDetailView(page.view, "fst.song-detail.hero-title")?.accessibilityLabel() == song.title
        }
        #expect(page.route == .songDetail(song))
        #expect(session.committedCatalogPayload?.observedPublicationId == 7)
    }

    @Test(arguments: [false, true])
    func samePublicationCatalogChangesReResolveWithoutResettingThePosition(hidden: Bool) async throws {
        let transport = try akDetailFixture()
        await transport.setPublication(7)
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let page = AKSongDetailPage(song: song, context: akDetailContext(session))
        page.route = .songDetail(song)
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.band-leaderboard.Band_Duets") != nil }
        let scroll = try #require(page.activeScrollView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
        scroll.reflectScrolledClipView(scroll.contentView)
        let position = scroll.contentView.bounds.origin
        #expect(position.y > 0)
        let charts = await transport.count("charts")
        let revision = session.catalogRevision
        if hidden { page.viewDidDisappear() }
        await transport.setSongTitle("Fixture Pulse Updated")
        let replacement = try await session.legacyCatalogRead().payload
        try #require(replacement.catalog.songs.first { $0.songId == song.songId }?.title == "Fixture Pulse Updated")
        #expect(await session.acceptSyncedCatalog(replacement))
        #expect(session.catalogRevision == revision + 1 && session.publicationId == 7)
        if hidden {
            #expect(page.song == song)
            #expect(scroll.contentView.bounds.origin == position)
            page.viewDidAppear()
        }
        try await akJourneyAwait { page.song.title == "Fixture Pulse Updated" }
        #expect(page.route?.song?.title == "Fixture Pulse Updated")
        #expect(akDetailView(page.view, "fst.song-detail.hero-title")?.accessibilityLabel() == "Fixture Pulse Updated")
        #expect(scroll.contentView.bounds.origin == position)
        #expect(await transport.count("charts") == charts)
    }

    @Test func revealingShopStartsAReadAndResumesItIfThePageDisappears() async throws {
        let suite = "fst.tests.ak-detail.shop.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: "fst.settings.hideShop")
        defer { defaults.removePersistentDomain(forName: suite) }
        let transport = try akDetailFixture()
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let page = AKSongDetailPage(song: song, context: akDetailContext(session), preferences: defaults)
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akJourneyAwait { page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" } }
        #expect(await transport.count("/api/shop") == 0)
        #expect(!page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.shop" })
        await transport.hold("/api/shop")
        defaults.set(false, forKey: "fst.settings.hideShop")
        try await akDetailCount(transport, "/api/shop", 1)
        page.viewDidDisappear()
        await transport.releasePending("/api/shop")
        try await akDetailFinished(transport, "/api/shop", 1)
        #expect(session.currentShop == nil)
        #expect(!page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.shop" })
        page.viewDidAppear()
        try await akDetailCount(transport, "/api/shop", 2)
        await transport.release("/api/shop")
        try await akJourneyAwait { page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.shop" } }
        #expect(akDetailView(page.view, "fst.song-detail.hero-title")?.accessibilityLabel() == song.title)
    }

    @Test func hiddenIndependentRetriesResumeAndKeepCommittedRowsAndPosition() async throws {
        let transport = try akDetailFixture()
        let history = "/api/player/fixture-player-1/history"
        let bands = "/api/leaderboard/fixture-pulse/bands/all"
        for key in ["charts", history, bands] { await transport.fail(key) }
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport, player: true)
        let song = try await akDetailSong(session)
        let page = AKSongDetailPage(song: song, context: akDetailContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        try await akJourneyAwait {
            akDetailView(page.view, "fst.song-detail.history.error") != nil
                && akDetailView(page.view, "fst.song-detail.band-error.Band_Duets") != nil
                && akDetailView(page.view, "fst.song-detail.card.Solo_Guitar") != nil
        }
        let chart = try #require(akDetailView(page.view, "fst.song-detail.card.Solo_Guitar"))
        let chartRetry = try akDetailRetry(chart)
        let historyRetry = try akDetailRetry(try #require(akDetailView(page.view, "fst.song-detail.history.error")))
        let bandRetry = try akDetailRetry(try #require(akDetailView(page.view, "fst.song-detail.band-error.Band_Duets")))
        let scroll = try #require(page.activeScrollView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 100))
        scroll.reflectScrolledClipView(scroll.contentView)
        let position = scroll.contentView.bounds.origin
        #expect(position.y > 0)
        let chartCount = await transport.count("charts")
        for key in ["charts", history, bands] {
            await transport.recover(key)
            await transport.hold(key)
        }
        chartRetry.performClick(nil)
        historyRetry.performClick(nil)
        bandRetry.performClick(nil)
        try await akDetailCount(transport, "charts", chartCount + 1)
        try await akDetailCount(transport, history, 2)
        try await akDetailCount(transport, bands, 2)
        page.viewDidDisappear()
        for key in ["charts", history, bands] { await transport.releasePending(key) }
        try await akDetailFinished(transport, "charts", chartCount + 1)
        try await akDetailFinished(transport, history, 2)
        try await akDetailFinished(transport, bands, 2)
        #expect(akDetailView(page.view, "fst.song-detail.history.row.0") == nil)
        #expect(akDetailView(page.view, "fst.song-detail.band-leaderboard.Band_Duets") == nil)
        page.viewDidAppear()
        try await akDetailCount(transport, "charts", chartCount + 2)
        try await akDetailCount(transport, history, 3)
        try await akDetailCount(transport, bands, 3)
        #expect(scroll.contentView.bounds.origin == position)
        for key in ["charts", history, bands] { await transport.release(key) }
        try await akJourneyAwait {
            akDetailView(page.view, "fst.song-detail.history.row.0") != nil
                && akDetailView(page.view, "fst.song-detail.band-leaderboard.Band_Duets") != nil
                && akDetailView(page.view, "fst.song-detail.leaderboard.Solo_Guitar") != nil
        }
        #expect(scroll.contentView.bounds.origin == position)
        #expect(akDetailBusy(page.view).isEmpty)
    }

    @Test(arguments: ["history", "bands", "bass"])
    func warmRefreshPublishesIndependentCardsBeforeTheHeldReadFinishes(held: String) async throws {
        let transport = try akDetailFixture()
        let history = "/api/player/fixture-player-1/history"
        let bands = "/api/leaderboard/fixture-pulse/bands/all"
        let bass = "/api/leaderboard/fixture-pulse/Solo_Bass"
        let delayed = held == "history" ? history : held == "bands" ? bands : bass
        for key in ["charts", history, bands] { await transport.fail(key) }
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport, player: true)
        let page = AKSongDetailPage(song: try await akDetailSong(session), context: akDetailContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        try await akJourneyAwait {
            akDetailView(page.view, "fst.song-detail.history.error") != nil
                && akDetailView(page.view, "fst.song-detail.band-error.Band_Duets") != nil
                && akDetailView(page.view, "fst.song-detail.card.Solo_Guitar") != nil
        }
        for key in ["charts", history, bands] { await transport.recover(key) }
        await transport.hold(delayed)
        let refresh = Task { await page.refresh() }
        defer { refresh.cancel() }
        let leadID = "fst.song-detail.preview-row.Solo_Guitar.fixture-player-1"
        let bandID = "fst.song-detail.band-row.Band_Duets.0"
        let historyID = "fst.song-detail.history.row.0"
        func bassLoaded() -> Bool {
            guard let card = akDetailView(page.view, "fst.song-detail.card.Solo_Bass") else { return false }
            return akDetailFields(card).contains { $0.stringValue.hasPrefix("When scores are submitted for Bass,") }
        }
        try await akJourneyAwait {
            akDetailView(page.view, leadID) != nil
                && (held == "bands" || akDetailView(page.view, bandID) != nil)
                && (held == "history" || akDetailView(page.view, historyID) != nil)
                && (held == "bass" || bassLoaded())
        }
        if held == "bass" {
            #expect(!bassLoaded())
            let bassCard = try #require(akDetailView(page.view, "fst.song-detail.card.Solo_Bass"))
            #expect(try akDetailRetry(bassCard).isEnabled)
        } else {
            #expect(akDetailView(page.view, held == "history" ? historyID : bandID) == nil)
        }
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        #expect(nodes.contains { $0.id == leadID && $0.isElement && $0.role == "AXButton" && !$0.name.isEmpty })
        #expect(!nodes.contains { $0.id == "fst.song-detail.loading" })
        #expect(page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" })
        await transport.release(delayed)
        await refresh.value
        #expect(bassLoaded())
        #expect(akDetailView(page.view, historyID) != nil && akDetailView(page.view, bandID) != nil)
        #expect(await transport.count(history) == 2)
        #expect(await transport.count(bands) == 2)
        #expect(await transport.count("charts") == 4)
    }

    @Test func hiddenRefreshKeepsCommittedRowsAndPositionUntilTheReplacementRead() async throws {
        let transport = try akDetailFixture()
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let page = AKSongDetailPage(song: song, context: akDetailContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.leaderboard.Solo_Guitar") != nil }
        let scroll = try #require(page.activeScrollView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
        scroll.reflectScrolledClipView(scroll.contentView)
        let position = scroll.contentView.bounds.origin
        #expect(position.y > 0)
        let chartCount = await transport.count("charts")
        await transport.hold("charts")
        let refresh = Task { await page.refresh() }
        try await akDetailCount(transport, "charts", chartCount + 2)
        #expect(akDetailView(page.view, "fst.song-detail.leaderboard.Solo_Guitar")?.isHiddenOrHasHiddenAncestor == false)
        page.viewDidDisappear()
        await transport.releasePending("charts")
        try await akDetailFinished(transport, "charts", chartCount + 2)
        await refresh.value
        #expect(akDetailView(page.view, "fst.song-detail.leaderboard.Solo_Guitar")?.isHiddenOrHasHiddenAncestor == false)
        #expect(scroll.contentView.bounds.origin == position)
        page.viewDidAppear()
        try await akDetailCount(transport, "charts", chartCount + 4)
        #expect(scroll.contentView.bounds.origin == position)
        #expect(akDetailView(page.view, "fst.song-detail.leaderboard.Solo_Guitar")?.isHiddenOrHasHiddenAncestor == false)
        await transport.release("charts")
        try await akDetailFinished(transport, "charts", chartCount + 4)
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.leaderboard.Solo_Guitar") != nil }
        #expect(scroll.contentView.bounds.origin == position)
        #expect(akDetailBusy(page.view).isEmpty)
    }

    @Test func firstLoadReplacesStaleChartsWhenVisibilityChangesDuringTheRead() async throws {
        let transport = try akDetailFixture()
        let session = try await akDetailSession(transport)
        let context = akDetailContext(session)
        context.visibleInstruments = [.lead]
        await transport.hold("charts")
        defer { Task { await transport.releaseAll() } }
        let page = AKSongDetailPage(song: try await akDetailSong(session), context: context)
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akDetailCount(transport, "charts", 1)
        #expect(akDetailBusy(page.view) == ["Loading Fixture Pulse"])
        context.visibleInstruments = [.bass]
        await transport.release("charts")
        try await akJourneyAwait {
            akJourneyAX(page.view).contains { $0.id == "fst.song-detail.card-header.Solo_Bass" && $0.role == "AXHeading" }
        }
        #expect(akDetailBusy(page.view).isEmpty)
        #expect(akDetailView(page.view, "fst.song-detail.card.Solo_Guitar") == nil)
        #expect(page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" })
    }

    @Test(arguments: [false, true])
    func detailToolsWaitForBothReadsAndStayOnQuietReload(shopFails: Bool) async throws {
        let transport = try akDetailFixture()
        let shop = "/api/shop"
        await transport.hold("charts")
        await transport.hold(shop)
        if shopFails { await transport.fail(shop) }
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let page = AKSongDetailPage(song: song, context: akDetailContext(session))
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akDetailCount(transport, "charts", 1)
        try await akDetailCount(transport, shop, 1)
        #expect(page.toolbarActions.isEmpty)
        #expect(akDetailBusy(page.view) == ["Loading Fixture Pulse"])

        await transport.release("charts")
        try await akDetailFinished(transport, "charts", 1)
        #expect(akDetailView(page.view, "fst.song-detail.loading")?.isHiddenOrHasHiddenAncestor == false)
        #expect(page.toolbarActions.isEmpty)
        #expect(akDetailView(page.view, "fst.song-detail.card.Solo_Guitar") == nil)
        await transport.release(shop)
        try await akJourneyAwait { page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" } }
        #expect(akDetailView(page.view, "fst.song-detail.card.Solo_Guitar") != nil)
        let expected = shopFails ? ["fst.song-detail.paths", "fst.quick-links.open"]
            : ["fst.song-detail.shop", "fst.song-detail.paths", "fst.quick-links.open"]
        #expect(page.toolbarActions.map(\.identifier.rawValue) == expected)
        #expect((akDetailView(page.view, "fst.song-detail.shop-error") != nil) == shopFails)
        #expect(akDetailView(page.view, "fst.song-detail.loading")?.isHiddenOrHasHiddenAncestor == true)
        let names = page.toolbarActions.map(\.title)
        #expect(names == (shopFails ? ["Paths", "Quick Links"] : ["Item Shop", "Paths", "Quick Links"]))

        if !shopFails {
            await transport.hold("charts")
            let before = await transport.count("charts")
            let refresh = Task { await page.refresh() }
            try await akDetailCount(transport, "charts", before + 1)
            #expect(page.toolbarActions.map(\.identifier.rawValue) == expected)
            #expect(akDetailView(page.view, "fst.song-detail.hero-title") != nil)
            await transport.release("charts")
            await refresh.value
            #expect(page.toolbarActions.map(\.identifier.rawValue) == expected)
        }
    }

    @Test(arguments: [CGSize(width: 640, height: 520), CGSize(width: 360, height: 440)])
    func detailLoadingIsNamedAndFillsItsAvailableContent(size: CGSize) async throws {
        let transport = try akDetailFixture()
        await transport.hold("charts")
        await transport.hold("/api/shop")
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let context = akDetailContext(session)
        if size.width == 360 { context.surface = .trailingPane }
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: size)
        defer { window.close() }
        try await akDetailCount(transport, "charts", 1)
        let host = try #require(akDetailView(page.view, "fst.song-detail.loading"))
        let spinner = try #require(akDetailSpinners(host).first)
        let frame = spinner.convert(spinner.bounds, to: page.view)
        #expect(akDetailBusy(page.view) == ["Loading Fixture Pulse"])
        #expect(akJourneyAX(page.view).filter { $0.name == "Loading Fixture Pulse" && $0.role == "AXBusyIndicator" }.count == 1)
        #expect(abs(frame.midX - page.view.bounds.midX) < 1)
        #expect(host.bounds == page.view.bounds)
        #expect(frame.minX >= 0 && frame.maxX <= size.width && frame.minY >= 0 && frame.maxY <= size.height)
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func standaloneHistoryLoadingKeepsItsNativeHeaderAndBusyName(scale: CGFloat) async throws {
        let transport = try akDetailFixture()
        let path = "/api/player/fixture-player-1/history"
        await transport.hold(path)
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport, player: true)
        let song = try await akDetailSong(session)
        let page = AKPlayerHistoryViewController(context: akDetailContext(session), song: song, instrument: .lead, textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 700))
        defer { window.close() }
        try await akDetailCount(transport, path, 1)
        let host = try #require(akDetailView(page.view, "fst.history.loading"))
        let heading = try #require(akDetailView(page.view, "fst.history.header"))
        let spinner = try #require(akDetailSpinners(host).first)
        #expect(akDetailBusy(host) == ["Loading Score History"])
        #expect(akJourneyAX(page.view).filter { $0.role == "AXBusyIndicator" && $0.name == "Loading Score History" }.count == 1)
        #expect(heading.convert(heading.bounds, to: page.view).maxY >= host.convert(host.bounds, to: page.view).maxY)
        #expect(abs(spinner.convert(spinner.bounds, to: host).midX - host.bounds.midX) < 1)
        #expect(abs(spinner.convert(spinner.bounds, to: host).midY - host.bounds.midY) < 35)
        let area = host.convert(host.bounds, to: page.scroll.contentView)
        let viewport = page.scroll.contentView.bounds
        #expect(abs(area.maxY - viewport.maxY) <= page.stack.spacing + page.stack.edgeInsets.bottom + 1)
        #expect(area.height > viewport.height / 2)
        await transport.release(path)
        try await akJourneyAwait { akDetailView(page.view, "fst.history.loading") == nil }
    }

    @Test func nativeBoardHeadersExposeTheSongArtistAndBoardCaption() async throws {
        let transport = try akDetailFixture()
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let context = akDetailContext(session)
        let controllers: [(AKRankingsPage, String, String)] = [
            (AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: false),
             "fst.song-leaderboard.header", "Lead"),
            (AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue, page: 1, focus: nil),
             "fst.song-band-leaderboard.header", "Duos"),
        ]
        for (page, id, caption) in controllers {
            let window = akJourneyWindow(page, size: CGSize(width: 900, height: 700))
            defer { window.close() }
            let heading = try #require(akDetailView(page.view, id) as? AKSongBoardHeader)
            #expect(heading.songTitle.stringValue == song.title)
            #expect(heading.accessibilityLabel() == song.title)
            let nodes = akJourneyAX(page.view)
            let title = try akDetailIndex(nodes, id)
            #expect(nodes[title].value.hasPrefix("\(song.artist) · \(caption)"))
            #expect(nodes[title].role == "AXHeading" && nodes[title].isElement)
            #expect(nodes[title].name == heading.accessibilityLabel())
            #expect(nodes.filter { $0.role == "AXHeading" && $0.name.contains(song.title) }.count == 1)
            #expect(heading.artist.stringValue == song.artist && heading.boardLine.stringValue.hasPrefix(caption))
            let artist = heading.artist.convert(heading.artist.bounds, to: heading)
            let line = heading.boardLine.convert(heading.boardLine.bounds, to: heading)
            #expect(heading.isFlipped ? artist.maxY <= line.minY : artist.minY >= line.maxY)
            #expect(!nodes.contains { $0.isElement && $0.name == song.artist })
        }
    }

    @Test(arguments: [420, 1000] as [CGFloat])
    func detailBandsAndCardsReadAsNamedGroups(width: CGFloat) async throws {
        let transport = try akDetailFixture()
        let session = try await akDetailSession(transport, player: true)
        let song = try await akDetailSong(session)
        let page = AKSongDetailPage(song: song, context: akDetailContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.band-leaderboard.Band_Duets") != nil }
        let nodes = akJourneyAX(page.view)
        let ids = ["fst.song-detail.card-header.Solo_Guitar", "fst.song-detail.preview-row.Solo_Guitar.fixture-player-1",
                   "fst.song-detail.leaderboard.Solo_Guitar", "fst.song-detail.card-header.Solo_Bass",
                   "fst.song-detail.band-header.Band_Duets", "fst.song-detail.band-row.Band_Duets.0",
                   "fst.song-detail.band-row.Band_Duets.1", "fst.song-detail.band-selected.Band_Duets",
                   "fst.song-detail.band-leaderboard.Band_Duets", "fst.song-detail.band-header.Band_Trios",
                   "fst.song-detail.band-header.Band_Quad"]
        let indices = try ids.map { try akDetailIndex(nodes, $0) }
        #expect(indices == indices.sorted())
        for (band, label) in [("Band_Trios", "Trios"), ("Band_Quad", "Quads")] {
            let empty = try #require(akDetailView(page.view, "fst.song-detail.band-empty.\(band)"))
            let message = "When \(label) scores are submitted for this song, they will show up here on the next leaderboard update."
            #expect(!empty.isHiddenOrHasHiddenAncestor && akDetailFields(empty).filter { $0.stringValue == message }.count == 1)
            let heading = try akDetailIndex(nodes, "fst.song-detail.band-header.\(band)")
            let text = try #require(nodes.firstIndex { $0.name == message && $0.role == "AXStaticText" })
            #expect(heading < text)
            if band == "Band_Trios" { #expect(text < (try akDetailIndex(nodes, "fst.song-detail.band-header.Band_Quad"))) }
        }
        for (id, name) in [("fst.song-detail.band-header.Band_Duets", "Duos"),
                            ("fst.song-detail.band-header.Band_Trios", "Trios"),
                            ("fst.song-detail.band-header.Band_Quad", "Quads")] {
            let node = nodes[try akDetailIndex(nodes, id)]
            #expect(node.name == name && node.role == "AXHeading")
        }
        for id in ids.filter({ $0.contains(".band-row.") || $0.contains(".band-selected.") || $0.contains(".band-leaderboard.") }) {
            let node = nodes[try akDetailIndex(nodes, id)]
            #expect(node.role == "AXButton" && !node.name.isEmpty && node.enabled)
            let button = try #require(akDetailView(page.view, id) as? NSButton)
            #expect(button.frame.height >= 28)
        }
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test(arguments: [420, 1000] as [CGFloat])
    func detailBandMembersAndTeamMetadataKeepOneNativeVisualAndAccessibleAction(width: CGFloat) async throws {
        let session = try await akDetailSession(try akDetailFixture(), player: true)
        let song = try await akDetailSong(session)
        let context = akDetailContext(session)
        let navigator = AKDetailNavigator(context)
        context.navigator = navigator
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 1400))
        defer { window.close() }
        let topID = "fst.song-detail.band-row.Band_Duets.0"
        let selectedID = "fst.song-detail.band-selected.Band_Duets"
        try await akJourneyAwait { akDetailView(page.view, selectedID) != nil }
        let top = try #require(akDetailView(page.view, topID) as? NSButton)
        let selected = try #require(akDetailView(page.view, selectedID) as? NSButton)
        for (button, id, names, scores, rank, team, fc) in [
            (top, topID, ["Band 1 Member A", "Band 1 Member B"], ["94,500", "94,000"], "1.", "94,500", true),
            (selected, selectedID, ["Fixture Player 1", "Band 29 Member B"], ["80,500", "80,000"], "29.", "80,500", false),
        ] {
            let content = try #require(button.subviews.first)
            let stack = try #require(content.subviews.first as? NSStackView)
            let members = try #require(stack.arrangedSubviews.first as? NSStackView)
            #expect(members.orientation == .vertical && members.arrangedSubviews.count == 2)
            #expect(members.bounds.width > 0 && members.bounds.width <= button.bounds.width - 15)
            #expect(stack.bounds.width > 0 && abs(members.bounds.width - stack.bounds.width) < 1)
            let lines = try members.arrangedSubviews.map { try #require($0 as? NSStackView) }
            let namesOnScreen = try lines.map { try #require($0.arrangedSubviews.first as? NSTextField) }
            #expect(namesOnScreen.map(\.stringValue) == names)
            #expect(abs(namesOnScreen[0].convert(namesOnScreen[0].bounds, to: members).minX
                        - namesOnScreen[1].convert(namesOnScreen[1].bounds, to: members).minX) < 1)
            func images(_ view: NSView) -> [NSImageView] {
                let own = (view as? NSImageView).map { [$0] } ?? []
                return own + view.subviews.flatMap(images)
            }
            for (line, score) in zip(lines, scores) {
                #expect(akDetailFields(line).contains { $0.stringValue == score })
                #expect(images(line).count == 1)
            }
            let rankField = try #require(akDetailView(button, "\(id).rank") as? NSTextField)
            let scoreField = try #require(akDetailView(button, "\(id).score") as? NSTextField)
            #expect(rankField.stringValue == rank && scoreField.stringValue == team)
            let stars = try #require(akDetailView(button, "\(id).stars") as? NSStackView)
            #expect(stars.arrangedSubviews.count == 5 && stars.arrangedSubviews.allSatisfy { ($0 as? NSImageView)?.image != nil })
            #expect(stars.toolTip == "5 stars")
            let accuracy = try #require(akDetailView(button, "\(id).accuracy"))
            #expect(akDetailFields(accuracy).contains { $0.stringValue == "96.5%" })
            #expect((akDetailView(button, "\(id).fc") as? NSTextField)?.stringValue == (fc ? "FC" : nil))
            let ax = akJourneyAX(button)
            #expect(ax.filter { $0.id == id && $0.role == "AXButton" && $0.isElement }.count == 1)
            #expect(ax.filter { $0.role == "AXButton" && $0.isElement }.map(\.id) == [id])
            #expect(ax.filter { $0.id.hasPrefix("\(id).") }.allSatisfy { !$0.isElement })
            #expect(button.isEnabled && button.bounds.height >= LeaderboardRowMetrics.minHeight)
            let bitmap = try nativeHostedImage(button, in: button.bounds)
            #expect(bitmap.width > 0 && bitmap.height > 0)
        }
        #expect(top.accessibilityLabel() == "Rank 1, Band 1 Member A + Band 1 Member B, score 94,500, 5 stars, full combo, accuracy 96.5%")
        #expect(top.accessibilityHelp()?.contains("Opens band") == true)
        #expect(selected.accessibilityLabel() == "Your band, Rank 29, Fixture Player 1 + Band 29 Member B, score 80,500, 5 stars, accuracy 96.5%")
        #expect(selected.accessibilityHelp() == "Jumps to your band's position in the full leaderboard")
        #expect(selected.isAccessibilitySelected() && !top.isAccessibilitySelected())
        #expect(top.accessibilityPerformPress())
        #expect(navigator.pushed == [.band(bandId: "fixture-band-1", name: "Band 1 Member A + Band 1 Member B",
                                           bandType: "Band_Duets", teamKey: "fixture-team-1")])
        #expect(selected.accessibilityPerformPress())
        #expect(navigator.details == [.songBandLeaderboard(song, bandType: "Band_Duets", page: 2,
            focus: SongBandRowFocus(bandId: "fixture-band-fixture-player-1", bandType: "Band_Duets", teamKey: "fixture-team-fixture-player-1"))])
    }

    @Test func detailHeroNamesTheSongAndArtistBesideArtwork() async throws {
        let transport = try akDetailFixture()
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let page = AKSongDetailPage(song: song, context: akDetailContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 700))
        defer { window.close() }
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.hero-title") != nil }
        let hero = try #require(akDetailView(page.view, "fst.song-detail.hero"))
        let title = try #require(akDetailView(hero, "fst.song-detail.hero-title") as? NSTextField)
        let row = try #require(hero.subviews.first as? NSStackView)
        let art = try #require(row.arrangedSubviews.first)
        let text = try #require(row.arrangedSubviews.dropFirst().first as? NSStackView)
        let artist = try #require(text.arrangedSubviews.dropFirst().first as? NSTextField)
        #expect(title.stringValue == song.title && title.accessibilityLabel() == song.title)
        #expect(artist.stringValue == song.artist)
        #expect(row.spacing == 16)
        #expect(artist.convert(artist.bounds, to: hero).minX >= art.convert(art.bounds, to: hero).maxX + row.spacing - 2)
        #expect(abs(title.convert(title.bounds, to: hero).minX - artist.convert(artist.bounds, to: hero).minX) < 1)
        let nodes = akJourneyAX(page.view)
        let titleIndex = try akDetailIndex(nodes, "fst.song-detail.hero-title")
        let artistIndex = try #require(nodes.firstIndex { $0.name == song.artist })
        #expect(nodes[titleIndex].role == "AXHeading" && titleIndex < artistIndex)
    }

    @Test func realChartHistorySelectionPagingAndInstrumentSwitchStayNative() async throws {
        let transport = try akDetailFixture()
        let session = try await akDetailSession(transport, player: true, account: "fixture-history-multi")
        let song = try await akDetailSong(session)
        let context = akDetailContext(session)
        context.visibleInstruments = [.lead, .bass, .drums]
        let navigator = AKDetailNavigator(context)
        context.navigator = navigator
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.history.bar.7") != nil }
        let selector = try #require(akDetailView(page.view, "fst.song-detail.history.instrument") as? NSPopUpButton)
        #expect(selector.itemTitles == ["Lead", "Bass", "Drums"])
        #expect(selector.accessibilityLabel() == "Instrument: Lead")
        #expect(akDetailView(page.view, "fst.song-detail.history.bar.0") == nil)
        let previous = try #require(akDetailView(page.view, "fst.song-detail.history.previous") as? NSButton)
        let next = try #require(akDetailView(page.view, "fst.song-detail.history.next") as? NSButton)
        #expect(previous.isEnabled && !next.isEnabled)
        #expect(previous.accessibilityHelp() == "Older scores" && next.accessibilityHelp() == "Newer scores")
        let newest = try #require(akDetailView(page.view, "fst.song-detail.history.bar.7") as? NSButton)
        #expect(newest.accessibilityRole() == .button && newest.accessibilityLabel()?.contains("850,000") == true)
        #expect(newest.accessibilityPerformPress())
        let detail = try #require(akDetailView(page.view, "fst.song-detail.history.detail"))
        #expect(detail.accessibilityLabel()?.contains("850,000") == true)
        #expect(newest.isAccessibilitySelected())
        #expect(akJourneyAX(page.view).contains {
            $0.id == "fst.song-detail.history.bar.7" && $0.role == "AXButton" && $0.selected
        })
        try akJourneyPress(previous)
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.history.bar.5") != nil }
        #expect(akDetailView(page.view, "fst.song-detail.history.bar.7") == nil)
        #expect(akDetailView(page.view, "fst.song-detail.history.detail")?.accessibilityLabel()?.contains("850,000") == true)
        let forward = try #require(akDetailView(page.view, "fst.song-detail.history.next") as? NSButton)
        #expect(forward.isEnabled)
        try akJourneyPress(forward)
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.history.bar.7") != nil }
        let restored = try #require(akDetailView(page.view, "fst.song-detail.history.bar.7") as? NSButton)
        #expect(restored.isAccessibilitySelected())
        let picker = try #require(akDetailView(page.view, "fst.song-detail.history.instrument") as? NSPopUpButton)
        picker.selectItem(at: 1)
        #expect(picker.sendAction(picker.action, to: picker.target))
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.history.bar.1")?.accessibilityLabel()?.contains("612,000") == true }
        #expect(akDetailView(page.view, "fst.song-detail.history.previous") == nil)
        #expect(akDetailView(page.view, "fst.song-detail.history.next") == nil)
        #expect(akDetailView(page.view, "fst.song-detail.history.detail") == nil)
        #expect(akDetailView(page.view, "fst.song-detail.history.instrument")?.accessibilityLabel() == "Instrument: Bass")
        let bass = try #require(akDetailView(page.view, "fst.song-detail.history.bar.1") as? NSButton)
        #expect(bass.accessibilityPerformPress())
        #expect(akDetailView(page.view, "fst.song-detail.history.detail")?.accessibilityLabel()?.contains("612,000") == true)
        let bassPicker = try #require(akDetailView(page.view, "fst.song-detail.history.instrument") as? NSPopUpButton)
        bassPicker.selectItem(at: 2)
        #expect(bassPicker.sendAction(bassPicker.action, to: bassPicker.target))
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.history.bar.2")?.accessibilityLabel()?.contains("781,000") == true }
        #expect(akDetailView(page.view, "fst.song-detail.history.detail") == nil)
        #expect(akDetailView(page.view, "fst.song-detail.history.bar.2")?.accessibilityLabel()?.contains("100 percent") == true)
        let drumsPicker = try #require(akDetailView(page.view, "fst.song-detail.history.instrument") as? NSPopUpButton)
        drumsPicker.selectItem(at: 0)
        #expect(drumsPicker.sendAction(drumsPicker.action, to: drumsPicker.target))
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.history.bar.7") != nil }
        #expect(akDetailView(page.view, "fst.song-detail.history.bar.7")?.isAccessibilitySelected() == false)
        let all = try #require(akDetailView(page.view, "fst.song-detail.history.view-all") as? NSButton)
        #expect(all.accessibilityPerformPress())
        #expect(navigator.details == [.playerHistory(song, .lead)])
        let nodes = akJourneyAX(page.view)
        let chart = try akDetailIndex(nodes, "fst.song-detail.history.chart")
        let row = try akDetailIndex(nodes, "fst.song-detail.history.row.0")
        let action = try akDetailIndex(nodes, "fst.song-detail.history.view-all")
        #expect(chart < row && row < action && nodes[chart].role == "AXImage" && nodes[action].role == "AXButton")
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test func publicationRemovalAndRecoveryRetireDetailControlsThenRestoreTheSameSong() async throws {
        let transport = try akDetailFixture()
        await transport.setPublication(7)
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let page = AKSongDetailPage(song: song, context: akDetailContext(session))
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akJourneyAwait { page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" } }
        let hero = try #require(akDetailView(page.view, "fst.song-detail.hero-title"))
        #expect(hero.accessibilityLabel() == song.title)
        await transport.setPublication(8, removing: true)
        _ = try await session.refreshPublication()
        try await akJourneyAwait { session.publicationId == 8 && page.toolbarActions.isEmpty }
        let state = try #require(page.view.subviews.flatMap { akDetailFields($0) }.first { $0.stringValue == "Song unavailable" })
        #expect(!state.isHiddenOrHasHiddenAncestor)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.status.title" && $0.name == "Song unavailable" && $0.role == "AXHeading" })
        #expect(akDetailView(page.view, "fst.song-detail.hero-title")?.isHiddenOrHasHiddenAncestor == true)
        #expect(akDetailView(page.view, "fst.song-detail.card.Solo_Guitar")?.isHiddenOrHasHiddenAncestor == true)
        #expect(!akJourneyAX(page.view).contains { $0.id == "fst.song-detail.card.Solo_Guitar" })
        let retry = try akDetailRetry(state.superview ?? page.view)
        #expect(retry.accessibilityRole() == .button && retry.accessibilityLabel() == "Retry")
        await transport.fail("/api/songs")
        retry.performClick(nil)
        #expect(akDetailView(page.view, "fst.song-detail.hero-title")?.isHiddenOrHasHiddenAncestor == true)
        await transport.setPublication(9)
        _ = try await session.refreshPublication()
        try await akDetailCount(transport, "/api/songs", 3)
        #expect(session.publicationId == 8)
        await transport.recover("/api/songs")
        let priorCharts = await transport.count("charts")
        await transport.setPublication(10)
        _ = try await session.refreshPublication()
        try await akDetailFinished(transport, "charts", priorCharts + 1)
        try await akJourneyAwait {
            session.publicationId == 10 && page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" }
                && akDetailView(page.view, "fst.song-detail.leaderboard.Solo_Guitar")?.isHiddenOrHasHiddenAncestor == false
        }
        #expect(akDetailView(page.view, "fst.song-detail.hero-title")?.isHiddenOrHasHiddenAncestor == false)
        #expect(akDetailView(page.view, "fst.song-detail.card.Solo_Guitar")?.isHiddenOrHasHiddenAncestor == false)
        #expect(page.quickLinks != nil)
        let nodes = akJourneyAX(page.view)
        #expect(nodes.contains { $0.id == "fst.song-detail.hero-title" && $0.name == song.title })
        #expect(!nodes.contains { $0.name == "Song unavailable" })
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test func nativeSettingsAndProfileGatesUpdateTheMountedSong() async throws {
        let suite = "fst.tests.ak-detail.settings.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let transport = try akDetailFixture()
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let context = akDetailContext(session)
        let navigator = AKDetailNavigator(context)
        context.navigator = navigator
        let page = AKSongDetailPage(song: song, context: context, preferences: defaults)
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akJourneyAwait { page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.shop" } }
        #expect(akDetailView(page.view, "fst.song-detail.history.row.0") == nil)
        let general = AKSettingsViewController(context: context, pane: .general, preferences: defaults)
        let generalWindow = akJourneyWindow(general, size: CGSize(width: 620, height: 700))
        defer { generalWindow.close() }
        let hide = try #require(AKSettingsControls.find("fst.settings.hide-shop", in: general.view) as? AKSettingsToggle)
        #expect(akJourneyAX(general.view).contains { $0.id == "fst.settings.hide-shop" && $0.role == "AXCheckBox" && $0.name == "Hide Item Shop" })
        #expect(hide.accessibilityPerformPress())
        try await akJourneyAwait { defaults.bool(forKey: "fst.settings.hideShop") && !page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.shop" } }
        #expect(page.toolbarActions.map(\.identifier.rawValue) == ["fst.song-detail.paths", "fst.quick-links.open"])
        #expect(hide.accessibilityPerformPress())
        try await akJourneyAwait { !defaults.bool(forKey: "fst.settings.hideShop") && page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.shop" } }
        let paths = AKSettingsViewController(context: context, pane: .paths, preferences: defaults)
        let pathsWindow = akJourneyWindow(paths, size: CGSize(width: 620, height: 700))
        defer { pathsWindow.close() }
        let filter = try #require(AKSettingsControls.find("fst.settings.filter-invalid-scores", in: paths.view) as? AKSettingsToggle)
        let slider = try #require(AKSettingsControls.find("fst.settings.leeway", in: paths.view) as? NSSlider)
        #expect(slider.isHidden && filter.accessibilityValue() as? NSNumber == NSNumber(value: false))
        #expect(filter.accessibilityPerformPress())
        try await akJourneyAwait { !slider.isHidden && defaults.bool(forKey: "fst.settings.filterInvalidScores") }
        try await akDetailLeeway(transport, "1.0")
        slider.doubleValue = 2.5
        #expect(slider.sendAction(slider.action, to: slider.target))
        try await akDetailLeeway(transport, "2.5")
        #expect(slider.accessibilityValue() as? String == "+2.5%")
        #expect(filter.accessibilityPerformPress())
        try await akJourneyAwait { slider.isHidden && !defaults.bool(forKey: "fst.settings.filterInvalidScores") }
        let profile = AKPlayerProfileController(context: context, accountId: "fixture-player-1", displayName: "Fixture Player 1")
        let profileWindow = akJourneyWindow(profile)
        defer { profileWindow.close() }
        try await akJourneyAwait { profile.toolbarActions.contains { $0.identifier.rawValue == "fst.player.identity" && $0.isEnabled } }
        let identity = try #require(profile.toolbarActions.first { $0.identifier.rawValue == "fst.player.identity" })
        #expect(profile.tryToPerform(identity.action, with: nil))
        try await akJourneyAwait { session.selectedPlayer?.accountId == "fixture-player-1" && akDetailView(page.view, "fst.song-detail.history.row.0") != nil }
        #expect(akDetailView(page.view, "fst.song-detail.history.row.0")?.accessibilityLabel()?.contains("850,000") == true)
        let sheet = try #require(AKSheets.profile(context: context) as? AKSearchSheetController)
        let sheetWindow = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { sheetWindow.close() }
        let deselect = try #require(akDetailView(sheet.view, "fst.profile.deselect") as? NSButton)
        #expect(deselect.isEnabled && !deselect.isHiddenOrHasHiddenAncestor)
        #expect(akJourneyAX(sheet.view).contains { $0.id == "fst.profile.deselect" && $0.role == "AXButton" && $0.name == "Deselect Profile" })
        try akJourneyPress(deselect)
        let alert = try #require(sheetWindow.attachedSheet)
        defer { if sheetWindow.attachedSheet === alert { sheetWindow.endSheet(alert) } }
        try akDetailAlertButton(alert, "Cancel").performClick(nil)
        try await akJourneyAwait { sheetWindow.attachedSheet == nil }
        #expect(session.selectedPlayer?.accountId == "fixture-player-1")
        #expect(akDetailView(page.view, "fst.song-detail.history.row.0")?.isHiddenOrHasHiddenAncestor == false)
        try akJourneyPress(deselect)
        let confirmation = try #require(sheetWindow.attachedSheet)
        defer { if sheetWindow.attachedSheet === confirmation { sheetWindow.endSheet(confirmation) } }
        try akDetailAlertButton(confirmation, "Deselect Profile").performClick(nil)
        try await akJourneyAwait { sheetWindow.attachedSheet == nil && session.selectedPlayer == nil }
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.history.row.0") == nil }
        #expect(navigator.selections == [.songs])
        #expect(akDetailView(page.view, "fst.song-detail.hero-title")?.isHiddenOrHasHiddenAncestor == false)
        #expect(akDetailView(page.view, "fst.song-detail.card.Solo_Guitar")?.isHiddenOrHasHiddenAncestor == false)
        #expect(akJourneyNamedControls(akJourneyAX(page.view)).isEmpty)
        let secondHistory = "/api/player/fixture-player-2/history"
        await transport.hold(secondHistory)
        let second = AKPlayerProfileController(context: context, accountId: "fixture-player-2", displayName: "Fixture Player 2")
        let secondWindow = akJourneyWindow(second)
        defer { secondWindow.close() }
        try await akJourneyAwait { second.toolbarActions.contains { $0.identifier.rawValue == "fst.player.identity" && $0.isEnabled } }
        let secondIdentity = try #require(second.toolbarActions.first { $0.identifier.rawValue == "fst.player.identity" })
        #expect(second.tryToPerform(secondIdentity.action, with: nil))
        try await akDetailCount(transport, secondHistory, 1)
        #expect(session.selectedPlayer?.accountId == "fixture-player-2")
        #expect(akDetailView(page.view, "fst.song-detail.history.row.0") == nil)
        await transport.release(secondHistory)
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.history.unregistered") != nil }
        let unregistered = try #require(akDetailView(page.view, "fst.song-detail.history.unregistered"))
        #expect(akDetailFields(unregistered).contains { $0.stringValue.contains("registered users") })
        let historyRetry = try akDetailRetry(unregistered)
        await transport.hold(secondHistory)
        historyRetry.performClick(nil)
        try await akDetailCount(transport, secondHistory, 2)
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.history.loading") != nil }
        #expect(akDetailBusy(page.view) == ["Loading Score History"])
        let secondDeselect = try #require(akDetailView(sheet.view, "fst.profile.deselect") as? NSButton)
        try akJourneyPress(secondDeselect)
        let secondAlert = try #require(sheetWindow.attachedSheet)
        defer { if sheetWindow.attachedSheet === secondAlert { sheetWindow.endSheet(secondAlert) } }
        try akDetailAlertButton(secondAlert, "Deselect Profile").performClick(nil)
        try await akJourneyAwait { sheetWindow.attachedSheet == nil && session.selectedPlayer == nil }
        await transport.release(secondHistory)
        try await akDetailFinished(transport, secondHistory, 2)
        try await akJourneyAwait { akDetailView(page.view, "fst.song-detail.history.loading") == nil }
        #expect(akDetailView(page.view, "fst.song-detail.history.unregistered") == nil)
        #expect(akDetailView(page.view, "fst.song-detail.history.row.0") == nil)
    }

    @Test(arguments: [480, 1120] as [CGFloat])
    func pathsSelectorsStayUsableAcrossWidths(width: CGFloat) async throws {
        let transport = try akDetailFixture()
        let text = "/api/paths/fixture-pulse/Solo_Guitar/expert/data"
        await transport.hold(text)
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let page = akDetailPaths(akDetailContext(session), song: song, mode: .text)
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 700))
        defer { window.close() }
        try await akDetailCount(transport, text, 1)
        #expect(akDetailBusy(page.view) == ["Loading text path"])
        #expect(akDetailView(page.view, "fst.paths.activation.1") == nil)
        let menus = try [("fst.paths.instrument", "Instrument: Lead"), ("fst.paths.difficulty", "Difficulty: Expert"),
                         ("fst.paths.view", "View: Text")].map { id, name in
            let menu = try #require(akDetailView(page.view, id) as? NSPopUpButton)
            #expect(menu.isEnabled && menu.accessibilityLabel() == name)
            #expect(menu.frame.width > 0 && menu.frame.height >= 28)
            #expect(page.view.bounds.insetBy(dx: -1, dy: -1).contains(menu.convert(menu.bounds, to: page.view)))
            return menu
        }
        #expect(menus[2].itemTitles == ["Image", "Text", "Side by Side"])
        menus[2].selectItem(at: 0)
        menus[2].sendAction(menus[2].action, to: menus[2].target)
        #expect(menus[2].accessibilityLabel() == "View: Image")
        await transport.release(text)
        try await akJourneyAwait { akDetailView(page.view, "fst.paths.image") != nil }
        #expect(akDetailView(page.view, "fst.paths.close")?.isHidden == false)
    }

    @Test(arguments: [false, true])
    func pathsRetryReplacesErrorAndOrdersValidatedCards(reduceMotion: Bool) async throws {
        let transport = try akDetailFixture()
        let path = "/api/paths/fixture-pulse/Solo_Guitar/expert/data"
        await transport.fail(path)
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let page = akDetailPaths(akDetailContext(session), song: song, mode: .text, reduceMotion: { reduceMotion })
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akJourneyAwait { akDetailView(page.view, "fst.paths.error") != nil }
        let error = try #require(akDetailView(page.view, "fst.paths.error"))
        let retry = try #require(akDetailButtons(error).first { $0.title == "Retry" })
        #expect(retry.isEnabled && retry.accessibilityRole() == .button)
        #expect(akDetailBusy(page.view).isEmpty)
        await transport.recover(path)
        await transport.hold(path)
        let clock = ContinuousClock()
        let start = clock.now
        // Hold the layer clock so a busy main actor can't skip the entire spinner fade.
        let host = try #require(page.view.layer)
        host.speed = 0
        retry.performClick(nil)
        try await akDetailCount(transport, path, 2)
        try await akJourneyAwait { akDetailBusy(page.view) == ["Loading text path"] }
        #expect(akDetailView(page.view, "fst.paths.error") == nil)
        #expect(akDetailView(page.view, "fst.paths.activation.1") == nil)
        #expect(akDetailView(page.view, "fst.paths.instrument")?.accessibilityLabel() == "Instrument: Lead")
        let spinner = try #require(akDetailSpinners(page.view).first { $0.accessibilityLabel() == "Loading text path" })
        let loading = try #require(spinner.superview?.superview)
        if !reduceMotion {
            try await akJourneyAwait { loading.layer?.animation(forKey: "fst.paths.fade") != nil }
            let animation = try #require(loading.layer?.animation(forKey: "fst.paths.fade") as? CABasicAnimation)
            #expect(animation.duration == PathSwitchTransition.timing(for: .text, reduceMotion: false).fadeSeconds)
            #expect((animation.fromValue as? NSNumber)?.doubleValue == 0)
            #expect((animation.toValue as? NSNumber)?.doubleValue == 1)
        } else {
            #expect(loading.layer?.animation(forKey: "fst.paths.fade") == nil)
        }
        host.speed = 1
        await transport.release(path)
        try await akJourneyAwait {
            guard let content = akDetailView(page.view, "fst.paths.text.Solo_Guitar.expert"),
                  akDetailView(page.view, "fst.paths.activation.2") != nil,
                  let layer = content.layer else { return false }
            return layer.animation(forKey: "fst.paths.fade") == nil
                && (layer.presentation()?.opacity ?? 1) >= 0.99
        }
        let timing = PathSwitchTransition.timing(for: .text, reduceMotion: reduceMotion)
        let elapsed = clock.now - start
        #expect(elapsed >= timing.minimumSpinner + (reduceMotion ? .zero : timing.fade * 2), "retry revealed after \(elapsed)")
        #expect(akDetailBusy(page.view).isEmpty)
        #expect(akDetailView(page.view, "fst.paths.error") == nil)
        let content = try #require(akDetailView(page.view, "fst.paths.text.Solo_Guitar.expert"))
        #expect(content.alphaValue == 1 && content.layer?.opacity == 1)
        let nodes = akJourneyAX(page.view)
        let first = try akDetailIndex(nodes, "fst.paths.activation.1")
        let second = try akDetailIndex(nodes, "fst.paths.activation.2")
        #expect(first < second)
        #expect(nodes[first].name == "Activation 1" && nodes[first].value.contains("green, red"))
        #expect(nodes[first].value.contains("beat 5.5") && nodes[first].value.contains("time 00:02:750"))
        #expect(nodes[second].name == "Activation 2" && nodes[second].value.contains("score 700"))
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test func pathsIndependentSpinnersAndLoadedPanesReadInVisualOrder() async throws {
        let transport = try akDetailFixture()
        let image = "/api/paths/fixture-pulse/Solo_Guitar/expert"
        let text = image + "/data"
        await transport.hold(image)
        await transport.hold(text)
        defer { Task { await transport.releaseAll() } }
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let page = akDetailPaths(akDetailContext(session), song: song, mode: .image)
        let window = akJourneyWindow(page, size: CGSize(width: 1120, height: 700))
        defer { window.close() }
        let mode = try #require(akDetailView(page.view, "fst.paths.view") as? NSPopUpButton)
        mode.selectItem(at: 2)
        mode.sendAction(mode.action, to: mode.target)
        try await akDetailCount(transport, image, 1)
        try await akDetailCount(transport, text, 1)
        try await akJourneyAwait { akDetailBusy(page.view).count == 2 }
        #expect(akDetailBusy(page.view) == ["Loading image path", "Loading text path"])
        let loading = akJourneyAX(page.view)
        let imageLoading = try #require(loading.firstIndex { $0.name == "Loading image path" })
        let textLoading = try #require(loading.firstIndex { $0.name == "Loading text path" })
        #expect(imageLoading < textLoading)
        #expect(akDetailView(page.view, "fst.paths.image") == nil)
        #expect(akDetailView(page.view, "fst.paths.activation.1") == nil)
        await transport.release(image)
        try await akJourneyAwait { akDetailView(page.view, "fst.paths.image") != nil }
        #expect(akDetailBusy(page.view) == ["Loading text path"])
        await transport.release(text)
        try await akJourneyAwait { akDetailView(page.view, "fst.paths.activation.2") != nil }
        #expect(akDetailBusy(page.view).isEmpty)
        let nodes = akJourneyAX(page.view)
        let imageIndex = try akDetailIndex(nodes, "fst.paths.image")
        let textIndex = try akDetailIndex(nodes, "fst.paths.text.Solo_Guitar.expert")
        let activationIndex = try akDetailIndex(nodes, "fst.paths.activation.1")
        #expect(imageIndex < textIndex && textIndex < activationIndex)
        let imageScroll = try akDetailImagePane(page.view)
        let textScroll = try #require(akDetailView(page.view, "fst.paths.text.Solo_Guitar.expert") as? NSScrollView)
        let imagePane = try #require(imageScroll.superview)
        let textPane = try #require(textScroll.superview)
        let panes = try #require(imagePane.superview)
        #expect(textPane.superview === panes)
        let leading = imagePane.convert(imagePane.bounds, to: panes)
        let trailing = textPane.convert(textPane.bounds, to: panes)
        #expect(abs(leading.width - trailing.width) <= 1)
        #expect(leading.maxX <= trailing.minX && abs(panes.bounds.midX - (leading.maxX + trailing.minX) / 2) < 1)
        #expect(abs(leading.minY - trailing.minY) < 1 && abs(leading.height - trailing.height) < 1)
        let picture = try #require(akDetailView(page.view, "fst.paths.image"))
        let bitmap = try nativeHostedImage(picture)
        var orange = 0
        nativeHostedForEachSample(bitmap) { red, green, blue in
            if red > 0.85, green > 0.3, green < 0.55, blue < 0.22 { orange += 1 }
        }
        let scale = CGFloat(bitmap.width) / picture.bounds.width
        let fixtureSamples = (96 * scale / 4).rounded() * (60 * scale / 4).rounded()
        #expect(abs(CGFloat(orange) - fixtureSamples) <= fixtureSamples * 0.1,
                "orange fixture pixels: \(orange) in \(bitmap.width)x\(bitmap.height)")
    }

    @Test(arguments: [CGSize(width: 1280, height: 748), CGSize(width: 400, height: 300)])
    func pathsSheetUsesItsNativeParentContentSize(size: CGSize) async throws {
        let transport = try akDetailFixture()
        let session = try await akDetailSession(transport)
        let song = try await akDetailSong(session)
        let context = akDetailContext(session)
        let navigator = AKDetailNavigator(context)
        context.navigator = navigator
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: size)
        defer { window.close() }
        try await akJourneyAwait { page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" } }
        let action = try #require(page.toolbarActions.first { $0.identifier.rawValue == "fst.song-detail.paths" })
        #expect(page.tryToPerform(action.action, with: nil))
        let sheet = try #require(navigator.sheet as? AKSongPathsController)
        #expect(sheet.preferredContentSize.width == max(560, size.width))
        #expect(sheet.preferredContentSize.height >= max(400, size.height))
        if size.height >= 480 { #expect(sheet.preferredContentSize.height == size.height) }
        #expect(sheet.title == "Paths")
    }
}
#endif
