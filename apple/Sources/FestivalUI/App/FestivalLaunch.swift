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
        _ = ArtworkNetworkStatus.shared
        var initialSection = FestivalSection.songs
        var anonymous = false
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
        // In memory only: never written to profile storage. Parallel lanes share
        // one simulator, and writing this to real `UserDefaults.standard` (the
        // previous behavior) let one lane's debug launch clobber another lane's
        // actually-persisted selection.
        debugSelectedPlayer = debug.debugSelectedPlayer()
        debugSelectedBand = debug.debugSelectedBand()
        anonymous = debug.anonymous
        #endif
        let session: FestivalSession
        if let shared = processSession {
            session = shared
        } else {
            Task.detached(priority: .utility) {
                AppStorageHygiene.sweepAtLaunch()
            }
            session = makeSession(
                environment: ProcessInfo.processInfo.environment, anonymous: anonymous,
                debugSelectedPlayer: debugSelectedPlayer, debugSelectedBand: debugSelectedBand
            )
            processSession = session
        }
        session.startSongsSync()
        session.startArtworkSync()
        if let windowRoute { initialSection = windowRoute.section }
        // A deep link or restored tab may name a section the stored profile hides. The
        // first geometry pass has not published a layout yet; the shell re-resolves
        // once it has.
        let profile: FestivalProfileKind =
            session.selectedPlayer == nil && !keepsProfileRoutes ? .none : .player
        let hideShop = UserDefaults.standard.bool(forKey: "fst.settings.hideShop")
        #if os(iOS)
        // UIKit owns Item Shop as one Songs subpage, never as an iPad root or on the tab
        // that happened to request it.
        if initialSection == .shop || initialRoute == .shop {
            initialSection = .songs
            initialRoute = hideShop ? nil : (initialRoute ?? .shop)
        }
        #endif
        let visible = ShellPresentation.resolve(
            layout: .standardPhone, usesSidebarShell: supportsSidebar
        ).sections(
            profile: profile,
            hideShop: hideShop
        )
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
        if initialRoute == nil {
            initialRoute = FestivalTabPolicy.searchTabOverflowRoute(
                for: initialSection, profile: profile, visible: visible
            )
        }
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

    // MARK: - Shared AppKit and UIKit storage

    /// Composes the process stores before either renderer starts synchronization.
    /// - Parameters:
    ///   - environment: Launch settings used by both the client and its cache namespace.
    ///   - anonymous: Whether to ignore and leave the persisted selection untouched.
    ///   - defaults: Isolated fixture domain, or the app's standard domain after validation.
    ///   - debugSelectedPlayer: In-memory player override.
    ///   - debugSelectedBand: In-memory band override.
    /// - Returns: The app session, without starting any reads.
    static func makeSession(
        environment: [String: String], anonymous: Bool, defaults: UserDefaults? = nil,
        debugSelectedPlayer: SelectedPlayerIdentity?, debugSelectedBand: SelectedBandIdentity?
    ) -> FestivalSession {
        let client: FestivalAPI
        let diskRoot: URL
        let artworkTransport: (any HTTPTransport)?
        let connection: PublicationLiveConnection?
        do {
            client = try FestivalClientFactory.makeClient(environment: environment)
            #if os(macOS) && FST_PERF_MAC_DRIVER
            artworkTransport = try FestivalProbeIsolation.transport(environment: environment)
            let home = try FestivalProbeIsolation.root(environment: environment, home: NSHomeDirectory())
            diskRoot = home.appendingPathComponent("Sync/Artwork/v2", isDirectory: true)
            connection = nil
            #else
            diskRoot = ArtworkDiskStore.defaultRoot(for: client.serviceOrigin, environment: environment)
            artworkTransport = nil
            connection = PublicationLiveConnection.isEnabled(environment: environment) ? PublicationLiveConnection() : nil
            #endif
        } catch {
            #if os(macOS) && FST_PERF_MAC_DRIVER
            FileHandle.standardError.write(Data("FST Mac probe: explicit numeric loopback and isolated home/root required.\n".utf8))
            exit(64)
            #else
            // Never attach an invalid fixture launch to the production cache.
            let storage = defaults ?? .standard
            return FestivalSession(
                factory: { throw error }, selectionStorage: anonymous ? nil : storage, artworkSettingsStorage: storage,
                debugSelectedPlayer: debugSelectedPlayer, debugSelectedBand: debugSelectedBand
            )
            #endif
        }
        let storage = defaults ?? .standard
        let writes = ArtworkSettingsKey.bool(.syncEnabled, default: true, in: storage)
        let disk = ArtworkDiskStore(rootDirectory: diskRoot, writesEnabled: writes)
        let root = disk.syncRootDirectory
        return FestivalSession(
            factory: { client },
            artwork: ArtworkCache(
                transport: artworkTransport, bulkTransport: artworkTransport,
                diskStore: disk, networkGate: .shared, writesEnabled: writes
            ),
            syncStateStore: SyncStateStore(rootDirectory: root, writesEnabled: writes),
            songsStore: SongsSyncStore(rootDirectory: root.appendingPathComponent("Songs/v1", isDirectory: true)),
            selectionStorage: anonymous ? nil : storage, artworkSettingsStorage: storage,
            debugSelectedPlayer: debugSelectedPlayer, debugSelectedBand: debugSelectedBand,
            liveConnection: connection
        )
    }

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
