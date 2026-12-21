#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Hosted parity owners

@MainActor
private final class AKDuoParityNavigator: AKNavigating {
    private var storedContext: AKContext?
    var context: AKContext {
        get { storedContext! }
        set { storedContext = newValue }
    }
    var sheet: NSViewController?
    var popover: NSViewController?
    func push(_ route: AppRoute) { Issue.record("Unexpected push: \(route)") }
    func pop() {}
    func select(_ section: FestivalSection) { Issue.record("Unexpected section: \(section)") }
    func replaceTop(with route: AppRoute) {}
    func selectDetail(_ route: AppRoute) { Issue.record("Unexpected detail: \(route)") }
    func closeDetail() -> Bool { false }
    func presentSheet(_ controller: NSViewController) { sheet = controller }
    func dismissSheet() { sheet = nil }
    func openSettings(_ pane: SettingsPane, topic: SettingsTopic?) {}
    func showLicenses() {}
    func presentPopover(_ controller: NSViewController, from anchor: AKPopoverAnchor) { popover = controller }
}

@MainActor
private func akDuoParityContext(_ session: FestivalSession, section: FestivalSection = .songs,
                                navigator: AKDuoParityNavigator? = nil,
                                instruments: Set<Instrument> = Set(Instrument.allCases)) -> AKContext {
    let model = MacAppModel(session: session, storage: nil)
    let context = AKContext(model: model, navigator: navigator, section: section, visibleInstruments: instruments)
    navigator?.context = context
    return context
}

@MainActor
private func akDuoParityView(_ id: String, in root: NSView) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { akDuoParityView(id, in: $0) }.first
}

@MainActor
private func akDuoParityViews(_ root: NSView) -> [NSView] {
    [root] + root.subviews.flatMap(akDuoParityViews)
}

@MainActor
private func akDuoParityNode(_ id: String, in root: NSView) -> AKJourneyAXNode? {
    akJourneyReachableAX(root).first { $0.id == id }
}

@MainActor
private func akDuoParityButton(_ id: String, in root: NSView) throws -> NSButton {
    try #require(akDuoParityView(id, in: root) as? NSButton, "Missing native button \(id)")
}

@MainActor
private func akDuoParityCapture(_ window: NSWindow, _ id: String, controls: [String]) throws {
    let root = try #require(window.contentView)
    root.layoutSubtreeIfNeeded()
    let nodes = akJourneyReachableAX(root)
    for control in controls {
        #expect(nodes.contains { $0.id == control && $0.isElement && !$0.name.isEmpty },
                "Unreachable or unnamed \(control): \(nodes.map { "\($0.id):\($0.role):\($0.name)" })")
    }
    #expect(akJourneyNamedControls(nodes).isEmpty)
    #expect(!nodes.contains { $0.role == "AXBusyIndicator" })
    let image = try akJourneyBitmap(window, name: "paired-\(id)", reachableOnly: true)
    let content = nativeHostedContent(image)
    #expect(content.nonBackgroundFraction > 0.001 && content.inkFraction > 0.0001,
            "No mounted pixels for \(id): \(content)")
}

@MainActor
private func akDuoParityMountedRow(_ id: String, in root: NSView) -> NSView? {
    guard let table = akDuoParityViews(root).compactMap({ $0 as? AKSheetsTable }).first,
          table.rows.contains(where: { $0.id == id }), !table.isHiddenOrHasHiddenAncestor else { return nil }
    return akDuoParityViews(table.table).first { $0.accessibilityIdentifier() == id && !$0.isHiddenOrHasHiddenAncestor }
}

@MainActor
private func akDuoParitySearch(_ sheet: AKSearchSheetController, _ id: String, query: String) throws {
    let field = try #require(akDuoParityView(id, in: sheet.view) as? NSSearchField)
    field.stringValue = query
    sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
}

