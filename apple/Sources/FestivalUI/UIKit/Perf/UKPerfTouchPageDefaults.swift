#if FST_PERF_TOUCH_DRIVER
import FestivalCore

/// Stable inputs for public, keyless in-app perf pages.
enum UKPerfTouchPageDefaults {
    static let searchQuery = "the"

    /// Selects the same lead-chartable catalogue song regardless of response ordering.
    ///
    /// - Parameter songs: The current public catalogue.
    /// - Returns: The song with the lowest identifier and a Lead chart, if one exists.
    static func catalogueSong(in songs: [Song]) -> Song? {
        songs.lazy.filter { $0.supports(.lead) }.min {
            if $0.songId == $1.songId { return $0.title < $1.title }
            return $0.songId < $1.songId
        }
    }
}
#endif
