#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
import FestivalDesign
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Native rankings tests

private actor AKLeaderboardsTransport: HTTPTransport {
    private struct Gate {
        var released = false
        var continuation: CheckedContinuation<Void, Never>?
    }

    private let populated: Bool
    private var failures: Set<String> = []
    private var failedRequests: [String: Set<Int>] = [:]
    private var gates: [String: [Int: Gate]] = [:]
    private var requests: [String: Int] = [:]
    private var metrics: [String: [String]] = [:]
    private var cancellations: [String: [Int: Bool]] = [:]

    init(populated: Bool = false) { self.populated = populated }

    func fail(_ path: String) { failures.insert(path) }
    func fail(_ path: String, at request: Int) { failedRequests[path, default: []].insert(request) }
    func recover(_ path: String) { failures.remove(path) }
    func hold(_ path: String, at request: Int) { gates[path, default: [:]][request] = Gate() }
    func release(_ path: String, at request: Int) {
        guard var gate = gates[path]?[request] else { return }
        gate.released = true
        gate.continuation?.resume()
        gate.continuation = nil
        gates[path]?[request] = gate
    }
    func count(_ path: String) -> Int { requests[path, default: 0] }
    func rankBy(_ path: String) -> [String] { metrics[path, default: []] }
    func cancelled(_ path: String, at request: Int) -> Bool? { cancellations[path]?[request] }

    private func account(_ id: String, _ name: String, rank: Int) -> String {
        #"{"accountId":"\#(id)","displayName":"\#(name)","songsPlayed":4,"totalChartedSongs":8,"coverage":0.5,"rawSkillRating":0.1,"adjustedSkillRating":0.1,"adjustedSkillRank":\#(rank),"weightedRating":0.1,"weightedRank":\#(rank),"fcRate":0.5,"fcRateRank":\#(rank),"totalScore":120000,"totalScoreRank":\#(rank),"maxScorePercent":0.5,"maxScorePercentRank":\#(rank),"avgAccuracy":0.5,"fullComboCount":4,"avgStars":4,"bestRank":\#(rank),"avgRank":\#(rank)}"#
    }

    private func band(_ type: String) -> String {
        #"{"bandId":"fixture-band-\#(type)","teamKey":"fixture-team-\#(type)","teamMembers":[{"accountId":"fixture-member-1","displayName":"Fixture Member 1"},{"accountId":"fixture-member-2","displayName":"Fixture Member 2"}],"songsPlayed":4,"totalChartedSongs":8,"coverage":0.5,"rawSkillRating":0.1,"adjustedSkillRating":0.1,"adjustedSkillRank":1,"weightedRating":0.1,"weightedRank":1,"fcRate":0.5,"fcRateRank":1,"totalScore":120000,"totalScoreRank":1,"avgAccuracy":0.5,"fullComboCount":4,"avgStars":4,"bestRank":1,"avgRank":1}"#
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        if url.path == "/api/publication" {
            return HTTPResult(status: 200, data: Data(#"{"contractVersion":1,"publicationId":11,"publishedScrapeId":46,"readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}"#.utf8))
        }
        guard request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "11" else { throw FestivalAPIError.invalidPublication }
        let path = url.path
        let occurrence = requests[path, default: 0] + 1
        requests[path] = occurrence
        let parts = url.pathComponents
        let query = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        if let metric = query["rankBy"] { metrics[path, default: []].append(metric) }
        if let gate = gates[path]?[occurrence], !gate.released {
            await withCheckedContinuation { gates[path]?[occurrence]?.continuation = $0 }
        }
        cancellations[path, default: [:]][occurrence] = Task.isCancelled
        if failures.contains(path) || failedRequests[path]?.contains(occurrence) == true {
            return HTTPResult(status: 503, data: Data(#"{"status":"fixture_failure"}"#.utf8))
        }
        let page = Int(query["page"] ?? "1") ?? 1
        let size = Int(query["pageSize"] ?? "25") ?? 25
        let data: String
        if parts.count == 5, parts[2] == "rankings", parts[3] == "bands" {
            let entries = populated ? "[\(band(parts[4]))]" : "[]"
            data = #"{"bandType":"\#(parts[4])","rankBy":"\#(query["rankBy"] ?? "totalscore")","page":\#(page),"pageSize":\#(size),"totalTeams":51,"entries":\#(entries)}"#
        } else if parts.count == 4, parts[2] == "rankings" {
            let entries = populated ? "[\(account("fixture-board-\(parts[3])", "Fixture \(parts[3])", rank: 1))]" : "[]"
            data = #"{"instrument":"\#(parts[3])","rankBy":"\#(query["rankBy"] ?? "totalscore")","page":\#(page),"pageSize":\#(size),"totalAccounts":51,"entries":\#(entries)}"#
        } else if parts.count == 5, parts[2] == "rankings", populated {
            let spotlight = account(parts[4], "Fixture Player 1", rank: 42)
            data = #"{"instrument":"\#(parts[3])","totalRankedAccounts":51,\#(spotlight.dropFirst())"#
        } else if parts.count == 5, parts[2] == "rankings" {
            throw FestivalAPIError.httpStatus(404)
        } else if parts.contains("history") {
            data = #"{"accountId":"fixture-player-1","count":0,"history":[]}"#
        } else if parts.contains("leaderboard") {
            data = #"{"songId":"fixture-pulse","instrument":"Solo_Guitar","count":0,"totalEntries":0,"entries":[]}"#
        } else {
            throw FestivalAPIError.httpStatus(404)
        }
        return HTTPResult(status: 200, data: Data(data.utf8), headers: ["X-FST-Publication-Id": "11"])
    }
}

@MainActor
private func akLeaderboardsContext(
    transport: AKLeaderboardsTransport = AKLeaderboardsTransport(), player: Bool = false,
    navigator: (any AKNavigating)? = nil, instruments: Set<Instrument> = Set(Instrument.allCases)
) throws -> AKContext {
    let origin = try #require(URL(string: "http://127.0.0.1:48123"))
    let client = try FestivalAPI(baseURL: origin, transport: transport)
    let identity = try player ? SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1")) : nil
    let session = FestivalSession(factory: { client }, debugSelectedPlayer: identity)
    return AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator,
                     section: .leaderboards, visibleInstruments: instruments)
}

@MainActor
private func akLeaderboardWait(_ condition: @MainActor () -> Bool) async throws {
    var budget = NativeHostedPollBudget(.seconds(5))
    while !condition(), !budget.isExhausted { try await budget.sleep(for: .milliseconds(30)) }
    #expect(condition())
}

@MainActor
private func akLeaderboardRequests(_ transport: AKLeaderboardsTransport, _ path: String, atLeast count: Int) async throws {
    var budget = NativeHostedPollBudget(.seconds(5))
    while await transport.count(path) < count, !budget.isExhausted { try await budget.sleep(for: .milliseconds(30)) }
    #expect(await transport.count(path) >= count, Comment(rawValue: path))
}

@MainActor
private func akLeaderboardCancelled(_ transport: AKLeaderboardsTransport, _ path: String, at request: Int) async throws {
    var budget = NativeHostedPollBudget(.seconds(5))
    while await transport.cancelled(path, at: request) == nil, !budget.isExhausted { try await budget.sleep(for: .milliseconds(30)) }
    #expect(await transport.cancelled(path, at: request) == true, Comment(rawValue: path))
}

@MainActor
private func akLeaderboardCard(_ root: NSView, _ instrument: Instrument) -> NSView? {
    qzNativeControl("fst.leaderboards.card.\(instrument.rawValue)", in: root)
}

@MainActor
private func akLeaderboardCard(_ root: NSView, _ band: BandType) -> NSView? {
    qzNativeControl("fst.leaderboards.band-card.\(band.rawValue)", in: root)
}

@MainActor
private func akLeaderboardTable(_ card: NSView, _ instrument: Instrument) -> AKRankingTable? {
    qzNativeControl("fst.leaderboards.instrument:\(instrument.rawValue).rows", in: card) as? AKRankingTable
}

@MainActor
private func akLeaderboardTable(_ card: NSView, _ band: BandType) -> AKRankingTable? {
    qzNativeControl("fst.leaderboards.band:\(band.rawValue).rows", in: card) as? AKRankingTable
}

@MainActor
private func akLeaderboardRetry(_ card: NSView) -> NSButton? {
    qzNativeControl("fst.status.retry", in: card) as? NSButton
}

@MainActor
private func akLeaderboardKey(_ window: NSWindow, _ key: UInt16) throws {
    let characters: String
    switch key {
    case 36: characters = "\r"
    case 53: characters = "\u{1b}"
    case 115: characters = String(UnicodeScalar(UInt16(NSHomeFunctionKey))!)
    case 119: characters = String(UnicodeScalar(UInt16(NSEndFunctionKey))!)
    case 125: characters = String(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!)
    case 126: characters = String(UnicodeScalar(UInt16(NSUpArrowFunctionKey))!)
    default: characters = ""
    }
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = try #require(NSEvent.keyEvent(with: type, location: .zero,
            modifierFlags: [115, 119, 125, 126].contains(key) ? [.function, .numericPad] : [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: key))
        window.sendEvent(event)
    }
}

@MainActor
@Test func akLeaderboardsRoutesOwnAllNativeVariants() throws {
    let context = try akLeaderboardsContext()
    let song = try spotlightFixtureSong()
    let combo = try #require(RankingCombo(instruments: [.lead, .bass]))
    let routes: [AppRoute] = [
        .leaderboards, .fullRankings(instrument: .lead, rankBy: "totalscore"), .fullComboRankings(combo: combo, rankBy: "totalscore"),
        .bandRankings(bandType: BandType.duets.rawValue), .songLeaderboard(song, .lead, 1), .songBandLeaderboard(song, bandType: BandType.duets.rawValue),
        .playerHistory(song, .lead),
    ]
    for route in routes { #expect(AKLeaderboardsRoutes.make(route, context: context) is AKPageController) }
    #expect(AKLeaderboardsRoutes.root(for: .leaderboards, context: context) is AKLeaderboardsViewController)
    #expect(AKLeaderboardsRoutes.root(for: .songs, context: context) == nil)
    #expect(AKLeaderboardsRoutes.make(.rivals, context: context) == nil)
}

@MainActor
@Test func akLeaderboardsTableSelectionAXAndStableIDs() throws {
    let table = AKRankingTable(identifier: "fst.full-rankings.rows", title: "Lead Rankings")
    var activated = 0
    let row = AKRankingRow(id: "player", rank: 2, name: "A Very Long Player Name", songs: "4 of 8 songs", value: "120,000", detail: nil, selected: true) { activated += 1 }
    table.setRows([row])
    table.selectedIndex = 0
    #expect(table.selectionCount == 1)
    table.activateSelection()
    #expect(activated == 1)
    table.setRows([row])
    #expect(table.selectedIndex == 0)
    let cell = try #require(table.tableView(table, viewFor: nil, row: 0))
    #expect(cell.accessibilityLabel() == "Your rank, 2nd, A Very Long Player Name, 4 of 8 songs, 120,000")
    #expect(cell.accessibilityRole() == .button)
    #expect(cell.accessibilityPerformPress())
    #expect(activated == 2)
    table.setRows([])
    #expect(table.selectionCount == 0)
}

@MainActor
@Test func akLeaderboardsReusedRowsClearAXStateAndKeepTheirCurrentIdentity() async throws {
    let table = AKRankingTable(identifier: "fst.full-rankings.rows", title: "Lead Rankings", reduceMotion: { true })
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 400))
    scroll.documentView = table
    table.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    let controller = NSViewController()
    controller.view = scroll
    let window = akJourneyWindow(controller, size: CGSize(width: 520, height: 400))
    defer { window.close() }
    var activations = 0
    table.setRows([AKRankingRow(id: "old", rank: 1, name: "Old Player", songs: nil, value: "10",
                                detail: nil, selected: false) { activations += 1 }])
    scroll.layoutSubtreeIfNeeded()
    let old = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
    table.selectedIndex = 0
    #expect(old.isAccessibilitySelected() && old.accessibilityPerformPress())
    #expect(activations == 1)
    table.setRows([AKRankingRow(id: "new", rank: 2, name: "New Player", songs: nil, value: "20",
                                detail: nil, selected: false, action: nil)])
    scroll.layoutSubtreeIfNeeded()
    try await akJourneyAwait {
        table.view(atColumn: 0, row: 0, makeIfNecessary: true)?.accessibilityIdentifier() == "fst.rankings.row.new"
    }
    let current = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
    #expect(current.accessibilityRole() == .staticText && current.isAccessibilityElement())
    #expect(!current.isAccessibilitySelected() && !current.accessibilityPerformPress())
    #expect(current.accessibilityLabel()?.contains("New Player") == true && current.accessibilityLabel()?.contains("Old Player") == false)
    #expect(activations == 1)
    if current === old {
        #expect(!old.isAccessibilitySelected() && old.accessibilityIdentifier() == "fst.rankings.row.new")
    }
}

