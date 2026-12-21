#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

private actor AKRivalsEquivalenceTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var failures: Set<String> = []
    private(set) var paths: [String] = []
    private(set) var urls: [URL] = []
    private(set) var cancelled: [String] = []

    func hold(_ path: String) { held[path] = [] }

    func wait(_ path: String) async {
        if paths.contains(path) { return }
        await withCheckedContinuation { waiters[path, default: []].append($0) }
    }

    func release(_ path: String) {
        let pending = held.removeValue(forKey: path) ?? []
        for continuation in pending { continuation.resume() }
    }

    func fail(_ path: String) { failures.insert(path) }
    func recover(_ path: String) { failures.remove(path) }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        let path = url.path
        paths.append(path)
        urls.append(url)
        let pending = waiters.removeValue(forKey: path) ?? []
        for continuation in pending { continuation.resume() }
        if held[path] != nil {
            await withCheckedContinuation { held[path, default: []].append($0) }
            if Task.isCancelled {
                cancelled.append(path)
                throw CancellationError()
            }
        }
        if failures.contains(path) {
            return HTTPResult(status: 503, data: Data(), headers: [
                "Retry-After": "240", ServiceFreezeReason.header: "scrape",
            ])
        }
        return try await upstream.send(request)
    }
}

@MainActor
private func akRivalEquivalenceSession(_ account: String? = "fixture-riv",
                                        transport: AKRivalsEquivalenceTransport? = nil) async throws -> FestivalSession {
    _ = NSApplication.shared
    let origin = try await RivalsMockService.shared.baseURL()
    let client: FestivalAPI
    if let transport { client = try FestivalAPI(baseURL: origin, transport: transport) }
    else { client = try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport()) }
    let storage = try #require(UserDefaults(suiteName: "fst.tests.ak-rivals-equivalence.\(UUID().uuidString)"))
    if let account {
        let identity = ["accountId": account, "displayName": "Fixture Viewer"]
        storage.set(try JSONSerialization.data(withJSONObject: identity), forKey: SelectedPlayerIdentity.storageKey)
    }
    return FestivalSession(factory: { client }, selectionStorage: storage)
}

@MainActor
private func akRivalEquivalenceContext(_ session: FestivalSession, navigator: AKStateNavigator? = nil,
                                       section: FestivalSection = .rivals) -> AKContext {
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: section)
    navigator?.context = context
    return context
}

@MainActor
private func akRivalEquivalenceView(_ view: NSView, _ identifier: String) -> NSView? {
    if view.accessibilityIdentifier() == identifier { return view }
    return view.subviews.lazy.compactMap { akRivalEquivalenceView($0, identifier) }.first
}

@MainActor
private func akRivalEquivalenceSpinners(_ view: NSView) -> [NSProgressIndicator] {
    let current = (view as? NSProgressIndicator).map { [$0] } ?? []
    return current + view.subviews.flatMap(akRivalEquivalenceSpinners)
}

@MainActor
private func akRivalEquivalenceTexts(_ view: NSView) -> [String] {
    let current = (view as? NSTextField).map { [$0.stringValue] } ?? []
    return current.filter { !$0.isEmpty } + view.subviews.flatMap(akRivalEquivalenceTexts)
}

@MainActor
private func akRivalEquivalenceFields(_ view: NSView) -> [NSTextField] {
    let current = (view as? NSTextField).map { [$0] } ?? []
    return current + view.subviews.flatMap(akRivalEquivalenceFields)
}

@MainActor
private func akRivalEquivalenceIndex(_ nodes: [AKJourneyAXNode], _ identifier: String) throws -> Int {
    try #require(nodes.firstIndex { $0.id == identifier }, "\(identifier): \(nodes.map(\.id))")
}

@MainActor
private func akRivalEquivalenceRow(_ page: AKRivalsListController, _ identifier: String) throws -> AKRivalsCell {
    page.view.layoutSubtreeIfNeeded()
    let row = try #require((0..<page.table.numberOfRows).first { index in
        (page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)?
            .accessibilityIdentifier() == identifier
    })
    return try #require(page.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKRivalsCell)
}

@MainActor
private func akRivalEquivalenceButton(_ page: AKRivalsListController, _ identifier: String) throws -> AKViewAllButton {
    page.view.layoutSubtreeIfNeeded()
    let row = try #require((0..<page.table.numberOfRows).first { index in
        (page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKViewAllButton)?
            .accessibilityIdentifier() == identifier
    })
    return try #require(page.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKViewAllButton)
}

@MainActor
private func akRivalEquivalenceKey(_ window: NSWindow, _ key: UInt16) throws {
    let value = key == 36 ? "\r" : String(try #require(UnicodeScalar(UInt16(NSDownArrowFunctionKey))))
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = try #require(NSEvent.keyEvent(with: type, location: .zero,
            modifierFlags: key == 125 ? [.function, .numericPad] : [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: value,
            charactersIgnoringModifiers: value, isARepeat: false, keyCode: key))
        window.sendEvent(event)
    }
}

@MainActor
private func akRivalEquivalenceReady(_ page: AKRivalsListController, _ id: String) -> Bool {
    akJourneyAX(page.view).contains { $0.id == id }
}

@MainActor
private func akRivalEquivalenceType(_ sheet: AKFindRivalController, _ value: String) throws {
    let field = try #require(akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.search") as? NSSearchField)
    field.stringValue = value
    field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
}

@MainActor
private func akRivalEquivalenceTopLeftFrame(_ page: AKRivalsListController, _ node: AKJourneyAXNode) throws -> CGRect {
    let window = try #require(page.view.window)
    let frame = page.view.convert(window.convertFromScreen(node.frame), from: nil)
    return page.view.isFlipped ? frame : CGRect(x: frame.minX, y: page.view.bounds.height - frame.maxY,
                                                 width: frame.width, height: frame.height)
}

@MainActor
private func akRivalEquivalenceCategory(_ nodes: [AKJourneyAXNode], _ heading: String) throws -> [AKJourneyAXNode] {
    let id = "fst.rivals.section.\(heading)"
    let start = try #require(nodes.firstIndex { $0.id == id && $0.role == "AXHeading" }, "\(id): \(nodes.map(\.id))")
    let end = nodes.indices.first {
        $0 > start && nodes[$0].id.hasPrefix("fst.rivals.section.") && nodes[$0].role == "AXHeading"
    } ?? nodes.endIndex
    return Array(nodes[(start + 1)..<end])
}

@MainActor
private func akRivalEquivalenceTitle(_ page: AKRivalsListController, _ identifier: String,
                                     _ name: String, _ content: String) throws {
    let nodes = akJourneyAX(page.view)
    let titles = nodes.filter { $0.id == identifier }
    #expect(titles.count == 1, "\(identifier): \(nodes.map(\.id))")
    let title = try #require(titles.first)
    #expect(title.role == "AXHeading" && title.name == name)
    let headings = nodes.filter { $0.role == "AXHeading" }
    #expect(headings.first == title)
    #expect(headings.filter { $0.name == name }.count == 1)
    let titleIndex = try akRivalEquivalenceIndex(nodes, identifier)
    let contentIndex = try akRivalEquivalenceIndex(nodes, content)
    #expect(titleIndex < contentIndex)
    let frame = try akRivalEquivalenceTopLeftFrame(page, title)
    #expect(frame.minX >= -0.5 && frame.maxX <= page.view.bounds.width + 0.5)
    #expect(frame.height > 0)
}

