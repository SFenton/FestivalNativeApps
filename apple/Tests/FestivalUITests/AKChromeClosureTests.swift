#if os(macOS)
import AppKit
import CryptoKit
import FestivalAppSupport
import FestivalCore
import QuartzCore
import Testing
@testable import FestivalUI

// MARK: - Shell closure evidence

@MainActor
private func akClosureShell(_ destination: MacDestination = .rivals) async throws
    -> (AKMainWindowController, NSWindow, MacAppModel) {
    let model = MacAppModel(session: try await akJourneySession(player: true), storage: nil, initial: destination)
    let owner = AKMainWindowController(model: model)
    let window = try #require(owner.window)
    window.isReleasedWhenClosed = false
    window.orderOut(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    return (owner, window, model)
}

@MainActor
private func akClosureView(_ view: NSView, _ id: String) -> NSView? {
    if view.accessibilityIdentifier() == id { return view }
    return view.subviews.lazy.compactMap { akClosureView($0, id) }.first
}

@MainActor
private func akClosureRows(_ page: AKRivalsListController) -> [String] {
    (0..<page.table.numberOfRows).compactMap { row in
        page.tableView(page.table, viewFor: nil, row: row)?.accessibilityIdentifier()
    }
}

@MainActor
private func akClosureCommonAncestor(_ first: NSView, _ second: NSView) -> NSView? {
    var candidate: NSView? = first
    while let view = candidate {
        var other: NSView? = second
        while let ancestor = other {
            if ancestor === view { return view }
            other = ancestor.superview
        }
        candidate = view.superview
    }
    return nil
}

@MainActor
private func akClosureKey(_ window: NSWindow, _ code: UInt16) throws {
    let flags: NSEvent.ModifierFlags = code == 125 || code == 126 || code == 119 ? [.function, .numericPad] : []
    let characters = code == 125 ? "\u{F701}" : code == 126 ? "\u{F700}" : code == 119 ? "\u{F72B}" : "\r"
    for type in [NSEvent.EventType.keyDown, .keyUp] {
        let event = try #require(NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
        window.sendEvent(event)
    }
}

/// Captures a paired Shop edge with its reachable AX, frame and responder evidence.
@MainActor
private func akClosureShopCapture(_ window: NSWindow, pair: String) throws {
    let root = try #require(window.contentView)
    let image = try akJourneyBitmap(window, name: "edge-\(pair)", reachableOnly: true)
    let png = try nativeHostedPNG(image, filename: "ak-edge-\(pair).png", environment: "FST_AK_RENDER_OUT")
    let nodes = akJourneyReachableAX(root)
    let ax = nodes.map { "\($0.id) | \($0.role) | \($0.name) | \($0.value) | \($0.selected)" }.joined(separator: "\n")
    let pngHash = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
    let axBytes: Data
    if let directory = ProcessInfo.processInfo.environment["FST_AK_AX_OUT"] {
        axBytes = try Data(contentsOf: URL(fileURLWithPath: directory).appendingPathComponent("ak-edge-\(pair).ax.txt"))
    } else {
        axBytes = Data(ax.utf8)
    }
    let axHash = SHA256.hash(data: axBytes).map { String(format: "%02x", $0) }.joined()
    let focus = window.firstResponder as? NSView
    print("SHOP_EDGE pair=\(pair) window=\(window.frame) content=\(root.bounds) pixels=\(image.width)x\(image.height) focusID=\(focus?.accessibilityIdentifier() ?? "") responder=\(String(describing: window.firstResponder)) pngSHA256=\(pngHash) axSHA256=\(axHash)")
    for node in nodes {
        print("SHOP_EDGE_AX pair=\(pair) id=\(node.id) role=\(node.role) name=\(node.name) value=\(node.value) enabled=\(node.enabled) selected=\(node.selected) frame=\(node.frame)")
    }
}

@MainActor
@Suite(.serialized)
struct AKChromeClosureTests {
    @Test func focusedBoardHeaderOpensSongDetailAndBackReturnsToTheSameBoard() async throws {
        let (owner, window, model) = try await akClosureShell(.songs)
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let song = try #require(try await model.session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let board = AppRoute.songLeaderboard(song, .lead, 1)
        owner.push(board)
        let header = try #require(akClosureView(root, "fst.song-leaderboard.header") as? AKSongBoardHeader)
        #expect(window.makeFirstResponder(header))
        try akClosureKey(window, 36)
        try await akJourneyAwait { akClosureView(root, "fst.song-detail.hero") != nil }
        #expect(model.navigation.paths[.songs] == [board, .songDetail(song)])
        owner.pop()
        try await akJourneyAwait { akClosureView(root, "fst.song-leaderboard.header") === header }
        #expect(model.navigation.paths[.songs] == [board])
    }

    @Test func nativeRivalRouteSelectsItsRowAndArrowsFollowTheOpenDetail() async throws {
        let (owner, window, model) = try await akClosureShell()
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        try await akJourneyAwait { akClosureView(root, "fst.rivals.list") != nil
            && ((akClosureView(root, "fst.rivals.list") as? AKRivalsTable)?.numberOfRows ?? 0) > 3 }
        let table = try #require(akClosureView(root, "fst.rivals.list") as? AKRivalsTable)
        let page = try #require(table.delegate as? AKRivalsListController)
        try await akJourneyAwait {
            let rows = akClosureRows(page)
            return rows.filter { $0.hasPrefix("fst.rivals.row.") }.count >= 2 && !rows.contains("fst.rivals.loading")
        }
        let ids = akClosureRows(page).filter { $0.hasPrefix("fst.rivals.row.") }.reduce(into: [String]()) { result, id in
            if !result.contains(id) { result.append(id) }
        }
        #expect(ids.count >= 2)
        let first = try #require(ids.first)
        let second = try #require(ids.dropFirst().first)
        let account = String(first.dropFirst("fst.rivals.row.".count))
        model.navigation.paths[.rivals] = [.rivalDetail(rivalId: account, name: "Fixture", scope: nil)]
        try await akJourneyAwait { akJourneyAX(root).contains { $0.id == first && $0.selected } }
        let reading = akJourneyAX(root)
        let sidebar = try #require(reading.firstIndex { $0.id == "fst.nav.rivals" })
        let list = try #require(reading.firstIndex { $0.id == "fst.rivals.list" })
        let trailing = try #require(reading.firstIndex { $0.id == "fst.split.trailing" })
        #expect(sidebar < list && list < trailing)
        #expect(!reading.contains { $0.id == "fst.split.divider" })
        let rowIDs = akClosureRows(page)
        let firstRow = try #require(rowIDs.firstIndex(of: first))
        let secondRow = try #require(rowIDs.firstIndex(of: second))
        table.scrollRowToVisible(firstRow)
        let firstCell = try #require(table.rowView(atRow: firstRow, makeIfNecessary: true)?.view(atColumn: 0) as? AKRivalsCell)
        let secondCell = try #require(table.rowView(atRow: secondRow, makeIfNecessary: true)?.view(atColumn: 0) as? AKRivalsCell)
        #expect(firstCell.isCurrent && !secondCell.isCurrent)
        firstCell.displayIfNeeded()
        let highlighted = try nativeHostedCache(firstCell, in: firstCell.bounds)
        #expect(model.navigation.splitDestinations == [.rivals])
        #expect(window.makeFirstResponder(table))
        for _ in 0..<page.selectionCount {
            if page.selectedItem?.id == second { break }
            let previous = page.selectedIndex
            try akClosureKey(window, 125)
            try await akJourneyAwait { page.selectedIndex != previous }
        }
        #expect(page.selectedItem?.id == second)
        #expect(!firstCell.isCurrent && secondCell.isCurrent)
        firstCell.displayIfNeeded()
        let unselected = try nativeHostedCache(firstCell, in: firstCell.bounds)
        #expect(nativeHostedSignature(highlighted) != nativeHostedSignature(unselected))
        try await akJourneyAwait {
            guard case let .rivalDetail(id, _, _)? = model.navigation.paths[.rivals]?.last else { return false }
            return "fst.rivals.row.\(id)" == second
        }
        #expect(model.navigation.paths[.rivals]?.count == 1)
        try await akJourneyAwait { akJourneyAX(root).contains { $0.id == second && $0.selected } }
        #expect(window.firstResponder === table)
        model.navigation.paths[.rivals] = [.rivalDetail(rivalId: "not-a-visible-rival", name: nil, scope: nil)]
        try await akJourneyAwait { page.selectedItem == nil }
        #expect(!akJourneyAX(root).contains { $0.id.hasPrefix("fst.rivals.row.") && $0.selected })
        #expect(model.navigation.splitDestinations == [.rivals])
        #expect(owner.closeDetail())
        #expect(model.navigation.splitDestinations.isEmpty)
    }

    @Test func nativeCompeteRivalRouteAlsoSelectsItsLeadingRow() async throws {
        let (owner, window, model) = try await akClosureShell(.compete)
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let table = try #require(akClosureView(root, "fst.rivals.list") as? AKRivalsTable)
        let page = try #require(table.delegate as? AKRivalsListController)
        try await akJourneyAwait {
            page.groupRows.contains { $0.id == "rivals.Solo_Guitar" }
                && page.groupRows.contains { $0.id == "rivals.Solo_Bass" }
                && akClosureRows(page).contains { $0.hasPrefix("fst.rivals.row.") }
        }
        let account = "f1c749eb07c32578cfa3e59ec38c03a8"
        let identifier = "fst.rivals.row.\(account)"
        let scopes: [RivalScope] = [.song(instruments: ["Solo_Guitar"]), .song(instruments: ["Solo_Bass"])]
        for scope in scopes {
            let route = AppRoute.rivalDetail(rivalId: account, name: "Fixture Rival Golf", scope: scope)
            model.navigation.paths[.compete] = [route]
            try await akJourneyAwait {
                page.selectedItem?.id == identifier && akJourneyAX(root).contains {
                    $0.id == "fst.rival-detail.title" && $0.role == "AXHeading"
                        && $0.name == "Fixture Rival Golf, \(RivalDetailScreen.subtitle(for: scope))"
                }
            }
            #expect(page.selectedItem?.selectionRoute == route)
            #expect(page.selectedItem?.id == identifier)
            #expect(table.selectedRowIndexes.count == 1)
            table.scrollRowToVisible(table.selectedRow)
            try await akJourneyAwait { akJourneyAX(root).contains { $0.id == identifier && $0.selected } }
            let reading = akJourneyAX(root)
            let sidebar = try #require(reading.firstIndex { $0.id == "fst.nav.compete" })
            let list = try #require(reading.firstIndex { $0.id == "fst.rivals.list" })
            let trailing = try #require(reading.firstIndex { $0.id == "fst.split.trailing" })
            #expect(sidebar < list && list < trailing)
            #expect(!reading.contains { $0.id == "fst.split.divider" })
            #expect(reading.filter { $0.id == identifier && $0.selected }.count == 1)
            #expect(model.navigation.paths[.compete] == [route])
            #expect(model.navigation.splitDestinations == [.compete])
        }
        window.setContentSize(MacWindowMetrics.minimum)
        window.contentView?.layoutSubtreeIfNeeded()
        try await akJourneyAwait { model.navigation.splitDestinations.isEmpty }
    }

    @Test func nativeLeaderboardsViewAllExposesOpenedSelection() async throws {
        let (owner, window, model) = try await akClosureShell(.leaderboards)
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let id = "fst.leaderboards.card.Solo_Guitar.view-all"
        try await akJourneyAwait { akClosureView(root, id) != nil }
        let viewAll = try #require(akClosureView(root, id) as? AKViewAllButton)
        #expect(!viewAll.isAccessibilitySelected())
        #expect(viewAll.accessibilityPerformPress())
        try await akJourneyAwait { viewAll.isAccessibilitySelected() }
        #expect(akJourneyAX(root).contains { $0.id == id && $0.selected })
        #expect(model.navigation.paths[.leaderboards] == [.fullRankings(instrument: .lead, rankBy: "totalscore")])
        #expect(owner.closeDetail())
        #expect(!viewAll.isAccessibilitySelected())
    }

    @Test func nativeShellShopMenuSwitchesLayoutWithIsolatedPreferences() async throws {
        let model = MacAppModel(session: try await akJourneySession(), storage: nil, initial: .shop)
        let defaults = try #require(UserDefaults(suiteName: "fst.tests.ak-chrome-closure.\(UUID().uuidString)"))
        let preferences = PagePreferenceStore(defaults: defaults)
        preferences.set(PagePreferences.shopViewMode, "list")
        let owner = AKMainWindowController(model: model) { section, context in
            if section == .shop { return AKShopViewController(context: context, preferences: preferences) }
            return AKRouteDestination.root(for: section, context: context)
        }
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        defer { withExtendedLifetime(owner) { window.close() } }
        try await akJourneyAwait { owner.publishedMenus.page?.layout != nil }
        let menu = AKMainMenu.build(owner: owner)
        let view = try #require(menu.item(withTitle: "View")?.submenu)
        owner.menuDelegate?.menuNeedsUpdate(view)
        let grid = try #require(view.item(withTitle: "as Grid"))
        #expect(grid.isEnabled && grid.state == .off)
        view.performActionForItem(at: view.index(of: grid))
        try await akJourneyAwait { owner.publishedMenus.page?.layout?.isGrid == true }
        #expect(preferences.value(PagePreferences.shopViewMode) == "grid")
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(grid.state == .on && view.item(withTitle: "as List")?.state == .off)
        let list = try #require(view.item(withTitle: "as List"))
        view.performActionForItem(at: view.index(of: list))
        try await akJourneyAwait { owner.publishedMenus.page?.layout?.isGrid == false }
        #expect(preferences.value(PagePreferences.shopViewMode) == "list")
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(list.state == .on && grid.state == .off)
    }

    /// Matches the selected-player Shop baseline, menu transition and internal Pulse action.
    @Test func selectedPlayerShopGridListAndPulseDetail() async throws {
        #if DEBUG
        try #require(ProcessInfo.processInfo.environment["FST_DEBUG_WINDOW_SIZE"] != nil,
                     "Set FST_DEBUG_WINDOW_SIZE to disable window frame autosaving")
        #else
        Issue.record("This hosted journey requires Debug to disable window frame autosaving")
        return
        #endif
        _ = NSApplication.shared
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: [])
        defer { fixture.terminate() }
        let defaults = try #require(AKHostedPreferences(id: UUID()))
        try #require(origin.scheme == "http" && origin.host == "127.0.0.1" && (origin.port ?? 0) > 0)
        let api = try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport())
        let identity = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(
            accountId: "fixture-player-1", displayName: "Fixture Player 1"
        ))
        defaults.set(try JSONEncoder().encode(identity), forKey: SelectedPlayerIdentity.storageKey)
        let session = FestivalSession(factory: { api }, selectionStorage: defaults, artworkSettingsStorage: defaults)
        let preferences = PagePreferenceStore(defaults: defaults)
        preferences.reset(PagePreferences.shopViewMode)
        let model = MacAppModel(session: session, storage: nil, preferences: defaults, initial: .shop)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: defaults), environment: [:])
        var externalAttempts: [URL] = []
        let owner = AKMainWindowController(model: model, launcher: launcher) { section, context in
            guard section == .shop else { return AKRouteDestination.root(for: section, context: context) }
            let page = AKShopViewController(context: context, preferences: preferences)
            page.openURL = { externalAttempts.append($0) }
            return page
        }
        let window = try #require(owner.window)
        window.setFrameAutosaveName("")
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 951, height: 669))
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        try #require(root.bounds.size == NSSize(width: 951, height: 669))
        #expect(session.selectedPlayer?.accountId == "fixture-player-1")
        #expect(preferences.value(PagePreferences.shopViewMode) == "grid")
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return owner.publishedMenus.page?.layout?.isGrid == true
                && nodes.contains { $0.id == "fst.shop.external.fixture-orbit" && $0.name.contains("Fixture Orbit") }
                && nodes.contains { $0.id == "fst.shop.external.fixture-pulse" && $0.name.contains("Fixture Pulse") }
                && nodes.contains { $0.id == "fst.shop.detail.fixture-pulse" && $0.enabled }
        }
        let gridNodes = akJourneyReachableAX(root)
        #expect(gridNodes.filter { ["fst.shop.external.fixture-orbit", "fst.shop.external.fixture-pulse"].contains($0.id) }
            .map(\.id) == ["fst.shop.external.fixture-orbit", "fst.shop.external.fixture-pulse"])
        let gridPulse = try #require(akClosureView(root, "fst.shop.external.fixture-pulse"))
        try #require(!gridPulse.isHiddenOrHasHiddenAncestor && !gridPulse.visibleRect.isEmpty)
        #expect(!gridNodes.contains { $0.id == "fst.shop.song.fixture-pulse" })
        try akClosureShopCapture(window, pair: "shop-grid")

        let menu = AKMainMenu.build(owner: owner)
        let view = try #require(menu.item(withTitle: "View")?.submenu)
        owner.menuDelegate?.menuNeedsUpdate(view)
        let list = try #require(view.item(withTitle: "as List"))
        #expect(list.isEnabled && list.state == .off)
        view.performActionForItem(at: view.index(of: list))
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return owner.publishedMenus.page?.layout?.isGrid == false
                && nodes.contains { $0.id == "fst.shop.song.fixture-orbit" && $0.role == "AXButton" && $0.enabled }
                && nodes.contains { $0.id == "fst.shop.song.fixture-pulse" && $0.role == "AXButton" && $0.enabled }
        }
        #expect(preferences.value(PagePreferences.shopViewMode) == "list")
        owner.menuDelegate?.menuNeedsUpdate(view)
        #expect(list.state == .on && view.item(withTitle: "as Grid")?.state == .off)
        let listNodes = akJourneyReachableAX(root)
        let rows = listNodes.filter { ["fst.shop.song.fixture-orbit", "fst.shop.song.fixture-pulse"].contains($0.id) }
        try #require(rows.map(\.id) == ["fst.shop.song.fixture-orbit", "fst.shop.song.fixture-pulse"])
        #expect(rows[0].name.contains("Fixture Orbit") && rows[1].name.contains("Fixture Pulse"))
        #expect(!listNodes.contains { $0.id == "fst.shop.detail.fixture-pulse" })
        let pulse = try #require(akClosureView(root, "fst.shop.song.fixture-pulse"))
        try #require(!pulse.isHiddenOrHasHiddenAncestor && !pulse.visibleRect.isEmpty)
        try akClosureShopCapture(window, pair: "shop-list")

        try #require(pulse.accessibilityPerformPress())
        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(root)
            return nodes.contains { $0.id == "fst.song-detail.hero-title" && $0.name == "Fixture Pulse" }
                && nodes.contains { $0.id == "fst.song-detail.history.row.0" && $0.name.contains("850,000") }
                && !nodes.contains { $0.id == "fst.song-detail.loading" }
        }
        guard case let .songDetail(song)? = model.navigation.paths[.shop]?.last else {
            Issue.record("Shop Pulse did not open Song Detail in the shell")
            return
        }
        #expect(song.songId == "fixture-pulse")
        #expect(model.navigation.selected == .shop)
        #expect(externalAttempts.isEmpty)
        try akClosureShopCapture(window, pair: "shop-song-detail")
    }

    @Test func nativeShellOwnsOneBackdropAcrossPaneChanges() async throws {
        let (owner, window, model) = try await akClosureShell(.leaderboards)
        defer { withExtendedLifetime(owner) { window.close() } }
        let coordinator = model.session.backgroundCoordinator
        let token = try #require(coordinator.topToken)
        #expect(coordinator.resolvedMode == .carousel)
        let song = try #require(try await model.session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        owner.select(.songs)
        owner.push(.songDetail(song))
        #expect(coordinator.topToken == token && coordinator.resolvedMode == .song(song.albumArt))
        owner.selectDetail(.songLeaderboard(song, .lead, 1))
        #expect(coordinator.topToken == token && coordinator.resolvedMode == .song(song.albumArt))
        owner.push(.player(accountId: "fixture-player-2", displayName: "Fixture Player 2"))
        #expect(coordinator.topToken == token && coordinator.resolvedMode == .carousel)
        owner.pop()
        #expect(coordinator.topToken == token && coordinator.resolvedMode == .song(song.albumArt))
        window.close()
        #expect(coordinator.topToken == nil)
    }

    @Test func nativeSplitLeadingArtworkWinsOverCompetingTrailingArtwork() async throws {
        let (owner, window, model) = try await akClosureShell(.songs)
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        let coordinator = model.session.backgroundCoordinator
        let token = try #require(coordinator.topToken)
        let catalogue = try await model.session.catalog().catalog.songs
        let leading = try #require(catalogue.first { $0.songId == "fixture-pulse" })
        let trailing = try #require(catalogue.first { $0.songId == "fixture-orbit" })
        #expect(leading.albumArt != trailing.albumArt)
        owner.push(.songDetail(leading))
        try await akJourneyAwait { akClosureView(root, "fst.song-detail.hero") != nil }
        #expect(coordinator.resolvedMode == .song(leading.albumArt))
        owner.selectDetail(.songLeaderboard(trailing, .lead, 1))
        try await akJourneyAwait { akClosureView(root, "fst.split.trailing") != nil }
        #expect(coordinator.topToken == token)
        #expect(coordinator.resolvedMode == .song(leading.albumArt))
        #expect(owner.closeDetail())
        #expect(coordinator.topToken == token && coordinator.resolvedMode == .song(leading.albumArt))
    }

    @Test func nativeToolbarAccountButtonsExposeOnlyTheirRealAX() async throws {
        let fixture = await scrollingNotificationsSession(newCount: 11, olderCount: 2)
        defer { forgetScrollingAccount(fixture.accountId) }
        let model = MacAppModel(session: fixture.session, storage: nil)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("")
        window.setContentSize(MacWindowMetrics.defaultSize)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer { withExtendedLifetime(owner) { window.close() } }
        let toolbar = try #require(window.toolbar)
        let bell = try #require(toolbar.items.first { $0.itemIdentifier == .akNotifications }?.view as? NSButton)
        let profile = try #require(toolbar.items.first { $0.itemIdentifier == .akProfile }?.view as? NSButton)
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(bell.accessibilityRole() == .button && bell.isAccessibilityElement())
        #expect(bell.accessibilityIdentifier() == "fst.toolbar.notifications")
        #expect(bell.accessibilityLabel() == "Notifications, 11 unread")
        #expect(bell.accessibilityValue() as? String == nil)
        #expect(bell.toolTip == "Notifications, 11 unread")
        #expect(profile.accessibilityRole() == .button && profile.isAccessibilityElement())
        #expect(profile.accessibilityIdentifier() == "fst.toolbar.profile")
        #expect(profile.accessibilityLabel() == "Show Statistics for Fixture Player")
        #expect(profile.accessibilityHelp() == "Opens your statistics")
        #expect(profile.toolTip == "Show Statistics for Fixture Player")
        #expect(profile.image?.size == NSSize(width: 30, height: 30))
        #expect(akJourneyAX(bell).filter(\.isElement).count == 1)
        #expect(akJourneyAX(profile).filter(\.isElement).count == 1)
        let ids = ["fst.toolbar.notifications", "fst.toolbar.profile"]
        try await akJourneyAwait {
            akJourneyToolbarAX(toolbar, window: window, mountedViews: [bell, profile])
                .filter { $0.isElement && ids.contains($0.id) }.map(\.id) == ids
        }
        let ordered = akJourneyToolbarAX(toolbar, window: window, mountedViews: [bell, profile])
            .filter { $0.isElement && ids.contains($0.id) }
        #expect(ordered.map(\.id) == ["fst.toolbar.notifications", "fst.toolbar.profile"])
        #expect(ordered.map(\.name) == ["Notifications, 11 unread", "Show Statistics for Fixture Player"])
        let bellNode = try #require(ordered.first { $0.id == "fst.toolbar.notifications" })
        let profileNode = try #require(ordered.first { $0.id == "fst.toolbar.profile" })
        #expect(bell.bounds.width == 30 && bell.bounds.height == 30)
        #expect(profile.bounds.width == 30 && profile.bounds.height == 30)
        try await akJourneyAwait { akClosureCommonAncestor(bell, profile) != nil }
        let parent = try #require(akClosureCommonAncestor(bell, profile))
        let bellFrame = bell.convert(bell.bounds, to: parent)
        let profileFrame = profile.convert(profile.bounds, to: parent)
        #expect(bellFrame.width > 0 && bellFrame.height > 0 && profileFrame.width > 0 && profileFrame.height > 0)
        #expect(bellFrame.maxX <= profileFrame.minX)
        #expect(bellFrame.intersection(profileFrame).isEmpty)
        #expect(bellNode.role == "AXButton" && profileNode.role == "AXButton")
        let center = fixture.session.notificationsCenter
        center.markSeen(center.unreadIds)
        try await akJourneyAwait { bell.accessibilityLabel() == "Notifications" }
        #expect(bell.accessibilityValue() as? String == nil)
        fixture.session.deselectPlayer()
        try await akJourneyAwait { !toolbar.items.contains { $0.itemIdentifier == .akNotifications } }
        let choose = try #require(toolbar.items.first { $0.itemIdentifier == .akProfile }?.view as? NSButton)
        #expect(choose === profile)
        #expect(choose.accessibilityLabel() == "Select Profile")
        #expect(choose.accessibilityHelp() == "Opens profile selection")
        #expect(choose.toolTip == "Select Profile")
        #expect(choose.image?.isTemplate == true)
    }

    @Test(arguments: [false, true])
    func splitMotionKeepsTheRealLayoutAndRemovesOnlyTheOutgoingDrawing(reduced: Bool) async throws {
        let model = MacAppModel(session: try await akJourneySession(), storage: nil)
        let stack = AKSectionStack(section: .leaderboards, context: AKContext(
            model: model, navigator: nil, section: .leaderboards
        ))
        let window = akJourneyWindow(stack, size: CGSize(width: 1_001, height: 640))
        defer { window.close() }
        var reduce = reduced
        stack.reflow.reduceMotion = { reduce }
        stack.apply(width: 1_001)
        let leading = try #require(stack.columnViews.leading)
        try await akJourneyAwait { akClosureView(leading, "fst.leaderboards.card.Solo_Guitar") != nil }
        model.navigation.paths[.leaderboards] = [.fullRankings(instrument: .lead, rankBy: "totalscore")]
        stack.apply(width: 1_001)
        let detail = try #require(akClosureView(stack.view, "fst.split.trailing"))
        #expect(stack.columnViews.leading === leading && leading.frame.width == 500)
        #expect(detail.frame.minX == 501 && detail.frame.width == 500)
        #expect(akJourneyAX(stack.view).filter { $0.id == "fst.split.trailing" }.count == 1)
        let enter = detail.layer?.animation(forKey: AKReflow.key) as? CAAnimationGroup
        #expect((leading.layer?.animation(forKey: AKReflow.key) == nil) == reduced)
        #expect((enter == nil) == reduced)
        if !reduced {
            let animations = try #require(enter?.animations as? [CABasicAnimation])
            #expect(enter?.duration == 0.3)
            let position = try #require(animations.first { $0.keyPath == "position" })
            let start = try #require(position.fromValue as? NSValue)
            let end = try #require(position.toValue as? NSValue)
            #expect(start.pointValue.x - end.pointValue.x == detail.frame.width)
            #expect(animations.first { $0.keyPath == "opacity" }?.fromValue as? Float == 0)
        }
        model.navigation.paths[.leaderboards] = []
        stack.apply(width: 1_001)
        #expect(leading.frame.width == 1_001 && detail.superview == nil)
        #expect(!akJourneyAX(stack.view).contains { $0.id == "fst.split.trailing" })
        let exit = stack.view.layer?.sublayers?.first { $0.name == "fst.reflow.exit" }
        #expect((exit == nil) == reduced)
        if !reduced {
            #expect(exit?.animation(forKey: AKReflow.key) != nil)
            reduce = true
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
            #expect(leading.layer?.animation(forKey: AKReflow.key) == nil)
            #expect(exit?.superlayer == nil)
        }
    }

    @Test func reopeningAnotherBoardDoesNotDropOrRestartThePreviousExit() async throws {
        let model = MacAppModel(session: try await akJourneySession(), storage: nil)
        let stack = AKSectionStack(section: .leaderboards, context: AKContext(
            model: model, navigator: nil, section: .leaderboards
        ))
        stack.reflow.reduceMotion = { false }
        let window = akJourneyWindow(stack, size: CGSize(width: 1_001, height: 640))
        defer { window.close() }
        func show(_ instrument: Instrument?) {
            model.navigation.paths[.leaderboards] = instrument.map {
                [.fullRankings(instrument: $0, rankBy: "totalscore")]
            } ?? []
            stack.apply(width: 1_001)
        }
        show(.lead)
        let root = try #require(stack.view.layer)
        show(nil)
        let exit = try #require(root.sublayers?.first { $0.name == "fst.reflow.exit" })
        let destination = exit.frame
        show(.bass)
        #expect(exit.superlayer === root && exit.frame == destination)
        #expect(exit.animation(forKey: AKReflow.key) != nil)
        #expect(akJourneyAX(stack.view).filter { $0.id == "fst.split.trailing" }.count == 1)
        show(.drums)
        #expect(exit.superlayer === root && exit.frame == destination)
        #expect(exit.animation(forKey: AKReflow.key) != nil)
        #expect(akJourneyAX(stack.view).filter { $0.id == "fst.split.trailing" }.count == 1)
        show(.lead)
        #expect(exit.superlayer == nil)
        #expect(root.sublayers?.contains { $0.name == "fst.reflow.exit" } == false)
        show(nil)
        let secondExit = try #require(root.sublayers?.first { $0.name == "fst.reflow.exit" })
        show(.bass)
        show(nil)
        #expect(root.sublayers?.filter { $0.name == "fst.reflow.exit" }.count == 2)
        show(.lead)
        #expect(secondExit.superlayer == nil)
        #expect(root.sublayers?.filter { $0.name == "fst.reflow.exit" }.count == 1)
        try await akJourneyAwait { root.sublayers?.contains { $0.name == "fst.reflow.exit" } == false }
        #expect(stack.hasDetailPane)
    }

    @Test(arguments: [false, true])
    func nativeSplitRendersOnlyTheContrastMidpoint(contrast: Bool) async throws {
        let model = MacAppModel(session: try await akJourneySession(player: true), storage: nil)
        let stack = AKSectionStack(section: .rivals, context: AKContext(model: model, navigator: nil, section: .rivals),
                                   increasedContrast: { contrast })
        let window = akJourneyWindow(stack, size: CGSize(width: 1_001, height: 720))
        defer { window.close() }
        stack.view.wantsLayer = true
        stack.view.layer?.backgroundColor = NSColor.black.cgColor
        model.navigation.paths[.rivals] = [.rivalDetail(rivalId: "f1c749eb07c32578cfa3e59ec38c03a8", name: "uwphe", scope: nil)]
        stack.apply(width: 1_001)
        stack.view.layoutSubtreeIfNeeded()
        let pane = try #require(akClosureView(stack.view, "fst.split.trailing"))
        let divider = akClosureView(stack.view, "fst.split.divider")
        #expect((divider != nil) == contrast)
        #expect(pane.frame.minX == 501 && pane.frame.width == 500)
        #expect(!akJourneyAX(stack.view).contains { $0.role == "AXSplitter" || $0.id == "fst.split.divider" })
        try await akJourneyAwait { akJourneyAX(stack.view).contains { $0.id == "fst.rivals.list" } }
        let nodes = akJourneyAX(stack.view)
        let list = try #require(nodes.firstIndex { $0.id == "fst.rivals.list" })
        let detail = try #require(nodes.firstIndex { $0.id == "fst.split.trailing" })
        #expect(list < detail && nodes[detail].name == "Detail")
        if let divider {
            #expect(divider.frame.minX == 500 && divider.frame.width == 1)
            #expect(!divider.isAccessibilityElement())
        }
        let bitmap = try akJourneyBitmap(window, name: "chrome-divider-\(contrast)")
        let pixels = NSBitmapImageRep(cgImage: bitmap)
        let x = Double(bitmap.width) / 1_001
        let y = bitmap.height / 2
        let center = try #require(pixels.colorAt(x: Int(500.5 * x), y: y))
        // The selected rival can paint all the way to the leading pane's edge.
        // Compare against the stack's known black background, not a moving cell.
        #expect(center.alphaComponent > 0.99)
        let difference = center.redComponent + center.greenComponent + center.blueComponent
        #expect(contrast ? difference > 0.08 : difference < 0.02)
    }
}
#endif
