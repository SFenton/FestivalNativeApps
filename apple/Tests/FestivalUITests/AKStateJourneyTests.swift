#if os(macOS)
import AppKit
import FestivalCore
import QuartzCore
import Testing
@testable import FestivalAppSupport
@testable import FestivalUI

// MARK: - Controlled loopback hosting

/// The real fixture still supplies the wire data; only explicitly held paths are gated.
private actor AKStateTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var failures: Set<String> = []
    private var requests: [String: Int] = [:]
    private var publication: Int?
    private var removedSong: String?
    private var rankingPages = false
    private var syncingHistory = false

    func setHistorySyncing(_ value: Bool) { syncingHistory = value }
    private var delayedFailure: String?
    private var retryContinuation: CheckedContinuation<Void, Never>?
    private(set) var retryCancelled: Bool?

    func delayNextFailure(_ path: String) { delayedFailure = path }

    func finishDelayedFailure() {
        retryContinuation?.resume()
        retryContinuation = nil
    }

    func hold(_ path: String) { if held[path] == nil { held[path] = [] } }

    func release(_ path: String) {
        let waiting = held.removeValue(forKey: path) ?? []
        for continuation in waiting { continuation.resume() }
    }

    func fail(_ path: String) { failures.insert(path) }
    func recover(_ path: String) { failures.remove(path) }
    func setPublication(_ value: Int, removing song: String? = nil) {
        publication = value
        removedSong = song
    }
    func enableRankingPages() { rankingPages = true }
    func count(_ path: String) -> Int { requests[path, default: 0] }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        let path = url.path
        requests[path, default: 0] += 1
        if delayedFailure == path {
            delayedFailure = nil
            await withCheckedContinuation { retryContinuation = $0 }
            retryCancelled = Task.isCancelled
            return HTTPResult(status: 503, data: Data())
        }
        if held[path] != nil {
            await withCheckedContinuation { held[path, default: []].append($0) }
        }
        if failures.contains(path) {
            return HTTPResult(status: 503, data: Data(#"{"status":"fixture_failure"}"#.utf8))
        }
        if syncingHistory, path == "/api/player/fixture-player-1/history" {
            return HTTPResult(status: 202, data: Data("""
            {"accountId":"fixture-player-1","status":"syncing","notYetPublished":true,"count":0,"history":[]}
            """.utf8), headers: ["X-FST-Publication-Id": request.value(forHTTPHeaderField: "X-FST-Publication-Id") ?? "7"])
        }
        if path == "/api/publication", let publication {
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(publication),"publishedScrapeId":\(publication + 35),
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        }
        let page = rankingPages && path == "/api/rankings/Solo_Guitar"
            ? URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "page" })?.value.flatMap(Int.init) : nil
        var fixtureRequest = request
        if publication != nil { fixtureRequest.setValue(nil, forHTTPHeaderField: "X-FST-Publication-Id") }
        if let page, page > 1, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = components.queryItems?.map { $0.name == "page" ? URLQueryItem(name: "page", value: "1") : $0 }
            if let url = components.url { fixtureRequest.url = url }
        }
        let result = try await upstream.send(fixtureRequest)
        var headers: [String: String] = [:]
        for name in ["ETag", "Retry-After", "X-FST-Public-Read-Freeze-Reason", "X-FST-Publication-Id"] {
            if let value = result.header(name) { headers[name] = value }
        }
        if let publication, headers["X-FST-Publication-Id"] != nil { headers["X-FST-Publication-Id"] = "\(publication)" }
        if let removedSong, path == "/api/songs", result.status == 200 {
            var body = try #require(try JSONSerialization.jsonObject(with: result.data) as? [String: Any])
            let songs = try #require(body["songs"] as? [[String: Any]])
            let remaining = songs.filter { $0["songId"] as? String != removedSong }
            body["songs"] = remaining
            body["count"] = remaining.count
            return HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
        }
        if let page, result.status == 200,
           var body = try JSONSerialization.jsonObject(with: result.data) as? [String: Any] {
            body["page"] = page
            body["totalAccounts"] = 51
            if page > 1, let entries = body["entries"] as? [[String: Any]] {
                body["entries"] = entries.enumerated().map { index, entry in
                    var next = entry
                    next["accountId"] = "fixture-state-page-\(page)-\(index)"
                    next["displayName"] = "Fixture State Page \(page) Row \(index)"
                    next["totalScoreRank"] = (page - 1) * 25 + index + 1
                    return next
                }
            }
            return HTTPResult(status: result.status, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
        }
        return HTTPResult(status: result.status, data: result.data, headers: headers)
    }
}

@MainActor
private func akStateSession(_ transport: AKStateTransport, account: String? = nil) async throws -> FestivalSession {
    _ = NSApplication.shared
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: transport)
    let storage = try #require(UserDefaults(suiteName: "fst.tests.ak-state.\(UUID().uuidString)"))
    let identity = try account.map { try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: $0, displayName: "Fixture State Player")) }
    return FestivalSession(factory: { client }, selectionStorage: storage, debugSelectedPlayer: identity)
}

@MainActor
private func akStateContext(_ session: FestivalSession, section: FestivalSection = .songs,
                            surface: AKSurface = .page) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: section, surface: surface)
}

@MainActor
private func akStateView(_ root: NSView, _ identifier: String) -> NSView? {
    root.layoutSubtreeIfNeeded()
    return akStateFind(root, identifier)
}

@MainActor
private func akStateFind(_ root: NSView, _ identifier: String) -> NSView? {
    if root.accessibilityIdentifier() == identifier { return root }
    return root.subviews.lazy.compactMap { akStateFind($0, identifier) }.first
}

@MainActor
private func akStateReloadGate(_ root: NSView) -> AKReloadGate? {
    if let gate = root as? AKReloadGate { return gate }
    return root.subviews.lazy.compactMap(akStateReloadGate).first
}

@MainActor
private func akStateIndex(_ nodes: [AKJourneyAXNode], _ id: String) throws -> Int {
    try #require(nodes.firstIndex { $0.id == id }, "\(id) missing from \(nodes.map(\.id))")
}

@MainActor
private func akStateText(_ root: NSView) -> [String] {
    let own = (root as? NSTextField).map { [$0.stringValue] } ?? []
    return own.filter { !$0.isEmpty } + root.subviews.flatMap(akStateText)
}

/// Loading must have both a named native progress indicator and readable copy, not a snapshot alone.
@MainActor
private func akStateLoading(_ window: NSWindow, root: NSView, id: String, text: String) throws {
    let host = try #require(akStateView(root, id))
    #expect(!host.isHiddenOrHasHiddenAncestor)
    #expect(akStateText(host).contains(text))
    let spinner = try #require(akStateSpinner(host))
    #expect(!spinner.isHiddenOrHasHiddenAncestor)
    #expect(spinner.accessibilityLabel() == text)
    #expect(spinner.style == .spinning && spinner.isIndeterminate && spinner.isDisplayedWhenStopped == false)
    let bitmap = try akJourneyBitmap(window, name: id.replacingOccurrences(of: ".", with: "-"))
    let content = nativeHostedContent(bitmap)
    #expect(content.nonBackgroundFraction > 0.001 && content.inkFraction > 0.0001)
}

@MainActor
private func akStateSpinner(_ root: NSView) -> NSProgressIndicator? {
    if let indicator = root as? NSProgressIndicator { return indicator }
    return root.subviews.lazy.compactMap(akStateSpinner).first
}

@MainActor
private func akStateCount(_ transport: AKStateTransport, _ path: String, atLeast: Int) async throws {
    var budget = NativeHostedPollBudget(.seconds(60))
    while await transport.count(path) < atLeast, !budget.isExhausted {
        try await budget.sleep(for: .milliseconds(40))
    }
    let count = await transport.count(path)
    #expect(count >= atLeast, "\(path): \(count) requests")
}

@MainActor
private func akStateRetry(_ root: NSView, _ id: String) throws -> NSButton {
    let host = try #require(akStateView(root, id))
    let retry = try #require(host.subviews.flatMap { akStateButtons($0) }.first { $0.title == "Retry" })
    #expect(retry.isEnabled && !retry.isHidden)
    return retry
}

@MainActor
private func akStateButtons(_ root: NSView) -> [NSButton] {
    let own = (root as? NSButton).map { [$0] } ?? []
    return own + root.subviews.flatMap(akStateButtons)
}

