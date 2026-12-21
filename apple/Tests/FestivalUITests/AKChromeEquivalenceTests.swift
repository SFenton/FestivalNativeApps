#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Native Chrome

@MainActor
private func akChromeShell(_ player: Bool = true, _ initial: MacDestination = .songs) async throws
    -> (AKMainWindowController, NSWindow, MacAppModel) {
    let model = MacAppModel(session: try await akJourneySession(player: player), storage: nil, initial: initial)
    let owner = AKMainWindowController(model: model)
    let window = try #require(owner.window)
    window.isReleasedWhenClosed = false
    window.orderOut(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    return (owner, window, model)
}

@MainActor
private func akChromeNodes(_ window: NSWindow) throws -> [AKJourneyAXNode] {
    akJourneyAX(try #require(window.contentView))
}

@MainActor
private func akChromeHas(_ window: NSWindow, _ id: String) -> Bool {
    (try? akChromeNodes(window).contains { $0.id == id }) == true
}

@MainActor
private func akChromeViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(akChromeViews) }

@MainActor
private func akChromeView(_ window: NSWindow, _ id: String) throws -> NSView {
    let root = try #require(window.contentView)
    return try #require(akChromeViews(root).first { $0.accessibilityIdentifier() == id })
}

/// Page root identifiers are structural; named native content is checked separately in AX.
@MainActor
private func akChromePageReady(_ window: NSWindow, _ destination: MacDestination) throws -> Bool {
    let root = try #require(window.contentView)
    let identifier: String
    switch destination {
    case .songs: identifier = "fst.songs.page"
    case .shop: identifier = "fst.shop.page"
    case .leaderboards: identifier = "fst.leaderboards"
    case .statistics, .suggestions, .rivals, .compete: identifier = ""
    }
    if !identifier.isEmpty {
        guard akChromeViews(root).contains(where: { $0.accessibilityIdentifier() == identifier && !$0.isHiddenOrHasHiddenAncestor }) else { return false }
    }
    let nodes = akJourneyAX(root)
    switch destination {
    case .songs: return nodes.contains { $0.id == "fst.songs.search" && $0.name == "Filter Songs" }
    case .shop: return nodes.contains { $0.id.hasPrefix("fst.shop.") && $0.name.contains("Fixture Pulse") }
    case .leaderboards: return nodes.contains { $0.role == "AXHeading" && $0.name == "Lead" }
    case .statistics: return nodes.contains { $0.id == "fst.player.overview" && $0.role == "AXGroup" }
    case .suggestions: return nodes.contains { $0.id.hasPrefix("fst.suggestions.category.") && $0.role == "AXHeading" }
    case .rivals: return nodes.contains { $0.id.hasPrefix("fst.rivals.row.") }
    case .compete: return nodes.contains { $0.id == "fst.rivals.list" }
    }
}

@MainActor
func akChromeKey(_ window: NSWindow, _ name: String) throws {
    let key = try #require(MacDebugHooks.keyEvent(named: name))
    let flags: NSEvent.ModifierFlags = key.keyCode >= 115 && key.keyCode <= 126 ? [.function, .numericPad] : []
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = try #require(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: key.characters,
            charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.keyCode
        ))
        window.sendEvent(event)
    }
}

@MainActor
private func akChromeMenu(_ owner: AKMainWindowController) throws -> NSMenu {
    let menu = AKMainMenu.build(owner: owner)
    return menu
}

@MainActor
private func akChromeSubmenu(_ menu: NSMenu, _ title: String) throws -> NSMenu {
    try #require(menu.item(withTitle: title)?.submenu)
}

@MainActor
private func akChromeItem(_ menu: NSMenu, _ title: String) throws -> NSMenuItem {
    try #require(menu.item(withTitle: title), "Missing \(title) in \(menu.items.map(\.title))")
}

@MainActor
private func akChromePress(_ menu: NSMenu, _ title: String) throws {
    let item = try akChromeItem(menu, title)
    #expect(item.isEnabled)
    menu.performActionForItem(at: menu.index(of: item))
}

@MainActor
private func akChromeToolbar(_ window: NSWindow) throws -> [NSToolbarItem] {
    try #require(window.toolbar?.items)
}

@MainActor
private func akChromeToolbarItem(_ window: NSWindow, _ id: NSToolbarItem.Identifier) throws -> NSToolbarItem {
    try #require(akChromeToolbar(window).first { $0.itemIdentifier == id })
}

@MainActor
private func akChromeRival() -> AppRoute {
    .rivalDetail(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "uwphe", scope: nil)
}

/// The real Shop service remains loopback; only its catalogue is unavailable.
private struct AKChromeShopTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPResult {
        if request.url?.path == "/api/songs" || request.url?.path == "/api/sync" {
            return HTTPResult(status: 503, data: Data())
        }
        return try await URLSessionHTTPTransport().send(request)
    }
}

