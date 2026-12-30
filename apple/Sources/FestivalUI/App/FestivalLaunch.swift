import Foundation
import FestivalAppSupport
import FestivalCore
#if os(iOS)
import UIKit
#endif

// MARK: - Launch resolution

/// What a window opens with: the process's one ``FestivalSession`` and the debug launch
/// overrides (`FST_DEBUG_*`), resolved before the UIKit root opens its initial section,
/// route and sheets.
@MainActor
struct FestivalLaunch {
    /// The process's session (every window of this process shares it).
    let session: FestivalSession
    /// The section to select, already resolved against the visible tabs.
    let selected: FestivalSection
    /// The initial navigation path per section.
    let paths: [FestivalSection: [AppRoute]]
    /// `FST_DEBUG_TAB=search`: start on the Search tab.
    let opensSearch: Bool
    /// `FST_DEBUG_DRAWER=1`: start with the drawer open.
    let opensDrawer: Bool
    /// The debug sheet to present after the host's first content.
    let sheet: DebugSheet?
    /// `FST_DEBUG_SHEET=profile`: start with the profile sheet presented.
    let opensProfileSheet: Bool

    /// Resolves a window's launch state.
    ///
    /// - Parameter windowRoute: The content an "Open in New Window" request opened this
    ///   window with, if any.
    /// - Returns: The session and initial selection for the window.
    static func resolve(windowRoute: FestivalWindowRoute? = nil) -> FestivalLaunch {
        LaunchTimeline.mark("launch.resolve.begin")
        _ = ArtworkNetworkStatus.shared
        var initialSection = FestivalSection.songs
        var selectionStorage: UserDefaults? = .standard
        var initialRoute: AppRoute?
        var debugSelectedPlayer: SelectedPlayerIdentity?
        var debugSelectedBand: SelectedBandIdentity?
        var opensSearch = false
        var opensDrawer = false
        var opensProfileSheet = false
        var sheet: DebugSheet?
        #if DEBUG
        let debug = DebugLaunchRoute(environment: ProcessInfo.processInfo.environment)
        if let tab = debug.section { initialSection = tab }
        opensSearch = debug.opensSearch
        initialRoute = debug.route
        opensDrawer = debug.opensDrawer
        opensProfileSheet = debug.opensProfileSheet
        sheet = debug.sheet
        // Once per process so creating a new scene cannot erase a selection made since launch.
        if ProcessInfo.processInfo.environment["FST_UI_TEST_CLEAR_PROFILE"] == "1",
           !debugProfileCleared {
            debugProfileCleared = true
            UserDefaults.standard.removeObject(forKey: SelectedPlayerIdentity.storageKey)
            NotificationSeenStore.reset()
        }
        // In memory only: never written to `selectionStorage`. Parallel lanes share
        // one simulator, and writing this to real `UserDefaults.standard` (the
        // previous behavior) let one lane's debug launch clobber another lane's
        // actually-persisted selection.
        debugSelectedPlayer = debug.debugSelectedPlayer()
        debugSelectedBand = debug.debugSelectedBand()
        if debug.anonymous { selectionStorage = nil }
        #endif
        let session: FestivalSession
        if let shared = processSession {
            session = shared
        } else {
            Task.detached(priority: .utility) {
                AppStorageHygiene.sweepAtLaunch()
            }
            let factory: @Sendable () throws -> FestivalAPI = {
                try FestivalClientFactory.makeClient(environment: ProcessInfo.processInfo.environment)
            }
            let environment = ProcessInfo.processInfo.environment
            let baseURL = (try? FestivalClientFactory.baseURL(environment: environment))
                ?? URL(string: "https://festivalscoretracker.com")!
            let syncWritesEnabled = ArtworkSettingsKey.bool(
                .syncEnabled, default: true
            )
            let diskStore = ArtworkDiskStore(
                rootDirectory: ArtworkDiskStore.defaultRoot(
                    for: baseURL, environment: environment
                ),
                writesEnabled: syncWritesEnabled
            )
            LaunchTimeline.mark("artwork.store.created")
            let stateStore = SyncStateStore(
                rootDirectory: diskStore.syncRootDirectory,
                writesEnabled: syncWritesEnabled
            )
            LaunchTimeline.mark("sync.state.read")
            let songsStore = SongsSyncStore(
                rootDirectory: diskStore.syncRootDirectory
                    .appendingPathComponent("Songs", isDirectory: true)
                    .appendingPathComponent("v1", isDirectory: true)
            )
            let offlineStore = OfflineSQLiteStore(rootDirectory: diskStore.syncRootDirectory
                .appendingPathComponent("Offline", isDirectory: true)
                .appendingPathComponent("v1", isDirectory: true))
            LaunchTimeline.mark("offline.store.opened")
            session = FestivalSession(
                factory: factory,
                artwork: ArtworkCache(
                    diskStore: diskStore,
                    networkGate: .shared,
                    writesEnabled: syncWritesEnabled
                ),
                syncStateStore: stateStore,
                songsStore: songsStore,
                offlineStore: offlineStore,
                selectionStorage: selectionStorage,
                debugSelectedPlayer: debugSelectedPlayer, debugSelectedBand: debugSelectedBand,
                liveConnection: PublicationLiveConnection.isEnabled() ? PublicationLiveConnection() : nil
            )
            processSession = session
        }
        LaunchTimeline.mark("session.created")
        session.startSongsSync()
        session.startSavedScoresRead()
        session.startShopSync()
        session.startArtworkSync()
        session.startOfflineSync()
        if let windowRoute { initialSection = windowRoute.section }
        // A deep link or restored tab may name a section the stored profile hides. The
        // first geometry pass has not published a layout yet; the shell re-resolves
        // once it has.
        #if os(iOS)
        let profile: FestivalProfileKind
        if session.selectedPlayer != nil { profile = .player }
        else if session.selectedBand != nil { profile = .band }
        else { profile = keepsProfileRoutes ? .player : .none }
        #else
        let profile: FestivalProfileKind =
            session.selectedPlayer == nil && !keepsProfileRoutes ? .none : .player
        #endif
        let hideShop = UserDefaults.standard.bool(forKey: "fst.settings.hideShop")
        #if os(iOS)
        // UIKit owns Item Shop as one Songs subpage, never as an iPad root or on the tab
        // that happened to request it.
        if initialSection == .shop || initialRoute == .shop {
            initialSection = .songs
            initialRoute = hideShop ? nil : (initialRoute ?? .shop)
        }
        #endif
        let resolvedSections = ShellPresentation.resolve(
            layout: .standardPhone, usesSidebarShell: supportsSidebar
        ).sections(
            profile: profile,
            hideShop: hideShop
        )
        #if os(iOS)
        let visible = profile == .band ? resolvedSections.filter { $0 != .statistics } : resolvedSections
        #else
        let visible = resolvedSections
        #endif
        var resolved = FestivalTabPolicy.resolve(initialSection, in: visible)
        if let route = initialRoute,
           let owner = FestivalTabPolicy.ownership(
               for: route,
               visible: visible,
               selectedAccountId: session.selectedPlayer?.accountId
           ) {
            resolved = owner.host
            initialRoute = owner.route
        }
        // A section the phone tab bar dropped for the Search tab opens as the drawer
        // would: pushed on the resolved tab (issue #92).
        #if os(iOS)
        if initialRoute == nil, !(profile == .band && initialSection == .statistics) {
            initialRoute = FestivalTabPolicy.searchTabOverflowRoute(
                for: initialSection, profile: profile, visible: visible
            )
        }
        #else
        if initialRoute == nil {
            initialRoute = FestivalTabPolicy.searchTabOverflowRoute(
                for: initialSection, profile: profile, visible: visible
            )
        }
        #endif
        var paths: [FestivalSection: [AppRoute]] = [:]
        if let initialRoute { paths = [resolved: [initialRoute]] }
        if let route = windowRoute?.immediateRoute {
            if let owner = FestivalTabPolicy.ownership(
                for: route,
                visible: visible,
                selectedAccountId: session.selectedPlayer?.accountId
            ) {
                resolved = owner.host
                paths = [resolved: [owner.route]]
            } else {
                paths = [resolved: [route]]
            }
        }
        return FestivalLaunch(
            session: session, selected: resolved, paths: paths, opensSearch: opensSearch,
            opensDrawer: opensDrawer, sheet: sheet, opensProfileSheet: opensProfileSheet
        )
    }

    /// The one session every window of this process shares (iPad multiple windows):
    /// a second window must see the same selected profile, publication and caches.
    private static var processSession: FestivalSession?

    #if DEBUG
    /// Whether this process already applied `FST_UI_TEST_CLEAR_PROFILE`.
    private static var debugProfileCleared = false
    #endif

    /// Debug launches with `FST_DEBUG_KEEP_PROFILE_ROUTES=1` keep the profile-only tabs
    /// and routes (`ProfileRoutePolicy`) without a player, so a journey can hold
    /// Statistics' otherwise momentary no-profile state open in the real shell (issue
    /// #341). Always false in Release.
    static var keepsProfileRoutes: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["FST_DEBUG_KEEP_PROFILE_ROUTES"] == "1"
        #else
        false
        #endif
    }

    /// iPad and macOS can show the sidebar; the phone idiom never does.
    static var supportsSidebar: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        true
        #endif
    }
}