@MainActor
@Test func akLeaderboardMetricsRemainReadableOnTheCurrentPlayerTint() throws {
    let table = AKRankingTable(identifier: "fst.full-rankings.rows", title: "Lead Rankings", reduceMotion: { true })
    table.setRows([AKRankingRow(id: "me", rank: 3, name: "Fixture Player", songs: "39 / 50",
                                value: "87,000,000", detail: "Top 1%", selected: true, action: nil)])
    let cell = try #require(table.tableView(table, viewFor: nil, row: 0))
    let window = nativeHostedWindow(cell, size: CGSize(width: 560, height: 48))
    defer { window.close() }
    let labels = cell.subviews.compactMap { $0 as? NSTextField }
    #expect(labels.map(\.stringValue) == ["#3", "Fixture Player", "39 / 50", "87,000,000", "Top 1%"])
    #expect(cell.accessibilityLabel()?.contains("Your rank") == true)
    for mode in [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua] {
        let appearance = try #require(NSAppearance(named: mode))
        window.appearance = appearance
        let bitmap = NSBitmapImageRep(cgImage: try nativeHostedImage(cell))
        let tint = try #require(bitmap.colorAt(x: 16, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        #expect(tint.alphaComponent > 0)
        func composite(_ color: NSColor, on base: BrandColor) -> BrandColor {
            let alpha = Double(color.alphaComponent)
            return BrandColor(red: Double(color.redComponent) * alpha + base.red * (1 - alpha),
                              green: Double(color.greenComponent) * alpha + base.green * (1 - alpha),
                              blue: Double(color.blueComponent) * alpha + base.blue * (1 - alpha))
        }
        var background: NSColor?
        var foregrounds: [NSColor?] = []
        appearance.performAsCurrentDrawingAppearance {
            background = NSColor.controlBackgroundColor.usingColorSpace(.sRGB)
            foregrounds = labels.map { $0.textColor?.usingColorSpace(.sRGB) }
        }
        let base = try #require(background)
        let surface = composite(tint, on: BrandColor(red: base.redComponent, green: base.greenComponent, blue: base.blueComponent))
        for (label, color) in zip(labels, foregrounds) {
            let text = composite(try #require(color), on: surface)
            #expect(HostedTextContrast.ratio(text, surface) >= 4.5, "\(mode): \(label.stringValue)")
        }
    }
}

@MainActor
@Test(arguments: [1.0, 1.75])
func akBoardAndPinnedRowShareColumnsThroughResize(scale: Double) throws {
    let page = AKRankingsPage(context: try akLeaderboardsContext(), identifier: "fst.full-rankings.rows",
                              title: "Rankings", textScale: scale)
    let window = akJourneyWindow(page, size: CGSize(width: 1400, height: 750))
    defer { window.close() }
    let rows = [
        AKRankingRow(id: "a", rank: 1, name: "Player", songs: "2 / 5", value: "900", detail: nil, selected: false, action: nil),
        AKRankingRow(id: "b", rank: 23, name: "Longer player and band name", songs: "17 / 200", value: "87,000,000",
                     detail: "FC, 5 stars", selected: false, action: nil),
    ]
    let pinned = AKRankingRow(id: "me", rank: 12345, name: "Current player", songs: "1,000 / 1,250",
                              value: "1,234,567,890", detail: "5 gold stars, Season 12", selected: true, action: nil)
    var activations = 0
    page.table.setRows(rows)
    page.setFooter(pinned, identifier: "test.pinned", label: "Jump to your position") { activations += 1 }
    let button = try #require(nativeHostedAccessibilityElement("test.pinned", in: page.view) as? NSButton)
    let footer = try #require(button.subviews.first { $0 is NSTableCellView })
    for width in [1400, 360, 1400] {
        page.preferredContentSize = NSSize(width: width, height: 750)
        window.setContentSize(page.preferredContentSize)
        window.layoutIfNeeded()
        page.view.layoutSubtreeIfNeeded()
        try #require(page.view.bounds.width == CGFloat(width))
        let cells = try rows.indices.map { index in
            try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true))
        } + [footer]
        let fields = cells.map { $0.subviews.compactMap { $0 as? NSTextField } }
        try #require(fields.allSatisfy { $0.count == 5 })
        for i in [0, 1, 2, 3] {
            let frames = fields.map { $0[i].convert($0[i].bounds, to: page.view) }
            #expect(frames.allSatisfy { abs($0.minX - frames[0].minX) <= 1 && abs($0.width - frames[0].width) <= 1 })
        }
        for (cell, labels) in zip(cells, fields) {
            let score = labels[3]
            let font = try #require(score.font)
            let natural = (score.stringValue as NSString).size(withAttributes: [.font: font])
            #expect(score.frame.width >= ceil(natural.width))
            #expect(cell.bounds.contains(score.frame), "At \(width): \(cell.bounds) vs \(score.frame)")
            #expect(cell.bounds.height >= 48 && abs(cell.bounds.height - button.bounds.height) <= 1,
                    "At \(width): \(cell.bounds) vs \(button.bounds), table \(page.table.bounds)")
            #expect((labels[1].frame.maxY <= score.frame.minY) == (width == 360))
            for (index, field) in labels.enumerated() where !field.isHidden && !field.stringValue.isEmpty {
                let font = try #require(field.font)
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = field.lineBreakMode
                let natural = (field.stringValue as NSString).size(withAttributes: [.font: font])
                let textStyle: NSFont.TextStyle = index == 2 ? .subheadline : index == 4 ? .caption1 : .body
                let expected = NSFont.preferredFont(forTextStyle: textStyle).pointSize * scale
                #expect(abs(font.pointSize - expected) < 0.01,
                        "At \(width), \(scale): \(field.stringValue) uses \(font.pointSize) pt instead of \(expected)")
                #expect(cell.bounds.contains(field.frame), "At \(width), \(scale): \(field.stringValue) \(field.frame) vs \(cell.bounds)")
                #expect(field.frame.width > 0 && field.frame.height > 0)
                if field.maximumNumberOfLines == 1 {
                    #expect(field.frame.width >= ceil(natural.width),
                            "At \(width), \(scale): \(field.stringValue) needs \(natural.width) pt in \(field.frame)")
                } else {
                    let wrapped = (field.stringValue as NSString).boundingRect(
                        with: NSSize(width: max(1, field.frame.width - 6), height: .greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: [.font: font, .paragraphStyle: style])
                    #expect(field.frame.height >= ceil(wrapped.height),
                            "At \(width), \(scale): \(field.stringValue) needs \(wrapped.height) pt in \(field.frame)")
                }
            }
            for label in labels where label !== score && !label.isHidden {
                #expect(!label.frame.intersects(score.frame))
            }
        }
        if width == 360 {
            _ = try akJourneyBitmap(window, name: "narrow-board-\(scale)")
        }
    }
    #expect(button.accessibilityLabel() == "Jump to your position")
    #expect((button.accessibilityValue() as? String)?.contains(pinned.value) == true)
    button.performClick(nil)
    #expect(activations == 1)
}

