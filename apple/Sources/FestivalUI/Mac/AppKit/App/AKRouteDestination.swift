#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Exhaustive route factory

/// The sole feature dispatch table. An absent downstream implementation is an error, not a placeholder.
@MainActor
enum AKRouteDestination {
    /// - Parameters:
    ///   - route: The route to open.
    ///   - context: The owning section's context.
    /// - Returns: The feature's native controller.
    static func make(_ route: AppRoute, context: AKContext) -> NSViewController {
        let result: NSViewController?
        switch route {
        case .songDetail: result = AKSongDetailRoutes.make(route, context: context)
        case .shop: result = AKSongsRoutes.make(route, context: context)
        case .songLeaderboard, .songBandLeaderboard, .playerHistory, .leaderboards,
             .fullRankings, .fullComboRankings, .bandRankings:
            result = AKLeaderboardsRoutes.make(route, context: context)
        case .player, .playerBands, .bands, .band, .statistics:
            result = AKProfileRoutes.make(route, context: context)
        case .rivals, .allRivals, .rivalDetail, .rivalry, .compete, .suggestions:
            result = AKRivalsRoutes.make(route, context: context)
        case .licenses, .settingsTopic: result = AKSettingsRoutes.make(route, context: context)
        }
        guard let result else { preconditionFailure("No native Mac feature owns \(route)") }
        if let page = result as? AKPageController { page.route = route }
        return result
    }

    /// - Parameters:
    ///   - section: The root section.
    ///   - context: The root context.
    /// - Returns: The feature's native root controller.
    static func root(for section: FestivalSection, context: AKContext) -> NSViewController {
        let result: NSViewController?
        switch section {
        case .songs, .shop: result = AKSongsRoutes.root(for: section, context: context)
        case .leaderboards: result = AKLeaderboardsRoutes.root(for: section, context: context)
        case .statistics: result = AKProfileRoutes.root(for: section, context: context)
        case .suggestions, .compete, .rivals: result = AKRivalsRoutes.root(for: section, context: context)
        case .settings: result = AKSettingsRoutes.root(for: section, context: context)
        }
        guard let result else { preconditionFailure("No native Mac feature owns \(section)") }
        return result
    }

    /// - Parameter route: The route to name.
    /// - Returns: The short native title.
    static func title(for route: AppRoute) -> String {
        switch route {
        case let .songDetail(song): song.title
        case .songLeaderboard: "Leaderboard"
        case .songBandLeaderboard: "Band Leaderboard"
        case .playerHistory: "Score History"
        case let .player(_, name): name ?? "Player"
        case .playerBands, .bands: "Bands"
        case let .band(_, name, _, _): name ?? "Band"
        case .leaderboards: "Leaderboards"
        case .fullRankings, .fullComboRankings: "Rankings"
        case .bandRankings: "Band Rankings"
        case .rivals: "Rivals"
        case .allRivals: "All Rivals"
        case let .rivalDetail(_, name, _): name ?? "Rival"
        case .rivalry: "Rivalry"
        case .statistics: "Statistics"
        case .suggestions: "Suggestions"
        case .compete: "Compete"
        case .shop: "Item Shop"
        case .licenses: "Licenses"
        case .settingsTopic: "Settings"
        }
    }

    /// - Parameters:
    ///   - route: The route whose data may be account-scoped.
    ///   - session: The session that supplies account-scoped data.
    /// - Returns: An identity that changes when the account changes.
    static func identityKey(for route: AppRoute, session: FestivalSession) -> AnyHashable? {
        switch route {
        case let .player(id, _), let .playerBands(id, _, _): id
        case let .band(id, _, _, _): id
        case let .rivalDetail(id, _, _), let .rivalry(id, _, _, _):
            [session.selectedPlayer?.accountId ?? "", id]
        case .rivals, .allRivals, .compete, .statistics, .suggestions:
            session.selectedPlayer?.accountId
        default: nil
        }
    }
}
#endif
