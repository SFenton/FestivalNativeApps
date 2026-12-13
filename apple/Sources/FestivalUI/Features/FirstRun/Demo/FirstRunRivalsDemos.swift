import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - rivals-overview

/// Ported from `pages/rivals/firstRun/demo/RivalsOverviewDemo.tsx`: Above You / Below You rival
/// sections. Like the web, each 5 s tick alternately fades the whole Above or Below group out
/// (with a 4 pt drop) and brings in the next rivals from its pool.
struct FirstRunRivalsOverviewDemo: View {
    var body: some View {
        FirstRunRivalGroupsDemo(visible: 3, staggers: true)
    }
}

/// Above You / Below You groups that alternate swapping on the web demos' clock
/// (`RivalsOverviewDemo` / `CompeteRivalsDemo`).
struct FirstRunRivalGroupsDemo: View {
    /// Rivals shown per group.
    let visible: Int
    /// Stagger the rows' first appearance (the Rivals page's version does).
    var staggers = false

    @FirstRunReduceMotion private var reduceMotion
    @State private var above: FirstRunWindowRotation<FirstRunDemoPool.RivalEntry>
    @State private var below: FirstRunWindowRotation<FirstRunDemoPool.RivalEntry>
    @State private var nextGroup = 0
    @State private var fading: Set<Int> = []

    init(visible: Int, staggers: Bool = false) {
        self.visible = visible
        self.staggers = staggers
        _above = State(initialValue: FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsAbove, count: visible))
        _below = State(initialValue: FirstRunWindowRotation(pool: FirstRunDemoPool.rivalsBelow, count: visible))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // One group card per direction, like the Rivals page (#381); web
            // `delay={(idx++) * 80}` over headers and rows alike.
            Text("Above You").font(.subheadline.weight(.bold)).foregroundStyle(FestivalText.primary)
                .modifier(FirstRunOptionalStagger(index: 0, enabled: staggers))
            FestivalGlassSection(rows: .flush(separatorInset: 16)) {
                ForEach(Array(above.rows.enumerated()), id: \.offset) { index, rival in
                    FirstRunRivalRow(rival: rival, direction: .above)
                        .firstRunSwapRow(0, rise: 4)
                        .modifier(FirstRunOptionalStagger(index: index + 1, enabled: staggers))
                }
            }
            Text("Below You").font(.subheadline.weight(.bold)).foregroundStyle(FestivalText.primary)
                .modifier(FirstRunOptionalStagger(index: visible + 1, enabled: staggers))
            FestivalGlassSection(rows: .flush(separatorInset: 16)) {
                ForEach(Array(below.rows.enumerated()), id: \.offset) { index, rival in
                    FirstRunRivalRow(rival: rival, direction: .below)
                        .firstRunSwapRow(1, rise: 4)
                        .modifier(FirstRunOptionalStagger(index: index + visible + 2, enabled: staggers))
                }
            }
        }
        .environment(\.firstRunFadingRows, fading)
        .firstRunDecorative()
        .firstRunDemoTicker { await swap() }
    }

    private func swap() async {
        let group = nextGroup
        nextGroup = 1 - group
        await FirstRunDemoSwap.run(
            reduceMotion: reduceMotion,
            fadeOut: { fading = [group] },
            update: { if group == 0 { above.advance() } else { below.advance() } },
            fadeIn: { fading = [] }
        )
    }
}

/// ``SwiftUI/View/firstRunStagger(_:interval:)`` on the web rival demos' 80 ms cascade
/// when `enabled`.
private struct FirstRunOptionalStagger: ViewModifier {
    let index: Int
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled { content.firstRunStagger(index, interval: FirstRunMotion.rowStaggerSeconds) } else { content }
    }
}

// MARK: - rivals-instruments

/// Ported from `pages/rivals/firstRun/demo/RivalsInstrumentsDemo.tsx`: a rival section per
/// instrument. The native owner choice rotates the complete visible category slice every 5 s
/// across the Settings-visible charts.
struct FirstRunRivalsInstrumentsDemo: View {
    private var visibleInstruments = VisibleInstrumentsReader()
    @FirstRunReduceMotion private var reduceMotion
    @State private var rotation = FirstRunInstrumentRotation(
        visibleInstruments: Instrument.allCases
    )
    @State private var fading: Set<Int> = []