@MainActor
@Suite(.serialized)
struct AKChromeEquivalenceTests {

/// The native sidebar follows selection and exposes each anonymous/selected destination and footer action.
@MainActor
@Test func akChromeSidebarDestinationsAndFooter() async throws {
    for player in [false, true] {
        let (owner, window, model) = try await akChromeShell(player, .leaderboards)
        defer { withExtendedLifetime(owner) { window.close() } }
        let destinations = MacSidebarPolicy.destinations(hasPlayer: player, hideShop: false)
        #expect(model.navigation.visible == destinations)
        try await akJourneyAwait { (try? akChromeNodes(window).contains { $0.id == "fst.nav.leaderboards" && $0.selected }) == true }
        let initial = try akChromeNodes(window)
        let root = try #require(window.contentView)
        let sidebar = try #require(akChromeViews(root).compactMap { $0 as? NSTableView }
            .first { $0.style == .sourceList })
        #expect(sidebar.accessibilityLabel() == "Sidebar")
        #expect(initial.contains { $0.name == "Sidebar" && ($0.role == "AXOutline" || $0.role == "AXTable") })
        #expect(initial.filter { $0.id.hasPrefix("fst.nav.") && $0.selected }.map(\.id) == ["fst.nav.leaderboards"])
        let next = try #require(destinations.firstIndex(of: .leaderboards)) + 1
        try #require(destinations.indices.contains(next))
        try #require(window.makeFirstResponder(sidebar))
        try akChromeKey(window, "down")
        try await akJourneyAwait { model.navigation.selected == destinations[next] }
        #expect(sidebar.selectedRow == next)
        let selected = akJourneyAX(sidebar).filter { $0.isElement && $0.selected && $0.id.hasPrefix("fst.nav.") }
        #expect(selected.map(\.id) == [destinations[next].accessibilityIdentifier])
        try akChromeKey(window, "up")
        try await akJourneyAwait { model.navigation.selected == .leaderboards }
        owner.push(.fullRankings(instrument: .lead, rankBy: RankingMetric.totalscore.rawValue))
        try #require(model.navigation.currentPath.count == 1)
        #expect(sidebar.sendAction(sidebar.action, to: sidebar.target))
        #expect(model.navigation.currentPath.isEmpty && model.navigation.selected == .leaderboards)
        for destination in destinations {
            #expect(initial.contains { $0.id == destination.accessibilityIdentifier && $0.name == destination.title })
        }
        if player {
            #expect(initial.contains { $0.id == "fst.profile.sidebar.name" && $0.name == "Profile: Fixture Player 1. Show Statistics" })
            #expect(initial.contains { $0.id == "fst.profile.sidebar.deselect" && $0.name == "Deselect Profile" })
            #expect(initial.contains { $0.id == "fst.nav.songs" && $0.name == "Songs" })
            #expect(initial.contains { $0.id == "fst.nav.suggestions" && $0.name == "Suggestions" })
            #expect(initial.contains { $0.id == "fst.nav.statistics" && $0.name == "Statistics" })
            #expect(initial.contains { $0.id == "fst.nav.rivals" && $0.name == "Rivals" })
            #expect(initial.contains { $0.id == "fst.nav.compete" && $0.name == "Compete" })
        } else {
            #expect(initial.contains { $0.id == "fst.profile.sidebar.select" && $0.name == "Select Profile" })
            #expect(!initial.contains { $0.id == "fst.profile.sidebar.deselect" || $0.id == "fst.nav.statistics" })
        }
        for destination in [MacDestination.leaderboards, .shop] + (player ? [.statistics] : []) {
            model.navigation.select(destination)
            try await akJourneyAwait {
                (try? akChromeNodes(window).filter { $0.id.hasPrefix("fst.nav.") && $0.selected }.map(\.id)) == [destination.accessibilityIdentifier]
            }
            let nodes = try akChromeNodes(window)
            #expect(nodes.filter { $0.id.hasPrefix("fst.nav.") && $0.selected }.map(\.name) == [destination.title])
        }
        for destination in destinations {
            model.navigation.select(destination)
            try await akJourneyAwait { (try? akChromePageReady(window, destination)) == true }
            #expect(model.navigation.selected == destination)
        }
    }
}

/// A wide Rivals root starts empty and a minimum anonymous shell retains its sidebar and footer.
@MainActor
@Test func akChromeEmptySplitMinimumAndSongsPush() async throws {
    let (owner, window, model) = try await akChromeShell(false, .leaderboards)
    defer { withExtendedLifetime(owner) { window.close() } }
    let wide = try akChromeNodes(window)
    #expect(!wide.contains { $0.id == "fst.split.trailing" })
    #expect(model.navigation.paths[.leaderboards]?.isEmpty ?? true)
    window.setContentSize(MacWindowMetrics.minimum)
    window.contentView?.layoutSubtreeIfNeeded()
    let nodes = try akChromeNodes(window)
    for (id, name) in [("fst.nav.songs", "Songs"), ("fst.nav.shop", "Item Shop"), ("fst.profile.sidebar.select", "Select Profile")] {
        #expect(nodes.contains { $0.id == id && $0.name == name })
    }
    owner.select(.songs)
    window.setContentSize(MacWindowMetrics.defaultSize)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(!(try akChromeNodes(window)).contains { $0.id == "fst.split.trailing" })
    #expect(model.navigation.paths[.songs]?.isEmpty ?? true)
    let song = try #require(try await model.session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
    owner.push(.songDetail(song))
    try await akJourneyAwait { (try? akChromeNodes(window).contains { $0.id == "fst.song-detail.hero" }) == true }
    #expect(!(try akChromeNodes(window)).contains { $0.id == "fst.split.trailing" })
    #expect(model.navigation.paths[.songs] == [.songDetail(song)])
}

