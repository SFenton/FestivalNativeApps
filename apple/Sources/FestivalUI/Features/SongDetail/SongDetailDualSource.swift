import Foundation
import FestivalCore
import FestivalDesign

// MARK: - Song Detail dual-source region

/// Song Detail's bottom region on the iPhone Duo inner display in portrait: the
/// selected player's score history for this song, one chart card per instrument they
/// have a score on (`.agents/design/apple/duo.md`, "Dual-source half-fold layouts").
///
/// Reads only the allowlisted score-history endpoint (`FestivalSession.playerHistory`,
/// see `.agents/platforms/service-safety.md`), lazily per card, and never player stats.
/// Each card's "View All" (the shared `SectionViewAllLink`) opens the full Player History page for that chart.
enum SongHistoryCarouselPane {

    /// Visible charts with a selected-player score on this song, in display order.
    ///
    /// - Parameters:
    ///   - visible: Settings-visible charts.
    ///   - scored: Instruments the selected player has a score on.
    /// - Returns: Instruments to show a history card for.
    nonisolated static func instruments(visible: [Instrument], scored: Set<Instrument>) -> [Instrument] {
        visible.filter(scored.contains)
    }

}
