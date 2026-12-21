#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Song Detail routes

/// The native Mac Song Detail and its full-window Paths viewer.
@MainActor
enum AKSongDetailRoutes {
    /// - Parameters:
    ///   - route: A route from Songs or a song preview.
    ///   - context: The one shared session and shell.
    /// - Returns: The page owned by this lane, or nil for other routes.
    static func make(_ route: AppRoute, context: AKContext) -> NSViewController? {
        guard case let .songDetail(song) = route else { return nil }
        let page = AKSongDetailPage(song: song, context: context)
        page.route = route
        return page
    }

    /// Opens the song's validated path instruments, starting at Expert and the saved default.
    /// - Parameters:
    ///   - song: The catalogue song.
    ///   - context: The parent feature's context.
    /// - Returns: The viewer, or nil when no visible instrument supports paths.
    static func paths(song: Song, context: AKContext) -> NSViewController? {
        let instruments = SongDetailPlan.pathInstruments(visible: context.visibleInstruments)
        guard let first = instruments.first else { return nil }
        let preference = PathDisplayMode(rawValue: context.model.preferences.string(forKey: "fst.settings.pathDefaultView") ?? "") ?? .image
        return AKSongPathsController(
            song: song, context: context.with(surface: .sheet), instruments: instruments,
            first: first, defaultDisplay: preference,
            warnAboutKaraoke: context.visibleInstruments.contains(.karaoke)
        )
    }
}
#endif
