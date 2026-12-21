#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

// MARK: - Isolated evidence

private final class AKHomeRecordingDefaults: UserDefaults, @unchecked Sendable {
    private let suite: String
    private let selectionKey: String
    private let lock = NSLock()
    private var recorded: [String] = []

    init?(id: UUID, selectionKey: String) {
        suite = "fst.tests.ak-home.\(id.uuidString)"
        self.selectionKey = selectionKey
        super.init(suiteName: suite)
    }

    override func set(_ value: Any?, forKey key: String) {
        if key == selectionKey {
            lock.lock()
            recorded.append(value as? String ?? "<non-string>")
            lock.unlock()
        }
        super.set(value, forKey: key)
    }

    override func removeObject(forKey key: String) {
        if key == selectionKey {
            lock.lock()
            recorded.append("<removed>")
            lock.unlock()
        }
        super.removeObject(forKey: key)
    }

    var writes: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    deinit { removePersistentDomain(forName: suite) }
}

private actor AKHomeRecordingTransport: HTTPTransport {
    private let origin: URL
    private let upstream = URLSessionHTTPTransport()
    private(set) var paths: [String] = []

    init(origin: URL) { self.origin = origin }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, url.scheme == "http", url.host == "127.0.0.1",
              url.port == origin.port, request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: { $0.lowercased().hasPrefix("x-fst-selected-") }) != true
        else { throw FestivalAPIError.forbiddenRequestHeader }
        paths.append(url.path)
        return try await upstream.send(request)
    }
}

@MainActor
private func akHomeSession() async throws -> (FestivalSession, AKHomeRecordingTransport) {
    let origin = try await RivalsMockService.shared.baseURL()
    try #require(origin.scheme == "http" && origin.host == "127.0.0.1" && (origin.port ?? 0) > 0)
    let transport = AKHomeRecordingTransport(origin: origin)
    let api = try FestivalAPI(baseURL: origin, transport: transport)
    let selection = try #require(AKHostedPreferences(id: UUID()))
    return (FestivalSession(factory: { api }, selectionStorage: selection), transport)
}

/// Constructs the real shell without displaying it.
@MainActor
private func akHomeRedirectWindow(
    model: MacAppModel, launcher: WhatsNewLauncher,
    notificationCenter: NotificationCenter = NotificationCenter(),
    rootFactory: @escaping @MainActor (FestivalSection, AKContext) -> NSViewController
) throws -> (AKMainWindowController, NSWindow) {
    let controller = AKMainWindowController(model: model, launcher: launcher, rootFactory: rootFactory,
                                             windowState: { _ in (false, false) }, notificationCenter: notificationCenter)
    let window = try #require(controller.window)
    window.setFrameAutosaveName("")
    window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
    window.orderOut(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    return (controller, window)
}

@MainActor
private func akHomeSidebar(_ root: NSView) throws -> NSTableView {
    func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    return try #require(views(root).compactMap { $0 as? NSTableView }.first {
        $0.accessibilityLabel() == "Sidebar"
    })
}