@MainActor
private func akDuoParityScenario(_ origin: URL, _ scenario: String?) async throws {
    var request = URLRequest(url: origin.appendingPathComponent("__fixture__/scenario"))
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: ["scenario": scenario as Any? ?? NSNull()])
    let (data, response) = try await URLSession.shared.data(for: request)
    let http = try #require(response as? HTTPURLResponse)
    #expect(http.statusCode == 200, "\(String(decoding: data, as: UTF8.self))")
}

// MARK: - Controls

@MainActor
@Suite(.serialized)
struct AKDuoControlParityTests {
    /// Match the individual card width on the two-column inner display, not the full desktop width.
    @Test(arguments: [true, false])
    func compactSongCardsExposeChartStatusOrScoreMetadata(icons: Bool) async throws {
        let session = try await akJourneySession(player: true)
        let context = akDuoParityContext(session, instruments: Set(Instrument.allCases))
        context.model.preferences.set(icons, forKey: "fst.settings.showInstrumentIcons")
        let page = AKRouteDestination.root(for: .songs, context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 444, height: 669))
        defer { window.close() }
        let id = "fst.songs.row.fixture-pulse"
        let expected = icons ? ["Lead, scored", "Bass, no score", "Pro Bass, not charted"] :
            ["Score 99,900", "Accuracy 97.9 percent", "Top 4%", "5 stars"]
        try await akJourneyAwait {
            guard let row = akDuoParityNode(id, in: page.view) else { return false }
            return expected.allSatisfy(row.name.contains)
        }
        #expect(akJourneyReachableAX(page.view).filter { $0.id == id }.count == 1)
        try akDuoParityCapture(window, icons ? "songs-instrument-status-chips" : "song-score-metadata",
                               controls: ["fst.songs.row.fixture-orbit", id])
    }

    /// The offscreen host can use the fixture's prepared artwork without a visible live window.
    @Test func mountedSongsBackdropRemainsDecorative() async throws {
        let origin = try await RivalsMockService.shared.baseURL()
        let client = try FestivalAPI(baseURL: origin, transport: URLSessionHTTPTransport())
        let artwork = ArtworkCache(transport: URLSessionHTTPTransport(), networkGate: .open())
        let viewer = try SelectedPlayerIdentity(searchResult: PlayerSearchResult(
            accountId: "fixture-player-1", displayName: "Fixture Player 1"))
        let session = FestivalSession(factory: { client }, artwork: artwork, debugSelectedPlayer: viewer)
        let songs = try await session.catalog().catalog.songs
        let raw = try #require(songs.first { $0.songId == "fixture-pulse" }?.albumArt)
        let url = try #require(try client.artworkURL(raw))
        try #require(url.host == origin.host && url.port == origin.port && url.scheme == origin.scheme)
        session.reconcileArtworkPaths([raw])
        try await akArtworkEquivalenceSeed(session, raw: raw)
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let (host, window) = akArtworkEquivalenceHost(session, size: CGSize(width: 951, height: 669), defaults: preferences)
        defer { window.close() }
        let layer = try #require(host.layer)
        let edge = ArtworkBackdropCanvas.maxPixels(for: host.bounds.size, displayScale: window.backingScaleFactor)
        _ = try await session.preparedArtwork(raw: raw, maxPixels: edge, allowNetwork: false)
        let token = UUID()
        session.backgroundCoordinator.appear(token, mode: .carousel, visible: true)
        defer { session.backgroundCoordinator.disappear(token) }
        try await akJourneyAwait { akMountedArtwork(layer) != nil }
        #expect(akJourneyReachableAX(host).isEmpty && host.hitTest(.zero) == nil)
        _ = try akJourneyBitmap(window, name: "paired-artwork-background", reachableOnly: true)
    }

    @Test func songsSortMountedOwnerAndNamedActions() async throws {
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let navigator = AKDuoParityNavigator()
        let context = akDuoParityContext(try await akJourneySession(player: true), navigator: navigator)
        let page = AKSongsViewController(context: context, preferences: PagePreferenceStore(defaults: preferences))
        let owner = akJourneyWindow(page)
        defer { owner.close() }
        try await akJourneyAwait { akDuoParityNode("fst.songs.row.fixture-pulse", in: page.view) != nil }
        let action = try #require(page.pageMenus.page?.sort)
        action()
        let sort = try #require(navigator.popover as? AKSongsSortController)
        let window = akJourneyWindow(sort, size: CGSize(width: 340, height: 540))
        defer { window.close() }
        try await akJourneyAwait { akDuoParityNode("fst.songs.sort.mode.title", in: sort.view) != nil }
        try akDuoParityCapture(window, "songs-sort", controls: [
            "fst.songs.sort.title", "fst.songs.sort.mode.title", "fst.songs.sort.direction.ascending",
            "fst.songs.sort.direction.descending", "fst.songs.sort.reset",
        ])
        try akJourneyPress(try akDuoParityButton("fst.songs.sort.mode.artist", in: sort.view))
        try await akJourneyAwait { akDuoParityNode("fst.songs.sort.mode.artist", in: sort.view)?.value == "1" }
        #expect(try akDuoParityButton("fst.songs.sort.mode.artist", in: sort.view).state == .on)
        #expect(PagePreferenceStore(defaults: preferences).value(PagePreferences.songsSort).mode == .artist)
        try akDuoParityCapture(window, "songs-sort-changed-mode", controls: ["fst.songs.sort.mode.artist"])
        try akJourneyPress(try akDuoParityButton("fst.songs.sort.direction.descending", in: sort.view))
        try await akJourneyAwait {
            akDuoParityNode("fst.songs.sort.mode.artist", in: sort.view)?.value == "1"
                && akDuoParityNode("fst.songs.sort.direction.descending", in: sort.view)?.selected == true
        }
        let saved = PagePreferenceStore(defaults: preferences).value(PagePreferences.songsSort)
        #expect(saved.mode == .artist && !saved.ascending)
        try akDuoParityCapture(window, "songs-sort-changed-direction", controls: [
            "fst.songs.sort.mode.artist", "fst.songs.sort.direction.descending",
        ])
        try await akJourneyAwait {
            akDuoParityNode("fst.songs.row.fixture-orbit", in: page.view) != nil
                && akDuoParityNode("fst.songs.row.fixture-pulse", in: page.view) != nil
        }
        try akDuoParityCapture(owner, "songs-sort-applied", controls: [
            "fst.songs.row.fixture-orbit", "fst.songs.row.fixture-pulse",
        ])
    }

    @Test func songsFilterMountedOwnerAndNamedActions() async throws {
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let navigator = AKDuoParityNavigator()
        let context = akDuoParityContext(try await akJourneySession(player: true), navigator: navigator)
        let page = AKSongsViewController(context: context, preferences: PagePreferenceStore(defaults: preferences))
        let owner = akJourneyWindow(page)
        defer { owner.close() }
        try await akJourneyAwait {
            guard let row = akDuoParityNode("fst.songs.row.fixture-pulse", in: page.view) else { return false }
            return row.role == "AXButton" && row.enabled
                && row.name.hasPrefix("Fixture Pulse, ")
                && row.name.hasSuffix(", Item Shop: New")
        }
        let action = try #require(page.pageMenus.page?.filter)
        action()
        let filter = try #require(navigator.sheet as? AKSongsFilterController)
        let window = akJourneyWindow(filter, size: CGSize(width: 560, height: 640))
        defer { window.close() }
        try await akJourneyAwait { akDuoParityNode("fst.songs.filter.year", in: filter.view) != nil }
        try akDuoParityCapture(window, "songs-filter", controls: [
            "fst.songs.filter.title", "fst.songs.filter.general", "fst.songs.filter.year",
            "fst.songs.filter.duration", "fst.songs.filter.done", "fst.songs.filter.reset",
        ])
        try akJourneyPress(try akDuoParityButton("fst.songs.filter.year", in: filter.view))
        try await akJourneyAwait { akDuoParityNode("fst.songs.filter.year", in: filter.view)?.value == "Expanded" }
        try await akJourneyAwait { akDuoParityNode("fst.songs.filter.year.all", in: filter.view)?.name == "Select All, Year" }
        #expect(akDuoParityNode("fst.songs.filter.year.all", in: filter.view)?.name == "Select All, Year")
        try akJourneyPress(try akDuoParityButton("fst.songs.filter.year", in: filter.view))
        try akJourneyPress(try akDuoParityButton("fst.songs.filter.shop", in: filter.view))
        try await akJourneyAwait {
            akDuoParityNode("fst.songs.filter.shop", in: filter.view)?.value == "Expanded"
                && akDuoParityNode("fst.songs.filter.shop-available", in: filter.view) != nil
                && akDuoParityNode("fst.songs.filter.shop-unavailable", in: filter.view) != nil
        }
        for id in ["fst.songs.filter.shop-available", "fst.songs.filter.shop-unavailable"] {
            let node = try #require(akDuoParityNode(id, in: filter.view))
            let button = try akDuoParityButton(id, in: filter.view)
            #expect(node.enabled && node.role == "AXCheckBox" && button.state == .on)
        }
        try akDuoParityCapture(window, "songs-filter-shop", controls: [
            "fst.songs.filter.shop", "fst.songs.filter.shop-available", "fst.songs.filter.shop-unavailable",
        ])
    }

    @Test func fixturePulsePathsOpenFromMountedSongDetail() async throws {
        let session = try await akJourneySession(player: true)
        let navigator = AKDuoParityNavigator()
        let context = akDuoParityContext(session, navigator: navigator)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-pulse" })
        let page = AKSongDetailPage(song: song, context: context)
        let owner = akJourneyWindow(page)
        defer { owner.close() }
        try await akJourneyAwait { page.toolbarActions.contains { $0.identifier.rawValue == "fst.song-detail.paths" } }
        let action = try #require(page.pageMenus.song?.paths)
        action()
        let paths = try #require(navigator.sheet as? AKSongPathsController)
        let window = akJourneyWindow(paths, size: CGSize(width: 720, height: 620))
        defer { window.close() }
        try await akJourneyAwait {
            akDuoParityNode("fst.paths.instrument", in: paths.view) != nil
                && akDuoParityView("fst.paths.image", in: paths.view) != nil
        }
        try akDuoParityCapture(window, "chopt-paths", controls: [
            "fst.paths.close", "fst.paths.instrument", "fst.paths.difficulty", "fst.paths.view",
            "fst.paths.zoom-out", "fst.paths.zoom-in",
        ])
        #expect(akDuoParityNode("fst.paths.instrument", in: paths.view)?.name.contains("Lead") == true)
        #expect(akDuoParityNode("fst.paths.difficulty", in: paths.view)?.name.contains("Expert") == true)
    }

    @Test func profileSelectionMountedPickerAndFixtureResult() async throws {
        let session = try await akJourneySession()
        let navigator = AKDuoParityNavigator()
        let context = akDuoParityContext(session, navigator: navigator)
        let sheet = try #require(AKSheets.profile(context: context.with(surface: .sheet)) as? AKSearchSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 560, height: 680))
        defer { window.close() }
        try await akJourneyAwait { akDuoParityNode("fst.profile.search", in: sheet.view) != nil }
        try akDuoParitySearch(sheet, "fst.profile.search", query: "Fixture")
        try await akJourneyAwait {
            sheet.model.playerState == .ready && akDuoParityMountedRow("fst.profile.result.fixture-player-1", in: sheet.view) != nil
                && akDuoParityNode("fst.profile.result.fixture-player-1", in: sheet.view) != nil
        }
        try akDuoParityCapture(window, "profile-selection", controls: [
            "fst.profile.search", "fst.profile.scope", "fst.profile.close", "fst.profile.result.fixture-player-1",
        ])
        #expect(akDuoParityMountedRow("fst.profile.result.fixture-player-1", in: sheet.view)?.accessibilityLabel()?.contains("Fixture Player 1") == true)
    }

    @Test func notificationsMountedFixturePlayerRows() async throws {
        let session = try await akJourneySession(player: true)
        let context = akDuoParityContext(session)
        let sheet = try #require(AKSheets.notifications(context: context.with(surface: .sheet)) as? AKNotificationsSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        try await akJourneyAwait {
            session.notificationsCenter.state == .loaded
                && akDuoParityNode("fst.notifications.row.fixture-notif-1", in: sheet.view) != nil
        }
        try akDuoParityCapture(window, "notifications", controls: [
            "fst.notifications.close", "fst.notifications.row.fixture-notif-1",
        ])
        #expect(session.selectedPlayer?.accountId == "fixture-player-1")
        #expect(session.notificationsCenter.notifications.contains { $0.id == "fixture-notif-1" })
    }

    @Test func firstRunMountedSongsGuide() async throws {
        let session = try await akJourneySession(player: true)
        let context = akDuoParityContext(session)
        let sheet = try #require(AKSheets.replayFirstRun(page: .songs, context: context.with(surface: .sheet))
            as? AKFirstRunSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 520, height: 680))
        defer { window.close() }
        try await akJourneyAwait { akDuoParityNode("fst.first-run.slide.title", in: sheet.view) != nil }
        try akDuoParityCapture(window, "first-run", controls: [
            "fst.first-run.close", "fst.first-run.slide.title", "fst.first-run.slide.description",
            "fst.first-run.dots", "fst.first-run.next",
        ])
        #expect(!sheet.slides.isEmpty && sheet.index == 0)
    }

    @Test func whatsNewMountedChangelog() async throws {
        let session = try await akJourneySession(player: true)
        let context = akDuoParityContext(session)
        let suite = "fst.tests.ak-duo-whats-new.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: defaults), environment: [:])
        let sheet = AKWhatsNewSheetController(context: context.with(surface: .sheet), launcher: launcher)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        try await akJourneyAwait { akDuoParityNode("fst.whats-new.item", in: sheet.view) != nil }
        try akDuoParityCapture(window, "whats-new", controls: [
            "fst.whats-new.close", "fst.whats-new.item", "fst.whats-new.dismiss",
        ])
    }

    @Test func privacyPolicyMountedFromSettings() async throws {
        let session = try await akJourneySession(player: true)
        let navigator = AKDuoParityNavigator()
        let context = akDuoParityContext(session, section: .settings, navigator: navigator)
        let settings = AKSettingsViewController(context: context, pane: .about)
        let owner = akJourneyWindow(settings, size: CGSize(width: 860, height: 620))
        defer { owner.close() }
        try await akJourneyAwait { akDuoParityNode("fst.settings.privacy-policy", in: settings.view) != nil }
        let action = try #require(akDuoParityView("fst.settings.privacy-policy", in: settings.view))
        #expect(action.accessibilityPerformPress())
        let privacy = try #require(navigator.sheet as? AKPrivacyController)
        let window = akJourneyWindow(privacy, size: CGSize(width: 620, height: 560))
        defer { window.close() }
        try await akJourneyAwait { akDuoParityNode("fst.privacy-policy.section.overview", in: privacy.view) != nil }
        try akDuoParityCapture(window, "privacy-policy", controls: [
            "fst.privacy-policy.effective-date", "fst.privacy-policy.section.overview", "fst.privacy-policy.close",
        ])
    }

    @Test func feedbackBugMountedFromSettings() async throws {
        let session = try await akJourneySession(player: true)
        let context = akDuoParityContext(session, section: .settings)
        let settings = AKSettingsViewController(context: context, pane: .general, topic: .appSettings)
        let owner = akJourneyWindow(settings, size: CGSize(width: 620, height: 680))
        defer { owner.close() }
        try await akJourneyAwait {
            let action = akDuoParityView("fst.settings.feedback.bug", in: settings.view)
            return action?.isHiddenOrHasHiddenAncestor == false
        }
        #expect(akDuoParityNode("fst.settings.feedback.bug", in: settings.view) != nil)
        let action = try #require(akDuoParityView("fst.settings.feedback.bug", in: settings.view))
        #expect(action.accessibilityPerformPress())
        try await akJourneyAwait { owner.attachedSheet?.contentViewController is AKSettingsFeedbackController }
        let sheet = try #require(owner.attachedSheet)
        let feedback = try #require(sheet.contentViewController as? AKSettingsFeedbackController)
        defer { if owner.attachedSheet != nil { owner.endSheet(sheet) } }
        try await akJourneyAwait {
            akDuoParityView("fst.settings.feedback.field.title", in: feedback.view) != nil
                && akDuoParityNode("fst.settings.feedback.field.title", in: feedback.view) != nil
        }
        #expect(akDuoParityView("fst.settings.feedback.field.title", in: feedback.view)?.accessibilityLabel() == "Title")
        try akDuoParityCapture(sheet, "feedback-form", controls: [
            "fst.settings.feedback.close", "fst.settings.feedback.field.title", "fst.settings.feedback.field.description",
            "fst.settings.feedback.field.repro", "fst.settings.feedback.field.expected", "fst.settings.feedback.submit",
        ])
        #expect(feedback.title == "Report an Issue")
        let submit = try akDuoParityButton("fst.settings.feedback.submit", in: feedback.view)
        #expect(!submit.isEnabled)
    }

    @Test func globalSearchFixtureResultsAreMountedAndReachable() async throws {
        let session = try await akJourneySession(player: true)
        let navigator = AKDuoParityNavigator()
        let context = akDuoParityContext(session, navigator: navigator)
        let sheet = try #require(AKSheets.search(context: context.with(surface: .sheet)) as? AKSearchSheetController)
        let window = akJourneyWindow(sheet, size: CGSize(width: 620, height: 680))
        defer { window.close() }
        try await akJourneyAwait { akDuoParityNode("fst.global-search.field", in: sheet.view) != nil }
        try akDuoParitySearch(sheet, "fst.global-search.field", query: "Fixture")
        try await akJourneyAwait {
            sheet.model.songState == .ready && sheet.model.playerState == .ready && sheet.model.bandState == .ready
                && akDuoParityMountedRow("fst.global-search.result.song", in: sheet.view) != nil
                && akDuoParityNode("fst.global-search.result.song", in: sheet.view) != nil
        }
        try akDuoParityCapture(window, "global-search", controls: [
            "fst.global-search.field", "fst.global-search.scope", "fst.global-search.close", "fst.global-search.result.song",
        ])
        #expect(akDuoParityMountedRow("fst.global-search.result.song", in: sheet.view)?.accessibilityLabel()?.contains("Fixture") == true)
    }

    @Test func serviceStatusTrue503AndExplicitRetry() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: ["--scenario", "service-down-503"])
        defer { fixture.terminate() }
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let context = akDuoParityContext(try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1")))
        let page = AKSongsViewController(context: context, preferences: PagePreferenceStore(defaults: preferences))
        let window = akJourneyWindow(page)
        defer { window.close() }
        try await akJourneyAwait { akDuoParityNode("fst.status.title", in: page.view) != nil }
        let title = try #require(akDuoParityNode("fst.status.title", in: page.view))
        #expect(title.name == "Songs unavailable")
        #expect(akJourneyReachableAX(page.view).contains { $0.name == "The service is temporarily unavailable. Try again in 30 seconds." })
        #expect(akDuoParityNode("fst.status.retry", in: page.view)?.name == "Retry")
        try akDuoParityCapture(window, "service-status", controls: ["fst.status.title", "fst.status.retry"])
        try await akDuoParityScenario(origin, nil)
        try akJourneyPress(try akDuoParityButton("fst.status.retry", in: page.view))
        try await akJourneyAwait { akDuoParityNode("fst.songs.row.fixture-pulse", in: page.view) != nil }
        try akDuoParityCapture(window, "service-status-retry", controls: ["fst.songs.row.fixture-pulse"])
    }

    @Test func quickLinksRealMenuOrderAndLanding() async throws {
        let session = try await akJourneySession(player: true)
        let context = akDuoParityContext(session, section: .leaderboards)
        let page = AKLeaderboardsViewController(context: context)
        let window = akJourneyWindow(page, size: CGSize(width: 800, height: 620))
        defer { window.close() }
        try await akJourneyAwait {
            page.quickLinks?.isAvailable == true && akDuoParityNode("fst.leaderboards.card.Solo_Guitar", in: page.view) != nil
        }
        let links = try #require(page.quickLinks)
        let menu = page.quickLinksMenu()
        #expect(menu.items.map(\.title) == links.sections.map(\.accessibilityTitle))
        #expect(menu.items.map(\.title) == Instrument.allCases.map(\.label) + BandType.allCases.map(\.label))
        #expect(menu.items.allSatisfy { $0.isEnabled && $0.action == #selector(AKPageController.chooseQuickLink(_:)) })
        let id = LeaderboardsScreen.quickLink(for: Instrument.drums).id
        #expect(links.sections.contains { $0.id == id })
        let index = try #require(menu.items.firstIndex { $0.identifier?.rawValue == id })
        let scroll = try #require(page.activeScrollView)
        let initial = scroll.contentView.bounds.minY
        menu.performActionForItem(at: index)
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            guard links.activeID == id, scroll.contentView.bounds.minY > initial,
                  let target = akDuoParityView("fst.leaderboards.card.\(Instrument.drums.rawValue)", in: page.view) else { return false }
            let frame = target.convert(target.bounds, to: scroll.contentView)
            return frame.intersects(scroll.contentView.bounds)
        }
        #expect(page.quickLinksMenu().items.filter { $0.state == .on }.map { $0.identifier?.rawValue } == [id])
        try akDuoParityCapture(window, "quick-links", controls: [])
    }

    @Test func appNavigationSidebarSelectionAndReachableOrder() async throws {
        let model = MacAppModel(session: try await akJourneySession(player: true), storage: nil, initial: .songs)
        let owner = AKMainWindowController(model: model)
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        defer { withExtendedLifetime(owner) { window.close() } }
        let root = try #require(window.contentView)
        try await akJourneyAwait {
            akDuoParityNode("fst.nav.songs", in: root)?.selected == true
                && akDuoParityNode("fst.songs.row.fixture-pulse", in: root) != nil
        }
        let destinations = MacSidebarPolicy.destinations(hasPlayer: true, hideShop: !model.navigation.visible.contains(.shop))
        let navigation = akJourneyReachableAX(root).filter { $0.id.hasPrefix("fst.nav.") }
        #expect(navigation.map(\.id) == destinations.map(\.accessibilityIdentifier))
        #expect(navigation.filter(\.selected).map(\.id) == ["fst.nav.songs"])
        let table = try #require(akDuoParityViews(root).compactMap { $0 as? NSTableView }.first { $0.accessibilityLabel() == "Sidebar" })
        // Window-level cacheDisplay cannot composite the system sidebar material.
        // Capture its actual mounted content below the effect view.
        let pixels = try akJourneyBitmap(window, name: "paired-app-navigation", reachableOnly: true, content: table)
        #expect(nativeHostedContent(pixels).inkFraction > 0.001)
        let index = try #require(destinations.firstIndex(of: .leaderboards))
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        try await akJourneyAwait { akDuoParityNode("fst.nav.leaderboards", in: root)?.selected == true }
        #expect(model.navigation.selected == .leaderboards)
    }

    @Test func songsSectionIndexNativeQuickLinksEquivalent() async throws {
        let (fixture, origin) = try await RivalsMockService.isolated(arguments: ["--large-catalogue"])
        defer { fixture.terminate() }
        let session = try akJourneySession(origin: origin, account: ("fixture-player-1", "Fixture Player 1"))
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let model = MacAppModel(session: session, storage: nil, initial: .songs)
        var mountedPage: AKSongsViewController?
        let owner = AKMainWindowController(model: model) { section, context in
            guard section == .songs else { return AKRouteDestination.root(for: section, context: context) }
            let page = AKSongsViewController(context: context, preferences: PagePreferenceStore(defaults: preferences))
            mountedPage = page
            return page
        }
        let window = try #require(owner.window)
        window.isReleasedWhenClosed = false
        window.orderOut(nil)
        window.setContentSize(NSSize(width: 951, height: 669))
        defer { withExtendedLifetime(owner) { window.close() } }
        let page = try #require(mountedPage)
        try await akJourneyAwait {
            page.quickLinks?.sections.contains { $0.id == "0" } == true
                && page.quickLinks?.sections.contains { $0.id == "1" } == true
        }
        let list = try #require(akDuoParityViews(page.view).compactMap { $0 as? AKSongsList }.first)
        let links = try #require(page.quickLinks)
        #expect(links.sections.prefix(3).map(\.title) == ["#", "A", "B"])
        #expect(links.sections.count >= 26)
        try akDuoParityCapture(window, "songs-section-index-before", controls: [])
        let menu = page.quickLinksMenu()
        #expect(menu.items.map(\.title) == links.sections.map(\.title))
        let index = try #require(menu.items.firstIndex { $0.title == "M" })
        menu.performActionForItem(at: index)
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            return links.activeID == menu.items[index].identifier?.rawValue && list.selectedIndex != nil
        }
        #expect(links.activeID == menu.items[index].identifier?.rawValue)
        #expect(list.copyText?.hasPrefix("M") == true)
        try akDuoParityCapture(window, "songs-section-index", controls: [])
        let collection = try #require(list.scrollView.documentView as? NSCollectionView)
        let song = try #require(try await session.catalog().catalog.songs.first { $0.songId == "fixture-song-54" })
        #expect(song.title == "Mirage Run")
        for index in 0..<list.selectionCount {
            list.selectedIndex = index
            if list.copyText == song.title { break }
        }
        try #require(list.copyText == song.title)
        list.scrollSelectionToVisible()
        try await akJourneyAwait {
            page.view.layoutSubtreeIfNeeded()
            return akDuoParityNode("fst.songs.row.fixture-song-54", in: page.view) != nil
        }
        let row = try #require(akDuoParityView("fst.songs.row.fixture-song-54", in: collection))
        #expect(row.isAccessibilityElement())
        try #require(row.accessibilityPerformPress())
        let root = try #require(window.contentView)
        try await akJourneyAwait {
            akDuoParityNode("fst.song-detail.hero-title", in: root)?.name == "Mirage Run"
                && akDuoParityView("fst.song-detail.intensity", in: root) != nil
        }
        guard case let .songDetail(opened)? = model.navigation.paths[.songs]?.last else {
            Issue.record("Song action did not open Song Detail")
            return
        }
        #expect(opened.songId == "fixture-song-54")
        let card = try #require(akDuoParityView("fst.song-detail.intensity", in: root))
        let meters = akJourneyReachableAX(card).filter { $0.id == "fst.songs.difficulty-meter" }
        #expect(meters.map(\.name) == [
            "Lead, Difficulty 6 of 7", "Bass, Difficulty 1 of 7",
            "Drums, Difficulty 3 of 7", "Tap Vocals, Difficulty 7 of 7",
        ])
        #expect(meters.allSatisfy { $0.isElement && $0.role == "AXImage" })
        try akDuoParityCapture(window, "songs-section-index-levels", controls: ["fst.song-detail.hero-title"])
    }
}
#endif