@MainActor
@Test func akLeaderboardsPagerIsNativeAndHidesSinglePage() throws {
    let pager = AKRankingsPager()
    var destination = 0
    pager.onChange = { destination = $0 }
    pager.show(RankingsPagerState(page: 2, totalPages: 3), prefix: "fst.full-rankings")
    let controls = try ["first", "previous", "next", "last"].map { action in
        try #require(qzNativeControl("fst.full-rankings.page-\(action)", in: pager) as? NSButton)
    }
    #expect(controls.allSatisfy { $0.isEnabled })
    controls[2].performClick(nil)
    #expect(destination == 3)
    pager.show(RankingsPagerState(page: 1, totalPages: 1), prefix: "fst.full-rankings")
    #expect(controls.allSatisfy { !$0.isEnabled })
}

@MainActor
@Test func akLeaderboardsHostedOverviewAndFullBoard() async throws {
    let context = try akLeaderboardsContext()
    let overview = AKLeaderboardsViewController(context: context)
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akLeaderboardWait { !overview.view.subviews.contains(where: { $0 is NSScrollView && $0.isHidden }) }
    #expect(overview.quickLinks?.sections.contains(where: { $0.id == "instrument:Solo_Guitar" }) == true)
    let board = AKFullRankingsViewController(context: context, instrument: .lead, metric: "totalscore", page: 2, focus: false)
    let boardWindow = akJourneyWindow(board)
    defer { boardWindow.close() }
    try await akLeaderboardWait { board.pager.isHidden == false }
    #expect(board.table.accessibilityIdentifier() == "fst.full-rankings.rows")
    #expect(board.pageMenus.instrument?.selected == "Solo_Guitar")
    #expect(board.pageMenus.rankBy?.selected == "totalscore")
    #expect(board.toolbarActions.contains { $0.identifier.rawValue == "fst.full-rankings.instrument-menu" })
    #expect(board.table.accessibilityRole() == .table)
}

