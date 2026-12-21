import FestivalCore

// MARK: - suggestions-category-card

/// Ported from `pages/suggestions/firstRun/demo/CategoryCardDemo.tsx`: one themed suggestion
/// card. As on the web, every 5 s the card fades out (8 pt drop), moves to the next of the
/// web's four category templates with the next songs, and fades back in.
enum FirstRunSuggestionsCategoryCardDemo {
    /// Songs each card shows.
    nonisolated static let songsPerCard = 2

    /// The songs a template shows: the pool window starting at `template × songsPerCard`,
    /// as the web's `start = templateIdx * MAX_DEMO_SONGS`.
    static func window(of pool: [Song], template: Int) -> [Song] {
        window(of: pool, template: template, songsPerCard: songsPerCard, stride: songsPerCard)
    }

    /// Builds a category window for a renderer-specific row count and stride.
    ///
    /// - Parameters:
    ///   - pool: Deterministic guide song pool.
    ///   - template: Zero-based category index.
    ///   - songsPerCard: Maximum songs to draw in this card.
    ///   - stride: Distance between the starts of consecutive template windows.
    ///   - wraps: Whether a short pool wraps. The scrolling guide disables this.
    /// - Returns: A prefix from the requested window; no result repeats unless `wraps` is true.
    static func window(
        of pool: [Song], template: Int, songsPerCard: Int, stride: Int, wraps: Bool = true
    ) -> [Song] {
        guard !pool.isEmpty else { return [] }
        let safeTemplate = max(0, template)
        let cardCount = max(0, songsPerCard)
        let start = safeTemplate * max(1, stride)
        if wraps {
            return (0..<cardCount).map { pool[(start + $0) % pool.count] }
        }
        guard start < pool.count else { return [] }
        return Array(pool[start..<min(pool.count, start + cardCount)])
    }

    /// One of the web's `TEMPLATES`.
    struct Template: Sendable {
        let key: String
        let title: String
        let description: String
        let type: SuggestionCategoryType
        let instrument: Instrument?
        let item: @Sendable (Song, Int) -> SuggestionSongItem

        func category(_ songs: [Song]) -> SuggestionCategory {
            SuggestionCategory(
                key: key, title: title, description: description, type: type, instrument: instrument,
                songs: songs.enumerated().map { item($1, $0) }
            )
        }
    }

    nonisolated static let templates: [Template] = [
        Template(
            key: "unfc_Solo_Guitar", title: "Finish the Lead FCs",
            description: "Play these songs again on Lead and grab an FC!", type: .nearFC, instrument: .lead
        ) { song, index in
            SuggestionSongItem(song: song, instrument: .lead, percent: Double(100 - index * 2))
        },
        Template(
            key: "pct_push_Solo_Bass", title: "Percentile Push: Bass",
            description: "Replay these Bass songs to jump to the next percentile bracket.",
            type: .percentilePush, instrument: .bass
        ) { song, index in
            SuggestionSongItem(song: song, instrument: .bass, percentileDisplay: "Top \(3 + index)%")
        },
        Template(
            key: "near_fc_any", title: "FC These Next!",
            description: "If you can get gold stars, you can FC it!", type: .nearFC, instrument: nil
        ) { song, index in
            SuggestionSongItem(song: song, instrument: [Instrument.lead, .bass, .drums, .vocals][index % 4])
        },
        Template(
            key: "unplayed_Solo_Drums", title: "New on Drums",
            description: "Songs you haven't played on Drums yet.", type: .unplayed, instrument: .drums
        ) { song, _ in
            SuggestionSongItem(song: song, instrument: .drums)
        },
    ]

    /// The infinite-scroll demo's six web `CATEGORY_TEMPLATES`, in its order.
    nonisolated static let scrollTemplates: [Template] = [
        templates[0],
        templates[1],
        Template(
            key: "stale_Solo_Vocals_1", title: "Play Tap Vocals This Season",
            description: "Songs you haven't played on Tap Vocals this season.", type: .stale, instrument: .vocals
        ) { song, _ in
            SuggestionSongItem(song: song, instrument: .vocals)
        },
        templates[2],
        templates[3],
        Template(
            key: "variety_pack", title: "Variety Pack",
            description: "Two different artists for variety.", type: .varietyPack, instrument: nil
        ) { song, _ in
            SuggestionSongItem(song: song)
        },
    ]
}
