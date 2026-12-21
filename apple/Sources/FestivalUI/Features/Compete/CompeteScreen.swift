import Foundation
import FestivalAppSupport
import FestivalCore

// MARK: - Preview spotlight route

/// Where the selected player's own row under a Compete leaderboard preview goes: the
/// owner-approved Compete variant of leaderboard-row R7 (#370). Like Song Detail's
/// appended row, it opens the instrument's full rankings for the card's metric on the
/// page containing the rank, which then reveals the highlighted row (web `navToPlayer`),
/// instead of the profile the web `CompetePage` links it to. A row with no usable rank
/// opens Statistics, as the full board's pinned footer does.
enum CompetePreviewSpotlight {
    /// Compete's previews rank by total score (web `CompetePage`).
    static let metric = RankingMetric.totalscore

    /// The row's selected-row action.
    ///
    /// - Parameter entry: The player's row, shown apart from the top five.
    /// - Returns: ``SelectedRowAction/jump(page:)`` to their full-board page, or
    ///   ``SelectedRowAction/openProfile`` without a usable rank.
    static func action(for entry: AccountRankingEntry) -> SelectedRowAction {
        SelectedRowAction.preview(
            rank: entry.rank(for: metric), isAppended: true, pageSize: FullRankingsScreen.pageSize
        )
    }

    /// The route the row opens.
    ///
    /// - Parameters:
    ///   - entry: The player's row, shown apart from the top five.
    ///   - instrument: The preview's instrument.
    /// - Returns: Full Rankings on the player's page with their row revealed, or
    ///   Statistics without a usable rank.
    static func route(for entry: AccountRankingEntry, instrument: Instrument) -> AppRoute {
        route(for: entry, scope: .instrument(instrument))
    }

    /// The route the row opens on an instrument's or a combo's preview (#602).
    ///
    /// - Parameters:
    ///   - entry: The player's row, shown apart from the top five.
    ///   - scope: The preview's instrument or combo.
    /// - Returns: The full board (the combo's for a combo) on the player's page with their
    ///   row revealed, or Statistics without a usable rank.
    static func route(for entry: AccountRankingEntry, scope: RankingScope) -> AppRoute {
        switch (action(for: entry), scope) {
        case let (.jump(page), .instrument(instrument)):
            .fullRankings(instrument: instrument, rankBy: metric.rawValue, page: page, focusSelected: true)
        case let (.jump(page), .combo(combo)):
            .fullComboRankings(combo: combo, rankBy: metric.rawValue, page: page, focusSelected: true)
        case (.openProfile, _):
            .statistics
        }
    }
}
