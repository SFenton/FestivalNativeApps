#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Page inventory

private let akDuoPageIDs = [
    "home-redirect", "songs", "song-detail", "song-band-leaderboard", "song-leaderboard",
    "player-history", "player-profile", "rivals", "all-rivals", "rival-detail", "rivalry",
    "statistics", "suggestions", "shop", "leaderboards", "full-rankings", "band-rankings",
    "player-bands", "bands", "band-detail", "compete", "settings", "licenses",
]

private let akDuoRival = "f1c749eb07c32578cfa3e59ec38c03a8"

/// The native Mac hosts are test-only and use the same fixture identities as the paired Duo routes.
@MainActor
private func akDuoPageSession(_ page: String) async throws -> FestivalSession {
    let origin = try await RivalsMockService.shared.baseURL()
    let account: (String, String)?
    switch page {
    case "home-redirect": account = nil
    case "player-history": account = ("fixture-history-multi", "Multi History")
    case "rivals", "all-rivals", "rival-detail", "rivalry", "compete": account = ("fixture-riv", "Fixture Riv")
    default: account = ("fixture-player-1", "Fixture Player 1")
    }
    return try akJourneySession(origin: origin, account: account)
}

/// The shell's exhaustive factory, with the same section and route context as the paired app.
@MainActor
private func akDuoPageController(_ page: String, context: AKContext) async throws -> NSViewController {
    let scope = RivalScope.song(instruments: [Instrument.lead.rawValue])
    let route: AppRoute
    switch page {
    case "home-redirect":
        let navigation = context.model.navigation
        try #require(navigation.selected == .songs && navigation.currentPath.isEmpty)
        return AKRouteDestination.root(for: try #require(navigation.selected.section), context: context)
    case "songs": return AKRouteDestination.root(for: .songs, context: context)
    case "song-detail", "song-band-leaderboard", "song-leaderboard", "player-history":
        let song = try #require(try await context.session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        switch page {
        case "song-detail": route = .songDetail(song)
        case "song-band-leaderboard": route = .songBandLeaderboard(song, bandType: "Band_Duets")
        case "song-leaderboard": route = .songLeaderboard(song, .lead, 1)
        default: route = .playerHistory(song, .lead)
        }
    case "player-profile": route = .player(accountId: "fixture-player-2", displayName: "Fixture Player 2")
    case "rivals": route = .rivals
    case "all-rivals": route = .allRivals(scope: scope)
    case "rival-detail": route = .rivalDetail(rivalId: akDuoRival, name: nil, scope: scope)
    case "rivalry": route = .rivalry(rivalId: akDuoRival, mode: "closest_battles", name: nil, scope: scope)
    case "statistics": return AKRouteDestination.root(for: .statistics, context: context)
    case "suggestions": return AKRouteDestination.root(for: .suggestions, context: context)
    case "shop": route = .shop
    case "leaderboards": route = .leaderboards
    case "full-rankings": route = .fullRankings(instrument: .lead, rankBy: "totalscore")
    case "band-rankings": route = .bandRankings(bandType: "Band_Duets")
    case "player-bands": route = .playerBands(accountId: "fixture-player-1", displayName: "Fixture Player 1")
    case "bands": route = .bands
    case "compete": return AKRouteDestination.root(for: .compete, context: context)
    case "settings": return AKRouteDestination.root(for: .settings, context: context)
    case "licenses": route = .licenses
    default: preconditionFailure("Unknown page \(page)")
    }
    return AKRouteDestination.make(route, context: context)
}

/// The selected section is shared, but each page's actual native content stays in its own controller.
@MainActor
private func akDuoPageSection(_ page: String) -> FestivalSection {
    switch page {
    case "rivals", "all-rivals", "rival-detail", "rivalry": .rivals
    case "statistics": .statistics
    case "suggestions": .suggestions
    case "compete": .compete
    case "leaderboards", "full-rankings", "band-rankings": .leaderboards
    case "settings", "licenses": .settings
    default: .songs
    }
}

/// Match a native reachable identifier and, when needed, its real name rather than a title or loading view.
@MainActor
private func akDuoNode(_ nodes: [AKJourneyAXNode], _ id: String, name: String? = nil) -> Bool {
    nodes.contains { node in
        node.id == id && node.isElement && !node.role.isEmpty && !node.name.isEmpty
            && (name.map { node.name.localizedCaseInsensitiveContains($0) } ?? true)
    }
}

