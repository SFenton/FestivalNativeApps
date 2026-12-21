import FestivalCore

extension FestivalSession {
    /// - Parameters:
    ///   - count: Maximum number of songs to return.
    ///   - prefersShop: Whether to prefer an already-loaded, matching Shop feed.
    /// - Returns: Session-published catalogue songs with artwork, without starting a read.
    func firstRunDemoSongs(count: Int, prefersShop: Bool) -> [Song] {
        let preferred: [String]
        if prefersShop, let shop = currentShop,
           SongShopPublicationPolicy.matches(
               catalogue: firstRunSongPoolObservation ?? -1,
               shop: shop.observedPublicationId,
               current: publicationId
           ) {
            preferred = shop.sortedSongs.map(\.songId)
        } else {
            preferred = []
        }
        return FirstRunDemoSongs.pick(from: firstRunSongPool, count: count, preferring: preferred)
    }
}

// MARK: - songs-icons

/// `SongIconsDemo.tsx`: real Songs rows with the app's instrument status chips (full combo,
/// scored, no score). Rows rotate like the web's, and each song's chips follow the web's
/// per-title pattern (``SongInstrumentBadge/demoPattern(title:instruments:)``).
enum FirstRunNativeIconsDemo {
    /// Charts illustrated in the Songs instrument status preview.
    static let instruments: [Instrument] = [.lead, .bass, .drums, .vocals]
}

/// The web demo's sample fields, shared by both native renderers.
enum FirstRunSongMetadataExample {
    /// One of the web demo's `META_DATA` records.
    struct Meta {
        let score: Int
        /// Service units: ten-thousandths of a percent (1,000,000 = 100 %).
        let accuracy: Double
        let fullCombo: Bool
        let stars: Int
        let percentile: String
        let season: Int
        let difficulty: Int

        @MainActor var pills: [SongMetadataField] { fields(currentSeason: nil) }

        /// Builds the web field order with a catalogue-reported current season.
        ///
        /// - Parameter currentSeason: Positive season from the same observed catalogue.
        /// - Returns: Score metadata in the guide's fixed order.
        @MainActor func fields(currentSeason: Int?) -> [SongMetadataField] {
            [
                .accuracy(accuracy, fullCombo: fullCombo, percentageVisible: true,
                          tint: try? ScoreFormatting.accuracyTint(accuracy)),
                .stars(count: min(stars, 5), gold: stars >= 6),
                .percentile(percentile, tier: SuggestionSongRowView.tier(percentile)),
                .season(season, current: (currentSeason ?? 0) > 0 && season == currentSeason),
                .intensity(Double(difficulty)),
            ]
        }
    }

    /// The web's `META_DATA`.
    static let records: [Meta] = [
        .init(score: 198_942, accuracy: 1_000_000, fullCombo: true, stars: 6, percentile: "Top 1%", season: 12, difficulty: 4),
        .init(score: 157_320, accuracy: 980_000, fullCombo: false, stars: 5, percentile: "Top 5%", season: 10, difficulty: 3),
        .init(score: 142_800, accuracy: 960_000, fullCombo: false, stars: 5, percentile: "Top 8%", season: 11, difficulty: 5),
        .init(score: 185_600, accuracy: 1_000_000, fullCombo: true, stars: 6, percentile: "Top 2%", season: 9, difficulty: 2),
        .init(score: 123_400, accuracy: 940_000, fullCombo: false, stars: 4, percentile: "Top 15%", season: 8, difficulty: 4),
        .init(score: 176_100, accuracy: 1_000_000, fullCombo: true, stars: 6, percentile: "Top 3%", season: 12, difficulty: 3),
        .init(score: 110_250, accuracy: 910_000, fullCombo: false, stars: 4, percentile: "Top 20%", season: 7, difficulty: 5),
        .init(score: 168_900, accuracy: 970_000, fullCombo: false, stars: 5, percentile: "Top 6%", season: 11, difficulty: 2),
        .init(score: 191_200, accuracy: 1_000_000, fullCombo: true, stars: 6, percentile: "Top 1%", season: 10, difficulty: 4),
        .init(score: 135_700, accuracy: 950_000, fullCombo: false, stars: 5, percentile: "Top 10%", season: 9, difficulty: 3),
    ]

    /// The record a song shows, chosen by its title's web hash.
    static func meta(for song: Song) -> Meta {
        records[Int(Int64(FirstRunDemoScorePattern.hash(song.title)).magnitude % UInt64(records.count))]
    }
}