/// The actual Rivals list has no automatic selection at either width, and narrow Return pushes the second row.
@MainActor
@Test func akChromeNarrowPushAndWideSelectionAreExact() async throws {
    let (owner, window, model) = try await akChromeShell(true, .rivals)
    defer { withExtendedLifetime(owner) { window.close() } }
    try await akJourneyAwait { (try? akChromeNodes(window).contains { $0.id.hasPrefix("fst.rivals.row.") }) == true }
    let table = try #require(try akChromeView(window, "fst.rivals.list") as? NSTableView)
    let page = try #require(table.delegate as? AKRivalsController)
    #expect(page.selectedIndex == nil)
    #expect(model.navigation.paths[.rivals]?.isEmpty ?? true)
    #expect(!(try akChromeNodes(window)).contains { $0.id == "fst.split.trailing" })
    window.setContentSize(MacWindowMetrics.minimum)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(page.selectedIndex == nil)
    #expect(model.navigation.paths[.rivals]?.isEmpty ?? true)
    #expect(window.makeFirstResponder(table))
    try akChromeKey(window, "down")
    try akChromeKey(window, "down")
    let second = try #require(page.selectedItem)
    #expect(page.selectedIndex == 1)
    #expect(!(try akChromeNodes(window)).contains { $0.id == "fst.split.trailing" })
    try akChromeKey(window, "return")
    let pushed = try #require(model.navigation.paths[.rivals]?.last)
    guard case let .rivalDetail(id, _, scope) = pushed else { Issue.record("Return did not push a rival"); return }
    #expect(second.id == "fst.rivals.row.\(id)")
    #expect(scope != nil)
    #expect(model.navigation.paths[.rivals] == [pushed])
    #expect(!(try akChromeNodes(window)).contains { $0.id == "fst.split.trailing" })
}

/// Arrows alone leave a wide detail closed; Return opens the exact highlighted rival in the trailing pane.
@MainActor
@Test func akChromeWideReturnOpensOnlyTheHighlightedRival() async throws {
    let (owner, window, model) = try await akChromeShell(true, .rivals)
    defer { withExtendedLifetime(owner) { window.close() } }
    try await akJourneyAwait { (try? akChromeNodes(window).contains { $0.id.hasPrefix("fst.rivals.row.") }) == true }
    let table = try #require(try akChromeView(window, "fst.rivals.list") as? NSTableView)
    let page = try #require(table.delegate as? AKRivalsController)
    #expect(window.makeFirstResponder(table))
    try akChromeKey(window, "down")
    try akChromeKey(window, "down")
    let highlighted = try #require(page.selectedItem)
    #expect(page.selectedIndex == 1)
    #expect(model.navigation.paths[.rivals]?.isEmpty ?? true)
    #expect(!akChromeHas(window, "fst.split.trailing"))
    try akChromeKey(window, "return")
    try await akJourneyAwait { akChromeHas(window, "fst.split.trailing") }
    let route = try #require(model.navigation.paths[.rivals]?.last)
    guard case let .rivalDetail(id, _, _) = route else { Issue.record("Return did not open a rival"); return }
    #expect(highlighted.id == "fst.rivals.row.\(id)")
    #expect(model.navigation.paths[.rivals] == [route])
}

