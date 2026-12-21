#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Controlled Compete fixture

private actor AKCompetitionTransport: HTTPTransport {
    enum Kind: Hashable { case boards, rivals }

    private let upstream = URLSessionHTTPTransport()
    private var held: Set<Kind> = []
    private var failed: Set<Kind> = []
    private var waiters: [Kind: [CheckedContinuation<Void, Never>]] = [:]
    private var requests: [Kind: [String: Int]] = [:]
    private var completed: [Kind: Int] = [:]
    private(set) var cancellations = 0

    func hold(_ kind: Kind) { held.insert(kind) }

    func release(_ kind: Kind) {
        held.remove(kind)
        let pending = waiters.removeValue(forKey: kind) ?? []
        for waiter in pending { waiter.resume() }
    }

    func fail(_ kind: Kind, _ value: Bool = true) {
        if value { failed.insert(kind) } else { failed.remove(kind) }
    }

    func count(_ kind: Kind) -> Int { requests[kind, default: [:]].values.reduce(0, +) }

    func finished(_ kind: Kind) -> Int { completed[kind, default: 0] }

    func has(_ path: String) -> Bool { requests[.rivals, default: [:]][path, default: 0] > 0 }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        let kind: Kind
        if url.path.hasPrefix("/api/rankings/") { kind = .boards }
        else if url.path.contains("/rivals/") || url.path.contains("/leaderboard-rivals/") { kind = .rivals }
        else { return try await upstream.send(request) }
        requests[kind, default: [:]][url.path, default: 0] += 1
        if held.contains(kind) {
            await withCheckedContinuation { waiters[kind, default: []].append($0) }
            if Task.isCancelled {
                cancellations += 1
                throw CancellationError()
            }
        }
        if failed.contains(kind) {
            completed[kind, default: 0] += 1
            return HTTPResult(status: 503, data: Data(), headers: kind == .rivals
                ? ["X-FST-Public-Read-Freeze-Reason": "scrape", "Retry-After": "60"] : [:])
        }
        let response = try await upstream.send(request)
        completed[kind, default: 0] += 1
        return response
    }
}

@MainActor
private final class AKCompetitionNavigator: AKNavigating {
    var context: AKContext
    var pushed: [AppRoute] = []
    var details: [AppRoute] = []

    init(_ session: FestivalSession, section: FestivalSection = .compete) {
        context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: section)
        context.navigator = self
    }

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
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {}
}

@MainActor
private struct AKCompetitionFixture {
    let navigator: AKCompetitionNavigator
    let transport: AKCompetitionTransport
    let page: AKCompeteController
    let window: NSWindow
    let scopes: [RankingScope]
    let stack: AKSectionStack?

    init(account: String? = "fixture-riv-ranked", held: Set<AKCompetitionTransport.Kind> = [],
         failed: Set<AKCompetitionTransport.Kind> = [], size: CGSize = CGSize(width: 640, height: 7600),
         stacked: Bool = false) async throws {
        _ = NSApplication.shared
        nativeHostedEnableAccessibility()
        let origin = try await RivalsMockService.shared.baseURL()
        let transport = AKCompetitionTransport()
        for kind in held { await transport.hold(kind) }
        for kind in failed { await transport.fail(kind) }
        let client = try FestivalAPI(baseURL: origin, transport: transport)
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.ak-competition.\(UUID().uuidString)"))
        let chartKeys = ["showLead", "showBass", "showDrums", "showVocals", "showProLead", "showProBass",
                         "showKaraoke", "showProCymbals", "showProDrums"]
        for key in chartKeys { defaults.set(true, forKey: "fst.settings.\(key)") }
        let selected = try account.map { try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: $0, displayName: "Fixture Viewer")) }
        let session = FestivalSession(factory: { client }, selectionStorage: defaults, debugSelectedPlayer: selected)
        let navigation = AKCompetitionNavigator(session)
        let controller = AKCompeteController(context: navigation.context)
        controller.settings = defaults
        navigator = navigation
        self.transport = transport
        page = controller
        scopes = RankingScope.supported(visible: AKRivalsSettings.instruments(in: defaults))
        if stacked {
            let stack = AKSectionStack(section: .compete, context: navigation.context, rootFactory: { _, _ in controller })
            self.stack = stack
            window = akJourneyWindow(stack, size: size)
            stack.apply(width: size.width)
            stack.view.layoutSubtreeIfNeeded()
        } else {
            stack = nil
            window = akJourneyWindow(controller, size: size)
        }
    }

    func close() {
        window.close()
        let transport = self.transport
        Task {
            await transport.release(.boards)
            await transport.release(.rivals)
        }
    }

    func waitForReads(_ kind: AKCompetitionTransport.Kind, _ minimum: Int) async throws {
        var budget = NativeHostedPollBudget(.seconds(12))
        while await transport.count(kind) < minimum, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(40))
        }
        let count = await transport.count(kind)
        #expect(count >= minimum, "\(kind): \(count) requests")
    }

    func waitForFinished(_ kind: AKCompetitionTransport.Kind, _ minimum: Int) async throws {
        var budget = NativeHostedPollBudget(.seconds(12))
        while await transport.finished(kind) < minimum, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(40))
        }
        let count = await transport.finished(kind)
        #expect(count >= minimum, "\(kind): \(count) completed")
    }

    func waitForRows() async throws {
        try await akJourneyAwait {
            let current = nodes()
            return current.contains { $0.id == "fst.compete.leaderboard-card.Solo_Guitar.view-all" }
                && current.contains { $0.id == "fst.compete.rivals.Solo_Guitar.view-all" }
        }
    }

    func nodes() -> [AKJourneyAXNode] {
        guard !page.scroll.isHidden, page.table.numberOfRows > 0 else { return akJourneyAX(page.view) }
        page.view.layoutSubtreeIfNeeded()
        return (0..<page.table.numberOfRows).flatMap { row -> [AKJourneyAXNode] in
            guard let view = page.table.view(atColumn: 0, row: row, makeIfNecessary: true) else { return [] }
            return akJourneyAX(view).filter(\.isElement)
        }
    }

    func heading(_ name: String) -> AKJourneyAXNode? {
        nodes().first { $0.role == "AXHeading" && $0.name == name }
    }

    func control(_ id: String) throws -> NSView {
        if id.hasPrefix("fst.compete.") {
            let control = try #require((0..<page.table.numberOfRows).lazy.compactMap { row in
                page.table.view(atColumn: 0, row: row, makeIfNecessary: true)
            }.first { $0.accessibilityIdentifier() == id }, "Missing control \(id)")
            #expect(!control.isHiddenOrHasHiddenAncestor)
            return control
        }
        let control = try #require(nativeHostedAccessibilityElement(id, in: page.view) as? NSView, "Missing control \(id)")
        #expect(!control.isHiddenOrHasHiddenAncestor)
        return control
    }

    func frame(_ id: String) throws -> CGRect {
        let control = try control(id)
        return try #require(nativeHostedAccessibilityFrame(of: control, in: page.view), "Missing AX frame \(id)")
    }

    func listFrame(_ id: String) throws -> CGRect {
        let control = try control(id)
        let local = control.convert(control.bounds, to: page.view)
        return CGRect(x: local.minX, y: page.view.bounds.height - local.maxY, width: local.width, height: local.height)
    }

    func resize(_ width: CGFloat) {
        page.preferredContentSize = NSSize(width: width, height: window.contentView?.bounds.height ?? 7600)
        window.setContentSize(page.preferredContentSize)
        window.layoutIfNeeded()
        window.contentView?.layoutSubtreeIfNeeded()
        stack?.apply(width: width)
        page.view.layoutSubtreeIfNeeded()
        page.table.layoutSubtreeIfNeeded()
    }

    func board(_ scope: RankingScope) -> String { "fst.compete.leaderboard-card.\(scope.id).view-all" }
    func rival(_ scope: RankingScope) -> String { "fst.compete.rivals.\(scope.id).view-all" }
    func spotlight(_ scope: RankingScope) -> String { "fst.compete.leaderboard-card.\(scope.id).spotlight" }
    func rank(_ scope: RankingScope, _ account: String) -> String { "fst.compete.ranking.\(scope.id).\(account)" }
}