@MainActor
@Test func akLeaderboardsWindowReenablesChartsOnlyInItsOwnSettingsDomain() async throws {
    let suite = "fst.tests.ak-charts.\(UUID().uuidString)"
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer { preferences.removePersistentDomain(forName: suite) }
    let key = "fst.settings.showLead"
    preferences.set(false, forKey: key)
    let other = try akLeaderboardsContext()
    let model = MacAppModel(session: try akLeaderboardsContext().session, storage: nil,
                            preferences: preferences, initial: .leaderboards)
    let owner = AKMainWindowController(model: model)
    let window = try #require(owner.window)
    defer { withExtendedLifetime(owner) { window.close() } }
    let root = try #require(window.contentView)
    let rivals = AKRivalsController(context: owner.context)
    try await akJourneyAwait { akLeaderboardCard(root, Instrument.bass) != nil }
    #expect(akLeaderboardCard(root, Instrument.lead) == nil)
    #expect(!rivals.instruments.contains(.lead))
    #expect(AKRankingSupport.instruments(other).contains(.lead))

    preferences.set(true, forKey: key)
    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: preferences)
    try await akJourneyAwait { akLeaderboardCard(root, Instrument.lead) != nil }
    #expect(rivals.instruments.contains(.lead))
    #expect(akJourneyAX(root).contains { $0.role == "AXHeading" && $0.name == "Lead" })
    preferences.set(false, forKey: key)
    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: preferences)
    try await akJourneyAwait {
        akLeaderboardCard(root, Instrument.bass) != nil && akLeaderboardCard(root, Instrument.lead) == nil
    }
    #expect(!akJourneyAX(root).contains { $0.role == "AXHeading" && $0.name == "Lead" })
    #expect(AKRankingSupport.instruments(other).contains(.lead))
}

@MainActor
@Test func akLeaderboardsOverviewKeyboardReachesEachViewAllAndKeepsCopyOnRows() async throws {
    let navigator = AKStateNavigator()
    let context = try akLeaderboardsContext(transport: AKLeaderboardsTransport(populated: true),
                                            navigator: navigator, instruments: [.lead, .bass])
    let overview = AKLeaderboardsViewController(context: context)
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akJourneyAwait { overview.quickLinks != nil }
    let lead = try #require(akLeaderboardCard(overview.view, Instrument.lead))
    let bass = try #require(akLeaderboardCard(overview.view, Instrument.bass))
    let leadTable = try #require(akLeaderboardTable(lead, Instrument.lead))
    let bassTable = try #require(akLeaderboardTable(bass, Instrument.bass))
    let leadAction = try #require(qzNativeControl("fst.leaderboards.card.Solo_Guitar.view-all", in: lead) as? NSButton)
    let bassAction = try #require(qzNativeControl("fst.leaderboards.card.Solo_Bass.view-all", in: bass) as? NSButton)
    #expect(window.makeFirstResponder(leadTable))
    #expect(overview.selectionCount == 2 * (2 + BandType.allCases.count))
    try akLeaderboardKey(window, 125)
    #expect(overview.selectedIndex == 0 && leadTable.selectedIndex == 0)
    #expect(overview.copyText == "Fixture Solo_Guitar")
    try akLeaderboardKey(window, 125)
    #expect(overview.selectedIndex == 1 && leadTable.selectedIndex == nil)
    #expect(window.firstResponder === leadAction && leadAction.isAccessibilitySelected())
    #expect(overview.copyText == nil)
    try akLeaderboardKey(window, 36)
    #expect(navigator.details == [.fullRankings(instrument: .lead, rankBy: "totalscore")])
    #expect(navigator.pushed.isEmpty)
    try akLeaderboardKey(window, 125)
    #expect(overview.selectedIndex == 2 && bassTable.selectedIndex == 0)
    #expect(window.firstResponder === bassTable && !leadAction.isAccessibilitySelected())
    #expect(overview.copyText == "Fixture Solo_Bass")
    try akLeaderboardKey(window, 126)
    #expect(overview.selectedIndex == 1 && window.firstResponder === leadAction)
    try akLeaderboardKey(window, 125)
    try akLeaderboardKey(window, 125)
    #expect(overview.selectedIndex == 3 && window.firstResponder === bassAction)
    try akLeaderboardKey(window, 36)
    #expect(navigator.details.last == .fullRankings(instrument: .bass, rankBy: "totalscore"))
    for (index, band) in BandType.allCases.enumerated() {
        let card = try #require(akLeaderboardCard(overview.view, band))
        let table = try #require(akLeaderboardTable(card, band))
        let action = try #require(qzNativeControl("fst.leaderboards.band-card.\(band.rawValue).view-all", in: card) as? NSButton)
        try akLeaderboardKey(window, 125)
        #expect(overview.selectedIndex == 4 + index * 2 && table.selectedIndex == 0)
        #expect(overview.copyText == "Fixture Member 1, Fixture Member 2")
        try akLeaderboardKey(window, 125)
        #expect(overview.selectedIndex == 5 + index * 2 && window.firstResponder === action)
        #expect(action.isAccessibilitySelected() && overview.copyText == nil)
        try akLeaderboardKey(window, 36)
        #expect(navigator.details.last == .bandRankings(bandType: band.rawValue, rankBy: "totalscore"))
    }
    #expect(navigator.details.count == 2 + BandType.allCases.count)
    try akLeaderboardKey(window, 125)
    #expect(overview.selectedIndex == overview.selectionCount - 1)
    try akLeaderboardKey(window, 115)
    #expect(overview.selectedIndex == 0 && window.firstResponder === leadTable)
    try akLeaderboardKey(window, 119)
    #expect(overview.selectedIndex == overview.selectionCount - 1)
    try akLeaderboardKey(window, 53)
    #expect(overview.selectedIndex == nil && overview.copyText == nil)
    #expect(navigator.details.count == 2 + BandType.allCases.count)
}

