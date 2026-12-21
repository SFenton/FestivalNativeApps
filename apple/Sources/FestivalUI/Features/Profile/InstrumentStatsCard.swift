import Foundation
import FestivalCore

// MARK: - InstrumentStatsCard

/// One played instrument's stat cards: the profile's tiles plus three global-rank
/// tiles (Global Rank, Total Score, Percentile) from the pure rankings-board read
/// `GET /api/rankings/{instrument}/{accountId}` (never player-stats; see
/// `.agents/pages/player-profile/ios.md`). Each tile is its own card (web `StatBox`);
/// there is no card around the grid.
///
/// The page normally reads the ranking before it shows anything (`preloaded`, web
/// `PlayerPage` waits for its ranking queries), so the tiles open final. Without a
/// preload, or on Retry, the rank tiles are redacted placeholders while the read is in
/// flight, so its arrival changes values, not the grid's height.
enum InstrumentStatsCard {

    /// The ranking read's states (also the page's preload result).
    enum Phase {
        case loading
        case unranked
        case available(PlayerInstrumentRanking)
        case failed(String)

        /// Whether the read finished (a failure retries on the next appearance).
        var isFinished: Bool {
            switch self {
            case .unranked, .available: true
            case .loading, .failed: false
            }
        }
    }

}
