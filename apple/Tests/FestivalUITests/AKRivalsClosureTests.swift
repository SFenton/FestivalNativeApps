#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import Foundation
import Testing
@testable import FestivalUI

private actor AKRivalsClosureTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private var failures: Set<String> = []
    private var paths: [String: Int] = [:]
    private var metrics: [String: Int] = [:]
    private var rivalName: String?
    private var held: Set<String> = []
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var finished: [String: Int] = [:]
    private(set) var cancellations: [String: Int] = [:]

    func fail(_ path: String) { failures.insert(path) }
    func recover(_ path: String) { failures.remove(path) }
    func hold(_ path: String) { held.insert(path) }
    func release(_ path: String) {
        held.remove(path)
        let pending = waiters.removeValue(forKey: path) ?? []
        for waiter in pending { waiter.resume() }
    }
    func count(_ path: String) -> Int { paths[path, default: 0] }
    func waitForRequest(_ path: String) async throws {
        var budget = NativeHostedPollBudget(.seconds(5))
        while count(path) == 0, !budget.isExhausted { try await budget.sleep(for: .milliseconds(10)) }
        try #require(count(path) > 0)
    }
    func count(_ path: String, rank: String) -> Int { metrics["\(path)|\(rank)", default: 0] }
    func completed(_ path: String) -> Int { finished[path, default: 0] }
    func renameRival(_ name: String) { rivalName = name }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil else { throw FestivalAPIError.forbiddenRequestHeader }
        paths[url.path, default: 0] += 1
        if let rank = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "rankBy" })?.value {
            metrics["\(url.path)|\(rank)", default: 0] += 1
        }
        if held.contains(url.path) {
            await withCheckedContinuation { waiters[url.path, default: []].append($0) }
            if Task.isCancelled {
                cancellations[url.path, default: 0] += 1
                throw CancellationError()
            }
        }
        if failures.contains(url.path) {
            finished[url.path, default: 0] += 1
            return HTTPResult(status: 503, data: Data(), headers: ["Retry-After": "60", ServiceFreezeReason.header: "scrape"])
        }
        let response = try await upstream.send(request)
        finished[url.path, default: 0] += 1
        guard let rivalName, url.path.hasSuffix("/rivals/Solo_Guitar/f1c749eb07c32578cfa3e59ec38c03a8"),
              response.status == 200 else { return response }
        guard var body = try JSONSerialization.jsonObject(with: response.data) as? [String: Any],
              var rival = body["rival"] as? [String: Any] else { throw RivalsAPIError.invalidResponse }
        rival["displayName"] = rivalName
        body["rival"] = rival
        let headers = ["Content-Type", "Cache-Control", "X-FST-Publication-Id", "ETag"].reduce(into: [String: String]()) {
            if let value = response.header($1) { $0[$1] = value }
        }
        return HTTPResult(status: response.status, data: try JSONSerialization.data(withJSONObject: body), headers: headers)
    }
}

@MainActor
private func akRivalsClosureSession(_ account: String = "fixture-riv", transport: AKRivalsClosureTransport? = nil, owned: AKHostedPreferences? = nil) async throws -> FestivalSession {
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: transport ?? AKRivalsClosureTransport())
    let defaults: UserDefaults = if let owned { owned } else { try #require(UserDefaults(suiteName: "fst.tests.ak-rivals-closure.\(UUID().uuidString)")) }
    defaults.set(Data("{\"accountId\":\"\(account)\",\"displayName\":\"Fixture Viewer\"}".utf8), forKey: SelectedPlayerIdentity.storageKey)
    return owned.map { akRivalsClosureOwnedSession(client, $0) } ?? FestivalSession(factory: { client }, selectionStorage: defaults)
}

@MainActor
private func akRivalsClosureSettings(_ charts: [Instrument] = [.lead, .bass], owned: AKHostedPreferences? = nil) throws -> UserDefaults {
    let suite = "fst.tests.ak-rivals-closure.\(UUID().uuidString)"
    let defaults: UserDefaults = if let owned { owned } else { try #require(UserDefaults(suiteName: suite)) }
    let keys = ["showLead", "showBass", "showDrums", "showVocals", "showProLead", "showProBass", "showKaraoke", "showProCymbals", "showProDrums"]
    for (index, instrument) in Instrument.allCases.enumerated() { defaults.set(charts.contains(instrument), forKey: "fst.settings.\(keys[index])") }
    return defaults
}

@MainActor
private func akRivalsClosureContext(_ session: FestivalSession, navigator: AKStateNavigator? = nil, section: FestivalSection = .rivals, preferences: UserDefaults? = nil) -> AKContext {
    let context = AKContext(model: preferences.map { MacAppModel(session: session, storage: nil, preferences: $0) } ?? MacAppModel(session: session, storage: nil), navigator: navigator, section: section)
    navigator?.context = context
    return context
}

@MainActor
private func akRivalsClosureView(_ view: NSView, _ id: String) -> NSView? {
    if view.accessibilityIdentifier() == id { return view }
    return view.subviews.lazy.compactMap { akRivalsClosureView($0, id) }.first
}

@MainActor
private func akRivalsClosureRow(_ page: AKRivalsListController, _ id: String) -> AKRivalsCell? {
    (0..<page.table.numberOfRows).lazy.compactMap {
        page.table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? AKRivalsCell
    }.first { $0.accessibilityIdentifier() == id }
}

@MainActor
private func akRivalsClosureIndex(_ page: AKRivalsListController, _ id: String) -> Int? {
    (0..<page.table.numberOfRows).first {
        page.table.view(atColumn: 0, row: $0, makeIfNecessary: true)?.accessibilityIdentifier() == id
    }
}

@MainActor
private func akRivalsClosureSectionRows(_ page: AKRivalsListController, _ section: String) throws -> [Int] {
    let start = try #require(akRivalsClosureIndex(page, "fst.rivals.section.\(section)"))
    let end = ((start + 1)..<page.table.numberOfRows).first {
        page.table.view(atColumn: 0, row: $0, makeIfNecessary: true)?.accessibilityIdentifier().hasPrefix("fst.rivals.section.") == true
    } ?? page.table.numberOfRows
    return (start + 1..<end).filter {
        page.table.view(atColumn: 0, row: $0, makeIfNecessary: true)?.accessibilityIdentifier().hasPrefix("fst.rivals.row.") == true
    }
}

@MainActor
private func akRivalsClosureSectionError(_ page: AKRivalsListController, _ section: String) throws -> AKRivalsCell {
    let start = try #require(akRivalsClosureIndex(page, "fst.rivals.section.\(section)"))
    let cell = try #require(page.table.view(atColumn: 0, row: start + 1, makeIfNecessary: true) as? AKRivalsCell)
    #expect(cell.accessibilityIdentifier() == "fst.rivals.error")
    return cell
}

@MainActor
private func akRivalsClosureFields(_ view: NSView) -> [NSTextField] {
    (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(akRivalsClosureFields)
}

@MainActor
private func akRivalsClosureKey(_ window: NSWindow, _ key: UInt16) throws {
    let value = key == 36 ? "\r" : key == 119 ? String(try #require(UnicodeScalar(UInt16(NSEndFunctionKey))))
        : String(try #require(UnicodeScalar(UInt16(NSDownArrowFunctionKey))))
    let flags: NSEvent.ModifierFlags = key == 36 ? [] : [.function, .numericPad]
    let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: value, charactersIgnoringModifiers: value, isARepeat: false, keyCode: key))
    window.sendEvent(event)
}

@MainActor
private func akRivalsClosureMouse(_ type: NSEvent.EventType, view: NSView, point: NSPoint, window: NSWindow) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
}

private let akRivalsClosureLead = [
    (id: "f1c749eb07c32578cfa3e59ec38c03a8", name: "Fixture Rival Golf", ahead: 128, behind: 243, shared: 371),
    (id: "f1c7f9da2f4c13b52437fac7ae3f9120", name: "Fixture Rival Echo", ahead: 38, behind: 385, shared: 423),
    (id: "f1c74606d0c9692c3273311486f53945", name: "Fixture Rival Alpha", ahead: 169, behind: 244, shared: 413),
    (id: "f1c725ca7ae938ccd4c504e849839509", name: "Fixture Rival Charlie", ahead: 359, behind: 101, shared: 460),
    (id: "f1c71052e0052ae7143f3b3c750f2f49", name: "Fixture Rival Bravo", ahead: 448, behind: 86, shared: 535),
    (id: "f1c7982fe2046cb408d1d5e922dbf13e", name: "Fixture Rival Foxtrot", ahead: 173, behind: 147, shared: 320),
]

private struct AKRivalsClosureSuggestionsTransport: HTTPTransport {
    let fixture = AKSuggestionsFixture.rivals
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, url.host == "127.0.0.1", request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil else { throw FestivalAPIError.forbiddenRequestHeader }
        if url.path == "/api/publication" {
            return try response(["contractVersion": 1, "publicationId": 7, "publishedScrapeId": 42, "readyForPinning": true,
                                 "pinningEnabled": true, "unreadySurfaces": [] as [String]])
        }
        if url.path == "/api/songs" {
            return try response(["count": fixture.count, "currentSeason": 9, "songs": (0..<fixture.count).map(fixture.song)], publication: true)
        }
        if url.path == "/api/player/\(AKSuggestionsFixture.player)" {
            return try response(["accountId": AKSuggestionsFixture.player, "displayName": "Fixture Suggestions Player",
                                 "totalScores": fixture.scoreCount, "scores": fixture.scores()], publication: true)
        }
        if url.path == "/api/player/\(AKSuggestionsFixture.player)/rivals/all" {
            return try response(fixture.rivalResponse(), publication: true)
        }
        return try await URLSessionHTTPTransport().send(request)
    }

    private func response(_ object: [String: Any], publication: Bool = false) throws -> HTTPResult {
        HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: object),
                   headers: publication ? ["X-FST-Publication-Id": "7"] : [:])
    }
}

