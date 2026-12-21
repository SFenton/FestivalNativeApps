#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Fixtures

private actor AKEquivalenceTransport: HTTPTransport {
    private let upstream = URLSessionHTTPTransport()
    private var requests: [String: Int] = [:]
    let scores: [Int]
    let historyStatus: Int
    let leaderboardSeasons: Bool
    let historySeasons: Bool

    init(scores: [Int] = [850_000, 700_000, 600_000], historyStatus: Int = 200, leaderboardSeasons: Bool = false,
         historySeasons: Bool = false) {
        self.scores = scores
        self.historyStatus = historyStatus
        self.leaderboardSeasons = leaderboardSeasons
        self.historySeasons = historySeasons
    }

    func count(_ path: String) -> Int { requests[path, default: 0] }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true else {
            throw FestivalAPIError.forbiddenRequestHeader
        }
        let path = url.path
        requests[path, default: 0] += 1
        if path.hasPrefix("/api/player/fixture-equivalence-notify-"), path.hasSuffix("/notifications") {
            let account = String(path.split(separator: "/")[2])
            let publication = try #require(request.value(forHTTPHeaderField: "X-FST-Publication-Id"))
            let items = (0..<3).map { index in
                let kind = ["player_song_rank_improved", "player_fc_achieved", "player_first_score"][index]
                let instrument = ["Solo_Guitar", "Solo_Bass", "Solo_Drums"][index]
                let rank = index == 0 ? #","oldRank":42,"newRank":10"# : ""
                let payload = index == 2 ? #","payload":{"coalescedInstruments":["Solo_Drums","Solo_Vocals"],"coalescedEvents":[{"eventKind":"player_first_score","instrument":"Solo_Drums","newNumeric":250000},{"eventKind":"player_stars_improved","instrument":"Solo_Vocals","oldNumeric":4,"newNumeric":5}]}"# : ""
                return """
                {"eventId":\(index + 1),"notificationGuid":"\(account)-\(index)","accountId":"\(account)",
                 "eventKind":"\(kind)","songId":"fixture-pulse","instrument":"\(instrument)"
                 \(rank)\(payload),"detectedAt":"2024-01-0\(5 - index)T00:00:00Z","expiresAt":"2024-02-05T00:00:00Z"}
                """
            }.joined(separator: ",")
            return HTTPResult(status: 200, data: Data("""
            {"generatedAt":"2024-01-05T00:00:00Z","expiresAfterHours":72,"sourceRunId":1,
             "sourceCompletedAt":"2024-01-05T00:00:00Z","notificationsGenerated":true,"items":[\(items)]}
            """.utf8), headers: ["X-FST-Publication-Id": publication])
        }
        if leaderboardSeasons, path == "/api/leaderboard/fixture-pulse/Solo_Guitar" {
            let publication = try #require(request.value(forHTTPHeaderField: "X-FST-Publication-Id"))
            let entries = (0..<3).map { index in
                let season = index == 0 ? #","season":9"# : index == 1 ? #","season":8"# : ""
                return """
                {"accountId":"fixture-season-\(index)","displayName":"Fixture Player \(index)","score":\(90000 - index * 100),
                 "rank":\(index + 1),"accuracy":980000,"isFullCombo":false,"stars":5\(season)}
                """
            }.joined(separator: ",")
            return HTTPResult(status: 200, data: Data("""
            {"songId":"fixture-pulse","instrument":"Solo_Guitar","count":3,"localEntries":3,"totalEntries":3,
             "showLeaderboardEntryTotals":true,"entries":[\(entries)]}
            """.utf8), headers: ["X-FST-Publication-Id": publication])
        }
        if path == "/api/player/fixture-player-1/history" {
            let publication = try #require(request.value(forHTTPHeaderField: "X-FST-Publication-Id"))
            let headers = ["X-FST-Publication-Id": publication]
            if historyStatus == 202 {
                return HTTPResult(status: 202, data: Data("""
                {"accountId":"fixture-player-1","status":"syncing","notYetPublished":true,"count":0,"history":[]}
                """.utf8), headers: headers)
            }
            if historyStatus == 404 { return HTTPResult(status: 404, data: Data(), headers: headers) }
            let entries = scores.enumerated().map { index, score in
                let day = index + 1
                let seasons: [Int?] = [9, 8, 0, -1, nil]
                let season = historySeasons ? (seasons.indices.contains(index) ? seasons[index] : nil) : (index == 0 ? 9 : 8)
                let seasonField = season.map { #","season":\#($0)"# } ?? ""
                return """
                {"songId":"fixture-pulse","instrument":"Solo_Guitar","newScore":\(score),"newRank":\(index + 4),
                 "accuracy":\(index == 0 ? 991200 : index == 1 ? 954500 : 900000),"isFullCombo":\(index == 0),
                 "changedAt":"2024-01-\(String(format: "%02d", day))T00:00:00Z"\(seasonField)}
                """
            }.joined(separator: ",")
            return HTTPResult(status: 200, data: Data("""
            {"accountId":"fixture-player-1","count":\(scores.count),"history":[\(entries)]}
            """.utf8), headers: headers)
        }
        return try await upstream.send(request)
    }
}

@MainActor
private func akEquivalenceSession(account: String? = nil, transport: AKEquivalenceTransport? = nil) async throws -> FestivalSession {
    _ = NSApplication.shared
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: transport ?? AKEquivalenceTransport())
    let suite = try #require(UserDefaults(suiteName: "fst.tests.ak-sheets-equivalence.\(UUID().uuidString)"))
    if let account {
        let identity = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: account, displayName: "Fixture Player 1"))
        suite.set(try JSONEncoder().encode(identity), forKey: SelectedPlayerIdentity.storageKey)
    }
    return FestivalSession(factory: { client }, selectionStorage: suite)
}

@MainActor
private final class AKEquivalenceNavigator: AKNavigating {
    let context: AKContext
    init(_ session: FestivalSession, surface: AKSurface = .page) {
        context = akEquivalenceContext(session, surface: surface)
        context.navigator = self
    }
    var pushed: [AppRoute] = []
    var popover: NSViewController?
    var dismissed = 0
    func push(_ route: AppRoute) { pushed.append(route) }
    func pop() {}
    func select(_ section: FestivalSection) {}
    func replaceTop(with route: AppRoute) {}
    func selectDetail(_ route: AppRoute) {}
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) {}
    func dismissSheet() { dismissed += 1 }
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {}
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) { popover = controller }
}

@MainActor
private func akEquivalenceContext(_ session: FestivalSession, surface: AKSurface = .sheet) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, surface: surface)
}

@MainActor
private func akEquivalenceViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(akEquivalenceViews) }

@MainActor
private func akEquivalenceView(_ root: NSView, _ id: String) -> NSView? {
    root.layoutSubtreeIfNeeded()
    return akEquivalenceViews(root).first { $0.accessibilityIdentifier() == id }
}

@MainActor
private func akEquivalenceText(_ root: NSView) -> [String] {
    akEquivalenceViews(root).compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty }
}

