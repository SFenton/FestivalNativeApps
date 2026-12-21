import Foundation
import FestivalCore

// MARK: - Player profile dual-source region

/// Player profile's (and Statistics') bottom region on the iPhone Duo inner display in
/// portrait: the viewed player's graphs as swipeable cards, while the overview and
/// per-instrument stats stay on top (`.agents/design/apple/duo.md`, "Dual-source
/// half-fold layouts"). `PlayerProfileContent` omits its inline graphs while split.
///
/// Cards, per Settings-visible instrument the player has played: Rank History (the
/// pure `GET /api/rankings/{instrument}/{accountId}/history` read), then Percentiles
/// (from the already-loaded profile) when any score has a placement.
enum PlayerChartsCarousel {

    /// One graph card.
    enum Card: Identifiable, Equatable {
        case rankHistory(Instrument)
        case percentiles(Instrument, [PlayerPercentileBucket])

        var id: String {
            switch self {
            case let .rankHistory(instrument): "rank:\(instrument.rawValue)"
            case let .percentiles(instrument, _): "percentiles:\(instrument.rawValue)"
            }
        }
    }

    /// Cards in order: each played instrument's rank history, then its percentiles.
    ///
    /// - Parameters:
    ///   - instruments: Settings-visible charts, in display order.
    ///   - songsPlayed: Songs played per instrument.
    ///   - buckets: Percentile buckets per instrument.
    /// - Returns: Carousel cards; instruments with no plays contribute none.
    nonisolated static func cards(
        instruments: [Instrument], songsPlayed: (Instrument) -> Int,
        buckets: (Instrument) -> [PlayerPercentileBucket]
    ) -> [Card] {
        instruments.filter { songsPlayed($0) > 0 }.flatMap { instrument -> [Card] in
            let percentile = buckets(instrument)
            return [.rankHistory(instrument)] + (percentile.isEmpty ? [] : [.percentiles(instrument, percentile)])
        }
    }

}
