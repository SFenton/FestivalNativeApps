#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Route ownership

/// The native Mac rankings family, sharing data and navigation policies with the other renderers.
@MainActor
enum AKLeaderboardsRoutes {
    /// - Parameters:
    ///   - route: The requested route.
    ///   - context: The owning section's context.
    /// - Returns: The native feature controller, or nil for another lane.
    static func make(_ route: AppRoute, context: AKContext) -> NSViewController? {
        switch route {
        case .leaderboards:
            AKLeaderboardsViewController(context: context)
        case let .fullRankings(instrument, metric, page, focus):
            AKFullRankingsViewController(context: context, instrument: instrument, metric: metric, page: page, focus: focus)
        case let .fullComboRankings(combo, metric, page, focus):
            AKFullRankingsViewController(context: context, combo: combo, metric: metric, page: page, focus: focus)
        case let .bandRankings(type, metric, page):
            AKBandRankingsViewController(context: context, type: type, metric: metric, page: page)
        case let .songLeaderboard(song, instrument, page, focus):
            AKSongLeaderboardViewController(context: context, song: song, instrument: instrument, page: page, focus: focus)
        case let .songBandLeaderboard(song, type, page, focus):
            AKSongBandLeaderboardViewController(context: context, song: song, type: type, page: page, focus: focus)
        case let .playerHistory(song, instrument):
            AKPlayerHistoryViewController(context: context, song: song, instrument: instrument)
        default:
            nil
        }
    }

    /// - Parameters:
    ///   - section: The root section.
    ///   - context: The root's shared context.
    /// - Returns: The Leaderboards root only.
    static func root(for section: FestivalSection, context: AKContext) -> NSViewController? {
        section == .leaderboards ? AKLeaderboardsViewController(context: context) : nil
    }
}
#endif