/// The real model's populated rows and native reachable controls must be settled before capture.
@MainActor
private func akDuoPageReady(_ page: String, _ controller: NSViewController) -> Bool {
    let nodes = akJourneyReachableAX(controller.view)
    guard !nodes.isEmpty, !nodes.contains(where: { $0.role == "AXBusyIndicator" || $0.id.hasSuffix(".loading") }) else { return false }
    switch page {
    case "home-redirect", "songs":
        return akDuoNode(nodes, "fst.songs.row.fixture-pulse", name: "Fixture Pulse")
            && akDuoNode(nodes, "fst.songs.row.fixture-orbit", name: "Fixture Orbit")
            && akDuoNode(nodes, "fst.songs.search", name: "Filter Songs")
    case "song-detail":
        return akDuoNode(nodes, "fst.song-detail.hero-title", name: "Fixture Pulse")
            && akDuoNode(nodes, "fst.song-detail.card-header.Solo_Guitar", name: "Lead")
            && akDuoNode(nodes, "fst.song-detail.leaderboard.Solo_Guitar")
            && akDuoNode(nodes, "fst.song-detail.band-leaderboard.Band_Duets")
            && akDuoNode(nodes, "fst.song-detail.history.row.0")
    case "song-band-leaderboard", "song-leaderboard", "player-history", "full-rankings", "band-rankings":
        guard let board = controller as? AKRankingsPage, !board.table.rows.isEmpty, !board.table.isHiddenOrHasHiddenAncestor else { return false }
        switch page {
        case "song-band-leaderboard":
            return akDuoNode(nodes, "fst.song-band-leaderboard.header", name: "Fixture Pulse")
                && nodes.contains { $0.id.hasPrefix("fst.song-band-leaderboard.row.") && !$0.name.isEmpty }
        case "song-leaderboard":
            return akDuoNode(nodes, "fst.song-leaderboard.header", name: "Fixture Pulse")
                && nodes.contains { $0.id.hasPrefix("fst.song-leaderboard.row.") && !$0.name.isEmpty }
        case "player-history":
            return board.table.rows.count == 8 && akDuoNode(nodes, "fst.history.header", name: "Fixture Pulse")
                && nodes.filter { $0.id.hasPrefix("fst.history.row.") && $0.id.split(separator: ".").last.flatMap { Int($0) } != nil
                    && $0.name.contains("score") }.count == 8
        case "full-rankings":
            return akDuoNode(nodes, "fst.full-rankings.title", name: "Lead")
                && akDuoNode(nodes, "fst.rankings.row.fixture-player-1", name: "Fixture Player 1")
        default:
            return akDuoNode(nodes, "fst.band-rankings.title", name: "Duos")
                && akDuoNode(nodes, "fst.band-rankings.row.fixture-team-1")
        }
    case "player-profile", "statistics":
        return akDuoNode(nodes, "fst.player.overview.heading", name: "Global Statistics")
            && akDuoNode(nodes, "fst.player.instrument.Solo_Guitar.heading", name: "Lead")
            && nodes.contains { $0.id.hasPrefix("fst.player.stat.overview.") && !$0.name.isEmpty }
    case "rivals":
        guard let hub = controller as? AKRivalsController else { return false }
        let ids = (0..<hub.table.numberOfRows).compactMap { row in
            hub.table.view(atColumn: 0, row: row, makeIfNecessary: true)?.accessibilityIdentifier()
        }
        return akDuoNode(nodes, "fst.rivals.tab", name: "View")
            && akDuoNode(nodes, "fst.rivals.common.view-all")
            && ids.contains("fst.rivals.Solo_Guitar.view-all") && ids.contains("fst.rivals.Solo_Bass.view-all")
            && nodes.contains { $0.id.hasPrefix("fst.rivals.row.") && !$0.name.isEmpty }
            && !ids.contains("fst.rivals.loading")
    case "all-rivals":
        return akDuoNode(nodes, "fst.all-rivals.title")
            && nodes.contains { $0.id.hasPrefix("fst.rivals.row.") && !$0.name.isEmpty }
    case "rival-detail":
        guard let detail = controller as? AKRivalDetailController,
              detail.rivalId == akDuoRival,
              detail.scope == .song(instruments: [Instrument.lead.rawValue]),
              akDuoNode(nodes, "fst.rival-detail.title", name: "Fixture Rival Golf, Lead Rivals"),
              detail.groupRows.map(\.id) == ["closest_battles", "almost_passed", "barely_winning", "pulling_forward"],
              let heading = nodes.firstIndex(where: { $0.id == "fst.rivals.section.closest_battles" && $0.role == "AXHeading" }),
              let action = nodes.firstIndex(where: {
                  $0.id == "fst.rival-detail.category.closest_battles.view-all"
                      && $0.role == "AXButton" && $0.name == "View All, Closest Battles"
              }), heading < action else { return false }
        let rows = nodes[(heading + 1)..<action].filter { $0.id.hasPrefix("fst.rivalry.song.") }
        return rows.map(\.id) == ["fixture-drift", "fixture-pulse", "fixture-orbit", "fixture-echo"].map {
            "fst.rivalry.song.\($0)|Solo_Guitar||"
        } && rows.map(\.role) == ["AXStaticText", "AXButton", "AXButton", "AXStaticText"]
            && rows.allSatisfy { $0.isElement && !$0.name.isEmpty }
            && !nodes.contains { $0.name.localizedCaseInsensitiveContains("loading") }
    case "rivalry":
        guard let rivalry = controller as? AKRivalryController,
              rivalry.rivalId == akDuoRival,
              rivalry.scope == .song(instruments: [Instrument.lead.rawValue]),
              akDuoNode(nodes, "fst.rivalry.title", name: "Closest Battles") else { return false }
        let rows = nodes.filter { $0.id.hasPrefix("fst.rivalry.song.") }
        return rows.map(\.id) == ["fixture-drift", "fixture-pulse", "fixture-orbit", "fixture-echo"].map {
            "fst.rivalry.song.\($0)|Solo_Guitar||"
        } && rows.map(\.role) == ["AXStaticText", "AXButton", "AXButton", "AXStaticText"]
            && rows.map(\.enabled) == [false, true, true, false]
            && rows.allSatisfy { $0.isElement && !$0.name.isEmpty }
            && !nodes.contains { $0.name.localizedCaseInsensitiveContains("loading") }
    case "suggestions":
        return nodes.contains { $0.id.hasPrefix("fst.suggestions.category.") && $0.role == "AXHeading" && !$0.name.isEmpty }
            && nodes.contains { $0.id.hasPrefix("fst.suggestions.row.") && !$0.name.isEmpty }
    case "shop":
        return akDuoNode(nodes, "fst.shop.song.fixture-pulse", name: "Fixture Pulse")
            && akDuoNode(nodes, "fst.shop.external.fixture-pulse", name: "Open Official Item Shop")
    case "leaderboards":
        return akDuoNode(nodes, "fst.leaderboards.card.Solo_Guitar.view-all")
            && nodes.contains { $0.id.hasPrefix("fst.rankings.row.") && $0.name.contains("Fixture Player") }
    case "player-bands":
        guard let bands = controller as? AKPlayerBandsController, bands.selectionCount > 0 else { return false }
        return akDuoNode(nodes, "fst.player-bands.row.fixture-band-1", name: "Member")
    case "bands":
        return akDuoNode(nodes, "fst.bands.your-bands", name: "Fixture Player 1")
            && akDuoNode(nodes, "fst.bands.rankings.Band_Duets", name: "Duos")
    case "band-detail":
        return akDuoNode(nodes, "fst.band.members-section.heading", name: "Members")
            && akDuoNode(nodes, "fst.band.member.fixture-band-1-a", name: "Band 1 Member A")
            && akDuoNode(nodes, "fst.band.member.fixture-band-1-b", name: "Band 1 Member B")
            && akDuoNode(nodes, "fst.band.summary-section.heading", name: "Band Summary")
    case "compete":
        guard let page = controller as? AKCompeteController else { return false }
        return nodes.contains { $0.id.hasPrefix("fst.compete.ranking.Solo_Guitar.") && !$0.name.isEmpty }
            && (0..<page.table.numberOfRows).contains { row in
                page.table.view(atColumn: 0, row: row, makeIfNecessary: true)?.accessibilityIdentifier()
                    == "fst.compete.rivals.Solo_Guitar.view-all"
            }
    case "settings":
        return akDuoNode(nodes, "fst.settings.reduce-motion", name: "Reduce Motion")
    case "licenses":
        return akDuoNode(nodes, "fst.licenses.empty", name: "no external Swift package dependencies")
    default: return false
    }
}

