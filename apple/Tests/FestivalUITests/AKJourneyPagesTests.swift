#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Native feature hosting

/// Every root goes through the shell's central native dispatch.
@MainActor
private func akPage(_ section: FestivalSection, context: AKContext) -> NSViewController {
    AKRouteDestination.root(for: section, context: context)
}

/// A page must paint real content and name its native accessibility controls.
private let akJourneyPageCases: [(FestivalSection, String)] = [
    (FestivalSection.songs, "Fixture Pulse"), (.leaderboards, "Lead"), (.statistics, "Fixture Player 1"),
    (.suggestions, "Suggestions"), (.rivals, "Rivals"), (.compete, "Compete"), (.shop, "Fixture Pulse"),
    (.settings, "Reduce Motion"),
]

@MainActor
@Test(.serialized, arguments: akJourneyPageCases)
func akJourneyPagesHostNativeContent(section: FestivalSection, ready: String) async throws {
    let session = try await akJourneySession(player: true)
    let model = MacAppModel(session: session, storage: nil)
    let context = AKContext(model: model, navigator: nil, section: section)
    let controller = akPage(section, context: context)
    let window = akJourneyWindow(controller)
    defer { window.close() }
    try await akJourneyAwait {
        if section == .settings {
            return akJourneyAX(controller.view).contains { $0.id == "fst.settings.reduce-motion" && $0.name == ready }
        }
        if section == .leaderboards {
            return akJourneyAX(controller.view).contains { $0.role == "AXHeading" && $0.name == ready }
        }
        if section == .shop {
            return akJourneyAX(controller.view).contains {
                $0.id.hasPrefix("fst.shop.") && $0.name.contains(ready) && $0.name.contains("Open Official Item Shop")
            }
        }
        if section == .suggestions || section == .compete || section == .rivals {
            return controller.title == ready && akJourneyAX(controller.view).contains {
                $0.id.hasPrefix("fst.rivals.section.") || $0.id.hasPrefix("fst.suggestions.category.")
                    || $0.id.hasPrefix("fst.compete.") && $0.role == "AXHeading"
            }
        }
        return akJourneyAX(controller.view).contains { $0.name.contains(ready) || $0.value.contains(ready) }
    }
    let image = try akJourneyBitmap(window, name: section.rawValue)
    let content = nativeHostedContent(image)
    #expect(content.nonBackgroundFraction > 0.01 && content.inkFraction > 0.0003)
    let nodes = akJourneyAX(controller.view)
    #expect(akJourneyNamedControls(nodes).isEmpty)
    if section == .leaderboards {
        let document = try #require((controller as? AKPageController)?.activeScrollView?.documentView)
        #expect(document.isFlipped && document.visibleRect.minY == 0)
    }
    if section != .songs && section != .shop {
        #expect(nodes.contains { $0.role == "AXHeading" && !$0.name.isEmpty })
    }
}

/// The central native factory covers detail and boards without substituting a fixture page.
@MainActor
@Test func akJourneyDetailAndBoardRoutesAreNative() async throws {
    let session = try await akJourneySession(player: true)
    let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
    let model = MacAppModel(session: session, storage: nil)
    let context = AKContext(model: model, navigator: nil, section: .songs)
    let routes: [(AppRoute, String)] = [
        (.songDetail(song), "fst.song-detail.hero"), (.songLeaderboard(song, .lead, 1), "fst.song-leaderboard.rows"),
        (.songBandLeaderboard(song, bandType: "Band_Duets"), "fst.song-band-leaderboard.rows"),
        (.playerHistory(song, .lead), "fst.history.header"),
        (.fullRankings(instrument: .lead, rankBy: "totalscore"), "fst.full-rankings.rows"),
    ]
    for (route, identifier) in routes {
        let controller = AKRouteDestination.make(route, context: context)
        let window = akJourneyWindow(controller)
        defer { window.close() }
        try await akJourneyAwait {
            if let board = controller as? AKRankingsPage {
                guard !board.table.isHiddenOrHasHiddenAncestor, !board.table.rows.isEmpty else { return false }
            }
            return akJourneyAX(controller.view).contains { $0.id == identifier }
        }
        controller.view.layoutSubtreeIfNeeded()
        let nodes = akJourneyAX(controller.view)
        #expect(akJourneyNamedControls(nodes).isEmpty)
        if let board = controller as? AKRankingsPage {
            let heading = try #require(board.stack.arrangedSubviews.first)
            #expect(heading.frame.maxY <= board.table.frame.minY)
            if identifier == "fst.song-leaderboard.rows" {
                #expect(board.table.rows.first?.accessibilityLabel.contains("98% accuracy") == true)
            }
        }
        _ = try akJourneyBitmap(window, name: identifier.replacingOccurrences(of: ".", with: "-"))
    }
}