@MainActor
private func akCompetitionListNodes(_ page: AKRivalsListController) -> [AKJourneyAXNode] {
    page.view.layoutSubtreeIfNeeded()
    guard !page.scroll.isHidden, page.table.numberOfRows > 0 else { return akJourneyAX(page.view) }
    return (0..<page.table.numberOfRows).flatMap { row -> [AKJourneyAXNode] in
        guard let view = page.table.view(atColumn: 0, row: row, makeIfNecessary: true) else { return [] }
        let id = nativeHostedAccessibilityString(view, "accessibilityIdentifier")
        guard !id.isEmpty else { return [] }
        return akJourneyAX(view).filter { $0.id == id }
    }
}

@MainActor
private func akCompetitionHubReady(_ page: AKRivalsListController, tab: Int) -> Bool {
    guard !page.scroll.isHidden else { return false }
    let nodes = akCompetitionListNodes(page)
    let instruments = Instrument.allCases
    guard !nodes.contains(where: { $0.id == "fst.rivals.loading" || $0.name.hasPrefix("Loading") }),
          instruments.allSatisfy({ instrument in
              nodes.contains { $0.id == "fst.rivals.\(instrument.rawValue).view-all" }
          }) else { return false }
    if tab == 0, instruments.count >= 2,
       !nodes.contains(where: { $0.id == "fst.rivals.common.view-all" }) { return false }
    if tab == 0, RivalCombo.deriveScope(visible: instruments) != nil,
       !nodes.contains(where: { $0.id == "fst.rivals.combo.view-all" }) { return false }
    return true
}

@MainActor
private func akCompetitionIndex(_ nodes: [AKJourneyAXNode], _ id: String) throws -> Int {
    try #require(nodes.firstIndex { $0.id == id }, "\(id): \(nodes.map(\.id))")
}

@MainActor
private func akCompetitionHeading(_ nodes: [AKJourneyAXNode], _ name: String) throws -> Int {
    try #require(nodes.firstIndex { $0.role == "AXHeading" && $0.name == name }, "\(name): \(nodes.map(\.name))")
}

@MainActor
private func akCompetitionCombo(_ scope: RankingScope) throws -> RankingCombo {
    if case let .combo(value) = scope { return value }
    return try #require(nil as RankingCombo?, "Expected a combo scope: \(scope)")
}

@MainActor
private func akCompetitionSpinners(_ root: NSView) -> [NSProgressIndicator] {
    let own = (root as? NSProgressIndicator).map { [$0] } ?? []
    return own + root.subviews.flatMap(akCompetitionSpinners)
}

@MainActor
private func akCompetitionText(_ root: NSView) -> [String] {
    let own = (root as? NSTextField).map { [$0.stringValue] } ?? []
    return own.filter { !$0.isEmpty } + root.subviews.flatMap(akCompetitionText)
}

@MainActor
private func akCompetitionFields(_ root: NSView) -> [NSTextField] {
    let own = (root as? NSTextField).map { [$0] } ?? []
    return own + root.subviews.flatMap(akCompetitionFields)
}

@MainActor
private let akCompetitionTopAccounts = ["fixture-player-1", "fixture-player-2", "fixture-rank-3"]

@MainActor
private func akCompetitionSongCounts(_ scope: RankingScope, _ account: String) -> (visible: String, spoken: String)? {
    let combo: Bool
    switch scope {
    case .combo: combo = true
    case .instrument: combo = false
    }
    let played: Int
    switch account {
    case "fixture-player-1": played = combo ? 79 : 39
    case "fixture-player-2": played = combo ? 78 : 38
    case "fixture-rank-3": played = combo ? 77 : 37
    case "fixture-riv-ranked": played = combo ? 35 : 30
    default: return nil
    }
    let total = combo ? 100 : 50
    return ("\(played) / \(total)", "\(played) of \(total) songs")
}

@MainActor
private func akCompetitionVisibleSongs(_ fixture: AKCompetitionFixture, _ scope: RankingScope, _ account: String) throws -> Bool {
    let row = try fixture.control(fixture.rank(scope, account))
    return akCompetitionFields(row).contains { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.contains(" / ") }
}

@MainActor
private func akCompetitionSongRows(_ fixture: AKCompetitionFixture, _ scope: RankingScope, visible: Bool) throws {
    for account in akCompetitionTopAccounts {
        let row = try fixture.control(fixture.rank(scope, account))
        let counts = try #require(akCompetitionSongCounts(scope, account))
        let fields = akCompetitionFields(row)
        let title = try #require(fields.first { $0.stringValue.contains("Fixture") })
        #expect(title.maximumNumberOfLines == 0 && title.lineBreakMode == .byWordWrapping)
        #expect(!title.stringValue.contains("…"))
        #expect(try akCompetitionVisibleSongs(fixture, scope, account) == visible)
        let name = try #require(row.accessibilityLabel())
        #expect(name.components(separatedBy: counts.spoken).count - 1 == 1, "\(scope): \(name)")
        if visible {
            #expect(fields.contains { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.hasPrefix("\(counts.visible) · ") })
        } else {
            #expect(!fields.contains { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.contains(" / ") })
            #expect(fields.contains { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.contains(",") })
        }
    }
    let spotlight = try fixture.control(fixture.spotlight(scope))
    let spotlightCounts = try #require(akCompetitionSongCounts(scope, "fixture-riv-ranked"))
    #expect(akCompetitionFields(spotlight).contains { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.contains(" / ") } == visible)
    if visible {
        #expect(akCompetitionFields(spotlight).contains { !$0.isHiddenOrHasHiddenAncestor && $0.stringValue.hasPrefix("\(spotlightCounts.visible) · ") })
    }
    #expect(spotlight.accessibilityLabel() == "Your rank, 45th. Jump to your position.")
    let value = try #require(spotlight.accessibilityValue() as? String)
    #expect(value.components(separatedBy: spotlightCounts.spoken).count - 1 == 1, "\(scope): \(value)")
}

// MARK: - Native Compete equivalence

@MainActor
@Suite(.serialized)
struct AKCompetitionEquivalenceTests {
    @Test func anonymousCompeteNamesItsStateAndChooseProfile() async throws {
        let fixture = try await AKCompetitionFixture(account: nil)
        defer { fixture.window.close() }
        let nodes = fixture.nodes()
        #expect(nodes.contains { $0.id == "fst.status" && $0.name == "No Player Selected. Choose a profile to see your rivals." })
        #expect(akCompetitionText(fixture.page.view).contains("No Player Selected"))
        #expect(akCompetitionText(fixture.page.view).contains("Choose a profile to see your rivals."))
        let choose = try fixture.control("fst.rivals.chooseProfile")
        #expect(choose.accessibilityRole() == .button && choose.accessibilityLabel() == "Choose Profile")
    }