@MainActor
@Test func akLeaderboardsOverviewKeyboardSkipsUnavailableCardsAndKeepsActionThroughRetry() async throws {
    let transport = AKLeaderboardsTransport(populated: true)
    let leadPath = "/api/rankings/Solo_Guitar"
    let bassPath = "/api/rankings/Solo_Bass"
    await transport.fail(leadPath)
    let navigator = AKStateNavigator()
    let overview = AKLeaderboardsViewController(context: try akLeaderboardsContext(transport: transport,
        navigator: navigator, instruments: [.lead, .bass]))
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akJourneyAwait { overview.quickLinks != nil }
    let lead = try #require(akLeaderboardCard(overview.view, Instrument.lead))
    let bass = try #require(akLeaderboardCard(overview.view, Instrument.bass))
    let bassTable = try #require(akLeaderboardTable(bass, Instrument.bass))
    let bassAction = try #require(qzNativeControl("fst.leaderboards.card.Solo_Bass.view-all", in: bass) as? NSButton)
    #expect(qzNativeControl("fst.leaderboards.card.Solo_Guitar.view-all", in: lead) == nil)
    #expect(window.makeFirstResponder(bassTable))
    try akLeaderboardKey(window, 115)
    #expect(overview.selectedIndex == 0 && bassTable.selectedIndex == 0)
    try akLeaderboardKey(window, 125)
    #expect(overview.selectedIndex == 1 && window.firstResponder === bassAction)
    await transport.recover(leadPath)
    try akJourneyPress(try #require(akLeaderboardRetry(lead)))
    try await akJourneyAwait { qzNativeControl("fst.leaderboards.card.Solo_Guitar.view-all", in: lead) != nil }
    #expect(qzNativeControl("fst.leaderboards.card.Solo_Bass.view-all", in: bass) === bassAction)
    #expect(bassAction.isAccessibilitySelected() && overview.selectedIndex == 3)
    #expect(window.firstResponder === bassAction)
    try akLeaderboardKey(window, 126)
    #expect(overview.selectedIndex == 2 && bassTable.selectedIndex == 0)
    try akLeaderboardKey(window, 126)
    let leadAction = try #require(qzNativeControl("fst.leaderboards.card.Solo_Guitar.view-all", in: lead) as? NSButton)
    #expect(overview.selectedIndex == 1 && window.firstResponder === leadAction)
    try akLeaderboardKey(window, 36)
    #expect(navigator.details == [.fullRankings(instrument: .lead, rankBy: "totalscore")])
    #expect(await transport.count(bassPath) == 1)
}

@MainActor
@Test func akLeaderboardsOverviewSplitActionRemainsSelectedWhileKeyboardMoves() async throws {
    let context = try akLeaderboardsContext(transport: AKLeaderboardsTransport(populated: true), instruments: [.lead, .bass])
    context.model.navigation.paths[.leaderboards] = [.fullRankings(instrument: .lead, rankBy: "totalscore", page: 2)]
    let overview = AKLeaderboardsViewController(context: context)
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akJourneyAwait { overview.quickLinks != nil }
    let lead = try #require(akLeaderboardCard(overview.view, Instrument.lead))
    let bass = try #require(akLeaderboardCard(overview.view, Instrument.bass))
    let leadAction = try #require(qzNativeControl("fst.leaderboards.card.Solo_Guitar.view-all", in: lead) as? NSButton)
    let bassAction = try #require(qzNativeControl("fst.leaderboards.card.Solo_Bass.view-all", in: bass) as? NSButton)
    overview.selectedIndex = 3
    #expect(leadAction.isAccessibilitySelected() && bassAction.isAccessibilitySelected())
    #expect(overview.copyText == nil)
    overview.selectedIndex = 2
    #expect(leadAction.isAccessibilitySelected() && !bassAction.isAccessibilitySelected())
    #expect(overview.copyText == "Fixture Solo_Bass")
    overview.selectedIndex = nil
    #expect(leadAction.isAccessibilitySelected() && !bassAction.isAccessibilitySelected())
}

@MainActor
@Test func akLeaderboardsOverviewQuickLinksAndSectionTraversalSkipFailedCards() async throws {
    let transport = AKLeaderboardsTransport(populated: true)
    await transport.fail("/api/rankings/Solo_Guitar")
    let overview = AKLeaderboardsViewController(context: try akLeaderboardsContext(
        transport: transport, instruments: [.lead, .bass]))
    let window = akJourneyWindow(overview, size: CGSize(width: 540, height: 300))
    defer { window.close() }
    try await akJourneyAwait { overview.quickLinks != nil }
    overview.view.layoutSubtreeIfNeeded()
    let links = try #require(overview.quickLinks)
    let expected = ["instrument:Solo_Guitar", "instrument:Solo_Bass"]
        + BandType.allCases.map { "band:\($0.rawValue)" }
    let menu = overview.quickLinksMenu()
    #expect(links.sections.map(\.id) == expected)
    #expect(menu.items.map { $0.identifier?.rawValue ?? "" } == expected)
    #expect(menu.items.map(\.title) == links.sections.map(\.accessibilityTitle))
    #expect(menu.items.allSatisfy { $0.isEnabled && $0.action == #selector(AKPageController.chooseQuickLink(_:)) })
    #expect(overview.toolbarActions.contains { $0.identifier.rawValue == "fst.leaderboards.quick-links"
        && $0.action == #selector(AKPageController.showQuickLinks(_:)) })

    let scroll = try #require(overview.activeScrollView)
    let initialOffset = scroll.contentView.bounds.minY
    let destination = try #require(menu.items.firstIndex { $0.identifier?.rawValue == "instrument:Solo_Bass" })
    menu.performActionForItem(at: destination)
    try await akJourneyAwait { scroll.contentView.bounds.minY > initialOffset && links.activeID == "instrument:Solo_Bass" }
    #expect(overview.quickLinksMenu().items.filter { $0.state == .on }.map { $0.identifier?.rawValue }
        == ["instrument:Solo_Bass"])

    let bass = try #require(akLeaderboardCard(overview.view, Instrument.bass))
    let bassTable = try #require(akLeaderboardTable(bass, Instrument.bass))
    overview.nextSection(true)
    #expect(overview.selectedIndex == 0 && bassTable.selectedIndex == 0)
    #expect(overview.copyText == "Fixture Solo_Bass")
    overview.nextSection(true)
    let duet = try #require(akLeaderboardCard(overview.view, BandType.duets))
    let duetTable = try #require(akLeaderboardTable(duet, BandType.duets))
    #expect(overview.selectedIndex == 2 && duetTable.selectedIndex == 0)
    #expect(overview.copyText == "Fixture Member 1, Fixture Member 2")
    overview.nextSection(false)
    #expect(overview.selectedIndex == 0 && bassTable.selectedIndex == 0)
    overview.nextSection(false)
    #expect(overview.selectedIndex == 0 && bassTable.selectedIndex == 0)
}

@MainActor
@Test func akLeaderboardsOverviewRemovedChartClearsFocusedActionAndRestoresOtherChart() async throws {
    let transport = AKLeaderboardsTransport(populated: true)
    let bassPath = "/api/rankings/Solo_Bass"
    let context = try akLeaderboardsContext(transport: transport, instruments: [.lead, .bass])
    let overview = AKLeaderboardsViewController(context: context)
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akJourneyAwait { overview.quickLinks != nil }
    let lead = try #require(akLeaderboardCard(overview.view, Instrument.lead))
    let action = try #require(qzNativeControl("fst.leaderboards.card.Solo_Guitar.view-all", in: lead) as? NSButton)
    overview.selectedIndex = 1
    #expect(window.makeFirstResponder(action) && action.isAccessibilitySelected())

    await transport.hold(bassPath, at: 2)
    defer { Task { await transport.release(bassPath, at: 2) } }
    context.visibleInstruments = [.bass]
    overview.publicationDidChange()
    try await akLeaderboardRequests(transport, bassPath, atLeast: 2)
    #expect(overview.primaryList == nil && overview.quickLinks == nil && overview.copyText == nil)
    #expect(window.firstResponder !== action && lead.isHiddenOrHasHiddenAncestor)
    await transport.release(bassPath, at: 2)
    try await akJourneyAwait { overview.quickLinks?.sections.first?.id == "instrument:Solo_Bass" }
    #expect(akLeaderboardCard(overview.view, Instrument.lead) == nil)
    #expect(overview.selectedIndex == nil && overview.copyText == nil)
    let bass = try #require(akLeaderboardCard(overview.view, Instrument.bass))
    let bassTable = try #require(akLeaderboardTable(bass, Instrument.bass))
    overview.nextSection(true)
    #expect(overview.selectedIndex == 0 && bassTable.selectedIndex == 0)
    #expect(overview.copyText == "Fixture Solo_Bass")
}

