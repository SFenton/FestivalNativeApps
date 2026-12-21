import CoreGraphics
import FestivalCore
import FestivalDesign

// MARK: - PlayerHistoryScreen

/// `/songs/:songId/:instrument/history`: every tracked score of the selected player on
/// one song and instrument, sortable. Native port of the web `PlayerHistoryPage`
/// (`FortniteFestivalWeb/src/pages/leaderboard/player/PlayerHistoryPage.tsx`).
///
/// Song Detail's Score History card previews the best five scores and its View All
/// Scores button opens this page (issue #324): pushed on iPhone, in the trailing pane
/// where Song Detail splits. Notifications and deep links open it too.
///
/// Like the song leaderboards it starts with the shared ``SongHeaderRow`` (song-header
/// R1), which hands off to the bar title once it scrolls under the bar. Rows reuse
/// Song Detail's ``ScoreHistoryListRow``; the best score is purple wherever the sort
/// puts it. Sort is a page tool (floating above the iPhone tab bar, the toolbar elsewhere) that
/// opens ``PlayerHistorySortSheet`` (a popover on the Mac, like Songs).
///
/// Reads only the allowlisted keyless song-history read (web
/// `playerHistoryQueryOptions(accountId, songId)`), filtered to the instrument.
enum PlayerHistoryScreen {

    /// Scroll target at the top of the page (the song header).
    private static let topAnchor = "fst.history.top"
    /// Space above the song header, as on the song leaderboards.
    nonisolated private static let headerTopInset: CGFloat = 20
    /// Vertical space on each side of an individual score card.
    nonisolated static let rowVerticalInset: CGFloat = 3

    enum LoadState {
        case loading
        case loaded(PlayerHistoryPayload)
        case failed(ServiceIssue)
    }
}

/// Sort state compared as one value, so a mode or direction change scrolls to the top once.
struct PlayerHistorySortKey: Equatable {
    let mode: PlayerScoreSortMode
    let ascending: Bool
}