/// The explicit fixture also pins each root's concrete native owner and the section it receives.
@MainActor
@Test func akJourneyCentralFactoryDispatchesEveryRoot() async throws {
    let model = MacAppModel(session: try await akJourneySession(), storage: nil)
    let roots: [(FestivalSection, NSViewController.Type)] = [
        (.songs, AKSongsViewController.self), (.suggestions, AKSuggestionsController.self),
        (.leaderboards, AKLeaderboardsViewController.self), (.compete, AKCompeteController.self),
        (.rivals, AKRivalsController.self), (.statistics, AKPlayerProfileController.self),
        (.settings, AKSettingsViewController.self), (.shop, AKShopViewController.self),
    ]
    #expect(Set(roots.map(\.0)) == Set(FestivalSection.allCases))
    for (section, expected) in roots {
        let context = AKContext(model: model, navigator: nil, section: section)
        let controller = akPage(section, context: context)
        #expect(type(of: controller) == expected, "\(section)")
        let page = try #require(controller as? AKPageController)
        #expect(page.context === context && page.context.session === model.session, "\(section)")
        #expect(page.route == nil, "\(section)")
    }
}

/// All remaining pushable routes use the same factory and keep their exact route and parameters.
@MainActor
@Test func akJourneyCentralFactoryDispatchesEveryRemainingRoute() async throws {
    let model = MacAppModel(session: try await akJourneySession(player: true), storage: nil)
    let context = AKContext(model: model, navigator: nil, section: .songs)
    let song = try spotlightFixtureSong()
    let combo = try #require(RankingCombo(instruments: [.lead, .bass]))
    let scope = RivalScope.song(instruments: [Instrument.lead.rawValue])
    let routes: [(AppRoute, NSViewController.Type, String?)] = [
        (.songDetail(song), AKSongDetailPage.self, "fst.song-detail.hero"),
        (.songLeaderboard(song, .lead, 2, focusSelected: true), AKSongLeaderboardViewController.self, nil),
        (.songBandLeaderboard(song, bandType: BandType.duets.rawValue, page: 2,
                              focus: SongBandRowFocus(bandId: "fixture-band", bandType: BandType.duets.rawValue, teamKey: "fixture-team")),
         AKSongBandLeaderboardViewController.self, nil),
        (.playerHistory(song, .lead), AKPlayerHistoryViewController.self, "fst.history.header"),
        (.player(accountId: "fixture-player-1", displayName: "Fixture Player 1"), AKPlayerProfileController.self, nil),
        (.playerBands(accountId: "fixture-player-1", displayName: "Fixture Player 1", group: .duos), AKPlayerBandsController.self, "fst.player-bands.list"),
        (.bands, AKBandsController.self, "fst.bands.screen"),
        (.band(bandId: "fixture-band", name: "Fixture Band"), AKBandDetailController.self, "fst.band.unresolved"),
        (.leaderboards, AKLeaderboardsViewController.self, "fst.leaderboards"),
        (.fullRankings(instrument: .lead, rankBy: "totalscore", page: 2, focusSelected: true), AKFullRankingsViewController.self, nil),
        (.fullComboRankings(combo: combo, rankBy: "totalscore", page: 2, focusSelected: true), AKFullRankingsViewController.self, nil),
        (.bandRankings(bandType: BandType.duets.rawValue, rankBy: "totalscore", page: 2), AKBandRankingsViewController.self, nil),
        (.rivals, AKRivalsController.self, nil),
        (.allRivals(scope: scope), AKAllRivalsController.self, "fst.all-rivals.title"),
        (.rivalDetail(rivalId: "fixture-rival", name: "Fixture Rival", scope: scope), AKRivalDetailController.self, nil),
        (.rivalry(rivalId: "fixture-rival", mode: "closest_battles", name: "Fixture Rival", scope: scope), AKRivalryController.self, nil),
        (.statistics, AKPlayerProfileController.self, nil),
        (.suggestions, AKSuggestionsController.self, nil),
        (.compete, AKCompeteController.self, nil),
        (.shop, AKShopViewController.self, "fst.shop.page"),
        (.licenses, AKLicensesController.self, nil),
        (.settingsTopic(.accessibility), AKSettingsViewController.self, "fst.settings.page.scroll"),
    ]
    #expect(routes.count == 22)
    #expect(Set(routes.map(\.0)).count == routes.count)
    for (route, expected, identifier) in routes {
        let controller = AKRouteDestination.make(route, context: context)
        #expect(type(of: controller) == expected, "\(route)")
        let page = try #require(controller as? AKPageController)
        #expect(page.route == route && page.context === context && page.context.session === model.session, "\(route)")
        let window = akJourneyWindow(controller, size: CGSize(width: 500, height: 650))
        defer { window.close() }
        try await akJourneyAwait {
            let nodes = akJourneyAX(controller.view)
            if let identifier {
                return !nodes.isEmpty && (controller.view.accessibilityIdentifier() == identifier
                    || nodes.contains { $0.id == identifier })
            }
            return !nodes.isEmpty
        }
        #expect(akJourneyNamedControls(akJourneyAX(controller.view)).isEmpty, "\(route)")
    }
    #expect(AKRouteDestination.title(for: .songDetail(song)) == song.title)
    #expect(AKRouteDestination.title(for: .player(accountId: "fixture-player-1", displayName: nil)) == "Player")
    #expect(AKRouteDestination.title(for: .band(bandId: "fixture-band", name: "Fixture Band")) == "Fixture Band")
    #expect(AKRouteDestination.title(for: .rivalDetail(rivalId: "fixture-rival", name: nil, scope: nil)) == "Rival")
}