@MainActor
@Suite(.serialized)
struct AKRivalsClosureTests {
    @Test func rowSecondaryActionsTargetThePointerWithoutActivatingTheRow() throws {
        let session = FestivalSession(factory: { throw URLError(.unsupportedURL) })
        let navigator = AKStateNavigator()
        let page = AKRivalsListController(context: akRivalsClosureContext(session, navigator: navigator))
        let window = akJourneyWindow(page, size: CGSize(width: 600, height: 500))
        defer { window.close() }
        var activations = 0
        let first = AKRivalsItem("first", title: "First", action: { activations += 1 },
                                 contextMenu: .player(accountId: "first", displayName: "First"))
        let second = AKRivalsItem("second", title: "Second", action: { activations += 1 },
                                  contextMenu: .player(accountId: "second", displayName: "Second"))
        let unlinked = AKRivalsItem("spotlight", title: "Spotlight", action: { activations += 1 })
        page.setGroups([AKRivalsGroup("board", title: "Board", items: [first, second, unlinked])])
        page.view.layoutSubtreeIfNeeded()
        let index = try #require(akRivalsClosureIndex(page, "second"))
        let cell = try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)
        let point = NSPoint(x: cell.bounds.midX, y: cell.bounds.midY)
        let event = try akRivalsClosureMouse(.rightMouseDown, view: cell, point: point, window: window)
        page.selectedIndex = 0
        var presented: [(NSMenu, NSView, NSEvent?)] = []
        page.menuPresenter = { presented.append(($0, $1, $2)) }
        #expect(page.table.row(at: page.table.convert(event.locationInWindow, from: nil)) == index)
        #expect(page.table.menu(for: event)?.items.map(\.title) == ["View Profile", "View Bands", "Copy Name"])
        page.table.rightMouseDown(with: event)
        #expect(page.selectedItem?.id == "second")
        #expect(window.firstResponder === page.table)
        try #require(presented.count == 1)
        #expect(presented[0].1 === page.table && presented[0].2 === event)
        #expect(activations == 0)
        let profile = try #require(presented.first?.0.item(withTitle: "View Profile"))
        let target = try #require(profile.target as? NSObject)
        _ = target.perform(try #require(profile.action), with: profile)
        #expect(navigator.details == [.player(accountId: "second", displayName: "Second")])
        #expect(navigator.pushed.isEmpty && activations == 0)

        #expect(cell.accessibilityPerformShowMenu())
        try #require(presented.count == 2)
        #expect(presented[1].1 === cell && presented[1].2 == nil)
        #expect(activations == 0)
        let heading = try #require(akRivalsClosureIndex(page, "fst.rivals.section.board"))
        let unlinkedIndex = try #require(akRivalsClosureIndex(page, "spotlight"))
        for row in [heading, unlinkedIndex] {
            let rect = page.table.rect(ofRow: row)
            let noMenu = try akRivalsClosureMouse(.rightMouseDown, view: page.table,
                point: NSPoint(x: rect.midX, y: rect.midY), window: window)
            #expect(page.table.menu(for: noMenu) == nil)
        }
        let unlinkedCell = try #require(page.table.view(atColumn: 0, row: unlinkedIndex, makeIfNecessary: true) as? AKRivalsCell)
        #expect(!unlinkedCell.accessibilityPerformShowMenu())
        #expect(presented.count == 2 && activations == 0)
    }

