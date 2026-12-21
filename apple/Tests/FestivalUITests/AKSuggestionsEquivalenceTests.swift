#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Fixtures

enum AKSuggestionsFixture: Sendable, Equatable {
    case rivals, nearFC, variety

    static let player = "fixture-player-1"
    static let rival = "Fixture Rival"
    static let otherRival = "Battleground Champion"

    var count: Int { self == .variety ? 110 : 90 }
    var scoreCount: Int { (self == .variety ? 6 : count) * Instrument.allCases.count }

    func song(_ index: Int) -> [String: Any] {
        [
            "songId": "fixture-\(index)", "title": "Fixture Song \(index)",
            "artist": self == .variety ? "Artist \(index)" : "Synthetic Quartet", "year": 2024,
            "difficulty": ["guitar": 3, "bass": 2, "drums": 2],
        ]
    }

    func scores() -> [[String: Any]] {
        (0..<(self == .variety ? 6 : count)).flatMap { index in
            Instrument.allCases.enumerated().map { position, instrument in
                let lead = instrument == .lead
                let near = lead && self == .nearFC
                let rival = lead && self == .rivals
                var score: [String: Any] = [
                    "si": "fixture-\(index)", "ins": String(format: "%02x", 1 << position),
                    "sc": 1_000_000, "st": 6, "fc": !near, "acc": near ? 955 : 1_000,
                ]
                if rival {
                    score["pct"] = 0.5
                    score["rk"] = 10
                    score["te"] = 20
                }
                return score
            }
        }
    }

    func rivalResponse() -> [String: Any] {
        func sample(_ index: Int, _ delta: Int) -> [String: Any] {
            ["s": index, "i": Instrument.lead.rawValue, "ur": 10 + delta, "rr": 10]
        }
        func entry(_ id: String, _ name: String, _ samples: [[String: Any]]) -> [String: Any] {
            ["accountId": id, "displayName": name, "direction": "above", "sharedSongCount": samples.count,
             "aheadCount": samples.count, "behindCount": 0, "rivalScore": 1_000_000, "samples": samples]
        }
        let first = (0..<4).map { index in
            sample(index, index == 0 ? 3 : index == 1 ? -1 : index == 2 ? 5 : -6)
        }
        let second = (0..<2).map { index in sample(index, index == 0 ? 1 : -2) }
        return ["accountId": Self.player, "songs": (0..<4).map { "fixture-\($0)" },
                "combos": [["combo": "01", "above": [
                    entry("fixture-rival-1", Self.rival, first),
                    entry("fixture-rival-2", Self.otherRival, second),
                ], "below": [] as [[String: Any]]]]]
    }
}

private actor AKSuggestionsTransport: HTTPTransport {
    private var fixture: AKSuggestionsFixture
    private var profileStatus = 200
    private var holdRivals = false
    private var scoreOverrides: [Instrument: AKSuggestionsScoreOverride] = [:]
    nonisolated let heldRivals = AsyncStream<Void>.makeStream()
    private(set) var rivalReads = 0
    private(set) var cancelledRivals = 0

    init(fixture: AKSuggestionsFixture) { self.fixture = fixture }

    func holdNextRivals() { holdRivals = true }

    func changeProfile(status: Int, fixture: AKSuggestionsFixture) {
        profileStatus = status
        self.fixture = fixture
    }

    func overrideScores(_ values: [Instrument: AKSuggestionsScoreOverride]) { scoreOverrides = values }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.httpMethod == "GET", request.url?.host == "127.0.0.1",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true
        else { throw FestivalAPIError.forbiddenRequestHeader }
        let path = request.url?.path
        if path == "/api/publication" {
            return try response([
                "contractVersion": 1, "publicationId": 7, "publishedScrapeId": 42,
                "readyForPinning": true, "pinningEnabled": true, "unreadySurfaces": [] as [String],
            ])
        }
        if path == "/api/songs" || path == "/api/player/\(AKSuggestionsFixture.player)" {
            guard request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "7" else {
                throw FestivalAPIError.invalidPublication
            }
            if path == "/api/songs" {
                return try response(["count": fixture.count, "currentSeason": 9,
                                     "songs": (0..<fixture.count).map(fixture.song)], publication: true)
            }
            if profileStatus == 202 {
                return HTTPResult(status: 202, data: Data("""
                {"accountId":"fixture-player-1","displayName":"Fixture Suggestions Player","status":"syncing",
                 "notYetPublished":true,"totalScores":0,"scores":[]}
                """.utf8), headers: ["X-FST-Publication-Id": "7"])
            }
            if profileStatus != 200 { return HTTPResult(status: profileStatus, data: Data()) }
            let scores = fixture.scores().map { original -> [String: Any] in
                guard original["si"] as? String == "fixture-0",
                      let raw = original["ins"] as? String, let chart = Int(raw, radix: 16),
                      let instrument = Instrument.allCases.enumerated().first(where: { $0.offset == chart.trailingZeroBitCount })?.element,
                      let override = scoreOverrides[instrument] else { return original }
                var score = original
                score["sc"] = override.score
                if let fullCombo = override.fullCombo { score["fc"] = fullCombo } else { score.removeValue(forKey: "fc") }
                if let season = override.season { score["sn"] = season } else { score.removeValue(forKey: "sn") }
                return score
            }
            return try response(["accountId": AKSuggestionsFixture.player, "displayName": "Fixture Suggestions Player",
                                 "totalScores": fixture.scoreCount, "scores": scores],
                                publication: true)
        }
        if path == "/api/player/\(AKSuggestionsFixture.player)/rivals/all" {
            rivalReads += 1
            if holdRivals {
                holdRivals = false
                for await _ in heldRivals.stream { break }
                if Task.isCancelled {
                    cancelledRivals += 1
                    throw CancellationError()
                }
            }
            return try response(fixture == .rivals ? fixture.rivalResponse() : [
                "accountId": AKSuggestionsFixture.player, "songs": [] as [String], "combos": [] as [[String: Any]],
            ], publication: true)
        }
        throw FestivalAPIError.invalidResource
    }

    struct AKSuggestionsScoreOverride: Sendable {
        let score: Int
        let fullCombo: Bool?
        let season: Int?
    }

    private func response(_ object: [String: Any], publication: Bool = false) throws -> HTTPResult {
        HTTPResult(status: 200, data: try JSONSerialization.data(withJSONObject: object),
                   headers: publication ? ["X-FST-Publication-Id": "7"] : [:])
    }
}