/// The band destination comes from the real ranked team's native action, not an unresolved bare hash.
@MainActor
private func akDuoOpenBand(context: AKContext, navigator: AKStateNavigator) async throws -> AppRoute {
    let controller = AKRouteDestination.make(.bandRankings(bandType: "Band_Duets"), context: context)
    let window = akJourneyWindow(controller, size: CGSize(width: 951, height: 669))
    defer { window.close() }
    try await akJourneyAwait {
        akDuoNode(akJourneyReachableAX(controller.view), "fst.band-rankings.row.fixture-team-1")
    }
    let board = try #require(controller as? AKRankingsPage)
    let row = try #require(board.table.rows.firstIndex { $0.identifier == "fst.band-rankings.row.fixture-team-1" })
    let native = try #require(board.table.view(atColumn: 0, row: row, makeIfNecessary: true))
    #expect(native.accessibilityPerformPress())
    let route = try #require(navigator.pushed.last)
    #expect(route == .band(bandId: "fixture-band-1", name: "Band 1 Member A + Band 1 Member B",
                           bandType: "Band_Duets", teamKey: "fixture-team-1"))
    return route
}

// MARK: - Hosted AppKit evidence

@MainActor
@Suite(.serialized)
struct AKDuoPageParityTests {
    /// Captures only the rival detail pair when running a focused readiness check.
    @Test
    func rivalDetailPairedPage() async throws {
        try await pairedPage("rival-detail")
    }