    @Test func emptyCompeteKeyHasNoReadsAndSeparatesLeaderboardAndRivalsProgress() async throws {
        let session = try await akJourneySession()
        let key = CompetePageLoadKey(instruments: [], session: session)
        let model = CompeteHubModel()
        #expect(key.scopes.isEmpty)
        #expect(!model.progress(for: key).everyBoardFailed)
        #expect(model.progress(for: key).isReady && model.progress(for: key).isComplete)
        await model.load(key, session: session)
        #expect(model.boards.isEmpty && model.rivals.isEmpty && model.spotlights.isEmpty)
    }

    @Test func rapidStackReturnStartsFreshCompeteReadsBeforeCancelledOnesDrain() async throws {
        let fixture = try await AKCompetitionFixture(held: [.boards], stacked: true)
        defer { fixture.close() }
        let stack = try #require(fixture.stack)
        let navigation = fixture.navigator.context.model.navigation
        navigation.select(.compete)
        fixture.window.orderFront(nil)
        try await fixture.waitForReads(.boards, fixture.scopes.count)
        let original = await fixture.transport.count(.boards)
        navigation.push(.licenses)
        stack.apply(width: 640)
        try await akJourneyAwait { stack.top !== fixture.page && fixture.page.suspended }
        navigation.goBack()
        stack.apply(width: 640)
        try await akJourneyAwait { stack.top === fixture.page && !fixture.page.suspended }
        try await fixture.waitForReads(.boards, original + fixture.scopes.count)
        #expect(fixture.page.scroll.isHidden && fixture.page.table.numberOfRows == 0)
        await fixture.transport.release(.boards)
        try await fixture.waitForRows()
        #expect(await fixture.transport.cancellations == original)
        #expect(!fixture.nodes().contains { $0.id == "fst.compete.error" })
    }

