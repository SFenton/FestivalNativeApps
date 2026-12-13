import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - leaderboards-overview

/// Ported from `pages/leaderboards/firstRun/demo/RankingsOverviewDemo.tsx`: one instrument's
/// top rankings.
struct FirstRunLeaderboardsOverviewDemo: View {
    private var visibleInstruments = VisibleInstrumentsReader()
    @FirstRunReduceMotion private var reduceMotion
    @State private var rotation = FirstRunInstrumentRotation(
        visibleInstruments: Instrument.allCases
    )
    @State private var fading: Set<Int> = []

    private var displayedInstrument: Instrument {
        let visible = visibleInstruments.instruments
        if let current = rotation.currentInstrument, visible.contains(current) {
            return current
        }
        return visible.first ?? .lead
    }

    var body: some View {
        let instrument = displayedInstrument
        VStack(alignment: .leading, spacing: 10) {
            FirstRunInstrumentHeader(instrument: instrument)
                .firstRunSwapRow(-1, rise: 4)
                .firstRunStagger(0)
            // One group card ending with View All, like the real overview cards (#381, #382).
            FestivalGlassSection(rows: .flush(separatorInset: RankingRowLayout.horizontalPadding)) {
                ForEach(Array(FirstRunDemoPool.rankings(for: instrument).enumerated()), id: \.element.id) { index, entry in
                    FirstRunRankRow(entry: entry)
                        .firstRunSwapRow(index, rise: 4)
                        .firstRunStagger(index + 1, interval: FirstRunMotion.rowStaggerSeconds)
                }
            } action: {
                FirstRunViewAllRow(title: ViewAllCta.rankings(count: 12_480))
                    .firstRunStagger(9, interval: FirstRunMotion.rowStaggerSeconds)
            }
        }
        .environment(\.firstRunFadingRows, fading)
        .firstRunDecorative()
        .onAppear {
            rotation.setVisibleInstruments(visibleInstruments.instruments)
        }
        .onChange(of: visibleInstruments.instruments) { _, visible in
            rotation.setVisibleInstruments(visible)
        }
        .firstRunDemoTicker(enabled: visibleInstruments.instruments.count > 1) {
            await swap()
        }
    }

    /// Advances the complete leaderboard sample after fading only its header and rows.
    private func swap() async {
        await FirstRunDemoSwap.run(
            reduceMotion: reduceMotion,
            fadeOut: { fading = Set(-1...7) },
            update: { rotation.advance() },
            fadeIn: { fading = [] }
        )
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
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .festivalCard(cornerRadius: 16)
            Text("Choose how players are ranked.")
                .font(.footnote)
                .foregroundStyle(FestivalText.deemphasized)
                .padding(.horizontal, 16)
        }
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