/// The native split reads sidebar, leading list, trailing detail; Compete uses Close at its root and Back when deeper.
@MainActor
@Test func akChromeCompeteSplitReadingOrderAndToolbar() async throws {
    let (owner, window, model) = try await akChromeShell(true, .compete)
    defer { withExtendedLifetime(owner) { window.close() } }
    let rival = akChromeRival()
    let rivalry = AppRoute.rivalry(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", mode: "song", name: "uwphe", scope: nil)
    model.navigation.paths[.compete] = [rival]
    try await akJourneyAwait { (try? akChromeToolbar(window).contains { $0.label == "Close" }) == true }
    try await akJourneyAwait {
        akChromeHas(window, "fst.split.trailing") && akChromeHas(window, "fst.compete.leaderboard-card.Solo_Guitar.view-all")
    }
    let nodes = try akChromeNodes(window)
    let sidebar = try #require(nodes.firstIndex { $0.id == "fst.nav.compete" })
    let list = try #require(nodes.firstIndex { $0.id == "fst.rivals.list" })
    let trailing = try #require(nodes.firstIndex { $0.id == "fst.split.trailing" })
    #expect(sidebar < list && list < trailing, "\(nodes.filter { !$0.id.isEmpty }.prefix(30).map(\.id))")
    #expect(!nodes.contains { $0.id == "fst.split.divider" })
    #expect(akJourneyNamedControls(nodes).isEmpty)
    let rootLabels = try akChromeToolbar(window).map(\.label)
    #expect(rootLabels.filter { $0 == "Close" }.count == 1 && !rootLabels.contains("Back"))
    #expect(model.navigation.paths[.compete] == [rival])
    model.navigation.paths[.compete] = [rival, rivalry]
    try await akJourneyAwait { (try? akChromeToolbar(window).contains { $0.label == "Back" }) == true }
    let deeper = try akChromeToolbar(window).map(\.label)
    #expect(deeper.filter { $0 == "Back" }.count == 1 && !deeper.contains("Close"))
    #expect(model.navigation.paths[.compete] == [rival, rivalry])
}

/// The native Leaderboards overview, full board and covering profile occupy distinct accessible states.
@MainActor
@Test func akChromeLeaderboardsColumnsAndCoveringProfiles() async throws {
    let (owner, window, model) = try await akChromeShell(true, .leaderboards)
    defer { withExtendedLifetime(owner) { window.close() } }
    let leadID = "fst.leaderboards.card.Solo_Guitar"
    let bassID = "fst.leaderboards.card.Solo_Bass"
    try await akJourneyAwait { (try? akChromeNodes(window).contains { $0.id == leadID }) == true
        && (try? akChromeNodes(window).contains { $0.id == bassID }) == true }
    let lead = try akChromeView(window, leadID)
    let bass = try akChromeView(window, bassID)
    let leadFrame = lead.convert(lead.bounds, to: window.contentView)
    let bassFrame = bass.convert(bass.bounds, to: window.contentView)
    #expect(leadFrame.maxX < bassFrame.minX && abs(leadFrame.minY - bassFrame.minY) < 2)
    let leadRows = try #require(akChromeViews(lead).compactMap { $0 as? AKRankingTable }.first)
    let bassRows = try #require(akChromeViews(bass).compactMap { $0 as? AKRankingTable }.first)
    #expect(!leadRows.rows.isEmpty && !bassRows.rows.isEmpty)
    window.setContentSize(MacWindowMetrics.minimum)
    window.contentView?.layoutSubtreeIfNeeded()
    let compactStack = try #require(lead.superview as? AKScrollStack)
    compactStack.layoutSubtreeIfNeeded()
    #expect(bass.superview === compactStack)
    #expect(lead.frame.height > 0 && bass.frame.height > 0)
    #expect(abs(lead.frame.minX - bass.frame.minX) < 2 && lead.frame.maxY <= bass.frame.minY)
    window.setContentSize(MacWindowMetrics.defaultSize)
    window.contentView?.layoutSubtreeIfNeeded()
    let full = AppRoute.fullRankings(instrument: .lead, rankBy: "totalscore")
    let viewAll = try #require(akChromeView(window, "fst.leaderboards.card.Solo_Guitar.view-all") as? AKViewAllButton)
    #expect(viewAll.accessibilityPerformPress())
    try await akJourneyAwait { (try? akChromeNodes(window).contains { $0.id == "fst.full-rankings.rows" }) == true }
    let board = try akChromeNodes(window)
    let sidebar = try #require(board.firstIndex { $0.id == "fst.nav.leaderboards" })
    let overview = try #require(board.firstIndex { $0.id == leadID })
    let trailing = try #require(board.firstIndex { $0.id == "fst.split.trailing" })
    #expect(sidebar < overview && overview < trailing)
    #expect(model.navigation.paths[.leaderboards] == [full])
    for path in [[AppRoute.player(accountId: "fixture-player-2", displayName: "Fixture Player 2")],
                 [full, .player(accountId: "fixture-player-2", displayName: "Fixture Player 2")]] {
        model.navigation.paths[.leaderboards] = path
        try await akJourneyAwait {
            let ids = (try? akChromeNodes(window).map(\.id)) ?? []
            return ids.contains("fst.player.available") && !ids.contains("fst.player.loading")
        }
        let nodes = try akChromeNodes(window)
        #expect(!nodes.contains { $0.id.hasPrefix("fst.leaderboards.card") || $0.id.hasPrefix("fst.rankings.row.") })
        let labels = try akChromeToolbar(window).map(\.label)
        #expect(labels.filter { $0 == "Back" }.count == 1 && !labels.contains("Close") && !labels.contains("Rank By"))
        #expect(!labels.contains { RankingMetric.allCases.map(\.label).contains($0) })
        #expect(model.navigation.paths[.leaderboards] == path)
    }
}

/// Song Detail stays leading and its board/history remain distinct; the history's retained rows are exposed.
@MainActor
@Test func akChromeSongDetailSplitAndHistoryIdentifiers() async throws {
    let (owner, window, model) = try await akChromeShell(true)
    defer { withExtendedLifetime(owner) { window.close() } }
    let song = try #require(try await model.session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
    model.navigation.paths[.songs] = [.songDetail(song), .songLeaderboard(song, .lead, 1)]
    try await akJourneyAwait {
        let ids = (try? akChromeNodes(window).map(\.id)) ?? []
        return ids.contains("fst.song-detail.hero-title") && ids.contains("fst.song-leaderboard.rows") && ids.contains("fst.split.trailing")
    }
    let nodes = try akChromeNodes(window)
    let sidebar = try #require(nodes.firstIndex { $0.id == "fst.nav.songs" })
    let title = try #require(nodes.firstIndex { $0.id == "fst.song-detail.hero-title" })
    let trailing = try #require(nodes.firstIndex { $0.id == "fst.split.trailing" })
    #expect(sidebar < title && title < trailing)
    #expect(nodes[title].role == "AXHeading" && nodes[title].name == song.title)
    #expect(akJourneyNamedControls(nodes).isEmpty)
    owner.selectDetail(.playerHistory(song, .lead))
    try await akJourneyAwait {
        let ids = (try? akChromeNodes(window).map(\.id)) ?? []
        return ids.contains("fst.history.board-title") && ids.contains("fst.history.row.0")
    }
    try await akJourneyAwait { (try? akChromeToolbar(window).contains { $0.label == "Sort" }) == true }
    let history = try akChromeNodes(window)
    #expect(history.contains { $0.id == "fst.history" && !$0.isElement && $0.name.isEmpty && $0.role == "AXGroup" })
    #expect(window.title == "Lead")
    #expect(history.contains { $0.id == "fst.history.board-title" && $0.name == "Lead, Score History" })
    #expect(!history.contains { $0.id == "fst.history.header" })
    #expect(history.contains { $0.id == "fst.history.row.0" && !$0.name.isEmpty })
    #expect(!history.contains { $0.id == "fst.score-history.page" })
    #expect(akJourneyNamedControls(history).isEmpty)
    let items = try akChromeToolbar(window)
    let sort = try #require(items.filter { $0.label == "Sort" }.first)
    #expect(items.filter { $0.label == "Sort" }.count == 1)
    #expect(sort.toolTip == "Sort Scores")
    #expect(sort.itemIdentifier.rawValue == "fst.history.sort.open" && sort.isEnabled && sort.action != nil)
    #expect(items.filter { $0.label == "Close" }.count == 1)
    let labels = items.filter { !$0.label.isEmpty }.map(\.label)
    #expect(Set(labels).count == labels.count)
}

/// Page headings and image names stay reachable without duplicate decorative names in the native trees.
@MainActor
@Test func akChromeNativePageNamesAndDecorativeImages() async throws {
    let (owner, window, model) = try await akChromeShell(true, .songs)
    defer { withExtendedLifetime(owner) { window.close() } }
    let cases: [(FestivalSection, MacDestination)] = [(.songs, .songs), (.leaderboards, .leaderboards),
        (.statistics, .statistics), (.suggestions, .suggestions), (.rivals, .rivals),
        (.compete, .compete), (.shop, .shop)]
    for (section, destination) in cases {
        owner.select(section)
        try await akJourneyAwait { (try? akChromePageReady(window, destination)) == true }
        let native = try #require(window.contentView)
        let nodes = akJourneyAX(native)
        #expect(akJourneyNamedControls(nodes).isEmpty)
        let raw = macAccessibilityTree(native)
        let images = raw.filter { $0.isElement && $0.role == "AXImage" }
        #expect(images.allSatisfy { !$0.spokenName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        #expect(macAccessibilityFindings(raw).filter { $0.hasPrefix("image repeats") }.isEmpty)
        if section != .songs && section != .shop {
            #expect(nodes.contains { $0.role == "AXHeading" && !$0.name.isEmpty })
        }
        #expect(model.navigation.selected.section == section || section == .shop && model.navigation.selected == .shop)
    }
}

/// The real menu remains discoverable, with dimmed choices and checked layout following the actual Shop page.
@MainActor
@Test func akChromeNativeMenusAndShopLayout() async throws {
    let (owner, window, model) = try await akChromeShell(false, .leaderboards)
    defer { withExtendedLifetime(owner) { window.close() } }
    let menu = try akChromeMenu(owner)
    let view = try akChromeSubmenu(menu, "View")
    let profile = try akChromeSubmenu(menu, "Profile")
    let instrument = try akChromeSubmenu(view, "Instrument")
    let band = try akChromeSubmenu(view, "Band Size")
    owner.menuDelegate?.menuNeedsUpdate(view)
    owner.menuDelegate?.menuNeedsUpdate(instrument)
    owner.menuDelegate?.menuNeedsUpdate(band)
    owner.menuDelegate?.menuNeedsUpdate(profile)
    #expect(view.items.filter { ["Sort…", "Filter…", "Rank By", "Instrument", "Band Size", "as List", "as Grid"].contains($0.title) }
        .map(\.title) == ["Sort…", "Filter…", "Rank By", "Instrument", "Band Size", "as List", "as Grid"])
    for title in ["Sort…", "Filter…", "as List", "as Grid"] {
        #expect(!(try akChromeItem(view, title)).isEnabled)
    }
    #expect(try akChromeItem(view, "Instrument").isEnabled)
    #expect(try akChromeItem(view, "Band Size").isEnabled)
    #expect(try akChromeItem(view, "Sort…").accessibilityRole() == .menuItem)
    #expect(try akChromeItem(view, "Instrument").accessibilityRole() == .menuItem)
    #expect(try akChromeItem(view, "as List").accessibilityRole() == .menuItem)
    #expect(instrument.items.allSatisfy { !$0.isEnabled && $0.state == .off })
    #expect(band.items.map(\.title) == BandType.allCases.map(\.label))
    #expect(band.items.allSatisfy { !$0.isEnabled && $0.state == .off })
    #expect(!(try akChromeItem(profile, "Select This Profile")).isEnabled)
    owner.select(.shop)
    try await akJourneyAwait { (try? akChromeNodes(window).contains { $0.id.hasPrefix("fst.shop.") && $0.name.contains("Fixture Pulse") }) == true }
    owner.menuDelegate?.menuNeedsUpdate(view)
    for title in ["Sort…", "Filter…", "as List", "as Grid"] {
        #expect(try akChromeItem(view, title).isEnabled)
    }
    let layout = try #require(owner.publishedMenus.page?.layout)
    #expect(layout.isGrid == ((try akChromeItem(view, "as Grid")).state == .on))
    #expect(try akChromeItem(view, "as List").action == #selector(AKMainWindowController.fstLayout(_:)))
    #expect(try akChromeItem(view, "as Grid").action == #selector(AKMainWindowController.fstLayout(_:)))
    #expect(model.navigation.selected == .shop)
    let storage = try #require(UserDefaults(suiteName: "fst.tests.ak-chrome.shop.\(UUID().uuidString)"))
    let preferences = PagePreferenceStore(defaults: storage)
    let isolated = AKShopViewController(context: owner.context, preferences: preferences)
    let hosted = akJourneyWindow(isolated, size: CGSize(width: 900, height: 650))
    defer { hosted.close() }
    try await akJourneyAwait { isolated.pageMenus.page?.layout != nil }
    for (grid, title) in [(false, "as List"), (true, "as Grid")] {
        let item = try akChromeItem(view, title)
        #expect(item.tag == (grid ? 1 : 0))
        isolated.pageMenus.page?.layout?.select(grid)
        #expect(isolated.pageMenus.page?.layout?.isGrid == grid)
        #expect(preferences.value(PagePreferences.shopViewMode) == (grid ? "grid" : "list"))
    }
    try akChromePress(view, "Filter…")
    try await akJourneyAwait { window.attachedSheet?.contentViewController is AKShopFilterController }
    owner.menuDelegate?.menuNeedsUpdate(view)
    for title in ["Sort…", "Filter…", "as List", "as Grid"] {
        #expect(!(try akChromeItem(view, title)).isEnabled)
    }
    owner.dismissSheet()
    try await akJourneyAwait { window.attachedSheet == nil }
}

