import Foundation
import FestivalCore

// MARK: - Shared static sample data

/// Static sample data shared by the non-Songs first-run demos, mirroring the shape of the web's
/// `firstRun/demoData.ts` (hand-picked player names, ranks and scores). Song titles and artwork
/// never come from here: song demos use real catalogue songs via `FirstRunCatalogueSongs` — see
/// `.agents/controls/first-run/ios.md`.
enum FirstRunDemoPool {
    // MARK: Rankings

    /// One leaderboard row, matching the web's `DemoRankingEntry`.
    struct RankingEntry: Identifiable, Hashable {
        let rank: Int
        let name: String
        let rating: String
        var isPlayer: Bool = false
        var id: Int { rank }
        /// Songs column ("played/total"), like the real rankings row.
        var songs: String { "\(max(120, 512 - rank * 3))/512" }
    }

    static let rankings: [RankingEntry] = [
        .init(rank: 1, name: "GoldStreak", rating: "2,480,000"),
        .init(rank: 2, name: "NoteHunter", rating: "2,310,500"),
        .init(rank: 3, name: "BeatLegend", rating: "2,275,100"),
        .init(rank: 4, name: "VocalStorm", rating: "2,198,000"),
        .init(rank: 5, name: "BassRuler", rating: "2,112,800"),
        .init(rank: 6, name: "TopClutch", rating: "2,045,300"),
        .init(rank: 7, name: "StageKnight", rating: "1,998,700"),
        .init(rank: 8, name: "RhythmEdge", rating: "1,922,400"),
    ]

    /// Rows surrounding the player (ranks 39-45), matching the web's `DEMO_NEIGHBORHOOD`.
    static let rankingNeighborhood: [RankingEntry] = [
        .init(rank: 39, name: "SonicRush", rating: "1,278,400"),
        .init(rank: 40, name: "DeepGroove", rating: "1,265,100"),
        .init(rank: 41, name: "KeyDrifter", rating: "1,258,000"),
        .init(rank: 42, name: "You", rating: "1,250,000", isPlayer: true),
        .init(rank: 43, name: "DrumSurge", rating: "1,241,300"),
        .init(rank: 44, name: "ShredLord", rating: "1,230,800"),
        .init(rank: 45, name: "NoteCrush", rating: "1,219,500"),
    ]

    // MARK: Rivals

    /// One rival summary row, matching the web's `RivalSummary` shape.
    struct RivalEntry: Identifiable, Hashable, RivalRowDisplayable {
        let id = UUID()
        let name: String
        let shared: Int
        let ahead: Int
        let behind: Int

        // `RivalRowDisplayable`, so demos render the real `RivalRowContent`. That row's
        // "ahead" pill reads `behindCount` (songs the rival trails the player on).
        var accountId: String { "fre-\(name)" }
        var displayName: String? { name }
        var sharedSongCount: Int { shared }
        var behindCount: Int { behind }
        var aheadCount: Int { ahead }
    }

    /// Rivals above the player, matching the web's `DEMO_RIVALS_ABOVE` pool; demos page
    /// through it with ``FirstRunWindowRotation``.
    static let rivalsAbove: [RivalEntry] = [
        .init(name: "KeyDrifter", shared: 148, ahead: 82, behind: 66),
        .init(name: "DeepGroove", shared: 135, ahead: 75, behind: 60),
        .init(name: "SonicRush", shared: 120, ahead: 68, behind: 52),
        .init(name: "FretPhenom", shared: 155, ahead: 88, behind: 67),
        .init(name: "NeonPick", shared: 122, ahead: 70, behind: 52),
        .init(name: "BeatForge", shared: 118, ahead: 65, behind: 53),
    ]

    /// Rivals below the player, matching the web's `DEMO_RIVALS_BELOW` pool.
    static let rivalsBelow: [RivalEntry] = [
        .init(name: "DrumSurge", shared: 142, ahead: 58, behind: 84),
        .init(name: "ShredLord", shared: 130, ahead: 50, behind: 80),
        .init(name: "NoteCrush", shared: 118, ahead: 44, behind: 74),
        .init(name: "AxelStrike", shared: 138, ahead: 54, behind: 84),
        .init(name: "LowTide", shared: 126, ahead: 46, behind: 80),
        .init(name: "OffBeat", shared: 112, ahead: 40, behind: 72),
    ]

