import Foundation
import FestivalCore
import FestivalDesign

/// Saved, independent row metadata switches; absence never fabricates a score.
struct SongMetadataVisibility: Equatable, Sendable {
    var score = true
    var percentage = true
    var percentile = true
    var season = true
    var intensity = true
    var difficulty = true
    var stars = true
    var lastPlayed = true
}
