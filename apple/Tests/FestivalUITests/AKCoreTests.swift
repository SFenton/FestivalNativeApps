#if os(macOS)
import AppKit
import Foundation
import FestivalAppSupport
import FestivalCore
import Testing
@testable import FestivalUI

// MARK: - Native Core

@MainActor
struct AKCoreTests {
    @Test func reusedRowRetainsOneTrackingAreaButNotThePreviousInteraction() throws {
        let row = AKRowView(frame: NSRect(x: 0, y: 0, width: 400, height: 48))
        let window = nativeHostedWindow(row, size: row.frame.size)
        defer { window.close() }
        row.updateTrackingAreas()
        let area = try #require(row.trackingAreas.first { $0.options.contains(.mouseEnteredAndExited) })
        row.hovered = true
        row.pressed = true
        row.isCurrent = true
        window.setContentSize(NSSize(width: 320, height: 64))
        row.updateTrackingAreas()
        row.prepareForReuse()
        row.updateTrackingAreas()
        let areas = row.trackingAreas.filter { $0.options.contains(.mouseEnteredAndExited) }
        #expect(areas.count == 1 && areas.first === area)
        #expect(area.options.contains([.activeInKeyWindow, .inVisibleRect]))
        #expect(!row.hovered && !row.pressed && !row.isCurrent)
    }

    @Test func desktopCompeteSplitsOnlyRivalDetail() {
        let rival = AppRoute.rivalDetail(rivalId: "rival", name: "Rival", scope: nil)
        let full = AppRoute.fullRankings(instrument: .lead, rankBy: "totalscore")
        let combo = AppRoute.fullComboRankings(combo: RankingCombo(instruments: [.lead, .bass])!, rankBy: "totalscore")
        let all = AppRoute.allRivals(scope: .song(instruments: [Instrument.lead.rawValue]))
        #expect(OnDemandSplitPolicy.cut(section: .compete, path: [rival], renderer: .desktop)?.selection == rival)
        #expect(OnDemandSplitPolicy.cut(section: .compete, path: [full], renderer: .desktop)?.selection == nil)
        #expect(OnDemandSplitPolicy.cut(section: .compete, path: [combo], renderer: .desktop)?.selection == nil)
        #expect(OnDemandSplitPolicy.cut(section: .compete, path: [all], renderer: .desktop)?.selection == nil)
        #expect(OnDemandSplitPolicy.cut(section: .compete, path: [full], renderer: .uikit)?.selection == full)
    }