    /// Per-instrument rival pools (first shown first), matching the web's
    /// `DEMO_INSTRUMENT_RIVALS` and `RivalsInstrumentsDemo` swap pools.
    static let instrumentRivals: [Instrument: (above: [RivalEntry], below: [RivalEntry])] = [
        .lead: (
            [
                .init(name: "StageKnight", shared: 140, ahead: 78, behind: 62),
                .init(name: "FretPhenom", shared: 145, ahead: 82, behind: 63),
                .init(name: "NeonPick", shared: 130, ahead: 72, behind: 58),
            ],
            [
                .init(name: "FretBlaze", shared: 125, ahead: 48, behind: 77),
                .init(name: "AxelStrike", shared: 118, ahead: 42, behind: 76),
                .init(name: "LowTide", shared: 110, ahead: 38, behind: 72),
            ]
        ),
        .drums: (
            [
                .init(name: "BeatLegend", shared: 132, ahead: 80, behind: 52),
                .init(name: "BeatForge", shared: 128, ahead: 74, behind: 54),
                .init(name: "DoubleSnare", shared: 120, ahead: 70, behind: 50),
            ],
            [
                .init(name: "RhythmEdge", shared: 115, ahead: 40, behind: 75),
                .init(name: "OffBeat", shared: 108, ahead: 36, behind: 72),
                .init(name: "DrumSurge", shared: 100, ahead: 32, behind: 68),
            ]
        ),
        .vocals: (
            [
                .init(name: "VocalStorm", shared: 128, ahead: 74, behind: 54),
                .init(name: "SonicRush", shared: 122, ahead: 70, behind: 52),
                .init(name: "NoteHunter", shared: 116, ahead: 66, behind: 50),
            ],
            [
                .init(name: "TopClutch", shared: 110, ahead: 42, behind: 68),
                .init(name: "NoteCrush", shared: 104, ahead: 38, behind: 66),
                .init(name: "KeyDrifter", shared: 98, ahead: 34, behind: 64),
            ]
        ),
    ]

    // MARK: Score history (Song Info charts)

    /// One tracked score point, matching the web's Song Info chart demo data.
    struct ScorePoint: Identifiable {
        let id = UUID()
        let label: String
        let score: Int
        let accuracy: Double
        let isFullCombo: Bool
    }

    static let scoreHistory: [ScorePoint] = [
        .init(label: "9/12", score: 218_400, accuracy: 62, isFullCombo: false),
        .init(label: "9/13", score: 347_100, accuracy: 78, isFullCombo: false),
        .init(label: "Today", score: 486_500, accuracy: 100, isFullCombo: true),
    ]