@MainActor
private final class AKSuggestionsNavigator: AKNavigating {
    private var stored = AKContext(model: MacAppModel(session: FestivalSession(factory: { throw FestivalAPIError.invalidResource }),
                                                       storage: nil), navigator: nil, section: .suggestions)
    var context: AKContext {
        get { stored }
        set { stored = newValue }
    }
    var pushed: [AppRoute] = []
    func push(_ route: AppRoute) { pushed.append(route) }
    func pop() {}
    func select(_ section: FestivalSection) {}
    func replaceTop(with route: AppRoute) {}
    func selectDetail(_ route: AppRoute) {}
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) {}
    func dismissSheet() {}
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {}
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) {}
}

@MainActor
private func akSuggestionsContext(_ fixture: AKSuggestionsFixture, navigator: AKSuggestionsNavigator? = nil,
                                  transport: AKSuggestionsTransport? = nil) throws -> AKContext {
    let origin = try #require(URL(string: "http://127.0.0.1:1"))
    let client = try FestivalAPI(baseURL: origin, transport: transport ?? AKSuggestionsTransport(fixture: fixture))
    let identity = try JSONDecoder().decode(SelectedPlayerIdentity.self, from: Data("""
    {"accountId":"fixture-player-1","displayName":"Fixture Suggestions Player"}
    """.utf8))
    let context = AKContext(model: MacAppModel(session: FestivalSession(factory: { client }, debugSelectedPlayer: identity),
                                               storage: nil), navigator: navigator, section: .suggestions)
    navigator?.context = context
    return context
}

@MainActor
private func akSuggestionsView(_ root: NSView, _ identifier: String) -> NSView? {
    if root.accessibilityIdentifier() == identifier { return root }
    return root.subviews.lazy.compactMap { akSuggestionsView($0, identifier) }.first
}

@MainActor
private func akSuggestionsFields(_ root: NSView) -> [NSTextField] {
    (root as? NSTextField).map { [$0] } ?? root.subviews.flatMap(akSuggestionsFields)
}

@MainActor
private func akSuggestionsCategory(_ page: AKSuggestionsController, _ key: String) -> (index: Int, cell: AKRivalsCell)? {
    let visible = page.table.rows(in: page.scroll.contentView.bounds)
    if visible.location != NSNotFound, visible.length > 0 {
        let end = visible.location + min(visible.length, max(0, page.table.numberOfRows - visible.location))
        for row in visible.location..<end {
            if let cell = page.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKRivalsCell,
               cell.accessibilityIdentifier() == "fst.suggestions.category.\(key)" {
                return (row, cell)
            }
        }
    }
    return nil
}

@MainActor
private func akSuggestionsRow(_ page: AKSuggestionsController, after index: Int, song: Int) -> (index: Int, cell: AKRivalsCell)? {
    guard index >= 0, index < page.table.numberOfRows else { return nil }
    let start = index + 1
    guard start < page.table.numberOfRows else { return nil }
    for row in start..<page.table.numberOfRows {
        guard let cell = page.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? AKRivalsCell else { continue }
        let id = cell.accessibilityIdentifier()
        if id.hasPrefix("fst.suggestions.category.") { break }
        if id == "fst.suggestions.row.fixture-\(song)|Solo_Guitar" || id == "fst.suggestions.row.fixture-\(song)" {
            return (row, cell)
        }
    }
    return nil
}