    private var displayedInstruments: [Instrument] {
        let visible = visibleInstruments.instruments
        guard !visible.isEmpty else { return [] }
        let selected = rotation.currentInstrument.flatMap { visible.contains($0) ? $0 : nil }
            ?? visible[0]
        let current = visible.firstIndex(of: selected) ?? 0
        let count = min(3, visible.count)
        return (0..<count).map { visible[(current + $0) % visible.count] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(displayedInstruments.enumerated()), id: \.offset) { section, instrument in
                // The Rivals page's real section header; web `delay={(idx++) * 80}`.
                VStack(alignment: .leading, spacing: 6) {
                    InstrumentSectionHeader(instrument, title: "\(instrument.label) Rivals")
                        .firstRunSwapRow(section, rise: 4)
                        .firstRunStagger(section * 3, interval: FirstRunMotion.rowStaggerSeconds)
                    FestivalGlassSection(rows: .flush(separatorInset: 16)) {
                        rivalRow(instrument: instrument, side: 0, slot: section * 2)
                            .firstRunSwapRow(section, rise: 4)
                            .firstRunStagger(section * 3 + 1, interval: FirstRunMotion.rowStaggerSeconds)
                        rivalRow(instrument: instrument, side: 1, slot: section * 2 + 1)
                            .firstRunSwapRow(section, rise: 4)
                            .firstRunStagger(section * 3 + 2, interval: FirstRunMotion.rowStaggerSeconds)
                    }
                }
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
        .firstRunDemoTicker(
            every: FirstRunDemoTiming.swapInterval,
            enabled: visibleInstruments.instruments.count > displayedInstruments.count
        ) { await swap() }
    }

    @ViewBuilder
    private func rivalRow(
        instrument: Instrument, side: Int, slot: Int
    ) -> some View {
        if let rival = Self.rival(instrument: instrument, side: side) {
            FirstRunRivalRow(
                rival: rival, direction: side == 0 ? .above : .below
            )
            .accessibilityIdentifier(
                "fst.first-run.demo.rivals-instruments.row.\(slot)"
            )
        }
    }

    /// The primary rival for one chart category and direction.
    ///
    /// - Parameters:
    ///   - instrument: Chart category being rendered.
    ///   - side: Zero for Above, one for Below.
    /// - Returns: The first canonical rival in that direction.
    static func rival(
        instrument: Instrument, side: Int
    ) -> FirstRunDemoPool.RivalEntry? {
        guard let pools = FirstRunDemoPool.instrumentRivals[instrument] else { return nil }
        return side == 0 ? pools.above.first : pools.below.first
    }

    /// Rotates the visible category slice as one 5-second unit.
    private func swap() async {
        await FirstRunDemoSwap.run(
            reduceMotion: reduceMotion,
            fadeOut: { fading = Set(displayedInstruments.indices) },
            update: { rotation.advance() },
            fadeIn: { fading = [] }
        )
    }
}

// MARK: - rivals-detail

/// Ported from `pages/rivals/firstRun/demo/RivalsDetailDemo.tsx`: a rivalry category's
/// song-by-song comparison rows over real catalogue songs (the web's `useDemoSongs`). As on the
/// web, every 5 s the whole card fades out (4 pt drop), some songs swap, the header moves to the
/// next category (Closest Battles → Almost Passed → … → Dominating Them) with its rank data,
/// and the rows restagger in.
struct FirstRunRivalsDetailDemo: View {
    var body: some View {
        FirstRunCatalogueSongs(count: 3, rotates: true, swapsWhole: true) { songs, session in
            FirstRunRivalsDetailCard(songs: songs, session: session)
        }
        .firstRunDecorative()
    }
}

/// The Rivals detail demo's category header and rows; reads the swap count to pick the
/// category, as the web advances `headerIdx` after each swap.
private struct FirstRunRivalsDetailCard: View {
    let songs: [Song]
    let session: FestivalSession?
    @Environment(\.firstRunSwapTick) private var tick