@MainActor
private func akStateTop(_ view: NSView, in root: NSView) -> CGFloat {
    root.bounds.height - view.convert(view.bounds, to: root).maxY
}

@MainActor
final class AKStateNavigator: AKNavigating {
    private var stored: AKContext?
    var context: AKContext {
        get { stored! }
        set { stored = newValue }
    }
    var pushed: [AppRoute] = []
    var details: [AppRoute] = []
    private(set) var popover: NSViewController?
    func push(_ route: AppRoute) { pushed.append(route) }
    func pop() {}
    func select(_ section: FestivalSection) {}
    func replaceTop(with route: AppRoute) {}
    func selectDetail(_ route: AppRoute) { details.append(route) }
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) {}
    func dismissSheet() {}
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {}
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) { popover = controller }
}

// MARK: - Search and notifications

@MainActor
@Suite(.serialized)
struct AKStateJourneyTests {
    @Test func searchSheetReadsTitleFieldScopesHintAndCloseInNativeOrder() async throws {
        let session = try await akJourneySession()
        let sheet = try #require(AKSheets.search(context: akStateContext(session, surface: .sheet)) as? AKSearchSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        let field = try #require(akStateView(sheet.view, "fst.global-search.field") as? NSSearchField)
        let scopes = try #require(akStateView(sheet.view, "fst.global-search.scope") as? NSSegmentedControl)
        let hint = try #require(akStateView(sheet.view, "fst.global-search.hint"))
        let close = try #require(akStateView(sheet.view, "fst.global-search.close") as? NSButton)
        let title = try #require(akStateView(sheet.view, "fst.global-search.close.title") as? NSTextField)
        let nodes = akJourneyReachableAX(sheet.view)
        let order = try ["fst.global-search.close.title", "fst.global-search.field", "fst.global-search.scope",
                         "fst.global-search.hint", "fst.global-search.close"].map { try akStateIndex(nodes, $0) }
        #expect(order == order.sorted())
        #expect(title.stringValue == "Search")
        #expect(field.accessibilityLabel() == "Search songs, players and bands")
        #expect(scopes.segmentCount == 4 && scopes.selectedSegment == 0)
        #expect((0..<scopes.segmentCount).map { scopes.label(forSegment: $0) } == ["All", "Songs", "Players", "Bands"])
        #expect(hint.accessibilityLabel() == "Enter at least two characters to search for songs, players, or bands.")
        #expect(close.accessibilityLabel() == "Close")
        #expect(sheet.initialFocus() === field)
        #expect(window.makeFirstResponder(field))
        #expect(window.firstResponder === field || (window.firstResponder as? NSTextView)?.isFieldEditor == true)
        for view in [title, field, scopes, hint, close] {
            #expect(view.frame.width > 0 && view.frame.height > 0)
        }
        #expect(akStateTop(field, in: sheet.view) >= akStateTop(title, in: sheet.view))
        #expect(akStateTop(scopes, in: sheet.view) >= akStateTop(field, in: sheet.view))
        #expect(akStateTop(hint, in: sheet.view) >= akStateTop(scopes, in: sheet.view))
        #expect(abs(akStateTop(close, in: sheet.view) - akStateTop(title, in: sheet.view)) < 8)
        #expect(close.frame.width >= 20 && close.frame.height >= 20)
        #expect(akJourneyNamedControls(nodes).isEmpty)
        _ = try akJourneyBitmap(window, name: "state-search-order")
        let table = try #require(akStateView(sheet.view, "fst.sheet.results") as? AKSheetsTable)
        field.stringValue = "Fixture"
        sheet.controlTextDidChange(Notification(name: Notification.Name("AKStateJourney")))
        try await akJourneyAwait { !sheet.model.songs.isEmpty && sheet.model.playerState == .ready && sheet.model.bandState == .ready }
        sheet.preferredContentSize = NSSize(width: 880, height: 680)
        window.setContentSize(sheet.preferredContentSize)
        window.layoutIfNeeded()
        sheet.view.layoutSubtreeIfNeeded()
        #expect(window.contentLayoutRect.width == 880)
        #expect(table.table.tableColumns.count == 2)
        #expect(close.frame.width >= 20 && close.frame.height >= 20)
        sheet.preferredContentSize = NSSize(width: 620, height: 680)
        window.setContentSize(sheet.preferredContentSize)
        window.layoutIfNeeded()
        sheet.view.layoutSubtreeIfNeeded()
        #expect(window.contentLayoutRect.width == 620)
        #expect(table.table.tableColumns.count == 1)
    }