@MainActor
private func akSuggestionsFooter(_ page: AKSuggestionsController) -> NSButton? {
    akSuggestionsView(page.view, "fst.suggestions.start-new-mix") as? NSButton
}

/// Requests a bounded native continuation and lets the real generator exhaust one mix before a new one.
@MainActor
private func akSuggestionsWaitForCategory(_ page: AKSuggestionsController, _ key: String) async throws -> (index: Int, cell: AKRivalsCell) {
    for mix in 0..<3 {
        for _ in 0..<25 {
            if page.links.sections.contains(where: { $0.id == key }) {
                page.jump(to: key)
                try await akJourneyAwait { akSuggestionsCategory(page, key) != nil }
                let found = try #require(akSuggestionsCategory(page, key))
                page.scroll.contentView.scroll(to: NSPoint(x: 0, y: page.table.rect(ofRow: found.index).minY))
                page.scroll.reflectScrolledClipView(page.scroll.contentView)
                page.view.layoutSubtreeIfNeeded()
                let cell = try #require(page.table.view(atColumn: 0, row: found.index, makeIfNecessary: true) as? AKRivalsCell)
                #expect(cell.accessibilityIdentifier() == "fst.suggestions.category.\(key)")
                return (found.index, cell)
            }
            if let footer = akSuggestionsFooter(page), !footer.isHidden {
                if mix < 2 {
                    let previous = page.renderedMixGeneration
                    try akJourneyPress(footer)
                    // A short mix can already be exhausted when the main actor resumes.
                    try await akJourneyAwait { page.renderedMixGeneration > previous }
                }
                break
            }
            let count = page.table.numberOfRows
            if count > 0 {
                page.table.scrollRowToVisible(count - 1)
                page.continuationIfNearEnd()
            }
            try await akJourneyAwait {
                if let footer = akSuggestionsFooter(page), !footer.isHidden { return true }
                return page.table.numberOfRows > count
            }
        }
    }
    return try #require(akSuggestionsCategory(page, key), "Missing native category \(key)")
}

/// Materialize only the category's nearby native rows; a reused offscreen cell is not an AX target.
@MainActor
private func akSuggestionsNativeRow(_ page: AKSuggestionsController, _ index: Int) throws -> AKRivalsCell {
    try #require(index >= 0 && index < page.table.numberOfRows)
    page.table.scrollRowToVisible(index)
    page.view.layoutSubtreeIfNeeded()
    return try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true) as? AKRivalsCell)
}

/// A native table cell may own layout stacks and static labels; none may become a separate actionable AX stop.
@MainActor
private func akSuggestionsHasNoInternalAction(_ row: AKRivalsCell) {
    let native = akJourneyAX(row)
    #expect(native.filter(\.isElement).allSatisfy { $0.id == row.accessibilityIdentifier() || $0.name.isEmpty })
    #expect(akJourneyNamedControls(native.filter { $0.id != row.accessibilityIdentifier() }).isEmpty)
}

// MARK: - Native rows and AX

