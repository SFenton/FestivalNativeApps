import Foundation

/// The `/rivals` hub's semantic tab choices.
enum RivalsScreen {
    /// The web's Song and Leaderboard Rivals tabs.
    enum Tab: String, CaseIterable, Identifiable {
        case song = "Song"
        case leaderboard = "Leaderboard"
        var id: String { rawValue }
    }
}
