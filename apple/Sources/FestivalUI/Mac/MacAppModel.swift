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
    /// Live Settings domain, independent of sidebar restoration and profile storage.
    let preferences: UserDefaults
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
        let environment = ProcessInfo.processInfo.environment
        #if !FST_PERF_MAC_DRIVER
        _ = ArtworkNetworkStatus.shared
        FestivalLaunchResets.applyIfRequested()
        FestivalLaunchResets.primePagePreferences()
        Task.detached(priority: .utility) {
            AppStorageHygiene.sweepAtLaunch()
        }
        #endif
        var anonymous = false
        var debugPlayer: SelectedPlayerIdentity?
        var debugBand: SelectedBandIdentity?
        var initial: MacDestination?
        var initialRoute: AppRoute?
        #if DEBUG
        let debug = DebugLaunchRoute(environment: environment)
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
        anonymous = debug.anonymous
        #endif
        let session = FestivalLaunch.makeSession(
            environment: environment, anonymous: anonymous,
            debugSelectedPlayer: debugPlayer, debugSelectedBand: debugBand
        )
        session.startSongsSync()
        session.startArtworkSync()
        self.init(
            session: session, storage: initial == nil ? .standard : nil, preferences: .standard,
            initial: initial, initialRoute: initialRoute
        )
        #if DEBUG
        if debug.opensProfileSheet { navigation.profilePresented = true }
        #endif
    }

    /// Create the app model around an existing session.
    ///
    /// - Parameters:
    ///   - session: Shared session.
    ///   - storage: Where the sidebar selection persists; nil keeps it in memory.
    ///   - preferences: Settings shared by the shell and its pages.
    ///   - initial: Initial destination override.
    ///   - initialRoute: A route pushed on the initial destination.
    init(
        session: FestivalSession, storage: UserDefaults?, preferences: UserDefaults, initial: MacDestination? = nil,
        initialRoute: AppRoute? = nil
    ) {
        self.session = session
        self.preferences = preferences
        let hideShop = preferences.bool(forKey: "fst.settings.hideShop")
        let visible = MacSidebarPolicy.destinations(
            hasPlayer: session.selectedPlayer != nil, hideShop: hideShop
        )
        navigation = MacNavigationModel(storage: storage, initial: initial, visible: visible)
        if let initialRoute { navigation.push(initialRoute) }
    }
}
#endif