@MainActor
@Suite(.serialized)
struct AKSuggestionsEquivalenceTests {
    @Test func refreshStartsANewMixWithoutChangingThePlayerPublicationOrSource() async throws {
        let transport = AKSuggestionsTransport(fixture: .variety)
        let context = try akSuggestionsContext(.variety, transport: transport)
        let page = AKSuggestionsController(context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        try await akJourneyAwait { page.groupRows.count >= 3 && page.table.numberOfRows > 8 }
        let generation = page.renderedMixGeneration
        let publication = page.session.publicationRevision
        let account = page.session.selectedPlayer?.accountId
        #expect(akSuggestionsFooter(page)?.isHidden != false)
        #expect(await transport.rivalReads == 1)
        await page.refresh()
        try await akJourneyAwait { page.renderedMixGeneration > generation && page.table.numberOfRows > 8 }
        #expect(page.session.selectedPlayer?.accountId == account && page.session.publicationRevision == publication)
        #expect(await transport.rivalReads == 1)
        #expect(page.groupRows.count >= 3 && !page.scroll.isHidden)
    }

    @Test func mountedSeasonAndBadgeRowsRetainCurrentSeasonAndEveryChartStatus() async throws {
        let transport = AKSuggestionsTransport(fixture: .variety)
        await transport.overrideScores([
            .lead: .init(score: 1_000_000, fullCombo: true, season: 9),
            .bass: .init(score: 1_000_000, fullCombo: false, season: 8),
            .drums: .init(score: 0, fullCombo: false, season: nil),
        ])
        let page = AKSuggestionsController(context: try akSuggestionsContext(.variety, transport: transport))
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        try await akJourneyAwait { page.renderedMixGeneration > 0 && !page.scroll.isHidden }
        let song = try #require(page.session.committedCatalog?.catalog.songs.first { $0.songId == "fixture-0" })
        func mounted(_ category: SuggestionCategory, _ item: SuggestionSongItem) throws -> (AKRivalsCell, NSWindow) {
            let cell = AKRivalsCell(identifier: .init("fixture.suggestion.metadata"))
            cell.session = page.session
            let host = nativeHostedWindow(cell, size: CGSize(width: 620, height: 140))
            cell.configure(page.suggestionRow(item, category: category))
            cell.layoutSubtreeIfNeeded()
            return (cell, host)
        }
        let current = SuggestionCategory(key: "stale_Solo_Guitar", title: "Stale Lead", description: "",
                                         type: .stale, instrument: .lead, songs: [])
        let (currentCell, currentWindow) = try mounted(current, SuggestionSongItem(song: song))
        defer { currentWindow.close() }
        #expect(akSuggestionsFields(currentCell).contains { $0.stringValue == "S9" && !$0.isHidden })
        #expect(currentCell.accessibilityLabel()?.contains("Current season 9") == true)
        let previous = SuggestionCategory(key: "stale_Solo_Bass", title: "Stale Bass", description: "",
                                          type: .stale, instrument: .bass, songs: [])
        let (previousCell, previousWindow) = try mounted(previous, SuggestionSongItem(song: song))
        defer { previousWindow.close() }
        #expect(akSuggestionsFields(previousCell).contains { $0.stringValue == "S8" && !$0.isHidden })
        #expect(previousCell.accessibilityLabel()?.contains("Season 8") == true)
        #expect(previousCell.accessibilityLabel()?.contains("Current") == false)
        let mixed = SuggestionCategory(key: "stale_any", title: "Stale Songs", description: "",
                                       type: .stale, instrument: nil, songs: [])
        let (mixedCell, mixedWindow) = try mounted(mixed, SuggestionSongItem(song: song))
        defer { mixedWindow.close() }
        #expect(akSuggestionsFields(mixedCell).contains { $0.stringValue == "S9" && !$0.isHidden })
        #expect(mixedCell.accessibilityLabel()?.contains("Current season 9") == true)
        let missing = SuggestionCategory(key: "stale_Solo_Drums", title: "Stale Drums", description: "",
                                         type: .stale, instrument: .drums, songs: [])
        let (missingCell, missingWindow) = try mounted(missing, SuggestionSongItem(song: song))
        defer { missingWindow.close() }
        #expect(!akSuggestionsFields(missingCell).contains { $0.stringValue == "S9" || $0.stringValue == "S8" })
        #expect(missingCell.accessibilityLabel()?.contains("season") == false)
        let chips = SuggestionCategory(key: "something_new", title: "New Songs", description: "",
                                       type: .unplayed, instrument: nil, songs: [])
        let (chipCell, chipWindow) = try mounted(chips, SuggestionSongItem(song: song))
        defer { chipWindow.close() }
        let detail = try #require(akSuggestionsFields(chipCell).first { $0.stringValue.contains("Lead, full combo") })
        #expect(detail.stringValue.contains("Bass, scored") && detail.stringValue.contains("Drums, no score"))
        #expect(detail.stringValue.contains("Tap Vocals, not charted"))
        let label = try #require(chipCell.accessibilityLabel())
        for expected in ["Lead, full combo", "Bass, scored", "Drums, no score", "Tap Vocals, not charted"] {
            #expect(label.contains(expected) && label.components(separatedBy: expected).count - 1 == 1)
        }
        #expect(chipCell.accessibilityRole() == .button)
        akSuggestionsHasNoInternalAction(chipCell)
    }

    @Test func interruptedSuggestionsDiscardIncompleteGeneratorOnReturn() async throws {
        let transport = AKSuggestionsTransport(fixture: .rivals)
        let context = try akSuggestionsContext(.rivals, transport: transport)
        await context.session.refreshSelectedPlayer()
        _ = try await context.session.catalog()
        await transport.holdNextRivals()
        let page = AKSuggestionsController(context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 720))
        defer { transport.heldRivals.continuation.finish(); window.close() }
        var budget = NativeHostedPollBudget(.seconds(5))
        while await transport.rivalReads == 0, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(20))
        }
        try #require(await transport.rivalReads == 1)
        page.viewDidDisappear()
        budget = NativeHostedPollBudget(.seconds(3))
        while await transport.cancelledRivals == 0, !budget.isExhausted {
            try await budget.sleep(for: .milliseconds(20))
        }
        try #require(await transport.cancelledRivals == 1)
        #expect(page.table.numberOfRows == 0 && page.scroll.isHidden)
        page.viewWillAppear()
        let heading = try await akSuggestionsWaitForCategory(page, "song_rival_spotlight_fixture-rival-1")
        #expect(heading.cell.accessibilityLabel() == "Rival Spotlight: Fixture Rival")
        #expect(await transport.rivalReads == 2)
    }

    @Test(arguments: [202, 403])
    func samePublicationRecoveryRebuildsSuggestionsFromNewScores(status: Int) async throws {
        let transport = AKSuggestionsTransport(fixture: .rivals)
        let page = AKSuggestionsController(context: try akSuggestionsContext(.rivals, transport: transport))
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        _ = try await akSuggestionsWaitForCategory(page, "song_rival_spotlight_fixture-rival-1")
        let publication = page.session.publicationRevision
        let generation = page.renderedMixGeneration
        await transport.changeProfile(status: status, fixture: .rivals)
        await page.session.refreshSelectedPlayer()
        try await akJourneyAwait { page.scroll.isHidden && page.table.numberOfRows == 0 }
        let retry = try #require(akSuggestionsView(page.view, "fst.status.retry") as? NSButton)
        #expect(retry.accessibilityLabel() == "Retry" && retry.isEnabled)
        await transport.changeProfile(status: 200, fixture: .nearFC)
        try akJourneyPress(retry)
        try await akJourneyAwait {
            page.session.playerLoadState == .available && !page.scroll.isHidden
                && page.renderedMixGeneration > generation
        }
        let heading = try await akSuggestionsWaitForCategory(page, "near_fc_any")
        let row = try akSuggestionsNativeRow(page, heading.index + 1)
        #expect(page.session.publicationRevision == publication)
        #expect(!page.links.sections.contains { $0.id.hasPrefix("song_rival_") })
        #expect(row.accessibilityLabel()?.contains("accuracy 95.5 percent") == true)
        #expect(!akJourneyAX(page.view).contains { $0.id == "fst.status.retry" })
    }

    /// One category owns the rival heading; every native row stays named and actionable.
    @Test(arguments: [390, 700])
    func spotlightRowsKeepNativeReadingOrderAndTargets(width: Int) async throws {
        let navigator = AKSuggestionsNavigator()
        let page = AKSuggestionsController(context: try akSuggestionsContext(.rivals, navigator: navigator))
        let window = akJourneyWindow(page, size: CGSize(width: width, height: 720))
        defer { window.close() }
        let heading = try await akSuggestionsWaitForCategory(page, "song_rival_spotlight_fixture-rival-1")
        #expect(heading.cell.accessibilityLabel() == "Rival Spotlight: Fixture Rival")
        #expect(heading.cell.accessibilityRoleDescription() == "heading")
        #expect(akJourneyAX(heading.cell).contains { $0.id == "fst.suggestions.category.song_rival_spotlight_fixture-rival-1.subtitle" && $0.isElement })
        #expect(SuggestionRowLayout.rivalDeltaAccessibilityLabel(delta: 3, rivalName: AKSuggestionsFixture.rival) ==
                "3 ranks ahead of Fixture Rival")
        #expect(SuggestionRowLayout.rivalDeltaAccessibilityLabel(delta: -1, rivalName: AKSuggestionsFixture.rival) ==
                "1 rank behind Fixture Rival")
        var rows: [(index: Int, cell: AKRivalsCell)] = []
        for song in [0, 1] {
            let row = try #require(akSuggestionsRow(page, after: heading.index, song: song))
            #expect(row.cell.accessibilityRole() == .button)
            let label = try #require(row.cell.accessibilityLabel())
            #expect(label.contains("Fixture Song \(song)") && label.contains("Synthetic Quartet") && label.contains("Lead"))
            #expect(label.contains(song == 0 ? "3 ranks ahead of Fixture Rival" : "1 rank behind Fixture Rival"))
            #expect(label.components(separatedBy: "Fixture Rival").count - 1 == 1)
            #expect(row.cell.accessibilityPerformPress())
            akSuggestionsHasNoInternalAction(row.cell)
            let fields = akSuggestionsFields(row.cell)
            let detail = try #require(fields.first { $0.stringValue == (song == 0 ? "+3 · Lead" : "-1 · Lead") })
            #expect(!detail.isHidden)
            let frame = page.table.rect(ofRow: row.index)
            #expect(frame.height >= 48 && frame.width >= 300)
            rows.append(row)
        }
        let expectedSongs = try [0, 1].map { song in
            try #require(page.session.committedCatalog?.catalog.songs.first { $0.songId == "fixture-\(song)" })
        }
        #expect(navigator.pushed == expectedSongs.map { .songDetail($0) })
        #expect(heading.index < rows[1].index && rows[1].index < rows[0].index)
        #expect(page.table.rect(ofRow: rows[1].index).maxY <= page.table.rect(ofRow: rows[0].index).minY + 0.5)
        let headingRow = try akSuggestionsNativeRow(page, heading.index)
        let firstRow = try akSuggestionsNativeRow(page, rows[1].index)
        let lastRow = try akSuggestionsNativeRow(page, rows[0].index)
        #expect(headingRow.accessibilityRoleDescription() == "heading")
        #expect(firstRow.accessibilityRole() == .button && lastRow.accessibilityRole() == .button)
        let visible = page.table.rows(in: page.scroll.contentView.bounds)
        try #require(visible.location != NSNotFound && visible.length > 0)
        #expect(visible.location <= heading.index && visible.location + visible.length > rows[0].index)
        let native = (visible.location..<min(page.table.numberOfRows, visible.location + visible.length)).flatMap { index in
            (page.table.view(atColumn: 0, row: index, makeIfNecessary: false) as? AKRivalsCell).map(akJourneyAX) ?? []
        }
        let headingAX = try #require(native.firstIndex { $0.id == "fst.suggestions.category.song_rival_spotlight_fixture-rival-1" })
        let firstAX = try #require(native.firstIndex { $0.id == "fst.suggestions.row.fixture-1|Solo_Guitar" })
        let lastAX = try #require(native.firstIndex { $0.id == "fst.suggestions.row.fixture-0|Solo_Guitar" })
        #expect(headingAX < firstAX && firstAX < lastAX)
        let pageAX = akJourneyAX(page.view)
        #expect(pageAX.contains { $0.id == "fst.suggestions.category.song_rival_spotlight_fixture-rival-1" })
        #expect(pageAX.contains { $0.id == "fst.suggestions.row.fixture-0|Solo_Guitar" })
        #expect(akJourneyNamedControls(pageAX).isEmpty)
        #expect(SuggestionRowLayout.forCategory("song_rival_spotlight_fixture-rival-1")
            .stacksMetadata(regularWidth: true, accessibilitySize: true, showsStars: false))
    }

    /// Rival rows are data-backed native cells; the mixed family retains full badges and signed deltas.
    @Test func battlegroundRowsKeepFullRivalBadgesAndSignedDeltas() async throws {
        let page = AKSuggestionsController(context: try akSuggestionsContext(.rivals))
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        let heading = try await akSuggestionsWaitForCategory(page, "song_rival_battleground")
        #expect(heading.cell.accessibilityLabel() == "Battleground Songs")
        for (song, rival, delta) in [(0, AKSuggestionsFixture.otherRival, "+1"), (1, AKSuggestionsFixture.rival, "-1")] {
            let row = try #require(akSuggestionsRow(page, after: heading.index, song: song))
            let label = try #require(row.cell.accessibilityLabel())
            #expect(label.contains(rival) && label.contains(delta == "+1" ? "1 rank ahead" : "1 rank behind") && label.contains("Lead"))
            #expect(label.components(separatedBy: rival).count - 1 == 1)
            #expect(!label.contains("\u{2026}"))
            let field = try #require(akSuggestionsFields(row.cell).first { $0.stringValue.contains(rival) })
            #expect(field.stringValue.contains(delta) && !field.isHidden)
            #expect(row.cell.accessibilityRole() == .button)
        }
    }

    /// The named Climb Past heading and actionable native rows come from the real generator.
    @Test func climbPastHeadingPrecedesNamedRivalRows() async throws {
        let page = AKSuggestionsController(context: try akSuggestionsContext(.rivals))
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        let heading = try await akSuggestionsWaitForCategory(page, "song_rival_pct_push")
        let title = try #require(heading.cell.accessibilityLabel())
        #expect(title.hasPrefix("Climb Past "))
        #expect(heading.cell.accessibilityRoleDescription() == "heading")
        let row = try akSuggestionsNativeRow(page, heading.index + 1)
        #expect(row.accessibilityRole() == .button && row.accessibilityPerformPress())
        #expect(row.accessibilityLabel()?.contains("1 rank behind Fixture Rival") == true)
        #expect(page.table.rect(ofRow: heading.index + 1).height >= 48)
        #expect(!SuggestionRowLayout.showsRivalName(categoryKey: "song_rival_pct_push"))
        #expect(SuggestionRowLayout.rivalDeltaAccessibilityLabel(delta: -1, rivalName: "Fixture Rival") == "1 rank behind Fixture Rival")
    }

    /// Near-FC and variety rows retain their native song and chart boundaries without invented scores.
    @Test(arguments: [AKSuggestionsFixture.nearFC, .variety])
    func nativeDiscoveryRowsPreserveTheirSongAndMetadataBoundaries(fixture: AKSuggestionsFixture) async throws {
        let page = AKSuggestionsController(context: try akSuggestionsContext(fixture))
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 720))
        defer { window.close() }
        let key = fixture == .nearFC ? "near_fc_any" : "variety_pack"
        let heading = try await akSuggestionsWaitForCategory(page, key)
        let row = try akSuggestionsNativeRow(page, heading.index + 1)
        let label = try #require(row.accessibilityLabel())
        #expect(label.contains("Fixture Song"))
        #expect(label.contains(fixture == .variety ? "Artist" : "Synthetic Quartet"))
        #expect(row.accessibilityRole() == .button && row.accessibilityPerformPress())
        if fixture == .nearFC {
            #expect(label.contains("Lead"))
            #expect(!SuggestionRowLayout.showsStars(categoryKey: "near_fc_any"))
        } else {
            #expect(!label.contains("Lead") && !label.contains("Drums") && !label.contains("%") && !label.contains("stars"))
        }
    }

    @Test func leavingBeforeQueuedContinuationStartsPreservesTheVisibleMix() async throws {
        let page = AKSuggestionsController(context: try akSuggestionsContext(.variety))
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 520))
        defer { window.close() }
        try await akJourneyAwait { page.groupRows.count >= 3 && page.table.numberOfRows > 8 }
        let initial = page.groupRows.map(\.id)
        let count = page.table.numberOfRows
        page.table.scrollRowToVisible(count - 1)
        page.continuationIfNearEnd()
        page.viewDidDisappear()
        await Task.yield()
        #expect(page.table.numberOfRows == count && page.groupRows.map(\.id) == initial)
        page.viewWillAppear()
        try await akJourneyAwait { page.table.numberOfRows > count || akSuggestionsFooter(page)?.isHidden == false }
        #expect(page.groupRows.map(\.id).starts(with: initial))
        #expect(!page.scroll.isHidden && akJourneyAX(page.view).contains { $0.id.hasPrefix("fst.suggestions.") })
    }

    /// Paging retains earlier row IDs and the live reading position across a native return.
    @Test func pagingKeepsEarlierRowsAndTheNativeReadingPosition() async throws {
        let page = AKSuggestionsController(context: try akSuggestionsContext(.variety))
        let window = akJourneyWindow(page, size: CGSize(width: 700, height: 520))
        defer { window.close() }
        try await akJourneyAwait { page.groupRows.count >= 3 && page.table.numberOfRows > 8 }
        let initial = page.groupRows.map(\.id)
        let last = page.table.numberOfRows - 1
        page.table.scrollRowToVisible(last)
        page.view.layoutSubtreeIfNeeded()
        let before = page.table.numberOfRows
        page.continuationIfNearEnd()
        try await akJourneyAwait { page.table.numberOfRows > before || akSuggestionsFooter(page)?.isHidden == false }
        #expect(page.groupRows.map(\.id).starts(with: initial))
        if let footer = akSuggestionsFooter(page), !footer.isHidden {
            #expect(footer.accessibilityIdentifier() == "fst.suggestions.start-new-mix")
            #expect(footer.accessibilityLabel() == "Start New Mix")
        } else {
            #expect(page.table.numberOfRows > before)
        }
        let anchor = page.table.rows(in: page.scroll.contentView.bounds).location
        try #require(anchor != NSNotFound)
        let origin = page.scroll.contentView.bounds.origin
        let rendered = page.groupRows.map(\.id)
        page.viewDidDisappear()
        page.viewWillAppear()
        try await akJourneyAwait { page.groupRows.map(\.id) == rendered && !page.scroll.isHidden }
        #expect(page.scroll.contentView.bounds.origin == origin)
        #expect(page.groupRows.map(\.id).starts(with: initial))
    }

    /// The native sheet exposes defaults, disabled charts and per-chart overrides as real controls.
    @Test func nativeFilterExposesDefaultsOverridesAndEmptyInstrumentSections() throws {
        let context = try akSuggestionsContext(.variety)
        var saved = SuggestionFilterSettings.defaults()
        let sheet = AKSuggestionsFilterController(applied: saved, instruments: [.lead, .bass, .drums], context: context) { saved = $0 }
        let window = akJourneyWindow(sheet, size: CGSize(width: 560, height: 640))
        defer { window.close() }
        let headings = akSuggestionsFields(sheet.view).map(\.stringValue)
        #expect(headings.contains("Instruments") && headings.contains("General") && headings.contains("Instrument-Specific"))
        let leadID = "fst.suggestions.filter.instrument.Solo_Guitar"
        let bassID = "fst.suggestions.filter.instrument.Solo_Bass"
        let nearID = "fst.suggestions.filter.type.nearFC"
        let picker = try #require(akSuggestionsView(sheet.view, "fst.suggestions.filter.instrument-picker") as? NSPopUpButton)
        #expect(picker.itemTitles == ["Choose Instrument", "Lead", "Bass", "Drums"])
        #expect(picker.indexOfSelectedItem == 0)
        for id in [leadID, bassID, nearID] {
            let toggle = try #require(akSuggestionsView(sheet.view, id) as? AKSettingsToggle)
            #expect(toggle.accessibilityRole() == .checkBox && (toggle.accessibilityValue() as? NSNumber)?.boolValue == true)
        }
        let bass = try #require(akSuggestionsView(sheet.view, bassID) as? AKSettingsToggle)
        #expect(bass.accessibilityPerformPress())
        #expect(!saved.isInstrumentEnabled(.bass))
        let near = try #require(akSuggestionsView(sheet.view, nearID) as? AKSettingsToggle)
        #expect(near.accessibilityPerformPress())
        #expect(!saved.isGlobalEnabled(.nearFC))
        picker.selectItem(at: 1)
        #expect(picker.sendAction(picker.action, to: picker.target))
        let leadNearID = "fst.suggestions.filter.type.Solo_Guitar.nearFC"
        let leadNear = try #require(akSuggestionsView(sheet.view, leadNearID) as? AKSettingsToggle)
        #expect((leadNear.accessibilityValue() as? NSNumber)?.boolValue == false)
        #expect(leadNear.accessibilityPerformPress())
        #expect(saved.isGlobalEnabled(.nearFC) && saved.isTypeEnabled(.nearFC, instrument: .lead))
        let changedLeadNear = try #require(akSuggestionsView(sheet.view, leadNearID) as? AKSettingsToggle)
        #expect(changedLeadNear.accessibilityPerformPress())
        #expect(saved.isActive() && !saved.isGlobalEnabled(.nearFC) && !saved.isTypeEnabled(.nearFC, instrument: .lead))
        let reset = try #require(akSuggestionsView(sheet.view, "fst.suggestions.filter.reset") as? NSButton)
        try akJourneyPress(reset)
        #expect(!saved.isActive() && picker.indexOfSelectedItem == 1)
        #expect(akSuggestionsView(sheet.view, leadNearID) is AKSettingsToggle)
        let restoredLeadNear = try #require(akSuggestionsView(sheet.view, leadNearID) as? AKSettingsToggle)
        #expect((restoredLeadNear.accessibilityValue() as? NSNumber)?.boolValue == true)
        #expect(saved.isInstrumentEnabled(.bass) && saved.isGlobalEnabled(.nearFC))

        let empty = AKSuggestionsFilterController(applied: .defaults(), instruments: [], context: context) { _ in }
        let emptyWindow = akJourneyWindow(empty, size: CGSize(width: 560, height: 640))
        defer { emptyWindow.close() }
        let emptyHeadings = akSuggestionsFields(empty.view).map(\.stringValue)
        #expect(emptyHeadings.contains("General") && !emptyHeadings.contains("Instruments") && !emptyHeadings.contains("Instrument-Specific"))
        #expect(akSuggestionsView(empty.view, "fst.suggestions.filter.instrument-picker") == nil)
        #expect(akSuggestionsView(empty.view, nearID) is AKSettingsToggle)
        #expect(akSuggestionsView(empty.view, "fst.suggestions.filter.reset") is NSButton)
    }

    /// The denied and selected native page states are visible, distinct from the model-only assertions.
    @Test(arguments: ["fixture-denied", "fixture-player-1"])
    func nativeSelectedPlayerStatesAreVisible(identity: String) async throws {
        let (session, storage, suite) = try await suggestionsFixtureSession(identity: identity)
        defer { if let suite { storage?.removePersistentDomain(forName: suite) } }
        await session.refreshSelectedPlayer()
        let page = AKSuggestionsController(context: AKContext(model: MacAppModel(session: session, storage: nil),
                                                              navigator: nil, section: .suggestions))
        let window = akJourneyWindow(page)
        defer { window.close() }
        if identity == "fixture-denied" {
            #expect(session.playerLoadState.isFailure)
            try await akJourneyAwait { akSuggestionsView(page.view, "fst.status") != nil }
            let state = try #require(akSuggestionsView(page.view, "fst.status"))
            #expect(state.accessibilityLabel() == "Could Not Load Player")
            #expect(page.scroll.isHidden)
            let retry = try #require(akSuggestionsView(page.view, "fst.status.retry") as? NSButton)
            #expect(retry.title == "Retry" && !retry.isHidden)
        } else {
            #expect(session.playerLoadState == .available)
            try await akJourneyAwait {
                page.selectionCount > 0 || akSuggestionsView(page.view, "fst.status")?.accessibilityLabel() == "No Suggestions"
            }
            if page.selectionCount > 0 {
                #expect(!page.scroll.isHidden)
                #expect(akJourneyAX(page.view).contains { $0.id.hasPrefix("fst.suggestions.category.") })
            } else {
                #expect(akSuggestionsView(page.view, "fst.status")?.accessibilityLabel() == "No Suggestions")
            }
        }
    }
}

private extension SelectedPlayerLoadState {
    var isFailure: Bool { if case .failed = self { return true }; return false }
}
#endif
