#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Foundation
import Testing
@testable import FestivalUI

// MARK: - Fixture

private actor AKCatalogueStateTransport: HTTPTransport {
    enum Feed: Sendable { case ready, empty, failed }
    private var publication = 7
    private var songs = Feed.ready
    private var shop = Feed.ready
    private var player = Feed.ready
    private var sections = false
    private var held: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var requests: [String] = []
    private var waiters: [String: [(Int, CheckedContinuation<Void, Never>)]] = [:]

    func setPublication(_ value: Int) { publication = value }
    func setSongs(_ value: Feed) { songs = value }
    func setShop(_ value: Feed) { shop = value }
    func setPlayer(_ value: Feed) { player = value }
    func setSections(_ value: Bool) { sections = value }
    func count(_ path: String) -> Int { requests.filter { $0 == path }.count }
    func waitForRequest(_ path: String, minimum: Int) async {
        if count(path) >= minimum { return }
        await withCheckedContinuation { waiters[path, default: []].append((minimum, $0)) }
    }
    func hold(_ path: String) { held[path] = [] }
    func release(_ path: String) {
        for continuation in held.removeValue(forKey: path) ?? [] { continuation.resume() }
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else { throw FestivalAPIError.invalidResponse }
        let path = url.path
        requests.append(path)
        if let waiting = waiters[path] {
            for (minimum, continuation) in waiting where count(path) >= minimum { continuation.resume() }
            waiters[path] = waiting.filter { count(path) < $0.0 }
        }
        if held[path] != nil {
            await withCheckedContinuation { held[path, default: []].append($0) }
        }
        let headers = ["X-FST-Publication-Id": String(publication)]
        switch path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(publication),"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            if songs == .failed { return HTTPResult(status: 503, data: Data(#"{"status":"fixture_songs_failed"}"#.utf8)) }
            let rows: String
            if songs == .empty { rows = "[]" }
            else if sections {
                rows = "[" + (0..<18).map { index in
                    let group = index / 6
                    return """
                    {"songId":"fixture-\(index)","title":"\(["A", "B", "C"][group]) \(index % 6)",
                     "artist":"\(["Delta", "Echo", "Foxtrot"][group])","year":\([2001, 2012, 2024][group]),
                     "durationSeconds":180,"difficulty":{"guitar":2}}
                    """
                }.joined(separator: ",") + "]"
            } else {
                rows = """
                [{"songId":"fixture-pulse","title":"Fixture Pulse\(publication > 7 ? " 8" : "")",
                  "artist":"Synthetic Quartet","year":2024,"durationSeconds":180,"difficulty":{"guitar":2}},
                 {"songId":"fixture-orbit","title":"Fixture Orbit","artist":"Synthetic Quartet",
                  "year":2023,"durationSeconds":160,"difficulty":{"guitar":3}}]
                """
            }
            let count = songs == .empty ? 0 : (sections ? 18 : 2)
            return HTTPResult(status: 200, data: Data(#"{"count":\#(count),"songs":\#(rows)}"#.utf8), headers: headers)
        case "/api/shop":
            if shop == .failed { return HTTPResult(status: 503, data: Data(#"{"status":"fixture_shop_failed"}"#.utf8)) }
            let id = publication > 7 ? "fixture-orbit" : "fixture-pulse"
            let title = publication > 7 ? "Fixture Orbit" : "Fixture Pulse"
            let rows = shop == .empty ? "[]" : """
            [{"songId":"\(id)","title":"\(title)","artist":"Synthetic Quartet",
              "shopUrl":"https://www.fortnite.com/item-shop/jam-tracks/\(id)",
              "isNew":true,"leavingTomorrow":false}]
            """
            return HTTPResult(status: 200, data: Data(#"{"count":\#(shop == .empty ? 0 : 1),"songs":\#(rows)}"#.utf8), headers: headers)
        case "/api/player/fixture-player-1":
            if player == .failed { return HTTPResult(status: 503, data: Data(#"{"status":"fixture_player_failed"}"#.utf8)) }
            if player == .empty {
                return HTTPResult(status: 202, data: Data("""
                {"accountId":"fixture-player-1","displayName":"Fixture Player 1","status":"syncing",
                 "notYetPublished":true,"totalScores":0,"scores":[]}
                """.utf8), headers: headers)
            }
            let score = publication > 7 ? 99_850 : 99_900
            return HTTPResult(status: 200, data: Data("""
            {"accountId":"fixture-player-1","displayName":"Fixture Player 1","totalScores":2,"scores":[
             {"si":"fixture-pulse","ins":"01","sc":\(score),"fc":\(publication == 7),"rk":1,"te":26,"st":5},
             {"si":"fixture-orbit","ins":"01","sc":80000,"fc":\(publication > 7),"rk":2,"te":26,"st":4}]}
            """.utf8), headers: headers)
        default:
            return HTTPResult(status: 503, data: Data(#"{"status":"fixture_unknown_route"}"#.utf8))
        }
    }
}

@MainActor
private func akCatalogueStateSession(_ transport: AKCatalogueStateTransport, player: Bool = false,
                                     defaults: UserDefaults) throws -> FestivalSession {
    let origin = try #require(URL(string: "http://127.0.0.1:8181"))
    let api = try FestivalAPI(baseURL: origin, transport: transport)
    let identity = try player ? SelectedPlayerIdentity(searchResult: PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1")) : nil
    return FestivalSession(factory: { api }, selectionStorage: defaults, artworkSettingsStorage: defaults, debugSelectedPlayer: identity)
}

@MainActor
private func akCatalogueStatePreferences(_ suite: String) throws -> PagePreferenceStore {
    PagePreferenceStore(defaults: try #require(UserDefaults(suiteName: suite)))
}

@MainActor
private func akCatalogueStatePage(_ session: FestivalSession, _ preferences: PagePreferenceStore,
                                  navigator: (any AKNavigating)? = nil) -> AKSongsViewController {
    AKSongsViewController(context: AKContext(model: MacAppModel(session: session, storage: nil),
                                            navigator: navigator, visibleInstruments: [.lead]), preferences: preferences)
}

@MainActor
private func akCatalogueStateView(_ root: NSView, _ id: String) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akCatalogueStateView($0, id) }.first
}

@MainActor
private func akCatalogueStateText(_ root: NSView) -> [String] {
    let own = (root as? NSTextField).map { [$0.stringValue] } ?? []
    return own.filter { !$0.isEmpty } + root.subviews.flatMap(akCatalogueStateText)
}

@MainActor
private func akCatalogueStateRow(_ page: AKSongsViewController, _ id: String) -> NSView? {
    guard let row = akCatalogueStateView(page.view, "fst.songs.row.\(id)"),
          !row.isHiddenOrHasHiddenAncestor else { return nil }
    return row
}

@MainActor
private func akCatalogueStateSearch(_ page: AKSongsViewController, _ value: String) throws {
    let field = try #require(akCatalogueStateView(page.view, "fst.songs.search") as? NSSearchField)
    field.stringValue = value
    field.sendAction(field.action, to: field.target)
}

@MainActor
private func akCatalogueStateBadge(_ row: NSView) -> String? {
    row.subviews.compactMap { $0 as? NSTextField }.first {
        $0.stringValue == "In Item Shop" || $0.stringValue == "New" || $0.stringValue == "Leaving Tomorrow"
    }.flatMap { $0.isHidden ? nil : $0.stringValue }
}

@MainActor
private func akCatalogueStateButton(_ page: AKSongsViewController, _ id: String) throws -> NSButton {
    try #require(akCatalogueStateView(page.view, id) as? NSButton)
}

@MainActor
private final class AKCatalogueStateNavigator: AKNavigating {
    var context: AKContext
    var routes: [AppRoute] = []
    init(_ session: FestivalSession) { context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil) }
    func push(_ route: AppRoute) { routes.append(route) }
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

// MARK: - Native catalogue state

@MainActor
@Suite(.serialized)
struct AKCatalogueStateClosureTests {
    @Test(arguments: [false, true])
    func failedRolloverRetainsCoherentRowsShopScoreAndFilters(filtered: Bool) async throws {
        let suite = "fst.tests.ak-catalogue-state.failed.\(UUID())"
        let preferences = try akCatalogueStatePreferences(suite)
        defer { preferences.defaults.removePersistentDomain(forName: suite) }
        if filtered {
            preferences.set(PagePreferences.songsGeneralFilter, try SongGeneralFilter(shop: .availableOnly).encoded())
            preferences.set(PagePreferences.songsPlayerScoreFilter, try SongPlayerScoreFilter(hasFCs: [.lead]).encoded())
        }
        let transport = AKCatalogueStateTransport()
        let session = try akCatalogueStateSession(transport, player: true, defaults: preferences.defaults)
        let page = akCatalogueStatePage(session, preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 520, height: 520))
        defer { window.close() }
        try await akJourneyAwait {
            akCatalogueStateRow(page, "fixture-pulse")?.accessibilityLabel()?.contains("Lead, full combo") == true
                && session.currentShop != nil && session.playerLoadState == .available
        }
        let old = try #require(akCatalogueStateRow(page, "fixture-pulse"))
        #expect(akCatalogueStateBadge(old) == "In Item Shop")
        let oldLabel = try #require(old.accessibilityLabel())
        #expect(oldLabel.hasSuffix(", Item Shop: New"))
        #expect(akJourneyReachableAX(page.view).contains { $0.id == "fst.songs.row.fixture-pulse" && $0.name == oldLabel })
        #expect(old.accessibilityLabel()?.contains("Lead, full combo") == true)
        #expect(session.selectedPlayerScores["fixture-pulse"]?[.lead]?.score == 99_900)
        #expect((akCatalogueStateRow(page, "fixture-orbit") == nil) == filtered)
        try akCatalogueStateSearch(page, "Fixture")
        try await akJourneyAwait {
            !akCatalogueStateText(page.view).contains("Filtering Songs…")
                && akCatalogueStateText(page.view).contains(filtered ? "1 Filtered Song · 2 Total Songs" : "2 Songs")
        }
        await transport.setPublication(8)
        await transport.setPlayer(.failed)
        _ = try await session.refreshPublication()
        #expect(session.publicationId == 7 && session.pendingPublicationId == nil)
        #expect(await transport.count("/api/player/fixture-player-1") >= 2)
        #expect(session.currentShop?.observedPublicationId == 7)
        #expect(session.shopOffersById.keys.sorted() == ["fixture-pulse"])
        #expect(session.selectedPlayerScoreObservation == 7)
        #expect(session.selectedPlayerScores["fixture-pulse"]?[.lead]?.score == 99_900)
        #expect(session.selectedPlayerScores["fixture-pulse"]?[.lead]?.isFullCombo == true)
        #expect(session.hasCurrentPlayerScores(forCatalogue: 7))
        #expect(!session.hasCurrentPlayerScores(forCatalogue: 8))
        let retained = try #require(akCatalogueStateRow(page, "fixture-pulse"))
        #expect(retained.accessibilityLabel()?.contains("Fixture Pulse,") == true)
        #expect(retained.accessibilityLabel()?.contains("Lead, full combo") == true)
        #expect(akCatalogueStateBadge(retained) == "In Item Shop")
        let retainedLabel = try #require(retained.accessibilityLabel())
        #expect(retainedLabel.hasSuffix(", Item Shop: New"))
        #expect(akJourneyReachableAX(page.view).contains { $0.id == "fst.songs.row.fixture-pulse" && $0.name == retainedLabel })
        #expect((akCatalogueStateRow(page, "fixture-orbit") == nil) == filtered)
        if let orbit = akCatalogueStateRow(page, "fixture-orbit") {
            #expect(akCatalogueStateBadge(orbit) == nil)
            let orbitLabel = try #require(orbit.accessibilityLabel())
            #expect(orbitLabel.components(separatedBy: ", ").filter { $0.hasPrefix("Item Shop:") } == [])
        }
        #expect((akCatalogueStateView(page.view, "fst.songs.search") as? NSSearchField)?.stringValue == "Fixture")
        #expect(!akJourneyAX(page.view).contains { $0.role == "AXBusyIndicator" })
        #expect(akCatalogueStateView(page.view, "fst.songs.shop")?.isHidden == false)
        #expect(!akCatalogueStateText(page.view).contains { $0.contains("No Results") })
        if filtered {
            #expect(try SongGeneralFilter.decodeSaved(preferences.value(PagePreferences.songsGeneralFilter)) == SongGeneralFilter(shop: .availableOnly))
            #expect(try SongPlayerScoreFilter.decodeSaved(preferences.value(PagePreferences.songsPlayerScoreFilter)).contains(.hasFCs, for: .lead))
        }
        await transport.setPlayer(.ready)
        _ = try await session.refreshPublication()
        try await akJourneyAwait { session.publicationId == 8 && session.pendingPublicationId == nil }
        try await akJourneyAwait {
            akCatalogueStateText(page.view).contains(filtered ? "1 Filtered Song · 2 Total Songs" : "2 Songs")
                && akCatalogueStateRow(page, "fixture-orbit") != nil
                && (filtered ? akCatalogueStateRow(page, "fixture-pulse") == nil
                    : akCatalogueStateRow(page, "fixture-pulse")?.accessibilityLabel()?.hasPrefix("Fixture Pulse 8,") == true)
        }
        try await akJourneyAwait {
            akCatalogueStateRow(page, "fixture-orbit").flatMap(akCatalogueStateBadge) == "In Item Shop"
                && akCatalogueStateRow(page, "fixture-orbit")?.accessibilityLabel()?.hasSuffix(", Item Shop: New") == true
        }
        #expect(session.currentShop?.observedPublicationId == 8 && session.selectedPlayerScoreObservation == 8)
        #expect(session.shopOffersById.keys.sorted() == ["fixture-orbit"])
        #expect(session.selectedPlayerScores["fixture-pulse"]?[.lead]?.score == 99_850)
        #expect(session.selectedPlayerScores["fixture-pulse"]?[.lead]?.isFullCombo == false)
        #expect(session.selectedPlayerScores["fixture-orbit"]?[.lead]?.score == 80_000)
        #expect(session.selectedPlayerScores["fixture-orbit"]?[.lead]?.isFullCombo == true)
        #expect(session.hasCurrentPlayerScores(forCatalogue: 8))
        #expect(!session.hasCurrentPlayerScores(forCatalogue: 7))
        #expect((akCatalogueStateRow(page, "fixture-pulse") == nil) == filtered)
        let recoveredOrbit = try #require(akCatalogueStateRow(page, "fixture-orbit"))
        #expect(akCatalogueStateBadge(recoveredOrbit) == "In Item Shop")
        let recoveredLabel = try #require(recoveredOrbit.accessibilityLabel())
        #expect(recoveredLabel.hasSuffix(", Item Shop: New"))
        #expect(recoveredLabel.components(separatedBy: ", ").contains("full combo"))
        #expect(akJourneyReachableAX(page.view).contains { $0.id == "fst.songs.row.fixture-orbit" && $0.name == recoveredLabel })
        if let pulse = akCatalogueStateRow(page, "fixture-pulse") {
            #expect(akCatalogueStateBadge(pulse) == nil)
            let pulseLabel = try #require(pulse.accessibilityLabel())
            #expect(pulseLabel.components(separatedBy: ", ").filter { $0.hasPrefix("Item Shop:") } == [])
        }
        #expect(!akJourneyAX(page.view).contains { $0.role == "AXBusyIndicator" })
    }

    @Test func successfulRolloverCommitsRowsShopScoresAndNativeNavigationTogether() async throws {
        let suite = "fst.tests.ak-catalogue-state.success.\(UUID())"
        let preferences = try akCatalogueStatePreferences(suite)
        defer { preferences.defaults.removePersistentDomain(forName: suite) }
        preferences.defaults.set(false, forKey: "fst.settings.showInstrumentIcons")
        let transport = AKCatalogueStateTransport()
        let session = try akCatalogueStateSession(transport, player: true, defaults: preferences.defaults)
        let navigator = AKCatalogueStateNavigator(session)
        let page = akCatalogueStatePage(session, preferences, navigator: navigator)
        let window = akJourneyWindow(page, size: CGSize(width: 520, height: 520))
        defer { window.close() }
        try await akJourneyAwait {
            akCatalogueStateRow(page, "fixture-pulse")?.accessibilityLabel()?.contains("99,900") == true
                && session.currentShop != nil && session.playerLoadState == .available
        }
        try akCatalogueStateSearch(page, "Fixture")
        try await akJourneyAwait {
            !akCatalogueStateText(page.view).contains("Filtering Songs…") && akCatalogueStateText(page.view).contains("2 Songs")
        }
        await transport.setPublication(8)
        await transport.hold("/api/player/fixture-player-1")
        let refresh = Task { @MainActor in try await session.refreshPublication() }
        try await akJourneyAwait { session.pendingPublicationId == 8 }
        await transport.waitForRequest("/api/player/fixture-player-1", minimum: 2)
        #expect(session.publicationId == 7)
        let old = try #require(akCatalogueStateRow(page, "fixture-pulse"))
        #expect(old.accessibilityLabel()?.contains("99,900") == true)
        #expect(old.accessibilityLabel()?.contains("Lead, Score 99,900") == true)
        #expect(akCatalogueStateBadge(old) == "In Item Shop")
        #expect(akCatalogueStateRow(page, "fixture-orbit").flatMap(akCatalogueStateBadge) == nil)
        #expect(old.accessibilityPerformPress())
        guard case let .songDetail(opened)? = navigator.routes.last else {
            Issue.record("Songs did not open the retained native detail route")
            return
        }
        #expect(opened.title == "Fixture Pulse")
        await transport.release("/api/player/fixture-player-1")
        _ = try await refresh.value
        try await akJourneyAwait {
            akCatalogueStateRow(page, "fixture-pulse")?.accessibilityLabel()?.contains("Fixture Pulse 8") == true
                && akCatalogueStateRow(page, "fixture-pulse")?.accessibilityLabel()?.contains("99,850") == true
                && session.selectedPlayerScores["fixture-pulse"]?[.lead]?.score == 99_850
        }
        #expect(session.publicationId == 8 && session.pendingPublicationId == nil)
        #expect(session.currentShop?.observedPublicationId == 8)
        #expect(session.selectedPlayerScoreObservation == 8)
        #expect(session.shopOffersById.keys.sorted() == ["fixture-orbit"])
        #expect(session.hasCurrentPlayerScores(forCatalogue: 8))
        #expect(!session.hasCurrentPlayerScores(forCatalogue: 7))
        let pulse = try #require(akCatalogueStateRow(page, "fixture-pulse"))
        let orbit = try #require(akCatalogueStateRow(page, "fixture-orbit"))
        #expect(pulse.accessibilityLabel()?.contains("99,850") == true)
        #expect(pulse.accessibilityLabel()?.contains("Lead, Score 99,850") == true)
        #expect(akCatalogueStateBadge(pulse) == nil)
        #expect(akCatalogueStateBadge(orbit) == "In Item Shop")
        #expect(orbit.accessibilityLabel()?.contains("Item Shop: New") == true)
        #expect(!akJourneyAX(page.view).contains { $0.role == "AXBusyIndicator" })
        #expect((akCatalogueStateView(page.view, "fst.songs.search") as? NSSearchField)?.stringValue == "Fixture")
        #expect(pulse.accessibilityPerformPress())
        if case let .songDetail(updated)? = navigator.routes.last { #expect(updated.title == "Fixture Pulse 8") }
        else { Issue.record("Songs did not reopen detail with the committed song") }
        try akJourneyPress(akCatalogueStateButton(page, "fst.songs.shop"))
        #expect(navigator.routes.last == .shop)
    }

    @Test func nativeSearchSurvivesRefreshFailureAndShopRemainsReachable() async throws {
        let suite = "fst.tests.ak-catalogue-state.search.\(UUID())"
        let preferences = try akCatalogueStatePreferences(suite)
        defer { preferences.defaults.removePersistentDomain(forName: suite) }
        let transport = AKCatalogueStateTransport()
        let session = try akCatalogueStateSession(transport, defaults: preferences.defaults)
        let navigator = AKCatalogueStateNavigator(session)
        let page = akCatalogueStatePage(session, preferences, navigator: navigator)
        let window = akJourneyWindow(page, size: CGSize(width: 520, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akCatalogueStateRow(page, "fixture-pulse") != nil && session.currentShop != nil }
        try akCatalogueStateSearch(page, "no-such-track")
        try await akJourneyAwait { akCatalogueStateText(page.view).contains("No Results for \"no-such-track\"") }
        #expect(akCatalogueStateText(page.view).contains("Try a different search."))
        #expect(akCatalogueStateRow(page, "fixture-pulse") == nil)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.songs.search" && $0.role == "AXSearchField" && $0.name == "Filter Songs" })
        await transport.setSongs(.failed)
        await page.refresh()
        try await akJourneyAwait { akCatalogueStateText(page.view).contains { $0.contains("Songs updates paused:") } }
        #expect(akCatalogueStateText(page.view).contains("No Results for \"no-such-track\""))
        let shop = try akCatalogueStateButton(page, "fst.songs.shop")
        #expect(!shop.isHiddenOrHasHiddenAncestor && shop.bounds.height >= 24)
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.songs.shop" && $0.role == "AXButton" && $0.enabled })
        try akJourneyPress(shop)
        #expect(navigator.routes == [.shop])
        let navigation = page.context.model.navigation
        navigation.update(visible: [.songs, .shop])
        navigation.select(.shop)
        navigation.update(visible: [.songs])
        try await akJourneyAwait { akCatalogueStateView(page.view, "fst.songs.navigation-notice")?.isHiddenOrHasHiddenAncestor == false }
        let nodes = akJourneyAX(page.view)
        let message = try #require(nodes.firstIndex { $0.name == ShopScreen.hiddenNavigationNotice && $0.isElement })
        let dismissID = "fst.songs.navigation-notice.dismiss"
        let dismiss = try #require(nodes.firstIndex { $0.id == dismissID && $0.role == "AXButton" && $0.name == "Dismiss" })
        #expect(message < dismiss && navigation.selected == .songs)
        #expect(akCatalogueStateText(page.view).contains { $0.contains("Songs updates paused:") })
        #expect(akCatalogueStateText(page.view).contains("No Results for \"no-such-track\""))
        try akJourneyPress(akCatalogueStateButton(page, dismissID))
        try await akJourneyAwait { !akJourneyAX(page.view).contains { $0.id == dismissID } }
        #expect(!navigation.showsShopReturnNotice)
        await transport.setSongs(.ready)
        await page.refresh()
        try await akJourneyAwait { !akCatalogueStateText(page.view).contains { $0.contains("Songs updates paused:") } }
        #expect(akCatalogueStateText(page.view).contains("No Results for \"no-such-track\""))
        try akCatalogueStateSearch(page, "")
        try await akJourneyAwait { akCatalogueStateRow(page, "fixture-pulse") != nil }
        #expect(akCatalogueStateRow(page, "fixture-orbit") != nil)
    }

    @Test(arguments: [0, 1, 2])
    func publicShopFilterDistinguishesEmptyUnavailableAndHidden(scenario: Int) async throws {
        let suite = "fst.tests.ak-catalogue-state.shop.\(UUID())"
        let preferences = try akCatalogueStatePreferences(suite)
        defer { preferences.defaults.removePersistentDomain(forName: suite) }
        preferences.set(PagePreferences.songsGeneralFilter, try SongGeneralFilter(shop: .availableOnly).encoded())
        if scenario == 2 { preferences.defaults.set(true, forKey: "fst.settings.hideShop") }
        let transport = AKCatalogueStateTransport()
        if scenario == 0 { await transport.setShop(.empty) }
        if scenario != 0 { await transport.setShop(.failed) }
        let session = try akCatalogueStateSession(transport, defaults: preferences.defaults)
        let page = akCatalogueStatePage(session, preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        if scenario == 0 {
            try await akJourneyAwait { akCatalogueStateText(page.view).contains("No Results") && session.currentShop != nil }
            #expect(akCatalogueStateText(page.view).contains("No songs match your filters."))
            #expect(akCatalogueStateRow(page, "fixture-pulse") == nil)
            #expect(akCatalogueStateView(page.view, "fst.songs.retry-shop")?.isHidden != false)
        } else {
            try await akJourneyAwait { akCatalogueStateRow(page, "fixture-pulse") != nil && akCatalogueStateRow(page, "fixture-orbit") != nil }
            #expect(akCatalogueStateText(page.view).contains { $0.contains("Item Shop filters paused") })
            if scenario == 1 {
                try await akJourneyAwait {
                    session.shopError != nil && akCatalogueStateView(page.view, "fst.songs.retry-shop")?.isHidden == false
                }
                #expect(akCatalogueStateView(page.view, "fst.songs.shop")?.isHidden == false)
                #expect(akCatalogueStateRow(page, "fixture-pulse").flatMap(akCatalogueStateBadge) == nil)
                #expect(akJourneyAX(page.view).contains {
                    $0.id == "fst.songs.retry-shop" && $0.role == "AXButton" && $0.name == "Retry Item Shop status" && $0.enabled
                })
                let failedRequests = await transport.count("/api/shop")
                await transport.setShop(.ready)
                try akJourneyPress(akCatalogueStateButton(page, "fst.songs.retry-shop"))
                try await akJourneyAwait { session.currentShop != nil && session.shopError == nil }
                #expect(await transport.count("/api/shop") > failedRequests)
                let list = try #require(page.primaryList as? AKSongsList)
                try await akJourneyAwait { list.selectionCount == 1 }
                try await akJourneyAwait {
                    page.view.layoutSubtreeIfNeeded()
                    list.scrollView.documentView?.layoutSubtreeIfNeeded()
                    return akCatalogueStateRow(page, "fixture-orbit") == nil
                }
                let collection = try #require(list.scrollView.documentView as? NSCollectionView)
                let card = try #require(collection.item(at: IndexPath(item: 0, section: 0))?.view)
                #expect(card.accessibilityIdentifier() == "fst.songs.row.fixture-pulse")
                #expect(akCatalogueStateBadge(card) == "In Item Shop", "\(akCatalogueStateText(card))")
                #expect(card.accessibilityLabel()?.contains("Item Shop: New") == true, "\(card.accessibilityLabel() ?? "")")
            } else {
                #expect(akCatalogueStateText(page.view).contains { $0.contains("while Shop is hidden") })
                #expect(akCatalogueStateView(page.view, "fst.songs.shop")?.isHidden == true)
                #expect(akCatalogueStateView(page.view, "fst.songs.retry-shop")?.isHidden != false)
                #expect(await transport.count("/api/shop") == 0)
            }
        }
        #expect(session.selectedPlayer == nil)
        #expect(akCatalogueStateView(page.view, "fst.songs.search")?.isHidden == false)
    }

    @Test func syncingPlayerDoesNotPauseTheIndependentPublicShopFilter() async throws {
        let suite = "fst.tests.ak-catalogue-state.syncing.\(UUID())"
        let preferences = try akCatalogueStatePreferences(suite)
        defer { preferences.defaults.removePersistentDomain(forName: suite) }
        preferences.set(PagePreferences.songsGeneralFilter, try SongGeneralFilter(shop: .availableOnly).encoded())
        preferences.set(PagePreferences.songsPlayerScoreFilter, try SongPlayerScoreFilter(hasFCs: [.lead]).encoded())
        let transport = AKCatalogueStateTransport()
        await transport.setPlayer(.empty)
        let session = try akCatalogueStateSession(transport, player: true, defaults: preferences.defaults)
        let page = akCatalogueStatePage(session, preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 520, height: 520))
        defer { window.close() }
        try await akJourneyAwait {
            session.currentShop != nil && session.playerLoadState == .syncing
                && akCatalogueStateRow(page, "fixture-pulse") != nil
                && akCatalogueStateText(page.view).contains { $0.contains("Player scores are syncing") }
        }
        #expect(akCatalogueStateRow(page, "fixture-orbit") == nil)
        #expect(akCatalogueStateRow(page, "fixture-pulse").flatMap(akCatalogueStateBadge) == "In Item Shop")
        #expect(!session.hasCurrentPlayerScores(forCatalogue: 7))
        #expect(akCatalogueStateText(page.view).contains { $0.contains("Player scores are syncing") })
        #expect(akCatalogueStateView(page.view, "fst.songs.retry-player")?.isHidden == false)
        await transport.setPlayer(.ready)
        try akJourneyPress(akCatalogueStateButton(page, "fst.songs.retry-player"))
        try await akJourneyAwait {
            session.playerLoadState == .available
                && akCatalogueStateRow(page, "fixture-pulse")?.accessibilityLabel()?.contains("Lead, full combo") == true
        }
        #expect(akCatalogueStateRow(page, "fixture-orbit") == nil)
        #expect(session.hasCurrentPlayerScores(forCatalogue: 7))
        #expect(session.selectedPlayerScores["fixture-pulse"]?[.lead]?.score == 99_900)
        #expect(akCatalogueStateRow(page, "fixture-pulse").flatMap(akCatalogueStateBadge) == "In Item Shop")
        #expect(try SongPlayerScoreFilter.decodeSaved(preferences.value(PagePreferences.songsPlayerScoreFilter)).contains(.hasFCs, for: .lead))
    }

    @Test func corruptSavedFilterBlocksRowsUntilNativeReset() async throws {
        let suite = "fst.tests.ak-catalogue-state.corrupt.\(UUID())"
        let preferences = try akCatalogueStatePreferences(suite)
        defer { preferences.defaults.removePersistentDomain(forName: suite) }
        preferences.set(PagePreferences.songsGeneralFilter, Data("corrupt".utf8))
        let transport = AKCatalogueStateTransport()
        let session = try akCatalogueStateSession(transport, defaults: preferences.defaults)
        let page = akCatalogueStatePage(session, preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 520))
        defer { window.close() }
        try await akJourneyAwait { akCatalogueStateText(page.view).contains { $0.contains("Saved Songs filters unavailable:") } }
        #expect(akCatalogueStateRow(page, "fixture-pulse") == nil)
        #expect(akCatalogueStateRow(page, "fixture-orbit") == nil)
        #expect(!page.toolbarActions.contains { $0.identifier == NSToolbarItem.Identifier("fst.songs.filter") && $0.isEnabled })
        let reset = try akCatalogueStateButton(page, "fst.songs.retry")
        #expect(!reset.isHidden && reset.title == "Reset Filters")
        #expect(akJourneyAX(page.view).contains { $0.id == "fst.songs.retry" && $0.role == "AXButton" && $0.name == "Reset Filters" })
        try akJourneyPress(reset)
        try await akJourneyAwait { akCatalogueStateRow(page, "fixture-pulse") != nil }
        #expect(akCatalogueStateRow(page, "fixture-orbit") != nil)
        #expect(preferences.defaults.data(forKey: PagePreferences.songsGeneralFilterKey) == nil)
    }

    @Test func nativeSectionHeaderKeepsDistinctSpokenScoreLabel() throws {
        let suite = "fst.tests.ak-catalogue-state.heading.\(UUID())"
        let preferences = try akCatalogueStatePreferences(suite)
        defer { preferences.defaults.removePersistentDomain(forName: suite) }
        let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource }, artworkSettingsStorage: preferences.defaults)
        let list = AKSongsList(identifier: "fst.songs.list")
        let controller = NSViewController()
        controller.view = list
        let window = akJourneyWindow(controller, size: CGSize(width: 640, height: 320))
        defer { window.close() }
        func entry(_ id: String) -> AKSongsEntry {
            AKSongsEntry(id: id, title: id, subtitle: "Fixture Artist", detail: nil, artwork: nil,
                         highlight: nil, showsShopMembership: false, action: nil, actionID: nil,
                         identifier: "fst.songs.row.\(id)", accessibility: id)
        }
        list.update([
            AKSongsGroup(id: "score:5", title: "5★", entries: [entry("five")], spokenTitle: "5 stars"),
            AKSongsGroup(id: "score:4", title: "4★", entries: [entry("four")], spokenTitle: "4 stars"),
        ], session: session)
        list.layoutSubtreeIfNeeded()
        let collection = try #require(list.scrollView.documentView as? NSCollectionView)
        let header = try #require(collection.supplementaryView(forElementKind: NSCollectionView.elementKindSectionHeader,
            at: IndexPath(item: 0, section: 0)))
        #expect(header.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "5★" })
        #expect(header.accessibilityLabel() == "5 stars")
        let nodes = akJourneyAX(list, includeSubviews: false)
        let heading = try #require(nodes.firstIndex { $0.role == "AXHeading" && $0.name == "5 stars" })
        let row = try #require(nodes.firstIndex { $0.id == "fst.songs.row.five" })
        #expect(heading < row)
    }

    @Test func nativeScoreSectionsUseSpokenStarsFromThePage() async throws {
        let suite = "fst.tests.ak-catalogue-state.stars.\(UUID())"
        let preferences = try akCatalogueStatePreferences(suite)
        defer { preferences.defaults.removePersistentDomain(forName: suite) }
        preferences.set(PagePreferences.songsSort, SongsSortPreference(mode: .stars))
        preferences.set(PagePreferences.songsInstrument, .lead)
        let transport = AKCatalogueStateTransport()
        let session = try akCatalogueStateSession(transport, player: true, defaults: preferences.defaults)
        let page = akCatalogueStatePage(session, preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 520, height: 520))
        defer { window.close() }
        let list = try #require(page.primaryList as? AKSongsList)
        try await akJourneyAwait { list.quickLinks.sections.map(\.title) == ["4★", "5★"] && session.playerLoadState == .available }
        #expect(list.quickLinks.sections.map(\.id) == ["score:4", "score:5"])
        let collection = try #require(list.scrollView.documentView as? NSCollectionView)
        for (index, spoken) in ["4 stars", "5 stars"].enumerated() {
            let header = try #require(collection.supplementaryView(forElementKind: NSCollectionView.elementKindSectionHeader,
                at: IndexPath(item: 0, section: index)))
            #expect(header.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == ["4★", "5★"][index] })
            #expect(header.accessibilityLabel() == spoken)
            let nodes = akJourneyAX(list, includeSubviews: false)
            #expect(nodes.contains { $0.role == "AXHeading" && $0.name == spoken })
        }
        list.jump(to: "score:5")
        list.layoutSubtreeIfNeeded()
        #expect(list.quickLinks.activeID == "score:5")
        #expect(list.copyText == "Fixture Pulse")
        list.quickLinks.jump(to: "score:4")
        try await akJourneyAwait { list.quickLinks.activeID == "score:4" && list.copyText == "Fixture Orbit" }
        #expect(list.quickLinks.sections.map(\.title) == ["4★", "5★"])
    }

    @Test func nativeYearAndAlphabeticalSectionsLandHeadingsAndRowsInReadingOrder() async throws {
        let suite = "fst.tests.ak-catalogue-state.sections.\(UUID())"
        let preferences = try akCatalogueStatePreferences(suite)
        defer { preferences.defaults.removePersistentDomain(forName: suite) }
        preferences.set(PagePreferences.songsSort, SongsSortPreference(mode: .year))
        let transport = AKCatalogueStateTransport()
        await transport.setSections(true)
        let session = try akCatalogueStateSession(transport, defaults: preferences.defaults)
        let page = akCatalogueStatePage(session, preferences)
        let window = akJourneyWindow(page, size: CGSize(width: 640, height: 320))
        defer { window.close() }
        let list = try #require(page.primaryList as? AKSongsList)
        try await akJourneyAwait { list.selectionCount == 18 && list.quickLinks.sections.count == 3 }
        #expect(list.quickLinks.sections.map(\.title) == ["2000s", "2010s", "2020s"])
        let collection = try #require(list.scrollView.documentView as? NSCollectionView)
        for (index, decade) in [2, 1, 0].enumerated() {
            let section = [2, 1, 0][index]
            let id = "year:\(decade == 2 ? 2020 : decade == 1 ? 2010 : 2000)"
            list.jump(to: id)
            list.layoutSubtreeIfNeeded()
            #expect(list.quickLinks.activeID == id)
            #expect(list.copyText == ["C 0", "B 0", "A 0"][index])
            let header = try #require(collection.supplementaryView(forElementKind: NSCollectionView.elementKindSectionHeader,
                at: IndexPath(item: 0, section: section)))
            #expect(header.accessibilityRoleDescription() == "heading")
            #expect(header.accessibilityLabel() == ["2020s", "2010s", "2000s"][index])
            let row = try #require(collection.item(at: IndexPath(item: 0, section: section))?.view)
            #expect(row.bounds.height >= 44)
            let nodes = akJourneyAX(list, includeSubviews: false)
            let heading = try #require(nodes.firstIndex { $0.role == "AXHeading" && $0.name == ["2020s", "2010s", "2000s"][index] })
            let first = try #require(nodes.firstIndex { $0.id == "fst.songs.row.fixture-\(section * 6)" })
            #expect(heading < first)
        }
        preferences.set(PagePreferences.songsSort, SongsSortPreference(mode: .title))
        try await akJourneyAwait { list.quickLinks.sections.map(\.title) == ["A", "B", "C"] }
        #expect(list.quickLinks.sections.map(\.id) == ["0", "1", "2"])
        preferences.set(PagePreferences.songsSort, SongsSortPreference(mode: .artist))
        try await akJourneyAwait { list.quickLinks.sections.map(\.title) == ["D", "E", "F"] }
        #expect(list.quickLinks.sections.map(\.id) == ["0", "1", "2"])
        list.jump(to: "1")
        list.layoutSubtreeIfNeeded()
        #expect(list.copyText == "B 0")
        #expect(list.quickLinks.activeID == "1")
    }
}
#endif