@MainActor
private func akRivalEquivalenceRotor(_ page: AKPageController) throws -> [String] {
    let rotors = page.view.value(forKey: "accessibilityCustomRotors") as? [NSAccessibilityCustomRotor]
    let rotor = try #require(rotors?.first { $0.label == "Quick Links" })
    let search = try #require(rotor.itemSearchDelegate)
    var current: NSAccessibilityCustomRotor.ItemResult?
    var labels: [String] = []
    for _ in 0..<30 {
        let parameters = NSAccessibilityCustomRotor.SearchParameters()
        parameters.searchDirection = .next
        parameters.currentItem = current
        guard let next = search.rotor(rotor, resultFor: parameters) else { break }
        labels.append(try #require(next.customLabel))
        current = next
    }
    return labels
}

private let akRivalEquivalenceGolf = "f1c749eb07c32578cfa3e59ec38c03a8"
private let akRivalEquivalenceBravo = "f1c71052e0052ae7143f3b3c750f2f49"

private func akRivalEquivalenceSongID(_ song: String) -> String {
    "fst.rivalry.song.\(song)|Solo_Guitar||"
}

/// Finds a mounted table row, scrolling it into the native viewport before activation.
@MainActor
private func akRivalJourneyRow(_ root: NSView, _ identifier: String) -> NSView? {
    if let table = root as? AKRivalsTable {
        for index in 0..<table.numberOfRows {
            guard let cell = table.view(atColumn: 0, row: index, makeIfNecessary: true) as? NSView,
                  cell.accessibilityIdentifier() == identifier else { continue }
            table.scrollRowToVisible(index)
            table.layoutSubtreeIfNeeded()
            return table.view(atColumn: 0, row: index, makeIfNecessary: true) as? NSView
        }
    }
    for child in root.subviews {
        if let match = akRivalJourneyRow(child, identifier) { return match }
    }
    return nil
}

/// Captures the mounted shell and records reachable roles, states and screen frames.
@MainActor
private func akRivalJourneyCapture(_ window: NSWindow, _ name: String) throws {
    let root = try #require(window.contentView)
    let nodes = akJourneyReachableAX(root)
    print("RIVALS_EDGE_AX \(name) \(nodes)")
    let image = try akJourneyBitmap(window, name: "edge-rivals-\(name)", reachableOnly: true)
    #expect(nativeHostedContent(image).inkFraction > 0.0003)
}

// MARK: - Hub

@MainActor
@Suite(.serialized)
struct AKRivalsEquivalenceTests {
    /// Drives the Rivals hub through the actual shell to the visible Pulse detail.
    @Test func connectedRivalsLeadGolfBattlesAndPulse() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { fixture.terminate() }
        try #require(origin.scheme == "http" && origin.host == "127.0.0.1" && (origin.port ?? 0) > 0)
        let transport = AKRivalsEquivalenceTransport()
        let client = try FestivalAPI(baseURL: origin, transport: transport)
        let storage = try #require(AKHostedPreferences(id: UUID()))
        let identity = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(
            accountId: "fixture-riv", displayName: "Fixture Riv"))
        storage.set(try JSONEncoder().encode(identity), forKey: SelectedPlayerIdentity.storageKey)
        let session = FestivalSession(factory: { client }, selectionStorage: storage)
        let model = MacAppModel(session: session, storage: nil, initial: .rivals)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 1280, height: 820))
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let scope = RivalScope.song(instruments: ["Solo_Guitar"])

        try await akJourneyAwait {
            akRivalJourneyRow(root, "fst.rivals.Solo_Guitar.view-all") != nil
        }
        let lead = try #require(akRivalJourneyRow(root, "fst.rivals.Solo_Guitar.view-all"))
        try #require(akJourneyReachableAX(root).contains {
            $0.id == "fst.rivals.Solo_Guitar.view-all" && $0.role == "AXButton" && $0.enabled
        })
        try akRivalJourneyCapture(window, "hub")
        try #require(lead.accessibilityPerformPress())

        let golfID = "fst.rivals.row.\(akRivalEquivalenceGolf)"
        try await akJourneyAwait {
            model.navigation.paths[.rivals]?.last == .allRivals(scope: scope)
                && akJourneyReachableAX(root).contains { $0.id == "fst.all-rivals.title" && $0.name == "Lead Rivals" }
                && akRivalJourneyRow(root, golfID) != nil
        }
        let golf = try #require(akRivalJourneyRow(root, golfID))
        let listAX = akJourneyReachableAX(root)
        try #require(listAX.contains { $0.id == golfID && $0.role == "AXButton" && $0.enabled
            && $0.name == "Fixture Rival Golf, 128 songs ahead, 243 songs behind" })
        try akRivalJourneyCapture(window, "lead")
        try #require(golf.accessibilityPerformPress())

        let detailID = "fst.rival-detail.category.closest_battles.view-all"
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return nodes.contains { $0.id == "fst.split.trailing" }
                && nodes.contains { $0.id == "fst.rival-detail.title" && $0.name == "Fixture Rival Golf, Lead Rivals" }
                && nodes.contains { $0.id == akRivalEquivalenceSongID("fixture-pulse") && $0.role == "AXButton" && $0.enabled }
                && akRivalJourneyRow(root, detailID) != nil
        }
        let detail = try #require(akRivalJourneyRow(root, detailID))
        let detailAX = akJourneyReachableAX(root)
        #expect(detailAX.contains { $0.id == golfID && $0.selected })
        try #require(detailAX.contains { $0.id == detailID && $0.role == "AXButton" && $0.enabled })
        try akRivalJourneyCapture(window, "golf")
        try #require(detail.accessibilityPerformPress())

        let pulseID = akRivalEquivalenceSongID("fixture-pulse")
        try await akJourneyAwait {
            model.navigation.paths[.rivals]?.last == .rivalry(
                rivalId: akRivalEquivalenceGolf, mode: "closest_battles", name: "Fixture Rival Golf", scope: scope)
                && akJourneyReachableAX(root).contains {
                    $0.id == pulseID && $0.role == "AXButton" && $0.enabled
                }
        }
        let pulse = try #require(akRivalJourneyRow(root, pulseID))
        let battleAX = akJourneyReachableAX(root)
        #expect(battleAX.contains { $0.id == "fst.rivalry.title" && $0.name == "Closest Battles, Fixture Rival Golf" })
        try #require(battleAX.contains { $0.id == pulseID && $0.name ==
            "Fixture Pulse, Lead, you rank 12, Fixture Rival Golf ranks 13, you lead" })
        try akRivalJourneyCapture(window, "battles")
        try #require(pulse.accessibilityPerformPress())

        try await akJourneyAwait {
            akJourneyReachableAX(root).contains { $0.id == "fst.song-detail.hero-title" && $0.name == "Fixture Pulse" }
        }
        guard case let .songDetail(song)? = model.navigation.paths[.rivals]?.last else {
            Issue.record("Pulse action did not open Song Detail")
            return
        }
        #expect(song.songId == "fixture-pulse")
        try akRivalJourneyCapture(window, "pulse")
        let urls = await transport.urls
        #expect(urls.allSatisfy { $0.scheme == "http" && $0.host == "127.0.0.1" && $0.port == origin.port })
        #expect(!urls.contains { $0.path == "/api/player/fixture-player-1/history" })
        print("RIVALS_EDGE origin=\(origin) paths=\(await transport.paths) window=\(window.frame)")
    }

    @Test func anonymousStateNamesBothTheStateAndChooseProfile() async throws {
        let session = try await akRivalEquivalenceSession(nil)
        let page = AKRivalsController(context: akRivalEquivalenceContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 500))
        defer { window.close() }
        let nodes = akJourneyAX(page.view)
        let state = try #require(akRivalEquivalenceView(page.view, "fst.status"))
        #expect(akRivalEquivalenceTexts(state).contains("No Player Selected"))
        #expect(akRivalEquivalenceTexts(state).contains("Choose a profile to see your rivals."))
        #expect(nodes.contains { $0.id == "fst.rivals.chooseProfile" && $0.name == "Choose Profile" && $0.role == "AXButton" })
        #expect(page.table.isHiddenOrHasHiddenAncestor)
        #expect(!nodes.contains { $0.id.hasPrefix("fst.rivals.row.") })
    }

    @Test(arguments: ["hub", "all", "detail"])
    func interruptedReadRestartsOnlyOnReturn(_ route: String) async throws {
        let transport = AKRivalsEquivalenceTransport()
        let path = "/api/player/fixture-riv/rivals/Solo_Guitar" + (route == "detail" ? "/\(akRivalEquivalenceGolf)" : "")
        await transport.hold(path)
        let session = try await akRivalEquivalenceSession(transport: transport)
        let context = akRivalEquivalenceContext(session)
        let scope = RivalScope.song(instruments: ["Solo_Guitar"])
        let page: AKRivalsListController = switch route {
        case "hub": AKRivalsController(context: context)
        case "all": AKAllRivalsController(context: context, scope: scope)
        default: AKRivalDetailController(context: context, rivalId: akRivalEquivalenceGolf, name: nil, scope: scope)
        }
        let window = akJourneyWindow(page, size: CGSize(width: 810, height: 1600))
        defer { window.close() }
        await transport.wait(path)
        page.viewDidDisappear()
        let previous = page.groupRows.map(\.id)
        await transport.release(path)
        var budget = NativeHostedPollBudget(.seconds(3))
        while await !transport.cancelled.contains(path), !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(20))
        }
        #expect(await transport.cancelled.contains(path))
        #expect(page.groupRows.map(\.id) == previous)
        if route == "all" { session.deselectPlayer() }
        page.viewWillAppear()
        if route == "all" {
            try await akJourneyAwait { akRivalEquivalenceReady(page, "fst.rivals.chooseProfile") }
            #expect(page.table.numberOfRows == 0 && page.scroll.isHidden)
            #expect(await transport.paths.filter { $0 == path }.count == 1)
        } else {
            let id = route == "detail" ? "fst.rival-detail.category.closest_battles.view-all" : "fst.rivals.Solo_Guitar.view-all"
            try await akJourneyAwait { akRivalEquivalenceReady(page, id) }
            #expect(await transport.paths.filter { $0 == path }.count == 2)
            #expect(!page.scroll.isHidden && !akJourneyAX(page.view).contains { $0.id == "fst.status" })
        }
    }

    @Test func hubHoldShowsNamedLoadingThenScopedRowsAndActions() async throws {
        let transport = AKRivalsEquivalenceTransport()
        let path = "/api/player/fixture-riv/rivals/Solo_Guitar"
        await transport.hold(path)
        let session = try await akRivalEquivalenceSession(transport: transport)
        let page = AKRivalsController(context: akRivalEquivalenceContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 1400))
        defer { window.close() }
        let loading = try #require(akRivalEquivalenceView(page.view, "fst.status"))
        #expect(akRivalEquivalenceTexts(loading).contains("Loading Rivals"))
        let spinner = try #require(akRivalEquivalenceSpinners(loading).first)
        #expect(spinner.accessibilityLabel() == "Loading Rivals" && spinner.isIndeterminate)
        #expect(!akJourneyAX(page.view).contains { $0.id.hasPrefix("fst.rivals.row.") })
        await transport.wait(path)
        await transport.release(path)
        try await akJourneyAwait {
            akRivalEquivalenceReady(page, "fst.rivals.row.\(akRivalEquivalenceGolf)")
                && akRivalEquivalenceReady(page, "fst.rivals.Solo_Guitar.view-all")
        }
        let nodes = akJourneyAX(page.view)
        let row = try #require(nodes.first { $0.id == "fst.rivals.row.\(akRivalEquivalenceGolf)" })
        #expect(row.name == "Fixture Rival Golf, 128 songs ahead, 243 songs behind")
        #expect(row.role == "AXButton")
        #expect(!nodes.contains { $0.isElement && ($0.name == "371" || $0.name.localizedCaseInsensitiveContains("shared") || $0.name == "128 Ahead" || $0.name == "243 Behind") })
        #expect(nodes.contains { $0.id == "fst.rivals.section.Solo_Guitar" && $0.name == "Lead Rivals" && $0.role == "AXHeading" })
        #expect(nodes.contains { $0.id == "fst.rivals.Solo_Guitar.view-all" && $0.name == "View All Rivals, Lead Rivals" })
        #expect(akRivalEquivalenceTexts(page.view).contains { $0.contains("128 Ahead") && $0.contains("243 Behind") })
        #expect(await transport.paths.contains(path))
    }

    @Test func hubSongAndLeaderboardRowsKeepDistinctActions() async throws {
        let session = try await akRivalEquivalenceSession()
        let navigator = AKStateNavigator()
        let page = AKRivalsController(context: akRivalEquivalenceContext(session, navigator: navigator))
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 2000))
        defer { window.close() }
        try await akJourneyAwait {
            akRivalEquivalenceReady(page, "fst.rivals.Solo_Guitar.view-all")
                && akRivalEquivalenceReady(page, "fst.rivals.Solo_Bass.view-all")
                && akRivalEquivalenceReady(page, "fst.rivals.common.view-all")
        }
        for (id, name) in [("common", "Common Rivals"), ("Solo_Guitar", "Lead Rivals"), ("Solo_Bass", "Bass Rivals")] {
            let action = try akRivalEquivalenceButton(page, "fst.rivals.\(id).view-all")
            #expect(action.accessibilityLabel() == "View All Rivals, \(name)")
            #expect(action.bounds.height >= 48)
        }
        if RivalCombo.deriveScope(visible: Instrument.allCases) != nil {
            #expect(akRivalEquivalenceReady(page, "fst.rivals.combo.view-all"))
        }
        let song = try akRivalEquivalenceButton(page, "fst.rivals.Solo_Guitar.view-all")
        #expect(song.accessibilityPerformPress())
        #expect(navigator.pushed.last == .allRivals(scope: .song(instruments: ["Solo_Guitar"])))
        let picker = try #require(page.view.subviews.compactMap { $0 as? NSSegmentedControl }.first)
        picker.selectedSegment = 1
        picker.sendAction(picker.action, to: picker.target)
        try await akJourneyAwait {
            akRivalEquivalenceReady(page, "fst.rivals.row.\(akRivalEquivalenceBravo)")
                && akRivalEquivalenceReady(page, "fst.rivals.Solo_Guitar.view-all")
        }
        let nodes = akJourneyAX(page.view)
        #expect(nodes.contains { $0.id == "fst.rivals.row.\(akRivalEquivalenceBravo)" && $0.name == "Fixture Rival Bravo, 585 songs ahead, 142 songs behind" })
        #expect(nodes.contains { $0.id == "fst.rivals.Solo_Guitar.view-all" && $0.name == "View All Rivals, Lead Rivals" })
        #expect(!nodes.contains { $0.id == "fst.rivals.common.view-all" || $0.id == "fst.rivals.combo.view-all" })
        let leaderboard = try akRivalEquivalenceButton(page, "fst.rivals.Solo_Guitar.view-all")
        #expect(leaderboard.accessibilityPerformPress())
        #expect(navigator.pushed.last == .allRivals(scope: .leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore)))
    }

    @Test func hubRowsAreFullWidthNamedButtonsInVisualOrderAndKeyboardOpensDetail() async throws {
        let session = try await akRivalEquivalenceSession()
        let navigator = AKStateNavigator()
        let page = AKRivalsController(context: akRivalEquivalenceContext(session, navigator: navigator))
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 1400))
        defer { window.close() }
        try await akJourneyAwait { akRivalEquivalenceReady(page, "fst.rivals.Solo_Guitar.view-all") }
        let nodes = akJourneyAX(page.view)
        let group = try #require(nodes.first { $0.id == "fst.rivals.section.Solo_Guitar" })
        let action = try #require(nodes.first { $0.id == "fst.rivals.Solo_Guitar.view-all" })
        let headingIndex = try akRivalEquivalenceIndex(nodes, "fst.rivals.section.Solo_Guitar")
        let actionIndex = try akRivalEquivalenceIndex(nodes, "fst.rivals.Solo_Guitar.view-all")
        try #require(headingIndex < actionIndex)
        let rows = Array(nodes[(headingIndex + 1)..<actionIndex]).filter { $0.id.hasPrefix("fst.rivals.row.") }
        #expect(group.role == "AXHeading")
        #expect(rows.count >= 6)
        #expect(rows.allSatisfy { $0.role == "AXButton" && $0.name.contains("songs ahead") && $0.name.contains("songs behind") })
        #expect(!rows.contains { $0.name.localizedCaseInsensitiveContains("shared") })
        #expect(!nodes.contains { $0.role == "AXImage" && ["chevron.forward", "Forward", "circle", "circle.fill", "person.crop.circle"].contains($0.name) })
        #expect(action.role == "AXButton" && action.name == "View All Rivals, Lead Rivals")
        #expect(window.makeFirstResponder(page.table))
        let lead = try #require((0..<page.table.numberOfRows).first { index in
            (page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)?
                .accessibilityIdentifier() == "fst.rivals.section.Solo_Guitar"
        })
        let target = try #require((lead + 1..<page.table.numberOfRows).first { index in
            (page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)?
                .accessibilityIdentifier() == "fst.rivals.row.\(akRivalEquivalenceGolf)"
        })
        let heading = try #require(page.table.view(atColumn: 0, row: lead, makeIfNecessary: true) as? AKRivalsCell)
        let last = try #require(page.table.view(atColumn: 0, row: target, makeIfNecessary: true) as? AKRivalsCell)
        #expect(heading.frame.minY <= last.frame.maxY)
        #expect(last.bounds.height >= 44 && last.bounds.width >= 620)
        page.table.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
        try akRivalEquivalenceKey(window, 36)
        #expect(navigator.details.count == 1)
        if case let .rivalDetail(id, _, scope)? = navigator.details.first {
            #expect(!id.isEmpty)
            #expect(scope != nil)
        } else { Issue.record("native hub row did not select a rival detail") }
    }

    @Test func hubFailuresStayInlineAndRetryRecovers() async throws {
        let transport = AKRivalsEquivalenceTransport()
        let common = "/api/player/fixture-riv/rivals/Solo_Guitar"
        let combo = "/api/player/fixture-riv/rivals/03"
        await transport.fail(common)
        await transport.fail(combo)
        let session = try await akRivalEquivalenceSession(transport: transport)
        let page = AKRivalsController(context: akRivalEquivalenceContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 1600))
        defer { window.close() }
        try await akJourneyAwait {
            let nodes = akJourneyAX(page.view)
            return nodes.filter { $0.id == "fst.rivals.error" }.count >= 2
        }
        let nodes = akJourneyAX(page.view)
        #expect(nodes.contains { $0.id == "fst.rivals.section.common" && $0.name == "Common Rivals" })
        #expect(nodes.contains { $0.id == "fst.rivals.section.Solo_Guitar" && $0.name == "Lead Rivals" })
        #expect(nodes.filter { $0.id == "fst.rivals.error" }.allSatisfy { $0.name.contains("Scores are updating") && $0.name.contains("Retry") })
        #expect(!page.scroll.isHidden && !nodes.contains { $0.id == "fst.status" })
        if RivalCombo.deriveScope(visible: Instrument.allCases) != nil {
            #expect(nodes.contains { $0.id == "fst.rivals.section.combo" && $0.name == "Combo Rivals" })
        }
        let failures = try #require((0..<page.table.numberOfRows).compactMap { index -> AKRivalsCell? in
            guard let cell = page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell,
                  cell.accessibilityIdentifier() == "fst.rivals.error" else { return nil }
            return cell
        }.first)
        await transport.recover(common)
        await transport.recover(combo)
        #expect(failures.accessibilityPerformPress())
        try await akJourneyAwait { akRivalEquivalenceReady(page, "fst.rivals.Solo_Guitar.view-all") }
        #expect(!akJourneyAX(page.view).contains { $0.id == "fst.rivals.error" })
    }

    @Test func emptyHubKeepsThePickerAndRemovesCommonComboAndLoading() async throws {
        let session = try await akRivalEquivalenceSession("fixture-riv-empty")
        let page = AKRivalsController(context: akRivalEquivalenceContext(session))
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 650))
        defer { window.close() }
        try await akJourneyAwait { akRivalEquivalenceReady(page, "fst.status") && akRivalEquivalenceTexts(page.view).contains("No Rivals Yet") }
        let nodes = akJourneyAX(page.view)
        #expect(!nodes.contains { $0.id == "fst.rivals.section.common" || $0.id == "fst.rivals.section.combo" || $0.id == "fst.rivals.loading" })
        #expect(nodes.contains { $0.id == "fst.rivals.tab" && $0.role == "AXTabGroup" })
        #expect(nodes.contains { $0.id == "fst.status" && $0.name == "No Rivals Yet. No rivals have been found for these instruments yet." })
    }

    // MARK: - All Rivals

    @Test(arguments: [
        (RivalScope.song(instruments: ["Solo_Guitar"]), "Lead Rivals", "Fixture Rival Golf"),
        (RivalScope.song(instruments: ["Solo_Guitar", "Solo_Bass"]), "Common Rivals", "Fixture Rival Golf"),
        (RivalScope.combo(token: "03", instruments: ["Solo_Guitar", "Solo_Bass"]), "Combo Rivals", "Fixture Rival Golf"),
        (RivalScope.leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore), "Lead Leaderboard Rivals", "Fixture Rival Bravo"),
    ])
    func allRivalsScopesLoadNamedRowsAndDistinctHeadings(scope: RivalScope, title: String, rival: String) async throws {
        let session = try await akRivalEquivalenceSession()
        let page = AKAllRivalsController(context: akRivalEquivalenceContext(session), scope: scope)
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 1200))
        defer { window.close() }
        try await akJourneyAwait { akJourneyAX(page.view).contains { $0.id.hasPrefix("fst.rivals.row.") && $0.name.hasPrefix(rival) } }
        #expect(page.title == title)
        let nodes = akJourneyAX(page.view)
        let directions = nodes.filter { $0.id.hasPrefix("fst.rivals.section.") && $0.role == "AXHeading" }
        #expect(directions.map(\.name) == (scope == .leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore) ? ["Behind"] : ["Ahead", "Behind"]))
        #expect(nodes.filter { $0.role == "AXHeading" }.map(\.name) == [title] + directions.map(\.name))
        #expect(!nodes.contains { $0.name.localizedCaseInsensitiveContains("shared") })
        let heading = try #require(directions.first)
        let row = try #require(nodes.first { $0.id.hasPrefix("fst.rivals.row.") && $0.name.hasPrefix(rival) })
        try akRivalEquivalenceTitle(page, "fst.all-rivals.title", title, heading.id)
        let titleFrame = try akRivalEquivalenceTopLeftFrame(page, try #require(nodes.first { $0.id == "fst.all-rivals.title" }))
        let headingFrame = try akRivalEquivalenceTopLeftFrame(page, heading)
        let rowFrame = try akRivalEquivalenceTopLeftFrame(page, row)
        #expect(titleFrame.maxY <= headingFrame.minY && titleFrame.maxY <= rowFrame.minY)
        #expect(headingFrame.height > 0 && rowFrame.height > 0 && headingFrame.maxY <= rowFrame.minY)
        #expect(row.role == "AXButton")
    }

    @Test func allRivalsEmptyUnavailableAndUnknownStatesRemainDistinct() async throws {
        let cases: [(String, RivalScope, String)] = [
            ("fixture-riv-empty", .song(instruments: ["Solo_Guitar"]), "No Rivals Yet"),
            ("fixture-riv-503", .leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore), "Scores are updating"),
            ("fixture-riv", .song(instruments: ["Not_A_Real_Instrument"]), "Unknown Category"),
        ]
        for (account, scope, title) in cases {
            let session = try await akRivalEquivalenceSession(account)
            let page = AKAllRivalsController(context: akRivalEquivalenceContext(session), scope: scope)
            let window = akJourneyWindow(page, size: CGSize(width: 650, height: 600))
            defer { window.close() }
            try await akJourneyAwait { akRivalEquivalenceReady(page, "fst.status") && akRivalEquivalenceTexts(page.view).contains(title) }
            let nodes = akJourneyAX(page.view)
            if title == "Scores are updating" {
                #expect(nodes.contains { $0.id == "fst.status.title" && $0.name == title && $0.role == "AXHeading" })
            } else {
                let message = title == "No Rivals Yet" ? "No rivals have been found for this scope yet."
                    : "This rivals list could not be identified."
                #expect(nodes.contains { $0.id == "fst.status" && $0.name == "\(title). \(message)" })
            }
            #expect(!nodes.contains { $0.id.hasPrefix("fst.rivals.row.") || $0.name.contains("Loading rivals") })
            if title == "Scores are updating" {
                let retry = try #require(akRivalEquivalenceView(page.view, "fst.status.retry") as? NSButton)
                #expect(retry.isEnabled && retry.accessibilityLabel() == "Retry")
                try akJourneyPress(retry)
                #expect(akRivalEquivalenceTexts(page.view).contains("Loading rivals"))
            } else {
                #expect(akRivalEquivalenceView(page.view, "fst.status.retry") == nil || (akRivalEquivalenceView(page.view, "fst.status.retry")?.isHidden == true))
            }
        }
    }

    // MARK: - Rival Detail and Rivalry

    @Test func detailHeldReadNamesOneBusyIndicatorThenReplacesItWithCategorizedRows() async throws {
        let transport = AKRivalsEquivalenceTransport()
        let path = "/api/player/fixture-riv/rivals/Solo_Guitar/\(akRivalEquivalenceGolf)"
        await transport.hold(path)
        let session = try await akRivalEquivalenceSession(transport: transport)
        let page = AKRivalDetailController(context: akRivalEquivalenceContext(session), rivalId: akRivalEquivalenceGolf,
                                           name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 1800))
        defer { window.close() }
        try await akJourneyAwait { akRivalEquivalenceReady(page, "fst.status") }
        let loading = try #require(akRivalEquivalenceView(page.view, "fst.status"))
        #expect(akRivalEquivalenceTexts(loading).contains("Loading rival detail"))
        #expect(!akJourneyAX(page.view).contains { $0.id.hasPrefix("fst.rivalry.song.") || $0.id == "fst.rivals.error" })
        let spinners = akRivalEquivalenceSpinners(loading)
        #expect(spinners.count == 1 && spinners.first?.accessibilityLabel() == "Loading rival detail")
        #expect(spinners.first?.isIndeterminate == true)
        await transport.wait(path)
        await transport.release(path)
        try await akJourneyAwait { akRivalEquivalenceReady(page, "fst.rival-detail.category.closest_battles.view-all") }
        let nodes = akJourneyAX(page.view)
        #expect(page.title?.contains("Fixture Rival Golf") == true)
        #expect(!nodes.contains { $0.name == "Loading rival detail" || $0.id == "fst.status" })
        #expect(nodes.filter { $0.id == "fst.rivals.section.closest_battles" && $0.role == "AXHeading" }.count == 1)
        #expect(nodes.contains { $0.id == "fst.rivals.section.almost_passed" && $0.role == "AXHeading" })
        #expect(nodes.contains { $0.id == "fst.rival-detail.category.almost_passed.view-all" && $0.name == "View All, Almost Passed" })
        #expect(nodes.contains { $0.id.hasPrefix("fst.rivalry.song.") && $0.name.contains("Fixture Drift") && $0.name.contains("you rank 30") })
        #expect(await transport.paths.contains(path))
    }

    @Test(arguments: [CGFloat(1), 1.75])
    func frozenDetailNamesLeadAndBassSeparatelyAndMissingSnapshotOffersRetry(_ scale: CGFloat) async throws {
        let session = try await akRivalEquivalenceSession("fixture-riv-frozen")
        let scope = RivalScope.combo(token: "03", instruments: ["Solo_Guitar", "Solo_Bass"])
        let page = AKRivalDetailController(context: akRivalEquivalenceContext(session), rivalId: "frozenrival9",
                                           name: "Rival Nine", scope: scope)
        page.textScale = scale
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 5000))
        defer { window.close() }
        try await akJourneyAwait {
            let nodes = akJourneyAX(page.view, includeSubviews: false).filter(\.isElement)
            return nodes.contains { $0.id == "fst.rival-detail.category.closest_battles.view-all" }
                && nodes.contains { $0.id == "fst.rival-detail.category.almost_passed.view-all" }
                && nodes.contains { $0.id == "fst.rival-detail.category.barely_winning.view-all" }
                && nodes.filter { $0.id.hasPrefix("fst.rivalry.song.fixture-pulse|") }.count == 4
        }
        let nodes = akJourneyAX(page.view, includeSubviews: false).filter(\.isElement)
        let pulse = nodes.filter { $0.id.hasPrefix("fst.rivalry.song.fixture-pulse|") }
        #expect(pulse.count == 4)
        let closest = try akRivalEquivalenceCategory(nodes, "closest_battles")
        let closestPulse = closest.filter { $0.id.hasPrefix("fst.rivalry.song.fixture-pulse|") }
        #expect(closestPulse.count == 2)
        #expect(closestPulse.contains { $0.name == "Fixture Pulse, Lead, you rank 10, Rival Nine ranks 11, you lead" })
        #expect(closestPulse.contains { $0.name == "Fixture Pulse, Bass, you rank 12, Rival Nine ranks 10, Rival Nine leads" })
        #expect(pulse.allSatisfy { $0.role == "AXButton" })
        #expect(!nodes.contains { $0.role == "AXImage" && ($0.name == "Lead" || $0.name == "Bass") })
        #expect(nodes.contains { $0.id == "fst.rival-detail.category.closest_battles.view-all" && $0.name == "View All, Closest Battles" })
        #expect(try akRivalEquivalenceCategory(nodes, "almost_passed").contains {
            $0.id.hasPrefix("fst.rivalry.song.fixture-pulse|") && $0.name.contains("Bass")
        })
        #expect(try akRivalEquivalenceCategory(nodes, "barely_winning").contains {
            $0.id.hasPrefix("fst.rivalry.song.fixture-pulse|") && $0.name.contains("Lead")
        })

        let missing = AKRivalDetailController(context: akRivalEquivalenceContext(session), rivalId: akRivalEquivalenceGolf,
                                              name: "Missing Rival", scope: scope)
        missing.textScale = scale
        let missingWindow = akJourneyWindow(missing, size: CGSize(width: 700, height: 700))
        defer { missingWindow.close() }
        try await akJourneyAwait {
            let nodes = akJourneyAX(missing.view, includeSubviews: false).filter(\.isElement)
            return nodes.contains { $0.id == "fst.status.retry" }
                && nodes.contains { $0.id == "fst.service-status.countdown" && $0.name.contains("Trying again automatically") }
        }
        let failure = akJourneyAX(missing.view, includeSubviews: false).filter(\.isElement)
        let failureTitle = try #require(failure.first { $0.id == "fst.status.title" })
        let countdown = try #require(failure.first { $0.id == "fst.service-status.countdown" })
        let retryNode = try #require(failure.first { $0.id == "fst.status.retry" })
        #expect(failureTitle.role == "AXHeading" && failureTitle.name == "Scores are updating")
        #expect(countdown.name.range(of: #"^Trying again automatically in \d+ seconds?$"#, options: .regularExpression) != nil)
        #expect(retryNode.role == "AXButton" && retryNode.name == "Retry")
        let order = try ["fst.status.title", "fst.service-status.countdown", "fst.status.retry"].map {
            try akRivalEquivalenceIndex(failure, $0)
        }
        #expect(order == order.sorted() && Set(order).count == 3)
        let retry = try #require(akRivalEquivalenceView(missing.view, "fst.status.retry") as? NSButton)
        #expect(retry.isEnabled && !retry.isHidden && retry.accessibilityLabel() == "Retry" && retry.bounds.height >= 44)
        let retryFrame = try akRivalEquivalenceTopLeftFrame(missing, retryNode)
        #expect(retryFrame.width >= 44 && retryFrame.height >= 44)
        #expect(retryFrame.minX >= -0.5 && retryFrame.maxX <= missing.view.bounds.width + 0.5)
        #expect(!akJourneyAX(missing.view).contains { $0.id.hasPrefix("fst.rivalry.song.") || $0.name == "Loading rival detail" })
        try akJourneyPress(retry)
        #expect(akRivalEquivalenceTexts(missing.view).contains("Loading rival detail"))
        try await akJourneyAwait { akRivalEquivalenceTexts(missing.view).contains("Scores are updating") }
    }

    @Test func nilScopeReadsSettingsScopesWithLiveFallbackAndRendersMergedCategories() async throws {
        let transport = AKRivalsEquivalenceTransport()
        let session = try await akRivalEquivalenceSession(transport: transport)
        let page = AKRivalDetailController(context: akRivalEquivalenceContext(session), rivalId: akRivalEquivalenceGolf,
                                           name: "Fixture Rival Golf", scope: nil)
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 1400))
        defer { window.close() }
        try await akJourneyAwait {
            let nodes = akJourneyAX(page.view)
            return nodes.contains { $0.id == "fst.rivals.section.closest_battles" && $0.role == "AXHeading" }
                && nodes.contains { $0.id == "fst.rivals.section.barely_winning" && $0.role == "AXHeading" }
                && nodes.filter { $0.id == akRivalEquivalenceSongID("fixture-pulse") }.count == 2
        }
        let urls = await transport.urls.filter { $0.path.hasSuffix("/\(akRivalEquivalenceGolf)") }
        let expected = RivalDetailScopes.settingsScopes(visible: Instrument.allCases)
        #expect(urls.map(\.path) == expected.map { "/api/player/fixture-riv/rivals/\($0)/\(akRivalEquivalenceGolf)" })
        #expect(urls.allSatisfy { $0.query == "limit=0&sort=closest&allowLiveFallback=true" })
        let nodes = akJourneyAX(page.view)
        #expect(nodes.contains { $0.id == "fst.rivals.section.closest_battles" && $0.role == "AXHeading" })
        #expect(nodes.contains { $0.id == "fst.rivals.section.almost_passed" && $0.role == "AXHeading" })
        let pulse = akRivalEquivalenceSongID("fixture-pulse")
        #expect(nodes.filter { $0.id == pulse }.count == 2)
        #expect(try akRivalEquivalenceCategory(nodes, "closest_battles").filter { $0.id == pulse }.count == 1)
        #expect(try akRivalEquivalenceCategory(nodes, "barely_winning").filter { $0.id == pulse }.count == 1)
    }

    @Test func nativeDetailRowsKeepCombinedAXAtBothWidthsAndCategoryActionsReadAfterRows() async throws {
        let session = try await akRivalEquivalenceSession()
        let navigator = AKStateNavigator()
        let page = AKRivalDetailController(context: akRivalEquivalenceContext(session, navigator: navigator), rivalId: akRivalEquivalenceGolf,
                                           name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 1800))
        defer { window.close() }
        try await akJourneyAwait {
            akRivalEquivalenceReady(page, "fst.rival-detail.category.closest_battles.view-all")
                && akJourneyAX(page.view).contains { $0.id == akRivalEquivalenceSongID("fixture-pulse") && $0.role == "AXButton" }
        }
        for width in [CGFloat(800), 340] {
            window.setContentSize(NSSize(width: width, height: 1800))
            page.view.layoutSubtreeIfNeeded()
            let nodes = akJourneyAX(page.view)
            let categories = nodes.filter { $0.id.hasPrefix("fst.rivals.section.") && $0.role == "AXHeading" }
            #expect(categories.map(\.name) == ["Closest Battles", "Almost Passed", "Barely Winning", "Pulling Forward"])
            for (index, category) in categories.enumerated() {
                let key = String(category.id.dropFirst("fst.rivals.section.".count))
                let actionID = "fst.rival-detail.category.\(key).view-all"
                let heading = try akRivalEquivalenceIndex(nodes, category.id)
                let action = try akRivalEquivalenceIndex(nodes, actionID)
                let rows = nodes[(heading + 1)..<action].filter { $0.id.hasPrefix("fst.rivalry.song.") }
                #expect(!rows.isEmpty && rows.allSatisfy { $0.isElement && $0.name.contains("you rank") })
                #expect(rows.allSatisfy { $0.role == "AXButton" || $0.role == "AXStaticText" })
                #expect(nodes[action].name == "View All, \(category.name)" && nodes[action].role == "AXButton")
                let group = try #require(page.groupRows.first { $0.id == key })
                let nextGroup = index + 1 < categories.count
                    ? page.groupRows.first { $0.id == String(categories[index + 1].id.dropFirst("fst.rivals.section.".count)) }?.index
                    : nil
                let end = nextGroup ?? page.table.numberOfRows
                var nativeRows: [AKRivalsCell] = []
                for row in (group.index + 1)..<end {
                    if let cell = page.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKRivalsCell,
                       cell.accessibilityIdentifier().hasPrefix("fst.rivalry.song.") { nativeRows.append(cell) }
                }
                #expect(nativeRows.count == rows.count)
                for cell in nativeRows {
                    #expect(cell.bounds.height >= 44 && cell.bounds.width >= width * 0.85)
                }
                if index + 1 < categories.count {
                    let next = try akRivalEquivalenceIndex(nodes, categories[index + 1].id)
                    #expect(action < next)
                }
                let button = try akRivalEquivalenceButton(page, actionID)
                #expect(button.bounds.height >= 48 && button.bounds.width >= 44)
                if width == 800 && key == "closest_battles" { #expect(button.accessibilityPerformPress()) }
            }
            let pulse = try #require(nodes.first { $0.id == akRivalEquivalenceSongID("fixture-pulse") })
            #expect(pulse.name == "Fixture Pulse, Lead, you rank 12, Fixture Rival Golf ranks 13, you lead")
            #expect(pulse.role == "AXButton")
            #expect(!nodes.contains { $0.isElement && ($0.name == "#12 Fixture Viewer" || $0.name == "Lead" && $0.role == "AXImage") })
        }
        #expect(navigator.pushed == [.rivalry(rivalId: akRivalEquivalenceGolf, mode: "closest_battles", name: "Fixture Rival Golf",
                                              scope: .song(instruments: ["Solo_Guitar"]))])
    }

    @Test(arguments: [
        (true, akRivalEquivalenceGolf, "Fixture Rival Golf", RivalScope.song(instruments: ["Solo_Guitar"]), "Fixture Rival Golf, Lead Rivals"),
        (true, akRivalEquivalenceBravo, "Fixture Rival Bravo", RivalScope.leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore), "Fixture Rival Bravo, Lead Rivals"),
        (true, akRivalEquivalenceGolf, "Fixture Rival Golf", RivalScope.combo(token: "03", instruments: ["Solo_Guitar", "Solo_Bass"]), "Fixture Rival Golf, Rivals"),
        (false, akRivalEquivalenceGolf, "Fixture Rival Golf", RivalScope.song(instruments: ["Solo_Guitar"]), "Closest Battles, Fixture Rival Golf"),
    ])
    func comparisonTitlesNameTheRivalAndScopeOnceBeforeContent(detail: Bool, rival: String, name: String,
                                                              scope: RivalScope, title: String) async throws {
        let session = try await akRivalEquivalenceSession()
        let context = akRivalEquivalenceContext(session)
        let page: AKRivalsListController = detail
            ? AKRivalDetailController(context: context, rivalId: rival, name: name, scope: scope)
            : AKRivalryController(context: context, rivalId: rival, mode: "closest_battles", name: name, scope: scope)
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 1400))
        defer { window.close() }
        let content = detail ? "fst.rivals.section.closest_battles" : akRivalEquivalenceSongID("fixture-drift")
        try await akJourneyAwait { akRivalEquivalenceReady(page, content) }
        let identifier = detail ? "fst.rival-detail.title" : "fst.rivalry.title"
        try akRivalEquivalenceTitle(page, identifier, title, content)
        if !detail { #expect(akJourneyAX(page.view).filter { $0.role == "AXHeading" }.map(\.name) == [title]) }
    }

    @Test func detailEmptyLeaderboardSuccessAndUnavailableHaveNativeStates() async throws {
        let empty = try await akRivalEquivalenceSession("fixture-riv-empty")
        let emptyPage = AKRivalDetailController(context: akRivalEquivalenceContext(empty), rivalId: akRivalEquivalenceGolf,
                                                name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let emptyWindow = akJourneyWindow(emptyPage, size: CGSize(width: 700, height: 700))
        defer { emptyWindow.close() }
        try await akJourneyAwait { akRivalEquivalenceTexts(emptyPage.view).contains("No Shared Songs") }
        #expect(akJourneyAX(emptyPage.view).contains { $0.id == "fst.status" && $0.name == "No Shared Songs. You and this rival don't share any scored songs yet." })

        let loaded = try await akRivalEquivalenceSession()
        let board = AKRivalDetailController(context: akRivalEquivalenceContext(loaded), rivalId: akRivalEquivalenceBravo,
                                            name: "Fixture Rival Bravo", scope: .leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore))
        let boardWindow = akJourneyWindow(board, size: CGSize(width: 700, height: 1300))
        defer { boardWindow.close() }
        try await akJourneyAwait { akRivalEquivalenceReady(board, "fst.rivals.section.closest_battles") }
        #expect(board.title == "Fixture Rival Bravo")
        #expect(akJourneyAX(board.view).contains { $0.id == "fst.rivals.section.closest_battles" && $0.role == "AXHeading" })

        let failed = try await akRivalEquivalenceSession("fixture-riv-503")
        let failedPage = AKRivalDetailController(context: akRivalEquivalenceContext(failed), rivalId: akRivalEquivalenceBravo,
                                                 name: "Fixture Rival Bravo", scope: .leaderboard(instrument: "Solo_Guitar", rankBy: .totalscore))
        let failedWindow = akJourneyWindow(failedPage, size: CGSize(width: 700, height: 700))
        defer { failedWindow.close() }
        try await akJourneyAwait { akRivalEquivalenceTexts(failedPage.view).contains("Scores are updating") }
        #expect(akJourneyAX(failedPage.view).contains { $0.id == "fst.status.title" && $0.name == "Scores are updating" && $0.role == "AXHeading" })
        #expect(akRivalEquivalenceView(failedPage.view, "fst.status.retry")?.isHidden == false)
    }

    @Test func rivalryRendersRealSongsInDeltaMagnitudeOrderAndEmptyCategory() async throws {
        let session = try await akRivalEquivalenceSession()
        let page = AKRivalryController(context: akRivalEquivalenceContext(session), rivalId: akRivalEquivalenceGolf,
                                       mode: "closest_battles", name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let window = akJourneyWindow(page, size: CGSize(width: 750, height: 1300))
        defer { window.close() }
        try await akJourneyAwait {
            akJourneyAX(page.view).contains { $0.id == akRivalEquivalenceSongID("fixture-pulse") && $0.role == "AXButton" }
        }
        let nodes = akJourneyAX(page.view)
        let rows = nodes.filter { $0.id.hasPrefix("fst.rivalry.song.") }
        #expect(rows.map(\.name) == [
            "Fixture Drift, Lead, you rank 30, Fixture Rival Golf ranks 30, tied",
            "Fixture Pulse, Lead, you rank 12, Fixture Rival Golf ranks 13, you lead",
            "Fixture Orbit, Lead, you rank 40, Fixture Rival Golf ranks 20, Fixture Rival Golf leads",
            "Fixture Echo, Lead, you rank 5, Fixture Rival Golf ranks 45, you lead",
        ])
        #expect(page.quickLinks?.isAvailable == false)
        #expect(page.toolbarActions.map(\.title) == ["View Profile"])
        #expect(page.title?.contains("Closest Battles") == true)
        #expect(rows.map(\.role) == ["AXStaticText", "AXButton", "AXButton", "AXStaticText"])
        #expect(rows.filter { $0.role == "AXButton" }.map(\.id) == [
            akRivalEquivalenceSongID("fixture-pulse"), akRivalEquivalenceSongID("fixture-orbit"),
        ])

        let empty = try await akRivalEquivalenceSession("fixture-riv-empty")
        let emptyPage = AKRivalryController(context: akRivalEquivalenceContext(empty), rivalId: akRivalEquivalenceGolf,
                                            mode: "closest_battles", name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let emptyWindow = akJourneyWindow(emptyPage, size: CGSize(width: 700, height: 700))
        defer { emptyWindow.close() }
        try await akJourneyAwait { akRivalEquivalenceTexts(emptyPage.view).contains("No Songs") }
        #expect(akRivalEquivalenceTexts(emptyPage.view).contains("There are no songs in this category."))
        #expect(!akJourneyAX(emptyPage.view).contains { $0.id.hasPrefix("fst.rivalry.song.") })
    }

    @Test func detailQuickLinksKeepCategoryOrderAndRivalryOffersOnlyProfile() async throws {
        let session = try await akRivalEquivalenceSession()
        let detail = AKRivalDetailController(context: akRivalEquivalenceContext(session), rivalId: akRivalEquivalenceGolf,
                                             name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let window = akJourneyWindow(detail, size: CGSize(width: 750, height: 1600))
        defer { window.close() }
        try await akJourneyAwait { detail.quickLinks?.isAvailable == true }
        #expect(detail.links.sections.map(\.id) == ["closest_battles", "almost_passed", "barely_winning", "pulling_forward"])
        let rotor = try akRivalEquivalenceRotor(detail)
        #expect(rotor == ["Closest Battles", "Almost Passed", "Barely Winning", "Pulling Forward"])
        #expect(detail.toolbarActions.map(\.title) == ["View Profile", "Quick Links"])
        #expect(detail.pageMenus.profile?.viewRivalProfile != nil)
        let rivalry = AKRivalryController(context: akRivalEquivalenceContext(session), rivalId: akRivalEquivalenceGolf,
                                          mode: "closest_battles", name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let rivalryWindow = akJourneyWindow(rivalry, size: CGSize(width: 750, height: 1300))
        defer { rivalryWindow.close() }
        try await akJourneyAwait { akRivalEquivalenceReady(rivalry, akRivalEquivalenceSongID("fixture-drift")) }
        #expect(rivalry.quickLinks?.isAvailable == false)
        #expect(rivalry.toolbarActions.map(\.identifier.rawValue) == ["fst.rivalry.view-profile"])
    }

    @Test func nativeSplitExposesSelectedRivalAndItsCategoryActions() async throws {
        let model = MacAppModel(session: try await akRivalEquivalenceSession(), storage: nil, initial: .rivals)
        let scope = RivalScope.song(instruments: ["Solo_Guitar"])
        model.navigation.paths[.rivals] = [
            .allRivals(scope: scope),
            .rivalDetail(rivalId: akRivalEquivalenceGolf, name: "Fixture Rival Golf", scope: scope),
        ]
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 1280, height: 820))
        defer { withExtendedLifetime(owner) { window.close() } }
        let content = try #require(window.contentView)
        try await akJourneyAwait {
            let nodes = akJourneyAX(content)
            return nodes.contains { $0.id == "fst.split.trailing" }
                && nodes.contains { $0.id == "fst.rival-detail.category.closest_battles.view-all" }
        }
        let pane = try #require(akRivalEquivalenceView(content, "fst.split.trailing"))
        let nodes = akJourneyAX(pane)
        #expect(nodes.contains { $0.id == "fst.rival-detail.title" && $0.name == "Fixture Rival Golf, Lead Rivals" && $0.role == "AXHeading" })
        #expect(nodes.contains { $0.id == "fst.rivals.section.closest_battles" && $0.role == "AXHeading" && $0.name == "Closest Battles" })
        #expect(!nodes.contains { $0.name.contains("See All") })
        #expect(nativeHostedContent(try nativeHostedImage(pane)).inkFraction > 0)
        let action = try #require(akRivalEquivalenceView(pane, "fst.rival-detail.category.closest_battles.view-all") as? AKViewAllButton)
        #expect(action.accessibilityLabel() == "View All, Closest Battles" && action.bounds.height >= 44)
        #expect(action.accessibilityPerformPress())
        try await akJourneyAwait {
            model.navigation.paths[.rivals]?.last == .rivalry(rivalId: akRivalEquivalenceGolf, mode: "closest_battles",
                                                               name: "Fixture Rival Golf", scope: scope)
        }
        #expect(akJourneyAX(content).contains { $0.id == "fst.split.trailing" })
    }

    @Test func songStandingTintsTheNativeStatusTextWithoutSeparatePills() async throws {
        let session = try await akRivalEquivalenceSession()
        let page = AKRivalryController(context: akRivalEquivalenceContext(session), rivalId: akRivalEquivalenceGolf,
                                       mode: "closest_battles", name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let window = akJourneyWindow(page, size: CGSize(width: 750, height: 1300))
        defer { window.close() }
        try await akJourneyAwait { akRivalEquivalenceReady(page, akRivalEquivalenceSongID("fixture-drift")) }
        for (id, color) in [("fixture-pulse", NSColor.systemGreen), ("fixture-orbit", NSColor.systemRed),
                            ("fixture-drift", NSColor.secondaryLabelColor)] {
            let row = try akRivalEquivalenceRow(page, akRivalEquivalenceSongID(id))
            let field = try #require(akRivalEquivalenceFields(row).first { $0.stringValue.contains("#") })
            #expect(field.textColor == color)
        }
        let nodes = akJourneyAX(page.view)
        #expect(!nodes.contains { $0.isElement && ($0.name == "▲ 1" || $0.name == "▼ 20" || $0.name == "= 0") })
    }

    @Test func rivalsAndCategoryActionsShareTheNativeFullLeaderboardPurpleButton() async throws {
        let session = try await akRivalEquivalenceSession()
        let hub = AKRivalsController(context: akRivalEquivalenceContext(session))
        let hubWindow = akJourneyWindow(hub, size: CGSize(width: 700, height: 1500))
        defer { hubWindow.close() }
        try await akJourneyAwait { akRivalEquivalenceReady(hub, "fst.rivals.Solo_Guitar.view-all") }
        let hubAction = try akRivalEquivalenceButton(hub, "fst.rivals.Solo_Guitar.view-all")
        let detail = AKRivalDetailController(context: akRivalEquivalenceContext(session), rivalId: akRivalEquivalenceGolf,
                                             name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
        let detailWindow = akJourneyWindow(detail, size: CGSize(width: 700, height: 1500))
        defer { detailWindow.close() }
        try await akJourneyAwait { akRivalEquivalenceReady(detail, "fst.rival-detail.category.closest_battles.view-all") }
        let detailAction = try akRivalEquivalenceButton(detail, "fst.rival-detail.category.closest_battles.view-all")
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let songPage = AKSongDetailPage(song: song, context: akRivalEquivalenceContext(session, section: .songs))
        let songWindow = akJourneyWindow(songPage, size: CGSize(width: 700, height: 1500))
        defer { songWindow.close() }
        try await akJourneyAwait {
            songPage.view.layoutSubtreeIfNeeded()
            return akRivalEquivalenceView(songPage.view, "fst.song-detail.leaderboard.Solo_Guitar") != nil
        }
        let full = try #require(akRivalEquivalenceView(songPage.view, "fst.song-detail.leaderboard.Solo_Guitar") as? AKViewAllButton)
        #expect(hubAction.title == "View All Rivals" && detailAction.title == "View All" && full.title == "View Full Leaderboard")
        for button in [hubAction, detailAction, full] {
            #expect(button.bounds.height >= 48)
            #expect(button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == NSColor.white)
            let image = try nativeHostedImage(button)
            var purple = 0
            nativeHostedForEachSample(image) { r, g, b in
                if b > 0.75 && r > 0.3 && r < 0.65 && g < 0.38 { purple += 1 }
            }
            #expect(purple > image.width * image.height / 32)
        }
    }

    // MARK: - Find Rival

    @Test(arguments: [false, true])
    func findRivalReturnsToTheSameResultsWithoutAnotherSearch(split: Bool) async throws {
        let transport = AKRivalsEquivalenceTransport()
        let session = try await akRivalEquivalenceSession(transport: transport)
        let model = MacAppModel(session: session, storage: nil, initial: .rivals)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.setFrameAutosaveName("")
        window.setContentSize(split ? MacWindowMetrics.defaultSize : MacWindowMetrics.minimum)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer { owner.dismissSheet(); window.close() }
        let sheet = AKFindRivalController(context: owner.context.with(surface: .sheet))
        owner.presentSheet(sheet)
        try await akJourneyAwait { window.attachedSheet?.contentViewController === sheet }
        try akRivalEquivalenceType(sheet, "Fixture")
        let result = "fst.rivals.findRival.result.fixture-player-2"
        try await akJourneyAwait { akRivalEquivalenceView(sheet.view, result) != nil }
        let row = try #require(akRivalEquivalenceView(sheet.view, result))
        #expect(row.accessibilityPerformPress())
        try await akJourneyAwait { window.attachedSheet == nil && model.navigation.currentPath.count == 1 }
        #expect(model.navigation.splitDestinations.contains(.rivals) == split)
        if split { #expect(owner.closeDetail()) } else { owner.pop() }
        try await akJourneyAwait { window.attachedSheet?.contentViewController === sheet }
        let field = try #require(akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.search") as? NSSearchField)
        #expect(field.stringValue == "Fixture")
        #expect(akJourneyAX(sheet.view).contains { $0.id == result && $0.isElement && $0.role == "AXButton" })
        let requests = await transport.paths.filter { $0 == "/api/account/search" }
        #expect(requests.count == 1)
        #expect(model.navigation.currentPath.isEmpty)
        let reopened = try #require(akRivalEquivalenceView(sheet.view, result))
        #expect(reopened.accessibilityPerformPress())
        try await akJourneyAwait { window.attachedSheet == nil && model.navigation.currentPath.count == 1 }
        owner.select(.leaderboards)
        owner.select(.rivals)
        try #require(model.navigation.currentPath.count == 1)
        owner.pop()
        #expect(model.navigation.currentPath.isEmpty && window.attachedSheet == nil)
    }

    @Test func findRivalGuidanceLoadingResultsEmptyClearAndFailureAreNative() async throws {
        let session = try await akRivalEquivalenceSession()
        let navigator = AKStateNavigator()
        let sheet = AKFindRivalController(context: akRivalEquivalenceContext(session, navigator: navigator).with(surface: .sheet))
        let window = akJourneyWindow(sheet, size: CGSize(width: 560, height: 620))
        defer { window.close() }
        let guidance = try #require(akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.hint"))
        #expect(akRivalEquivalenceTexts(guidance).contains("Enter at least two characters to search for a rival."))
        try akRivalEquivalenceType(sheet, "Fixture")
        let loading = try #require(akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.loading"))
        #expect(akRivalEquivalenceTexts(loading).contains("Searching Players"))
        try await akJourneyAwait { akJourneyAX(sheet.view).contains { $0.id == "fst.rivals.findRival.result.fixture-player-1" } }
        let results = akJourneyAX(sheet.view)
        for (id, name) in [("fixture-player-1", "Fixture Player 1"), ("fixture-player-2", "Fixture Player 2")] {
            let result = try #require(results.first { $0.id == "fst.rivals.findRival.result.\(id)" })
            #expect(result.name == "View rivalry with \(name)" && result.role == "AXButton" && result.isElement)
            let row = try #require(akRivalEquivalenceView(sheet.view, result.id))
            #expect(row.bounds.height >= 44)
        }
        #expect(!results.contains { $0.name == "Searching Players" })
        let selected = try #require(akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.result.fixture-player-1"))
        #expect(selected.accessibilityPerformPress())
        #expect(navigator.pushed == [.rivalDetail(rivalId: "fixture-player-1", name: "Fixture Player 1", scope: nil)])
        try akRivalEquivalenceType(sheet, "")
        #expect(akRivalEquivalenceTexts(sheet.view).contains("Enter at least two characters to search for a rival."))
        #expect(!akJourneyAX(sheet.view).contains { $0.id.hasPrefix("fst.rivals.findRival.result.") })
        try akRivalEquivalenceType(sheet, "zzz-nobody")
        try await akJourneyAwait { akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.empty")?.isHidden == false }
        let empty = try #require(akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.empty"))
        #expect(akRivalEquivalenceTexts(empty).contains("No player results found"))
        #expect(akRivalEquivalenceTexts(empty).contains("Check the spelling or try another player name."))
        let retrySearch = try #require(akRivalEquivalenceView(empty, "fst.status.retry") as? NSButton)
        let stops = akJourneyAX(empty).filter(\.isElement)
        #expect(stops.map(\.role) == ["AXStaticText", "AXButton"])
        #expect(stops.last?.name == "Retry Search" && retrySearch.isEnabled && retrySearch.bounds.height >= 28)
        #expect(!akJourneyAX(sheet.view).contains { $0.name == "Searching Players" })
        try akJourneyPress(retrySearch)
        #expect(akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.loading") != nil)
        try await akJourneyAwait { akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.empty") != nil }
        let search = try #require(akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.search") as? NSSearchField)
        #expect(search.stringValue == "zzz-nobody")
        try akRivalEquivalenceType(sheet, "busy")
        try await akJourneyAwait { akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.error")?.isHidden == false }
        let error = try #require(akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.error"))
        #expect(akRivalEquivalenceTexts(error).contains("Player search unavailable"))
        let retry = try #require(akRivalEquivalenceView(error, "fst.status.retry") as? NSButton)
        #expect(retry.isEnabled && retry.accessibilityLabel() == "Retry")
        #expect(!akJourneyAX(sheet.view).contains { $0.name == "Searching Players" })
        try akJourneyPress(retry)
        #expect(akRivalEquivalenceTexts(sheet.view).contains("Searching Players"))
        try await akJourneyAwait { akRivalEquivalenceView(sheet.view, "fst.rivals.findRival.error")?.isHidden == false }
    }
}
#endif
