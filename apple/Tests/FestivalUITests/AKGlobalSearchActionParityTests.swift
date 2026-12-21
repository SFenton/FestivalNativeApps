#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Controlled fixture reads

private actor AKSearchActionTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private var held: [CheckedContinuation<Void, Never>] = []
    private var started: Set<String> = []
    private var completed: Set<String> = []
    private var released = false
    private let holdFixture: Bool
    private var counts: [String: Int] = [:]

    init(holdFixture: Bool = true) { self.holdFixture = holdFixture }

    func count(_ path: String) -> Int { counts[path, default: 0] }

    func hasStartedBoth() -> Bool {
        started.isSuperset(of: ["/api/account/search", "/api/bands/search"])
    }

    func hasCompletedBoth() -> Bool {
        completed.isSuperset(of: ["/api/account/search", "/api/bands/search"])
    }

    func release() {
        released = true
        let waiters = held
        held.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, url.host == "127.0.0.1", request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true
        else { throw FestivalAPIError.forbiddenRequestHeader }
        counts[url.path, default: 0] += 1
        let response = try await upstream.send(request)
        let term = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
        if term?.lowercased() == "fixture",
           ["/api/account/search", "/api/bands/search"].contains(url.path) {
            started.insert(url.path)
            if holdFixture && !released {
                await withCheckedContinuation { held.append($0) }
            }
            completed.insert(url.path)
        }
        return response
    }
}

@MainActor
private func akActionFind(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akActionFind($0, id) }.first
}

@MainActor
private func akActionSession(transport: any HTTPTransport, selected: Bool = false, origin: URL? = nil) async throws -> FestivalSession {
    let resolvedOrigin: URL
    if let origin { resolvedOrigin = origin } else { resolvedOrigin = try await RivalsMockService.shared.baseURL() }
    try #require(resolvedOrigin.scheme == "http" && resolvedOrigin.host == "127.0.0.1" && (resolvedOrigin.port ?? 0) > 0)
    let client = try FestivalAPI(baseURL: resolvedOrigin, transport: transport)
    let preferences = try #require(UserDefaults(suiteName: "fst.tests.ak-search-action.\(UUID().uuidString)"))
    let identity = try selected
        ? SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1"))
        : nil
    return FestivalSession(factory: { client }, artworkSettingsStorage: preferences, debugSelectedPlayer: identity)
}

@MainActor
private func akActionSheet(_ session: FestivalSession, spy: AKSheetsSpy) throws -> AKSearchSheetController {
    let preferences = try #require(UserDefaults(suiteName: "fst.tests.ak-search-model.\(UUID().uuidString)"))
    let context = AKContext(model: MacAppModel(session: session, storage: nil, preferences: preferences),
                            navigator: spy, surface: .sheet)
    spy.sheetContext = context
    return try #require(AKSheets.search(context: context) as? AKSearchSheetController)
}

@MainActor
private func akActionQuery(_ field: NSSearchField, sheet: AKSearchSheetController, text: String) {
    field.stringValue = text
    sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
}

@MainActor
private func akActionWait(_ condition: () async -> Bool) async throws {
    var budget = NativeHostedPollBudget(.seconds(12))
    while !(await condition()), !budget.isExhausted {
        try await budget.sleep(for: .milliseconds(40))
    }
    try #require(await condition())
}

// MARK: - Hosted search actions