/// An actual missing-catalogue Shop row still names its official action; grid exposes that action without opening a browser.
@MainActor
@Test func akChromeShopMissingCatalogueAndGridNameOfficialAction() async throws {
    let origin = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: origin, transport: AKChromeShopTransport())
    let model = MacAppModel(session: FestivalSession(factory: { client }), storage: nil)
    let storage = try #require(UserDefaults(suiteName: "fst.tests.ak-chrome.shop-missing.\(UUID().uuidString)"))
    let preferences = PagePreferenceStore(defaults: storage)
    let context = AKContext(model: model, navigator: nil, section: .shop)
    for grid in [false, true] {
        preferences.set(PagePreferences.shopViewMode, grid ? "grid" : "list")
        let page = AKShopViewController(context: context, preferences: preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 900, height: 650))
        defer { window.close() }
        try await akJourneyAwait { akChromeHas(window, "fst.shop.external.fixture-pulse") }
        let nodes = try akChromeNodes(window)
        #expect(nodes.contains { $0.id == "fst.shop.external.fixture-pulse" && $0.name.contains("Open Official Item Shop") })
        #expect(nodes.contains { $0.id == "fst.shop.song.fixture-pulse" && $0.role == "AXStaticText"
            && !$0.name.contains("Song Details") })
        let list = try #require(akChromeViews(page.view).compactMap { $0 as? AKSongsList }.first)
        #expect(list.onActivate != nil && list.selectionCount == 2)
        if grid {
            let menu = try #require(list.menu(for: "fixture-pulse"))
            #expect(menu.items.contains { $0.title == "Open Official Item Shop" && $0.action != nil })
        }
    }
}

