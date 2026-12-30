#if os(macOS)
import Foundation
import Observation
import FestivalAppSupport
import FestivalCore

// MARK: - App model

/// Process-wide state of the macOS app: the one keyless ``FestivalSession`` and the
/// primary window's ``MacNavigationModel``, shared by the window, the Settings window
/// and the menu bar commands.
@MainActor @Observable
public final class MacAppModel {
    /// Shared session (selected player, caches, first-run coordinator).
    let session: FestivalSession
    /// Primary window navigation.
    let navigation: MacNavigationModel
    /// Pull-to-refresh actions of the pages on screen (shared ⌘R mechanism).
    let refreshRegistry = RefreshCommandRegistry()
    /// Whether the main window is full screen (View › Enter/Exit Full Screen title).
    var isFullScreen = false
    /// Whether any part of the main window can be seen; continuous decoration pauses
    /// while it cannot (`AnimationActivity`).
    var isWindowVisible = true

    /// View › Refresh (⌘R): the frontmost page's own refresh when it has one, else
    /// rebuild the detail column so its pages read again.
    func refresh() {
        if refreshRegistry.canRefresh {
            Task { await refreshRegistry.refresh() }
        } else {
            navigation.refresh()
        }
    }

    /// Create the app model from the launch environment (Debug deep links honoured).
    public convenience init() {
        _ = ArtworkNetworkStatus.shared
        FestivalLaunchResets.applyIfRequested()
        FestivalLaunchResets.primePagePreferences()
        Task.detached(priority: .utility) {
            AppStorageHygiene.sweepAtLaunch()
        }
        var selectionStorage: UserDefaults? = .standard
        var debugPlayer: SelectedPlayerIdentity?
        var debugBand: SelectedBandIdentity?
        var initial: MacDestination?
        var initialRoute: AppRoute?
        #if DEBUG
        let debug = DebugLaunchRoute(environment: ProcessInfo.processInfo.environment)
        initial = debug.section.flatMap(MacSidebarPolicy.destination(for:))
        if let route = debug.route {
            if let destination = MacSidebarPolicy.destination(for: route) {
                initial = destination
            } else {
                initialRoute = route
            }
        }
        debugPlayer = debug.debugSelectedPlayer()
        debugBand = debug.debugSelectedBand()
        if debug.anonymous { selectionStorage = nil }
        #endif
        let environment = ProcessInfo.processInfo.environment
        let baseURL = (try? FestivalClientFactory.baseURL(environment: environment))
            ?? URL(string: "https://festivalscoretracker.com")!
        let syncWritesEnabled = ArtworkSettingsKey.bool(.syncEnabled, default: true)
        let diskStore = ArtworkDiskStore(
            rootDirectory: ArtworkDiskStore.defaultRoot(
                for: baseURL, environment: environment
            ),
            writesEnabled: syncWritesEnabled
        )
        let stateStore = SyncStateStore(
            rootDirectory: diskStore.syncRootDirectory,
            writesEnabled: syncWritesEnabled
        )
        let songsStore = SongsSyncStore(
            rootDirectory: diskStore.syncRootDirectory
                .appendingPathComponent("Songs", isDirectory: true)
                .appendingPathComponent("v1", isDirectory: true)
        )
        let session = FestivalSession(
            factory: { try FestivalClientFactory.makeClient(environment: ProcessInfo.processInfo.environment) },
            artwork: ArtworkCache(
                diskStore: diskStore,
                networkGate: .shared,
                writesEnabled: syncWritesEnabled
            ),
            syncStateStore: stateStore,
            songsStore: songsStore,
            selectionStorage: selectionStorage, debugSelectedPlayer: debugPlayer,
            debugSelectedBand: debugBand,
            liveConnection: PublicationLiveConnection.isEnabled() ? PublicationLiveConnection() : nil
        )
        session.startSongsSync()
        session.startSavedScoresRead()
        session.startShopSync()
        session.startArtworkSync()
        session.startOfflineSync()
        self.init(
            session: session, storage: initial == nil ? .standard : nil,
            initial: initial, initialRoute: initialRoute
        )
        #if DEBUG
        if debug.opensProfileSheet { navigation.profilePresented = true }
        #endif
    }

    /// Create the app model around an existing session (hosted tests).
    ///
    /// - Parameters:
    ///   - session: Shared session.
    ///   - storage: Where the sidebar selection persists; nil keeps it in memory.
    ///   - initial: Initial destination override.
    ///   - initialRoute: A route pushed on the initial destination.
    init(
        session: FestivalSession, storage: UserDefaults?, initial: MacDestination? = nil,
        initialRoute: AppRoute? = nil
    ) {
        self.session = session
        let hideShop = UserDefaults.standard.bool(forKey: "fst.settings.hideShop")
        let visible = MacSidebarPolicy.destinations(
            hasPlayer: session.selectedPlayer != nil, hideShop: hideShop
        )
        navigation = MacNavigationModel(storage: storage, initial: initial, visible: visible)
        if let initialRoute { navigation.push(initialRoute) }
    }
}
#endif