    var body: some View {
        let categories = FirstRunDemoPool.rivalDetailCategories
        let category = categories[tick % categories.count]
        FestivalGlassSection(category.title, subtitle: category.subtitle) {
            ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                comparisonRow(
                    song, session: session,
                    ranks: category.ranks[index % category.ranks.count]
                )
                    .firstRunStagger(index + 1, interval: FirstRunMotion.detailStaggerSeconds)
            }
        } action: {
            FirstRunViewAllRow(title: ViewAllCta.viewAll)
                .firstRunStagger(songs.count + 1, interval: FirstRunMotion.detailStaggerSeconds)
        }
        // Rows remount after each swap so they restagger in, like the web's `staggerKey`.
        .id(tick)
        .firstRunSwapRow(0, rise: 4)
    }

    @ViewBuilder private func comparisonRow(
        _ song: Song, session: FestivalSession?, ranks: FirstRunDemoPool.RivalComparison
    ) -> some View {
        let comparison = FirstRunRivalsDetailComparison.make(song: song, ranks: ranks)
        if let session {
            RivalSongRowContent(
                song: comparison,
                albumArt: song.albumArt,
                session: session,
                playerName: "You",
                rivalName: FirstRunRivalDemoCopy.headToHeadRival
            )
        } else {
            FirstRunRivalFallbackRow(song: song, comparison: comparison)
        }
    }
}

/// Stable adapter from a demo song and rank sample to the production comparison model.
private enum FirstRunRivalsDetailComparison {
    /// Builds one production comparison without substituting a synthetic song title.
    ///
    /// - Parameters:
    ///   - song: Catalogue or placeholder song.
    ///   - ranks: Category-specific rank and instrument sample.
    /// - Returns: A canonical row model.
    static func make(
        song: Song, ranks: FirstRunDemoPool.RivalComparison
    ) -> RivalSongComparison {
        RivalSongComparison(
            songId: song.songId,
            title: song.isFirstRunPlaceholder ? nil : song.title,
            artist: song.isFirstRunPlaceholder ? nil : song.artist,
            instrument: ranks.instrument.rawValue,
            userRank: ranks.userRank,
            rivalRank: ranks.rivalRank,
            rankDelta: ranks.rivalRank - ranks.userRank,
            userScore: ranks.userScore,
            rivalScore: ranks.rivalScore
        )
    }
}

/// Production-shaped fallback used only while the catalogue-backed session is unavailable.
private struct FirstRunRivalFallbackRow: View {
    let song: Song
    let comparison: RivalSongComparison
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let deltaColor: Color = comparison.rankDelta == 0
            ? FestivalText.primary
            : (
                comparison.rankDelta > 0
                    ? BrandTokens.statusGreen
                    : RivalStatusText.readable(BrandTokens.statusRed)
            )
        HStack(spacing: 12) {
            VStack(spacing: 6) {
                FirstRunSongArt(song: song, session: nil)
                if let instrument = Instrument(rawValue: comparison.instrument) {
                    InstrumentIcon(instrument, size: 22)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                MarqueeText(song.title).font(.subheadline.weight(.semibold))
                    .foregroundStyle(FestivalText.primary)
                    .lineLimit(1)
                    .firstRunRedacted(song)
                standingPills
            }
            Spacer(minLength: 8)
            let magnitude = abs(comparison.rankDelta)
            VStack(spacing: 0) {
                Image(
                    systemName: comparison.rankDelta == 0
                        ? "equal"
                        : (comparison.rankDelta > 0 ? "arrow.up" : "arrow.down")
                )
                    .font(.caption.weight(.bold))
                Text("\(magnitude)")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(deltaColor)
            .frame(minWidth: 28)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            RivalSongRowContent.accessibilityLabel(
                for: comparison, rivalName: FirstRunRivalDemoCopy.headToHeadRival
            )
        )
    }

    @ViewBuilder private var standingPills: some View {
        let standing = RivalSongStanding(rankDelta: comparison.rankDelta)
        let player = RivalStatusPill(
            "#\(comparison.userRank) You", tint: standing.playerTint
        )
        let rival = RivalStatusPill(
            "#\(comparison.rivalRank) \(FirstRunRivalDemoCopy.headToHeadRival)",
            tint: standing.rivalTint
        )
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                player.fixedSize(horizontal: false, vertical: true)
                rival.fixedSize(horizontal: false, vertical: true)
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    player
                    rival
                }
                VStack(alignment: .leading, spacing: 4) {
                    player
                    rival
                }
            }
        }
    }
}