/// Hosted home redirect and sidebar persistence regressions.
@Suite(.serialized)
struct AKHomeRedirectJourneyTests {
    /// Cold anonymous launch replaces Home with one real Songs root, without a Back entry.
    @MainActor
    @Test func coldAnonymousLaunch() async throws {
        let origin = try await RivalsMockService.shared.baseURL()
        let session = try akJourneySession(origin: origin, account: nil)
        let storage = try #require(AKHomeRecordingDefaults(id: UUID(), selectionKey: MacNavigationModel.selectionKey))
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let launcherDefaults = try #require(AKHostedPreferences(id: UUID()))
        let model = MacAppModel(session: session, storage: storage, preferences: preferences, initial: nil)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: launcherDefaults), environment: [:])
        var roots: [FestivalSection] = []
        var songsPage: AKSongsViewController?

        let (controller, window) = try akHomeRedirectWindow(model: model, launcher: launcher) { section, context in
            roots.append(section)
            let page = AKRouteDestination.root(for: section, context: context)
            songsPage = page as? AKSongsViewController
            return page
        }
        defer { withExtendedLifetime(controller) { window.close() } }
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()

        try await akJourneyAwait {
            let nodes = akJourneyReachableAX(content)
            return nodes.contains { $0.id == "fst.nav.songs" && $0.selected }
                && nodes.contains { $0.id == "fst.songs.list" }
                && nodes.contains { $0.id == "fst.songs.row.fixture-pulse" && $0.name.contains("Fixture Pulse") }
                && nodes.contains { $0.id == "fst.songs.row.fixture-orbit" && $0.name.contains("Fixture Orbit") }
        }
        let nodes = akJourneyReachableAX(content)
        let navigation = nodes.filter { $0.id.hasPrefix("fst.nav.") && $0.selected }
        #expect(navigation.count == 1)
        #expect(navigation.first?.id == "fst.nav.songs")
        #expect(navigation.first?.name == "Songs")
        #expect(navigation.first?.role == "AXRow")
        #expect(!nodes.contains { $0.name == "Home" || $0.id.contains("home-redirect") })
        #expect(model.session.selectedPlayer == nil)
        #expect(model.navigation.selected == .songs)
        #expect(model.navigation.currentPath.isEmpty && !model.navigation.canGoBack)
        #expect(roots == [.songs])
        #expect(storage.writes.isEmpty)
        #expect(window.title == "Songs")
        #expect(!window.isVisible)
        let items = try #require(window.toolbar?.items)
        #expect(!items.contains { $0.itemIdentifier.rawValue == "fst.toolbar.back" || $0.itemIdentifier.rawValue == "fst.toolbar.close" })
        let back = NSMenuItem(title: "Back", action: #selector(AKMainWindowController.fstGoBack(_:)), keyEquivalent: "")
        #expect(!controller.validateMenuItem(back))
        controller.fstGoBack(nil)
        #expect(model.navigation.selected == .songs && model.navigation.currentPath.isEmpty)
        let page = try #require(songsPage)
        #expect(page.view.window === window)
        let initialResponder = try #require(page.initialResponder)
        #expect(initialResponder.accessibilityIdentifier() == "fst.songs.search")
        #expect(initialResponder.isDescendant(of: page.view))
        let sidebar = try #require(nodes.firstIndex { $0.id == "fst.nav.songs" })
        let list = try #require(nodes.firstIndex { $0.id == "fst.songs.list" })
        #expect(sidebar < list)
        let bitmap = try akJourneyBitmap(window, name: "home-redirect-window", reachableOnly: true)
        let painted = nativeHostedContent(bitmap)
        #expect(painted.nonBackgroundFraction > 0.01 && painted.inkFraction > 0.0003)
        #expect(roots == [.songs])
    }

    /// HIG launching.md restoration: the first and only constructed root is the saved destination.
    @MainActor
    @Test func restoredLaunchKeepsDestination() async throws {
        let storage = try #require(AKHomeRecordingDefaults(id: UUID(), selectionKey: MacNavigationModel.selectionKey))
        do {
            let (session, _) = try await akHomeSession()
            let preferences = try #require(AKHostedPreferences(id: UUID()))
            let launcherDefaults = try #require(AKHostedPreferences(id: UUID()))
            let model = MacAppModel(session: session, storage: storage, preferences: preferences, initial: nil)
            let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: launcherDefaults), environment: [:])
            let (controller, window) = try akHomeRedirectWindow(model: model, launcher: launcher) { section, context in
                AKRouteDestination.root(for: section, context: context)
            }
            defer { withExtendedLifetime(controller) { window.close() } }
            let content = try #require(window.contentView)
            try await akJourneyAwait {
                akJourneyReachableAX(content).contains { $0.id == "fst.nav.songs" && $0.selected }
            }
            controller.select(.leaderboards)
            try await akJourneyAwait {
                akJourneyReachableAX(content).contains { $0.id == "fst.nav.leaderboards" && $0.selected }
            }
            #expect(storage.string(forKey: MacNavigationModel.selectionKey) == "leaderboards")
            #expect(storage.writes == ["leaderboards"])
        }
        let previousWrites = storage.writes
        let (session, transport) = try await akHomeSession()
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let launcherDefaults = try #require(AKHostedPreferences(id: UUID()))
        let model = MacAppModel(session: session, storage: storage, preferences: preferences, initial: nil)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: launcherDefaults), environment: [:])
        var roots: [FestivalSection] = []
        var storedAtConstruction: [String?] = []
        let (controller, window) = try akHomeRedirectWindow(model: model, launcher: launcher) { section, context in
            roots.append(section)
            storedAtConstruction.append(storage.string(forKey: MacNavigationModel.selectionKey))
            return AKRouteDestination.root(for: section, context: context)
        }
        defer { withExtendedLifetime(controller) { window.close() } }
        let content = try #require(window.contentView)
        try await akJourneyAwait {
            akJourneyReachableAX(content).contains { $0.id == "fst.nav.leaderboards" && $0.selected }
        }
        #expect(model.navigation.selected == .leaderboards)
        #expect(model.navigation.currentPath.isEmpty && !model.navigation.canGoBack)
        #expect(roots.last == .leaderboards)
        #expect(roots == [.leaderboards])
        #expect(storedAtConstruction == ["leaderboards"])
        #expect(storage.string(forKey: MacNavigationModel.selectionKey) == "leaderboards")
        #expect(storage.writes == previousWrites)
        let selected = akJourneyReachableAX(content).filter { $0.id.hasPrefix("fst.nav.") && $0.selected }
        #expect(selected.map(\.id) == ["fst.nav.leaderboards"])
        #expect(window.title == "Leaderboards" && !window.isVisible)
        let items = try #require(window.toolbar?.items)
        #expect(!items.contains { $0.itemIdentifier.rawValue == "fst.toolbar.back" || $0.itemIdentifier.rawValue == "fst.toolbar.close" })
        try await Task.sleep(for: .seconds(1))
        let restoredRequests = await transport.paths
        #expect(restoredRequests.contains("/api/songs"))
        #expect(!restoredRequests.contains("/api/shop"))
        #expect(storage.writes == previousWrites)

        controller.select(.songs)
        try await akJourneyAwait {
            akJourneyReachableAX(content).contains { $0.id == "fst.nav.songs" && $0.selected }
        }
        var observedShop = false
        for _ in 0..<100 {
            if await transport.paths.contains("/api/shop") { observedShop = true; break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(observedShop, "Navigating to Songs must exercise the Shop request recorder")
        #expect(Array(storage.writes.dropFirst(previousWrites.count)) == ["songs"])
    }

    /// Arrow navigation and explicit row selection still reach the sidebar selection handler.
    @MainActor
    @Test func sidebarKeyboardAndProgrammaticSelection() async throws {
        let session = try await akJourneySession(player: true)
        let storage = try #require(AKHomeRecordingDefaults(id: UUID(), selectionKey: MacNavigationModel.selectionKey))
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let launcherDefaults = try #require(AKHostedPreferences(id: UUID()))
        let model = MacAppModel(session: session, storage: storage, preferences: preferences, initial: nil)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: launcherDefaults), environment: [:])
        var roots: [FestivalSection] = []
        let (controller, window) = try akHomeRedirectWindow(model: model, launcher: launcher) { section, context in
            roots.append(section)
            return AKRouteDestination.root(for: section, context: context)
        }
        defer { withExtendedLifetime(controller) { window.close() } }
        let content = try #require(window.contentView)
        try await akJourneyAwait {
            akJourneyReachableAX(content).contains { $0.id == "fst.nav.songs" && $0.selected }
        }
        let table = try akHomeSidebar(content)
        #expect(storage.writes.isEmpty)
        #expect(roots == [.songs])
        try #require(window.makeFirstResponder(table))
        try akChromeKey(window, "down")
        try await akJourneyAwait { model.navigation.selected == .suggestions }
        #expect(table.selectedRow == 1)
        #expect(storage.writes == ["suggestions"])
        #expect(roots == [.songs, .suggestions])
        try akChromeKey(window, "up")
        try await akJourneyAwait { model.navigation.selected == .songs }
        #expect(table.selectedRow == 0)
        #expect(storage.writes == ["suggestions", "songs"])
        #expect(roots == [.songs, .suggestions])

        let row = try #require(model.navigation.visible.firstIndex(of: .leaderboards))
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        try await akJourneyAwait { model.navigation.selected == .leaderboards }
        #expect(storage.writes == ["suggestions", "songs", "leaderboards"])
        #expect(roots == [.songs, .suggestions, .leaderboards])
        #expect(akJourneyReachableAX(content).filter { $0.id.hasPrefix("fst.nav.") && $0.selected }.map(\.id)
                == ["fst.nav.leaderboards"])
        #expect(!window.isVisible)
    }

    /// Profile visibility changes keep the selected root or fall back without persisting a selection.
    @MainActor
    @Test func sidebarProfileReloadsDoNotWriteSelection() async throws {
        let (session, _) = try await akHomeSession()
        let storage = try #require(AKHomeRecordingDefaults(id: UUID(), selectionKey: MacNavigationModel.selectionKey))
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let launcherDefaults = try #require(AKHostedPreferences(id: UUID()))
        storage.set("leaderboards", forKey: MacNavigationModel.selectionKey)
        let model = MacAppModel(session: session, storage: storage, preferences: preferences, initial: nil)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: launcherDefaults), environment: [:])
        var roots: [FestivalSection] = []
        let (controller, window) = try akHomeRedirectWindow(model: model, launcher: launcher) { section, context in
            roots.append(section)
            return AKRouteDestination.root(for: section, context: context)
        }
        defer { withExtendedLifetime(controller) { window.close() } }
        let content = try #require(window.contentView)
        try await akJourneyAwait {
            akJourneyReachableAX(content).contains { $0.id == "fst.nav.leaderboards" && $0.selected }
        }
        let before = storage.writes
        #expect(before == ["leaderboards"] && roots == [.leaderboards])
        _ = try await session.catalog()
        let player = PlayerSearchResult(accountId: "fixture-player-1", displayName: "Fixture Player 1")
        try session.selectPlayer(player, from: try await session.viewPlayer(player))
        try await akJourneyAwait {
            model.navigation.visible.contains(.statistics)
                && akJourneyReachableAX(content).contains { $0.id == "fst.nav.statistics" }
        }
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.navigation.selected == .leaderboards)
        #expect(roots == [.leaderboards] && storage.writes == before)
        session.deselectPlayer()
        try await akJourneyAwait { !model.navigation.visible.contains(.statistics) }
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.navigation.selected == .leaderboards)
        #expect(roots == [.leaderboards] && storage.writes == before)
        #expect(storage.string(forKey: MacNavigationModel.selectionKey) == "leaderboards")

        try session.selectPlayer(player, from: try await session.viewPlayer(player))
        try await akJourneyAwait { model.navigation.visible.contains(.statistics) }
        controller.select(.statistics)
        try await akJourneyAwait { model.navigation.selected == .statistics }
        let selectedWrites = storage.writes
        #expect(selectedWrites == before + ["statistics"])
        #expect(roots == [.leaderboards, .statistics])
        session.deselectPlayer()
        try await akJourneyAwait {
            model.navigation.selected == .songs
                && akJourneyReachableAX(content).contains { $0.id == "fst.nav.songs" && $0.selected }
        }
        try await Task.sleep(for: .milliseconds(150))
        #expect(roots == [.leaderboards, .statistics, .songs])
        #expect(storage.writes == selectedWrites)
        #expect(storage.string(forKey: MacNavigationModel.selectionKey) == "statistics")
        #expect(!window.isVisible)
    }

    /// Hiding the selected Item Shop falls back in memory without rewriting its saved destination.
    @MainActor
    @Test func hidingShopDoesNotWriteFallback() async throws {
        let session = try await akJourneySession(player: true)
        let storage = try #require(AKHomeRecordingDefaults(id: UUID(), selectionKey: MacNavigationModel.selectionKey))
        let preferences = try #require(AKHostedPreferences(id: UUID()))
        let launcherDefaults = try #require(AKHostedPreferences(id: UUID()))
        storage.set("shop", forKey: MacNavigationModel.selectionKey)
        let model = MacAppModel(session: session, storage: storage, preferences: preferences, initial: nil)
        let launcher = WhatsNewLauncher(store: ChangelogSeenStore(defaults: launcherDefaults), environment: [:])
        let center = NotificationCenter()
        var roots: [FestivalSection] = []
        let (controller, window) = try akHomeRedirectWindow(model: model, launcher: launcher, notificationCenter: center) { section, context in
            roots.append(section)
            return AKRouteDestination.root(for: section, context: context)
        }
        defer { withExtendedLifetime(controller) { window.close() } }
        let content = try #require(window.contentView)
        try await akJourneyAwait {
            akJourneyReachableAX(content).contains { $0.id == "fst.nav.shop" && $0.selected }
        }
        let before = storage.writes
        #expect(before == ["shop"] && roots == [.shop])
        preferences.set(true, forKey: "fst.settings.hideShop")
        center.post(name: UserDefaults.didChangeNotification, object: preferences)
        try await akJourneyAwait {
            model.navigation.selected == .songs
                && akJourneyReachableAX(content).contains { $0.id == "fst.nav.songs" && $0.selected }
        }
        try await Task.sleep(for: .milliseconds(150))
        #expect(!model.navigation.visible.contains(.shop))
        #expect(roots == [.shop, .songs])
        #expect(storage.writes == before)
        #expect(storage.string(forKey: MacNavigationModel.selectionKey) == "shop")
        #expect(!window.isVisible)
    }

    /// The first-run illustration's native sidebar configuration does not activate a destination.
    @MainActor
    @Test func firstRunSidebarConfigurationDoesNotSelect() throws {
        _ = NSApplication.shared
        let sidebar = AKSidebarViewController()
        _ = sidebar.view
        var selections: [MacDestination] = []
        sidebar.onSelect = { selections.append($0) }
        let destinations = MacSidebarPolicy.destinations(hasPlayer: true, hideShop: false)
        sidebar.configure(visible: destinations, selected: .songs, player: nil)
        let table = try akHomeSidebar(sidebar.view)
        #expect(table.selectedRow == 0)
        #expect(selections.isEmpty)
        let index = try #require(destinations.firstIndex(of: .leaderboards))
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        #expect(selections == [.leaderboards])

        let slide = try #require(FirstRunCatalog.slides(for: .songs).first { $0.id == "songs-navigation" })
        let demo = AKFirstRunDemoView(page: .songs, slide: slide)
        let host = NSViewController()
        host.view = demo
        let window = akJourneyWindow(host, size: NSSize(width: 500, height: 300))
        defer { window.close() }
        demo.layoutSubtreeIfNeeded()
        #expect(demo.renderedSample == "native-sidebar")
        #expect(!window.isVisible)
    }

}
#endif