/// The native global account actions remain two separate, named toolbar items without separate spoken decoration.
@MainActor
@Test func akChromeNativeToolbarAccountLabelsAndTargets() async throws {
    let (owner, window, model) = try await akChromeShell(true)
    defer { withExtendedLifetime(owner) { window.close() } }
    let toolbar = try #require(window.toolbar)
    let bell = try #require(toolbar.items.first { $0.itemIdentifier == .akNotifications })
    let profile = try #require(toolbar.items.first { $0.itemIdentifier == .akProfile })
    let placeholders: Set<NSToolbarItem.Identifier> = [.flexibleSpace, .space, .toggleSidebar, .sidebarTrackingSeparator]
    #expect(toolbar.items.filter { $0.label.isEmpty }.allSatisfy { placeholders.contains($0.itemIdentifier) })
    #expect(toolbar.items.filter { $0.itemIdentifier.rawValue.hasPrefix("fst.") }.allSatisfy { !$0.label.isEmpty })
    #expect(bell.label == "Notifications" && bell.toolTip == bell.label)
    #expect(profile.label == "Show Statistics for Fixture Player 1")
    #expect(toolbar.items.filter { $0.itemIdentifier == .akNotifications || $0.itemIdentifier == .akProfile }.map(\.itemIdentifier)
        == [.akNotifications, .akProfile])
    let avatar = try #require(profile.image)
    #expect(bell.image != nil && !avatar.isTemplate)
    #expect(avatar.size == NSSize(width: 30, height: 30))
    let bitmap = try #require(avatar.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let pixels = NSBitmapImageRep(cgImage: bitmap)
    #expect(try #require(pixels.colorAt(x: 0, y: 0)).alphaComponent == 0)
    #expect(try #require(pixels.colorAt(x: bitmap.width / 2, y: bitmap.height / 2)).alphaComponent > 0.95)
    model.session.deselectPlayer()
    try await akJourneyAwait { !toolbar.items.contains { $0.itemIdentifier == .akNotifications } }
    let choose = try akChromeToolbarItem(window, .akProfile)
    #expect(choose.label == "Select Profile")
    let add = try #require(choose.image)
    #expect(add.isTemplate && add !== avatar)
}