    /// Canonical chart fixture, dated at local noon on the three calendar days ending at `now`.
    ///
    /// - Parameters:
    ///   - now: Presentation date captured once by the mounted guide.
    ///   - calendar: Calendar whose time zone and day arithmetic own the labels.
    /// - Returns: Chronological Score History entries with the web's chart values.
    static func chartHistory(now: Date, calendar: Calendar = .current) -> [ScoreHistoryEntry] {
        let samples: [(offset: Int, score: Int, accuracy: Double, fullCombo: Bool)] = [
            (-2, 218_400, 62, false), (-1, 347_100, 78, false), (0, 486_500, 100, true),
        ]
        return samples.compactMap { sample in
            guard let day = calendar.date(byAdding: .day, value: sample.offset, to: now),
                  let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) else {
                return nil
            }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            formatter.timeZone = calendar.timeZone
            return ScoreHistoryEntry(
                songId: "first-run-demo", instrument: Instrument.lead.rawValue,
                newScore: sample.score, newRank: sample.fullCombo ? 1 : 2,
                accuracy: sample.accuracy * 10_000, isFullCombo: sample.fullCombo,
                stars: sample.fullCombo ? 6 : 5, season: 12,
                changedAt: formatter.string(from: noon)
            )
        }
    }

    /// Top-scores leaderboard for one song/instrument, matching the web's `TopScoresDemo`.
    struct TopScoreEntry: Identifiable {
        let rank: Int
        let name: String
        let score: Int
        let accuracyPercent: Int
        let isFullCombo: Bool
        var id: Int { rank }
    }

    static let topScores: [TopScoreEntry] = [
        .init(rank: 1, name: "AceSolo", score: 486_500, accuracyPercent: 100, isFullCombo: true),
        .init(rank: 2, name: "RiffMaster", score: 412_300, accuracyPercent: 98, isFullCombo: false),
        .init(rank: 3, name: "ChordKing", score: 347_100, accuracyPercent: 97, isFullCombo: false),
        .init(rank: 4, name: "PickSlayer", score: 289_600, accuracyPercent: 96, isFullCombo: false),
    ]

    /// A player's own score history, matching the web's `ViewAllDemo`/`ScoreListDemo`.
    static let ownScores: [TopScoreEntry] = [
        .init(rank: 1, name: "9/12/26", score: 486_500, accuracyPercent: 100, isFullCombo: true),
        .init(rank: 2, name: "9/05/26", score: 412_300, accuracyPercent: 99, isFullCombo: false),
        .init(rank: 3, name: "8/22/26", score: 347_100, accuracyPercent: 97, isFullCombo: false),
        .init(rank: 4, name: "8/08/26", score: 289_600, accuracyPercent: 95, isFullCombo: false),
    ]

    /// ``ownScores`` as score-history entries for the app's real ``ScoreHistoryListRow``.
    static let ownHistory: [ScoreHistoryEntry] = zip(ownScores, ownScoreDates).map { entry, date in
        ScoreHistoryEntry(
            songId: "first-run-demo", instrument: Instrument.lead.rawValue, newScore: entry.score,
            newRank: entry.rank, accuracy: Double(entry.accuracyPercent) * 10_000,
            isFullCombo: entry.isFullCombo, stars: entry.isFullCombo ? 6 : 5, changedAt: date
        )
    }

    /// ISO 8601 times of ``ownScores`` (their `name` dates, at noon UTC).
    private static let ownScoreDates = [
        "2026-09-12T12:00:00Z", "2026-09-05T12:00:00Z", "2026-08-22T12:00:00Z", "2026-08-08T12:00:00Z",
    ]

    /// Five fixed Score History samples relative to one local-noon anchor; shared by the
    /// Player History and Song Info View Player Scores lessons.
    ///
    /// - Parameters:
    ///   - now: Date anchoring the relative examples.
    ///   - calendar: Calendar and time zone used for local day offsets.
    /// - Returns: Newest-first Score History entries, without service or profile data.
    static func scoreHistoryDemo(now: Date, calendar: Calendar = .current) -> [ScoreHistoryEntry] {
        let noon = calendar.date(
            bySettingHour: 12, minute: 0, second: 0, of: now
        ) ?? now
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = calendar.timeZone
        let samples: [(days: Int, score: Int, accuracy: Int, fullCombo: Bool)] = [
            (0, 486_500, 1_000_000, true),
            (7, 412_300, 990_000, false),
            (21, 347_100, 970_000, false),
            (35, 289_600, 950_000, false),
            (56, 218_400, 880_000, false),
        ]
        return samples.enumerated().map { index, sample in
            let date = calendar.date(byAdding: .day, value: -sample.days, to: noon) ?? noon
            return ScoreHistoryEntry(
                songId: "first-run-demo", instrument: Instrument.lead.rawValue,
                newScore: sample.score, newRank: index + 1,
                accuracy: Double(sample.accuracy),
                isFullCombo: sample.fullCombo, stars: sample.fullCombo ? 6 : 5,
                changedAt: formatter.string(from: date)
            )
        }
    }

    /// The frozen anchor used by a Player History guide presentation.
    static func scoreHistoryDemoAnchor(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: Date = Date(), calendar: Calendar = .current
    ) -> Date {
        #if DEBUG
        if let value = environment["FST_DEBUG_FIRST_RUN_DATE"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "yyyy-MM-dd"
            if let date = formatter.date(from: value),
               let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) {
                return noon
            }
        }
        #endif
        return now
    }

    // MARK: Percentiles

    /// One percentile bucket row, matching the web's `PercentileDemo`.
    struct PercentileBucket: Identifiable {
        let percent: Int
        let count: Int
        var id: Int { percent }
    }

    static let percentileBuckets: [PercentileBucket] = [
        .init(percent: 1, count: 3), .init(percent: 5, count: 12), .init(percent: 10, count: 28),
        .init(percent: 25, count: 55), .init(percent: 50, count: 89), .init(percent: 100, count: 142),
    ]

    // MARK: Rival song comparisons (Rivals detail)

    /// One head-to-head rank pair, matching the web's `RivalsDetailDemo` `CATEGORY_RANK_DATA`.
    /// Song titles come from the live catalogue, never this pool.
    struct RivalComparison: Identifiable {
        let userRank: Int
        let rivalRank: Int
        let userScore: Int
        let rivalScore: Int
        var id: Int { userRank }
    }

    /// The Rivals detail demo's categories in display order, each with its four rank rows
    /// (web `CATEGORIES` / `CATEGORY_RANK_DATA`).
    static let rivalDetailCategories: [(title: String, ranks: [RivalComparison])] = [
        ("Closest Battles", [
            .init(userRank: 14, rivalRank: 15, userScore: 988_000, rivalScore: 987_500),
            .init(userRank: 23, rivalRank: 22, userScore: 965_000, rivalScore: 965_800),
            .init(userRank: 8, rivalRank: 9, userScore: 995_200, rivalScore: 994_900),
            .init(userRank: 31, rivalRank: 30, userScore: 942_000, rivalScore: 942_600),
        ]),
        ("Almost Passed", [
            .init(userRank: 18, rivalRank: 15, userScore: 971_000, rivalScore: 978_000),
            .init(userRank: 12, rivalRank: 9, userScore: 986_000, rivalScore: 992_000),
            .init(userRank: 26, rivalRank: 22, userScore: 950_000, rivalScore: 958_000),
            .init(userRank: 35, rivalRank: 31, userScore: 930_000, rivalScore: 938_000),
        ]),
        ("Slipping Away", [
            .init(userRank: 28, rivalRank: 12, userScore: 945_000, rivalScore: 985_000),
            .init(userRank: 40, rivalRank: 18, userScore: 910_000, rivalScore: 970_000),
            .init(userRank: 35, rivalRank: 15, userScore: 930_000, rivalScore: 978_000),
            .init(userRank: 48, rivalRank: 22, userScore: 890_000, rivalScore: 960_000),
        ]),
        ("Barely Winning", [
            .init(userRank: 15, rivalRank: 18, userScore: 978_000, rivalScore: 971_000),
            .init(userRank: 9, rivalRank: 12, userScore: 992_000, rivalScore: 986_000),
            .init(userRank: 22, rivalRank: 26, userScore: 958_000, rivalScore: 950_000),
            .init(userRank: 31, rivalRank: 35, userScore: 938_000, rivalScore: 930_000),
        ]),
        ("Pulling Forward", [
            .init(userRank: 8, rivalRank: 22, userScore: 994_000, rivalScore: 960_000),
            .init(userRank: 5, rivalRank: 18, userScore: 998_000, rivalScore: 970_000),
            .init(userRank: 12, rivalRank: 30, userScore: 986_000, rivalScore: 940_000),
            .init(userRank: 10, rivalRank: 26, userScore: 990_000, rivalScore: 952_000),
        ]),
        ("Dominating Them", [
            .init(userRank: 3, rivalRank: 45, userScore: 999_000, rivalScore: 895_000),
            .init(userRank: 2, rivalRank: 38, userScore: 999_500, rivalScore: 915_000),
            .init(userRank: 5, rivalRank: 52, userScore: 998_000, rivalScore: 880_000),
            .init(userRank: 4, rivalRank: 60, userScore: 998_500, rivalScore: 860_000),
        ]),
    ]
}