@MainActor
private func akEquivalenceScope(_ field: NSSearchField, _ query: String, in sheet: AKSearchSheetController) {
    field.stringValue = query
    sheet.controlTextDidChange(Notification(name: Notification.Name("AKSheetsEquivalence"), object: field))
}

@MainActor
private func akEquivalenceProfileTable(_ sheet: AKSearchSheetController) throws -> AKSheetsTable {
    try #require(akEquivalenceViews(sheet.view).compactMap { $0 as? AKSheetsTable }.first)
}

@MainActor
private func akEquivalenceProfileRow(_ table: AKSheetsTable, _ id: String) -> NSView? {
    guard let row = table.rows.firstIndex(where: { $0.id == id }) else { return nil }
    return table.table.view(atColumn: 0, row: row, makeIfNecessary: true)
}

@MainActor
private func akEquivalenceBandRow(_ table: AKSheetsTable, _ id: String) throws -> NSView {
    let index = try #require(table.rows.firstIndex {
        if case let .band(entry, _) = $0 { return entry.id == id }
        return false
    })
    let columns = table.table.tableColumns.count
    let row = try #require(table.table.view(atColumn: index % columns, row: index / columns, makeIfNecessary: true))
    row.layoutSubtreeIfNeeded()
    return row
}

@MainActor
private func akEquivalenceBandMember(_ row: NSView, _ name: String) throws -> (field: NSTextField, line: NSStackView, icons: [NSImageView]) {
    let field = try #require(akEquivalenceViews(row).compactMap { $0 as? NSTextField }.first { $0.stringValue == name })
    let line = try #require(field.superview as? NSStackView)
    return (field, line, akEquivalenceViews(line).compactMap { $0 as? NSImageView })
}

@MainActor
private func akEquivalenceBandBelow(_ row: NSView, _ first: CGRect, _ second: CGRect) -> Bool {
    row.isFlipped ? first.maxY <= second.minY + 1 : first.minY >= second.maxY - 1
}

@MainActor
private func akEquivalenceBand(_ id: String, names: [String], instruments: [[String]], count: Int) throws -> PlayerBandEntry {
    let members = names.enumerated().map { index, name in
        ["accountId": "\(id)-\(index)", "displayName": name, "instruments": instruments[index]] as [String: Any]
    }
    let data = try JSONSerialization.data(withJSONObject: [
        "bandId": id, "teamKey": "\(id)-team", "bandType": "Band_Duets", "appearanceCount": count, "members": members,
    ])
    return try JSONDecoder().decode(PlayerBandEntry.self, from: data)
}

@MainActor
private func akEquivalenceIndex(_ nodes: [AKJourneyAXNode], _ id: String) throws -> Int {
    try #require(nodes.firstIndex { $0.id == id }, "Missing \(id): \(nodes.map(\.id))")
}

@MainActor
private func akEquivalenceSong(_ session: FestivalSession) async throws -> Song {
    try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
}

// MARK: - Search and profile sheets