/// The real menu dispatches Profile actions and Suggestions Filter, and dims covered page commands.
@MainActor
@Test func akChromeNativeMenuActionsAndSheetBlocking() async throws {
    let (owner, window, model) = try await akChromeShell(true, .suggestions)
    defer { withExtendedLifetime(owner) { window.close() } }
    let menu = try akChromeMenu(owner)
    let view = try akChromeSubmenu(menu, "View")
    let profile = try akChromeSubmenu(menu, "Profile")
    try await akJourneyAwait { owner.publishedMenus.page?.filter != nil }
    owner.menuDelegate?.menuNeedsUpdate(view)
    try akChromePress(view, "Filter…")
    try await akJourneyAwait { window.attachedSheet?.contentViewController is AKSuggestionsFilterController }
    owner.menuDelegate?.menuNeedsUpdate(view)
    owner.menuDelegate?.menuNeedsUpdate(profile)
    #expect(!(try akChromeItem(view, "Filter…")).isEnabled)
    #expect(!(try akChromeItem(view, "Sort…")).isEnabled)
    #expect(!(try akChromeItem(profile, "Find Rival…")).isEnabled)
    owner.dismissSheet()
    try await akJourneyAwait { window.attachedSheet == nil }
    model.session.deselectPlayer()
    owner.select(.songs)
    owner.push(.player(accountId: "fixture-player-2", displayName: "Fixture Player 2"))
    try await akJourneyAwait { owner.publishedMenus.profile?.performIdentity != nil }
    owner.menuDelegate?.menuNeedsUpdate(profile)
    let identity = try akChromeItem(profile, "Select This Profile")
    #expect(identity.isEnabled)
    profile.performActionForItem(at: profile.index(of: identity))
    try await akJourneyAwait { model.session.selectedPlayer?.accountId == "fixture-player-2" }
    owner.menuDelegate?.menuNeedsUpdate(profile)
    #expect(!(try akChromeItem(profile, "Select This Profile")).isEnabled)
}

