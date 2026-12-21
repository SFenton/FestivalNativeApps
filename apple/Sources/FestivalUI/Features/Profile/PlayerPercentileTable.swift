import Foundation
import FestivalCore

/// One semantic percentile row: a stable value plus the link currently allowed by the page.
struct PlayerPercentileRowState: Equatable {
    let bucket: PlayerPercentileBucket
    let link: PlayerStatLink?
}

/// Builds the semantic rows shared by the native percentile tables.
enum PlayerPercentileTableRows {
    /// Resolves every bucket through the page's current link rule.
    ///
    /// - Parameters:
    ///   - buckets: Non-empty percentile bands, best first.
    ///   - instrument: The chart whose Songs preset the rows open.
    ///   - linkFilter: The page's selection, identity and navigation gate.
    /// - Returns: Rows in table order, suitable for equality-based diffing.
    static func resolve(
        buckets: [PlayerPercentileBucket], instrument: Instrument,
        linkFilter: (PlayerStatLink?) -> PlayerStatLink?
    ) -> [PlayerPercentileRowState] {
        buckets.map { bucket in
            PlayerPercentileRowState(
                bucket: bucket,
                link: linkFilter(PlayerStatLinks.percentileBucket(
                    instrument, percentile: bucket.topPercent
                ))
            )
        }
    }
}

// MARK: - PlayerPercentileTableCard

/// One instrument's percentile table, its own card after the stat cards (web
/// `PlayerPercentileHeader`/`PlayerPercentileRow`, `InstrumentStatsSection.tsx`): a
/// "Percentile | Songs" header, then one row per non-empty "Top N%" band.
///
/// Each row opens Songs filtered to that band on this instrument (web
/// `instPercentileBucketUpdater`, ``SongsFilterPreset/percentileBucket(_:percentile:)``);
/// a viewed player is selected first, like every other stat link. While a Songs link
/// cannot be followed (selection paused, no root navigator) the rows are plain.
enum PlayerPercentileTableCard {

    /// "Top N%", the web's `PercentilePill` text.
    ///
    /// - Parameter bucket: One non-empty band.
    /// - Returns: Row and VoiceOver label.
    nonisolated static func label(_ bucket: PlayerPercentileBucket) -> String {
        "Top \(bucket.topPercent)%"
    }
}
