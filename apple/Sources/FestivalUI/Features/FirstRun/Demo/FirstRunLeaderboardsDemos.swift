import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - leaderboards-overview

/// Ported from `pages/leaderboards/firstRun/demo/RankingsOverviewDemo.tsx`: one instrument's
/// top rankings.
struct FirstRunLeaderboardsOverviewDemo: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FirstRunInstrumentHeader(instrument: .lead)
                .firstRunStagger(0)
            // One group card ending with View All, like the real overview cards (#381, #382).
            FestivalGlassSection(rows: .flush(separatorInset: RankingRowLayout.horizontalPadding)) {
                ForEach(Array(FirstRunDemoPool.rankings.prefix(5).enumerated()), id: \.element.id) { index, entry in
                    FirstRunRankRow(entry: entry)
                        .firstRunStagger(index + 1, interval: FirstRunMotion.rowStaggerSeconds)
                }
            } action: {
                FirstRunViewAllRow(title: ViewAllCta.rankings(count: 12_480))
                    .firstRunStagger(6, interval: FirstRunMotion.rowStaggerSeconds)
            }
        }
        .firstRunDecorative()
    }
}

// MARK: - leaderboards-experimental-metrics

/// Ported from `pages/leaderboards/firstRun/demo/ExperimentalMetricsDemo.tsx`: the "Rank By"
/// metric picker limited to the experimental metrics. The selected metric moves to the next one
/// every 5 s, as on the web.
struct FirstRunLeaderboardsExperimentalMetricsDemo: View {
    @State private var active = 0

    nonisolated static let metrics: [(String, String)] = [
        ("Adjusted Percentile", "Estimated skill from your rank position."),
        ("Popularity-Weighted Percentile", "Adjusts for how many players know this song."),
        ("FC Rate", "Share of your tracked scores that were full combos."),
        ("Max Score %", "How close your best score is to the song's ceiling."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Rank By").font(.caption.weight(.semibold))
                .foregroundStyle(FestivalText.primary)
            ForEach(Array(Self.metrics.enumerated()), id: \.offset) { index, metric in
                HStack {
                    Image(systemName: index == active ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(index == active ? BrandTokens.accentBlue : FestivalText.deemphasized)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(metric.0).foregroundStyle(FestivalText.primary)
                        Text(metric.1).font(.caption2).foregroundStyle(FestivalText.deemphasized)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .festivalCard(cornerRadius: 16)
        .firstRunDecorative()
        .firstRunDemoTicker { active = (active + 1) % Self.metrics.count }
    }
}

// MARK: - leaderboards-your-rank

/// Ported from `pages/leaderboards/firstRun/demo/YourRankDemo.tsx`: the neighborhood around the
/// player's own rank, plus a pulsing "View All Rankings" row.
struct FirstRunLeaderboardsYourRankDemo: View {
    var body: some View {
        // One group card ending with View All, like the real overview cards (#381, #382).
        FestivalGlassSection(rows: .flush(separatorInset: RankingRowLayout.horizontalPadding)) {
            ForEach(Array(FirstRunDemoPool.rankingNeighborhood.enumerated()), id: \.element.id) { index, entry in
                FirstRunRankRow(entry: entry)
                    .firstRunStagger(index, interval: FirstRunMotion.rowStaggerSeconds)
            }
        } action: {
            FirstRunViewAllRow(title: ViewAllCta.rankings(count: 12_480))
                .firstRunStagger(
                    FirstRunDemoPool.rankingNeighborhood.count, interval: FirstRunMotion.rowStaggerSeconds
                )
        }
        .firstRunDecorative()
    }
}