    @Test func desktopSplitUsesContentMidpoint() {
        let context = OnDemandSplitPolicy.Context(
            container: CGRect(x: 0, y: 0, width: 721, height: 500), isLandscape: true, isRegular: true, hinge: nil
        )
        let geometry = OnDemandSplitPolicy.geometry(context)
        #expect(geometry?.leadingWidth == 360)
        #expect(geometry?.trailingWidth == 360)
        #expect(geometry?.dividerMidX == 360.5)
        #expect(OnDemandSplitPolicy.geometry(.init(
            container: CGRect(x: 0, y: 0, width: 720, height: 500), isLandscape: true, isRegular: true, hinge: nil
        )) == nil)
    }

    @Test func nativeStateLabelsFailureAndRetry() {
        var retried = false
        let state = AKStateView(.failed(.offline, "Unavailable")) { retried = true }
        #expect(state.accessibilityLabel() == "You're offline")
        #expect(state.accessibilityRole() == .group)
        #expect(state.accessibilityIdentifier() == "fst.status")
        let button = state.subviews.compactMap { $0 as? NSStackView }.first?.arrangedSubviews
            .compactMap { $0 as? NSButton }.first
        #expect(button?.title == "Retry")
        if let button { button.performClick(nil) }
        #expect(retried)
    }

    @Test func contextKeepsSessionAndChangesSurface() {
        let model = MacAppModel(session: FestivalSession(factory: { throw URLError(.unsupportedURL) }), storage: nil)
        let context = AKContext(model: model, navigator: nil, section: .songs, visibleInstruments: [.lead])
        let sheet = context.with(surface: .sheet)
        #expect(sheet.session === context.session)
        #expect(sheet.section == .songs)
        #expect(sheet.visibleInstruments == [.lead])
        #expect(sheet.surface == .sheet)
        #expect(context.surface == .page)
    }

    @Test func resizingRetainsThePageButBackReleasesIt() async throws {
        let model = MacAppModel(session: try await akJourneySession(), storage: nil)
        let stack = AKSectionStack(section: .songs, context: AKContext(model: model, navigator: nil))
        stack.view.frame = CGRect(x: 0, y: 0, width: 900, height: 640)
        weak var page: NSViewController?
        autoreleasepool {
            model.navigation.paths[.songs] = [.licenses]
            stack.apply(width: 900)
            page = stack.top
            #expect(page != nil)
            stack.apply(width: 960)
            #expect(stack.top === page)
            model.navigation.paths[.songs] = []
            stack.apply(width: 960)
        }
        await Task.yield()
        #expect(page == nil)
    }

    @Test func centralRouteIdentityDistinguishesSelectedAndExplicitAccounts() async throws {
        let session = try await akJourneySession()
        let song = try spotlightFixtureSong()
        let scope = RivalScope.song(instruments: [Instrument.lead.rawValue])
        let rival = AppRoute.rivalDetail(rivalId: "fixture-rival", name: "Fixture Rival", scope: scope)
        let rivalry = AppRoute.rivalry(rivalId: "fixture-rival", mode: "closest_battles", name: "Fixture Rival", scope: scope)
        let selected: [AppRoute] = [.rivals, .allRivals(scope: scope), .compete, .statistics, .suggestions]
        let explicit: [AppRoute] = [
            .player(accountId: "fixture-player-1", displayName: nil),
            .playerBands(accountId: "fixture-player-1", displayName: nil, group: .duos),
            .band(bandId: "fixture-band", name: nil),
        ]
        let other: [AppRoute] = [.songDetail(song), .songLeaderboard(song, .lead, 1), .playerHistory(song, .lead), .leaderboards, .shop, .licenses]
        #expect(selected.allSatisfy { AKRouteDestination.identityKey(for: $0, session: session) == nil })
        #expect(AKRouteDestination.identityKey(for: rival, session: session) == AnyHashable(["", "fixture-rival"]))
        #expect(AKRouteDestination.identityKey(for: rivalry, session: session) == AnyHashable(["", "fixture-rival"]))
        #expect(AKRouteDestination.identityKey(for: .rivalDetail(rivalId: "another-rival", name: nil, scope: nil), session: session)
                == AnyHashable(["", "another-rival"]))
        #expect(AKRouteDestination.identityKey(for: explicit[0], session: session) == AnyHashable("fixture-player-1"))
        #expect(AKRouteDestination.identityKey(for: explicit[1], session: session) == AnyHashable("fixture-player-1"))
        #expect(AKRouteDestination.identityKey(for: explicit[2], session: session) == AnyHashable("fixture-band"))
        #expect(other.allSatisfy { AKRouteDestination.identityKey(for: $0, session: session) == nil })

        _ = try await session.catalog()
        let first = PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1")
        try session.selectPlayer(first, from: try await session.viewPlayer(first))
        #expect(selected.allSatisfy { AKRouteDestination.identityKey(for: $0, session: session) == AnyHashable(first.accountId) })
        #expect(AKRouteDestination.identityKey(for: rival, session: session) == AnyHashable([first.accountId, "fixture-rival"]))
        #expect(AKRouteDestination.identityKey(for: rivalry, session: session) == AnyHashable([first.accountId, "fixture-rival"]))
        #expect(AKRouteDestination.identityKey(for: .rivalDetail(rivalId: "fixture-rival", name: "Renamed", scope: nil), session: session)
                == AKRouteDestination.identityKey(for: rival, session: session))
        #expect(AKRouteDestination.identityKey(for: .rivalry(rivalId: "fixture-rival", mode: "almost_passed", name: nil, scope: nil), session: session)
                == AKRouteDestination.identityKey(for: rivalry, session: session))
        let explicitKeys = explicit.map { AKRouteDestination.identityKey(for: $0, session: session) }
        let second = PlayerSearchResult(accountId: "fixture-player-2", displayName: "Fixture Player 2")
        try session.selectPlayer(second, from: try await session.viewPlayer(second))
        #expect(selected.allSatisfy { AKRouteDestination.identityKey(for: $0, session: session) == AnyHashable(second.accountId) })
        #expect(AKRouteDestination.identityKey(for: rival, session: session) == AnyHashable([second.accountId, "fixture-rival"]))
        #expect(AKRouteDestination.identityKey(for: rivalry, session: session) == AnyHashable([second.accountId, "fixture-rival"]))
        #expect(explicit.map { AKRouteDestination.identityKey(for: $0, session: session) } == explicitKeys)
        #expect(other.allSatisfy { AKRouteDestination.identityKey(for: $0, session: session) == nil })
        session.deselectPlayer()
        #expect(selected.allSatisfy { AKRouteDestination.identityKey(for: $0, session: session) == nil })
        #expect(AKRouteDestination.identityKey(for: rival, session: session) == AnyHashable(["", "fixture-rival"]))
        #expect(AKRouteDestination.identityKey(for: rivalry, session: session) == AnyHashable(["", "fixture-rival"]))
    }

    @Test func retainedStackReplacesSelectedRoutesButKeepsExplicitAndUnscopedControllers() async throws {
        let session = try await akJourneySession()
        let model = MacAppModel(session: session, storage: nil)
        let context = AKContext(model: model, navigator: nil, section: .rivals)
        let stack = AKSectionStack(section: .rivals, context: context)
        let scope = RivalScope.song(instruments: [Instrument.lead.rawValue])
        let routes: [(AppRoute, Bool)] = [
            (.rivals, true), (.allRivals(scope: scope), true),
            (.rivalDetail(rivalId: "fixture-rival", name: "Fixture Rival", scope: scope), true),
            (.rivalry(rivalId: "fixture-rival", mode: "closest_battles", name: "Fixture Rival", scope: scope), true),
            (.player(accountId: "fixture-player-1", displayName: nil), false),
            (.playerBands(accountId: "fixture-player-1", displayName: nil, group: .duos), false),
            (.band(bandId: "fixture-band", name: nil), false), (.leaderboards, false),
        ]
        for (route, scoped) in routes {
            model.navigation.paths[.rivals] = [route]
            stack.apply(width: 500)
            let initial = try #require(stack.top)
            #expect((initial as? AKPageController)?.route == route)
            stack.apply(width: 600)
            #expect(stack.top === initial, "\(route)")
            _ = try await session.catalog()
            let player = PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1")
            try session.selectPlayer(player, from: try await session.viewPlayer(player))
            stack.apply(width: 600)
            let selected = try #require(stack.top)
            #expect((selected === initial) == !scoped, "\(route)")
            stack.apply(width: 650)
            #expect(stack.top === selected, "\(route)")
            let next = PlayerSearchResult(accountId: "fixture-player-2", displayName: "Fixture Player 2")
            try session.selectPlayer(next, from: try await session.viewPlayer(next))
            stack.apply(width: 650)
            let changed = try #require(stack.top)
            #expect((changed === selected) == !scoped, "\(route)")
            session.deselectPlayer()
            stack.apply(width: 650)
            #expect((stack.top === changed) == !scoped, "\(route)")
        }
    }

    @Test func menuAdaptsToProfileWithoutDroppingStandardCommands() async throws {
        let model = MacAppModel(session: try await akJourneySession(player: true), storage: nil, initial: .statistics)
        let owner = AKMainWindowController(model: model)
        let app = NSApplication.shared
        let saved = (app.windowsMenu, app.servicesMenu, app.helpMenu)
        defer {
            app.windowsMenu = saved.0
            app.servicesMenu = saved.1
            app.helpMenu = saved.2
            owner.close()
        }
        let bar = AKMainMenu.build(owner: owner)
        let go = try #require(bar.item(withTitle: "Go")?.submenu)
        let edit = try #require(bar.item(withTitle: "Edit")?.submenu)
        owner.menuDelegate?.menuNeedsUpdate(edit)
        let copy = try #require(edit.item(withTitle: "Copy"))
        #expect(copy.target == nil && copy.keyEquivalent == "c")
        #expect(go.item(withTitle: "Statistics")?.isEnabled == true)
        model.session.deselectPlayer()
        owner.select(.songs)
        owner.menuDelegate?.menuNeedsUpdate(go)
        #expect(go.item(withTitle: "Statistics")?.isEnabled == false)
        #expect(go.item(withTitle: "Statistics")?.keyEquivalent == "")
        #expect(go.item(withTitle: "Leaderboards")?.keyEquivalent == "2")
        #expect(owner.window?.toolbar?.items.first { $0.itemIdentifier == .akProfile }?.label == "Select Profile")
    }
}
#endif
