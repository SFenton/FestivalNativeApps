import Foundation
import FestivalDesign

// MARK: - ScoreSeasonPill

/// The season a score was achieved in, as a compact pill before the score (web
/// `SeasonPill`, `components/songs/metadata/SeasonPill.tsx`): "S9" in secondary text on
/// a subtle chip with a 2 pt subtle border; the current season inverts its colours.
/// At accessibility text sizes it drops the fixed frame and spells out "Season 9" so
/// it wraps instead of clipping (HIG Layout: accommodate Dynamic Type).
///
/// Rows decide whether to show it with `ScoreRowSeasonPolicy` (issue #32).
enum ScoreSeasonPill {

    /// VoiceOver text for a season pill.
    ///
    /// - Parameters:
    ///   - season: Season number.
    ///   - current: Whether it is the current season.
    /// - Returns: "Season 9" or "Current season 9".
    static func spokenLabel(season: Int, current: Bool) -> String {
        current ? "Current season \(season)" : "Season \(season)"
    }
}