    @Test func interruptedCompeteRestartsWithANewPublication() async throws {
        let fixture = try await AKCompetitionFixture(held: [.boards])
        defer { fixture.close() }
        try await fixture.waitForReads(.boards, 1)
        fixture.page.viewDidDisappear()
        fixture.page.session.publicationRevision += 1
        await fixture.transport.release(.boards)
        var budget = NativeHostedPollBudget(.seconds(3))
        while await fixture.transport.cancellations == 0, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(20))
        }
        #expect(await fixture.transport.cancellations > 0)
        #expect(fixture.page.table.numberOfRows == 0)
        fixture.page.viewWillAppear()
        try await fixture.waitForRows()
        #expect(fixture.nodes().contains { $0.id == "fst.compete.leaderboard-card.Solo_Guitar.view-all" })
    }

    @Test(arguments: [(CGFloat(640), CGFloat(1)), (640, 1.75), (340, 1), (340, 1.75)],
          [(false, false), (true, false), (false, true)])
    func initialCompeteHoldsOneNamedSpinnerUntilEveryReadSettles(
        _ layout: (CGFloat, CGFloat), _ motion: (Bool, Bool)
    ) async throws {
        let suite = "fst.tests.ak-competition.loading-motion.\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        settings.set(motion.1, forKey: "fst.accessibility.reduceMotion")
        let inputs = AKLayout.DisplayInputs(defaults: settings)
        inputs.reduceMotion = motion.0
        let fixture = try await AKLayout.$displayInputs.withValue(inputs) {
            try await AKCompetitionFixture(held: [.boards, .rivals], size: CGSize(width: layout.0, height: 7600), stacked: true)
        }
        defer { fixture.close() }
        fixture.page.textScale = layout.1
        let stack = try #require(fixture.stack)
        #expect(stack.reflow.reduceMotion() == (motion.0 || motion.1))
        try await fixture.waitForReads(.boards, fixture.scopes.count)
        try await fixture.waitForReads(.rivals, fixture.scopes.count)
        let spinner = try #require(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.first)
        #expect(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.count == 1)
        #expect(spinner.accessibilityLabel() == "Loading Compete" && spinner.isIndeterminate)
        #expect(spinner.style == .spinning && !spinner.isHiddenOrHasHiddenAncestor)
        #expect(akJourneyAX(fixture.page.view, includeSubviews: false).filter {
            $0.isElement && $0.name == "Loading Compete"
        }.count == 1)
        #expect(!fixture.nodes().contains { $0.role == "AXHeading" && ["Leaderboards", "Rivals"].contains($0.name) })
        #expect(!akCompetitionText(fixture.page.view).contains("Loading Lead leaderboard"))

        await fixture.transport.release(.boards)
        try await akJourneyAwait { fixture.nodes().contains { $0.name == "Loading Compete" } }
        #expect(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.count == 1)
        #expect(akJourneyAX(fixture.page.view, includeSubviews: false).filter {
            $0.isElement && $0.name == "Loading Compete"
        }.count == 1)
        #expect(!fixture.nodes().contains { $0.role == "AXHeading" && ["Leaderboards", "Rivals"].contains($0.name) })

        await fixture.transport.release(.rivals)
        try await fixture.waitForRows()
        #expect(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.isEmpty)
        #expect(!fixture.nodes().contains { $0.name.hasPrefix("Loading") })
        try expectBoardAndRivalOrder(fixture)
    }

    @Test func pendingRivalsKeepTheOneSpinnerAfterEveryLeaderboardAnswers() async throws {
        let fixture = try await AKCompetitionFixture(held: [.rivals])
        defer { fixture.close() }
        try await fixture.waitForReads(.boards, fixture.scopes.count * 2)
        try await fixture.waitForFinished(.boards, fixture.scopes.count * 2)
        try await fixture.waitForReads(.rivals, fixture.scopes.count)
        let spinners = akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }
        #expect(spinners.count == 1 && spinners.first?.accessibilityLabel() == "Loading Compete")
        #expect(!fixture.nodes().contains { $0.role == "AXHeading" && ["Leaderboards", "Rivals"].contains($0.name) })
        #expect(!fixture.nodes().contains { $0.id == "fst.compete.leaderboard-card.Solo_Guitar.view-all" })
        await fixture.transport.release(.rivals)
        try await fixture.waitForRows()
        #expect(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.isEmpty)
        #expect(!fixture.nodes().contains { $0.name.hasPrefix("Loading") })
    }

    @Test func pendingLeaderboardsHideTheSectionsAfterRivalsHaveAnswered() async throws {
        let fixture = try await AKCompetitionFixture(held: [.boards])
        defer { fixture.close() }
        try await fixture.waitForReads(.boards, fixture.scopes.count)
        try await fixture.waitForFinished(.rivals, fixture.scopes.count)
        #expect(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.count == 1)
        #expect(!fixture.nodes().contains { $0.role == "AXHeading" && ["Leaderboards", "Rivals"].contains($0.name) })
        #expect(!fixture.nodes().contains { $0.name.contains("Fixture Rival Golf") })
        await fixture.transport.release(.boards)
        try await fixture.waitForRows()
        #expect(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.isEmpty)
        #expect(fixture.nodes().contains { $0.name.contains("Fixture Rival Golf") })
    }

    @Test func everyLeaderboardFailureReplacesTheSpinnerWithNativeRetry() async throws {
        let fixture = try await AKCompetitionFixture(failed: [.boards])
        defer { fixture.close() }
        try await akJourneyAwait { fixture.nodes().contains { $0.id == "fst.status.retry" } }
        let nodes = fixture.nodes()
        #expect(!nodes.contains { $0.role == "AXHeading" && ["Leaderboards", "Rivals"].contains($0.name) })
        #expect(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.isEmpty)
        #expect(akCompetitionText(fixture.page.view).contains("Compete unavailable"))
        let state = try akCompetitionIndex(nodes, "fst.status")
        let action = try akCompetitionIndex(nodes, "fst.status.retry")
        let heading = try akCompetitionIndex(nodes, "fst.status.title")
        #expect(nodes[state].name == "Compete unavailable" && nodes[state].role == "AXGroup")
        #expect(nodes[heading].name == "Compete unavailable" && nodes[heading].role == "AXHeading" && heading < action)
        let message = try #require(nodes.firstIndex { $0.name == "The service is temporarily unavailable. Try again." })
        #expect(heading < message && message < action)
        await fixture.transport.hold(.boards)
        await fixture.transport.fail(.boards, false)
        let reads = await fixture.transport.count(.boards)
        #expect(reads >= fixture.scopes.count)
        let retry = try #require(fixture.control("fst.status.retry") as? NSButton)
        #expect(retry.accessibilityRole() == .button && retry.accessibilityLabel() == "Retry")
        try akJourneyPress(retry)
        try await akJourneyAwait {
            akCompetitionSpinners(fixture.page.view).contains { !$0.isHiddenOrHasHiddenAncestor && $0.accessibilityLabel() == "Loading Compete" }
        }
        #expect(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.count == 1)
        await fixture.transport.release(.boards)
        try await fixture.waitForRows()
        #expect(!fixture.nodes().contains { $0.id == "fst.status.retry" })
        try expectBoardAndRivalOrder(fixture)
    }

    @Test func settledRivalsFailureRetriesOnReturnWithoutRepeatingSuccessfulBoards() async throws {
        let fixture = try await AKCompetitionFixture(failed: [.rivals])
        defer { fixture.close() }
        try await akJourneyAwait { fixture.page.needsReloadOnReturn() && fixture.nodes().contains { $0.id == "fst.compete.error" } }
        let boards = await fixture.transport.count(.boards)
        let rivals = await fixture.transport.count(.rivals)
        #expect(boards == fixture.scopes.count * 2 && rivals == fixture.scopes.count)
        await fixture.transport.fail(.rivals, false)
        await fixture.transport.hold(.rivals)
        fixture.page.viewDidDisappear()
        fixture.page.viewWillAppear()
        try await fixture.waitForReads(.rivals, rivals + fixture.scopes.count)
        #expect(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.count == 1)
        #expect(await fixture.transport.count(.boards) == boards)
        await fixture.transport.release(.rivals)
        try await fixture.waitForRows()
        #expect(await fixture.transport.count(.rivals) == rivals + fixture.scopes.count)
        #expect(await fixture.transport.count(.boards) == boards)
        #expect(!fixture.nodes().contains { $0.id == "fst.compete.error" })
    }

    @Test func settledBoardFailureRetriesOnReturnWithoutRepeatingSuccessfulRivals() async throws {
        let fixture = try await AKCompetitionFixture(failed: [.boards])
        defer { fixture.close() }
        try await akJourneyAwait { fixture.page.needsReloadOnReturn() && fixture.nodes().contains { $0.id == "fst.status.retry" } }
        let boards = await fixture.transport.count(.boards)
        let rivals = await fixture.transport.count(.rivals)
        #expect(boards == fixture.scopes.count && rivals == fixture.scopes.count)
        await fixture.transport.fail(.boards, false)
        await fixture.transport.hold(.boards)
        fixture.page.viewDidDisappear()
        fixture.page.viewWillAppear()
        try await fixture.waitForReads(.boards, boards + fixture.scopes.count)
        #expect(akCompetitionSpinners(fixture.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.count == 1)
        #expect(await fixture.transport.count(.rivals) == rivals)
        await fixture.transport.release(.boards)
        try await fixture.waitForRows()
        #expect(await fixture.transport.count(.boards) == boards + fixture.scopes.count * 2)
        #expect(await fixture.transport.count(.rivals) == rivals)
        #expect(!fixture.nodes().contains { $0.id == "fst.status.retry" })
    }

    @Test func nativeCompeteSongsFitAllRealRowsAtTheMeasuredPaddedWidth() async throws {
        let fixture = try await AKCompetitionFixture(size: CGSize(width: 640, height: 7600))
        defer { fixture.close() }
        try await fixture.waitForRows()
        let lead = RankingScope.instrument(.lead)
        let combo = try #require(fixture.scopes.first { if case .combo = $0 { return $0.instruments.contains(.lead) }; return false })
        let boardReads = await fixture.transport.count(.boards)
        let rivalReads = await fixture.transport.count(.rivals)
        for width: CGFloat in [640, 340, 260, 400, 340, 640] {
            fixture.resize(width)
            let section = fixture.page.table.bounds.width
            #expect(abs(section - width) <= 2)
            let available = RankingSongsFit.rowWidth(section: section, rowInset: AKCompeteController.rankingRowInset, columns: 1)
            #expect(available == max(1, section - 28))
            for scope in [lead, combo] {
                let row = try fixture.control(fixture.rank(scope, "fixture-player-1"))
                let stack = try #require(row.subviews.compactMap { $0 as? NSStackView }.first)
                let frame = stack.convert(stack.bounds, to: row)
                #expect(abs(frame.minX - 14) <= 0.5 && abs(row.bounds.maxX - frame.maxX - 14) <= 0.5)
                #expect(abs(frame.width - available) <= 0.5)
                let shown = try akCompetitionVisibleSongs(fixture, scope, "fixture-player-1")
                if width == 640 { #expect(shown) }
                if width == 260 { #expect(!shown) }
                try akCompetitionSongRows(fixture, scope, visible: shown)
            }
        }
        #expect(await fixture.transport.count(.boards) == boardReads)
        #expect(await fixture.transport.count(.rivals) == rivalReads)
    }

    @Test func nativeCompeteSongsFitFindsOneBoundaryWithoutReloadingOrRereadingOnScroll() async throws {
        let fixture = try await AKCompetitionFixture(size: CGSize(width: 640, height: 7600))
        defer { fixture.close() }
        try await fixture.waitForRows()
        let scope = RankingScope.instrument(.lead)
        let boardReads = await fixture.transport.count(.boards)
        let rivalReads = await fixture.transport.count(.rivals)
        var narrow: CGFloat = 260
        var wide: CGFloat = 640
        fixture.resize(narrow)
        #expect(try !akCompetitionVisibleSongs(fixture, scope, "fixture-player-1"))
        fixture.resize(wide)
        #expect(try akCompetitionVisibleSongs(fixture, scope, "fixture-player-1"))
        while wide - narrow > 1 {
            let middle = floor((narrow + wide) / 2)
            fixture.resize(middle)
            if try akCompetitionVisibleSongs(fixture, scope, "fixture-player-1") { wide = middle }
            else { narrow = middle }
        }
        for width in [narrow, wide, narrow, wide] {
            fixture.resize(width)
            try akCompetitionSongRows(fixture, scope, visible: width == wide)
            let measured = fixture.page.table.bounds.width
            #expect(RankingSongsFit.rowWidth(section: measured, rowInset: AKCompeteController.rankingRowInset, columns: 1) == measured - 28)
        }
        let scroll = fixture.page.scroll
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 180))
        scroll.reflectScrolledClipView(scroll.contentView)
        fixture.page.view.layoutSubtreeIfNeeded()
        #expect(scroll.contentView.bounds.minY > 0)
        #expect(try akCompetitionVisibleSongs(fixture, scope, "fixture-player-1"))
        #expect(await fixture.transport.count(.boards) == boardReads)
        #expect(await fixture.transport.count(.rivals) == rivalReads)
    }

    @Test func nativeCardsKeepComboOrderNamesFullTargetsAndRivalsActions() async throws {
        let fixture = try await AKCompetitionFixture()
        defer { fixture.close() }
        try await fixture.waitForRows()
        try expectBoardAndRivalOrder(fixture)
        let lead = RankingScope.instrument(.lead)
        let combo = try #require(fixture.scopes.first { if case .combo = $0 { return $0.instruments.contains(.lead) }; return false })
        let nodes = fixture.nodes()
        #expect(nodes.contains { $0.role == "AXHeading" && $0.name == combo.label })
        #expect(nodes.contains { $0.role == "AXHeading" && $0.name == "\(combo.label) Rivals" })
        let comboAction = try akCompetitionIndex(nodes, fixture.board(combo))
        let comboRivals = try akCompetitionHeading(nodes, "\(combo.label) Rivals")
        let comboRivalAction = try akCompetitionIndex(nodes, fixture.rival(combo))
        let leadRivals = try akCompetitionHeading(nodes, "Lead Rivals")
        #expect(comboAction < comboRivals && comboRivals < comboRivalAction && comboRivalAction < leadRivals)
        for instrument in combo.instruments {
            let heading = try akCompetitionHeading(nodes, instrument.label)
            #expect(comboAction < heading)
        }
        #expect(nodes.filter { $0.id == fixture.board(combo) }.map(\.name) == ["View Full Leaderboard, \(combo.label)"])
        #expect(nodes.filter { $0.id == fixture.rival(combo) }.map(\.name) == ["View All Rivals, \(combo.label)"])
        #expect(nodes.filter { $0.id == fixture.board(lead) }.map(\.name) == ["View Full Leaderboard, Lead"])
        #expect(nodes.filter { $0.id == fixture.rival(lead) }.map(\.name) == ["View All Rivals, Lead"])
        let comboFrame = try fixture.frame(fixture.board(combo))
        let leadFrame = try fixture.frame(fixture.board(lead))
        let rivalsFrame = try fixture.frame(fixture.rival(lead))
        #expect(comboFrame.height >= 44 && leadFrame.height >= 44 && rivalsFrame.height >= 44)
        #expect(abs(comboFrame.width - leadFrame.width) <= 0.5 && abs(comboFrame.minX - leadFrame.minX) <= 0.5)
        #expect(abs(comboFrame.height - leadFrame.height) <= 0.5)
        #expect(abs(rivalsFrame.width - leadFrame.width) <= 0.5 && abs(rivalsFrame.minX - leadFrame.minX) <= 0.5)
        #expect(abs(rivalsFrame.height - leadFrame.height) <= 0.5)
        #expect(!nodes.filter { $0.id == fixture.rival(lead) || $0.id == fixture.board(lead) }.contains { $0.selected || $0.role != "AXButton" })
        #expect(!nodes.contains { $0.name.localizedCaseInsensitiveContains("overview") || $0.id.localizedCaseInsensitiveContains("overview") })
        #expect(!nodes.contains { $0.name == "View All Leaderboards" })
        #expect(akJourneyNamedControls(nodes).isEmpty)

        let comboButton = try fixture.control(fixture.board(combo))
        #expect(comboButton.accessibilityPerformPress())
        let leadButton = try fixture.control(fixture.board(lead))
        #expect(leadButton.accessibilityPerformPress())
        let rivalButton = try fixture.control(fixture.rival(lead))
        #expect(rivalButton.accessibilityPerformPress())
        let value = try akCompetitionCombo(combo)
        #expect(fixture.navigator.pushed == [
            .fullComboRankings(combo: value, rankBy: "totalscore"),
            .fullRankings(instrument: .lead, rankBy: "totalscore"),
            .allRivals(scope: .song(instruments: ["Solo_Guitar"])),
        ])
        let drums = try fixture.control(fixture.board(.instrument(.drums)))
        #expect(drums.accessibilityPerformPress())
        #expect(fixture.navigator.pushed.last == .fullRankings(instrument: .drums, rankBy: "totalscore"))
        let comboRivalsButton = try fixture.control(fixture.rival(combo))
        #expect(comboRivalsButton.accessibilityPerformPress())
        #expect(fixture.navigator.pushed.last == .allRivals(scope: .combo(token: value.comboId, instruments: value.instruments.map(\.rawValue))))
        let table = fixture.page.table
        try #require(fixture.window.makeFirstResponder(table))
        for (control, destination) in [(leadButton, AppRoute.fullRankings(instrument: .lead, rankBy: "totalscore")),
                                       (rivalButton, .allRivals(scope: .song(instruments: ["Solo_Guitar"])))] {
            let index = table.row(for: control)
            try #require(index > 0)
            table.selectRowIndexes(IndexSet(integer: index - 1), byExtendingSelection: false)
            let count = fixture.navigator.pushed.count
            try akChromeKey(fixture.window, "down")
            try #require(table.selectedRow == index)
            #expect(control.isAccessibilitySelected() && fixture.navigator.pushed.count == count)
            try akChromeKey(fixture.window, "return")
            #expect(fixture.navigator.pushed.count == count + 1 && fixture.navigator.pushed.last == destination)
        }
    }

    @Test func comboFullRankingsHostsAComboHeadingBeforeItsNativeRows() async throws {
        let fixture = try await AKCompetitionFixture()
        defer { fixture.close() }
        try await fixture.waitForRows()
        let combo = try #require(fixture.scopes.first { if case .combo = $0 { return $0.instruments.contains(.lead) }; return false })
        let button = try fixture.control(fixture.board(combo))
        #expect(button.accessibilityPerformPress())
        let route = try #require(fixture.navigator.pushed.first)
        let board = try #require(AKLeaderboardsRoutes.make(route, context: fixture.navigator.context) as? AKFullRankingsViewController)
        let window = akJourneyWindow(board, size: CGSize(width: 640, height: 800))
        defer { window.close() }
        try await akJourneyAwait { !board.table.rows.isEmpty && akJourneyAX(board.view).contains { $0.id == "fst.rankings.row.fixture-player-1" } }
        let nodes = akJourneyAX(board.view)
        let heading = try akCompetitionIndex(nodes, "fst.full-rankings.title")
        let row = try akCompetitionIndex(nodes, "fst.rankings.row.fixture-player-1")
        #expect(nodes[heading].role == "AXHeading" && nodes[heading].name == "\(combo.label) Rankings")
        #expect(heading < row && board.pageMenus.instrument == nil)
        #expect(!nodes.contains { $0.id == "fst.full-rankings.instrument-menu" })
        #expect(akJourneyNamedControls(nodes).isEmpty)
    }

    @Test(arguments: [CGFloat(1), 1.75], [(false, false), (true, false), (false, true)])
    func nativeSpotlightOpensItsBoardAndTopRowsKeepTheirProfiles(scale: CGFloat, motion: (Bool, Bool)) async throws {
        let suite = "fst.tests.ak-competition.motion.\(UUID().uuidString)"
        let settings = try #require(UserDefaults(suiteName: suite))
        defer { settings.removePersistentDomain(forName: suite) }
        settings.set(motion.1, forKey: "fst.accessibility.reduceMotion")
        let inputs = AKLayout.DisplayInputs(defaults: settings)
        inputs.reduceMotion = motion.0
        let fixture = try await AKLayout.$displayInputs.withValue(inputs) {
            try await AKCompetitionFixture(stacked: true)
        }
        defer { fixture.close() }
        let chartKeys = ["showLead", "showBass", "showDrums", "showVocals", "showProLead", "showProBass",
                         "showKaraoke", "showProCymbals", "showProDrums"]
        for (index, instrument) in Instrument.allCases.enumerated() {
            settings.set(fixture.scopes.flatMap(\.instruments).contains(instrument), forKey: "fst.settings.\(chartKeys[index])")
        }
        fixture.page.settings = settings
        let stack = try #require(fixture.stack)
        #expect(stack.reflow.reduceMotion() == (motion.0 || motion.1))
        fixture.page.textScale = scale
        try await fixture.waitForRows()
        let lead = RankingScope.instrument(.lead)
        let combo = try #require(fixture.scopes.first { if case .combo = $0 { return $0.instruments.contains(.lead) }; return false })
        let scopes = [lead, .instrument(.bass), combo]
        let all = fixture.nodes()
        #expect(all.filter { $0.name.contains("Jump to your position") }.map(\.id) == fixture.scopes.map { fixture.spotlight($0) })
        #expect(!all.contains { $0.id.hasPrefix("fst.rankings.footer-row.") })
        #expect(!all.contains { $0.id.hasPrefix("fst.compete.ranking.") && $0.id.hasSuffix(".fixture-riv-ranked") })
        #expect(!all.contains { ["chevron.forward", "Forward"].contains($0.name) })
        for scope in scopes {
            let nodes = fixture.nodes()
            let heading = try akCompetitionHeading(nodes, scope.label)
            let lastTop = try akCompetitionIndex(nodes, fixture.rank(scope, "fixture-rank-3"))
            let spotlight = try akCompetitionIndex(nodes, fixture.spotlight(scope))
            let board = try akCompetitionIndex(nodes, fixture.board(scope))
            #expect(heading < lastTop && lastTop + 1 == spotlight && spotlight + 1 == board)
            #expect(nodes[(heading + 1)..<spotlight].map(\.id) == akCompetitionTopAccounts.map { fixture.rank(scope, $0) })
            #expect(nodes[(heading + 1)..<spotlight].allSatisfy { $0.role == "AXButton" && !$0.name.contains("Your rank") && !$0.name.contains("Jump") })
            #expect(nodes[spotlight].name == "Your rank, 45th. Jump to your position.")
            #expect(nodes[spotlight].role == "AXButton" && nodes[board].role == "AXButton")
            let frame = try fixture.frame(fixture.spotlight(scope))
            let top = try fixture.frame(fixture.rank(scope, "fixture-rank-3"))
            let action = try fixture.frame(fixture.board(scope))
            let listFrame = try fixture.listFrame(fixture.spotlight(scope))
            let listAction = try fixture.listFrame(fixture.board(scope))
            #expect(frame.height >= 44 && frame.minY >= top.maxY - 1 && frame.maxY <= action.minY + 1)
            #expect(abs(frame.minX - top.minX) <= 1 && abs(frame.width - top.width) <= 1)
            #expect(abs(listFrame.minX - listAction.minX) <= 1 && abs(listFrame.width - listAction.width) <= 1)
            #expect(abs(frame.width - action.width) <= 2)
            let control = try fixture.control(fixture.spotlight(scope))
            let contents = akJourneyAX(control).filter(\.isElement)
            #expect(contents.map(\.id) == [fixture.spotlight(scope)])
            #expect(!contents.contains { ["chevron.forward", "Forward"].contains($0.name) })
            #expect(settings.bool(forKey: "fst.accessibility.reduceMotion") == motion.1)
            #expect(control.alphaValue == 1 && (control.layer?.opacity ?? 1) == 1)
            #expect(control.layer?.animationKeys()?.isEmpty ?? true)
            #expect(control.layer?.animation(forKey: AKNativeEntrance.key) == nil)
            #expect(control.accessibilityPerformPress())
        }
        let top = try fixture.control(fixture.rank(lead, "fixture-player-2"))
        #expect(top.accessibilityPerformPress())
        let value = try akCompetitionCombo(combo)
        #expect(fixture.navigator.pushed == [
            .fullRankings(instrument: .lead, rankBy: "totalscore", page: 2, focusSelected: true),
            .fullRankings(instrument: .bass, rankBy: "totalscore", page: 2, focusSelected: true),
            .fullComboRankings(combo: value, rankBy: "totalscore", page: 2, focusSelected: true),
            .player(accountId: "fixture-player-2", displayName: "Fixture Player 2"),
        ])
    }

    @Test func nativeRivalsFailureAndEmptyKeepTheLoadedLeaderboard() async throws {
        let failed = try await AKCompetitionFixture(failed: [.rivals])
        defer { failed.close() }
        try await akJourneyAwait {
            akCompetitionText(failed.page.view).contains("Scores are updating")
                && failed.nodes().contains { $0.id == "fst.compete.leaderboard-card.Solo_Guitar.view-all" }
        }
        #expect(failed.nodes().contains { $0.id == "fst.compete.ranking.Solo_Guitar.fixture-player-1" })
        #expect(akCompetitionSpinners(failed.page.view).filter { !$0.isHiddenOrHasHiddenAncestor }.isEmpty)
        #expect(!failed.nodes().contains { $0.id == "fst.compete.rivals.Solo_Guitar.view-all" })

        let empty = try await AKCompetitionFixture(account: "fixture-riv-empty")
        defer { empty.close() }
        try await akJourneyAwait {
            akCompetitionText(empty.page.view).contains("No rivals found for Lead yet.")
                && empty.nodes().contains { $0.id == "fst.compete.leaderboard-card.Solo_Guitar.view-all" }
        }
        #expect(empty.nodes().contains { $0.id == "fst.compete.ranking.Solo_Guitar.fixture-player-1" })
        #expect(!empty.nodes().contains { $0.id == "fst.compete.rivals.Solo_Guitar.view-all" })
    }

    @Test(arguments: [640.0, 340.0])
    func nativeReturnKeepsRowsRivalsAndScrollWithoutAnotherBoardRead(_ width: CGFloat) async throws {
        let fixture = try await AKCompetitionFixture(size: CGSize(width: width, height: 1100))
        defer { fixture.close() }
        try await fixture.waitForRows()
        let reads = await fixture.transport.count(.boards)
        let rivals = await fixture.transport.count(.rivals)
        let scroll = fixture.page.scroll
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 180))
        scroll.reflectScrolledClipView(scroll.contentView)
        let before = fixture.nodes()
        #expect(akJourneyAX(fixture.page.view).contains { $0.id == "fst.compete.leaderboard-card.Solo_Guitar.view-all" })
        let offset = scroll.contentView.bounds.minY
        #expect(offset > 0)
        fixture.page.viewDidDisappear()
        fixture.page.viewWillAppear()
        await fixture.transport.hold(.boards)
        for _ in 0..<3 {
            fixture.page.view.layoutSubtreeIfNeeded()
            let after = fixture.nodes()
            #expect(after.map(\.id) == before.map(\.id) && after.map(\.name) == before.map(\.name))
            #expect(after.map(\.role) == before.map(\.role))
            #expect(scroll.contentView.bounds.minY == offset)
            #expect(!akCompetitionSpinners(fixture.page.view).contains { !$0.isHiddenOrHasHiddenAncestor })
            #expect(after.contains { $0.id == "fst.compete.leaderboard-card.Solo_Guitar.view-all" })
            #expect(after.contains { $0.id == "fst.compete.rivals.Solo_Guitar.view-all" })
        }
        #expect(await fixture.transport.count(.boards) == reads)
        #expect(await fixture.transport.count(.rivals) == rivals)
        await fixture.transport.release(.boards)
    }

    @Test(arguments: [CGFloat(640), 340], [CGFloat(1), 1.75])
    func nativeCompeteBackFromFullBoardRetainsTheStackAndNoReads(_ width: CGFloat, _ scale: CGFloat) async throws {
        let fixture = try await AKCompetitionFixture(size: CGSize(width: width, height: 1100), stacked: true)
        defer { fixture.close() }
        fixture.page.textScale = scale
        try await fixture.waitForRows()
        let stack = try #require(fixture.stack)
        fixture.navigator.context.model.navigation.select(.compete)
        let boardReads = await fixture.transport.count(.boards)
        let rivalReads = await fixture.transport.count(.rivals)
        let scroll = fixture.page.scroll
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 180))
        scroll.reflectScrolledClipView(scroll.contentView)
        let offset = scroll.contentView.bounds.minY
        let before = fixture.nodes()
        #expect(offset > 0)
        let button = try fixture.control(fixture.board(.instrument(.lead)))
        #expect(button.accessibilityPerformPress())
        let route = try #require(fixture.navigator.pushed.last)
        fixture.navigator.context.model.navigation.push(route)
        stack.apply(width: width)
        try await akJourneyAwait { stack.top !== fixture.page && fixture.page.view.superview == nil }
        fixture.navigator.context.model.navigation.goBack()
        stack.apply(width: width)
        try await akJourneyAwait { stack.top === fixture.page && !fixture.page.scroll.isHidden }
        #expect(fixture.page.scroll.contentView.bounds.minY == offset)
        #expect(fixture.nodes().map(\.id) == before.map(\.id))
        #expect(fixture.nodes().map(\.name) == before.map(\.name))
        #expect(fixture.page.view.alphaValue == 1 && fixture.page.view.layer?.animation(forKey: AKNativeEntrance.key) == nil)
        #expect(!akCompetitionSpinners(fixture.page.view).contains { !$0.isHiddenOrHasHiddenAncestor })
        #expect(await fixture.transport.count(.boards) == boardReads)
        #expect(await fixture.transport.count(.rivals) == rivalReads)
    }

    @Test func narrowedNativeSpotlightAndActionsStayFullWidthAndOrdered() async throws {
        let fixture = try await AKCompetitionFixture(size: CGSize(width: 340, height: 7600))
        defer { fixture.close() }
        try await fixture.waitForRows()
        let scope = RankingScope.instrument(.lead)
        let nodes = fixture.nodes()
        let first = try akCompetitionIndex(nodes, fixture.rank(scope, "fixture-player-1"))
        let last = try akCompetitionIndex(nodes, fixture.rank(scope, "fixture-rank-3"))
        let spotlight = try akCompetitionIndex(nodes, fixture.spotlight(scope))
        let action = try akCompetitionIndex(nodes, fixture.board(scope))
        #expect(first < last && last < spotlight && spotlight < action)
        let reference = try fixture.frame(fixture.board(scope))
        let listReference = try fixture.listFrame(fixture.board(scope))
        for id in [fixture.rank(scope, "fixture-player-1"), fixture.rank(scope, "fixture-player-2"),
                   fixture.rank(scope, "fixture-rank-3"), fixture.spotlight(scope)] {
            let frame = try fixture.frame(id)
            let listFrame = try fixture.listFrame(id)
            #expect(frame.height >= 44 && abs(frame.width - reference.width) <= 2)
            #expect(abs(frame.minX - reference.minX) <= 1 && frame.maxY <= reference.minY + 1)
            #expect(abs(listFrame.width - listReference.width) <= 1 && abs(listFrame.minX - listReference.minX) <= 1)
        }
        let rivals = try fixture.frame(fixture.rival(scope))
        #expect(rivals.height >= 44 && abs(rivals.width - reference.width) <= 1)
        #expect(abs(rivals.minX - reference.minX) <= 1)
        let rivalAction = try akCompetitionIndex(nodes, fixture.rival(scope))
        let rivalHeading = try akCompetitionHeading(nodes, "Lead Rivals")
        #expect(rivalHeading < rivalAction && nodes[rivalAction].role == "AXButton")
        #expect(nodes[rivalAction].name == "View All Rivals, Lead")
    }

    @Test(arguments: [(0, 640.0, CGFloat(1)), (1, 640.0, 1), (0, 340.0, 1), (1, 340.0, 1),
                      (0, 640.0, 1.75), (1, 640.0, 1.75), (0, 340.0, 1.75), (1, 340.0, 1.75)])
    func rivalsHubReturnKeepsBothNativeTabsAndTheirReads(_ tab: Int, _ width: CGFloat, _ scale: CGFloat) async throws {
        _ = NSApplication.shared
        nativeHostedEnableAccessibility()
        let origin = try await RivalsMockService.shared.baseURL()
        let transport = AKCompetitionTransport()
        let client = try FestivalAPI(baseURL: origin, transport: transport)
        let identity = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-riv-ranked", displayName: "Fixture Viewer"))
        let session = FestivalSession(factory: { client }, debugSelectedPlayer: identity)
        let navigator = AKCompetitionNavigator(session, section: .rivals)
        let hub = AKRivalsController(context: navigator.context)
        hub.textScale = scale
        let window = akJourneyWindow(hub, size: CGSize(width: width, height: 1100))
        defer { window.close() }
        try await akJourneyAwait { akCompetitionHubReady(hub, tab: 0) }
        if tab == 1 {
            let control = try #require(nativeHostedAccessibilityElement("fst.rivals.tab", in: hub.view) as? NSSegmentedControl)
            control.selectedSegment = 1
            #expect(control.sendAction(control.action, to: control.target))
            var budget = NativeHostedPollBudget(.seconds(12))
            while await !transport.has("/api/player/fixture-riv-ranked/leaderboard-rivals/Solo_Guitar"), !budget.isExhausted {
                try await budget.sleep(for: .milliseconds(40))
            }
            #expect(await transport.has("/api/player/fixture-riv-ranked/leaderboard-rivals/Solo_Guitar"))
            try await akJourneyAwait { akCompetitionHubReady(hub, tab: 1) }
        }
        let reads = await transport.count(.rivals)
        hub.scroll.contentView.scroll(to: NSPoint(x: 0, y: 160))
        hub.scroll.reflectScrolledClipView(hub.scroll.contentView)
        let before = akCompetitionListNodes(hub)
        let reachableBefore = akJourneyAX(hub.view, includeSubviews: false).filter {
            $0.isElement && ($0.id.hasPrefix("fst.rivals.row.") || $0.id.hasSuffix(".view-all"))
        }
        try #require(!reachableBefore.isEmpty)
        let offset = hub.scroll.contentView.bounds.minY
        #expect(offset > 0)
        #expect(akJourneyAX(hub.view).contains { $0.id == "fst.rivals.tab" && $0.role == "AXTabGroup" })
        let control = try #require(nativeHostedAccessibilityElement("fst.rivals.tab", in: hub.view) as? NSSegmentedControl)
        #expect(control.accessibilityValue() as? String == (tab == 0 ? "Song" : "Leaderboard"))
        #expect(control.selectedSegment == tab)
        hub.viewDidDisappear()
        hub.viewWillAppear()
        for _ in 0..<3 {
            hub.view.layoutSubtreeIfNeeded()
            let after = akCompetitionListNodes(hub)
            #expect(after.map(\.id) == before.map(\.id) && after.map(\.name) == before.map(\.name))
            #expect(after.map(\.role) == before.map(\.role))
            let reachableAfter = akJourneyAX(hub.view, includeSubviews: false).filter {
                $0.isElement && ($0.id.hasPrefix("fst.rivals.row.") || $0.id.hasSuffix(".view-all"))
            }
            #expect(reachableAfter.map(\.id) == reachableBefore.map(\.id))
            #expect(reachableAfter.map(\.name) == reachableBefore.map(\.name))
            #expect(reachableAfter.map(\.role) == reachableBefore.map(\.role))
            #expect(after.contains { $0.id == "fst.rivals.Solo_Guitar.view-all" && $0.role == "AXButton" })
            #expect(!after.contains { $0.name.hasPrefix("Loading") })
            #expect(hub.scroll.contentView.bounds.minY == offset)
            #expect(control.accessibilityValue() as? String == (tab == 0 ? "Song" : "Leaderboard"))
            #expect(control.selectedSegment == tab)
        }
        let buttons = (0..<hub.table.numberOfRows).compactMap { row in
            hub.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKViewAllButton
        }.filter { $0.accessibilityIdentifier().hasPrefix("fst.rivals.") }
        #expect(buttons.count >= (tab == 0 ? 4 : 2))
        #expect(buttons.allSatisfy { $0.bounds.height >= 44 && $0.bounds.width >= 44 })
        #expect(await transport.count(.rivals) == reads)
    }

    private func expectBoardAndRivalOrder(_ fixture: AKCompetitionFixture) throws {
        let nodes = fixture.nodes()
        let leaderboards = try akCompetitionHeading(nodes, "Leaderboards")
        let rivals = try akCompetitionHeading(nodes, "Rivals")
        #expect(leaderboards < rivals)
        let first = try #require(fixture.scopes.first)
        let firstHeading = try akCompetitionHeading(nodes, first.label)
        #expect(firstHeading == leaderboards + 1)
        #expect(!nodes.contains { $0.name.localizedCaseInsensitiveContains("overview") || $0.id.localizedCaseInsensitiveContains("overview") })
        #expect(!nodes.contains { $0.name == "View All Leaderboards" })
        var last = leaderboards
        for scope in fixture.scopes {
            let heading = try akCompetitionHeading(nodes, scope.label)
            let action = try akCompetitionIndex(nodes, fixture.board(scope))
            let spotlight = try akCompetitionIndex(nodes, fixture.spotlight(scope))
            let rankingIDs = akCompetitionTopAccounts.map { fixture.rank(scope, $0) } + [fixture.spotlight(scope)]
            let card = Array(nodes[(heading + 1)..<action])
            #expect(last + 1 == heading && spotlight + 1 == action)
            #expect(card.map(\.id) == rankingIDs, "\(scope): \(card)")
            #expect(card.allSatisfy { $0.role == "AXButton" && !$0.name.isEmpty })
            for (index, account) in akCompetitionTopAccounts.enumerated() {
                let id = fixture.rank(scope, account)
                let row = try akCompetitionIndex(nodes, id)
                #expect(nodes[row].role == "AXButton" && nodes[row].name.hasPrefix("\(index + 1), Fixture "))
                if index > 0 {
                    let previous = try fixture.frame(fixture.rank(scope, akCompetitionTopAccounts[index - 1]))
                    let current = try fixture.frame(id)
                    #expect(previous.maxY <= current.minY + 1, "\(scope): \(previous) \(current)")
                }
            }
            let final = try fixture.frame(fixture.rank(scope, "fixture-rank-3"))
            let own = try fixture.frame(fixture.spotlight(scope))
            let target = try fixture.frame(fixture.board(scope))
            #expect(final.maxY <= own.minY + 1 && own.maxY <= target.minY + 1)
            #expect(target.width >= 44 && target.height >= 44)
            #expect(nodes[action].role == "AXButton" && nodes[action].name == "View Full Leaderboard, \(scope.label)")
            last = action
        }
        #expect(last + 1 == rivals)
        let buttons = nodes[(leaderboards + 1)..<rivals].filter { ["AXButton", "AXLink"].contains($0.role) }
        let expected = fixture.scopes.flatMap { scope in
            akCompetitionTopAccounts.map { fixture.rank(scope, $0) } + [fixture.spotlight(scope), fixture.board(scope)]
        }
        #expect(buttons.map(\.id) == expected)
        #expect(akJourneyNamedControls(nodes).isEmpty)
        let lead = RankingScope.instrument(.lead)
        let rivalHeading = try akCompetitionHeading(nodes, "Lead Rivals")
        let rivalAction = try akCompetitionIndex(nodes, fixture.rival(lead))
        #expect(rivals < rivalHeading && rivalHeading < rivalAction)
        try #require(rivalHeading < rivalAction)
        #expect(nodes[(rivalHeading + 1)..<rivalAction].contains { $0.id.hasPrefix("fst.rivals.row.") })
        #expect(nodes[(rivalHeading + 1)..<rivalAction].contains { $0.name.contains("Fixture Rival Golf") })

        let targets = Set(expected + fixture.scopes.map { fixture.rival($0) }
                          + nodes.filter { $0.role == "AXHeading" }.map(\.id))
        let expectedIDs = nodes.filter { targets.contains($0.id) }.map(\.id)
        let offset = fixture.page.scroll.contentView.bounds.origin
        defer {
            fixture.page.scroll.contentView.scroll(to: offset)
            fixture.page.scroll.reflectScrolledClipView(fixture.page.scroll.contentView)
        }
        for id in expectedIDs {
            let row = try #require((0..<fixture.page.table.numberOfRows).first {
                fixture.page.table.view(atColumn: 0, row: $0, makeIfNecessary: true)?.accessibilityIdentifier() == id
            }, "Missing table row \(id)")
            fixture.page.table.scrollRowToVisible(row)
            fixture.page.view.layoutSubtreeIfNeeded()
            let reachable = akJourneyAX(fixture.page.view, includeSubviews: false).filter(\.isElement)
            let role = try #require(nodes.first { $0.id == id }?.role)
            #expect(reachable.contains { $0.id == id && $0.role == role }, "Unreachable \(id)")
            let visible = reachable.filter { expectedIDs.contains($0.id) }.map(\.id)
            let positions = visible.compactMap { expectedIDs.firstIndex(of: $0) }
            #expect(positions.count == visible.count && positions == positions.sorted())
        }
    }
}
#endif
