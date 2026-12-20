import Foundation

// MARK: - Band Suggestions

/// Adapts published band performance rows to the web's single guitar tracker.
public enum SuggestionBandAdapter {
    /// Builds the known-song tracker index, preserving the band's percentile precedence.
    public static func scoresIndex(
        from performances: [String: BandSongPerformanceEntry], songs: [Song]
    ) -> [String: [Instrument: PlayerScore]] {
        let known = Set(songs.map(\.songId))
        var result: [String: [Instrument: PlayerScore]] = [:]
        for (_, entry) in performances where known.contains(entry.songId) {
            let accuracy: Double?
            if let raw = entry.accuracy, raw > 0 {
                if raw == 1 { accuracy = 1_000_000 }
                else if raw <= 100 { accuracy = Double(raw) * 10_000 }
                else { accuracy = Double(raw) }
            } else { accuracy = nil }
            let percentile: Double?
            if entry.percentile.isFinite, entry.percentile > 0 { percentile = entry.percentile }
            else if entry.rank > 0, entry.totalEntries > 0 {
                percentile = Double(entry.rank) / Double(entry.totalEntries) * 100
            } else { percentile = nil }
            result[entry.songId] = [.lead: PlayerScore(band: entry, accuracy: accuracy, percentile: percentile)]
        }
        return result
    }
}
