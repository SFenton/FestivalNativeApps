#if os(macOS)
import AppKit
import Foundation
import Testing
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Native context menus

@MainActor
private final class AKMenuNavigator: AKNavigating {
    var context: AKContext
    var pushed: [AppRoute] = []
    var details: [AppRoute] = []

    init() {
        let session = FestivalSession(factory: { throw URLError(.unsupportedURL) })
        context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil)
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

private func akMenuAccount(_ id: String = "player", name: String? = "Player One") -> AccountRankingEntry {
    AccountRankingEntry(accountId: id, displayName: name, songsPlayed: 10, totalChartedSongs: 20,
        coverage: 0.5, rawSkillRating: 9_999, adjustedSkillRating: 9_999, adjustedSkillRank: 1,
        weightedRating: 9_999, weightedRank: 1, fcRate: 0.5, fcRateRank: 1, totalScore: 9_999, totalScoreRank: 1,
        maxScorePercent: 0.9, maxScorePercentRank: 1, avgAccuracy: 990_000, fullComboCount: 4,
        avgStars: 5, bestRank: 1, avgRank: 1, rawMaxScorePercent: nil, rawWeightedRating: nil)
}

private func akMenuSong() throws -> Song {
    try JSONDecoder().decode(Song.self, from: Data(#"{"songId":"pulse","title":"Fixture Pulse","artist":"Fixture Artist"}"#.utf8))
}

private func akMenuEntry(_ song: Song, chart: Instrument? = .lead, hasPlayer: Bool = true) -> AKSongsEntry {
    AKSongsEntry(id: song.songId, title: song.title, subtitle: song.artist, detail: nil, artwork: nil,
        highlight: nil, showsShopMembership: false, action: nil, actionID: nil, identifier: "fst.songs.row.\(song.songId)",
        accessibility: "\(song.title), \(song.artist)", contextMenu: .song(song, chart: chart, hasPlayer: hasPlayer))
}

@MainActor
private func akMenuPerform(_ menu: NSMenu, _ title: String) throws {
    _ = NSApplication.shared
    let item = try #require(menu.item(withTitle: title))
    #expect(item.isEnabled)
    #expect(item.accessibilityLabel() == title)
    let action = try #require(item.action)
    #expect(NSApplication.shared.sendAction(action, to: item.target, from: item))
}

@MainActor
private func akMenuEvent(_ view: NSView, _ point: NSPoint, in window: NSWindow) throws -> NSEvent {
    let location = view.convert(point, to: nil)
    return try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
}

@MainActor
private func akMenuKey(_ keyCode: UInt16, in window: NSWindow) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
        isARepeat: false, keyCode: keyCode))
}

@MainActor
@Test func akContextMenuSongActionsAndStateAreTyped() throws {
    let song = try akMenuSong()
    let navigator = AKMenuNavigator()
    var copies: [String] = []
    let menu = AKContextMenu.song(song, chart: .bass, hasPlayer: true).menu(navigator: navigator, copy: { copies.append($0) })
    #expect(menu.items.map(\.title) == ["Open Song", "Copy Title", "", "Bass Leaderboard", "Bass Score History"])
    #expect(menu.items[2].isSeparatorItem)
    #expect(menu.items[0].identifier?.rawValue == "fst.context-menu.song.open")
    #expect(menu.items.allSatisfy { $0.isSeparatorItem || $0.keyEquivalent.isEmpty })
    try akMenuPerform(menu, "Copy Title")
    #expect(copies == ["Fixture Pulse"])
    try akMenuPerform(menu, "Open Song")
    try akMenuPerform(menu, "Bass Leaderboard")
    try akMenuPerform(menu, "Bass Score History")
    #expect(navigator.details == [.songDetail(song), .songLeaderboard(song, .bass, 1), .playerHistory(song, .bass)])
    #expect(navigator.pushed.isEmpty)
    #expect(AKContextMenu.song(song, chart: .lead, hasPlayer: false).groups == [[.openSong(song), .copyTitle(song.title)], [.leaderboard(song, .lead)]])
    #expect(AKContextMenu.song(song, chart: nil, hasPlayer: true).groups == [[.openSong(song), .copyTitle(song.title)]])
}

@MainActor
@Test func akContextMenuPlayerActionsKeepBandsAsAPush() throws {
    let navigator = AKMenuNavigator()
    var copies: [String] = []
    let menu = AKContextMenu.player(accountId: "player", displayName: "Player One").menu(navigator: navigator, copy: { copies.append($0) })
    #expect(menu.items.map(\.title) == ["View Profile", "View Bands", "Copy Name"])
    try akMenuPerform(menu, "View Profile")
    try akMenuPerform(menu, "View Bands")
    try akMenuPerform(menu, "Copy Name")
    #expect(navigator.details == [.player(accountId: "player", displayName: "Player One")])
    #expect(navigator.pushed == [.playerBands(accountId: "player", displayName: "Player One")])
    #expect(copies == ["Player One"])
    for name in [nil, ""] as [String?] {
        let actions = AKContextMenu.player(accountId: "anonymous-name", displayName: name).groups
        #expect(actions == [[.profile("anonymous-name", name), .bands("anonymous-name", name)]])
    }
}