    /// Runs every current product page through the real route factory and a retained native window.
    @Test(arguments: akDuoPageIDs)
    func pairedPage(_ page: String) async throws {
        let session = try await akDuoPageSession(page)
        let navigator = AKStateNavigator()
        let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: navigator, section: akDuoPageSection(page))
        navigator.context = context
        if page == "shop" {
            PagePreferenceStore(defaults: context.model.preferences).set(PagePreferences.shopViewMode, "list")
        }
        let controller: NSViewController
        if page == "band-detail" {
            controller = AKRouteDestination.make(try await akDuoOpenBand(context: context, navigator: navigator), context: context)
        } else {
            controller = try await akDuoPageController(page, context: context)
        }
        let window = akJourneyWindow(controller, size: CGSize(width: 951, height: 669))
        defer { window.close() }
        if page == "licenses" {
            controller.view.widthAnchor.constraint(equalToConstant: 951).isActive = true
            window.contentMinSize = .zero
            window.setContentSize(NSSize(width: 951, height: 669))
            controller.view.setFrameSize(NSSize(width: 951, height: 669))
            window.contentView?.setFrameSize(NSSize(width: 951, height: 669))
            controller.view.layoutSubtreeIfNeeded()
        }
        #expect(window.contentView?.bounds.size == CGSize(width: 951, height: 669))
        #expect(controller is AKPageController)
        if page == "home-redirect" { #expect(session.selectedPlayer == nil) }
        else if page == "player-history" { #expect(session.selectedPlayer?.accountId == "fixture-history-multi") }
        else if ["rivals", "all-rivals", "rival-detail", "rivalry", "compete"].contains(page) {
            #expect(session.selectedPlayer?.accountId == "fixture-riv")
        } else { #expect(session.selectedPlayer?.accountId == "fixture-player-1") }
        try await akJourneyAwait { akDuoPageReady(page, controller) }
        if page == "rival-detail" {
            let detail = try #require(controller as? AKRivalDetailController)
            let groups = detail.groupRows
            let ends = Array(groups.dropFirst().map(\.index)) + [detail.table.numberOfRows]
            try #require(zip(groups, ends).map { $1 - $0.index } == [6, 3, 3, 3])
            let expectedSongs = [
                ["fixture-drift", "fixture-pulse", "fixture-orbit", "fixture-echo"],
                ["fixture-orbit"], ["fixture-pulse"], ["fixture-echo"],
            ]
            for (index, group) in groups.enumerated() {
                let expected = expectedSongs[index].map { "fst.rivalry.song.\($0)|Solo_Guitar||" }
                    + ["fst.rival-detail.category.\(group.id).view-all"]
                let actual = ((group.index + 1)..<ends[index]).map {
                    detail.table.view(atColumn: 0, row: $0, makeIfNecessary: true)?.accessibilityIdentifier()
                }
                try #require(actual == expected.map(Optional.some))
            }
            let catalogue = try await session.catalog()
            try #require(catalogue.catalog.songs.contains { $0.songId == "fixture-pulse" })
            try #require(!catalogue.catalog.songs.contains { $0.songId == "fixture-drift" })
            let pulseID = "fst.rivalry.song.fixture-pulse|Solo_Guitar||"
            let pulseRow = try #require((groups[0].index..<ends[0]).first { row in
                detail.table.view(atColumn: 0, row: row, makeIfNecessary: true)?.accessibilityIdentifier() == pulseID
            })
            let pulse = try #require(detail.table.view(atColumn: 0, row: pulseRow, makeIfNecessary: false))
            try #require(pulse.accessibilityRole() == .button && pulse.accessibilityPerformPress())
            guard case let .songDetail(song)? = navigator.pushed.last else {
                Issue.record("Catalogue song did not open")
                return
            }
            try #require(song.songId == "fixture-pulse")
        }
        if page == "rivalry" {
            let rivalry = try #require(controller as? AKRivalryController)
            let songs = ["fixture-drift", "fixture-pulse", "fixture-orbit", "fixture-echo"]
            let ids = songs.map { "fst.rivalry.song.\($0)|Solo_Guitar||" }
            let catalogueIDs = Set(try await session.catalog().catalog.songs.map(\.songId))
            try #require(songs.map { catalogueIDs.contains($0) } == [false, true, true, false])
            let rows = akJourneyReachableAX(rivalry.view).filter { $0.id.hasPrefix("fst.rivalry.song.") }
            try #require(rows.map(\.name) == [
                "Fixture Drift, Lead, you rank 30, Fixture Rival Golf ranks 30, tied",
                "Fixture Pulse, Lead, you rank 12, Fixture Rival Golf ranks 13, you lead",
                "Fixture Orbit, Lead, you rank 40, Fixture Rival Golf ranks 20, Fixture Rival Golf leads",
                "Fixture Echo, Lead, you rank 5, Fixture Rival Golf ranks 45, you lead",
            ])
            for (index, id) in ids.enumerated() {
                let row = try #require((0..<rivalry.table.numberOfRows).first {
                    rivalry.table.view(atColumn: 0, row: $0, makeIfNecessary: true)?.accessibilityIdentifier() == id
                })
                let cell = try #require(rivalry.table.view(atColumn: 0, row: row, makeIfNecessary: false))
                let previousCount = navigator.pushed.count
                if catalogueIDs.contains(songs[index]) {
                    try #require(cell.accessibilityRole() == .button && cell.accessibilityPerformPress())
                    try #require(navigator.pushed.count == previousCount + 1)
                    guard case let .songDetail(song)? = navigator.pushed.last else {
                        Issue.record("Catalogue song did not open: \(songs[index])")
                        return
                    }
                    try #require(song.songId == songs[index])
                } else {
                    try #require(cell.accessibilityRole() == .staticText && !cell.accessibilityPerformPress())
                    try #require(navigator.pushed.count == previousCount)
                }
            }
        }
        let image = try akJourneyBitmap(window, name: "paired-\(page)", reachableOnly: true)
        #expect(image.width >= 1902 && image.height >= 1338)
        let content = nativeHostedContent(image)
        #expect(content.nonBackgroundFraction > (page == "band-rankings" ? 0.001 : 0.01) && content.inkFraction > 0.0003,
                "\(page): \(content)")
        let nodes = akJourneyReachableAX(controller.view)
        #expect(akJourneyNamedControls(nodes).isEmpty)
        #expect(!nodes.contains { $0.id.hasSuffix(".loading") || $0.name == "Loading" })
    }
}
#endif
