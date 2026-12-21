#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

private actor AKCatalogueTransport: HTTPTransport {
    enum Catalogue: Sendable, Equatable { case songs, empty, failure, retryAfter }
    enum Chart: Sendable, Equatable { case rows, empty, failure }
    enum Player: Sendable, Equatable { case available, syncing, denied }
    enum Shop: Sendable, Equatable { case ready, failure }
    private var catalogue = Catalogue.songs
    private var chart = Chart.rows
    private var player = Player.available
    private var shop = Shop.ready
    private var publication = 7
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var waiters: [String: [(Int, CheckedContinuation<Void, Never>)]] = [:]
    private(set) var requests: [String] = []
    private var accuracy: Int? = 985_000
    private var combo: Bool? = true
    private var publicationHeader = true
    private var longTitle = false

    func setCatalogue(_ value: Catalogue) { catalogue = value }
    func setChart(_ value: Chart) { chart = value }
    func setPlayer(_ value: Player) { player = value }
    func setShop(_ value: Shop) { shop = value }
    func setPublication(_ value: Int) { publication = value }
    func setAccuracy(_ value: Int?, combo: Bool?) { accuracy = value; self.combo = combo }
    func setPublicationHeader(_ value: Bool) { publicationHeader = value }
    func setLongTitle(_ value: Bool) { longTitle = value }
    func requestCount(_ path: String) -> Int { requests.filter { $0 == path }.count }
    func waitForRequest(_ path: String, minimum: Int) async {
        if requestCount(path) >= minimum { return }
        await withCheckedContinuation { waiters[path, default: []].append((minimum, $0)) }
    }
    func hold(_ path: String) { if held[path] == nil { held[path] = [] } }
    func release(_ path: String) {
        for continuation in held.removeValue(forKey: path) ?? [] { continuation.resume() }
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true
        else { throw FestivalAPIError.invalidResponse }
        let path = url.path
        requests.append(path)
        if let waiting = waiters[path] {
            for (minimum, continuation) in waiting where requestCount(path) >= minimum { continuation.resume() }
            waiters[path] = waiting.filter { requestCount(path) < $0.0 }
        }
        if held[path] != nil {
            await withCheckedContinuation { held[path, default: []].append($0) }
        }
        let header = publicationHeader ? ["X-FST-Publication-Id": String(publication)] : [:]
        if path == "/api/publication" {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(publication),"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":\(publicationHeader),"unreadySurfaces":[]}
            """.utf8))
        }
        if path == "/api/songs" {
            if catalogue == .failure { return HTTPResult(status: 503, data: Data(#"{"status":"catalogue_fixture_failed"}"#.utf8)) }
            if catalogue == .retryAfter {
                return HTTPResult(status: 503, data: Data(#"{"status":"catalogue_fixture_failed"}"#.utf8),
                                  headers: ["Retry-After": "17"])
            }
            let pulse = longTitle ? "Fixture Pulse with a deliberately long catalogue title that must remain whole"
                : "Fixture Pulse"
            let songs = catalogue == .empty ? "[]" : """
            [{"songId":"fixture-pulse","title":"\(pulse)\(publication > 7 ? " \(publication)" : "")","artist":"Synthetic Quartet","year":2024,"durationSeconds":180,
              "difficulty":{"guitar":2,"bass":3}},
             {"songId":"fixture-orbit","title":"Fixture Orbit","artist":"Synthetic Quartet","year":2023,"durationSeconds":160,
              "difficulty":{"guitar":3,"bass":2}}]
            """
            return HTTPResult(status: 200, data: Data("""
            {"count":\(catalogue == .empty ? 0 : 2),"songs":\(songs)}
            """.utf8), headers: header)
        }
        if path == "/api/shop" {
            if shop == .failure { return HTTPResult(status: 503, data: Data(#"{"status":"shop_fixture_failed"}"#.utf8)) }
            return HTTPResult(status: 200, data: Data(#"{"count":0,"songs":[]}"#.utf8), headers: header)
        }
        if path == "/api/player/fixture-player-1" {
            if player == .denied { return HTTPResult(status: 403, data: Data()) }
            if player == .syncing {
                return HTTPResult(status: 202, data: Data("""
                {"accountId":"fixture-player-1","displayName":"Fixture Player 1","status":"syncing",
                 "notYetPublished":true,"totalScores":0,"scores":[]}
                """.utf8), headers: header)
            }
            return HTTPResult(status: 200, data: Data("""
            {"accountId":"fixture-player-1","displayName":"Fixture Player 1","totalScores":1,
             "scores":[{"si":"fixture-pulse","ins":"01","sc":99900,"rk":1,"te":26}]}
            """.utf8), headers: header)
        }
        if path.hasPrefix("/api/leaderboard/"), path.hasSuffix("/bands/all") {
            let song = path.split(separator: "/")[2]
            return HTTPResult(status: 200, data: Data(#"{"songId":"\#(song)","bands":[]}"#.utf8), headers: header)
        }
        if path.hasPrefix("/api/leaderboard/") {
            if chart == .failure { return HTTPResult(status: 503, data: Data(#"{"status":"chart_fixture_failed"}"#.utf8)) }
            let charted = path.split(separator: "/").last.map(String.init) ?? ""
            let song = path.split(separator: "/")[2]
            let entries = chart == .empty ? [] : [
                (1, "fixture-player-1", "Player One"), (2, "fixture-player-2", "Player Two"), (3, "fixture-player-3", "Player Three")
            ]
            let rows = entries.map { rank, account, name in
                let fields = (accuracy.map { ",\"accuracy\":\($0)" } ?? "")
                    + (combo.map { ",\"isFullCombo\":\($0)" } ?? "")
                return #"{"accountId":"\#(account)","displayName":"\#(name)","rank":\#(rank),"score":\#(100_000 - rank)\#(fields)}"#
            }.joined(separator: ",")
            return HTTPResult(status: 200, data: Data("""
            {"songId":"\(song)","instrument":"\(charted)","count":\(entries.count),"localEntries":\(chart == .empty ? 0 : 26),
             "totalEntries":\(chart == .empty ? 0 : 26),"showLeaderboardEntryTotals":true,"entries":[\(rows)]}
            """.utf8), headers: header)
        }
        throw FestivalAPIError.invalidResource
    }
}

@MainActor
private func akCatalogueSession(_ transport: AKCatalogueTransport, player: Bool = false) throws -> FestivalSession {
    let origin = try #require(URL(string: "http://127.0.0.1:8181"))
    let api = try FestivalAPI(baseURL: origin, transport: transport)
    let identity = try player ? SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1")) : nil
    return FestivalSession(factory: { api }, selectionStorage: nil, debugSelectedPlayer: identity)
}

@MainActor
private func akCatalogueContext(_ session: FestivalSession) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, visibleInstruments: [.lead])
}

@MainActor
private func akCatalogueSong(_ index: Int = 1) throws -> Song {
    try JSONDecoder().decode(Song.self, from: Data("""
    {"songId":"fixture-\(index == 1 ? "pulse" : "orbit")","title":"Fixture \(index == 1 ? "Pulse" : "Orbit")",
     "artist":"Synthetic Quartet","year":\(index == 1 ? 2024 : 2023),"durationSeconds":180,"difficulty":{"guitar":2,"bass":3}}
    """.utf8))
}

@MainActor
private func akCatalogueView(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akCatalogueView($0, id) }.first
}

@MainActor
private func akCatalogueText(_ root: NSView) -> [String] {
    let own = (root as? NSTextField).map { [$0.stringValue] } ?? []
    return own.filter { !$0.isEmpty } + root.subviews.flatMap(akCatalogueText)
}

@MainActor
private func akCatalogueControl(_ root: NSView, _ id: String) throws -> NSButton {
    try #require(akCatalogueView(root, id) as? NSButton)
}

/// Hit-test the real page boundary and send native pointer events to the visible row under it.
@MainActor
private func akCatalogueClick(_ page: AKSongsViewController, _ window: NSWindow, _ row: NSView) throws {
    let rect = row.convert(row.bounds, to: page.view)
    let search = try #require(akCatalogueView(page.view, "fst.songs.search"))
    let tool = search.convert(search.bounds, to: page.view)
    let list = try #require(page.primaryList as? AKSongsList)
    let boundary = list.convert(list.bounds, to: page.view)
    let visible = rect.intersection(boundary)
    #expect(tool.minY >= boundary.maxY - 1)
    #expect(!row.isHiddenOrHasHiddenAncestor && visible.height >= 44)
    let point = NSPoint(x: visible.midX, y: visible.maxY - 1)
    #expect(point.y > boundary.maxY - 44 && point.y < visible.maxY, "row: \(rect), list: \(boundary)")
    #expect(point.y < tool.minY)
    let hit = try akCatalogueHit(page, point, row)
    let location = page.view.convert(point, to: nil)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        if type == .leftMouseDown { hit.mouseDown(with: event) } else { hit.mouseUp(with: event) }
    }
}

/// The native hit must belong to the expected row, even when the hit view is a descendant.
/// - Parameters:
///   - page: The page whose native hit-test owns the coordinate.
///   - point: The point in page coordinates.
///   - row: The expected ancestor of the native hit view.
/// - Returns: The native hit view so the caller can dispatch real pointer events.
@MainActor
private func akCatalogueHit(_ page: AKSongsViewController, _ point: NSPoint, _ row: NSView) throws -> NSView {
    let hit = try #require(page.view.hitTest(point))
    var target: NSView? = hit
    while let view = target, view !== row { target = view.superview }
    #expect(target === row)
    return hit
}

/// The painted title's glyph span, in points, not its layout allocation.
@MainActor
private func akCatalogueInkHeight(_ card: NSView, _ field: NSTextField) throws -> CGFloat {
    let rect = CGRect(x: field.frame.minX, y: card.bounds.height - field.frame.maxY,
                      width: field.frame.width, height: field.frame.height)
    let image = try nativeHostedImage(card, in: rect)
    let pixels = NativeHostedPixels(image)
    let bounds = pixels.withBytes { bytes -> (Int, Int) in
        var top = pixels.height, bottom = 0
        for y in 0..<pixels.height {
            for x in 0..<pixels.width {
                let index = (y * pixels.width + x) * 4
                if Int(bytes[index + 3]) > 150 && Int(bytes[index]) > 160
                    && Int(bytes[index + 1]) > 160 && Int(bytes[index + 2]) > 160 {
                    top = min(top, y); bottom = max(bottom, y)
                }
            }
        }
        return (top, bottom)
    }
    guard bounds.0 <= bounds.1 else { return 0 }
    return CGFloat(bounds.1 - bounds.0 + 1) * field.frame.height / CGFloat(image.height)
}

@MainActor
private func akCatalogueEntry(_ id: String, title: String? = nil) -> AKSongsEntry {
    AKSongsEntry(id: id, title: title ?? id, subtitle: "Fixture Artist", detail: nil, artwork: nil,
                 highlight: nil, showsShopMembership: false, action: nil, actionID: nil,
                 identifier: "fst.songs.row.\(id)", accessibility: title ?? id)
}

@MainActor
private func akCatalogueGroups() -> [AKSongsGroup] {
    ["A", "B", "C", "D"].map { id in
        AKSongsGroup(id: id, title: id, entries: (0..<18).map { akCatalogueEntry("\(id)\($0)") })
    }
}

@MainActor
private func akCatalogueScroll(_ list: AKSongsList, section: Int) throws {
    let collection = try #require(list.scrollView.documentView as? NSCollectionView)
    let frame = try #require(collection.collectionViewLayout?.layoutAttributesForSupplementaryView(
        ofKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section))?.frame)
    let clip = list.scrollView.contentView
    var target = clip.bounds
    target.origin.y = max(0, frame.minY - CGFloat(list.quickLinks.activationOffset))
    clip.scroll(to: clip.constrainBoundsRect(target).origin)
    list.scrollView.reflectScrolledClipView(list.scrollView.contentView)
    list.layoutSubtreeIfNeeded()
}

@MainActor
private func akCatalogueLabels(_ list: AKSongsList, section: Int, item: Int) throws -> (heading: NSView, row: NSView) {
    let collection = try #require(list.scrollView.documentView as? NSCollectionView)
    let heading = try #require(collection.supplementaryView(forElementKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section)))
    let row = try #require(collection.item(at: IndexPath(item: item, section: section))?.view)
    return (heading, row)
}

@MainActor
private func akCatalogueLanding(_ list: AKSongsList, section: Int, id: String) throws {
    let collection = try #require(list.scrollView.documentView as? NSCollectionView)
    let frame = try #require(collection.collectionViewLayout?.layoutAttributesForSupplementaryView(
        ofKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section))?.frame)
    let viewport = list.scrollView.contentView.bounds
    let expected = max(0, frame.minY - CGFloat(list.quickLinks.activationOffset))
    #expect(abs(viewport.minY - expected) <= 1)
    let actual = try #require(list.quickLinks.currentFrame(for: id))
    #expect(abs(actual.minY - (frame.minY - viewport.minY)) <= 1)
    #expect(list.quickLinks.isLanded(id) == (section != 0))
}

@MainActor
private func akCatalogueTitleFixture(_ mode: SongSortMode) throws -> (session: FestivalSession, preferences: PagePreferenceStore, suite: String) {
    let fixture = try shopFixtureBytes()
    var envelope = try #require(try JSONSerialization.jsonObject(with: fixture.catalogue) as? [String: Any])
    var songs = try #require(envelope["songs"] as? [[String: Any]])
    let pulse = try #require(songs.firstIndex { $0["songId"] as? String == "fixture-pulse" })
    let orbit = try #require(songs.firstIndex { $0["songId"] as? String == "fixture-orbit" })
    switch mode {
    case .duration:
        songs[pulse]["durationSeconds"] = 45
        songs[orbit]["durationSeconds"] = 200
    case .year:
        songs[orbit]["year"] = 1995
    case .title:
        songs[orbit]["title"] = "Orbit Fixture"
    default: break
    }
    envelope["songs"] = songs
    let transport = HostedShopTransport(scenario: .populated, offers: fixture.offers,
        catalogue: try JSONSerialization.data(withJSONObject: envelope))
    let origin = try #require(URL(string: "http://127.0.0.1:8181"))
    let api = try FestivalAPI(baseURL: origin, transport: transport)
    let suite = "fst.tests.ak-catalogue-titles.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let preferences = PagePreferenceStore(defaults: defaults)
    preferences.set(PagePreferences.songsSort, SongsSortPreference(mode: mode, ascending: true))
    return (FestivalSession(factory: { api }), preferences, suite)
}

@MainActor
private func akCataloguePaintedHeading(_ heading: NSView) throws -> (ratio: Double, ink: Int) {
    let field = try #require(heading.subviews.compactMap { $0 as? NSTextField }.first)
    let font = try #require(field.font)
    let width = min(field.bounds.width, ceil((field.stringValue as NSString).size(withAttributes: [.font: font]).width) + 8)
    let crop = CGRect(x: field.frame.minX, y: field.frame.minY, width: width, height: field.frame.height)
    let host = try #require(heading.window?.contentView)
    let pixels = NativeHostedPixels(try nativeHostedCache(host, in: heading.convert(crop, to: host)))
    var luminances: [Double] = []
    func linear(_ value: UInt8) -> Double {
        let value = Double(value) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    pixels.withBytes { bytes in
        for index in stride(from: 0, to: bytes.count, by: 4) where bytes[index + 3] > 150 {
            luminances.append(0.2126 * linear(bytes[index]) + 0.7152 * linear(bytes[index + 1]) + 0.0722 * linear(bytes[index + 2]))
        }
    }
    luminances.sort()
    let surface = try #require(luminances.indices.contains(luminances.count / 2) ? luminances[luminances.count / 2] : nil)
    let text = try #require(luminances.indices.contains(luminances.count * 99 / 100) ? luminances[luminances.count * 99 / 100] : nil)
    return ((text + 0.05) / (surface + 0.05), luminances.filter { $0 > surface * 3 + 0.01 }.count)
}

// MARK: - Catalogue

@MainActor
@Suite(.serialized)
struct AKCatalogueEquivalenceTests {
    @Test func catalogueLoadingEmptyFailureAndRetryAreNative() async throws {
        let transport = AKCatalogueTransport()
        await transport.hold("/api/songs")
        let session = try akCatalogueSession(transport)
        let page = AKSongsViewController(context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.loading") != nil }
        let loading = try #require(akCatalogueView(page.view, "fst.songs.loading"))
        #expect(akCatalogueText(loading).contains("Loading Songs…"))
        #expect(akJourneyAX(loading).contains { $0.role == "AXBusyIndicator" && $0.name == "Loading Songs…" })
        #expect(akCatalogueView(page.view, "fst.songs.retry")?.isHidden == true)
        await transport.setCatalogue(.failure)
        await transport.release("/api/songs")
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.failed") != nil }
        let failure = try #require(akCatalogueView(page.view, "fst.songs.failed"))
        #expect(!failure.isHiddenOrHasHiddenAncestor)
        #expect(akJourneyAX(failure).contains { $0.role == "AXButton" && $0.name == "Retry" })
        await transport.setCatalogue(.empty)
        let retry = try akCatalogueControl(failure, "fst.status.retry")
        try akJourneyPress(retry)
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.empty") != nil }
        #expect(akCatalogueText(try #require(akCatalogueView(page.view, "fst.songs.empty"))).contains("No Results"))
        #expect(akCatalogueView(page.view, "fst.songs.search")?.isHidden == false)
    }

    @Test func catalogueRetainedRefreshAndEmptySearchExposeNoticesAndRetry() async throws {
        let transport = AKCatalogueTransport()
        let session = try akCatalogueSession(transport)
        let page = AKSongsViewController(context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.row.fixture-pulse") != nil }
        try await akJourneyAwait { session.currentShop != nil }
        await transport.setCatalogue(.failure)
        await page.refresh()
        try await akJourneyAwait { akCatalogueText(page.view).contains { $0.contains("Songs updates paused:") } }
        let initial = akCatalogueText(page.view).filter { $0.contains("Songs updates paused:") }
        #expect(initial.count == 1)
        #expect(akCatalogueView(page.view, "fst.songs.row.fixture-pulse") != nil)
        #expect(akCatalogueView(page.view, "fst.songs.row.fixture-orbit") != nil)
        await transport.setCatalogue(.songs)
        await page.refresh()
        try await akJourneyAwait { !akCatalogueText(page.view).contains { $0.contains("Songs updates paused:") } }
        let field = try #require(akCatalogueView(page.view, "fst.songs.search") as? NSSearchField)
        field.stringValue = "no-such-track"
        field.sendAction(field.action, to: field.target)
        try await akJourneyAwait { akCatalogueText(page.view).contains("No Results for \"no-such-track\"") }
        #expect(akCatalogueText(page.view).contains("Try a different search."))
        #expect(akCatalogueView(page.view, "fst.songs.shop")?.isHidden == false)
        #expect(!akJourneyAX(page.view).contains { $0.id == "fst.songs.row.fixture-pulse" })
        await transport.setCatalogue(.failure)
        await page.refresh()
        try await akJourneyAwait { akCatalogueText(page.view).contains { $0.contains("Songs updates paused:") } }
        #expect(akCatalogueText(page.view).contains("No Results for \"no-such-track\""))
        await transport.setCatalogue(.retryAfter)
        await page.refresh()
        try await akJourneyAwait { akCatalogueText(page.view).contains { $0.contains("17 seconds") } }
        #expect(!akCatalogueText(page.view).contains { $0.hasSuffix("temporarily unavailable. Try again.") })
        #expect(akCatalogueText(page.view).contains("No Results for \"no-such-track\""))
    }

    @Test func heldCatalogueRefreshRestartsOnReturnWithoutLosingTheRetainedRows() async throws {
        let transport = AKCatalogueTransport()
        let session = try akCatalogueSession(transport)
        let page = AKSongsViewController(context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.row.fixture-pulse") != nil && session.currentShop != nil }
        let baseline = await transport.requestCount("/api/songs")
        let revision = session.publicationRevision
        await transport.hold("/api/songs")
        let first = Task { await page.refresh() }
        await transport.waitForRequest("/api/songs", minimum: baseline + 1)
        try await akJourneyAwait { akCatalogueText(page.view).contains("Updating Songs…") }
        let row = try #require(akCatalogueView(page.view, "fst.songs.row.fixture-pulse"))
        page.viewDidDisappear()
        page.viewDidAppear()
        await transport.waitForRequest("/api/songs", minimum: baseline + 2)
        #expect(session.publicationRevision == revision)
        #expect(akCatalogueView(page.view, "fst.songs.row.fixture-pulse") === row)
        await transport.release("/api/songs")
        await first.value
        try await akJourneyAwait { akCatalogueText(page.view).contains("2 Songs") }
        #expect(!akCatalogueText(page.view).contains("Updating Songs…"))
        #expect(akCatalogueView(page.view, "fst.songs.row.fixture-orbit") != nil)
        #expect(await transport.requestCount("/api/songs") == baseline + 2)
    }

    @Test func heldShopAndPlayerReadsResumeIndependentlyWhenSongsReturns() async throws {
        let transport = AKCatalogueTransport()
        await transport.hold("/api/shop")
        await transport.hold("/api/player/fixture-player-1")
        let session = try akCatalogueSession(transport, player: true)
        let page = AKSongsViewController(context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        await transport.waitForRequest("/api/shop", minimum: 1)
        await transport.waitForRequest("/api/player/fixture-player-1", minimum: 1)
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.row.fixture-pulse") != nil }
        #expect(session.currentShop == nil && session.playerLoadState == .loading)
        page.viewDidDisappear()
        page.viewDidAppear()
        await transport.waitForRequest("/api/shop", minimum: 2)
        await transport.waitForRequest("/api/player/fixture-player-1", minimum: 2)
        await transport.release("/api/shop")
        await transport.release("/api/player/fixture-player-1")
        try await akJourneyAwait { session.currentShop != nil && session.playerLoadState == .available }
        #expect(await transport.requestCount("/api/shop") == 2)
        #expect(await transport.requestCount("/api/player/fixture-player-1") == 2)
        #expect(await transport.requestCount("/api/songs") == 1)
    }

    @Test(arguments: [false, true])
    func concurrentScoreShopAndCatalogueNoticesKeepNamedReachableRetries(denied: Bool) async throws {
        let suite = "fst.tests.ak-catalogue-notices.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = PagePreferenceStore(defaults: defaults)
        preferences.set(PagePreferences.songsGeneralFilter, try SongGeneralFilter(shop: .availableOnly).encoded())
        preferences.set(PagePreferences.songsPlayerScoreFilter, try SongPlayerScoreFilter(hasFCs: [.lead]).encoded())
        let transport = AKCatalogueTransport()
        await transport.setPlayer(denied ? .denied : .syncing)
        await transport.setShop(.failure)
        let session = try akCatalogueSession(transport, player: true)
        let page = AKSongsViewController(context: akCatalogueContext(session), preferences: preferences, textScale: 1.75)
        let window = akJourneyWindow(page, size: CGSize(width: 420, height: 520))
        defer { window.close() }
        try await akJourneyAwait { session.shopError != nil && (denied ? session.playerError != nil : session.playerLoadState == .syncing) }
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.row.fixture-pulse") != nil }
        await transport.setCatalogue(.failure)
        await page.refresh()
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.refresh-error") != nil }
        let ids = ["fst.songs.refresh-error", "fst.songs.score-filter-paused", "fst.songs.filter-paused",
                   "fst.songs.profile-status", "fst.songs.retry-player", "fst.songs.shop-error", "fst.songs.retry-shop"]
        let nodes = akJourneyAX(page.view)
        var positions: [Int] = []
        for id in ids {
            let view = try #require(akCatalogueView(page.view, id))
            #expect(!view.isHiddenOrHasHiddenAncestor)
            let index = try #require(nodes.firstIndex { $0.id == id && $0.isElement })
            positions.append(index)
            #expect(nodes[index].role == (id.hasSuffix("retry-player") || id.hasSuffix("retry-shop") ? "AXButton" : "AXStaticText"))
        }
        #expect(positions == positions.sorted())
        #expect(nodes[positions[1]].name.contains("Player score filters paused until player scores match these songs"))
        #expect(nodes[positions[2]].name.contains("Item Shop filters paused"))
        #expect(nodes[positions[3]].name.contains(denied ? "Player scores unavailable" : "Player scores are syncing"))
        #expect(akCatalogueView(page.view, "fst.songs.row.fixture-pulse") != nil)
        #expect(akCatalogueView(page.view, "fst.songs.row.fixture-orbit") != nil)
        let scroll = try #require(akCatalogueView(page.view, "fst.songs.notices") as? NSScrollView)
        let document = try #require(scroll.documentView)
        #expect(document.frame.height > scroll.contentView.bounds.height)
        let shop = try akCatalogueControl(page.view, "fst.songs.retry-shop")
        shop.scrollToVisible(shop.bounds)
        scroll.layoutSubtreeIfNeeded()
        let frame = shop.convert(shop.bounds, to: scroll.contentView)
        #expect(frame.minY >= scroll.contentView.bounds.minY - 1 && frame.maxY <= scroll.contentView.bounds.maxY + 1)
        #expect(frame.height >= 28)
        await transport.setShop(.ready)
        let shopRequests = await transport.requestCount("/api/shop")
        try akJourneyPress(shop)
        try await akJourneyAwait { session.currentShop != nil && session.shopError == nil }
        #expect(await transport.requestCount("/api/shop") > shopRequests)
        #expect(akCatalogueView(page.view, "fst.songs.refresh-error") != nil)
        #expect(akCatalogueView(page.view, "fst.songs.score-filter-paused") != nil)
        try await akJourneyAwait {
            page.primaryList?.selectionCount == 0 && akCatalogueText(page.view).contains("No Results")
                && !akJourneyAX(page.view).contains { $0.id == "fst.songs.row.fixture-pulse" && $0.isElement }
        }
        let player = try akCatalogueControl(page.view, "fst.songs.retry-player")
        player.scrollToVisible(player.bounds)
        let playerRequests = await transport.requestCount("/api/player/fixture-player-1")
        await transport.setPlayer(.available)
        try akJourneyPress(player)
        try await akJourneyAwait { session.playerLoadState == .available }
        #expect(await transport.requestCount("/api/player/fixture-player-1") > playerRequests)
        #expect(akCatalogueView(page.view, "fst.songs.refresh-error") != nil)
        #expect(akCatalogueView(page.view, "fst.songs.score-filter-paused") == nil)
    }

    @Test func nativeAnonymousInstrumentSelectionDoesNotAddADifficultyMeter() async throws {
        let transport = AKCatalogueTransport()
        let session = try akCatalogueSession(transport)
        let page = AKSongsViewController(context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        let id = "fst.songs.row.fixture-pulse"
        try await akJourneyAwait { akCatalogueView(page.view, id) != nil && session.currentShop != nil }
        func rowPixels(contrast: Bool) throws -> Data {
            page.view.layoutSubtreeIfNeeded()
            let row = try #require(akCatalogueView(page.view, id) as? AKCardView)
            row.surfaceSettings = { (false, contrast, false, false) }
            let pixels = NativeHostedPixels(try nativeHostedImage(row))
            return pixels.withBytes { Data(buffer: $0) }
        }
        let before = try #require(akCatalogueView(page.view, id)?.accessibilityLabel())
        let ordinary = try rowPixels(contrast: false)
        #expect(before.contains("Synthetic Quartet") && !before.lowercased().contains("difficulty"))
        NotificationCenter.default.post(name: .akSongsPresetApplied, object: session, userInfo: ["instrument": Instrument.lead.rawValue])
        try await akJourneyAwait { akCatalogueView(page.view, id) != nil }
        let after = try #require(akCatalogueView(page.view, id)?.accessibilityLabel())
        #expect(after == before)
        #expect(!akCatalogueText(page.view).contains { $0.lowercased().contains("difficulty") })
        let metered = try rowPixels(contrast: false)
        #expect(metered == ordinary, "\(ordinary.count) versus \(metered.count) bytes")
        #expect(try rowPixels(contrast: true) != ordinary)
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func nativePublicationRetainsRowsAndClickThroughUntilNewRowsArrive(scale: CGFloat) async throws {
        let transport = AKCatalogueTransport()
        let session = try akCatalogueSession(transport)
        let page = AKSongsViewController(context: akCatalogueContext(session), textScale: scale)
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.row.fixture-pulse") != nil }
        try await akJourneyAwait { session.currentShop != nil }
        let list = try #require(page.primaryList as? AKSongsList)
        var activated: [String] = []
        list.onActivate = { activated.append($0) }
        await transport.hold("/api/shop")
        await transport.setPublication(8)
        let refresh = Task { @MainActor in try await session.refreshPublication() }
        try await akJourneyAwait { session.pendingPublicationId == 8 }
        #expect(session.publicationId == 7)
        #expect(akCatalogueView(page.view, "fst.songs.row.fixture-pulse")?.accessibilityLabel()?.contains("Fixture Pulse") == true)
        #expect(!akJourneyAX(page.view).contains { $0.role == "AXBusyIndicator" })
        #expect(akCatalogueView(page.view, "fst.songs.search")?.isHidden == false)
        let pulseRow = try #require(akCatalogueView(page.view, "fst.songs.row.fixture-pulse"))
        let row = try #require(akCatalogueView(page.view, "fst.songs.row.fixture-orbit"))
        let pulseFirst = pulseRow.convert(pulseRow.bounds, to: page.view).maxY > row.convert(row.bounds, to: page.view).maxY
        try akCatalogueClick(page, window, pulseFirst ? pulseRow : row)
        #expect(activated == [pulseFirst ? "fixture-pulse" : "fixture-orbit"])
        let other = pulseFirst ? row : pulseRow
        #expect(other.accessibilityPerformPress())
        #expect(activated == (pulseFirst ? ["fixture-pulse", "fixture-orbit"] : ["fixture-orbit", "fixture-pulse"]))
        await transport.release("/api/shop")
        _ = try await refresh.value
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.row.fixture-pulse")?.accessibilityLabel()?.contains("Fixture Pulse 8") == true }
        #expect(session.publicationId == 8)
        #expect(!akJourneyAX(page.view).contains { $0.role == "AXBusyIndicator" })
        let nodes = akJourneyAX(page.view).filter { $0.role == "AXButton" }
        let pulse = try #require(nodes.firstIndex { $0.id == "fst.songs.row.fixture-pulse" })
        let orbit = try #require(nodes.firstIndex { $0.id == "fst.songs.row.fixture-orbit" })
        #expect(orbit < pulse)
        #expect(nodes[orbit].name == "Fixture Orbit, Synthetic Quartet · 2023 · 2:40")
        #expect(nodes[pulse].name == "Fixture Pulse 8, Synthetic Quartet · 2024 · 3:00")
    }

    @Test func nativePublicationKeepsTheWholeEnlargedRowTitleBeforeAndAfterReplacement() async throws {
        let title = "Fixture Pulse with a deliberately long catalogue title that must remain whole"
        var heights: [CGFloat] = []
        var ink: [CGFloat] = []
        for scale in [CGFloat(1), 1.75] {
            let transport = AKCatalogueTransport()
            await transport.setLongTitle(true)
            let session = try akCatalogueSession(transport)
            let page = AKSongsViewController(context: akCatalogueContext(session), textScale: scale)
            let window = akJourneyWindow(page, size: CGSize(width: 420, height: 720))
            defer { window.close() }
            try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.row.fixture-pulse") != nil }
            try await akJourneyAwait { session.currentShop != nil }
            for publication in [7, 8] {
                if publication == 8 {
                    await transport.hold("/api/shop")
                    await transport.setPublication(8)
                    let refresh = Task { @MainActor in try await session.refreshPublication() }
                    try await akJourneyAwait { session.pendingPublicationId == 8 }
                    #expect(akCatalogueView(page.view, "fst.songs.row.fixture-pulse")?.accessibilityLabel() == "\(title), Synthetic Quartet · 2024 · 3:00")
                    await transport.release("/api/shop")
                    _ = try await refresh.value
                    try await akJourneyAwait {
                        akCatalogueView(page.view, "fst.songs.row.fixture-pulse")?.accessibilityLabel()?.hasPrefix("\(title) 8,") == true
                    }
                }
                let value = publication == 7 ? title : "\(title) 8"
                let card = try #require(akCatalogueView(page.view, "fst.songs.row.fixture-pulse"))
                let field = try #require(card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == value })
                let font = try #require(field.font)
                let ideal = (value as NSString).boundingRect(with: NSSize(width: field.frame.width, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height
                #expect(field.maximumNumberOfLines == (scale == 1 ? 1 : 0))
                #expect(field.lineBreakMode == (scale == 1 ? .byTruncatingTail : .byWordWrapping))
                #expect(field.frame.minX >= 0 && field.frame.maxX <= card.bounds.width)
                #expect(field.frame.minY >= 0 && field.frame.maxY <= card.bounds.height)
                #expect(card.accessibilityLabel() == "\(value), Synthetic Quartet · 2024 · 3:00")
                let painted = try akCatalogueInkHeight(card, field)
                #expect(painted > 5)
                if publication == 7 { ink.append(painted) }
                if scale > 1 {
                    #expect(field.frame.height >= ceil(ideal) - 1 && ideal > 35)
                    #expect(field.frame.height > 20)
                    #expect(font.pointSize > NSFont.preferredFont(forTextStyle: .headline).pointSize * 1.6)
                    #expect(painted > ink[0] * 1.35)
                }
                if publication == 7 { heights.append(field.frame.height) }
            }
        }
        #expect(heights.count == 2 && heights[1] > heights[0] * 1.35)
        #expect(ink.count == 2 && ink[1] > ink[0] * 1.35)
    }

    @Test func nativeSelectedPlayerLoadingSyncDeniedAndRecoveryStayNonAnonymous() async throws {
        let transport = AKCatalogueTransport()
        await transport.hold("/api/player/fixture-player-1")
        let session = try akCatalogueSession(transport, player: true)
        let page = AKSongsViewController(context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.row.fixture-pulse") != nil }
        #expect(session.selectedPlayer?.accountId == "fixture-player-1" && session.playerLoadState == .loading)
        #expect(akCatalogueText(page.view).contains { $0.contains("Loading") })
        await transport.setPlayer(.syncing)
        await transport.release("/api/player/fixture-player-1")
        try await akJourneyAwait { session.playerLoadState == .syncing && akCatalogueText(page.view).contains { $0.contains("Player scores are syncing") } }
        #expect(akCatalogueView(page.view, "fst.songs.retry-player")?.isHidden == false)
        await transport.setPlayer(.denied)
        let retry = try akCatalogueControl(page.view, "fst.songs.retry-player")
        try akJourneyPress(retry)
        try await akJourneyAwait { if case .failed = session.playerLoadState { true } else { false } }
        try await akJourneyAwait { akCatalogueText(page.view).contains { $0.contains("Player scores unavailable") } }
        #expect(akCatalogueView(page.view, "fst.songs.retry-player")?.isHidden == false)
        #expect(await transport.requestCount("/api/player/fixture-player-1") == 2)
        await transport.setPlayer(.available)
        let recover = try akCatalogueControl(page.view, "fst.songs.retry-player")
        try akJourneyPress(recover)
        try await akJourneyAwait { session.playerLoadState == .available }
        try await akJourneyAwait { akCatalogueText(page.view).contains { $0.contains("Lead, scored") || $0.contains("99,900") || $0.contains("99900") } }
        #expect(await transport.requestCount("/api/player/fixture-player-1") == 3)
        #expect(!akCatalogueText(page.view).contains { $0.contains("Player scores unavailable") })
    }

    @Test func invalidStoredIdentityOffersNativeProfileRecovery() async throws {
        let suiteName = "fst-catalogue-tests-\(UUID().uuidString)"
        let storage = try #require(UserDefaults(suiteName: suiteName))
        defer { storage.removePersistentDomain(forName: suiteName) }
        storage.set(Data(#"{"accountId":"../other","displayName":"Untrusted"}"#.utf8),
                    forKey: SelectedPlayerIdentity.storageKey)
        let origin = try #require(URL(string: "http://127.0.0.1:8181"))
        let api = try FestivalAPI(baseURL: origin, transport: AKCatalogueTransport())
        let session = FestivalSession(factory: { api }, selectionStorage: storage)
        let page = AKSongsViewController(context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akCatalogueView(page.view, "fst.songs.choose-profile")?.isHidden == false }
        #expect(session.selectedPlayer == nil)
        #expect(session.playerError == FestivalAPIError.invalidSelectedProfile.localizedDescription)
        #expect(storage.data(forKey: SelectedPlayerIdentity.storageKey) == nil)
        let choose = try akCatalogueControl(page.view, "fst.songs.choose-profile")
        #expect(!choose.isHiddenOrHasHiddenAncestor && choose.title == "Choose Profile")
        #expect(akCatalogueText(page.view).contains { $0.contains(FestivalAPIError.invalidSelectedProfile.localizedDescription) })
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.songs.choose-profile" && $0.role == "AXButton" && $0.name == "Choose Profile" })
    }

    @Test(arguments: [1, 2])
    func detailHostsDistinctSongAndPreviewStates(_ number: Int) async throws {
        let transport = AKCatalogueTransport()
        if number == 2 { await transport.setChart(.empty) }
        let session = try akCatalogueSession(transport)
        let song = try akCatalogueSong(number)
        let page = AKSongDetailPage(song: song, context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 720, height: 800))
        defer { window.close() }
        try await akJourneyAwait {
            akCatalogueView(page.view, "fst.song-detail.hero-title") != nil
                && akCatalogueText(page.view).contains { $0.contains(number == 1 ? "Player One" : "When scores are submitted for Lead") }
        }
        #expect(akCatalogueText(page.view).contains(song.title))
        if number == 1 {
            #expect(akCatalogueText(page.view).contains { $0.contains("Player One") })
            #expect(akCatalogueView(page.view, "fst.song-detail.leaderboard.Solo_Guitar") != nil)
        } else {
            #expect(akCatalogueText(page.view).contains { $0.contains("When scores are submitted for Lead") })
            #expect(!akCatalogueText(page.view).contains { $0.contains("Player One") })
        }
    }

    @Test func detailFailedPreviewRetriesItsOwnChart() async throws {
        let transport = AKCatalogueTransport()
        await transport.setChart(.failure)
        let session = try akCatalogueSession(transport)
        let page = AKSongDetailPage(song: try akCatalogueSong(), context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 720, height: 800))
        defer { window.close() }
        try await akJourneyAwait { akCatalogueText(page.view).contains("Scores unavailable") }
        let card = try #require(akCatalogueView(page.view, "fst.song-detail.card.Solo_Guitar"))
        #expect(akCatalogueText(card).contains("Scores unavailable"))
        #expect(akCatalogueView(card, "fst.song-detail.leaderboard.Solo_Guitar") != nil)
        await transport.setChart(.rows)
        await transport.hold("/api/leaderboard/fixture-pulse/Solo_Guitar")
        let retry = try akCatalogueControl(card, "fst.status.retry")
        try akJourneyPress(retry)
        try await akJourneyAwait { akCatalogueText(page.view).contains("Loading Lead scores") }
        let loading = try #require(akCatalogueView(page.view, "fst.song-detail.card.Solo_Guitar"))
        #expect(akJourneyAX(loading).contains { $0.role == "AXBusyIndicator" && $0.name == "Loading Lead scores" })
        await transport.release("/api/leaderboard/fixture-pulse/Solo_Guitar")
        try await akJourneyAwait { akCatalogueView(page.view, "fst.song-detail.preview-row.Solo_Guitar.fixture-player-1") != nil }
        #expect(!akCatalogueText(page.view).contains("Scores unavailable"))
    }

    @Test(arguments: [false, true])
    func soloBoardLoadingEmptyAndLivePublicationHaveNoLegacyWarning(_ unpinned: Bool) async throws {
        let transport = AKCatalogueTransport()
        await transport.setPublicationHeader(!unpinned)
        await transport.setChart(.empty)
        await transport.hold("/api/leaderboard/fixture-pulse/Solo_Guitar")
        let session = try akCatalogueSession(transport)
        let page = AKSongLeaderboardViewController(context: akCatalogueContext(session), song: try akCatalogueSong(),
                                                   instrument: .lead, page: 1, focus: false)
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 600))
        defer { window.close() }
        try await akJourneyAwait { akCatalogueView(page.view, "fst.song-leaderboard.loading") != nil }
        #expect(akJourneyAX(page.view).contains { $0.role == "AXBusyIndicator" && $0.name == "Loading leaderboard" })
        await transport.release("/api/leaderboard/fixture-pulse/Solo_Guitar")
        try await akJourneyAwait { akCatalogueView(page.view, "fst.song-leaderboard.empty") != nil }
        #expect(akCatalogueText(page.view).contains("No ranked players yet"))
        #expect(akCatalogueView(page.view, "fst.song-leaderboard.header") != nil)
        #expect(!akCatalogueText(page.view).contains { $0.lowercased().contains("publication unverified") || $0.lowercased().contains("offline") })
        #expect(await transport.requestCount("/api/leaderboard/fixture-pulse/Solo_Guitar") == 1)
        await transport.setChart(.rows)
        await page.refresh()
        try await akJourneyAwait { page.table.rows.count == 3 }
        #expect(page.table.rows.first?.rank == 1)
        #expect(await transport.requestCount("/api/leaderboard/fixture-pulse/Solo_Guitar") == 2)
        #expect(!akCatalogueText(page.view).contains { $0.lowercased().contains("publication unverified") || $0.lowercased().contains("offline") })
    }

    @Test func nativeShellOpensDistinctSongDetailAndFullLeaderboard() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let context = akCatalogueContext(session)
        let stack = AKSectionStack(section: .songs, context: context)
        let window = akJourneyWindow(stack, size: CGSize(width: 720, height: 700))
        defer { window.close() }
        let song = try akCatalogueSong()
        context.model.navigation.push(.songDetail(song))
        stack.apply(width: 720)
        #expect(stack.top is AKSongDetailPage)
        #expect(akCatalogueView(stack.view, "fst.song-detail.loading") != nil)
        context.model.navigation.push(.songLeaderboard(song, .lead, 1))
        stack.apply(width: 720)
        #expect(stack.top is AKSongLeaderboardViewController)
        #expect(akCatalogueView(stack.view, "fst.song-leaderboard.header") != nil)
        #expect(akCatalogueView(stack.view, "fst.song-detail.loading") == nil)
        #expect(akCatalogueView(stack.view, "fst.song-leaderboard.loading") != nil)
    }

    @Test func detailPreviewActionStaysAfterRowsInsideTheNativeCard() async throws {
        let transport = AKCatalogueTransport()
        let session = try akCatalogueSession(transport)
        let page = AKSongDetailPage(song: try akCatalogueSong(), context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 720, height: 800))
        defer { window.close() }
        let id = "fst.song-detail.leaderboard.Solo_Guitar"
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            return akCatalogueView(page.view, id) != nil
        }
        let button = try akCatalogueControl(page.view, id)
        let row = try #require(akCatalogueView(page.view, "fst.song-detail.preview-row.Solo_Guitar.fixture-player-3"))
        let card = try #require(button.superview?.superview)
        let buttonFrame = button.convert(button.bounds, to: card)
        let rowFrame = row.convert(row.bounds, to: card)
        #expect(buttonFrame.minY >= rowFrame.maxY + 7)
        #expect(buttonFrame.minX >= card.bounds.minX + 9 && buttonFrame.maxX <= card.bounds.maxX - 9)
        #expect(buttonFrame.minY >= card.bounds.minY + 9)
        #expect(button.bounds.height >= 48 && button.accessibilityLabel() == "View Full Leaderboard, Lead")
        let nodes = akJourneyAX(card)
        let action = try #require(nodes.firstIndex { $0.id == id })
        let last = try #require(nodes.firstIndex { $0.id == "fst.song-detail.preview-row.Solo_Guitar.fixture-player-3" })
        #expect(last < action)
    }

    @Test(arguments: [0, 1, 2, 3, 4])
    func detailScoreAccuracyAnnouncesDistinctSourceStates(_ scenario: Int) async throws {
        let transport = AKCatalogueTransport()
        switch scenario {
        case 0: await transport.setAccuracy(nil, combo: nil)
        case 1: await transport.setAccuracy(985_000, combo: nil)
        case 2: await transport.setAccuracy(0, combo: false)
        case 3: await transport.setAccuracy(985_000, combo: true)
        default: await transport.setAccuracy(nil, combo: true)
        }
        let session = try akCatalogueSession(transport)
        let page = AKSongDetailPage(song: try akCatalogueSong(), context: akCatalogueContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 720, height: 800))
        defer { window.close() }
        let rowID = "fst.song-detail.preview-row.Solo_Guitar.fixture-player-1"
        try await akJourneyAwait { akCatalogueView(page.view, rowID) != nil }
        let row = try #require(akCatalogueView(page.view, rowID))
        let spoken = try #require(row.accessibilityLabel())
        #expect(spoken.contains("accuracy") == [1, 2, 3].contains(scenario))
        #expect(spoken.contains("full combo") == [3, 4].contains(scenario))
        if scenario == 2 { #expect(spoken.contains("0")) }
    }

    @Test func nativeSectionNavigationLandsHeadingsAndRowsInOrder() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let list = AKSongsList(identifier: "fst.songs.list")
        let controller = NSViewController()
        controller.view = list
        let window = akJourneyWindow(controller, size: CGSize(width: 640, height: 320))
        defer { window.close() }
        list.update(akCatalogueGroups(), session: session)
        list.layoutSubtreeIfNeeded()
        let links = list.quickLinks
        #expect(links.sections.map(\.id) == ["A", "B", "C", "D"])
        for section in [2, 1, 3, 0] {
            list.jump(to: ["A", "B", "C", "D"][section])
            list.layoutSubtreeIfNeeded()
            #expect(list.copyText == "\(["A", "B", "C", "D"][section])0")
            try akCatalogueLanding(list, section: section, id: ["A", "B", "C", "D"][section])
            #expect(links.activeID == ["A", "B", "C", "D"][section])
            let views = try akCatalogueLabels(list, section: section, item: 0)
            #expect(views.heading.accessibilityRoleDescription() == "heading")
            #expect(views.heading.accessibilityLabel() == ["A", "B", "C", "D"][section])
            #expect(views.row.bounds.height >= 44)
            let heading = views.heading.convert(views.heading.bounds, to: list)
            let row = views.row.convert(views.row.bounds, to: list)
            #expect(heading.maxY >= row.maxY && heading.minY >= row.minY)
            #expect(heading.minY - row.maxY >= 0 && heading.minY - row.maxY <= 12)
            let field = try #require(views.heading.subviews.compactMap { $0 as? NSTextField }.first)
            #expect(field.bounds.height >= (field.font?.pointSize ?? 0))
            var colors: (NSColor?, NSColor?) = (nil, nil)
            window.appearance?.performAsCurrentDrawingAppearance {
                colors = ((field.textColor ?? .labelColor).usingColorSpace(.sRGB), window.backgroundColor.usingColorSpace(.sRGB))
            }
            if let foreground = colors.0, let background = colors.1 {
                func luminance(_ color: NSColor) -> Double {
                    func channel(_ value: CGFloat) -> Double {
                        let value = Double(value)
                        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
                    }
                    return 0.2126 * channel(color.redComponent) + 0.7152 * channel(color.greenComponent) + 0.0722 * channel(color.blueComponent)
                }
                let values = [luminance(foreground), luminance(background)].sorted()
                #expect((values[1] + 0.05) / (values[0] + 0.05) >= 4.5)
            }
        }
        list.selectedIndex = nil
        list.nextSection(true)
        #expect(list.copyText == "A0")
        list.nextSection(true)
        #expect(list.copyText == "B0")
        list.nextSection(false)
        #expect(list.copyText == "A0")
    }

    @Test func nativeYearQuickLinksLandDecadesAndReturnToTheFirst() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let songs = try (0..<18).map { index in
            let group = index / 6
            let id = index % 6 == 0 ? ["old", "middle", "new"][group] : "fixture-\(index)"
            let title = index % 6 == 0 ? ["Old", "Middle", "New"][group] : "Fixture \(index)"
            return try JSONDecoder().decode(Song.self, from: Data("""
            {"songId":"\(id)","title":"\(title)","artist":"Fixture","year":\([2001, 2012, 2024][group])}
            """.utf8))
        }
        let buckets = SongCatalogSort.yearSections(songs)
        let groups = try #require(SongsPipeline.listGroups(indexSections: nil, shopSections: nil,
                                                           durationSections: nil, yearSections: buckets))
        let list = AKSongsList(identifier: "fst.songs.list")
        let controller = NSViewController()
        controller.view = list
        let window = akJourneyWindow(controller, size: CGSize(width: 640, height: 320))
        defer { window.close() }
        list.update(groups.map { group in
            AKSongsGroup(id: group.quickLink?.id ?? String(describing: group.id), title: group.label,
                         entries: group.songs.map { akCatalogueEntry($0.songId, title: $0.title) })
        }, session: session)
        list.layoutSubtreeIfNeeded()
        let links = list.quickLinks
        #expect(links.sections.map(\.title) == ["2000s", "2010s", "2020s"])
        for (index, decade) in [2, 1, 0].enumerated() {
            let id = "year:\([2020, 2010, 2000][index])"
            list.jump(to: id)
            list.layoutSubtreeIfNeeded()
            #expect(links.activeID == id)
            try akCatalogueLanding(list, section: decade, id: id)
            #expect(list.copyText == ["New", "Middle", "Old"][index])
            let heading = try akCatalogueLabels(list, section: decade, item: 0).heading
            #expect(heading.accessibilityRoleDescription() == "heading")
            #expect(heading.accessibilityLabel() == ["2020s", "2010s", "2000s"][index])
        }
    }

    @Test(arguments: [SongSortMode.shop, .duration, .year, .title])
    func nativeGroupedSortHeadingsReadBeforeTheirSongsAndPaintReadableText(_ mode: SongSortMode) async throws {
        let fixture = try akCatalogueTitleFixture(mode)
        defer { fixture.preferences.defaults.removePersistentDomain(forName: fixture.suite) }
        let page = AKSongsViewController(context: akCatalogueContext(fixture.session), preferences: fixture.preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        let sections: [(id: String, label: String, song: String)]
        switch mode {
        case .shop:
            sections = [("shop:leaving-tomorrow", "Leaving Tomorrow", "fixture-orbit"),
                        ("shop:in-shop", "In Shop", "fixture-pulse")]
        case .duration:
            sections = [("duration:under1", "Under 1 Minute", "fixture-pulse"),
                        ("duration:3to4", "3–4 Minutes", "fixture-orbit")]
        case .year:
            sections = [("year:1990", "1990s", "fixture-orbit"), ("year:2020", "2020s", "fixture-pulse")]
        default:
            sections = [("0", "F", "fixture-pulse"), ("1", "O", "fixture-orbit")]
        }
        let list = try #require(page.primaryList as? AKSongsList)
        try await akJourneyAwait { list.selectionCount >= 2 && list.quickLinks.sections.count >= 2 }
        let nodes = akJourneyAX(list, includeSubviews: false)
        #expect(nodes.filter { $0.role == "AXHeading" }.map(\.name) == sections.map(\.label),
                "\(mode): \(nodes.map { ($0.id, $0.role, $0.name) }), \(list.quickLinks.sections.map(\.id))")
        var previous = -1
        for (index, section) in sections.enumerated() {
            let headingID = "fst.songs.section.\(section.id)"
            let rowID = "fst.songs.row.\(section.song)"
            let headingIndex = try #require(nodes.firstIndex { $0.name == section.label && $0.role == "AXHeading" })
            let rowIndex = try #require(nodes.firstIndex { $0.id == rowID && $0.role == "AXButton" })
            #expect(headingIndex > previous && rowIndex > headingIndex)
            #expect(nodes.filter { $0.name == section.label && $0.role == "AXHeading" }.count == 1)
            previous = rowIndex
            let views = try akCatalogueLabels(list, section: index, item: 0)
            #expect(views.heading.accessibilityIdentifier() == headingID)
            let field = try #require(views.heading.subviews.compactMap { $0 as? NSTextField }.first)
            let font = try #require(field.font)
            #expect(field.stringValue == section.label && field.bounds.height >= ceil(font.ascender - font.descender))
            #expect(!field.isHiddenOrHasHiddenAncestor && field.frame.minX >= 0 && field.frame.maxX <= views.heading.bounds.width)
            let heading = views.heading.convert(views.heading.bounds, to: list)
            let row = views.row.convert(views.row.bounds, to: list)
            #expect(heading.minY >= row.maxY && heading.minY - row.maxY <= 8)
            #expect(views.row.bounds.height >= 44)
            let painted = try akCataloguePaintedHeading(views.heading)
            #expect(painted.ink > 20 && painted.ratio >= 4.5, "\(section.label): \(painted)")
        }
    }

    @Test func nativeSectionScrollKeepsOneHeadingAndCurrentRows() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let list = AKSongsList(identifier: "fst.songs.list")
        let controller = NSViewController()
        controller.view = list
        let window = akJourneyWindow(controller, size: CGSize(width: 640, height: 320))
        defer { window.close() }
        var reports: [String] = []
        list.onSection = { reports.append($0) }
        list.update(akCatalogueGroups(), session: session)
        list.layoutSubtreeIfNeeded()
        for (section, letter) in [(0, "A"), (1, "B"), (2, "C"), (3, "D"), (0, "A"), (1, "B")] {
            try akCatalogueScroll(list, section: section)
            #expect(reports.last == letter)
            let header = try akCatalogueLabels(list, section: section, item: 0).heading
            #expect(header.accessibilityIdentifier() == "fst.songs.section.\(letter)")
            let nodes = akJourneyAX(list, includeSubviews: false)
            #expect(nodes.filter { $0.role == "AXHeading" && $0.name == letter }.count == 1)
            let heading = try #require(nodes.firstIndex { $0.name == letter && $0.role == "AXHeading" })
            let row = try #require(nodes.firstIndex { $0.id == "fst.songs.row.\(letter)0" && $0.role == "AXButton" })
            #expect(heading < row)
        }
        controller.preferredContentSize = CGSize(width: 640, height: 800)
        window.setContentSize(controller.preferredContentSize)
        list.frame.size = controller.preferredContentSize
        list.update(["A", "B", "C"].map { id in
            AKSongsGroup(id: id, title: id, entries: [akCatalogueEntry("\(id)0"), akCatalogueEntry("\(id)1")])
        }, session: session, reset: true)
        list.layoutSubtreeIfNeeded()
        let nodes = akJourneyAX(list, includeSubviews: false).filter { $0.role == "AXHeading" || $0.role == "AXButton" }
        let ids = nodes.map { $0.role == "AXHeading" ? "fst.songs.section.\($0.name)" : $0.id }
        let ordered = ["fst.songs.section.A", "fst.songs.row.A0", "fst.songs.row.A1",
                       "fst.songs.section.B", "fst.songs.row.B0", "fst.songs.row.B1",
                       "fst.songs.section.C", "fst.songs.row.C0", "fst.songs.row.C1"]
        #expect(ids.filter(ordered.contains) == ordered)
    }

    @Test func nativeLongSectionHeadingUsesReadableTextAndFullWidth() throws {
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
        let list = AKSongsList(identifier: "fst.songs.list")
        let controller = NSViewController()
        controller.view = list
        let window = akJourneyWindow(controller, size: CGSize(width: 400, height: 320))
        defer { window.close() }
        let title = "A deliberately long section heading for accessible catalogue navigation"
        list.update([AKSongsGroup(id: "long", title: title, entries: [akCatalogueEntry("long")]),
                     AKSongsGroup(id: "next", title: "Next", entries: [akCatalogueEntry("next")])], session: session)
        list.layoutSubtreeIfNeeded()
        let heading = try akCatalogueLabels(list, section: 0, item: 0).heading
        let field = try #require(heading.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(field.stringValue == title)
        #expect(field.bounds.width >= 340)
        #expect(heading.accessibilityLabel() == title)
    }

    @Test func nativeArtworkTileKeepsBoundedImageAndReusesTheSession() async throws {
        let asset = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
        let data = try Data(contentsOf: asset)
        let transport = ArtworkFixtureTransport(data: data)
        let origin = try #require(URL(string: "http://127.0.0.1:8765"))
        let api = try FestivalAPI(baseURL: origin)
        let session = FestivalSession(factory: { api }, artwork: ArtworkCache(transport: transport))
        let url = try #require(try api.artworkURL("/__fixture__/art/pulse.png"))
        let tile = AKArtworkTileView(frame: NSRect(x: 0, y: 0, width: 56, height: 56))
        let controller = NSViewController()
        controller.view = tile
        let window = akJourneyWindow(controller, size: CGSize(width: 56, height: 56))
        defer { window.close() }
        #expect(tile.layer?.sublayers?.first?.contents == nil)
        #expect(tile.subviews.compactMap { $0 as? NSImageView }.first?.isHidden == false)
        #expect(tile.subviews.compactMap { $0 as? NSImageView }.first?.image != nil)
        let fallback = try await nativeHostedSettle(tile) { tile.subviews.first?.isHidden == false }
        await #expect(throws: FestivalAPIError.invalidArtwork) {
            try await ArtworkDecoding.prepare(Data("invalid".utf8), maxPixels: 32)
        }
        tile.bind("", session: session, allowNetwork: false, maxPixels: 32)
        #expect(tile.layer?.sublayers?.first?.contents == nil)
        #expect(nativeHostedSignature(try nativeHostedImage(tile)) == nativeHostedSignature(fallback))
        let prepared = try await session.preparedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 32)
        #expect(prepared.image.width == 32 && prepared.image.height == 32)
        #expect(await transport.requestCount() == 1)
        #expect(session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 32) != nil)
        tile.bind("/__fixture__/art/pulse.png", session: session, allowNetwork: false, maxPixels: 32)
        let contents = try #require(tile.layer?.sublayers?.first?.contents)
        try #require(CFGetTypeID(contents as CFTypeRef) == CGImage.typeID)
        #expect(nativeHostedSignature(contents as! CGImage) == nativeHostedSignature(prepared.image))
        #expect(tile.subviews.compactMap { $0 as? NSImageView }.first?.isHidden == true)
        let mounted = try nativeHostedImage(tile)
        #expect(nativeHostedSignature(mounted) != nativeHostedSignature(fallback))
        _ = try akJourneyBitmap(window, name: "catalogue-artwork-mounted")
        tile.reset()
        tile.bind("/__fixture__/art/pulse.png", session: session, allowNetwork: false, maxPixels: 32)
        #expect(tile.layer?.sublayers?.first?.contents != nil)
        #expect(await transport.requestCount() == 1)
        #expect((try await session.preparedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 32)).fromMemory)
        #expect(url.path == "/__fixture__/art/pulse.png")
        tile.reset()
        #expect(tile.layer?.sublayers?.first?.contents == nil)
        #expect(tile.subviews.compactMap { $0 as? NSImageView }.first?.isHidden == false)
    }
}
#endif