@MainActor
@Test func akLeaderboardsOverviewFailedRefreshInvalidatesSelectedActionUntilRetry() async throws {
    let transport = AKLeaderboardsTransport(populated: true)
    let path = "/api/rankings/Solo_Guitar"
    let navigator = AKStateNavigator()
    let overview = AKLeaderboardsViewController(context: try akLeaderboardsContext(
        transport: transport, navigator: navigator, instruments: [.lead, .bass]))
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akJourneyAwait { overview.quickLinks != nil }
    let lead = try #require(akLeaderboardCard(overview.view, Instrument.lead))
    let action = try #require(qzNativeControl("fst.leaderboards.card.Solo_Guitar.view-all", in: lead) as? NSButton)
    overview.selectedIndex = 1
    #expect(window.makeFirstResponder(action) && action.isAccessibilitySelected())
    await transport.fail(path)
    await overview.refresh()
    #expect(overview.selectedIndex == nil && overview.copyText == nil)
    #expect(action.isHidden && !action.isEnabled)
    #expect(akLeaderboardRetry(lead)?.isEnabled == true)
    overview.activateSelection()
    #expect(navigator.details.isEmpty)

    await transport.recover(path)
    try akJourneyPress(try #require(akLeaderboardRetry(lead)))
    try await akJourneyAwait { !action.isHidden && action.isEnabled && akLeaderboardRetry(lead) == nil }
    #expect(overview.selectedIndex == nil)
    overview.selectedIndex = 1
    #expect(action.isAccessibilitySelected())
    overview.activateSelection()
    #expect(navigator.details == [.fullRankings(instrument: .lead, rankBy: "totalscore")])
}

@MainActor
@Test func akLeaderboardsOverviewInstrumentAndBandFailuresRetryIndependently() async throws {
    let transport = AKLeaderboardsTransport(populated: true)
    let lead = "/api/rankings/Solo_Guitar"
    let bass = "/api/rankings/Solo_Bass"
    let duets = "/api/rankings/bands/Band_Duets"
    let trios = "/api/rankings/bands/Band_Trios"
    await transport.fail(lead)
    await transport.fail(duets)
    let overview = AKLeaderboardsViewController(context: try akLeaderboardsContext(transport: transport, instruments: [.lead, .bass]))
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akJourneyAwait { overview.quickLinks != nil }
    let leadCard = try #require(akLeaderboardCard(overview.view, Instrument.lead))
    let bassCard = try #require(akLeaderboardCard(overview.view, Instrument.bass))
    let duetCard = try #require(akLeaderboardCard(overview.view, BandType.duets))
    let trioCard = try #require(akLeaderboardCard(overview.view, BandType.trios))
    let leadTable = try #require(akLeaderboardTable(leadCard, Instrument.lead))
    let duetTable = try #require(akLeaderboardTable(duetCard, BandType.duets))
    let leadRetry = try #require(akLeaderboardRetry(leadCard))
    let duetRetry = try #require(akLeaderboardRetry(duetCard))
    #expect(leadTable.rows.isEmpty && duetTable.rows.isEmpty)
    #expect(qzNativeControl("fst.status.title", in: leadCard)?.accessibilityLabel() == "Rankings unavailable")
    #expect(qzNativeControl("fst.status.title", in: duetCard)?.accessibilityLabel() == "Rankings unavailable")
    #expect(akLeaderboardRetry(bassCard) == nil && akLeaderboardRetry(trioCard) == nil)
    #expect(akLeaderboardTable(bassCard, Instrument.bass)?.rows.count == 1)
    #expect(akLeaderboardTable(trioCard, BandType.trios)?.rows.count == 1)
    #expect(akJourneyAX(leadCard).contains { $0.id == "fst.status.retry" && $0.role == "AXButton" && $0.name == "Retry" && $0.enabled })
    #expect(akJourneyAX(duetCard).contains { $0.id == "fst.status.retry" && $0.role == "AXButton" && $0.name == "Retry" && $0.enabled })
    let counts = await [transport.count(bass), transport.count(trios)]
    await transport.recover(lead)
    await transport.hold(lead, at: 2)
    defer { Task { await transport.release(lead, at: 2) } }
    try akJourneyPress(leadRetry)
    try await akLeaderboardRequests(transport, lead, atLeast: 2)
    #expect(akLeaderboardRetry(leadCard) === leadRetry && akLeaderboardRetry(duetCard) === duetRetry)
    #expect(await transport.count(duets) == 1)
    await transport.release(lead, at: 2)
    try await akJourneyAwait { leadTable.rows.count == 1 && akLeaderboardRetry(leadCard) == nil }
    #expect(qzNativeControl("fst.leaderboards.card.Solo_Guitar.view-all", in: leadCard) != nil)
    let remainingRetry = try #require(akLeaderboardRetry(duetCard))
    #expect(remainingRetry.isEnabled && remainingRetry.window === window)
    await transport.recover(duets)
    await transport.hold(duets, at: 2)
    defer { Task { await transport.release(duets, at: 2) } }
    try akJourneyPress(remainingRetry)
    try await akLeaderboardRequests(transport, duets, atLeast: 2)
    #expect(leadTable.rows.count == 1 && duetTable.rows.isEmpty)
    await transport.release(duets, at: 2)
    try await akJourneyAwait { duetTable.rows.count == 1 && akLeaderboardRetry(duetCard) == nil }
    #expect(qzNativeControl("fst.leaderboards.band-card.Band_Duets.view-all", in: duetCard) != nil)
    let leadCount = await transport.count(lead)
    let duetCount = await transport.count(duets)
    #expect(leadCount == 2 && duetCount == 2)
    #expect(await [transport.count(bass), transport.count(trios)] == counts)
}

@MainActor
@Test func akLeaderboardsOverviewSpotlightRetryKeepsTopRowsAndKeyboardSelection() async throws {
    let transport = AKLeaderboardsTransport(populated: true)
    let lead = "/api/rankings/Solo_Guitar"
    let bass = "/api/rankings/Solo_Bass"
    let spotlight = "/api/rankings/Solo_Guitar/fixture-player-1"
    let otherSpotlight = "/api/rankings/Solo_Bass/fixture-player-1"
    await transport.fail(spotlight)
    let navigator = AKStateNavigator()
    let context = try akLeaderboardsContext(transport: transport, player: true, navigator: navigator, instruments: [.lead, .bass])
    let overview = AKLeaderboardsViewController(context: context)
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akJourneyAwait { overview.quickLinks != nil }
    let leadCard = try #require(akLeaderboardCard(overview.view, Instrument.lead))
    let bassCard = try #require(akLeaderboardCard(overview.view, Instrument.bass))
    let leadTable = try #require(akLeaderboardTable(leadCard, Instrument.lead))
    let bassTable = try #require(akLeaderboardTable(bassCard, Instrument.bass))
    let retry = try #require(akLeaderboardRetry(leadCard))
    #expect(leadTable.rows.map(\.id) == ["fixture-board-Solo_Guitar"])
    #expect(qzNativeControl("fst.status.title", in: leadCard)?.accessibilityLabel() == "Rankings unavailable")
    #expect(qzNativeControl("fst.leaderboards.card.Solo_Guitar.view-all", in: leadCard) != nil)
    #expect(bassTable.rows.map(\.id) == ["fixture-board-Solo_Bass", "fixture-player-1"])
    #expect(bassTable.rows.last?.selected == true && akLeaderboardRetry(bassCard) == nil)
    #expect(akJourneyAX(leadCard).contains { $0.id == "fst.status.retry" && $0.role == "AXButton" && $0.name == "Retry" && $0.enabled })
    await transport.recover(spotlight)
    await transport.hold(spotlight, at: 2)
    defer { Task { await transport.release(spotlight, at: 2) } }
    try akJourneyPress(retry)
    try await akLeaderboardRequests(transport, spotlight, atLeast: 2)
    #expect(leadTable.rows.map(\.id) == ["fixture-board-Solo_Guitar"] && akLeaderboardRetry(leadCard) === retry)
    let counts = await [transport.count(lead), transport.count(bass), transport.count(otherSpotlight)]
    #expect(counts == [1, 1, 1])
    await transport.release(spotlight, at: 2)
    try await akJourneyAwait { leadTable.rows.last?.selected == true && akLeaderboardRetry(leadCard) == nil }
    #expect(leadTable.rows.map(\.id) == ["fixture-board-Solo_Guitar", "fixture-player-1"])
    #expect(await [transport.count(lead), transport.count(bass), transport.count(otherSpotlight)] == counts)
    #expect(window.makeFirstResponder(leadTable))
    leadTable.selectedIndex = 1
    #expect(overview.selectedIndex == 1 && overview.copyText == "Fixture Player 1")
    try await akJourneyAwait { akBoardRowReady(leadTable, 1) }
    let row = try #require(leadTable.view(atColumn: 0, row: 1, makeIfNecessary: true))
    #expect(row.isAccessibilityElement() && row.accessibilityRole() == .button && row.isAccessibilitySelected())
    #expect(row.accessibilityLabel()?.contains("Your rank, 42nd, Fixture Player 1") == true)
    let enter = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
        characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    window.sendEvent(enter)
    #expect(navigator.pushed == [.statistics])
}

@MainActor
@Test func akLeaderboardsOverviewSuppressesHiddenInputsAndResumesOnlyUnsettledAggregate() async throws {
    let transport = AKLeaderboardsTransport(populated: true)
    let lead = "/api/rankings/Solo_Guitar"
    let bass = "/api/rankings/Solo_Bass"
    let duets = "/api/rankings/bands/Band_Duets"
    await transport.hold(lead, at: 1)
    await transport.hold(lead, at: 2)
    defer {
        Task {
            await transport.release(lead, at: 1)
            await transport.release(lead, at: 2)
        }
    }
    let context = try akLeaderboardsContext(transport: transport, instruments: [.lead])
    let overview = AKLeaderboardsViewController(context: context)
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akLeaderboardRequests(transport, lead, atLeast: 1)
    try await akLeaderboardRequests(transport, duets, atLeast: 1)
    #expect(overview.quickLinks == nil && overview.primaryList == nil)

    overview.viewDidDisappear()
    context.visibleInstruments = [.lead, .bass]
    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
    overview.publicationDidChange()
    await Task.yield()
    #expect(await transport.count(lead) == 1)
    #expect(await transport.count(bass) == 0)
    #expect(await transport.count(duets) == 1)
    await transport.release(lead, at: 1)
    try await akLeaderboardCancelled(transport, lead, at: 1)
    #expect(await transport.count(lead) == 1 && overview.quickLinks == nil)

    overview.viewDidAppear()
    try await akLeaderboardRequests(transport, lead, atLeast: 2)
    try await akLeaderboardRequests(transport, bass, atLeast: 1)
    #expect(overview.quickLinks == nil)
    await transport.release(lead, at: 2)
    try await akJourneyAwait { overview.quickLinks?.sections.contains { $0.id == "instrument:Solo_Bass" } == true }
    let leadCard = try #require(akLeaderboardCard(overview.view, Instrument.lead))
    let bassCard = try #require(akLeaderboardCard(overview.view, Instrument.bass))
    let leadTable = try #require(akLeaderboardTable(leadCard, Instrument.lead))
    let bassTable = try #require(akLeaderboardTable(bassCard, Instrument.bass))
    #expect(leadTable.rows.count == 1 && bassTable.rows.count == 1)
    let duetsSettled = await transport.count(duets)

    overview.viewDidDisappear()
    overview.viewDidAppear()
    #expect(await transport.count(lead) == 2)
    #expect(await transport.count(bass) == 1)
    #expect(await transport.count(duets) == duetsSettled)
    #expect(akLeaderboardTable(leadCard, Instrument.lead) === leadTable)
    #expect(akLeaderboardTable(bassCard, Instrument.bass) === bassTable)

    overview.viewDidDisappear()
    context.visibleInstruments = [.bass]
    NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
    overview.publicationDidChange()
    await overview.refresh()
    await Task.yield()
    #expect(await transport.count(bass) == 1)
    #expect(await transport.count(duets) == duetsSettled)
    overview.viewDidAppear()
    #expect(overview.quickLinks == nil && overview.primaryList == nil)
    try await akLeaderboardRequests(transport, bass, atLeast: 2)
    try await akJourneyAwait { overview.quickLinks?.sections.first?.id == "instrument:Solo_Bass" }
    #expect(akLeaderboardCard(overview.view, Instrument.lead) == nil)
    #expect(await transport.count(lead) == 2)
}

@MainActor
@Test func akLeaderboardsOverviewResumesInterruptedSpotlightAfterInstrumentRetryWithoutReloadingSettledCards() async throws {
    let transport = AKLeaderboardsTransport(populated: true)
    let lead = "/api/rankings/Solo_Guitar"
    let bass = "/api/rankings/Solo_Bass"
    let duets = "/api/rankings/bands/Band_Duets"
    let trios = "/api/rankings/bands/Band_Trios"
    let spotlight = "/api/rankings/Solo_Guitar/fixture-player-1"
    let bassSpotlight = "/api/rankings/Solo_Bass/fixture-player-1"
    await transport.fail(lead)
    await transport.fail(duets)
    await transport.hold(lead, at: 2)
    await transport.hold(spotlight, at: 1)
    await transport.hold(spotlight, at: 2)
    await transport.hold(duets, at: 2)
    defer {
        Task {
            await transport.release(lead, at: 2)
            await transport.release(spotlight, at: 1)
            await transport.release(spotlight, at: 2)
            await transport.release(duets, at: 2)
        }
    }
    let overview = AKLeaderboardsViewController(context: try akLeaderboardsContext(
        transport: transport, player: true, instruments: [.lead, .bass]))
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akJourneyAwait { overview.quickLinks != nil }
    let leadCard = try #require(akLeaderboardCard(overview.view, Instrument.lead))
    let bassCard = try #require(akLeaderboardCard(overview.view, Instrument.bass))
    let duetCard = try #require(akLeaderboardCard(overview.view, BandType.duets))
    let leadTable = try #require(akLeaderboardTable(leadCard, Instrument.lead))
    let bassTable = try #require(akLeaderboardTable(bassCard, Instrument.bass))
    let duetTable = try #require(akLeaderboardTable(duetCard, BandType.duets))
    #expect(leadTable.rows.isEmpty && akLeaderboardRetry(leadCard) != nil)
    #expect(bassTable.rows.last?.selected == true && akLeaderboardRetry(bassCard) == nil)
    #expect(duetTable.rows.isEmpty && akLeaderboardRetry(duetCard) != nil)
    #expect(await transport.count(spotlight) == 0)

    await transport.recover(lead)
    await transport.recover(duets)
    try akJourneyPress(try #require(akLeaderboardRetry(leadCard)))
    try await akLeaderboardRequests(transport, lead, atLeast: 2)
    await transport.release(lead, at: 2)
    try await akLeaderboardRequests(transport, spotlight, atLeast: 1)
    try await akJourneyAwait { leadTable.rows.count == 1 && akLeaderboardRetry(leadCard) == nil }
    #expect(akJourneyAX(leadCard).contains { $0.name == "Loading your rank…" })
    #expect(akLeaderboardTable(leadCard, Instrument.lead) === leadTable)

    overview.viewDidDisappear()
    await transport.release(spotlight, at: 1)
    try await akLeaderboardCancelled(transport, spotlight, at: 1)
    #expect(await transport.count(spotlight) == 1)
    #expect(await transport.count(duets) == 1)
    overview.viewDidAppear()
    try await akLeaderboardRequests(transport, spotlight, atLeast: 2)
    try await akLeaderboardRequests(transport, duets, atLeast: 2)
    #expect(overview.quickLinks != nil)
    #expect(akJourneyAX(leadCard).contains { $0.name == "Loading your rank…" })
    #expect(await [transport.count(lead), transport.count(bass), transport.count(bassSpotlight), transport.count(trios)] == [2, 1, 1, 1])
    await transport.release(spotlight, at: 2)
    await transport.release(duets, at: 2)
    try await akJourneyAwait { leadTable.rows.last?.selected == true && duetTable.rows.count == 1 }
    #expect(leadTable.rows.map(\.id) == ["fixture-board-Solo_Guitar", "fixture-player-1"])
    #expect(akLeaderboardRetry(leadCard) == nil && akLeaderboardRetry(duetCard) == nil)
    try await akJourneyAwait {
        akJourneyReachableAX(leadCard).contains {
            $0.id == "fst.rankings.row.fixture-player-1" && $0.role == "AXButton"
                && $0.name.contains("Your rank, 42nd, Fixture Player 1")
        }
    }

    overview.viewDidDisappear()
    overview.viewDidAppear()
    #expect(await [transport.count(lead), transport.count(bass), transport.count(spotlight), transport.count(bassSpotlight),
                    transport.count(duets), transport.count(trios)] == [2, 1, 2, 1, 2, 1])
    #expect(akLeaderboardTable(leadCard, Instrument.lead) === leadTable)
    #expect(akLeaderboardTable(bassCard, Instrument.bass) === bassTable)
    #expect(akLeaderboardTable(duetCard, BandType.duets) === duetTable)
}

