import Foundation
import FestivalCore

// MARK: - Demo routing

/// Maps a slide id to its native demo preview, mirroring the web's per-slide `render()`.
///
/// Every registered slide across all 9 first-run pages has a live native mini-demo with
/// static, non-networked sample data matching the web's hardcoded demo pools.
/// ``hasLiveDemo(id:)`` is unit-tested to confirm every catalog id reaches a live demo.
enum FirstRunDemoContent {
    /// Whether `id` has a live native demo.
    ///
    /// - Parameter id: A `FirstRunSlide.id` from `FirstRunCatalog`.
    /// - Returns: `true` for every currently-registered slide id.
    static func hasLiveDemo(id: String) -> Bool {
        liveDemoIDs.contains(id)
    }

    private static let liveDemoIDs: Set<String> = [
        "songs-song-list", "songs-sort", "songs-navigation", "songs-filter", "songs-icons",
        "songs-metadata", "songs-shop-highlight", "songs-new-in-shop", "songs-leaving-tomorrow",
        "songinfo-chart", "songinfo-bar-select", "songinfo-view-all", "songinfo-top-scores",
        "songinfo-paths", "songinfo-shop-button", "songinfo-new-in-shop",
        "songinfo-leaving-tomorrow",
        "playerhistory-score-list", "playerhistory-sort",
        "statistics-select-profile", "statistics-switch-profile",
        "statistics-drill-down", "statistics-overview",
        "statistics-instrument-breakdown", "statistics-percentiles", "statistics-top-songs",
        "suggestions-category-card", "suggestions-global-filter",
        "suggestions-instrument-filter", "suggestions-infinite-scroll",
        "leaderboards-overview", "leaderboards-experimental-metrics", "leaderboards-your-rank",
        "compete-hub", "compete-leaderboards", "compete-rivals",
        "rivals-overview", "rivals-instruments", "rivals-detail",
        "shop-overview", "shop-highlighting", "shop-new-items", "shop-leaving-tomorrow",
    ]
}

extension FirstRunPageKey {
    /// A representative SF Symbol for this page's static first-run illustration.
    var firstRunSymbolName: String {
        switch self {
        case .songs: "music.note.list"
        case .songInfo: "chart.xyaxis.line"
        case .playerHistory: "clock.arrow.circlepath"
        case .statistics: "chart.pie.fill"
        case .suggestions: "sparkles"
        case .leaderboards: "trophy.fill"
        case .compete: "flag.checkered"
        case .rivals: "person.2.fill"
        case .shop: "cart.fill"
        }
    }
}