@MainActor
@Suite(.serialized)
struct AKSheetsEquivalenceTests {
    @Test(arguments: [false, true])
    func searchBandResultsUseSharedMembersAndOneActionInBothPickers(profile: Bool) async throws {
        let session = try await akEquivalenceSession()
        let navigator = AKEquivalenceNavigator(session, surface: .sheet)
        let sheet = try #require((profile ? AKSheets.profile(context: navigator.context) : AKSheets.search(context: navigator.context))
            as? AKSearchSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: profile ? 560 : 880, height: 680))
        defer { window.close() }
        let prefix = profile ? "fst.profile" : "fst.global-search"
        let field = try #require(akEquivalenceView(sheet.view, "\(prefix).\(profile ? "search" : "field")") as? NSSearchField)
        let scopes = try #require(akEquivalenceView(sheet.view, "\(prefix).scope") as? NSSegmentedControl)
        scopes.selectedSegment = try #require(sheet.model.targets.scopes.firstIndex(of: .bands))
        #expect(scopes.sendAction(scopes.action, to: scopes.target))
        akEquivalenceScope(field, "Fixture", in: sheet)
        let table = try akEquivalenceProfileTable(sheet)
        try await akJourneyAwait { sheet.model.bandState == .ready && !sheet.model.bands.isEmpty && !table.isHidden }
        table.layoutSubtreeIfNeeded()
        let entry = try #require(sheet.model.bands.first { $0.id == "fixture-band-1" })
        let row = try akEquivalenceBandRow(table, entry.id)
        let first = try akEquivalenceBandMember(row, "Fixture Player 1")
        let second = try akEquivalenceBandMember(row, "Fixture Player 2")
        #expect(first.icons.count == 1 && second.icons.count == 1)
        #expect(first.line.orientation == .horizontal && second.line.orientation == .horizontal)
        let lead = try #require(InstrumentIcon.menuPlatformImage(for: .lead, keyboard: false, side: 22))
        let bass = try #require(InstrumentIcon.menuPlatformImage(for: .bass, keyboard: false, side: 22))
        #expect(first.icons.first?.image?.tiffRepresentation == lead.tiffRepresentation)
        #expect(second.icons.first?.image?.tiffRepresentation == bass.tiffRepresentation)
        let firstFrame = first.field.convert(first.field.alignmentRect(forFrame: first.field.bounds), to: row)
        let secondFrame = second.field.convert(second.field.alignmentRect(forFrame: second.field.bounds), to: row)
        #expect(abs(firstFrame.minX - secondFrame.minX) <= 1)
        #expect(akEquivalenceBandBelow(row, firstFrame, secondFrame))
        let other = try #require(sheet.model.bands.first { $0.id == "fixture-band-2" })
        let otherRow = try akEquivalenceBandRow(table, other.id)
        let otherMember = try akEquivalenceBandMember(otherRow, "Fixture Player 1")
        let otherFrame = otherMember.field.convert(otherMember.field.alignmentRect(forFrame: otherMember.field.bounds), to: otherRow)
        #expect(abs(firstFrame.minX - otherFrame.minX) <= 1)
        for member in [first, second] {
            let name = member.field.convert(member.field.alignmentRect(forFrame: member.field.bounds), to: row)
            let icon = try #require(member.icons.first)
            let frame = icon.convert(icon.bounds, to: row)
            #expect(frame.minX >= name.maxX && abs(frame.midY - name.midY) < 3)
            #expect(!icon.isAccessibilityElement())
        }
        let count = try #require(akEquivalenceViews(row).compactMap { $0 as? NSTextField }.first { $0.stringValue == "12 songs together" })
        #expect(akEquivalenceBandBelow(row, secondFrame, count.convert(count.bounds, to: row)))
        #expect(!akEquivalenceText(row).contains(entry.membersLabel))
        let expected = AKProfileUI.bandRowHeight(entry, width: row.bounds.width, scale: 1)
        #expect(row.bounds.height >= expected - 1)
        if profile { #expect(abs(row.bounds.height - expected) <= 1) }
        #expect(row.bounds.width > 280 && row.bounds.height >= 48)
        let nodes = akJourneyAX(row).filter { $0.isElement && !$0.name.isEmpty }
        #expect(nodes.count == 1)
        #expect(nodes.first?.id == "\(prefix).result.band")
        #expect(nodes.first?.role == "AXButton" && nodes.first?.enabled == true)
        #expect(nodes.first?.name == "Fixture Player 1 + Fixture Player 2. 12 songs together")
        #expect(row.accessibilityPerformPress())
        #expect(navigator.pushed == [.band(bandId: entry.bandId, name: entry.membersLabel, bandType: entry.bandType, teamKey: entry.teamKey)])
        #expect(navigator.dismissed == 1)
    }

    @Test func searchBandReflowStacksWholeRostersAndReusedCellsDiscardOldContent() throws {
        let long = try akEquivalenceBand("search-band-long", names: ["An Extremely Long Member Name That Should Wrap", "Second Member"],
            instruments: [["Solo_Guitar", "Solo_Bass", "Solo_Drums", "Solo_Vocals", "Solo_PeripheralGuitar", "Solo_PeripheralBass"],
                          ["Solo_Drums"]], count: 42)
        let replacement = try akEquivalenceBand("search-band-new", names: ["New First", "New Second"],
            instruments: [["Solo_Bass"], []], count: 7)
        let table = AKSheetsTable()
        table.allowsColumns = true
        table.reflow.reduceMotion = { true }
        let host = NSViewController()
        host.view = table
        let window = akJourneyWindow(host, size: CGSize(width: 880, height: 500))
        defer { window.close() }
        table.setRows([.band(long, "fst.global-search.result.band"), .band(replacement, "fst.global-search.result.band")])
        var opened: [String] = []
        table.activated = { opened.append($0.identity) }
        table.layoutSubtreeIfNeeded()
        #expect(table.table.tableColumns.count == 2)
        let wide = try akEquivalenceBandRow(table, long.id)
        let wideSize = wide.bounds.size
        let wideMember = try akEquivalenceBandMember(wide, long.members[0].resolvedName)
        let wideSecond = try akEquivalenceBandMember(wide, "Second Member")
        #expect(wideMember.line.orientation == .horizontal && wideSecond.line.orientation == .horizontal)
        #expect(wideMember.icons.count == 6 && wideSecond.icons.count == 1)
        #expect(abs(wide.bounds.height - AKProfileUI.bandRowHeight(long, width: wide.bounds.width, scale: 1)) <= 1)
        #expect(table.focusFirstResult())
        try akChromeKey(window, "right")
        let right = try akEquivalenceBandRow(table, replacement.id)
        #expect(right.isAccessibilitySelected() && !wide.isAccessibilitySelected())
        #expect(opened.isEmpty)
        host.preferredContentSize = NSSize(width: 650, height: 500)
        window.setContentSize(host.preferredContentSize)
        window.layoutIfNeeded()
        table.layoutSubtreeIfNeeded()
        #expect(table.table.tableColumns.count == 2)
        let narrow = try akEquivalenceBandRow(table, long.id)
        let narrowMember = try akEquivalenceBandMember(narrow, long.members[0].resolvedName)
        let narrowSecond = try akEquivalenceBandMember(narrow, "Second Member")
        #expect(narrowMember.line.orientation == .vertical && narrowSecond.line.orientation == .vertical)
        #expect(narrow.bounds.width < wideSize.width)
        #expect(narrow.bounds.height > wideSize.height)
        #expect(abs(narrow.bounds.height - AKProfileUI.bandRowHeight(long, width: narrow.bounds.width, scale: 1)) <= 1)
        let name = narrowSecond.field.convert(narrowSecond.field.alignmentRect(forFrame: narrowSecond.field.bounds), to: narrow)
        let icon = try #require(narrowSecond.icons.first)
        let iconFrame = icon.convert(icon.bounds, to: narrow)
        #expect(abs(name.minX - iconFrame.minX) <= 1 && akEquivalenceBandBelow(narrow, name, iconFrame))
        #expect(try akEquivalenceBandRow(table, replacement.id).isAccessibilitySelected())
        #expect(narrow.layer?.animation(forKey: AKReflow.key) == nil)
        host.preferredContentSize = NSSize(width: 620, height: 500)
        window.setContentSize(host.preferredContentSize)
        window.layoutIfNeeded()
        table.layoutSubtreeIfNeeded()
        #expect(table.table.tableColumns.count == 1)
        let selected = try akEquivalenceBandRow(table, replacement.id)
        #expect(selected.isAccessibilitySelected())
        try akChromeKey(window, "return")
        #expect(opened == ["band.search-band-new"])
        table.setRows([.band(long, "fst.global-search.result.band")])
        table.layoutSubtreeIfNeeded()
        let oldCell = try #require(try akEquivalenceBandRow(table, long.id) as? AKSheetCell)
        oldCell.prepareForReuse()
        oldCell.configure(.band(replacement, "fst.global-search.result.band"), session: nil)
        #expect(akEquivalenceText(oldCell) == ["New First", "New Second", "7 songs together"])
        oldCell.prepareForReuse()
        oldCell.configure(.player(PlayerSearchResult(accountId: "search-player", displayName: "Plain Player"),
                                  "fst.global-search.result.player"), session: nil)
        #expect(akEquivalenceText(oldCell) == ["Plain Player"])
        table.setRows([.band(replacement, "fst.global-search.result.band"), .player(
            PlayerSearchResult(accountId: "search-player", displayName: "Plain Player"), "fst.global-search.result.player")])
        table.layoutSubtreeIfNeeded()
        let reused = try akEquivalenceBandRow(table, replacement.id)
        #expect(akEquivalenceText(reused) == ["New First", "New Second", "7 songs together"])
        #expect(!akEquivalenceText(reused).contains("Second Member"))
        #expect(reused.accessibilityLabel() == "New First + New Second. 7 songs together")
        let player = try #require(table.table.view(atColumn: 0, row: 1, makeIfNecessary: true))
        #expect(player.accessibilityIdentifier() == "fst.global-search.result.player")
        #expect(akEquivalenceText(player) == ["Plain Player"])
        #expect(!akEquivalenceText(player).contains("New Second"))
        #expect(akJourneyAX(reused).filter { $0.isElement && !$0.name.isEmpty }.map(\.id) == ["fst.global-search.result.band"])
    }

    @Test func globalScopeChildrenAreNamedAndTraversedWithTheirNativeSelection() async throws {
        let sheet = try #require(AKSheets.search(context: akEquivalenceContext(try await akEquivalenceSession())) as? AKSearchSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        let scopes = try #require(akEquivalenceView(sheet.view, "fst.global-search.scope") as? NSSegmentedControl)
        let field = try #require(akEquivalenceView(sheet.view, "fst.global-search.field") as? NSSearchField)
        #expect(window.firstResponder === field || (window.firstResponder as? NSTextView)?.isFieldEditor == true)
        #expect(window.firstResponder === field.currentEditor() || window.firstResponder === field)
        let nodes = akJourneyAX(sheet.view)
        let parent = try akEquivalenceIndex(nodes, "fst.global-search.scope")
        #expect(nodes[parent].role == "AXRadioGroup" && nodes[parent].name == "Search Scope")
        let labels = ["All", "Songs", "Players", "Bands"]
        for index in labels.indices {
            scopes.selectedSegment = index
            #expect(scopes.sendAction(scopes.action, to: scopes.target))
            #expect(sheet.model.scope == GlobalSearchScope.allCases[index])
            let children = akJourneyAX(scopes).filter { $0.role == "AXRadioButton" }
            #expect(children.map(\.name) == labels)
            #expect(children.map(\.value) == labels.indices.map { $0 == index ? "1" : "0" })
        }
    }

    @Test func profileFinderKeepsTheStoredIdentityAndNoSeparatePublicCard() async throws {
        for width: CGFloat in [560, 820] {
            let transport = AKEquivalenceTransport()
            let session = try await akEquivalenceSession(account: "fixture-player-1", transport: transport)
            let sheet = try #require(AKSheets.profile(context: akEquivalenceContext(session)) as? AKSearchSheetController)
            let window = akJourneyWindow(sheet, size: CGSize(width: width, height: 680))
            defer { window.close() }
            #expect(session.selectedPlayer?.accountId == "fixture-player-1")
            #expect(await transport.count("/api/account/search") == 0)
            #expect(await transport.count("/api/bands/search") == 0)
            #expect(akEquivalenceView(sheet.view, "fst.profile.search")?.accessibilityLabel() == "Search players and bands")
            #expect(akEquivalenceView(sheet.view, "fst.profile.scope") is NSSegmentedControl)
            #expect(akEquivalenceView(sheet.view, "fst.profile.deselect")?.isHidden == false)
            let nodes = akJourneyAX(sheet.view)
            #expect(!nodes.contains { $0.name == "Public Profile" })
            #expect(!nodes.contains { $0.id.hasPrefix("fst.profile.public") })
            _ = try akJourneyBitmap(window, name: "equivalence-profile-\(Int(width))")
        }
    }

    @Test func profileResultsHaveIndividualNativeRowsAndScopesDoNotRefetch() async throws {
        let transport = AKEquivalenceTransport()
        let session = try await akEquivalenceSession(transport: transport)
        let navigator = AKEquivalenceNavigator(session, surface: .sheet)
        let sheet = try #require(AKSheets.profile(context: navigator.context) as? AKSearchSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 560, height: 680))
        defer { window.close() }
        let field = try #require(akEquivalenceView(sheet.view, "fst.profile.search") as? NSSearchField)
        let scopes = try #require(akEquivalenceView(sheet.view, "fst.profile.scope") as? NSSegmentedControl)
        #expect(scopes.selectedSegment == 0)
        akEquivalenceScope(field, "Fixture", in: sheet)
        let table = try akEquivalenceProfileTable(sheet)
        try await akJourneyAwait {
            sheet.model.playerState == .ready && sheet.model.bandState == .ready
                && akEquivalenceProfileRow(table, "fst.profile.result.fixture-player-1")?.accessibilityIdentifier()
                    == "fst.profile.result.fixture-player-1"
                && akEquivalenceProfileRow(table, "fst.profile.result.fixture-player-2")?.accessibilityIdentifier()
                    == "fst.profile.result.fixture-player-2"
                && akEquivalenceProfileRow(table, "fst.profile.result.band") != nil
                && akJourneyAX(sheet.view).contains { $0.id == "fst.profile.result.fixture-player-1" }
                && akJourneyAX(sheet.view).contains { $0.id == "fst.profile.result.fixture-player-2" }
        }
        #expect(await transport.count("/api/account/search") == 1)
        #expect(await transport.count("/api/bands/search") == 1)
        let nodes = akJourneyReachableAX(sheet.view)
        let first = try akEquivalenceIndex(nodes, "fst.profile.result.fixture-player-1")
        let second = try akEquivalenceIndex(nodes, "fst.profile.result.fixture-player-2")
        #expect(first < second)
        #expect(nodes[first].role == "AXButton" && nodes[first].enabled && nodes[first].name == "Fixture Player 1")
        #expect(nodes[second].role == "AXButton" && nodes[second].enabled && nodes[second].name == "Fixture Player 2")
        #expect(akEquivalenceView(sheet.view, "fst.profile.result.band") != nil)
        let players = try akEquivalenceIndex(nodes, "fst.profile.section.players")
        let bands = try akEquivalenceIndex(nodes, "fst.profile.section.bands")
        #expect(players < first && second < bands)
        #expect(nodes[players].role == "AXHeading" && nodes[bands].role == "AXHeading")
        let firstRow = try #require(akEquivalenceProfileRow(table, "fst.profile.result.fixture-player-1"))
        let secondRow = try #require(akEquivalenceProfileRow(table, "fst.profile.result.fixture-player-2"))
        #expect(firstRow.convert(firstRow.bounds, to: sheet.view).minY > secondRow.convert(secondRow.bounds, to: sheet.view).minY)
        scopes.selectedSegment = 2
        #expect(scopes.sendAction(scopes.action, to: scopes.target))
        #expect(field.placeholderString == "Search bands")
        try await akJourneyAwait {
            akEquivalenceProfileRow(table, "fst.profile.result.band") != nil
                && akEquivalenceView(sheet.view, "fst.profile.result.fixture-player-1") == nil
                && !akJourneyAX(sheet.view).contains { $0.id.hasPrefix("fst.profile.section.") }
        }
        #expect(akEquivalenceView(sheet.view, "fst.profile.result.fixture-player-1") == nil)
        #expect(akEquivalenceView(sheet.view, "fst.profile.result.band") != nil)
        #expect(!table.rows.contains { $0.id.hasPrefix("fst.profile.section.") })
        #expect(!akJourneyAX(sheet.view).contains { $0.id.hasPrefix("fst.profile.section.") })
        scopes.selectedSegment = 1
        #expect(scopes.sendAction(scopes.action, to: scopes.target))
        #expect(field.placeholderString == "Search players")
        try await akJourneyAwait {
            akEquivalenceProfileRow(table, "fst.profile.result.fixture-player-2") != nil
                && akEquivalenceView(sheet.view, "fst.profile.result.band") == nil
                && !akJourneyAX(sheet.view).contains { $0.id.hasPrefix("fst.profile.section.") }
        }
        #expect(akEquivalenceView(sheet.view, "fst.profile.result.fixture-player-1") != nil)
        #expect(akEquivalenceView(sheet.view, "fst.profile.result.band") == nil)
        #expect(!table.rows.contains { $0.id.hasPrefix("fst.profile.section.") })
        #expect(!akJourneyAX(sheet.view).contains { $0.id.hasPrefix("fst.profile.section.") })
        #expect(await transport.count("/api/account/search") == 1)
        #expect(await transport.count("/api/bands/search") == 1)
        #expect(session.selectedPlayer == nil)
        scopes.selectedSegment = 0
        #expect(scopes.sendAction(scopes.action, to: scopes.target))
        try await akJourneyAwait {
            akEquivalenceView(sheet.view, "fst.profile.section.players") != nil
                && akEquivalenceView(sheet.view, "fst.profile.section.bands") != nil
        }
        #expect(await transport.count("/api/account/search") == 1)
        #expect(await transport.count("/api/bands/search") == 1)
        scopes.selectedSegment = 1
        #expect(scopes.sendAction(scopes.action, to: scopes.target))
        try await akJourneyAwait { akEquivalenceView(sheet.view, "fst.profile.result.fixture-player-2") != nil }
        let row = try #require(akEquivalenceView(sheet.view, "fst.profile.result.fixture-player-2"))
        #expect(row.accessibilityPerformPress())
        #expect(navigator.pushed == [.player(accountId: "fixture-player-2", displayName: "Fixture Player 2")])
        #expect(navigator.dismissed == 1)
    }

    @Test func profileClearAndEmptyAreDistinctFromDeniedWithoutChangingSelection() async throws {
        let transport = AKEquivalenceTransport()
        let session = try await akEquivalenceSession(account: "fixture-player-1", transport: transport)
        let sheet = try #require(AKSheets.profile(context: akEquivalenceContext(session)) as? AKSearchSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 560, height: 680))
        defer { window.close() }
        let field = try #require(akEquivalenceView(sheet.view, "fst.profile.search") as? NSSearchField)
        let clear = try #require((field.cell as? NSSearchFieldCell)?.cancelButtonCell)
        akEquivalenceScope(field, "Fixture", in: sheet)
        try await akJourneyAwait { sheet.model.playerState == .ready && sheet.model.bandState == .ready }
        #expect(field.sendAction(clear.action, to: clear.target))
        #expect(field.stringValue.isEmpty && sheet.model.query.isEmpty)
        try await akJourneyAwait { sheet.model.playerState == .idle && sheet.model.bandState == .idle }
        #expect(await transport.count("/api/account/search") == 1)
        #expect(await transport.count("/api/bands/search") == 1)
        #expect(akEquivalenceView(sheet.view, "fst.profile.hint")?.accessibilityLabel()?.contains("players or bands") == true)
        akEquivalenceScope(field, "no-such-profile", in: sheet)
        try await akJourneyAwait {
            sheet.model.query == "no-such-profile" && sheet.model.playerState == .ready && sheet.model.bandState == .ready
                && akEquivalenceView(sheet.view, "fst.profile.hint")?.accessibilityLabel()?.contains("No Results Found") == true
        }
        #expect(akEquivalenceView(sheet.view, "fst.profile.hint") != nil)
        #expect(akEquivalenceView(sheet.view, "fst.profile.players-error") == nil)
        akEquivalenceScope(field, "blocked", in: sheet)
        let table = try akEquivalenceProfileTable(sheet)
        try await akJourneyAwait {
            guard case .failed = sheet.model.playerState else { return false }
            return sheet.model.bandState == .ready && akEquivalenceProfileRow(table, "fst.profile.players-error") != nil
        }
        let failure = try #require(akEquivalenceProfileRow(table, "fst.profile.players-error"))
        #expect(!failure.isHiddenOrHasHiddenAncestor)
        #expect(akJourneyAX(failure).contains { $0.id == "fst.profile.players-error" && $0.role == "AXStaticText" && !$0.name.isEmpty })
        #expect(akEquivalenceView(sheet.view, "fst.profile.hint") == nil)
        #expect(session.selectedPlayer?.accountId == "fixture-player-1")
    }

    @Test func profileToolbarActionNamesAnonymousAndSelectedIdentity() async throws {
        for selected in [false, true] {
            let session = try await akEquivalenceSession(account: selected ? "fixture-player-1" : nil)
            let owner = AKMainWindowController(model: MacAppModel(session: session, storage: nil))
            let window = try #require(owner.window)
            window.isReleasedWhenClosed = false
            window.orderOut(nil)
            defer { owner.close() }
            let toolbar = try #require(window.toolbar)
            try await akJourneyAwait { toolbar.items.contains { $0.itemIdentifier.rawValue == "fst.toolbar.profile" } }
            let item = try #require(toolbar.items.first { $0.itemIdentifier.rawValue == "fst.toolbar.profile" })
            #expect(item.label == (selected ? "Show Statistics for Fixture Player 1" : "Select Profile"))
            #expect(item.toolTip == item.label)
            #expect(item.image?.accessibilityDescription == item.label)
            #expect(item.isEnabled)
        }
    }

    // MARK: - History

    @Test(arguments: [3, 6])
    func songHistoryCardShowsOnlyTheBestFiveAndAnActionOnlyForMore(count: Int) async throws {
        let scores = [850_000, 700_000, 600_000, 500_000, 400_000, 300_000]
        let transport = AKEquivalenceTransport(scores: Array(scores.prefix(count)))
        let session = try await akEquivalenceSession(account: "fixture-player-1", transport: transport)
        let song = try await akEquivalenceSong(session)
        let page = AKSongDetailPage(song: song, context: akEquivalenceContext(session, surface: .page))
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(page.view, "fst.song-detail.history.row.\(min(count, 5) - 1)") != nil }
        let nodes = akJourneyAX(page.view)
        #expect(nodes.contains { $0.id == "fst.song-detail.history.chart" })
        for (index, score) in scores.prefix(min(count, 5)).enumerated() {
            let row = try #require(nodes.first { $0.id == "fst.song-detail.history.row.\(index)" })
            #expect(row.name.contains("score \(score.formatted())"))
            #expect(row.name.contains("best score") == (index == 0))
        }
        #expect(akEquivalenceView(page.view, "fst.song-detail.history.row.5") == nil)
        #expect((akEquivalenceView(page.view, "fst.song-detail.history.view-all") != nil) == (count > 5))
        if count == 3 {
            #expect(nodes.contains { $0.id == "fst.song-detail.history.row.0" && $0.name.contains("current season 9") })
            #expect(nodes.contains { $0.id == "fst.song-detail.history.row.1" && $0.name.contains("season 8") })
        }
    }

    @Test(arguments: [false, true])
    func fullHistoryOrdersEveryScoreAndKeepsNativeRowsAndWholeNumbers(trailing: Bool) async throws {
        let scores = [850_000, 700_000, 600_000, 500_000, 400_000, 300_000]
        let transport = AKEquivalenceTransport(scores: scores)
        let session = try await akEquivalenceSession(account: "fixture-player-1", transport: transport)
        let song = try await akEquivalenceSong(session)
        let page = AKPlayerHistoryViewController(context: akEquivalenceContext(session, surface: trailing ? .trailingPane : .page),
                                                  song: song, instrument: .lead)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 750))
        defer { window.close() }
        try await akJourneyAwait {
            page.table.rows.count == scores.count && scores.indices.allSatisfy { index in
                page.table.view(atColumn: 0, row: index, makeIfNecessary: true)?.accessibilityIdentifier()
                    == "fst.history.row.\(index)"
                    && akJourneyAX(page.view).contains { $0.id == "fst.history.row.\(index)" }
            }
        }
        #expect(page.table.rows.map(\.value) == scores.map { $0.formatted() })
        #expect(page.table.rows.map(\.selected) == [true, false, false, false, false, false])
        let nodes = akJourneyAX(page.view)
        let heading = try akEquivalenceIndex(nodes, trailing ? "fst.history.board-title" : "fst.history.header")
        let rows = try scores.indices.map { try akEquivalenceIndex(nodes, "fst.history.row.\($0)") }
        #expect(rows == rows.sorted() && rows.allSatisfy { $0 > heading })
        #expect(nodes[heading].role == "AXHeading" && nodes[heading].name == (trailing ? "Lead, Score History" : song.title))
        #expect(rows.allSatisfy { nodes[$0].role == "AXStaticText" && !nodes[$0].name.isEmpty })
        #expect(rows.filter { nodes[$0].name.contains("best score") }.count == 1)
        #expect(rows.allSatisfy { nodes[$0].name.contains("score ") })
        if !trailing { #expect(nodes[heading].value == "\(song.artist) · Lead · Score History") }
        #expect(akEquivalenceText(page.view).contains(trailing ? "Score History" : "Lead · Score History"))
        #expect(akEquivalenceText(page.view).filter { $0.contains(song.artist) }.count == (trailing ? 0 : 1))
        for width: CGFloat in [420, 160] {
            page.preferredContentSize = NSSize(width: width, height: 750)
            window.setContentSize(page.preferredContentSize)
            page.view.layoutSubtreeIfNeeded()
            for (index, expected) in [(0, "850,000"), (1, "700,000")] {
                let row = try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true))
                let labels = row.subviews.compactMap { $0 as? NSTextField }
                let score = try #require(labels.first { $0.stringValue == expected })
                let accuracy = try #require(labels.first { $0.stringValue.contains("accuracy") })
                #expect(accuracy.stringValue == (index == 0 ? "99.1% accuracy" : "95.5% accuracy"))
                for label in [score, accuracy] {
                    let font = try #require(label.font)
                    let natural = (label.stringValue as NSString).size(withAttributes: [.font: font])
                    #expect(label.frame.width >= ceil(natural.width))
                    #expect(row.bounds.insetBy(dx: -1, dy: -1).contains(label.frame))
                }
            }
        }
    }

    @Test(arguments: [false, true])
    func fullHistoryNativeRootAndRowsGrowWithoutClipping(trailing: Bool) async throws {
        let transport = AKEquivalenceTransport()
        let session = try await akEquivalenceSession(account: "fixture-player-1", transport: transport)
        let song = try await akEquivalenceSong(session)
        var heights: [CGFloat] = []
        for (width, scale) in [(CGFloat(420), CGFloat(1)), (160, 1.25)] {
            let page = AKPlayerHistoryViewController(
                context: akEquivalenceContext(session, surface: trailing ? .trailingPane : .page),
                song: song, instrument: .lead, textScale: scale
            )
            let window = akJourneyWindow(page, size: CGSize(width: width, height: 1400))
            defer { window.close() }
            try await akJourneyAwait {
                page.table.rows.count == 3 && (0..<3).allSatisfy { index in
                    page.table.view(atColumn: 0, row: index, makeIfNecessary: true)?.isAccessibilityElement() == true
                    && akJourneyAX(page.view).contains {
                        $0.id == "fst.history.row.\(index)" && $0.isElement && $0.role == "AXStaticText"
                    }
                }
            }
            let nodes = akJourneyAX(page.view)
            let root = try akEquivalenceIndex(nodes, "fst.history")
            let heading = try akEquivalenceIndex(nodes, trailing ? "fst.history.board-title" : "fst.history.header")
            let rows = try (0..<3).map { try akEquivalenceIndex(nodes, "fst.history.row.\($0)") }
            #expect(["AXGroup", "AXOutline"].contains(nodes[root].role))
            #expect(nodes[root].name.isEmpty)
            #expect(!nodes.contains { $0.id == "fst.score-history.page" })
            #expect(nodes[heading].role == "AXHeading")
            #expect(nodes[heading].name == (trailing ? "Lead, Score History" : song.title))
            if !trailing { #expect(nodes[heading].value == "\(song.artist) · Lead · Score History") }
            #expect(rows == rows.sorted() && rows.allSatisfy { $0 > heading && $0 > root })
            #expect(rows.allSatisfy { nodes[$0].isElement && nodes[$0].role == "AXStaticText" })
            #expect(nodes[rows[0]].name.contains("best score"))
            #expect(akJourneyNamedControls(nodes).isEmpty)
            for (index, score) in ["850,000", "700,000", "600,000"].enumerated() {
                #expect(nodes[rows[index]].name.contains("score \(score)"))
                let row = try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true))
                let frame = try #require(nativeHostedAccessibilityFrame(of: row, in: page.view))
                #expect(frame.height >= 44 && frame.minX >= -1 && frame.maxX <= width + 1,
                        "width \(width), scale \(scale), row \(index): AX \(frame), view \(row.frame), table \(page.table.frame)")
                for label in row.subviews.compactMap({ $0 as? NSTextField }).filter({ !$0.isHidden && !$0.stringValue.isEmpty }) {
                    let labelFrame = label.frame
                    #expect(row.bounds.insetBy(dx: -1, dy: -1).contains(labelFrame))
                }
                if index == 0 { heights.append(frame.height) }
            }
        }
        #expect(heights.count == 2)
        if heights.count == 2 { #expect(heights[1] > heights[0]) }
    }

    @Test func fullHistoryNativeRowsDrawWholeNumbersAtIncreasedText() async throws {
        let transport = AKEquivalenceTransport()
        let session = try await akEquivalenceSession(account: "fixture-player-1", transport: transport)
        let song = try await akEquivalenceSong(session)
        var heights: [CGFloat] = []
        for (width, scale) in [(CGFloat(420), CGFloat(1)), (160, 1.25)] {
            let page = AKPlayerHistoryViewController(context: akEquivalenceContext(session, surface: .page),
                                                     song: song, instrument: .lead, textScale: scale)
            let window = akJourneyWindow(page, size: CGSize(width: width, height: 750))
            defer { window.close() }
            try await akJourneyAwait {
                page.table.rows.count == 3 && (0..<2).allSatisfy { index in
                    page.table.view(atColumn: 0, row: index, makeIfNecessary: true)?.accessibilityIdentifier() == "fst.history.row.\(index)"
                }
            }
            for (index, expected) in [(0, "850,000"), (1, "700,000")] {
                let row = try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true))
                let labels = row.subviews.compactMap { $0 as? NSTextField }
                let score = try #require(labels.first { $0.stringValue == expected })
                let accuracy = try #require(labels.first { $0.stringValue.contains("accuracy") })
                #expect(accuracy.stringValue == (index == 0 ? "99.1% accuracy" : "95.5% accuracy"))
                if index == 0 { heights.append(row.bounds.height) }
                for label in [score, accuracy] {
                    let font = try #require(label.font)
                    let text = label.stringValue
                    let natural = (text as NSString).size(withAttributes: [.font: font])
                    #expect(label.frame.width >= ceil(natural.width))
                    let labelFrame = label.frame
                    #expect(row.bounds.insetBy(dx: -1, dy: -1).contains(labelFrame))
                    #expect(label.maximumNumberOfLines == 1 || label.maximumNumberOfLines == 0)
                    let image = try nativeHostedImage(label)
                    let recognized = nativeHostedRecognizedText(image)
                    let digits = nativeHostedDigits(text)
                    if recognized.lines.isEmpty, nativeHostedIsVirtualMachine,
                       case let probe = try nativeHostedTextRecognitionProbe(), !probe.available {
                        withKnownIssue("Vision reads no text on this host: \(probe.attempts); row: \(recognized.attempts)") {
                            Issue.record("History row \(index) drawn text not recognized at scale \(scale)")
                        }
                        continue
                    }
                    #expect(recognized.lines.contains { nativeHostedDigits($0).contains(digits) },
                            "row \(index), scale \(scale): \(text) must draw whole: \(recognized.lines)")
                    #expect(!recognized.lines.contains { $0.contains("\u{2026}") })
                }
            }
        }
        #expect(heights.count == 2)
        if heights.count == 2 { #expect(heights[1] > heights[0]) }
    }

    @Test func fullHistoryStatesAndSortCommandsAreNative() async throws {
        for status in [200, 202, 404] {
            let transport = AKEquivalenceTransport(scores: status == 200 ? [] : [850_000], historyStatus: status)
            let session = try await akEquivalenceSession(account: "fixture-player-1", transport: transport)
            let song = try await akEquivalenceSong(session)
            let page = AKPlayerHistoryViewController(context: akEquivalenceContext(session, surface: .page), song: song, instrument: .lead)
            let window = akJourneyWindow(page, size: CGSize(width: 620, height: 680))
            defer { window.close() }
            let id = status == 200 ? "fst.history.empty" : status == 202 ? "fst.history.syncing" : "fst.history.unregistered"
            try await akJourneyAwait { akEquivalenceView(page.view, id) != nil }
            let state = try #require(akEquivalenceView(page.view, id))
            let text = akEquivalenceText(state)
            #expect(text.contains(status == 200 ? "No Score History" : status == 202 ? "History Is Syncing" : "History Unavailable"))
            #expect(text.contains(status == 200 ? "No score history for this instrument." : status == 202
                                ? "Score history is still syncing for this player. Check back soon."
                                : "Score history is only available for registered users."))
            #expect(page.table.rows.isEmpty)
            let retry = try #require(akEquivalenceViews(state).compactMap { $0 as? NSButton }.first { $0.title == "Retry" })
            #expect(retry.isHiddenOrHasHiddenAncestor == (status == 200))
            if status != 200 { #expect(retry.isEnabled) }
            #expect(akJourneyAX(state).contains { $0.id == "fst.status.retry" && $0.role == "AXButton" } == (status != 200))
        }
        let session = try await akEquivalenceSession(account: "fixture-player-1")
        let song = try await akEquivalenceSong(session)
        let navigator = AKEquivalenceNavigator(session)
        let suite = "fst.tests.history-sort.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = PagePreferenceStore(defaults: defaults)
        let page = AKPlayerHistoryViewController(context: navigator.context, song: song, instrument: .lead,
                                                 preferences: preferences)
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akJourneyAwait { page.table.rows.count == 3 }
        #expect(page.pageMenus.page?.sort != nil)
        page.pageMenus.page?.sort?()
        let popover = try #require(navigator.popover)
        _ = popover.view
        let popoverWindow = akJourneyWindow(popover, size: popover.preferredContentSize)
        defer { popoverWindow.close() }
        let modes = try #require(akEquivalenceView(popover.view, "fst.history.sort.mode") as? NSPopUpButton)
        let direction = try #require(akEquivalenceView(popover.view, "fst.history.sort.direction") as? NSSegmentedControl)
        #expect(modes.itemTitles == ["Date", "Score", "Accuracy", "Season"])
        #expect((0..<direction.segmentCount).map { direction.label(forSegment: $0) } == ["Ascending", "Descending"])
        #expect(direction.accessibilityLabel() == "Sort Direction")
        #expect(akEquivalenceText(popover.view).contains("Sort Direction"))
        #expect(akEquivalenceText(popover.view).contains("Newest first, high to low"))
        direction.selectedSegment = 0
        #expect(direction.sendAction(direction.action, to: direction.target))
        #expect(akEquivalenceText(popover.view).contains("Oldest first, low to high"))
        #expect(preferences.value(PagePreferences.scoreHistorySort).ascending)
        let reset = try #require(akEquivalenceView(popover.view, "fst.history.sort.reset") as? NSButton)
        reset.performClick(nil)
        #expect(!preferences.value(PagePreferences.scoreHistorySort).ascending)
        #expect(akEquivalenceText(popover.view).contains("Newest first, high to low"))
    }

    @Test func anonymousFullHistoryRetainsSongAndTheChooseProfileAction() async throws {
        let session = try await akEquivalenceSession()
        let song = try await akEquivalenceSong(session)
        let navigator = AKEquivalenceNavigator(session)
        let page = AKPlayerHistoryViewController(context: navigator.context, song: song, instrument: .lead)
        let window = akJourneyWindow(page)
        defer { window.close() }
        let choose = try #require(akEquivalenceView(page.view, "fst.history.choose-profile") as? NSButton)
        #expect(!choose.isHidden && choose.isEnabled && choose.title == "Choose Profile")
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.history.choose-profile" && $0.role == "AXButton" && $0.name == "Choose Profile" })
        #expect(akEquivalenceText(page.view).contains("Select a player to view score history."))
        #expect(akEquivalenceText(page.view).contains(song.title))
        #expect(page.pageMenus.page?.sort == nil)
    }

    @Test func songLeaderboardRowsExposePresentAndMissingSeasonsInTheNativeBoard() async throws {
        let transport = AKEquivalenceTransport(leaderboardSeasons: true)
        let session = try await akEquivalenceSession(transport: transport)
        let song = try await akEquivalenceSong(session)
        let board = AKSongLeaderboardViewController(context: akEquivalenceContext(session, surface: .page),
                                                     song: song, instrument: .lead, page: 1, focus: false)
        let window = akJourneyWindow(board, size: CGSize(width: 900, height: 1000))
        defer { window.close() }
        try await akJourneyAwait { board.table.rows.count == 3 }
        #expect(session.catalogCurrentSeason == 9)
        #expect(board.table.rows.map(\.detail) == ["5 stars, Current season 9", "5 stars, Season 8", "5 stars"])
        for index in 0..<3 {
            try await akJourneyAwait {
                board.table.view(atColumn: 0, row: index, makeIfNecessary: true)?.accessibilityIdentifier()
                    == "fst.song-leaderboard.row.fixture-season-\(index)"
                    && akJourneyAX(board.view).contains { $0.id == "fst.song-leaderboard.row.fixture-season-\(index)" }
            }
        }
        let nodes = akJourneyAX(board.view)
        #expect(nodes.contains { $0.id == "fst.song-leaderboard.row.fixture-season-0" && $0.name.contains("Current season 9") })
        #expect(nodes.contains { $0.id == "fst.song-leaderboard.row.fixture-season-1" && $0.name.contains("Season 8") })
        #expect(nodes.contains { $0.id == "fst.song-leaderboard.row.fixture-season-2" && !$0.name.contains("Season") })
        for (index, season) in [9, 8, nil].enumerated() {
            let row = try #require(board.table.view(atColumn: 0, row: index, makeIfNecessary: true))
            #expect(row.accessibilityLabel()?.lowercased().contains("season") == (season != nil))
            if let season {
                #expect(row.accessibilityLabel()?.contains(index == 0 ? "Current season \(season)" : "Season \(season)") == true)
            }
            let stars = try #require(row.subviews.compactMap { $0 as? AKStarRating }.first)
            #expect(stars.arrangedSubviews.count == 5 && stars.toolTip == "5 stars")
            let pill = try #require(akEquivalenceView(row, "\(row.accessibilityIdentifier()).season"))
            #expect(pill.isHidden == (season == nil))
            if let season {
                #expect((pill.subviews.first as? NSTextField)?.stringValue == "S\(season)")
                #expect(!stars.frame.intersects(pill.frame))
            }
        }
    }

    @Test func historyPositiveSeasonsUseCurrentSeasonAndKeepMissingSeasonsOutOfRows() async throws {
        let transport = AKEquivalenceTransport(scores: [850_000, 700_000, 600_000, 500_000, 400_000], historySeasons: true)
        let session = try await akEquivalenceSession(account: "fixture-player-1", transport: transport)
        let song = try await akEquivalenceSong(session)
        let page = AKPlayerHistoryViewController(context: akEquivalenceContext(session, surface: .page), song: song, instrument: .lead)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 1000))
        defer { window.close() }
        try await akJourneyAwait { page.table.rows.count == 5 }
        #expect(page.table.rows.map(\.season) == [9, 8, nil, nil, nil])
        #expect(page.table.rows[0].detail?.contains("Current season 9") == true)
        #expect(page.table.rows[1].detail?.contains("Season 8") == true)
        #expect(page.table.rows.dropFirst(2).allSatisfy { $0.detail?.contains("Season") != true })
        for (index, expected) in [(0, "S9"), (1, "S8")] {
            let row = try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true))
            let pill = try #require(row.subviews.first { $0.accessibilityIdentifier() == "fst.history.row.\(index).season" })
            #expect(!pill.isHidden && (pill.subviews.first as? NSTextField)?.stringValue == expected)
            #expect(row.accessibilityLabel()?.contains(index == 0 ? "Current season 9" : "Season 8") == true)
        }
        for index in 2..<5 {
            let row = try #require(page.table.view(atColumn: 0, row: index, makeIfNecessary: true))
            #expect(row.accessibilityLabel()?.contains("Season") == false)
            #expect(row.subviews.first { $0.accessibilityIdentifier() == "fst.history.row.\(index).season" }?.isHidden == true)
        }
        #expect(!akJourneyAX(page.view).contains { $0.isElement && $0.id.hasSuffix(".season") })
        page.preferredContentSize = NSSize(width: 420, height: 750)
        window.setContentSize(page.preferredContentSize)
        page.view.layoutSubtreeIfNeeded()
        let narrow = try #require(page.table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        #expect(narrow.subviews.first { $0.accessibilityIdentifier() == "fst.history.row.0.season" }?.isHidden == true)
        #expect(narrow.subviews.compactMap { $0 as? NSTextField }.allSatisfy { !$0.stringValue.contains("Season") })
    }

    // MARK: - Notifications

    @Test(arguments: [true, false])
    func notificationsEmptyGeneratedStatesHaveDistinctNativeCopy(generated: Bool) async throws {
        let account = generated ? "fixture-notify-empty-generated" : "fixture-notify-empty-never"
        let session = try await akEquivalenceSession(account: account)
        await session.notificationsCenter.refresh(session: session)
        let sheet = try #require(AKSheets.notifications(context: akEquivalenceContext(session)) as? AKNotificationsSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        try await akJourneyAwait { akEquivalenceView(sheet.view, "fst.notifications.empty") != nil }
        let state = try #require(akEquivalenceView(sheet.view, "fst.notifications.empty"))
        let text = akEquivalenceText(state)
        #expect(text.contains("No notifications available"))
        #expect(text.contains { $0.contains(generated ? "will appear here when new high scores are set" : "may appear here after the next leaderboard update") })
        #expect(!text.contains { $0.contains(generated ? "may appear here" : "will appear here") })
        #expect(akEquivalenceView(sheet.view, "fst.notifications.close")?.accessibilityLabel() == "Close")
        _ = try akJourneyBitmap(window, name: generated ? "equivalence-notifications-generated" : "equivalence-notifications-never")
    }

    @Test func notificationsNativeRowsExposeAllEventDescriptionsAndHeadingOrder() async throws {
        let account = "fixture-equivalence-notify-\(UUID().uuidString)"
        let transport = AKEquivalenceTransport()
        let session = try await akEquivalenceSession(account: account, transport: transport)
        let sheet = try #require(AKSheets.notifications(context: akEquivalenceContext(session)) as? AKNotificationsSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        sheet.onSheetClose = nil
        let scroll = try #require(listScrollView(in: sheet.view))
        let table = try #require(scroll.documentView as? NSTableView)
        try await akJourneyAwait { table.numberOfRows == 4 }
        let nodes = akJourneyAX(sheet.view)
        let new = try akEquivalenceIndex(nodes, "fst.notifications.new")
        #expect(nodes[new].role == "AXHeading" && nodes[new].name == "New")
        let expected = ["You climbed from #42 to #10 on Lead", "Full Combo on Bass", "Drums: First Play"]
        for (index, message) in expected.enumerated() {
            let id = "fst.notifications.row.\(account)-\(index)"
            let position = try akEquivalenceIndex(nodes, id)
            #expect(position > new)
            #expect(nodes[position].role == "AXButton" && nodes[position].enabled)
            #expect(nodes[position].name.contains(message))
        }
        #expect(nodes.filter { $0.id == "fst.notifications.new" }.count == 1)
        _ = try akJourneyBitmap(window, name: "equivalence-notification-events")
    }
}
#endif
