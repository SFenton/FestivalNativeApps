import SwiftUI
import FestivalCore
import FestivalDesign
import Foundation

// MARK: - statistics-select-profile

/// The macOS reference's native Select treatment; UIKit uses the shared pill specimen.
struct FirstRunStatsSelectProfileDemo: View {
    var body: some View {
        HStack(spacing: 12) {
            Text(FirstRunDemoPool.rankings[0].name)
                .font(.title2.weight(.bold))
                .foregroundStyle(FestivalText.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            ProfileIdentityButton(action: .select) { _ in }
                .firstRunPulse(BrandTokens.accentBlue, shape: .capsule)
                .firstRunInert()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .festivalCard(cornerRadius: 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .firstRunDecorative()
    }
}

// MARK: - statistics-switch-profile

/// The macOS reference's native Switch treatment; UIKit uses the shared bar specimen.
struct FirstRunStatsSwitchProfileDemo: View {
    var body: some View {
        HStack(spacing: 12) {
            Text(FirstRunDemoPool.rankings[0].name)
                .font(.title2.weight(.bold))
                .foregroundStyle(FestivalText.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            ProfileIdentityButton(action: .switchTo) { _ in }
                .firstRunPulse(BrandTokens.accentBlue, shape: .capsule)
                .firstRunInert()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .festivalCard(cornerRadius: 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .firstRunDecorative()
    }
}

// MARK: - Real stat tiles (operator batch 7)

/// The Statistics page's real `PlayerStatGrid` over sample tiles; a tile with a link shows
/// the in-tile chevron exactly as the page does. Taps are ignored (demos are inert).
private struct FirstRunStatTiles: View {
    let tiles: [StatTile]
    var pulsing: Set<String> = []

    @ViewBuilder var body: some View {
        let grid = PlayerStatGrid(tiles: tiles, scope: "first-run") { _ in }
            .allowsHitTesting(false)
            .firstRunDecorative()
        if pulsing.isEmpty {
            grid
        } else {
            // Every tile glows (the old shadow traced each tile of the grid).
            grid.environment(\.statTileGlow, BrandTokens.accentBlue)
        }
    }
}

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

    /// A web-equivalent Lead profile decoded through the production compact-wire model.
    static let instrumentProfile: PlayerProfileResponse = {
        let scores = (0..<98).map { index -> [String: Any] in
            var row: [String: Any] = [
                "si": "demo-\(index)",
                "ins": "01",
                "sc": 100_000 + 1_000 * index,
                "acc": 900 + index,
                "fc": index < 24,
                "rk": index + 1,
                "te": 500,
            ]
            row["st"] = index < 8 ? 6 : index < 23 ? 5 : index < 43 ? 4 : index < 55 ? 3 : 2
            return row
        }
        let data = try! JSONSerialization.data(withJSONObject: [
            "accountId": "first-run-sample",
            "totalScores": scores.count,
            "scores": scores,
        ])
        return try! JSONDecoder().decode(PlayerProfileResponse.self, from: data)
    }()

    /// Lead's production per-instrument sample tiles in reading order.
    static var instrument: [StatTile] {
        PlayerProfileTiles.instrument(
            instrumentProfile,
            stats: instrumentProfile.instrumentStats(.lead),
            link: { $0 }
        )
    }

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

// MARK: - statistics-drill-down

/// Ported from `pages/player/firstRun/demo/DrillDownDemo.tsx`: the real stat grid where the
/// drillable tiles carry chevrons; the grid pulses to hint they're tappable.
struct FirstRunStatsDrillDownDemo: View {
    var body: some View {
        FirstRunStatTiles(tiles: FirstRunStatisticsSamples.drillDown, pulsing: ["played", "fc"])
            .accessibilityHidden(true)
    }
}

// MARK: - statistics-overview

/// Ported from `pages/player/firstRun/demo/OverviewDemo.tsx`: the global summary stat grid.
struct FirstRunStatsOverviewDemo: View {
    var body: some View {
        FirstRunStatTiles(tiles: FirstRunStatisticsSamples.overview)
            .accessibilityHidden(true)
    }
}

// MARK: - statistics-instrument-breakdown

/// Ported from `pages/player/firstRun/demo/InstrumentBreakdownDemo.tsx`: one instrument's real
/// stat tiles under its header.
struct FirstRunStatsInstrumentBreakdownDemo: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The Statistics page's real instrument header (`PlayerProfileContent`).
            InstrumentSectionHeader(.lead, size: .medium)
                .firstRunStagger(0)
            FirstRunStatTiles(tiles: Array(FirstRunStatisticsSamples.instrument.filter {
                ["songs-played", "full-combos", "stars-6", "avg-accuracy"].contains($0.id)
            }))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - statistics-percentiles

/// Ported from `pages/player/firstRun/demo/PercentileDemo.tsx`: the Statistics page's real
/// percentile table (``PlayerPercentileTableCard``, percentile pills and Songs chevrons).
struct FirstRunStatsPercentilesDemo: View {
    var body: some View {
        PlayerPercentileTableCard(
            buckets: FirstRunDemoPool.percentileBuckets.map {
                PlayerPercentileBucket(topPercent: $0.percent, count: $0.count)
            },
            instrument: .lead, linkFilter: { $0 }, onSelect: { _ in }
        )
        .firstRunStagger(0)
        .firstRunInert()
        .firstRunDecorative()
    }
}

// MARK: - statistics-top-songs

/// Ported from `pages/player/firstRun/demo/TopSongsDemo.tsx`: real catalogue songs (with their
/// artwork) assigned the web's static demo percentiles; redacted placeholders until the
/// catalogue answers. Two rows swap songs every 5 s, as the web's `useDemoSongs` does.
struct FirstRunStatsTopSongsDemo: View {
    var body: some View {
        let percentiles = FirstRunStatisticsSamples.topSongPercentiles
        FirstRunCatalogueSongs(count: 4, rotates: true) { songs, session in
            VStack(spacing: 8) {
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    HStack(spacing: 12) {
                        FirstRunSongArt(song: song, session: session)
                        VStack(alignment: .leading, spacing: 2) {
                            MarqueeText(song.title).font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            MarqueeText(FirstRunStatisticsSamples.topSongSubtitle(song)).font(.caption)
                                .lineLimit(1)
                        }
                        .foregroundStyle(FestivalText.primary)
                        .firstRunRedacted(song)
                        Spacer(minLength: 0)
                        Text(ScoreFormatting.percentileBucket(percentile: percentiles[index]) ?? "Top 100%")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BrandTokens.gold)
                    }
                    .padding(10)
                    .festivalCard(cornerRadius: 12)
                    .firstRunStagger(index + 1)
                    .firstRunSwapRow(index)
                }
            }
        }
        .firstRunDecorative()
    }
}