@MainActor
@Test func akLeaderboardsOverviewLateBandAndSpotlightFailuresCannotReplaceNewMetric() async throws {
    let suite = "fst.tests.ak-leaderboards.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: ExperimentalRanks.storageKey)
    let transport = AKLeaderboardsTransport(populated: true)
    let lead = "/api/rankings/Solo_Guitar"
    let duets = "/api/rankings/bands/Band_Duets"
    let spotlight = "/api/rankings/Solo_Guitar/fixture-player-1"
    await transport.fail(duets)
    await transport.fail(spotlight)
    let context = try akLeaderboardsContext(transport: transport, player: true, instruments: [.lead, .bass])
    let overview = AKLeaderboardsViewController(context: context, defaults: defaults)
    let window = akJourneyWindow(overview)
    defer { window.close() }
    try await akJourneyAwait { overview.quickLinks != nil }
    let leadCard = try #require(akLeaderboardCard(overview.view, Instrument.lead))
    let duetCard = try #require(akLeaderboardCard(overview.view, BandType.duets))
    let leadTable = try #require(akLeaderboardTable(leadCard, Instrument.lead))
    let duetTable = try #require(akLeaderboardTable(duetCard, BandType.duets))
    let bandRetry = try #require(akLeaderboardRetry(duetCard))
    let spotlightRetry = try #require(akLeaderboardRetry(leadCard))
    await transport.recover(duets)
    await transport.recover(spotlight)
    for path in [duets, spotlight] {
        await transport.fail(path, at: 2)
        await transport.hold(path, at: 2)
    }
    defer {
        Task {
            await transport.release(duets, at: 2)
            await transport.release(spotlight, at: 2)
            await transport.release(duets, at: 3)
        }
    }
    bandRetry.performClick(nil)
    spotlightRetry.performClick(nil)
    try await akLeaderboardRequests(transport, duets, atLeast: 2)
    try await akLeaderboardRequests(transport, spotlight, atLeast: 2)
    await transport.hold(duets, at: 3)
    let command = try #require(overview.pageMenus.rankBy)
    command.select(RankingMetric.fcrate.rawValue)
    try await akLeaderboardRequests(transport, duets, atLeast: 3)
    #expect(overview.quickLinks == nil && overview.primaryList == nil)
    #expect(leadCard.isHiddenOrHasHiddenAncestor && duetCard.isHiddenOrHasHiddenAncestor)
    #expect(akJourneyAX(overview.view).contains { $0.id == "fst.leaderboards.loading" })
    await transport.release(duets, at: 2)
    await transport.release(spotlight, at: 2)
    try await akLeaderboardCancelled(transport, duets, at: 2)
    try await akLeaderboardCancelled(transport, spotlight, at: 2)
    #expect(overview.quickLinks == nil && duetTable.rows.isEmpty && leadTable.rows.count == 1)
    await transport.release(duets, at: 3)
    try await akJourneyAwait { overview.quickLinks != nil && duetTable.rows.count == 1 && leadTable.rows.last?.selected == true }
    #expect(akLeaderboardRetry(leadCard) == nil && akLeaderboardRetry(duetCard) == nil)
    #expect(akLeaderboardTable(leadCard, Instrument.lead) === leadTable)
    #expect(akLeaderboardTable(duetCard, BandType.duets) === duetTable)
    #expect(await transport.rankBy(lead) == ["totalscore", "fcrate"])
    #expect(await transport.rankBy(duets) == ["totalscore", "totalscore", "fcrate"])
    #expect(await transport.count(spotlight) == 3)
}

@MainActor
@Test func akLeaderboardsHistoryAnonymousAndSortCommands() throws {
    let context = try akLeaderboardsContext()
    let song = try spotlightFixtureSong()
    let controller = AKPlayerHistoryViewController(context: context, song: song, instrument: .lead)
    let window = akJourneyWindow(controller)
    defer { window.close() }
    #expect(controller.pageMenus.page?.sort == nil)
    #expect(controller.view.subviews.contains { $0 is NSStackView })
    let choose = controller.activeScrollView?.documentView?.subviews.first { $0.accessibilityIdentifier() == "fst.history.choose-profile" }
    #expect(choose != nil)
}
#endif