@MainActor
@Test func akContextMenuSongsHitsTheTargetWithoutActivatingIt() throws {
    let navigator = AKMenuNavigator()
    let song = try akMenuSong()
    let list = AKSongsList(identifier: "fst.songs.list")
    list.navigator = navigator
    let controller = NSViewController()
    controller.view = list
    let window = akJourneyWindow(controller, size: CGSize(width: 900, height: 520))
    defer { window.close() }
    let entries = [akMenuEntry(song), akMenuEntry(song, chart: nil, hasPlayer: false)]
    list.update([AKSongsGroup(id: "", title: "", entries: [entries[0]])], session: navigator.context.session)
    var opened: [String] = []
    list.onActivate = { opened.append($0) }
    list.selectedIndex = 0
    let collection = try #require(list.scrollView.documentView as? NSCollectionView)
    collection.layoutSubtreeIfNeeded()
    let path = IndexPath(item: 0, section: 0)
    let item = try #require(collection.item(at: path))
    let event = try akMenuEvent(item.view, NSPoint(x: 20, y: 20), in: window)
    var shown: [String] = []
    list.menuPresenter = { menu, _, _ in shown = menu.items.map(\.title) }
    #expect(collection.menu(for: event)?.items.map(\.title) == ["Open Song", "Copy Title", "", "Lead Leaderboard", "Lead Score History"])
    let menu = try #require(item.view.menu(for: event))
    try akMenuPerform(menu, "Lead Leaderboard")
    #expect(navigator.details == [.songLeaderboard(song, .lead, 1)])
    #expect(opened.isEmpty)
    item.view.rightMouseDown(with: event)
    #expect(shown == ["Open Song", "Copy Title", "", "Lead Leaderboard", "Lead Score History"])
    #expect(opened.isEmpty)
    collection.keyDown(with: try akMenuKey(110, in: window))
    #expect(shown == ["Open Song", "Copy Title", "", "Lead Leaderboard", "Lead Score History"])
    #expect(opened.isEmpty)
    let empty = try akMenuEvent(collection, NSPoint(x: 850, y: 450), in: window)
    #expect(collection.menu(for: empty) == nil)
    #expect(akJourneyAX(list).contains { $0.id == "fst.songs.row.pulse" && $0.role == "AXButton" && $0.name.contains("Fixture Pulse") })
    list.update([AKSongsGroup(id: "", title: "", entries: [entries[1]])], session: navigator.context.session)
    #expect(list.menuForSelection()?.items.map(\.title) == ["Open Song", "Copy Title"])
}

@MainActor
@Test func akContextMenuRankingsTargetsAccountRowsAndKeepsAX() throws {
    let navigator = AKMenuNavigator()
    let table = AKRankingTable(identifier: "fst.full-rankings.rows", title: "Lead Rankings", reduceMotion: { true })
    table.navigator = navigator
    let controller = NSViewController()
    controller.view = table
    let window = akJourneyWindow(controller, size: CGSize(width: 650, height: 300))
    defer { window.close() }
    var activated = 0
    let linked = AKRankingRow.account(akMenuAccount(), metric: .totalscore, selected: false) { activated += 1 }
    let anonymous = AKRankingRow.account(akMenuAccount("", name: nil), metric: .totalscore, selected: false, action: nil)
    table.setRows([linked, anonymous])
    table.layoutSubtreeIfNeeded()
    table.selectedIndex = 0
    #expect(table.copyText == "Player One")
    let linkedCell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
    let anonymousCell = try #require(table.view(atColumn: 0, row: 1, makeIfNecessary: true))
    let event = try akMenuEvent(table, linkedCell.convert(NSPoint(x: 50, y: 25), to: table), in: window)
    #expect(table.menu(for: event)?.items.map(\.title) == ["View Profile", "View Bands", "Copy Name"])
    #expect(table.menu(for: 1) == nil)
    #expect(table.menuForSelection()?.items.map(\.title) == ["View Profile", "View Bands", "Copy Name"])
    var shown: [String] = []
    table.menuPresenter = { menu, _, _ in shown = menu.items.map(\.title) }
    table.rightMouseDown(with: event)
    #expect(shown == ["View Profile", "View Bands", "Copy Name"])
    #expect(activated == 0)
    table.keyDown(with: try akMenuKey(110, in: window))
    #expect(shown == ["View Profile", "View Bands", "Copy Name"])
    #expect(activated == 0)
    let anonymousPoint = anonymousCell.convert(NSPoint(x: 50, y: 25), to: table)
    #expect(table.row(at: anonymousPoint) == 1, "\(anonymousPoint), \(table.rect(ofRow: 1)), \(anonymousCell.frame)")
    let empty = try akMenuEvent(table, anonymousPoint, in: window)
    #expect(table.menu(for: empty) == nil)
    let menu = try #require(table.menuForSelection())
    try akMenuPerform(menu, "View Bands")
    #expect(navigator.pushed == [.playerBands(accountId: "player", displayName: "Player One")])
    let cell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
    #expect(cell.accessibilityRole() == .button)
    #expect(cell.accessibilityLabel()?.contains("Player One") == true)
    #expect(cell.accessibilityPerformShowMenu())
    #expect(shown == ["View Profile", "View Bands", "Copy Name"])
    #expect(activated == 0)
    #expect(cell.accessibilityPerformPress())
    #expect(activated == 1)
    table.selectedIndex = 1
    #expect(table.copyText == nil)
}

