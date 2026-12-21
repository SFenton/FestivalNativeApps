import Foundation
import Foundation
import FestivalAppSupport
import FestivalCore
import FestivalDesign

enum SongScorePreview {
    enum LoadState {
        case loading
        case loaded(LeaderboardPayload)
        case failed(String)
    }
}

// MARK: - Spotlight policy

/// Which preview rows belong to the selected player (web `InstrumentCard` spotlight).
enum SongPreviewSpotlightPolicy {
    /// Whether a top-ten row is the selected player's (case-insensitive account match).
    ///
    /// - Parameters:
    ///   - entry: Preview row.
    ///   - selected: Current selected player, if any.
    /// - Returns: True for the selected player's own row.
    static func isSelected(_ entry: LeaderboardEntry, selected: SelectedPlayerIdentity?) -> Bool {
        guard let selected else { return false }
        return entry.accountId.caseInsensitiveCompare(selected.accountId) == .orderedSame
    }

    /// Where tapping a preview row goes, mirroring the web `InstrumentCard` links:
    /// a top-ten row opens that player's profile (the selected player's own row opens
    /// Statistics, like `getPlayerRoute`); the selected player's footer row opens the
    /// full chart at the page that contains their rank with their row brought into
    /// view (web `navToPlayer`). The band previews follow the same rule
    /// (``SelectedRowAction``, issue #307).
    ///
    /// - Parameters:
    ///   - entry: Tapped preview row.
    ///   - selected: Current selected player, if any.
    ///   - song: Song whose chart is previewed.
    ///   - instrument: Previewed chart.
    ///   - isFooter: The row is the selected player's footer after the top ten.
    /// - Returns: The route to push, or nil for an anonymous row with no account.
    static func route(
        for entry: LeaderboardEntry, selected: SelectedPlayerIdentity?,
        song: Song, instrument: Instrument, isFooter: Bool
    ) -> AppRoute? {
        guard !entry.accountId.isEmpty else { return nil }
        if isFooter, case let .jump(page) = SelectedRowAction.preview(
            rank: entry.rank, isAppended: true, pageSize: 25
        ) {
            return .songLeaderboard(song, instrument, page, focusSelected: true)
        }
        if isFooter || isSelected(entry, selected: selected) { return .statistics }
        return .player(accountId: entry.accountId, displayName: entry.displayName)
    }

    /// Spoken hint naming where a preview row's button goes.
    ///
    /// - Parameter route: Route from ``route(for:selected:song:instrument:isFooter:)``.
    /// - Returns: A short VoiceOver hint.
    static func hint(for route: AppRoute) -> String {
        switch route {
        case .statistics: "Opens your statistics"
        case .songLeaderboard: "Jumps to your position in the full leaderboard"
        default: "Opens player profile"
        }
    }

    /// The selected player's own row to append after the top ten, when they have a
    /// ranked score on this chart that the top ten does not already show.
    ///
    /// - Parameters:
    ///   - selected: Current selected player, if any.
    ///   - score: Their score on this song/instrument from the loaded score index.
    ///   - displayed: Top-ten rows already shown.
    /// - Returns: A synthesized row, or nil.
    static func footerEntry(
        selected: SelectedPlayerIdentity?, score: PlayerScore?, displayed: [LeaderboardEntry]
    ) -> LeaderboardEntry? {
        guard let selected, let score, let rank = score.rank, score.score > 0,
              !displayed.contains(where: { isSelected($0, selected: selected) }) else {
            return nil
        }
        return LeaderboardEntry(
            accountId: selected.accountId, displayName: selected.displayName,
            score: score.score, rank: rank, localRank: nil,
            accuracy: score.accuracy, isFullCombo: score.isFullCombo,
            stars: score.stars, season: score.season, difficulty: score.difficulty
        )
    }
}