/// The native Settings panes own their identifiers; About contains Licenses without
/// turning Settings into a stale sidebar destination.
@MainActor
@Test(.serialized, arguments: SettingsPane.allCases)
func akJourneySettingsPanesAreNative(pane: SettingsPane) async throws {
    let model = MacAppModel(session: try await akJourneySession(), storage: nil)
    let controller = AKSettingsRoutes.settings(pane, context: AKContext(model: model, navigator: nil, section: .settings))
    let window = akJourneyWindow(controller, size: CGSize(width: 860, height: 620))
    defer { window.close() }
    try await akJourneyAwait { !akJourneyAX(controller.view).isEmpty }
    let nodes = akJourneyAX(controller.view)
    #expect(akJourneyNamedControls(nodes).isEmpty)
    let ids = nodes.map(\.id)
    if pane == .about {
        #expect(ids.contains("fst.settings.whats-new"))
        #expect(ids.contains("fst.settings.privacy-policy"))
    } else if pane == .songs {
        #expect(ids.contains("fst.settings.instrument.Solo_Guitar"))
    } else if pane == .paths {
        #expect(ids.contains("fst.settings.path-default-view"))
    } else if pane == .general {
        #expect(ids.contains("fst.settings.reduce-motion"))
        let document = try #require((controller as? AKPageController)?.activeScrollView?.documentView)
        #expect(document.isFlipped && document.visibleRect.minY == 0)
    }
    _ = try akJourneyBitmap(window, name: "settings-\(pane.rawValue)")
}

/// Native sheets expose a named, reachable Close; they never use a SwiftUI host.
@MainActor
@Test func akJourneySheetsAreNative() async throws {
    let model = MacAppModel(session: try await akJourneySession(), storage: nil)
    let context = AKContext(model: model, navigator: nil, surface: .sheet)
    let sheets = [
        ("search", AKSheets.search(context: context)), ("profile", AKSheets.profile(context: context)),
        ("notifications", AKSheets.notifications(context: context)), ("whats-new", AKSheets.whatsNew(context: context)),
        ("first-run", AKSheets.firstRun(page: .songs, context: context)),
    ]
    for (name, sheet) in sheets {
        let window = akJourneyWindow(sheet)
        defer { window.close() }
        try await akJourneyAwait { !akJourneyAX(sheet.view).isEmpty }
        let nodes = akJourneyAX(sheet.view)
        #expect(nodes.contains { $0.name == "Close" || $0.name == "Done" }, "Sheet: \(name)")
        #expect(akJourneyNamedControls(nodes).isEmpty, "Sheet: \(name)")
        _ = try akJourneyBitmap(window, name: name)
    }
}
#endif