@MainActor
@Suite(.serialized)
struct AKGlobalSearchActionParityTests {
    @Test func attachedSearchScopeThenSelectedPlayerOpensStatistics() async throws {
        _ = NSApplication.shared
        try #require(ProcessInfo.processInfo.environment["FST_DEBUG_WINDOW_SIZE"] != nil,
                     "Set FST_DEBUG_WINDOW_SIZE to disable window frame autosaving")
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { fixture.terminate() }
        let transport = AKSearchActionTransport(holdFixture: false)
        let session = try await akActionSession(transport: transport, selected: true, origin: origin)
        let preferences = try #require(UserDefaults(suiteName: "fst.tests.ak-search-shell.\(UUID().uuidString)"))
        let model = MacAppModel(session: session, storage: nil, preferences: preferences, initial: .songs)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: preferences), environment: [:])
        let owner = AKMainWindowController(model: model, launcher: launcher)
        let window = try #require(owner.window)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderOut(nil)
        defer { owner.close() }
        let item = try #require(window.toolbar?.items.first { $0.itemIdentifier.rawValue == "fst.toolbar.search" })
        let action = try #require(item.action)
        try #require(NSApp.sendAction(action, to: item.target, from: item))
        try await akJourneyAwait { window.attachedSheet?.contentViewController is AKSearchSheetController }
        let attached = try #require(window.attachedSheet)
        let sheet = try #require(attached.contentViewController as? AKSearchSheetController)
        let field = try #require(akActionFind(sheet.view, "fst.global-search.field") as? NSSearchField)
        let scopes = try #require(akActionFind(sheet.view, "fst.global-search.scope") as? NSSegmentedControl)
        try #require(attached.makeFirstResponder(field))
        akActionQuery(field, sheet: sheet, text: "Fixture")
        try await akJourneyAwait {
            sheet.model.songState == .ready && sheet.model.playerState == .ready && sheet.model.bandState == .ready
                && akJourneyReachableAX(sheet.view).contains { $0.id == "fst.global-search.result.song" }
        }
        let accountCount = await transport.count("/api/account/search")
        let bandCount = await transport.count("/api/bands/search")
        #expect(accountCount == 1 && bandCount == 1)
        _ = try akJourneyBitmap(attached, name: "search-edge-all", reachableOnly: true)

        scopes.selectedSegment = try #require(sheet.model.targets.scopes.firstIndex(of: .players))
        try #require(scopes.sendAction(scopes.action, to: scopes.target))
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(sheet.view)
            return nodes.contains { $0.id == "fst.global-search.result.player" && $0.name == "Fixture Player 1" }
                && !nodes.contains { $0.id == "fst.global-search.result.song" || $0.id == "fst.global-search.result.band" }
        }
        let scoped = akJourneyReachableAX(sheet.view)
        #expect(sheet.model.scope == .players && scopes.selectedSegment == 2)
        let scopeNodes = akJourneyReachableAX(scopes).filter { $0.role == "AXRadioButton" }
        #expect(scopeNodes.map(\.name) == ["All", "Songs", "Players", "Bands"])
        #expect(scopeNodes.map(\.value) == ["0", "0", "1", "0"])
        #expect(scoped.filter { $0.id == "fst.global-search.result.player" }.map(\.name)
            == ["Fixture Player 1", "Fixture Player 2"])
        #expect(scoped.filter { $0.id == "fst.global-search.result.player" }.allSatisfy { $0.role == "AXButton" && $0.enabled })
        #expect(attached.firstResponder === field || attached.firstResponder === field.currentEditor())
        #expect(await transport.count("/api/account/search") == accountCount)
        #expect(await transport.count("/api/bands/search") == bandCount)
        _ = try akJourneyBitmap(attached, name: "search-edge-players", reachableOnly: true)

        func views(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(views) }
        let player = try #require(views(sheet.view).first {
            $0.accessibilityIdentifier() == "fst.global-search.result.player"
                && $0.accessibilityLabel() == "Fixture Player 1"
        })
        try #require(player.accessibilityPerformPress())
        let root = try #require(window.contentView)
        try await akJourneyAwait {
            window.attachedSheet == nil && model.navigation.selected == .statistics
                && akJourneyReachableAX(root).contains { $0.id == "fst.player.available" }
                && akJourneyReachableAX(root).contains { $0.name.contains("Fixture Player 1") }
        }
        #expect(session.selectedPlayer?.accountId == "fixture-player-1")
        _ = try akJourneyBitmap(window, name: "search-edge-statistics", reachableOnly: true)
    }

    @Test(arguments: [false, true])
    func lateAccountAndBandResponsesCannotReplaceNewQueryOrClear(clear: Bool) async throws {
        let transport = AKSearchActionTransport()
        let session = try await akActionSession(transport: transport)
        let spy = AKSheetsSpy()
        let sheet = try akActionSheet(session, spy: spy)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer {
            window.close()
            Task { await transport.release() }
        }
        let field = try #require(akActionFind(sheet.view, "fst.global-search.field") as? NSSearchField)
        akActionQuery(field, sheet: sheet, text: "Fixture")
        try await akActionWait { await transport.hasStartedBoth() }
        if clear {
            let button = try #require((field.cell as? NSSearchFieldCell)?.cancelButtonCell)
            try #require(field.sendAction(button.action, to: button.target))
            try await akJourneyAwait { sheet.model.query.isEmpty }
        } else {
            akActionQuery(field, sheet: sheet, text: "zznomatchqq")
            try await akJourneyAwait {
                sheet.model.query == "zznomatchqq" && sheet.model.playerState == .ready
                    && sheet.model.bandState == .ready && !sheet.model.isSearching
            }
        }
        await transport.release()
        try await akActionWait { await transport.hasCompletedBoth() }
        try await Task.sleep(for: .milliseconds(850))
        let nodes = akJourneyReachableAX(sheet.view)
        #expect(sheet.model.query == (clear ? "" : "zznomatchqq"))
        #expect(sheet.model.players.isEmpty && sheet.model.bands.isEmpty)
        #expect(!sheet.model.isSearching)
        #expect(nodes.contains { $0.id == "fst.global-search.hint" && $0.role == "AXStaticText" })
        #expect(!nodes.contains { $0.id.hasPrefix("fst.global-search.result.") || $0.id.hasSuffix("-error") })
        #expect(spy.pushed.isEmpty && spy.dismissed == 0)
    }

    @Test(arguments: ["song", "player", "selected-player", "band"])
    func keyboardActivatesRealFixtureResult(kind: String) async throws {
        let session = try await akActionSession(transport: URLSessionHTTPTransport(), selected: kind == "selected-player")
        let spy = AKSheetsSpy()
        let sheet = try akActionSheet(session, spy: spy)
        let window = akJourneyWindow(sheet, size: CGSize(width: 880, height: 640))
        defer { window.close() }
        let field = try #require(akActionFind(sheet.view, "fst.global-search.field") as? NSSearchField)
        let scopes = try #require(akActionFind(sheet.view, "fst.global-search.scope") as? NSSegmentedControl)
        let table = try #require(akActionFind(sheet.view, "fst.sheet.results") as? AKSheetsTable)
        let scope: GlobalSearchScope = kind == "song" ? .songs : kind == "band" ? .bands : .players
        scopes.selectedSegment = try #require(sheet.model.targets.scopes.firstIndex(of: scope))
        try #require(scopes.sendAction(scopes.action, to: scopes.target))
        akActionQuery(field, sheet: sheet, text: "Fixture")
        try await akJourneyAwait { !table.isHidden && !table.rows.filter(\.activatable).isEmpty }
        sheet.view.layoutSubtreeIfNeeded()
        let nodes = akJourneyReachableAX(sheet.view)
        let first = try #require(nodes.first { $0.id.hasPrefix("fst.global-search.result.") })
        #expect(first.role == "AXButton" && first.enabled && !first.name.isEmpty)
        try #require(window.makeFirstResponder(field))
        try akChromeKey(window, "down")
        try #require(window.firstResponder === table.table)
        let selected = try #require(akJourneyReachableAX(sheet.view).first { $0.id == first.id && $0.selected })
        #expect(selected.name == first.name)
        #expect(spy.pushed.isEmpty)
        try akChromeKey(window, "return")
        #expect(spy.dismissed == 1 && spy.pushed.count == 1)
        switch kind {
        case "song":
            guard case let .songDetail(song)? = spy.pushed.first else {
                Issue.record("Keyboard did not open a song"); return
            }
            #expect(first.name.contains(song.title))
        case "player":
            #expect(spy.pushed == [.player(accountId: "fixture-player-1", displayName: "Fixture Player 1")])
            #expect(session.selectedPlayer == nil)
        case "selected-player":
            #expect(spy.pushed == [.statistics])
            #expect(session.selectedPlayer?.accountId == "fixture-player-1")
        default:
            guard case let .band(bandId, name, _, _)? = spy.pushed.first else {
                Issue.record("Keyboard did not open a band"); return
            }
            #expect(bandId == "fixture-band-1")
            #expect(name.map { first.name.contains($0) } == true)
            #expect(session.selectedPlayer == nil)
        }
    }
}
#endif
