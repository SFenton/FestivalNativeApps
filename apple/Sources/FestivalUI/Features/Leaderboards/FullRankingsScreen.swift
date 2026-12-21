import CoreGraphics
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - FullRankingsScreen

/// `/leaderboards/all` — paginated global rankings for one instrument and metric
/// (`FortniteFestivalWeb/src/pages/leaderboards/FullRankingsPage.tsx`).
///
/// With a combo (`/leaderboards/all?combo=`, issue #602) it ranks a within-group combo
/// instead, as the web page does: its title draws the combo's instruments, there is no
/// instrument picker (Rank By stays), and the rows are the combo board's, drawn by the one
/// ranking row (``AccountRankingEntry/init(combo:metric:)``).
enum FullRankingsScreen {

    /// Coordinate space shared by the rows' fade mask and the pinned chrome.
    nonisolated private static let pageSpace = "fst.full-rankings.page"
    /// Space between two rows, and between the last row and the pinned chrome.
    nonisolated private static let rowGap: CGFloat = 6
    /// Rows per page (web `FullRankingsPage` `PAGE_SIZE`); a link that opens the board
    /// on the selected player's page counts pages with it.
    nonisolated static let pageSize = 25

    /// The page title for a chart, e.g. "Lead Rankings": the navigation title (back
    /// menu, window title, VoiceOver) and the text beside the instrument icon.
    ///
    /// - Parameter instrument: Chart being ranked.
    /// - Returns: The localized-format title.
    static func title(for instrument: Instrument) -> String {
        "\(instrument.label) Rankings"
    }

    /// The page title for a combo, e.g. "Lead + Bass Rankings" (web `FullRankingsPage`
    /// `comboScopeLabel` + `rankings.title`).
    ///
    /// - Parameter combo: Combo being ranked.
    /// - Returns: The localized-format title.
    static func title(for combo: RankingCombo) -> String {
        "\(combo.label) Rankings"
    }

    /// Whether a spotlight placement draws a row in the pinned footer.
    ///
    /// - Parameter placement: The selected player's placement, nil without one.
    /// - Returns: True for the pending, unranked and player footer rows.
    private static func showsFooter(_ placement: RankingSpotlightPlacement?) -> Bool {
        switch placement {
        case .pending, .unranked, .footer: return true
        case .some(.none), .inline, nil: return false
        }
    }
}