/// Real page commands stay discoverable before a sheet and are dimmed while it covers them.
@MainActor
@Test func akChromeSheetBlocksPreviouslyEnabledProfileCommands() async throws {
    let account = "f1c749eb07c32578cfa3e59ec38c03a8"
    let rival = AppRoute.rivalDetail(rivalId: account, name: "Fixture Rival Golf", scope: .song(instruments: ["Solo_Guitar"]))
    let cases: [(AppRoute?, String)] = [
        (nil, "Find Rival…"), (rival, "View Rival's Profile"),
        (.player(accountId: "fixture-player-2", displayName: "Fixture Player 2"), "Switch to This Profile"),
    ]
    for (route, title) in cases {
        let (owner, window, _) = try await akChromeShell(true, .rivals)
        defer { withExtendedLifetime(owner) { window.close() } }
        if case .rivalDetail? = route {
            owner.selectDetail(rival)
        } else if let route { owner.push(route) }
        try await akJourneyAwait {
            switch title {
            case "Find Rival…": owner.publishedMenus.page?.findRival != nil
            case "View Rival's Profile": owner.publishedMenus.profile?.viewRivalProfile != nil
            default: owner.publishedMenus.profile?.performIdentity != nil
            }
        }
        let menu = try akChromeMenu(owner)
        let profile = try akChromeSubmenu(menu, "Profile")
        owner.menuDelegate?.menuNeedsUpdate(profile)
        let command = try akChromeItem(profile, title)
        #expect(command.isEnabled)
        #expect((try akChromeItem(profile, "Select/Switch Profile…")).isEnabled)
        owner.presentSheet(AKSheets.search(context: owner.context.with(surface: .sheet)))
        try await akJourneyAwait { window.attachedSheet?.contentViewController is AKSearchSheetController }
        owner.menuDelegate?.menuNeedsUpdate(profile)
        #expect(!command.isEnabled)
        #expect(!(try akChromeItem(profile, "Select/Switch Profile…")).isEnabled)
        if title != "Find Rival…" { #expect(!(try akChromeItem(profile, "Find Rival…")).isEnabled) }
        if title != "View Rival's Profile" { #expect(!(try akChromeItem(profile, "View Rival's Profile")).isEnabled) }
        owner.dismissSheet()
        try await akJourneyAwait { window.attachedSheet == nil }
        owner.menuDelegate?.menuNeedsUpdate(profile)
        #expect(command.isEnabled)
        #expect((try akChromeItem(profile, "Select/Switch Profile…")).isEnabled)
    }
}

/// The native Profile menu opens the exact rival account from Rivalry and Rival Detail.
@MainActor
@Test func akChromeNativeRivalMenuOpensTheExactProfile() async throws {
    let (owner, window, model) = try await akChromeShell(true, .rivals)
    defer { withExtendedLifetime(owner) { window.close() } }
    let menu = try akChromeMenu(owner)
    let profile = try akChromeSubmenu(menu, "Profile")
    let id = "f1c749eb07c32578cfa3e59ec38c03a8"
    let scope = RivalScope.song(instruments: ["Solo_Guitar"])
    for detail in [false, true] {
        let route: AppRoute = detail ? .rivalDetail(rivalId: id, name: "Fixture Rival Golf", scope: scope)
            : .rivalry(rivalId: id, mode: "closest_battles", name: "Fixture Rival Golf", scope: scope)
        if detail { owner.selectDetail(route) } else { owner.push(route) }
        try await akJourneyAwait { owner.publishedMenus.profile?.viewRivalProfile != nil }
        owner.menuDelegate?.menuNeedsUpdate(profile)
        try akChromePress(profile, "View Rival's Profile")
        try await akJourneyAwait {
            if case .player(let account, _)? = model.navigation.paths[.rivals]?.last { return account == id }
            return false
        }
        let last = try #require(model.navigation.paths[.rivals]?.last)
        guard case let .player(account, name) = last else { Issue.record("Rival Profile menu did not open a player"); return }
        #expect(account == id && name == "Fixture Rival Golf")
        owner.pop()
        owner.pop()
    }
}

/// The native menu's band sizes are checked and selecting Trios updates the live board's caption.
@MainActor
@Test func akChromeNativeBandMenuFollowsSelection() async throws {
    let (owner, window, model) = try await akChromeShell(false, .leaderboards)
    defer { withExtendedLifetime(owner) { window.close() } }
    owner.selectDetail(.bandRankings(bandType: "Band_Duets", rankBy: "totalscore"))
    try await akJourneyAwait { owner.publishedMenus.bandSize != nil }
    let menu = try akChromeMenu(owner)
    let view = try akChromeSubmenu(menu, "View")
    let band = try akChromeSubmenu(view, "Band Size")
    owner.menuDelegate?.menuNeedsUpdate(band)
    #expect(band.items.map(\.title) == BandType.allCases.map(\.label))
    #expect(band.items.allSatisfy { $0.isEnabled })
    #expect(try akChromeItem(band, "Duos").state == .on)
    try akChromePress(band, "Trios")
    owner.menuDelegate?.menuNeedsUpdate(band)
    #expect(try akChromeItem(band, "Trios").state == .on)
    #expect(try akChromeItem(band, "Duos").state == .off)
    #expect(owner.publishedMenus.bandSize?.selected == .trios)
    #expect(model.navigation.paths[.leaderboards] == [.bandRankings(bandType: "Band_Duets", rankBy: "totalscore")])
    try await akJourneyAwait { (try? akChromeNodes(window).contains { $0.id == "fst.band-rankings.title" && $0.name == "Trios Rankings" }) == true }
}
}
#endif
