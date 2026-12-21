import CoreGraphics
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - SongScoreHistorySection

/// The selected player's score history **on the song page** (operator batch 6.39), the
/// native port of the web `ScoreHistoryChart` in its `GraphCard`
/// (`pages/songinfo/components/chart/ScoreHistoryChart.tsx`):
///
/// - a required `InstrumentSelector` (graph look) over the instruments with history,
///   shown even for one instrument (web `showSingleInstrumentSelector`);
/// - a combined chart: accuracy bars on a trailing 0–100% axis (web `accuracyColor`,
///   gold for a 100% full combo) and the score line on the leading axis, paged like the
///   Rank History chart; tapping a bar shows that score's detail row;
/// - the best five scores as entries under the graph in the same group card (like the
///   Rivals cards, issue #381), the best one highlighted and bold;
/// - "View All Scores" (more than five, web `GraphCard` `viewAllLabel`) opens the
///   separate, sortable Score History page (``PlayerHistoryScreen``, issue #324):
///   pushed on iPhone, in the trailing pane where Song Detail splits.
enum SongScoreHistorySection {

    /// Section identifier and scroll target (Quick Links).
    static let anchor = "fst.song-detail.history"
}

// MARK: - Chart

/// Accuracy bars and the score line for one instrument, one page at a time.
private enum ScoreHistoryChart {
    struct Point: Identifiable, Equatable {
        /// Series index: the x value, so paging slides the window without moving points.
        let id: Int
        let label: String
        let score: Double
        let accuracy: Double
        let gold: Bool
        let entry: ScoreHistoryEntry
    }

    /// Web `accuracyColor`: red (220,40,40) → green (46,204,113) over 0–100%.
    static func accuracyColor(_ percent: Double) -> BrandColor {
        let rgb = SongScoreHistoryChartMath.accuracyRGB(percent)
        return BrandColor(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    /// Web `dateLabel`: `M/D/YY` in local time.
    static func dateLabel(_ entry: ScoreHistoryEntry) -> String {
        SongScoreHistoryChartMath.dateLabel(entry)
    }
}