    @Test func rowMouseReleaseFocusAndScopedRouteSelectionStayIndependent() throws {
        let session = FestivalSession(factory: { throw URLError(.unsupportedURL) })
        let navigator = AKStateNavigator()
        let page = AKRivalsListController(context: akRivalsClosureContext(session, navigator: navigator))
        let window = akJourneyWindow(page, size: CGSize(width: 600, height: 500))
        defer { window.close() }
        let lead = RivalScope.song(instruments: ["Solo_Guitar"])
        let bass = RivalScope.song(instruments: ["Solo_Bass"])
        let leadRoute = AppRoute.rivalDetail(rivalId: "same", name: "Rival", scope: lead)
        let bassRoute = AppRoute.rivalDetail(rivalId: "same", name: "Rival", scope: bass)
        let first = AKRivalsItem("same", title: "Lead", action: { navigator.selectDetail(leadRoute) }, selectionRoute: leadRoute)
        let second = AKRivalsItem("same", title: "Bass", action: { navigator.selectDetail(bassRoute) }, selectionRoute: bassRoute)
        page.setGroups([AKRivalsGroup("lead", title: "Lead", items: [first]),
                        AKRivalsGroup("bass", title: "Bass", items: [second])])
        page.view.layoutSubtreeIfNeeded()
        #expect(window.makeFirstResponder(page.table))
        try akRivalsClosureKey(window, 125)
        let leadIndex = try #require(page.rivalRow(account: "same", scope: lead))
        let bassIndex = try #require(page.rivalRow(account: "same", scope: bass))
        #expect(page.table.selectedRow == leadIndex)
        #expect(page.rivalRow(account: "same", scope: nil) == leadIndex)
        #expect(page.rivalRow(account: "missing", scope: nil) == nil)
        page.table.selectRowIndexes(IndexSet(integer: bassIndex), byExtendingSelection: false)
        #expect(page.rivalRow(account: "same", scope: nil) == bassIndex)
        #expect(page.rivalRow(account: "same", scope: lead) == leadIndex)
        let cell = try #require(page.table.view(atColumn: 0, row: bassIndex, makeIfNecessary: true) as? AKRivalsCell)
        let outside = try akRivalsClosureMouse(.leftMouseUp, view: cell,
            point: NSPoint(x: cell.bounds.maxX + 10, y: cell.bounds.midY), window: window)
        cell.mouseUp(with: outside)
        #expect(navigator.details.isEmpty)
        let inside = try akRivalsClosureMouse(.leftMouseUp, view: cell,
            point: NSPoint(x: cell.bounds.midX, y: cell.bounds.midY), window: window)
        cell.mouseUp(with: inside)
        #expect(navigator.details == [bassRoute] && navigator.pushed.isEmpty)
        let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53))
        page.table.keyDown(with: escape)
        #expect(page.selectedIndex == nil && window.firstResponder === page.table)
    }

    @Test(arguments: [FestivalSection.rivals, .compete])
    func keyboardScopesAnUnscopedDetailWhenTheSameRivalAppearsAgain(section: FestivalSection) async throws {
        let session = try await akRivalsClosureSession()
        let navigator = AKStateNavigator()
        let context = akRivalsClosureContext(session, navigator: navigator, section: section)
        let page = AKRivalsListController(context: context)
        let stack = AKSectionStack(section: section, context: context, rootFactory: { _, _ in page })
        let window = akJourneyWindow(stack, size: CGSize(width: 1200, height: 700))
        defer { window.close() }
        stack.apply(width: 1200)
        let account = try #require(akRivalsClosureLead.first).id
        let rowID = "fst.rivals.row.\(account)"
        let lead = AppRoute.rivalDetail(rivalId: account, name: "Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let bass = AppRoute.rivalDetail(rivalId: account, name: "Golf", scope: .song(instruments: ["Solo_Bass"]))
        let groups = [
            AKRivalsGroup("lead", title: "Lead", items: [
                AKRivalsItem(rowID, title: "Golf", action: { navigator.selectDetail(lead) }, selectionRoute: lead),
            ], action: AKRivalsItem("lead.view-all", title: "View All", action: {})),
            AKRivalsGroup("bass", title: "Bass", items: [
                AKRivalsItem(rowID, title: "Golf", action: { navigator.selectDetail(bass) }, selectionRoute: bass),
            ]),
        ]
        page.setGroups(groups)
        let unscoped = AppRoute.rivalDetail(rivalId: account, name: "Golf", scope: nil)
        context.model.navigation.paths[stack.destination] = [unscoped]
        stack.apply(width: 1200)
        try #require(stack.hasDetailPane && page.selectedItem?.selectionRoute == lead)
        #expect(navigator.details.isEmpty)
        try #require(window.makeFirstResponder(page.table))
        try akChromeKey(window, "down")
        try #require(page.selectedItem?.id == "lead.view-all")
        page.setGroups(groups)
        #expect(page.selectedItem?.id == "lead.view-all" && navigator.details.isEmpty)
        try akChromeKey(window, "down")
        #expect(page.selectedItem?.selectionRoute == bass)
        #expect(navigator.details == [bass] && navigator.pushed.isEmpty)
        #expect(window.firstResponder === page.table)
        context.model.navigation.paths[stack.destination] = [bass]
        stack.apply(width: 1200)
        page.setGroups(groups)
        page.view.layoutSubtreeIfNeeded()
        #expect(navigator.details == [bass])
        let matching = akJourneyReachableAX(page.table).filter { $0.id == rowID }
        #expect(matching.map(\.selected) == [false, true])
        try akChromeKey(window, "up")
        try akChromeKey(window, "up")
        #expect(navigator.details == [bass, lead])
    }

    @Test(arguments: [CGFloat(380), 1700])
    func pendingRivalGroupCannotStealViewAllFromTheKeyboardInSplitDetail(height: CGFloat) async throws {
        let transport = AKRivalsClosureTransport()
        let bass = "/api/player/fixture-riv/rivals/Solo_Bass"
        await transport.hold(bass)
        defer { Task { await transport.release(bass) } }
        let session = try await akRivalsClosureSession(transport: transport)
        let navigator = AKStateNavigator()
        let context = akRivalsClosureContext(session, navigator: navigator)
        let page = AKRivalsController(context: context)
        page.settings = try akRivalsClosureSettings()
        let stack = AKSectionStack(section: .rivals, context: context, rootFactory: { _, _ in page })
        let window = akJourneyWindow(stack, size: CGSize(width: 1200, height: height))
        defer { window.close() }
        stack.apply(width: 1200)
        try await transport.waitForRequest(bass)
        let action = "fst.rivals.Solo_Guitar.view-all"
        try await akJourneyAwait { akRivalsClosureIndex(page, action) != nil }
        let scope = RivalScope.song(instruments: ["Solo_Guitar"])
        let id = try #require(akRivalsClosureLead.last).id
        let route = AppRoute.rivalDetail(rivalId: id, name: nil, scope: scope)
        context.model.navigation.paths[.rivals] = [route]
        stack.apply(width: 1200)
        try #require(stack.hasDetailPane && page.selectedItem?.id == "fst.rivals.row.\(id)")
        try #require(window.makeFirstResponder(page.table))
        page.scrollSelectionToVisible()
        try akChromeKey(window, "down")
        try #require(page.selectedItem?.id == action)
        let before = page.table.selectedRow
        try #require(page.table.visibleRect.intersects(page.table.rect(ofRow: before)))
        await transport.release(bass)
        try await akJourneyAwait { akRivalsClosureIndex(page, "fst.rivals.Solo_Bass.view-all") != nil }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        let after = try #require(akRivalsClosureIndex(page, action))
        #expect(after != before, "The newly loaded Common group should move the Lead action")
        #expect(page.table.selectedRow == after && page.selectedItem?.id == action)
        #expect(page.copyText == nil && window.firstResponder === page.table)
        #expect(context.model.navigation.paths[.rivals] == [route] && navigator.details.isEmpty)
        #expect(page.table.visibleRect.intersects(page.table.rect(ofRow: after)))
        #expect(akJourneyReachableAX(page.table).contains { $0.id == action && $0.selected && $0.role == "AXButton" })
        try akChromeKey(window, "return")
        #expect(navigator.pushed == [.allRivals(scope: scope)])
        let replacement = try #require(akRivalsClosureLead.first).id
        context.model.navigation.paths[.rivals] = [.rivalDetail(rivalId: replacement, name: nil, scope: scope)]
        stack.apply(width: 1200)
        #expect(page.selectedItem?.id == "fst.rivals.row.\(replacement)")
    }

    @Test func openRivalDetailFollowsTheExactKeyboardSelectionWithoutPushing() async throws {
        let model = MacAppModel(session: try await akJourneySession(player: true), storage: nil, initial: .rivals)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        defer { withExtendedLifetime(owner) { window.close() } }
        let content = try #require(window.contentView)
        let table = try #require(akRivalsClosureView(content, "fst.rivals.list") as? AKRivalsTable)
        let page = try #require(table.delegate as? AKRivalsController)
        try await akJourneyAwait { page.selectionCount > 3 }
        #expect(window.makeFirstResponder(table))
        try akRivalsClosureKey(window, 125)
        try akRivalsClosureKey(window, 125)
        let opened = try #require(page.selectedItem)
        try akRivalsClosureKey(window, 36)
        try await akJourneyAwait { model.navigation.paths[.rivals]?.last != nil }
        #expect(window.makeFirstResponder(table))
        try akRivalsClosureKey(window, 125)
        let next = try #require(page.selectedItem)
        #expect(next.id != opened.id)
        try await akJourneyAwait {
            guard case let .rivalDetail(id, _, _)? = model.navigation.paths[.rivals]?.last else { return false }
            return next.id == "fst.rivals.row.\(id)"
        }
        #expect(model.navigation.paths[.rivals]?.count == 1)
        page.selectedIndex = page.selectionCount - 1
        if page.selectedItem?.isCardAction == true {
            #expect(page.copyText == nil && model.navigation.paths[.rivals]?.count == 1)
            try akChromeKey(window, "up")
        }
        let last = try #require(page.selectedItem)
        try await akJourneyAwait {
            guard case let .rivalDetail(id, _, _)? = model.navigation.paths[.rivals]?.last else { return false }
            return last.id == "fst.rivals.row.\(id)"
        }
        #expect(model.navigation.paths[.rivals]?.count == 1)
    }

    @Test func nativeSettingsGateAndComboRowsKeepTheirOwnScope() async throws {
        let defaults = try akRivalsClosureSettings()
        let session = try await akRivalsClosureSession()
        let navigator = AKStateNavigator()
        let page = AKRivalsController(context: akRivalsClosureContext(session, navigator: navigator))
        page.settings = defaults
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 1800))
        defer { window.close() }
        try await akJourneyAwait {
            akRivalsClosureIndex(page, "fst.rivals.combo.view-all") != nil
                && akRivalsClosureIndex(page, "fst.rivals.loading") == nil
        }
        let combo = try #require(akRivalsClosureIndex(page, "fst.rivals.section.combo"))
        let lead = try #require(akRivalsClosureIndex(page, "fst.rivals.section.Solo_Guitar"))
        let common = try #require(akRivalsClosureIndex(page, "fst.rivals.section.common"))
        #expect(common < combo && combo < lead)
        #expect(page.instruments == [.lead, .bass])
        #expect(window.makeFirstResponder(page.table))
        try #require(common < combo)
        let row = try #require((common + 1..<combo).first { index in
            page.table.view(atColumn: 0, row: index, makeIfNecessary: true)?.accessibilityIdentifier()
                == "fst.rivals.row.f1c749eb07c32578cfa3e59ec38c03a8"
        })
        page.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        try akRivalsClosureKey(window, 36)
        #expect(navigator.details.last == .rivalDetail(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "Fixture Rival Golf",
                                                      scope: .song(instruments: ["Solo_Guitar", "Solo_Bass"])))
        try #require(combo < lead)
        let comboRow = try #require((combo + 1..<lead).first { index in
            (page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)?
                .accessibilityIdentifier().hasPrefix("fst.rivals.row.") == true
        })
        page.table.selectRowIndexes(IndexSet(integer: comboRow), byExtendingSelection: false)
        try akRivalsClosureKey(window, 36)
        if case let .rivalDetail(_, _, scope)? = navigator.details.last {
            #expect(scope == .combo(token: "03", instruments: ["Solo_Guitar", "Solo_Bass"]))
        } else { Issue.record("Combo row did not retain its own scope") }
        let bass = try #require(akRivalsClosureIndex(page, "fst.rivals.section.Solo_Bass"))
        try #require(lead < bass)
        let leadRow = try #require((lead + 1..<bass).first { index in
            (page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)?
                .accessibilityIdentifier().hasPrefix("fst.rivals.row.") == true
        })
        page.table.selectRowIndexes(IndexSet(integer: leadRow), byExtendingSelection: false)
        try akRivalsClosureKey(window, 36)
        if case let .rivalDetail(_, _, scope)? = navigator.details.last {
            #expect(scope == .song(instruments: ["Solo_Guitar"]))
        } else { Issue.record("Lead row did not retain its own scope") }
        page.textScale = 1.75
        window.setContentSize(NSSize(width: 340, height: 1400))
        page.view.layoutSubtreeIfNeeded()
        #expect(tabValue(page.view) == "Song")
        let tab = try #require(akRivalsClosureView(page.view, "fst.rivals.tab") as? NSSegmentedControl)
        #expect(tab.selectedSegment == 0 && tab.accessibilityRole() == .tabGroup)
        #expect(tab.bounds.width >= 44 && tab.bounds.height > 0)
        #expect(page.view.bounds.insetBy(dx: -1, dy: -1).contains(tab.convert(tab.bounds, to: page.view)))
        #expect(akRivalsClosureIndex(page, "fst.rivals.combo.view-all") != nil)
    }

    private func tabValue(_ view: NSView) -> String? {
        (akRivalsClosureView(view, "fst.rivals.tab") as? NSSegmentedControl)?.accessibilityValue() as? String
    }

    @Test func noChartsAndAnEmptyComboKeepTheNativePickerAndGuidance() async throws {
        let empty = try akRivalsClosureSettings([])
        let session = try await akRivalsClosureSession()
        let page = AKRivalsController(context: akRivalsClosureContext(session))
        page.settings = empty
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akJourneyAwait { akRivalsClosureView(page.view, "fst.status") != nil }
        #expect(akJourneyAX(page.view).contains {
            $0.id == "fst.status" && $0.name == "No Instruments Enabled. Enable at least one instrument in Settings to see rivals."
        })
        #expect(akRivalsClosureView(page.view, "fst.rivals.tab") is NSSegmentedControl)
        #expect(akRivalsClosureView(page.view, "fst.rivals.section.common") == nil)

        let compete = AKCompeteController(context: akRivalsClosureContext(session, section: .compete))
        compete.settings = empty
        let competeWindow = akJourneyWindow(compete)
        defer { competeWindow.close() }
        try await akJourneyAwait { akRivalsClosureIndex(compete, "fst.compete.no-rivals") != nil }
        #expect(akRivalsClosureIndex(compete, "fst.compete.no-instruments") != nil)
        #expect(akJourneyAX(compete.view).contains { $0.name == "Enable at least one instrument in Settings to see leaderboards." })
        #expect(akJourneyAX(compete.view).contains { $0.name == "Enable at least one instrument in Settings to see rivals." })

        let emptySession = try await akRivalsClosureSession("fixture-riv-empty")
        let two = AKRivalsController(context: akRivalsClosureContext(emptySession))
        two.settings = try akRivalsClosureSettings()
        let twoWindow = akJourneyWindow(two)
        defer { twoWindow.close() }
        try await akJourneyAwait {
            akRivalsClosureView(two.view, "fst.status")?.accessibilityLabel() == "No Rivals Yet. No rivals have been found for these instruments yet."
        }
        #expect(akRivalsClosureIndex(two, "fst.rivals.section.combo") == nil && akRivalsClosureIndex(two, "fst.rivals.section.common") == nil)
    }

    @Test func retryDoesNotRepeatAnotherSettledRivalsSection() async throws {
        let transport = AKRivalsClosureTransport()
        let lead = "/api/player/fixture-riv/rivals/Solo_Guitar"
        let bass = "/api/player/fixture-riv/rivals/Solo_Bass"
        let combo = "/api/player/fixture-riv/rivals/03"
        await transport.fail(lead)
        let session = try await akRivalsClosureSession(transport: transport)
        let page = AKRivalsController(context: akRivalsClosureContext(session))
        page.settings = try akRivalsClosureSettings()
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 1800))
        defer { window.close() }
        try await akJourneyAwait {
            akRivalsClosureIndex(page, "fst.rivals.combo.view-all") != nil
                && akRivalsClosureIndex(page, "fst.rivals.Solo_Bass.view-all") != nil
                && akRivalsClosureIndex(page, "fst.rivals.error") != nil
        }
        let bassBefore = await transport.count(bass)
        let comboBefore = await transport.count(combo)
        let leadBefore = await transport.count(lead)
        await transport.recover(lead)
        let leadSection = try #require(akRivalsClosureIndex(page, "fst.rivals.section.Solo_Guitar"))
        let failure = try #require(page.table.view(atColumn: 0, row: leadSection + 1, makeIfNecessary: true) as? AKRivalsCell)
        #expect(failure.accessibilityPerformPress())
        try await akJourneyAwait { akRivalsClosureIndex(page, "fst.rivals.Solo_Guitar.view-all") != nil }
        #expect(await transport.count(lead) == leadBefore + 1)
        #expect(await transport.count(bass) == bassBefore)
        #expect(await transport.count(combo) == comboBefore)
    }

    @Test func hubQuickLinksOfferOnlyPopulatedGroupsInPageOrder() async throws {
        let transport = AKRivalsClosureTransport()
        let lead = "/api/player/fixture-riv/rivals/Solo_Guitar"
        let combo = "/api/player/fixture-riv/rivals/03"
        await transport.hold(lead)
        await transport.fail(combo)
        let session = try await akRivalsClosureSession(transport: transport)
        let page = AKRivalsController(context: akRivalsClosureContext(session))
        page.settings = try akRivalsClosureSettings()
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 1800))
        defer { Task { await transport.release(lead) }; window.close() }
        try await akJourneyAwait {
            akRivalsClosureIndex(page, "fst.rivals.Solo_Bass.view-all") != nil
                && akRivalsClosureIndex(page, "fst.rivals.loading") != nil
                && akRivalsClosureIndex(page, "fst.rivals.error") != nil
        }
        #expect(page.links.sections.isEmpty && !page.links.isAvailable)
        #expect(page.groupRows.contains { $0.id == "Solo_Guitar" })
        #expect(page.groupRows.contains { $0.id == "common" })
        #expect(page.groupRows.contains { $0.id == "combo" })
        await transport.recover(combo)
        let failure = try akRivalsClosureSectionError(page, "combo")
        #expect(failure.accessibilityPerformPress())
        try await akJourneyAwait { akRivalsClosureIndex(page, "fst.rivals.combo.view-all") != nil }
        #expect(page.links.sections.map(\.id) == ["combo", "Solo_Bass"])
        #expect(page.links.isAvailable)
        #expect(page.toolbarActions.contains { $0.identifier.rawValue == "fst.quick-links.open" })
        await transport.release(lead)
        try await akJourneyAwait { akRivalsClosureIndex(page, "fst.rivals.common.view-all") != nil }
        #expect(page.links.sections.map(\.id) == ["common", "combo", "Solo_Guitar", "Solo_Bass"])
        #expect(page.links.sections.map(\.title) == ["Common Rivals", "Combo Rivals", "Lead Rivals", "Bass Rivals"])
        page.jump(to: "common")
        #expect(page.links.jumpTarget == "common")
        page.jump(to: "missing")
        #expect(page.links.jumpTarget == "common")
    }

    @Test(arguments: [false, true])
    func comparisonRendersWithoutCatalogueAndOnlyRealSongsOpen(detail: Bool) async throws {
        let transport = AKRivalsClosureTransport()
        let catalogue = "/api/songs"
        let comparison = "/api/player/fixture-riv/rivals/Solo_Guitar/f1c749eb07c32578cfa3e59ec38c03a8"
        await transport.hold(catalogue)
        let session = try await akRivalsClosureSession(transport: transport)
        let navigator = AKStateNavigator()
        let context = akRivalsClosureContext(session, navigator: navigator)
        let page: AKRivalComparisonController
        if detail {
            page = AKRivalDetailController(context: context, rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                           name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        } else {
            page = AKRivalryController(context: context, rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                       mode: "closest_battles", name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        }
        let window = akJourneyWindow(page, size: CGSize(width: 750, height: 1400))
        defer { Task { await transport.release(catalogue) }; window.close() }
        let known = "fst.rivalry.song.fixture-pulse|Solo_Guitar||"
        let unknown = "fst.rivalry.song.fixture-drift|Solo_Guitar||"
        try await akJourneyAwait {
            akRivalsClosureRow(page, known) != nil && akRivalsClosureRow(page, unknown) != nil
        }
        try await transport.waitForRequest(catalogue)
        #expect(await transport.count(comparison) == 1)
        #expect(await transport.count(catalogue) == 1)
        let held = try #require(akRivalsClosureRow(page, known))
        #expect(held.accessibilityRole() == .staticText)
        #expect(!held.accessibilityPerformPress())
        #expect(akRivalsClosureRow(page, unknown)?.accessibilityPerformPress() == false)
        #expect(navigator.pushed.isEmpty)
        if detail {
            let action = try #require(akRivalsClosureView(page.view, "fst.rival-detail.category.closest_battles.view-all") as? AKViewAllButton)
            #expect(action.accessibilityPerformPress())
            #expect(navigator.pushed == [.rivalry(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", mode: "closest_battles",
                                                  name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))])
        } else {
            #expect(page.links.sections.isEmpty && !page.links.isAvailable)
        }
        await transport.release(catalogue)
        try await akJourneyAwait { akRivalsClosureRow(page, known)?.accessibilityRole() == .button }
        #expect(await transport.count(comparison) == 1)
        let resolved = try #require(akRivalsClosureRow(page, known))
        #expect(resolved.accessibilityPerformPress())
        guard case let .songDetail(song)? = navigator.pushed.last else { Issue.record("Catalogue song did not open"); return }
        #expect(song.songId == "fixture-pulse")
        #expect(akRivalsClosureRow(page, unknown)?.accessibilityRole() == .staticText)
        #expect(akRivalsClosureRow(page, unknown)?.accessibilityPerformPress() == false)
    }

    @Test func failedCatalogueLeavesComparisonReadableAndOnlyCatalogueRetriesOnReturn() async throws {
        let transport = AKRivalsClosureTransport()
        let catalogue = "/api/songs"
        let comparison = "/api/player/fixture-riv/rivals/Solo_Guitar/f1c749eb07c32578cfa3e59ec38c03a8"
        await transport.fail(catalogue)
        let session = try await akRivalsClosureSession(transport: transport)
        let navigator = AKStateNavigator()
        let page = AKRivalryController(context: akRivalsClosureContext(session, navigator: navigator),
                                       rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", mode: "closest_battles",
                                       name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let window = akJourneyWindow(page, size: CGSize(width: 750, height: 1400))
        defer { window.close() }
        let known = "fst.rivalry.song.fixture-pulse|Solo_Guitar||"
        try await akJourneyAwait { akRivalsClosureRow(page, known) != nil }
        var budget = NativeHostedPollBudget(.seconds(12))
        while await transport.completed(catalogue) == 0, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(40))
        }
        #expect(await transport.completed(catalogue) == 1)
        #expect(akRivalsClosureRow(page, known)?.accessibilityRole() == .staticText)
        #expect(navigator.pushed.isEmpty)
        await transport.recover(catalogue)
        page.viewDidDisappear()
        page.viewWillAppear()
        try await akJourneyAwait { akRivalsClosureRow(page, known)?.accessibilityRole() == .button }
        #expect(await transport.count(comparison) == 1)
        #expect(await transport.count(catalogue) == 2)
        #expect(akRivalsClosureRow(page, known)?.accessibilityPerformPress() == true)
        guard case let .songDetail(song)? = navigator.pushed.last else { Issue.record("Catalogue retry did not resolve the song"); return }
        #expect(song.songId == "fixture-pulse")
    }

    @Test func returningDuringCatalogueKeepsTheSuccessfulComparison() async throws {
        let transport = AKRivalsClosureTransport()
        let catalogue = "/api/songs"
        let comparison = "/api/player/fixture-riv/rivals/Solo_Guitar/f1c749eb07c32578cfa3e59ec38c03a8"
        await transport.hold(catalogue)
        let session = try await akRivalsClosureSession(transport: transport)
        let page = AKRivalDetailController(context: akRivalsClosureContext(session), rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                           name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let window = akJourneyWindow(page, size: CGSize(width: 750, height: 1400))
        defer { Task { await transport.release(catalogue) }; window.close() }
        let known = "fst.rivalry.song.fixture-pulse|Solo_Guitar||"
        try await akJourneyAwait { akRivalsClosureRow(page, known) != nil }
        try await transport.waitForRequest(catalogue)
        #expect(await transport.count(catalogue) == 1)
        page.viewDidDisappear()
        try await akJourneyAwait { !session.isCatalogLoading }
        page.viewWillAppear()
        await transport.release(catalogue)
        try await akJourneyAwait { akRivalsClosureRow(page, known)?.accessibilityRole() == .button }
        #expect(await transport.count(comparison) == 1)
        #expect(akRivalsClosureIndex(page, "fst.rival-detail.category.closest_battles.view-all") != nil)
    }

    @Test func allFailedCommonRivalsKeepsItsOwnErrorAndRetriesOnlyFailedCharts() async throws {
        let transport = AKRivalsClosureTransport()
        let lead = "/api/player/fixture-riv/rivals/Solo_Guitar"
        let bass = "/api/player/fixture-riv/rivals/Solo_Bass"
        let combo = "/api/player/fixture-riv/rivals/03"
        for path in [lead, bass, combo] { await transport.fail(path) }
        let session = try await akRivalsClosureSession(transport: transport)
        let page = AKRivalsController(context: akRivalsClosureContext(session))
        page.settings = try akRivalsClosureSettings()
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 1800))
        defer { window.close() }
        try await akJourneyAwait {
            guard let common = akRivalsClosureIndex(page, "fst.rivals.section.common"),
                  let combo = akRivalsClosureIndex(page, "fst.rivals.section.combo"),
                  let lead = akRivalsClosureIndex(page, "fst.rivals.section.Solo_Guitar"),
                  let bass = akRivalsClosureIndex(page, "fst.rivals.section.Solo_Bass") else { return false }
            return [common, combo, lead, bass].allSatisfy {
                let cell = page.table.view(atColumn: 0, row: $0 + 1, makeIfNecessary: true) as? AKRivalsCell
                return cell?.accessibilityIdentifier() == "fst.rivals.error"
            }
        }
        for section in ["common", "combo", "Solo_Guitar", "Solo_Bass"] {
            let error = try akRivalsClosureSectionError(page, section)
            #expect(error.accessibilityRole() == .button)
            #expect(error.accessibilityLabel()?.contains("Scores are updating") == true)
            #expect(error.accessibilityLabel()?.contains("Retry") == true)
        }
        #expect(page.scroll.isHidden == false)
        #expect(akRivalsClosureIndex(page, "fst.rivals.common.view-all") == nil)
        let leadBefore = await transport.count(lead)
        let bassBefore = await transport.count(bass)
        let comboBefore = await transport.count(combo)
        await transport.recover(lead)
        let common = try akRivalsClosureSectionError(page, "common")
        #expect(common.accessibilityPerformPress())
        try await akJourneyAwait {
            akRivalsClosureIndex(page, "fst.rivals.Solo_Guitar.view-all") != nil
                && akRivalsClosureIndex(page, "fst.rivals.error") != nil
        }
        #expect(await transport.count(lead) == leadBefore + 1)
        #expect(await transport.count(bass) == bassBefore + 1)
        #expect(await transport.count(combo) == comboBefore)
        _ = try akRivalsClosureSectionError(page, "common")
        _ = try akRivalsClosureSectionError(page, "Solo_Bass")
        _ = try akRivalsClosureSectionError(page, "combo")
        let leadAfter = await transport.count(lead)
        let bassAfter = await transport.count(bass)
        await transport.recover(bass)
        let remaining = try akRivalsClosureSectionError(page, "common")
        #expect(remaining.accessibilityPerformPress())
        try await akJourneyAwait {
            akRivalsClosureIndex(page, "fst.rivals.common.view-all") != nil
                && akRivalsClosureIndex(page, "fst.rivals.Solo_Bass.view-all") != nil
        }
        #expect(await transport.count(lead) == leadAfter)
        #expect(await transport.count(bass) == bassAfter + 1)
        #expect(await transport.count(combo) == comboBefore)
        _ = try akRivalsClosureSectionError(page, "combo")
    }

    @Test func comboFailureRetriesOnlyComboAndHubPillsReflowAtLargeNativeText() async throws {
        let transport = AKRivalsClosureTransport()
        let lead = "/api/player/fixture-riv/rivals/Solo_Guitar"
        let bass = "/api/player/fixture-riv/rivals/Solo_Bass"
        let combo = "/api/player/fixture-riv/rivals/03"
        await transport.fail(combo)
        let session = try await akRivalsClosureSession(transport: transport)
        let page = AKRivalsController(context: akRivalsClosureContext(session))
        page.settings = try akRivalsClosureSettings()
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 1800))
        defer { window.close() }
        try await akJourneyAwait {
            akRivalsClosureIndex(page, "fst.rivals.Solo_Guitar.view-all") != nil
                && akRivalsClosureIndex(page, "fst.rivals.Solo_Bass.view-all") != nil
                && akRivalsClosureIndex(page, "fst.rivals.error") != nil
        }
        let leadBefore = await transport.count(lead)
        let bassBefore = await transport.count(bass)
        let comboBefore = await transport.count(combo)
        let section = try #require(akRivalsClosureIndex(page, "fst.rivals.section.combo"))
        let failure = try #require(page.table.view(atColumn: 0, row: section + 1, makeIfNecessary: true) as? AKRivalsCell)
        await transport.recover(combo)
        #expect(failure.accessibilityPerformPress())
        try await akJourneyAwait { akRivalsClosureIndex(page, "fst.rivals.combo.view-all") != nil }
        #expect(await transport.count(combo) == comboBefore + 1)
        #expect(await transport.count(lead) == leadBefore)
        #expect(await transport.count(bass) == bassBefore)
        let leadSection = try #require(akRivalsClosureIndex(page, "fst.rivals.section.Solo_Guitar"))
        let index = try #require((leadSection + 1..<page.table.numberOfRows).first { index in
            (page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)?
                .accessibilityIdentifier().hasPrefix("fst.rivals.row.") == true
        })
        let regular = try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)
        let fields = akRivalsClosureFields(regular).filter { !$0.isHidden && $0.stringValue.contains("Ahead") }
        #expect(fields.count == 1)
        let ahead = try #require(fields.first)
        #expect(ahead.textColor == BrandTokens.statusGreen.nsColor)
        let rows = try akRivalsClosureSectionRows(page, "Solo_Guitar")
        #expect(rows.count == akRivalsClosureLead.count)
        let heights = rows.map { page.table.rect(ofRow: $0).height }
        page.textScale = 1.75
        page.preferredContentSize = NSSize(width: 340, height: 1400)
        window.setContentSize(page.preferredContentSize)
        page.view.layoutSubtreeIfNeeded()
        let scaled = try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)
        scaled.layoutSubtreeIfNeeded()
        let scaledFields = akRivalsClosureFields(scaled)
        let first = try #require(scaledFields.first { !$0.isHidden && $0.stringValue.contains("Ahead") })
        let second = try #require(scaledFields.first { !$0.isHidden && $0.stringValue.contains("Behind") })
        #expect(abs(first.convert(first.bounds, to: scaled).midY - second.convert(second.bounds, to: scaled).midY) > 12)
        #expect(scaled.accessibilityLabel()?.lowercased().contains("ahead") == true)
        for (position, rival) in akRivalsClosureLead.enumerated() {
            let row = try #require(rows.indices.contains(position) ? rows[position] : nil)
            let cell = try #require(page.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKRivalsCell)
            cell.layoutSubtreeIfNeeded()
            let fields = akRivalsClosureFields(cell)
            let ahead = try #require(fields.first { $0.stringValue == "\(rival.ahead) Ahead" && !$0.isHidden })
            let behind = try #require(fields.first { $0.stringValue == "\(rival.behind) Behind" && !$0.isHidden })
            let aheadFrame = ahead.convert(ahead.bounds, to: cell)
            let behindFrame = behind.convert(behind.bounds, to: cell)
            #expect(aheadFrame.maxY <= behindFrame.minY || behindFrame.maxY <= aheadFrame.minY)
            #expect(ahead.textColor == BrandTokens.statusGreen.nsColor)
            #expect(behind.textColor == RivalStatusText.readable(BrandTokens.statusRed).nsColor)
            #expect(cell.accessibilityIdentifier() == "fst.rivals.row.\(rival.id)")
            #expect(cell.accessibilityLabel() == "\(rival.name), \(rival.ahead) songs ahead, \(rival.behind) songs behind")
            #expect(cell.accessibilityRole() == .button)
            #expect(akJourneyAX(cell).filter(\.isElement).map(\.id) == ["fst.rivals.row.\(rival.id)"])
            #expect(page.table.rect(ofRow: row).height > heights[position] + 12)
            if position > 0 {
                #expect(page.table.rect(ofRow: rows[position - 1]).maxY <= page.table.rect(ofRow: row).minY)
            }
        }
    }

    @Test func hubRowsKeepExactStandingValuesAndNativeReadingOrder() async throws {
        let session = try await akRivalsClosureSession()
        let page = AKRivalsController(context: akRivalsClosureContext(session))
        page.settings = try akRivalsClosureSettings([.lead])
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 1600))
        defer { window.close() }
        try await akJourneyAwait { akRivalsClosureIndex(page, "fst.rivals.Solo_Guitar.view-all") != nil }
        let rows = try akRivalsClosureSectionRows(page, "Solo_Guitar")
        #expect(rows.count == 6)
        let nodes = akJourneyAX(page.view, includeSubviews: false)
        let heading = try #require(nodes.firstIndex { $0.id == "fst.rivals.section.Solo_Guitar" && $0.role == "AXHeading" })
        let action = try #require(nodes.firstIndex { $0.id == "fst.rivals.Solo_Guitar.view-all" && $0.role == "AXButton" })
        let accessible = nodes.filter { $0.id.hasPrefix("fst.rivals.row.") && $0.isElement }
        #expect(accessible.map(\.id) == akRivalsClosureLead.map { "fst.rivals.row.\($0.id)" })
        #expect(accessible.map(\.name) == akRivalsClosureLead.map { "\($0.name), \($0.ahead) songs ahead, \($0.behind) songs behind" })
        #expect(accessible.allSatisfy { $0.role == "AXButton" })
        let decorativeNames = Set(akRivalsClosureLead.flatMap {
            ["\($0.shared)", "\($0.ahead) Ahead", "\($0.behind) Behind"]
        } + ["chevron.forward", "Forward", "circle", "circle.fill"])
        #expect(nodes.filter { $0.isElement && ($0.name.localizedCaseInsensitiveContains("shared")
            || decorativeNames.contains($0.name)) }.isEmpty)
        #expect(heading < action && accessible.allSatisfy { node in
            guard let index = nodes.firstIndex(of: node) else { return false }
            return heading < index && index < action
        })
        for (position, rival) in akRivalsClosureLead.enumerated() {
            let row = try #require(rows.indices.contains(position) ? rows[position] : nil)
            let cell = try #require(page.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKRivalsCell)
            #expect(cell.accessibilityIdentifier() == "fst.rivals.row.\(rival.id)")
            #expect(cell.bounds.height >= 44 && cell.bounds.width >= 620)
            if position > 0 {
                #expect(page.table.rect(ofRow: rows[position - 1]).maxY <= page.table.rect(ofRow: row).minY)
            }
        }
    }

    @Test func nativeTitlesPrecedeRowsAndFailuresNameAReachableRetry() async throws {
        let session = try await akRivalsClosureSession()
        let all = AKAllRivalsController(context: akRivalsClosureContext(session), scope: .song(instruments: ["Solo_Guitar"]))
        let allWindow = akJourneyWindow(all)
        defer { allWindow.close() }
        try await akJourneyAwait { akRivalsClosureIndex(all, "fst.all-rivals.title") != nil }
        let title = try #require(akRivalsClosureRow(all, "fst.all-rivals.title"))
        #expect(title.accessibilityRoleDescription() == "heading")
        #expect(akJourneyAX(all.view).filter { $0.id == "fst.all-rivals.title" }.count == 1)
        #expect(akRivalsClosureIndex(all, "fst.all-rivals.title") == 0)
        let detail = AKRivalDetailController(context: akRivalsClosureContext(session), rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                             name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let detailWindow = akJourneyWindow(detail, size: CGSize(width: 340, height: 1400))
        defer { detailWindow.close() }
        try await akJourneyAwait { akRivalsClosureRow(detail, "fst.rival-detail.title") != nil }
        let detailTitle = try #require(akRivalsClosureRow(detail, "fst.rival-detail.title"))
        #expect(detailTitle.accessibilityLabel() == "Fixture Rival Golf, Lead Rivals")
        #expect(detailTitle.accessibilityRoleDescription() == "heading")
        try await akJourneyAwait { detail.links.isAvailable }
        #expect(detail.toolbarActions.map { $0.identifier.rawValue } == ["fst.rival-detail.view-profile", "fst.quick-links.open"])
        let rivalry = AKRivalryController(context: akRivalsClosureContext(session), rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                          mode: "almost_passed", name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let rivalryWindow = akJourneyWindow(rivalry)
        defer { rivalryWindow.close() }
        try await akJourneyAwait { akRivalsClosureIndex(rivalry, "fst.rivalry.title") != nil }
        let rivalryTitle = try #require(akRivalsClosureRow(rivalry, "fst.rivalry.title"))
        #expect(rivalryTitle.accessibilityRoleDescription() == "heading")
        #expect(rivalryTitle.accessibilityLabel()?.contains("Fixture Rival Golf") == true)
        #expect(akJourneyAX(rivalry.view).filter { $0.role == "AXHeading" }.count == 1)
        #expect(akRivalsClosureIndex(rivalry, "fst.rivals.section.almost_passed") == nil)
        let failed = AKRivalDetailController(context: akRivalsClosureContext(try await akRivalsClosureSession("fixture-riv-503")),
                                             rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "Fixture Rival Golf",
                                             scope: .song(instruments: ["Solo_Guitar"]))
        let failedWindow = akJourneyWindow(failed)
        defer { failedWindow.close() }
        try await akJourneyAwait {
            akRivalsClosureView(failed.view, "fst.status.retry") != nil
                && akRivalsClosureView(failed.view, "fst.service-status.countdown")?.accessibilityLabel()?.contains("Trying again automatically") == true
        }
        let retry = try #require(akRivalsClosureView(failed.view, "fst.status.retry") as? NSButton)
        #expect(retry.bounds.height >= 44 && retry.accessibilityLabel() == "Retry")
        #expect(akJourneyAX(failed.view).contains { $0.id == "fst.status.title" && $0.role == "AXHeading" })
        let countdown = try #require(akRivalsClosureView(failed.view, "fst.service-status.countdown") as? NSTextField)
        #expect(countdown.accessibilityLabel()?.contains("Trying again automatically") == true)
    }

    @Test func comparisonPillsReflowAtLargeNativeTextWithoutSeparateAXStops() async throws {
        let session = try await akRivalsClosureSession()
        let page = AKRivalDetailController(context: akRivalsClosureContext(session), rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                           name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let window = akJourneyWindow(page, size: CGSize(width: 750, height: 1400))
        defer { window.close() }
        let id = "fst.rivalry.song.fixture-pulse|Solo_Guitar||"
        try await akJourneyAwait {
            akRivalsClosureIndex(page, "fst.rival-detail.title") == 0
                && akRivalsClosureIndex(page, "fst.rivals.section.closest_battles") != nil
                && akRivalsClosureRow(page, id)?.accessibilityRole() == .button
        }
        let category = try #require(akRivalsClosureIndex(page, "fst.rivals.section.closest_battles"))
        let song = try #require(akRivalsClosureIndex(page, id))
        #expect(category < song)
        let regular = try #require(akRivalsClosureRow(page, id))
        let regularHeight = regular.bounds.height
        let fields = akRivalsClosureFields(regular)
        let player = try #require(fields.first { $0.stringValue == "#12 Fixture Viewer" && !$0.isHidden })
        let rival = try #require(fields.first { $0.stringValue == "#13 Fixture Rival Golf" && !$0.isHidden })
        #expect(abs(player.convert(player.bounds, to: regular).midY - rival.convert(rival.bounds, to: regular).midY) < 2)
        #expect(player.textColor == BrandTokens.statusGreen.nsColor)
        #expect(rival.textColor == RivalStatusText.readable(BrandTokens.statusRed).nsColor)
        regular.layoutSubtreeIfNeeded()
        func imageViews(_ view: NSView) -> [NSImageView] {
            if let image = view as? NSImageView { return [image] }
            return view.subviews.flatMap(imageViews)
        }
        let images = imageViews(regular)
        let imageFrames = images.map(\.frame)
        #expect(images.count == 2, "\(imageFrames)")
        let art = try #require(images.first { $0.alignmentRect(forFrame: $0.frame).size == NSSize(width: 44, height: 44) }, "\(imageFrames)")
        let instrument = try #require(images.first { $0.alignmentRect(forFrame: $0.frame).size == NSSize(width: 18, height: 18) })
        #expect(abs(art.convert(art.bounds, to: regular).midX - instrument.convert(instrument.bounds, to: regular).midX) < 2)
        let artFrame = art.convert(art.bounds, to: regular)
        let instrumentFrame = instrument.convert(instrument.bounds, to: regular)
        #expect(artFrame.minY > instrumentFrame.maxY, "art: \(artFrame); instrument: \(instrumentFrame)")
        #expect(!art.isAccessibilityElement() && !instrument.isAccessibilityElement())
        page.textScale = 1.75
        page.preferredContentSize = NSSize(width: 340, height: 1400)
        window.setContentSize(page.preferredContentSize)
        page.view.layoutSubtreeIfNeeded()
        let scaled = try #require(akRivalsClosureRow(page, id))
        scaled.layoutSubtreeIfNeeded()
        let grown = akRivalsClosureFields(scaled)
        let first = try #require(grown.first { $0.stringValue == "#12 Fixture Viewer" && !$0.isHidden })
        let second = try #require(grown.first { $0.stringValue == "#13 Fixture Rival Golf" && !$0.isHidden })
        #expect(abs(first.convert(first.bounds, to: scaled).midY - second.convert(second.bounds, to: scaled).midY) > 12)
        #expect(scaled.bounds.height >= regularHeight + 12)
        #expect(scaled.accessibilityLabel() == "Fixture Pulse, Lead, you rank 12, Fixture Rival Golf ranks 13, you lead")
        #expect(!akJourneyAX(scaled).contains { $0.isElement && $0.id != id })
    }

    @Test func detailComparisonPillsTintBothDirectionsAndTies() async throws {
        let session = try await akRivalsClosureSession()
        let page = AKRivalDetailController(context: akRivalsClosureContext(session), rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                           name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let window = akJourneyWindow(page, size: CGSize(width: 750, height: 1600))
        defer { window.close() }
        let expected = [
            (song: "fixture-pulse", player: "#12 Fixture Viewer", rival: "#13 Fixture Rival Golf",
             label: "Fixture Pulse, Lead, you rank 12, Fixture Rival Golf ranks 13, you lead",
             playerColor: BrandTokens.statusGreen.nsColor, rivalColor: RivalStatusText.readable(BrandTokens.statusRed).nsColor),
            (song: "fixture-orbit", player: "#40 Fixture Viewer", rival: "#20 Fixture Rival Golf",
             label: "Fixture Orbit, Lead, you rank 40, Fixture Rival Golf ranks 20, Fixture Rival Golf leads",
             playerColor: RivalStatusText.readable(BrandTokens.statusRed).nsColor, rivalColor: BrandTokens.statusGreen.nsColor),
            (song: "fixture-drift", player: "#30 Fixture Viewer", rival: "#30 Fixture Rival Golf",
             label: "Fixture Drift, Lead, you rank 30, Fixture Rival Golf ranks 30, tied",
             playerColor: NSColor.labelColor, rivalColor: NSColor.labelColor),
        ]
        try await akJourneyAwait {
            expected.allSatisfy { akRivalsClosureIndex(page, "fst.rivalry.song.\($0.song)|Solo_Guitar||") != nil }
        }
        for item in expected {
            let id = "fst.rivalry.song.\(item.song)|Solo_Guitar||"
            let row = try #require(akRivalsClosureRow(page, id))
            let fields = akRivalsClosureFields(row)
            let player = try #require(fields.first { $0.stringValue == item.player && !$0.isHidden })
            let rival = try #require(fields.first { $0.stringValue == item.rival && !$0.isHidden })
            #expect(player.textColor == item.playerColor)
            #expect(rival.textColor == item.rivalColor)
            #expect(row.accessibilityLabel() == item.label)
            #expect(akJourneyAX(row).filter(\.isElement).map(\.id) == [id])
        }
    }

    @Test func detailComparisonStacksForALongRivalAtNormalNativeText() async throws {
        let shortName = "Ava"
        let longName = "VeryLongRivalDisplayName"
        let id = "fst.rivalry.song.fixture-pulse|Solo_Guitar||"
        var heights = [CGFloat]()
        for name in [shortName, longName] {
            let transport = AKRivalsClosureTransport()
            await transport.renameRival(name)
            let session = try await akRivalsClosureSession(transport: transport)
            let page = AKRivalDetailController(context: akRivalsClosureContext(session), rivalId: "f1c749eb07c32578cfa3e59ec38c03a8",
                                               name: name, scope: .song(instruments: ["Solo_Guitar"]))
            let window = akJourneyWindow(page, size: CGSize(width: 390, height: 1600))
            defer { window.close() }
            try await akJourneyAwait { akRivalsClosureRow(page, id)?.accessibilityRole() == .button }
            let row = try #require(akRivalsClosureRow(page, id))
            row.layoutSubtreeIfNeeded()
            let player = try #require(akRivalsClosureFields(row).first { $0.stringValue == "#12 Fixture Viewer" && !$0.isHidden })
            let rival = try #require(akRivalsClosureFields(row).first { $0.stringValue == "#13 \(name)" && !$0.isHidden })
            #expect(player.maximumNumberOfLines == 1 && rival.maximumNumberOfLines == 1)
            #expect(rival.lineBreakMode == .byTruncatingTail)
            let playerFrame = player.convert(player.bounds, to: row)
            let rivalFrame = rival.convert(rival.bounds, to: row)
            #expect(name == shortName ? abs(playerFrame.midY - rivalFrame.midY) < 2 : abs(playerFrame.midY - rivalFrame.midY) > 12)
            #expect(row.bounds.height >= 44)
            #expect(row.accessibilityLabel() == "Fixture Pulse, Lead, you rank 12, \(name) ranks 13, you lead")
            #expect(row.accessibilityRole() == .button)
            #expect(akJourneyAX(row).filter(\.isElement).map(\.id) == [id])
            heights.append(row.bounds.height)
        }
        #expect(try #require(heights.last) > #require(heights.first) + 8)
    }

    @Test func competeSpotlightWrapsAtLargeNativeText() async throws {
        let session = try await akRivalsClosureSession("fixture-riv-ranked")
        let page = AKCompeteController(context: akRivalsClosureContext(session, section: .compete))
        page.settings = try akRivalsClosureSettings([.lead])
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 1800))
        defer { window.close() }
        let id = "fst.compete.leaderboard-card.Solo_Guitar.spotlight"
        try await akJourneyAwait { akRivalsClosureRow(page, id) != nil }
        let regular = try #require(akRivalsClosureRow(page, id))
        let regularHeight = regular.bounds.height
        page.textScale = 1.75
        window.setContentSize(NSSize(width: 340, height: 1400))
        page.view.layoutSubtreeIfNeeded()
        let scaled = try #require(akRivalsClosureRow(page, id))
        let fields = akRivalsClosureFields(scaled).filter { !$0.stringValue.isEmpty }
        #expect(fields.contains { $0.maximumNumberOfLines == 0 && $0.lineBreakMode == .byWordWrapping })
        #expect(scaled.bounds.height >= regularHeight + 12)
        #expect(scaled.accessibilityRole() == .button && scaled.accessibilityLabel()?.contains("Your rank") == true)
        let board = try #require(akRivalsClosureView(page.view, "fst.compete.leaderboard-card.Solo_Guitar.view-all") as? AKViewAllButton)
        let rivals = try #require(akRivalsClosureView(page.view, "fst.compete.rivals.Solo_Guitar.view-all") as? AKViewAllButton)
        #expect(board.accessibilityLabel() == "View Full Leaderboard, Lead")
        #expect(rivals.accessibilityLabel() == "View All Rivals, Lead")
        #expect(board.bounds.height >= 44 && rivals.bounds.height >= 44)
        #expect(abs(board.bounds.width - rivals.bounds.width) <= 1)
    }

    @Test func nativeRankByFollowsIsolatedSettingsWithoutWritingStandard() async throws {
        let suites = (0..<3).compactMap { _ in AKHostedPreferences(id: UUID()) }
        defer { akRivalsClosureRemove(suites) }
        try #require(suites.count == 3)
        let (settings, selection, model) = (suites[0], suites[1], suites[2])
        let defaults = try akRivalsClosureSettings(owned: settings)
        defaults.set(false, forKey: ExperimentalRanks.storageKey)
        let session = try await akRivalsClosureSession(owned: selection)
        let page = AKRivalsController(context: akRivalsClosureContext(session, preferences: model))
        page.settings = defaults
        let window = akJourneyWindow(page)
        defer { window.close() }
        let tab = try #require(akRivalsClosureView(page.view, "fst.rivals.tab") as? NSSegmentedControl)
        let rank = try #require(akRivalsClosureView(page.view, "fst.rivals.rankBy") as? NSPopUpButton)
        tab.selectedSegment = 1
        tab.sendAction(tab.action, to: tab.target)
        #expect(rank.isHidden && rank.accessibilityValue() as? String == "Total Score")
        defaults.set(true, forKey: ExperimentalRanks.storageKey)
        try await akJourneyAwait { !rank.isHidden && rank.accessibilityValue() as? String == "Total Score" }
        #expect(rank.itemTitles == RivalRankMetric.enabled(experimentalRanks: true).map(\.label))
        #expect(PagePreferenceStore(defaults: defaults).value(PagePreferences.rivalsRankBy) == .totalscore)
    }

    @Test func nativeRankByOffOnOffUsesTheSelectedMetricOnRealReads() async throws {
        let suites = (0..<3).compactMap { _ in AKHostedPreferences(id: UUID()) }
        defer { akRivalsClosureRemove(suites) }
        try #require(suites.count == 3)
        let (settings, selection, model) = (suites[0], suites[1], suites[2])
        let defaults = try akRivalsClosureSettings([.lead], owned: settings)
        defaults.set(false, forKey: ExperimentalRanks.storageKey)
        PagePreferenceStore(defaults: defaults).set(PagePreferences.rivalsRankBy, .fcrate)
        let transport = AKRivalsClosureTransport()
        let session = try await akRivalsClosureSession(transport: transport, owned: selection)
        let page = AKRivalsController(context: akRivalsClosureContext(session, preferences: model))
        page.settings = defaults
        let window = akJourneyWindow(page)
        defer { window.close() }
        let tab = try #require(akRivalsClosureView(page.view, "fst.rivals.tab") as? NSSegmentedControl)
        let rank = try #require(akRivalsClosureView(page.view, "fst.rivals.rankBy") as? NSPopUpButton)
        let path = "/api/player/fixture-riv/leaderboard-rivals/Solo_Guitar"
        tab.selectedSegment = 1
        tab.sendAction(tab.action, to: tab.target)
        try await akJourneyAwait { akRivalsClosureIndex(page, "fst.rivals.Solo_Guitar.view-all") != nil }
        let totalBefore = await transport.count(path, rank: "totalscore")
        #expect(totalBefore >= 1)
        #expect(rank.isHidden && rank.accessibilityValue() as? String == "Total Score")
        defaults.set(true, forKey: ExperimentalRanks.storageKey)
        try await akJourneyAwait { !rank.isHidden && rank.accessibilityValue() as? String == "FC Rate" }
        #expect(rank.itemTitles.contains("FC Rate"))
        var budget = NativeHostedPollBudget(.seconds(12))
        while await transport.count(path, rank: "fcrate") == 0, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(40))
        }
        #expect(await transport.count(path, rank: "fcrate") >= 1)
        try await akJourneyAwait { akRivalsClosureIndex(page, "fst.rivals.Solo_Guitar.view-all") != nil }
        #expect(PagePreferenceStore(defaults: defaults).value(PagePreferences.rivalsRankBy) == .fcrate)
        defaults.set(false, forKey: ExperimentalRanks.storageKey)
        try await akJourneyAwait { rank.isHidden && rank.accessibilityValue() as? String == "Total Score" }
        budget = NativeHostedPollBudget(.seconds(12))
        while await transport.count(path, rank: "totalscore") <= totalBefore, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(40))
        }
        #expect(await transport.count(path, rank: "totalscore") > totalBefore)
        defaults.set(true, forKey: ExperimentalRanks.storageKey)
        try await akJourneyAwait { !rank.isHidden && rank.accessibilityValue() as? String == "FC Rate" }
        #expect(PagePreferenceStore(defaults: defaults).value(PagePreferences.rivalsRankBy) == .fcrate)
    }

    @Test func suggestionsRivalRowsSpeakTheFullRankChangeOnce() async throws {
        let origin = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: origin, transport: AKRivalsClosureSuggestionsTransport())
        let identity = try JSONDecoder().decode(SelectedPlayerIdentity.self, from: Data("""
        {"accountId":"fixture-player-1","displayName":"Fixture Suggestions Player"}
        """.utf8))
        let session = FestivalSession(factory: { client }, debugSelectedPlayer: identity)
        let page = AKSuggestionsController(context: akRivalsClosureContext(session, section: .suggestions))
        let window = akJourneyWindow(page, size: CGSize(width: 390, height: 1400))
        defer { window.close() }
        for mix in 0..<3 {
            for _ in 0..<25 {
                if page.links.sections.contains(where: { $0.id == "song_rival_spotlight_fixture-rival-1" }) { break }
                if let footer = akRivalsClosureView(page.view, "fst.suggestions.start-new-mix") as? NSButton, !footer.isHidden {
                    if mix < 2 {
                        try akJourneyPress(footer)
                        try await akJourneyAwait { footer.isHidden }
                    }
                    break
                }
                let count = page.table.numberOfRows
                if count > 0 { page.table.scrollRowToVisible(count - 1); page.continuationIfNearEnd() }
                try await akJourneyAwait {
                    if let footer = akRivalsClosureView(page.view, "fst.suggestions.start-new-mix") as? NSButton, !footer.isHidden { return true }
                    return page.table.numberOfRows > count || page.links.sections.contains { $0.id == "song_rival_spotlight_fixture-rival-1" }
                }
            }
            if page.links.sections.contains(where: { $0.id == "song_rival_spotlight_fixture-rival-1" }) { break }
        }
        try #require(page.links.sections.contains { $0.id == "song_rival_spotlight_fixture-rival-1" })
        page.jump(to: "song_rival_spotlight_fixture-rival-1")
        try await akJourneyAwait { akRivalsClosureIndex(page, "fst.suggestions.category.song_rival_spotlight_fixture-rival-1") != nil }
        let heading = try #require(akRivalsClosureIndex(page, "fst.suggestions.category.song_rival_spotlight_fixture-rival-1"))
        let index = try #require((heading + 1..<page.table.numberOfRows).first {
            (page.table.view(atColumn: 0, row: $0, makeIfNecessary: true) as? AKRivalsCell)?
                .accessibilityIdentifier() == "fst.suggestions.row.fixture-0|Solo_Guitar"
        })
        let row = try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)
        #expect(row.accessibilityLabel()?.contains("3 ranks ahead of Fixture Rival") == true)
        #expect(row.accessibilityLabel()?.components(separatedBy: "Fixture Rival").count == 2)
        #expect(row.accessibilityRole() == .button && row.bounds.height >= 48)
        let regularHeight = row.bounds.height
        page.textScale = 1.75
        page.view.layoutSubtreeIfNeeded()
        let scaled = try #require(akRivalsClosureRow(page, "fst.suggestions.row.fixture-0|Solo_Guitar"))
        let fields = akRivalsClosureFields(scaled).filter { !$0.stringValue.isEmpty }
        #expect(fields.contains { $0.maximumNumberOfLines == 0 && $0.lineBreakMode == .byWordWrapping })
        #expect(scaled.bounds.height >= regularHeight + 12)
        #expect(scaled.accessibilityLabel()?.contains("3 ranks ahead of Fixture Rival") == true)
        #expect(scaled.accessibilityLabel()?.components(separatedBy: "Fixture Rival").count == 2)
    }
}

/// A rank-test session whose selection and artwork settings live only in `owned`.
/// - Parameters:
///   - client: The numeric-loopback fixture client.
///   - owned: The calling test's suite for selection and artwork settings.
/// - Returns: A session whose artwork gate and settings never read shared defaults.
@MainActor
private func akRivalsClosureOwnedSession(_ client: FestivalAPI, _ owned: AKHostedPreferences) -> FestivalSession {
    let gate = ArtworkNetworkGate.open(preferences: owned, notificationCenter: NotificationCenter())
    return FestivalSession(factory: { client }, artwork: ArtworkCache(networkGate: gate),
                           selectionStorage: owned, artworkSettingsStorage: owned)
}

/// Removes each suite the calling test created and verifies it is empty; touches no other domain.
/// - Parameters:
///   - suites: Suites created by the calling test.
///   - sourceLocation: The caller, for failure attribution.
@MainActor
private func akRivalsClosureRemove(_ suites: [AKHostedPreferences], sourceLocation: SourceLocation = #_sourceLocation) {
    for suite in suites {
        suite.removePersistentDomain(forName: suite.suiteName)
        #expect(suite.persistentDomain(forName: suite.suiteName)?.isEmpty != false, sourceLocation: sourceLocation)
    }
}
#endif
