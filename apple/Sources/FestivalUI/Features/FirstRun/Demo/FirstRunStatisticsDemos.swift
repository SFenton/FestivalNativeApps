import FestivalCore
import FestivalDesign
import Foundation

/// Illustrative Statistics data shared by the native guide renderers, independent of the player.
enum FirstRunStatisticsSamples {
    /// Global Statistics tiles, including which examples show drill-down chevrons.
    static var overview: [StatTile] {
        PlayerProfileTiles.overall(
            PlayerOverallStats(
                songsPlayed: 142, fullComboCount: 38, fullComboPercent: 26.8,
                goldStarCount: 12, averageAccuracy: 962_000, bestRank: 4
            ),
            visible: Set(Instrument.allCases),
            link: { $0 }
        )
    }

    /// One illustrative profile's compact-wire values, independent of service fixtures.
    private struct InstrumentSpec {
        let scores: Int
        let fullCombos: Int
        let bestRank: Int
        let stars: (six: Int, five: Int, four: Int, three: Int, two: Int)
        let baseAccuracy: Int
    }

    /// A production-wire profile for one instrument with stable, non-zero star tiers.
    ///
    /// - Parameter instrument: Chart whose sample profile should be generated.
    /// - Returns: The decoded compact-wire response.
    static func instrumentProfile(for instrument: Instrument) -> PlayerProfileResponse {
        let spec: InstrumentSpec = switch instrument {
        case .lead: .init(scores: 98, fullCombos: 24, bestRank: 1,
                          stars: (8, 15, 20, 12, 43), baseAccuracy: 900)
        case .bass: .init(scores: 84, fullCombos: 31, bestRank: 3,
                          stars: (14, 22, 18, 14, 16), baseAccuracy: 860)
        case .drums: .init(scores: 76, fullCombos: 16, bestRank: 7,
                         stars: (5, 14, 21, 16, 20), baseAccuracy: 850)
        case .vocals: .init(scores: 112, fullCombos: 42, bestRank: 2,
                          stars: (19, 30, 26, 17, 20), baseAccuracy: 880)
        case .proLead: .init(scores: 64, fullCombos: 11, bestRank: 12,
                            stars: (4, 12, 18, 14, 16), baseAccuracy: 820)
        case .proBass: .init(scores: 58, fullCombos: 19, bestRank: 6,
                            stars: (9, 16, 15, 10, 8), baseAccuracy: 830)
        case .karaoke: .init(scores: 45, fullCombos: 15, bestRank: 9,
                            stars: (7, 13, 11, 8, 6), baseAccuracy: 840)
        case .proCymbals: .init(scores: 52, fullCombos: 9, bestRank: 15,
                              stars: (3, 10, 15, 12, 12), baseAccuracy: 800)
        case .proDrums: .init(scores: 61, fullCombos: 13, bestRank: 11,
                             stars: (5, 12, 17, 13, 14), baseAccuracy: 810)
        }
        let index = Instrument.allCases.firstIndex(of: instrument) ?? 0
        let hex = String(format: "%02x", 1 << index)
        let starThresholds = [
            spec.stars.six,
            spec.stars.six + spec.stars.five,
            spec.stars.six + spec.stars.five + spec.stars.four,
            spec.stars.six + spec.stars.five + spec.stars.four + spec.stars.three,
        ]
        let scores = (0..<spec.scores).map { index -> [String: Any] in
            var row: [String: Any] = [
                "si": "demo-\(index)",
                "ins": hex,
                "sc": 100_000 + 1_000 * index,
                "acc": spec.baseAccuracy + index,
                "fc": index < spec.fullCombos,
                "rk": spec.bestRank + index,
                "te": 500,
            ]
            row["st"] = index < starThresholds[0] ? 6
                : index < starThresholds[1] ? 5
                : index < starThresholds[2] ? 4
                : index < starThresholds[3] ? 3
                : 2
            return row
        }
        let data = try! JSONSerialization.data(withJSONObject: [
            "accountId": "first-run-sample",
            "totalScores": scores.count,
            "scores": scores,
        ])
        return try! JSONDecoder().decode(PlayerProfileResponse.self, from: data)
    }

    /// The original Lead profile remains available to existing guide consumers.
    static var instrumentProfile: PlayerProfileResponse { instrumentProfile(for: .lead) }

    /// Production per-instrument sample tiles in reading order.
    ///
    /// - Parameter instrument: Chart whose tile values should be generated.
    /// - Returns: The same tile keys and labels for every supported instrument.
    static func instrument(for instrument: Instrument) -> [StatTile] {
        let profile = instrumentProfile(for: instrument)
        return PlayerProfileTiles.instrument(
            profile,
            stats: profile.instrumentStats(instrument),
            link: { $0 }
        )
    }

    /// Lead's production per-instrument sample tiles in reading order.
    static var instrument: [StatTile] { instrument(for: .lead) }

    /// The chevrons in the drill-down illustration mark only the linked sample tiles.
    static var drillDown: [StatTile] {
        [
            linked("played", "Songs Played", "142"),
            StatTile(id: "gold", label: "Gold Stars", value: "12", tint: BrandTokens.gold),
            StatTile(id: "accuracy", label: "Avg Accuracy", value: "96.2%"),
            linked("fc", "Full Combos", "38 (26.8%)"),
        ]
    }

    /// Illustrative top percentages in slot order, unchanged when a song rotates out.
    static let topSongPercentiles = [1.2, 3.5, 7.8, 14.2, 22.6, 35.1, 48.9]

    /// The artist and optional release year for a ranked catalogue example.
    static func topSongSubtitle(_ song: Song) -> String {
        [song.artist, song.year.flatMap { $0 > 0 ? String($0) : nil }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// A drillable sample tile displays the production chevron.
    static func linked(_ id: String, _ label: String, _ value: String) -> StatTile {
        StatTile(id: id, label: label, value: value, link: .fullRankings(.lead, rankBy: "totalscore"))
    }
}
