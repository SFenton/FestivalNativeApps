import Foundation
import FestivalCore

// MARK: - Routes

/// Every pushable destination in the app, mirroring the web app's `Routes` table
/// (`FortniteFestivalWeb/src/routes.ts`).
///
/// The UIKit and macOS route factories each map these values to their own screens.
/// Feature pages ask the active renderer to navigate instead of constructing a destination.
///
/// Ownership: adding a case is an orchestrator (foundation) change. Feature lanes
/// fill in the screen behind an existing case inside their own `Features/<Feature>/` folder.
package enum AppRoute: Hashable {
    // MARK: Songs
    /// `/songs/:songId`
    case songDetail(Song)
    /// `/songs/:songId/:instrument` (1-based page). `focusSelected` is the web's
    /// `navToPlayer`: bring the selected player's row on that page into view (issue #307).
    case songLeaderboard(Song, Instrument, Int, focusSelected: Bool = false)
    /// `/songs/:songId/bands/:bandType` (1-based page). `focus` is the band row to
    /// highlight and bring into view, like `navToPlayer` for a band (issue #307).
    case songBandLeaderboard(Song, bandType: String, page: Int = 1, focus: SongBandRowFocus? = nil)
    /// `/songs/:songId/:instrument/history`: the separate, sortable Player History page
    /// (``PlayerHistoryScreen``), opened by Song Detail's View All Scores, notifications
    /// and deep links (view-all-cta R8).
    case playerHistory(Song, Instrument)

    // MARK: Players and bands
    /// `/player/:accountId`
    case player(accountId: String, displayName: String?)
    /// `/bands/player/:accountId?group=`: `group` is the band size the list opens on
    /// (the profile's per-group View All, issue #312).
    case playerBands(accountId: String, displayName: String?, group: PlayerBandGroup = .all)
    /// `/bands`
    case bands
    /// `/bands/:bandId`.
    ///
    /// `bandType`/`teamKey` are additive: a rankings, player-bands or
    /// song-band-leaderboard row already knows both and passes them along so Band
    /// Detail can call the safe `GET /api/rankings/bands/{bandType}?teamKey=` board.
    /// A bare `bandId` (its one-way hash) cannot be resolved to either without the
    /// side-effecting `/api/bands/{bandId}` endpoint — see `Bands.swift`'s
    /// `BandDetail` documentation — so a link carrying only `bandId` (e.g. a debug
    /// deep link) shows an explicit "open from a band list" state instead.
    case band(bandId: String, name: String?, bandType: String? = nil, teamKey: String? = nil)

    // MARK: Competitive
    /// `/leaderboards` when pushed rather than shown as a tab (e.g. from Compete).
    case leaderboards
    /// `/leaderboards/all?instrument=&rankBy=[&page=&navToPlayer=true]` (1-based page).
    /// `focusSelected` is the web's `navToPlayer`: bring the selected player's row on
    /// that page into view, as a Compete preview's "your rank" row asks (issue #370).
    case fullRankings(instrument: Instrument, rankBy: String, page: Int = 1, focusSelected: Bool = false)
    /// `/leaderboards/all?combo=&rankBy=[&page=&navToPlayer=true]` (web
    /// `Routes.fullComboRankings`): a within-group combo's full board, opened by a Compete
    /// combo card's View Full Leaderboard or its "your rank" row (issue #602).
    case fullComboRankings(combo: RankingCombo, rankBy: String, page: Int = 1, focusSelected: Bool = false)
    /// `/leaderboards/bands/:bandType?rankBy=&page=` (1-based page). Band Detail's rank
    /// tiles open the board at their metric and the band's page (web `Routes.bandRankings`).
    /// A nil `rankBy` opens at the saved Leaderboards Rank By (page-preferences R7).
    case bandRankings(bandType: String, rankBy: String? = nil, page: Int = 1)
    /// `/rivals`
    case rivals
    /// `/rivals/all?category=&mode=&rankBy=`. `scope` carries the same
    /// information the web's independent query parameters do, typed and
    /// `Hashable` rather than encoded into one string (see `RivalScope`).
    case allRivals(scope: RivalScope)
    /// `/rivals/:rivalId`. `scope` is the combo/leaderboard/instrument context that
    /// produced the tapped row, or `nil` when reached without one (deep link,
    /// restored state); the destination screen then merges every Settings-visible
    /// instrument instead of failing.
    case rivalDetail(rivalId: String, name: String?, scope: RivalScope?)
    /// `/rivals/:rivalId/rivalry?mode=`. `scope` is forwarded unchanged from the
    /// `.rivalDetail` push that reached it.
    case rivalry(rivalId: String, mode: String, name: String?, scope: RivalScope?)

    // MARK: Profile hubs (tabs on phone, pushable elsewhere)
    /// `/statistics`
    case statistics
    /// `/suggestions`
    case suggestions
    /// `/compete`
    case compete

    // MARK: Misc
    /// `/shop`
    case shop
    /// `/settings/licenses`
    case licenses
    /// One Settings group opened on the right of the list/detail Settings (iPad, unfolded
    /// iPhone Duo in landscape; issue #371). iPhone and portrait keep the single page.
    case settingsTopic(SettingsTopic)
}