@MainActor
@Test func akContextMenuCompeteLinkedRowsOnly() throws {
    let navigator = AKMenuNavigator()
    let page = AKRivalsController(context: navigator.context)
    _ = page.view
    let linked = AKRivalsItem("player", title: "Player One", action: {},
                              contextMenu: .player(accountId: "player", displayName: "Player One"))
    let spotlight = AKRivalsItem("spotlight", title: "Your Rank", action: {})
    page.setGroups([AKRivalsGroup("board", title: "Lead", items: [linked, spotlight])])
    page.selectedIndex = 0
    #expect(page.menuForSelection()?.items.map(\.title) == ["View Profile", "View Bands", "Copy Name"])
    #expect(page.copyText == "Player One")
    let menu = try #require(page.menuForSelection())
    try akMenuPerform(menu, "View Profile")
    #expect(navigator.details == [.player(accountId: "player", displayName: "Player One")])
    page.selectedIndex = 1
    #expect(page.menuForSelection() == nil)
}

@MainActor
@Test func akContextMenuShopGridRetainsOfficialAndCatalogueActions() throws {
    let navigator = AKMenuNavigator()
    let song = try akMenuSong()
    let url = try #require(URL(string: "https://example.invalid/shop"))
    var opened: [URL] = []
    let menu = AKContextMenu.shop(song: song, url: url).menu(navigator: navigator, openURL: { opened.append($0) })
    #expect(menu.items.map(\.title) == ["View Song Details", "Open Official Item Shop"])
    try akMenuPerform(menu, "View Song Details")
    try akMenuPerform(menu, "Open Official Item Shop")
    #expect(navigator.pushed == [.songDetail(song)])
    #expect(opened == [url])
    #expect(AKContextMenu.shop(song: nil, url: url).groups == [[.openShop(url)]])
}

@MainActor
@Test func akContextMenuNativePagesWireTheSharedListNavigator() async throws {
    let navigator = AKMenuNavigator()
    let songs = AKSongsViewController(context: navigator.context)
    _ = songs.view
    #expect((songs.primaryList as? AKSongsList)?.navigator === navigator)
    let model = MacAppModel(session: try await akJourneySession(), storage: nil)
    let shop = AKShopViewController(context: AKContext(model: model, navigator: navigator, section: .shop))
    let window = akJourneyWindow(shop)
    defer { window.close() }
    try await akJourneyAwait { shop.primaryList?.selectionCount == 2 }
    #expect((shop.primaryList as? AKSongsList)?.navigator === navigator)
    let rankings = AKFullRankingsViewController(context: navigator.context, instrument: .lead, metric: "totalscore", page: 1, focus: false)
    #expect(rankings.table.navigator === navigator)
}

@MainActor
@Test func akContextMenuCompeteFixtureRowsExposeTheirPlayerMenu() async throws {
    let session = try await akJourneySession(player: true)
    let navigator = AKMenuNavigator()
    navigator.context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: .compete)
    let page = AKCompeteController(context: navigator.context)
    let window = akJourneyWindow(page)
    defer { window.close() }
    try await akJourneyAwait {
        (0..<page.selectionCount).contains { index in
            page.selectedIndex = index
            return page.selectedItem?.id.hasPrefix("fst.compete.ranking.") == true && page.menuForSelection() != nil
        }
    }
    let index = try #require((0..<page.selectionCount).first { index in
        page.selectedIndex = index
        return page.selectedItem?.id.hasPrefix("fst.compete.ranking.") == true && page.menuForSelection() != nil
    })
    page.selectedIndex = index
    let menu = try #require(page.menuForSelection())
    #expect(menu.items.map(\.title) == ["View Profile", "View Bands", "Copy Name"])
    #expect(page.copyText?.hasPrefix("Fixture Player") == true)
}
#endif