    @Test func nativeSearchFailureRetryAndClearKeepOnlyTheCurrentRun() async throws {
        let transport = AKStateTransport()
        let path = "/api/account/search"
        await transport.hold(path)
        let session = try await akStateSession(transport)
        let sheet = try #require(AKSheets.search(context: akStateContext(session, surface: .sheet)) as? AKSearchSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        let field = try #require(akStateView(sheet.view, "fst.global-search.field") as? NSSearchField)
        field.stringValue = "Fixture"
        sheet.controlTextDidChange(Notification(name: Notification.Name("AKStateJourney")))
        try await akStateCount(transport, path, atLeast: 1)
        try akStateLoading(window, root: sheet.view, id: "fst.global-search.loading", text: "Searching")
        await transport.fail(path)
        await transport.release(path)
        try await akJourneyAwait { akStateView(sheet.view, "fst.global-search.players-error") != nil }
        let failure = try #require(akStateView(sheet.view, "fst.global-search.players-error"))
        #expect(akStateText(failure).contains { $0.lowercased().contains("unavailable") })
        #expect(!failure.isHiddenOrHasHiddenAncestor)
        await transport.recover(path)
        #expect(sheet.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        try await akJourneyAwait {
            akJourneyAX(sheet.view).contains { $0.id == "fst.global-search.result.player" && $0.name.contains("Fixture Player 1") }
        }
        #expect(sheet.model.retryRevision == 1)
        let clear = try #require((field.cell as? NSSearchFieldCell)?.cancelButtonCell)
        #expect(field.sendAction(clear.action, to: clear.target))
        try await akJourneyAwait { sheet.model.query.isEmpty && sheet.model.players.isEmpty }
        #expect(akStateView(sheet.view, "fst.global-search.hint") != nil)
        #expect(akStateView(sheet.view, "fst.global-search.players-error") == nil)
        #expect(akJourneyNamedControls(akJourneyAX(sheet.view)).isEmpty)
    }

    @Test func nativeProfileSearchAccessDeniedNeverSelectsAnAccount() async throws {
        let session = try await akJourneySession()
        let sheet = try #require(AKSheets.profile(context: akStateContext(session, surface: .sheet)) as? AKSearchSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 560, height: 680))
        var closed = false
        defer { if !closed { window.close() } }
        let field = try #require(akStateView(sheet.view, "fst.profile.search") as? NSSearchField)
        field.stringValue = "blocked"
        sheet.controlTextDidChange(Notification(name: Notification.Name("AKStateJourney")))
        try await akJourneyAwait { akStateView(sheet.view, "fst.profile.players-error") != nil }
        let failure = try #require(akStateView(sheet.view, "fst.profile.players-error"))
        #expect(akStateText(failure).contains { $0.lowercased().contains("denied") || $0.lowercased().contains("unavailable") })
        #expect(session.selectedPlayer == nil)
        #expect(akStateView(sheet.view, "fst.profile.deselect")?.isHidden == true)
        let scopes = try #require(akStateView(sheet.view, "fst.profile.scope") as? NSSegmentedControl)
        #expect(scopes.segmentCount == 3)
        #expect((0..<scopes.segmentCount).map { scopes.label(forSegment: $0) } == ["All", "Players", "Bands"])
        #expect(akJourneyNamedControls(akJourneyAX(sheet.view)).isEmpty)
        window.close()
        closed = true
        #expect(sheet.model.query.isEmpty && sheet.model.scope == .all)
    }

    @Test func selectedNotificationsHostLoadingFailureRetryAndNativeRows() async throws {
        let transport = AKStateTransport()
        let path = "/api/player/fixture-notify-aggregate/notifications"
        await transport.hold(path)
        let session = try await akStateSession(transport, account: "fixture-notify-aggregate")
        let sheet = try #require(AKSheets.notifications(context: akStateContext(session, surface: .sheet)) as? AKNotificationsSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        try await akStateCount(transport, path, atLeast: 1)
        try akStateLoading(window, root: sheet.view, id: "fst.notifications.loading", text: "Loading Notifications")
        #expect(akStateView(sheet.view, "fst.notifications.close")?.accessibilityLabel() == "Close")
        await transport.fail(path)
        await transport.release(path)
        try await akJourneyAwait { akStateView(sheet.view, "fst.notifications.error") != nil }
        #expect(akStateView(sheet.view, "fst.notifications.loading") == nil)
        await transport.recover(path)
        let retry = try akStateRetry(sheet.view, "fst.notifications.error")
        #expect(retry.accessibilityRole() == .button)
        retry.performClick(nil)
        try await akStateCount(transport, path, atLeast: 2)
        try await akJourneyAwait {
            sheet.view.layoutSubtreeIfNeeded()
            return akJourneyAX(sheet.view).contains { $0.id == "fst.notifications.row.fixture-notif-1" }
        }
        let nodes = akJourneyAX(sheet.view)
        let first = try akStateIndex(nodes, "fst.notifications.row.fixture-notif-1")
        let second = try akStateIndex(nodes, "fst.notifications.row.fixture-notif-2")
        #expect(first < second)
        #expect(nodes[first].role == "AXButton" && nodes[first].enabled && !nodes[first].name.isEmpty)
        #expect(nodes[second].role == "AXButton" && nodes[second].enabled && !nodes[second].name.isEmpty)
        if !session.notificationsCenter.unreadIds.isEmpty {
            #expect(nodes.contains { $0.id == "fst.notifications.new" && $0.role == "AXHeading" })
        }
        #expect(akJourneyNamedControls(nodes).isEmpty)
        let bitmap = try akJourneyBitmap(window, name: "state-notifications-loaded")
        #expect(nativeHostedContent(bitmap).inkFraction > 0.0003)
    }

    @Test func replacedShopRefreshCannotOverwriteTheNewerLoadedOffers() async throws {
        let transport = AKStateTransport()
        let path = "/api/shop"
        let session = try await akStateSession(transport)
        _ = try await session.catalog()
        let shop = AKShopViewController(context: akStateContext(session, section: .shop))
        let window = akJourneyWindow(shop)
        defer { window.close() }
        try await akJourneyAwait { shop.primaryList?.selectionCount == 2 }
        let initial = await transport.count(path)
        await transport.delayNextFailure(path)
        let old = Task { await shop.refresh() }
        try await akStateCount(transport, path, atLeast: initial + 1)
        #expect(shop.primaryList == nil && shop.copyText == nil)
        await shop.refresh()
        #expect(shop.primaryList?.selectionCount == 2)
        await transport.finishDelayedFailure()
        await old.value
        #expect(await transport.retryCancelled == true)
        #expect(akStateView(shop.view, "fst.shop.failed") == nil)
        #expect(shop.primaryList?.selectionCount == 2 && session.shopError == nil)
        #expect(akJourneyAX(shop.view).contains { $0.name.contains("Fixture Pulse") })
    }

    // MARK: - Profile, groups and settings

    @Test func profileLoadingRetryAndSelectedIdentityStayInNativeOrder() async throws {
        let transport = AKStateTransport()
        let path = "/api/player/fixture-player-1"
        await transport.hold(path)
        let session = try await akStateSession(transport)
        let page = AKPlayerProfileController(context: akStateContext(session, section: .statistics),
                                             accountId: "fixture-player-1", displayName: "Fixture Player 1")
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akStateCount(transport, path, atLeast: 1)
        try akStateLoading(window, root: page.view, id: "fst.player.loading", text: "Loading Profile")
        await transport.fail(path)
        await transport.release(path)
        try await akJourneyAwait { akStateView(page.view, "fst.player.error") != nil }
        let retry = try akStateRetry(page.view, "fst.player.error")
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        #expect(try akStateRetry(page.view, "fst.player.error") === retry)
        await transport.recover(path)
        retry.performClick(nil)
        try await akStateCount(transport, path, atLeast: 2)
        try await akJourneyAwait { akStateView(page.view, "fst.player.instrument.Solo_Guitar") != nil }
        let nodes = akJourneyAX(page.view)
        let overview = try akStateIndex(nodes, "fst.player.overview.heading")
        let instrument = try akStateIndex(nodes, "fst.player.instrument.Solo_Guitar.heading")
        let bands = try akStateIndex(nodes, "fst.player.bands.heading")
        #expect(overview < instrument && instrument < bands)
        #expect(nodes[overview].role == "AXHeading" && nodes[instrument].role == "AXHeading")
        #expect(!nodes.contains { $0.id.contains("legacy") })
        #expect(akJourneyNamedControls(nodes).isEmpty)
        let identity = try #require(page.toolbarActions.first { $0.identifier.rawValue == "fst.player.identity" })
        #expect(identity.isEnabled && identity.title == "Select Profile")
        #expect(page.tryToPerform(identity.action, with: nil))
        #expect(session.selectedPlayer?.accountId == "fixture-player-1")
        let bitmap = try akJourneyBitmap(window, name: "state-profile-loaded")
        #expect(nativeHostedContent(bitmap).inkFraction > 0.0003)
    }

    @Test func songHistoryDistinguishesFailureAndSyncingAndRecoversInPlace() async throws {
        let transport = AKStateTransport()
        let path = "/api/player/fixture-player-1/history"
        let session = try await akStateSession(transport, account: "fixture-player-1")
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let page = AKSongDetailPage(song: song, context: akStateContext(session))
        let window = akJourneyWindow(page)
        defer { window.close() }
        let rowID = "fst.song-detail.history.row.0"
        try await akJourneyAwait { akStateView(page.view, rowID) != nil }
        await transport.fail(path)
        await page.refresh()
        let retry = try akStateRetry(page.view, "fst.song-detail.history.error")
        #expect(retry.accessibilityLabel() == "Retry")
        #expect(akStateView(page.view, "fst.song-detail.hero-title") != nil)
        #expect(akStateView(page.view, rowID) == nil)
        await transport.recover(path)
        await transport.setHistorySyncing(true)
        retry.performClick(nil)
        try await akJourneyAwait { akStateView(page.view, "fst.song-detail.history.syncing") != nil }
        let check = try akStateRetry(page.view, "fst.song-detail.history.syncing")
        #expect(akStateText(page.view).contains { $0.contains("still syncing") })
        await transport.setHistorySyncing(false)
        check.performClick(nil)
        try await akJourneyAwait { akStateView(page.view, rowID) != nil }
        #expect(akStateView(page.view, "fst.song-detail.history.syncing") == nil)
    }

    @Test func songDetailGroupedRowsReadBeforeTheirNativeInCardAction() async throws {
        let session = try await akJourneySession()
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let navigator = AKStateNavigator()
        let context = akStateContext(session)
        navigator.context = context
        context.navigator = navigator
        let page = AKSongDetailPage(song: song, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akStateView(page.view, "fst.song-detail.leaderboard.Solo_Guitar") != nil }
        let nodes = akJourneyAX(page.view)
        let heading = try akStateIndex(nodes, "fst.song-detail.card-header.Solo_Guitar")
        let row = try akStateIndex(nodes, "fst.song-detail.preview-row.Solo_Guitar.fixture-player-1")
        let actionIndex = try akStateIndex(nodes, "fst.song-detail.leaderboard.Solo_Guitar")
        #expect(heading < row && row < actionIndex)
        #expect(nodes[heading].role == "AXHeading" && nodes[row].role == "AXButton")
        #expect(nodes[actionIndex].role == "AXButton" && nodes[actionIndex].enabled)
        let action = try #require(akStateView(page.view, "fst.song-detail.leaderboard.Solo_Guitar") as? NSButton)
        #expect(action.frame.height >= 20)
        #expect(action.accessibilityHelp()?.contains("Lead") == true)
        action.performClick(nil)
        #expect(navigator.details == [.songLeaderboard(song, .lead, 1)])
        #expect(navigator.pushed.isEmpty)
    }

    @Test func embeddedBandsExposeLoadingRetryGroupsAndInCardActions() async throws {
        let transport = AKStateTransport()
        let path = "/api/player/fixture-player-1/bands"
        await transport.hold(path)
        let session = try await akStateSession(transport)
        let page = AKPlayerProfileController(context: akStateContext(session, section: .statistics),
                                             accountId: "fixture-player-1", displayName: "Fixture Player 1")
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akStateView(page.view, "fst.player.bands") != nil }
        try await akStateCount(transport, path, atLeast: 1)
        try akStateLoading(window, root: page.view, id: "fst.player.bands.loading", text: "Loading bands")
        await transport.fail(path)
        await transport.release(path)
        try await akJourneyAwait { akStateView(page.view, "fst.player.bands.error") != nil }
        let retry = try akStateRetry(page.view, "fst.player.bands.error")
        await transport.recover(path)
        retry.performClick(nil)
        try await akJourneyAwait { akStateView(page.view, "fst.player.bands.group.duos") != nil }
        let group = try #require(akStateView(page.view, "fst.player.bands.group.duos"))
        let action = try #require(akStateView(group, "fst.player.bands.view-all.duos") as? NSButton)
        #expect(action.accessibilityRole() == .button && action.isEnabled)
        #expect(action.accessibilityLabel()?.hasPrefix(ViewAllCta.viewAll) == true)
        #expect(action.frame.height >= 20)
        let nodes = akJourneyAX(page.view)
        let heading = try akStateIndex(nodes, "fst.player.bands.group.duos.heading")
        let row = try akStateIndex(nodes, "fst.player.bands.row.fixture-band-1")
        let end = try akStateIndex(nodes, "fst.player.bands.view-all.duos")
        #expect(heading < row && row < end)
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test func licensesAndPrivacyHostEveryInjectedNativeSection() async throws {
        let session = try await akJourneySession()
        let context = akStateContext(session, section: .settings, surface: .settingsWindow)
        let entry = SoftwareLicense(id: "fixture-license", name: "Fixture Dependency", versionOrRole: "1.2",
                                    licenseType: "MIT", licenseText: "Fixture license text\nSecond line", url: nil)
        let licenses = AKLicensesController(context: context, entries: [entry])
        let window = akJourneyWindow(licenses, size: CGSize(width: 620, height: 560))
        defer { window.close() }
        let row = try #require(akStateView(licenses.view, "fst.licenses.fixture-license"))
        #expect(row.accessibilityLabel() == "Fixture Dependency" && row.isAccessibilityEnabled())
        #expect(row.accessibilityRole() == .button)
        #expect(row.frame.height >= 20)
        #expect(akStateView(licenses.view, "fst.licenses.empty") == nil)
        #expect(nativeHostedContent(try akJourneyBitmap(window, name: "state-licenses")).inkFraction > 0.0003)
        let detail = AKLicenseDetailController(entry: entry, context: context)
        let detailWindow = akJourneyWindow(detail, size: CGSize(width: 620, height: 560))
        defer { detailWindow.close() }
        let text = try #require(akStateTextView(detail.view))
        #expect(text.string == entry.licenseText && !text.isEditable && text.isSelectable)
        #expect(akStateButtons(detail.view).filter { $0.title == "Close" }.count == 1)
        let close = try #require(akStateView(detail.view, "fst.licenses.close"))
        #expect(close.frame.minY > text.convert(text.bounds, to: detail.view).minY)
        let privacy = AKPrivacyController(context: context.with(surface: .sheet))
        let privacyWindow = akJourneyWindow(privacy, size: CGSize(width: 620, height: 3200))
        defer { privacyWindow.close() }
        let policy = PrivacyPolicy.current
        let ids = policy.sections.map { "fst.privacy-policy.section.\($0.id)" }
        let nodes = akJourneyAX(privacy.view)
        let order = try ids.map { try akStateIndex(nodes, $0) }
        #expect(order == order.sorted() && order.count == policy.sections.count)
        let date = try #require(akStateView(privacy.view, "fst.privacy-policy.effective-date"))
        #expect(date.accessibilityRole() == .staticText && date.accessibilityLabel() == policy.effectiveDateText)
        #expect(akStateText(date).contains(policy.effectiveDateText))
        #expect(nodes.contains { $0.id == "fst.privacy-policy.effective-date" && $0.isElement && $0.name == policy.effectiveDateText })
        let firstHeading = try #require(order.first)
        #expect(try akStateIndex(nodes, "fst.privacy-policy.effective-date") < firstHeading)
        for (section, id) in zip(policy.sections, ids) {
            let heading = try #require(akStateView(privacy.view, id))
            #expect(heading.accessibilityRole() == .staticText && heading.accessibilityLabel() == section.title)
            #expect(akStateText(heading).contains(section.title))
            #expect(nodes.filter { $0.id == id && $0.isElement && $0.name == section.title }.count == 1)
            #expect(nativeHostedContent(try nativeHostedImage(heading)).inkFraction > 0)
        }
        #expect(nativeHostedContent(try akJourneyBitmap(privacyWindow, name: "state-privacy-sections")).inkFraction > 0.0003)
        #expect(!akStateText(privacy.view).contains("Done"))
        #expect(akStateView(privacy.view, "fst.privacy-policy.close")?.accessibilityLabel() == "Close")
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    // MARK: - Rankings, paging and rollover

    @Test(arguments: [false, true])
    func changedSongPreservesTheLiveBandSizeAndPageInItsSectionStack(pageTwo: Bool) async throws {
        let session = try await akStateSession(AKStateTransport())
        let current = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let old = try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-pulse","title":"Earlier title","artist":"Earlier artist","year":2025}
        """.utf8))
        let model = MacAppModel(session: session, storage: nil, initial: .songs)
        let navigator = AKStateNavigator()
        let stack = AKSectionStack(section: .songs, context: AKContext(model: model, navigator: navigator))
        let window = akJourneyWindow(stack)
        defer { window.close() }
        let initial: BandType = pageTwo ? .trios : .duets
        let chosen: BandType = pageTwo ? .duets : .trios
        model.navigation.push(.songBandLeaderboard(old, bandType: initial.rawValue))
        stack.apply(width: stack.view.bounds.width)
        let first = try #require(stack.top as? AKSongBandLeaderboardViewController)
        let switcher = try #require(first.pageMenus.bandSize)
        switcher.select(chosen)
        if pageTwo {
            try await akJourneyAwait { !first.pager.isHidden && first.table.selectionCount == 25 }
            let next = try #require(akStateView(first.pager, "fst.song-band-leaderboard.page-next") as? NSButton)
            next.performClick(nil)
            try await akJourneyAwait { first.table.rows.first?.rank == 26 }
        } else {
            try await akJourneyAwait { akStateView(first.view, "fst.song-band-leaderboard.empty") != nil }
        }
        stack.publicationDidChange()
        try await akJourneyAwait { stack.top?.akRoute?.song == current }
        let refreshed = try #require(stack.top as? AKSongBandLeaderboardViewController)
        #expect(refreshed.pageMenus.bandSize?.selected == chosen)
        #expect(refreshed.route == .songBandLeaderboard(current, bandType: chosen.rawValue, page: pageTwo ? 2 : 1))
        try await akJourneyAwait {
            pageTwo ? refreshed.table.rows.first?.rank == 26
                : akStateView(refreshed.view, "fst.song-band-leaderboard.empty") != nil
        }
        let line = pageTwo ? "\(chosen.label) · 29 entries" : chosen.label
        #expect(akStateText(refreshed.view).contains(current.artist) && akStateText(refreshed.view).contains(line))
        let header = try #require(akStateView(refreshed.view, "fst.song-band-leaderboard.header") as? AKSongBoardHeader)
        #expect(header.accessibilityPerformPress())
        #expect(navigator.pushed == [.songDetail(current)])
        #expect(model.navigation.paths[.songs]?.count == 1)
    }

    @Test func bandSizeChangeClearsDuosBeforeTriosRetryAndOpensTheNewTeam() async throws {
        let transport = AKStateTransport()
        let session = try await akStateSession(transport)
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .leaderboards)
        let board = AKBandRankingsViewController(context: context, type: BandType.duets.rawValue, metric: "totalscore", page: 1)
        let window = akJourneyWindow(board)
        defer { window.close() }
        try await akJourneyAwait { board.table.selectionCount == 2 }
        board.table.selectedIndex = 0
        let path = "/api/rankings/bands/Band_Trios"
        await transport.fail(path)
        let command = try #require(board.pageMenus.bandSize)
        command.select(.trios)
        #expect(board.table.selectionCount == 0 && board.copyText == nil && board.pager.isHidden)
        board.table.activateSelection()
        #expect(navigator.pushed.isEmpty)
        try await akJourneyAwait { akStateView(board.view, "fst.band-rankings.error") != nil }
        #expect(board.pageMenus.bandSize?.selected == .trios)
        #expect(akStateView(board.view, "fst.band-rankings.title")?.accessibilityLabel() == "Trios Rankings")
        await transport.recover(path)
        try akStateRetry(board.view, "fst.band-rankings.error").performClick(nil)
        try await akJourneyAwait { board.table.selectionCount == 2 }
        #expect(board.table.accessibilityLabel() == "Trios Rankings")
        #expect(board.pager.isHidden)
        board.table.selectedIndex = 0
        board.table.activateSelection()
        guard case let .band(_, _, type, team) = navigator.pushed.last else {
            Issue.record("Trios selection did not open a band")
            return
        }
        #expect(type == BandType.trios.rawValue && team == "fixture-team-1")
    }

    @Test func instrumentChangeRetiresThePreviousPageAndRenamesTheNativeBoard() async throws {
        let transport = AKStateTransport()
        await transport.enableRankingPages()
        let session = try await akStateSession(transport)
        let board = AKFullRankingsViewController(context: akStateContext(session, section: .leaderboards),
            instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let window = akJourneyWindow(board)
        defer { window.close() }
        try await akJourneyAwait { board.table.selectionCount > 0 && !board.pager.isHidden }
        board.table.selectedIndex = 0
        let command = try #require(board.pageMenus.instrument)
        let path = "/api/rankings/Solo_Bass"
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let clock = ContinuousClock()
        let start = clock.now
        command.select(Instrument.bass.rawValue)
        #expect(board.table.selectionCount == 0 && board.copyText == nil)
        let busy = akJourneyAX(board.view).filter { $0.role == "AXProgressIndicator" || $0.role == "AXBusyIndicator" }
        #expect(busy.map(\.name) == ["Loading rankings"])
        #expect(busy.first?.id == "fst.full-rankings.loading")
        #expect(board.pager.isHidden && board.pager.onChange == nil)
        #expect(akStateView(board.view, "fst.full-rankings.title")?.accessibilityLabel() == "Bass Rankings")
        try await akStateCount(transport, path, atLeast: 1)
        let gate = try #require(akStateReloadGate(board.view))
        let spinner = try #require(gate.subviews.first { $0 is AKStateView })
        #expect(!gate.showsContent && board.table.rows.isEmpty)
        let animated = !AKLayout.reduceMotion
        var observedExit = false
        if animated {
            // Retain the animation for inspection even if the next main-actor turn is delayed.
            spinner.layer?.speed = 0
            gate.onReveal = { [weak board, weak spinner] in
                let fade = spinner?.layer?.animation(forKey: "fst.reload.fade") as? CABasicAnimation
                observedExit = fade?.toValue as? NSNumber == 0 && fade?.duration == 0.5
                #expect(board?.table.rows.isEmpty == true)
                #expect(spinner?.superview != nil)
            }
        }
        await transport.release(path)
        try await akJourneyAwait { board.table.selectionCount > 0 }
        if animated { #expect(observedExit) }
        let timing = ReloadTransition.Timing.standard(reduceMotion: AKLayout.reduceMotion)
        #expect(clock.now - start >= timing.minimumSpinner + timing.spinnerOut)
        #expect(akStateView(board.view, "fst.full-rankings.loading") == nil)
        #expect(board.table.accessibilityLabel() == "Bass Rankings" && board.pager.isHidden)
        #expect(board.table.selectedIndex == nil)
    }

    @Test func nativeReloadGateKeepsRowsHiddenThroughItsAnimatedSpinnerOut() async throws {
        let gate = AKReloadGate(key: "lead", isLoading: false, spinnerLabel: "Loading rankings",
                                spinnerIdentifier: "fst.full-rankings.loading", reduceMotion: { false })
        let controller = NSViewController()
        controller.view = gate
        let window = akJourneyWindow(controller, size: CGSize(width: 520, height: 440))
        defer { window.close() }
        let row = NSButton(title: "Lead rank 1", target: nil, action: nil)
        AKLayout.label(row, "fst.full-rankings.fixture-row", "Lead rank 1", role: .button)
        AKLayout.pin(row, in: gate.contentView)
        #expect(gate.showsContent && akJourneyAX(gate).contains { $0.id == "fst.full-rankings.fixture-row" })
        let clock = ContinuousClock()
        let start = clock.now
        gate.update(key: "bass", isLoading: true)
        let spinner = try #require(gate.subviews.first { $0 is AKStateView })
        #expect(!gate.showsContent && gate.contentView.isHidden)
        #expect(akJourneyAX(gate).filter { $0.id == "fst.full-rankings.loading" }.count == 1)
        #expect(!akJourneyAX(gate).contains { $0.id == "fst.full-rankings.fixture-row" })
        spinner.layer?.speed = 0
        var observedExit = false
        gate.onReveal = { [weak gate, weak spinner] in
            guard let gate, let spinner else { return }
            let fade = spinner.layer?.animation(forKey: "fst.reload.fade") as? CABasicAnimation
            observedExit = fade?.toValue as? NSNumber == 0 && fade?.duration == 0.5
            #expect(gate.contentView.isHidden && spinner.superview === gate)
            #expect(!akJourneyAX(gate).contains { $0.id == "fst.full-rankings.fixture-row" })
        }
        gate.update(key: "bass", isLoading: false)
        try await akJourneyAwait { gate.showsContent }
        #expect(observedExit)
        let timing = ReloadTransition.Timing.standard(reduceMotion: false)
        #expect(clock.now - start >= timing.minimumSpinner + timing.spinnerOut)
        #expect(gate.contentView.isHidden == false && spinner.superview == nil)
        #expect(!akJourneyAX(gate).contains { $0.id == "fst.full-rankings.loading" })
        #expect(akJourneyAX(gate).contains { $0.id == "fst.full-rankings.fixture-row" && $0.name == "Lead rank 1" })
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func firstLoadKeepsTheNativeInstrumentCommandAndReadingOrder(scale: CGFloat) async throws {
        let transport = AKStateTransport()
        let path = "/api/rankings/Solo_Guitar"
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let model = MacAppModel(session: try await akStateSession(transport), storage: nil, initial: .leaderboards)
        let owner = AKMainWindowController(model: model) { section, context in
            if section == .leaderboards {
                return AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore",
                                                   page: 1, focus: false, textScale: scale)
            }
            return AKRouteDestination.root(for: section, context: context)
        }
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let toolbar = try #require(window.toolbar)
        try await akStateCount(transport, path, atLeast: 1)
        let instrument = try #require(toolbar.items.first { $0.itemIdentifier.rawValue == "fst.full-rankings.instrument-menu" })
        #expect(instrument.isEnabled && instrument.label == "Instrument" && instrument.toolTip == "Instrument")
        let board = try #require(instrument.target as? AKFullRankingsViewController)
        let heading = try #require(akStateView(board.view, "fst.full-rankings.title") as? NSTextField)
        let font = try #require(heading.font)
        #expect(font.pointSize >= NSFont.preferredFont(forTextStyle: .title1).pointSize * scale)
        #expect(heading.bounds.width >= ceil((heading.stringValue as NSString).size(withAttributes: [.font: font]).width))
        #expect(akJourneyAX(root).filter { $0.role == "AXBusyIndicator" }.map(\.name) == ["Loading rankings"])
        #expect(board.table.rows.isEmpty)
        await transport.release(path)
        try await akJourneyAwait { !board.table.rows.isEmpty && akBoardRowReady(board.table, 0) }
        let nodes = akJourneyAX(board.view)
        let first = try #require(nodes.firstIndex { $0.isElement && $0.id.hasPrefix("fst.rankings.row.") })
        #expect(try akStateIndex(nodes, "fst.full-rankings.title") < first)
        #expect(nodes[first].role == "AXButton" && nodes[first].frame.height >= 48)
        #expect(!nodes.contains { $0.role == "AXBusyIndicator" })
        let command = try #require(owner.publishedMenus.instrument)
        command.select(Instrument.bass.rawValue)
        try await akJourneyAwait { board.table.accessibilityLabel() == "Bass Rankings" && !board.table.rows.isEmpty }
        #expect(instrument.isEnabled && heading.stringValue == "Bass Rankings")
    }

    @Test func newerInstrumentSupersedesThePendingBoardWithoutExposingStaleRows() async throws {
        let transport = AKStateTransport()
        await transport.enableRankingPages()
        let session = try await akStateSession(transport)
        let board = AKFullRankingsViewController(context: akStateContext(session, section: .leaderboards),
            instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let window = akJourneyWindow(board)
        defer { window.close() }
        try await akJourneyAwait { !board.pager.isHidden && !board.table.rows.isEmpty }
        let ranks = board.table.rows.map(\.id)
        let path = "/api/rankings/Solo_Bass"
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let picker = try #require(board.pageMenus.instrument)
        picker.select(Instrument.bass.rawValue)
        try await akStateCount(transport, path, atLeast: 1)
        #expect(board.table.rows.isEmpty && board.pager.isHidden)
        #expect(akJourneyAX(board.view).filter { $0.id == "fst.full-rankings.loading" }.count == 1)
        let current = try #require(board.pageMenus.instrument)
        current.select(Instrument.lead.rawValue)
        await transport.release(path)
        try await akJourneyAwait { !board.pager.isHidden && board.table.rows.map(\.id) == ranks }
        #expect(board.table.accessibilityLabel() == "Lead Rankings")
        #expect(!akJourneyAX(board.view).contains { $0.name == "Bass Rankings" || $0.id == "fst.full-rankings.loading" })
    }

    @Test(arguments: [false, true])
    func changingLeaderboardContextHidesOldValuesUntilReady(changeMetric: Bool) async throws {
        let defaultsID = "fst.tests.leaderboards.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: defaultsID))
        defer { defaults.removePersistentDomain(forName: defaultsID) }
        defaults.set(true, forKey: ExperimentalRanks.storageKey)
        let transport = AKStateTransport()
        let session = try await akStateSession(transport, account: "fixture-player-1")
        _ = try await session.catalog()
        let dashboard = AKLeaderboardsViewController(context: akStateContext(session, section: .leaderboards), defaults: defaults)
        let window = akJourneyWindow(dashboard)
        defer { window.close() }
        let rowsID = "fst.leaderboards.instrument:Solo_Guitar.rows"
        try await akJourneyAwait { akStateView(dashboard.view, rowsID) != nil }
        let table = try #require(akStateView(dashboard.view, rowsID) as? AKRankingTable)
        #expect(table.rows.contains { $0.selected })
        let path = "/api/rankings/Solo_Guitar"
        let initial = await transport.count(path)
        await transport.hold(path)
        if changeMetric {
            let select = try #require(dashboard.pageMenus.rankBy?.select)
            select(RankingMetric.fcrate.rawValue)
        } else {
            session.deselectPlayer()
            dashboard.publicationDidChange()
        }
        try await akStateCount(transport, path, atLeast: initial + 1)
        #expect(table.isHiddenOrHasHiddenAncestor)
        #expect(dashboard.primaryList == nil && dashboard.quickLinks == nil && dashboard.copyText == nil)
        let tree = akJourneyAX(dashboard.view)
        #expect(tree.contains { $0.id == "fst.leaderboards.loading" })
        #expect(!tree.contains { $0.id == rowsID || $0.name.contains("Your rank") })
        await transport.release(path)
        try await akJourneyAwait { !table.isHiddenOrHasHiddenAncestor }
        if changeMetric {
            #expect(dashboard.pageMenus.rankBy?.selected == RankingMetric.fcrate.rawValue)
        } else {
            #expect(!table.rows.contains { $0.selected })
        }
    }

    @Test func replacedLeaderboardRetryCannotReplaceTheNewAccountsBoard() async throws {
        let transport = AKStateTransport()
        let path = "/api/rankings/Solo_Guitar"
        await transport.fail(path)
        let session = try await akStateSession(transport, account: "fixture-player-1")
        _ = try await session.catalog()
        let dashboard = AKLeaderboardsViewController(context: akStateContext(session, section: .leaderboards))
        let window = akJourneyWindow(dashboard)
        defer { window.close() }
        let cardID = "fst.leaderboards.card.Solo_Guitar"
        try await akJourneyAwait { akStateView(dashboard.view, cardID) != nil }
        let retry = try akStateRetry(dashboard.view, cardID)
        let initial = await transport.count(path)
        await transport.recover(path)
        await transport.delayNextFailure(path)
        retry.performClick(nil)
        try await akStateCount(transport, path, atLeast: initial + 1)
        session.deselectPlayer()
        dashboard.publicationDidChange()
        do {
            try await akJourneyAwait { akStateView(dashboard.view, cardID + ".view-all") != nil }
        } catch {
            await transport.finishDelayedFailure()
            throw error
        }
        await transport.finishDelayedFailure()
        var budget = NativeHostedPollBudget(.seconds(5))
        while await transport.retryCancelled == nil, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(10))
        }
        #expect(await transport.retryCancelled == true)
        let lead = try #require(akStateView(dashboard.view, "fst.leaderboards.instrument:Solo_Guitar.rows") as? AKRankingTable)
        #expect(!lead.rows.isEmpty && !lead.rows.contains { $0.selected })
        #expect(akStateView(dashboard.view, cardID + ".view-all") != nil)
    }

    @Test func overviewReflowsAndRefreshesWithoutDroppingKeyboardSelection() async throws {
        let session = try await akJourneySession()
        let dashboard = AKLeaderboardsViewController(context: akStateContext(session, section: .leaderboards))
        let window = akJourneyWindow(dashboard)
        defer { window.close() }
        let id = "fst.leaderboards.instrument:Solo_Bass.rows"
        try await akJourneyAwait { akStateView(dashboard.view, id) != nil }
        let table = try #require(akStateView(dashboard.view, id) as? AKRankingTable)
        let lead = try #require(akStateView(dashboard.view, "fst.leaderboards.instrument:Solo_Guitar.rows") as? AKRankingTable)
        let secondBassRow = lead.rows.count + 1 /* View All */ + 1
        dashboard.selectedIndex = secondBassRow
        #expect(table.selectedIndex == 1)
        let name = try #require(dashboard.copyText)
        #expect(window.makeFirstResponder(table))
        for width in [960, 620, 900] {
            dashboard.preferredContentSize = NSSize(width: width, height: 650)
            window.setContentSize(dashboard.preferredContentSize)
            window.layoutIfNeeded()
            dashboard.view.layoutSubtreeIfNeeded()
            #expect(dashboard.view.bounds.width == CGFloat(width))
            #expect(akStateView(dashboard.view, id) === table)
            #expect(window.firstResponder === table && dashboard.copyText == name)
        }
        await dashboard.refresh()
        #expect(akStateView(dashboard.view, id) === table)
        #expect(dashboard.selectedIndex == secondBassRow && dashboard.copyText == name)
        #expect(window.firstResponder === table)
    }

    @Test func pinnedRankCanSupersedeAHeldPageAndOpenStatistics() async throws {
        let transport = AKStateTransport()
        await transport.enableRankingPages()
        let session = try await akStateSession(transport, account: "fixture-player-1")
        _ = try await session.catalog()
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .leaderboards)
        let board = AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let window = akJourneyWindow(board)
        defer { window.close() }
        let id = "fst.full-rankings.spotlight-footer"
        try await akJourneyAwait { akStateView(board.view, id) != nil && !board.pager.isHidden }
        let path = "/api/rankings/Solo_Guitar"
        await transport.hold(path)
        let pinned = try #require(akStateView(board.view, id) as? NSButton)
        let next = try #require(akStateView(board.pager, "fst.full-rankings.page-next") as? NSButton)
        next.performClick(nil)
        try await akStateCount(transport, path, atLeast: 2)
        #expect(board.table.rows.isEmpty && navigator.pushed.isEmpty)
        #expect(akStateView(board.view, id) === pinned && !pinned.isHiddenOrHasHiddenAncestor)
        #expect(pinned.accessibilityLabel() == "Your rank, 1st. Jump to your position.")
        pinned.performClick(nil)
        try await akStateCount(transport, path, atLeast: 3)
        #expect(akStateView(board.view, id) === pinned && board.table.rows.isEmpty)
        #expect(pinned.accessibilityLabel() == "Your rank, 1st. Open your statistics.")
        try #require(window.makeFirstResponder(pinned))
        let enter = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        window.sendEvent(enter)
        #expect(navigator.pushed == [.statistics])
        await transport.release(path)
        try await akJourneyAwait { board.table.rows.first?.id == "fixture-player-1" }
        #expect(akStateView(board.view, id) === pinned && window.firstResponder === pinned)
        #expect(akStateView(board.pager, "fst.full-rankings.page-info")?.accessibilityValue() as? String == "1 of 3")
    }

    @Test func pendingBandPageKeepsTheBandActionAndPreviousSupersedesIt() async throws {
        let transport = AKStateTransport()
        let session = try await akStateSession(transport, account: "fixture-player-1")
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator)
        let board = AKSongBandLeaderboardViewController(context: context, song: song, type: BandType.duets.rawValue,
                                                        page: 1, focus: nil)
        let window = akJourneyWindow(board)
        defer { window.close() }
        let id = "fst.song-band-leaderboard.spotlight-footer"
        try await akJourneyAwait { akStateView(board.view, id) != nil && !board.pager.isHidden }
        let band = try #require(akStateView(board.view, id) as? NSButton)
        let previous = try #require(akStateView(board.pager, "fst.song-band-leaderboard.page-previous") as? NSButton)
        let path = "/api/leaderboard/fixture-pulse/bands/Band_Duets"
        await transport.hold(path)
        try #require(window.makeFirstResponder(band))
        band.performClick(nil)
        try await akStateCount(transport, path, atLeast: 2)
        #expect(board.table.rows.isEmpty && akStateView(board.view, id) === band)
        #expect(window.firstResponder === band)
        #expect(band.accessibilityLabel() == "Your band's rank, 29th. Open band.")
        band.performClick(nil)
        #expect(navigator.pushed.count == 1)
        #expect(previous.isEnabled)
        previous.performClick(nil)
        try await akStateCount(transport, path, atLeast: 3)
        #expect(window.firstResponder === band)
        #expect(band.accessibilityLabel() == "Your band's rank, 29th. Jump to your band's position.")
        await transport.release(path)
        try await akJourneyAwait { board.table.rows.first?.rank == 1 }
        #expect(window.firstResponder === band && akStateView(board.view, id) === band)
        #expect(akStateView(board.pager, "fst.song-band-leaderboard.page-info")?.accessibilityValue() as? String == "1 of 2")
    }

    @Test func soloFooterDisappearsWhenScoresFailDuringAPageRead() async throws {
        let transport = AKStateTransport()
        let session = try await akStateSession(transport, account: "fixture-player-2")
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        await session.refreshSelectedPlayer()
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator)
        let board = AKSongLeaderboardViewController(context: context, song: song, instrument: .lead, page: 1, focus: false)
        let window = akJourneyWindow(board)
        defer { window.close() }
        let id = "fst.song-leaderboard.spotlight-footer"
        try await akJourneyAwait { akStateView(board.view, id) != nil && !board.pager.isHidden }
        let path = "/api/leaderboard/fixture-pulse/Solo_Guitar"
        let pinned = try #require(akStateView(board.view, id) as? NSButton)
        let next = try #require(akStateView(board.pager, "fst.song-leaderboard.page-next") as? NSButton)
        await transport.hold(path)
        next.performClick(nil)
        try await akStateCount(transport, path, atLeast: 2)
        #expect(akStateView(board.view, id) === pinned && board.table.rows.isEmpty)
        let player = "/api/player/fixture-player-2"
        await transport.fail(player)
        await session.refreshSelectedPlayer()
        try await akJourneyAwait { akStateView(board.view, id) == nil }
        #expect(pinned.window == nil && pinned.action == nil && board.table.rows.isEmpty)
        #expect(board.copyText == nil && !board.pager.isHidden)
        await transport.recover(player)
        await session.refreshSelectedPlayer()
        try await akJourneyAwait { akStateView(board.view, id) != nil }
        #expect(board.table.rows.isEmpty && navigator.pushed.isEmpty)
        await transport.release(path)
        try await akJourneyAwait { board.table.rows.first?.rank == 26 }
    }

    @Test func manualRefreshHidesStaleBoardActionsAndRetainsTheMatchingFooter() async throws {
        let transport = AKStateTransport()
        let session = try await akStateSession(transport, account: "fixture-player-2")
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        await session.refreshSelectedPlayer()
        let context = akStateContext(session)
        let boards: [(AppRoute, String, String)] = [
            (.songLeaderboard(song, .lead, 1), "song-leaderboard", "/api/leaderboard/fixture-pulse/Solo_Guitar"),
            (.songBandLeaderboard(song, bandType: BandType.duets.rawValue), "song-band-leaderboard", "/api/leaderboard/fixture-pulse/bands/Band_Duets"),
            (.fullRankings(instrument: .lead, rankBy: "totalscore"), "full-rankings", "/api/rankings/Solo_Guitar"),
            (.bandRankings(bandType: BandType.duets.rawValue), "band-rankings", "/api/rankings/bands/Band_Duets"),
        ]
        for (route, name, path) in boards {
            let board = try #require(AKRouteDestination.make(route, context: context) as? AKRankingsPage)
            let window = akJourneyWindow(board)
            defer { window.close() }
            let id = "fst.\(name).spotlight-footer"
            let hasPinned = name != "band-rankings"
            try await akJourneyAwait { !board.table.rows.isEmpty && (!hasPinned || akStateView(board.view, id) != nil) }
            let button = akStateView(board.view, id) as? NSButton
            let priorCount = board.table.selectionCount
            let reads = await transport.count(path)
            board.table.selectedIndex = 0
            await transport.hold(path)
            await board.refresh()
            try await akStateCount(transport, path, atLeast: reads + 1)
            #expect(board.table.rows.isEmpty && board.copyText == nil && board.table.selectedIndex == nil)
            let loading = akStateView(board.view, "fst.\(name).loading")
            #expect(loading.flatMap(akStateSpinner)?.isHiddenOrHasHiddenAncestor == false)
            if hasPinned {
                #expect(button?.isEnabled == true && button === akStateView(board.view, id))
            }
            await transport.release(path)
            try await akJourneyAwait { board.table.selectionCount == priorCount }
            #expect(akStateView(board.view, "fst.\(name).loading") == nil)
        }
    }

    @Test func pendingAndFailedPagesRejectOldRowsEvenWhenSpotlightFinishes() async throws {
        let transport = AKStateTransport()
        let path = "/api/rankings/Solo_Guitar"
        let spotlight = path + "/fixture-player-1"
        await transport.enableRankingPages()
        let session = try await akStateSession(transport, account: "fixture-player-1")
        _ = try await session.catalog()
        await transport.hold(spotlight)
        let board = AKFullRankingsViewController(context: akStateContext(session, section: .leaderboards),
            instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let window = akJourneyWindow(board)
        defer { window.close() }
        try await akJourneyAwait { board.table.selectionCount > 0 && !board.pager.isHidden }
        try await akStateCount(transport, spotlight, atLeast: 1)
        await transport.hold(path)
        let next = try #require(akStateView(board.pager, "fst.full-rankings.page-next") as? NSButton)
        board.table.selectedIndex = 0
        next.performClick(nil)
        try await akStateCount(transport, path, atLeast: 2)
        await transport.release(spotlight)
        #expect(board.table.selectionCount == 0 && board.copyText == nil && !board.pager.isHidden)
        #expect(akStateView(board.pager, "fst.full-rankings.page-info")?.accessibilityValue() as? String == "2 of 3")
        #expect(akStateView(board.pager, "fst.full-rankings.page-previous")?.isAccessibilityEnabled() == true)
        #expect(akStateView(board.view, "fst.full-rankings.loading") != nil)
        await transport.fail(path)
        await transport.release(path)
        try await akJourneyAwait { akStateView(board.view, "fst.full-rankings.error") != nil }
        #expect(board.table.rows.isEmpty && board.pager.isHidden && board.pager.onChange == nil)
        await transport.recover(path)
        try akStateRetry(board.view, "fst.full-rankings.error").performClick(nil)
        try await akJourneyAwait { board.table.rows.first?.id == "fixture-state-page-2-0" }
        #expect(akStateView(board.pager, "fst.full-rankings.page-info")?.accessibilityValue() as? String == "2 of 3")
    }

    @Test func nativeRankingRowsKeepKeyboardTargetsAndPagination() async throws {
        let transport = AKStateTransport()
        await transport.enableRankingPages()
        let session = try await akStateSession(transport)
        let board = AKFullRankingsViewController(context: akStateContext(session, section: .leaderboards),
                                                 instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let window = akJourneyWindow(board, size: CGSize(width: 620, height: 700))
        defer { window.close() }
        try await akJourneyAwait { board.table.rows.count >= 2 && !board.pager.isHidden }
        let table = board.table
        let rows = table.rows
        #expect(rows.count >= 2)
        for index in rows.indices {
            #expect(table.tableView(table, heightOfRow: index) >= 44)
        }
        let first = try #require(table.tableView(table, viewFor: nil, row: 0))
        #expect(first.accessibilityRole() == .button && first.accessibilityLabel()?.contains(rows[0].name) == true)
        table.selectedIndex = 0
        #expect(table.selectedIndex == 0)
        #expect(window.makeFirstResponder(table))
        let down = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: String(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!),
            charactersIgnoringModifiers: String(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!), isARepeat: false, keyCode: 125))
        table.keyDown(with: down)
        #expect(table.selectedIndex == 1)
        let next = try #require(akStateView(board.pager, "fst.full-rankings.page-next") as? NSButton)
        #expect(next.isEnabled && next.accessibilityLabel() == "Next Page")
        next.performClick(nil)
        try await akJourneyAwait {
            akStateView(board.pager, "fst.full-rankings.page-info")?.accessibilityValue() as? String == "2 of 3"
                && !table.rows.isEmpty
        }
        #expect(table.rows.first?.id == "fixture-state-page-2-0")
        #expect(akStateView(board.pager, "fst.full-rankings.page-previous")?.isAccessibilityEnabled() == true)
        #expect(akStateView(board.pager, "fst.full-rankings.page-next")?.isAccessibilityEnabled() == true)
    }

    @Test(arguments: [false, true], [false, true])
    func removedSongRetiresBoardActionsAndRejectsLateResults(band: Bool, held: Bool) async throws {
        let transport = AKStateTransport()
        await transport.setPublication(7)
        let session = try await akStateSession(transport, account: "fixture-player-2")
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        await session.refreshSelectedPlayer()
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator)
        let route: AppRoute = band ? .songBandLeaderboard(song, bandType: BandType.duets.rawValue) : .songLeaderboard(song, .lead, 1)
        let board = try #require(AKRouteDestination.make(route, context: context) as? AKRankingsPage)
        let window = akJourneyWindow(board)
        defer { window.close() }
        let prefix = band ? "fst.song-band-leaderboard" : "fst.song-leaderboard"
        let path = band ? "/api/leaderboard/fixture-pulse/bands/Band_Duets" : "/api/leaderboard/fixture-pulse/Solo_Guitar"
        try await akJourneyAwait { !board.table.rows.isEmpty && !board.pager.isHidden }
        let pinned = try #require(akStateView(board.view, "\(prefix).spotlight-footer") as? NSButton)
        board.table.selectedIndex = 0
        if held {
            await transport.delayNextFailure(path)
            await board.refresh()
            try await akStateCount(transport, path, atLeast: 2)
        }
        await transport.setPublication(8, removing: song.songId)
        _ = try await session.refreshPublication()
        try await akJourneyAwait { akStateView(board.view, "\(prefix).unavailable") != nil }
        if held {
            await transport.finishDelayedFailure()
            var budget = NativeHostedPollBudget(.seconds(5))
            while await transport.retryCancelled == nil, !budget.isExhausted {
                try await budget.sleep(for: .milliseconds(20))
            }
            #expect(await transport.retryCancelled == true)
        }
        #expect(akStateView(board.view, "\(prefix).unavailable") != nil)
        #expect(board.table.rows.isEmpty && board.table.selectedIndex == nil && board.copyText == nil)
        #expect(board.pager.isHidden && board.pager.onChange == nil)
        #expect(pinned.window == nil && pinned.action == nil && board.pageMenus.bandSize == nil)
        let header = try #require(akStateView(board.view, "\(prefix).header") as? AKSongBoardHeader)
        #expect(!header.isEnabled && !header.accessibilityPerformPress())
        board.table.activateSelection()
        #expect(navigator.pushed.isEmpty)
        let count = await transport.count(path)
        await board.refresh()
        try await akJourneyAwait { akStateView(board.view, "\(prefix).unavailable") != nil }
        #expect(await transport.count(path) == count)
        await transport.setPublication(9)
        _ = try await session.refreshPublication()
        try await akJourneyAwait { !board.table.rows.isEmpty && !board.pager.isHidden }
        #expect(akStateView(board.view, "\(prefix).unavailable") == nil)
        #expect(header.isEnabled && header.accessibilityPerformPress())
        #expect(navigator.pushed == [.songDetail(song)])
    }

    @Test func attachedPathsRefreshesOnPublicationAndResumesWindowArtworkAfterClose() async throws {
        let transport = AKStateTransport()
        await transport.setPublication(7)
        let session = try await akStateSession(transport)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let owner = AKMainWindowController(model: MacAppModel(session: session, storage: nil))
        let window = try #require(owner.window)
        window.setFrameAutosaveName("")
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer { owner.dismissSheet(); window.close() }
        let root = try #require(window.contentView)
        func backdrop(in view: NSView) -> AKBackgroundHost? {
            if let host = view as? AKBackgroundHost { return host }
            return view.subviews.lazy.compactMap { backdrop(in: $0) }.first
        }
        let background = try #require(backdrop(in: root))
        #expect(!background.coveredBySheet)
        var announcements: [String] = []
        owner.announcePublication = { target, message in
            #expect(target === window)
            announcements.append(message)
        }
        let path = "/api/paths/fixture-pulse/Solo_Guitar/expert/data"
        await transport.hold(path)
        defer { Task { await transport.release(path) } }
        let sheet = AKSongPathsController(song: song, context: owner.context.with(surface: .sheet),
            instruments: [.lead], first: .lead, defaultDisplay: .text, warnAboutKaraoke: false, reduceMotion: { true })
        owner.presentSheet(sheet)
        try await akStateCount(transport, path, atLeast: 1)
        #expect(background.coveredBySheet)
        await transport.setPublication(8)
        _ = try await session.refreshPublication()
        try await akStateCount(transport, path, atLeast: 2)
        #expect(window.attachedSheet?.contentViewController === sheet)
        #expect(announcements == ["Loading new scores"])
        #expect(akJourneyAX(sheet.view).contains { $0.name == "Loading text path" })
        await transport.release(path)
        try await akJourneyAwait { akStateView(sheet.view, "fst.paths.text.Solo_Guitar.expert") != nil }
        #expect(akJourneyAX(sheet.view).contains { $0.id == "fst.paths.activation.1" && $0.isElement })
        owner.dismissSheet()
        try await akJourneyAwait { window.attachedSheet == nil && !background.coveredBySheet }
        #expect(announcements == ["Loading new scores"])
    }

    @Test func publicationRolloverRetainsNativeRowsUntilTheNextBoardArrives() async throws {
        let transport = AKStateTransport()
        await transport.setPublication(7)
        await transport.enableRankingPages()
        let session = try await akStateSession(transport)
        let context = akStateContext(session, section: .leaderboards)
        let board = AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore", page: 1, focus: false)
        let window = akJourneyWindow(board, size: CGSize(width: 900, height: 700))
        defer { window.close() }
        try await akJourneyAwait { board.table.rows.count >= 2 && session.publicationId == 7 }
        let previous = board.table.rows.map { $0.id }
        let table = board.table
        let original = try akJourneyBitmap(window, name: "state-rollover-before")
        #expect(nativeHostedContent(original).inkFraction > 0.0003)
        await transport.hold("/api/shop")
        await transport.setPublication(8)
        let refresh = Task { @MainActor in try await session.refreshPublication() }
        try await akStateCount(transport, "/api/shop", atLeast: 1)
        #expect(session.publicationId == 7 && session.pendingPublicationId == 8)
        #expect(board.table === table && table.rows.map { $0.id } == previous)
        #expect(akStateView(board.view, "fst.full-rankings.loading") == nil)
        await transport.hold("/api/rankings/Solo_Guitar")
        await transport.release("/api/shop")
        _ = try await refresh.value
        try await akJourneyAwait { session.publicationId == 8 }
        try await akStateCount(transport, "/api/rankings/Solo_Guitar", atLeast: 2)
        #expect(board.table === table && table.rows.map { $0.id } == previous)
        #expect(akStateView(board.view, "fst.full-rankings.loading") == nil)
        let pending = try akJourneyBitmap(window, name: "state-rollover-pending")
        #expect(nativeHostedContent(pending).inkFraction > 0.0003)
        await transport.release("/api/rankings/Solo_Guitar")
        try await akJourneyAwait {
            board.table.rows.count >= 2 && akStateView(board.pager, "fst.full-rankings.page-info") != nil
        }
        #expect(board.table === table && table.rows.map { $0.id } == previous)
        #expect(akJourneyNamedControls(akJourneyAX(board.view)).isEmpty)
    }
}

@MainActor
private func akStateTextView(_ root: NSView) -> NSTextView? {
    if let text = root as? NSTextView { return text }
    return root.subviews.lazy.compactMap(akStateTextView).first
}
#endif
