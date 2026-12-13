import SwiftUI
import Charts
import FestivalCore
import FestivalDesign

// MARK: - songinfo-chart

/// Ported from `pages/songinfo/firstRun/demo/ChartDemo.tsx`: accuracy bars (gold when full
/// combo, an accuracy-ramp tint otherwise) with each bar's score annotated above it.
struct FirstRunSongInfoChartDemo: View {
    @State private var selectedInstrument: Instrument? = .lead
    @State private var presentationDate = Date()
    @FirstRunReduceMotion private var reduceMotion
    @AppStorage("fst.settings.showLead") private var showLead = true
    @AppStorage("fst.settings.showBass") private var showBass = true
    @AppStorage("fst.settings.showDrums") private var showDrums = true
    @AppStorage("fst.settings.showVocals") private var showVocals = true
    @AppStorage("fst.settings.showProLead") private var showProLead = true
    @AppStorage("fst.settings.showProBass") private var showProBass = true
    @AppStorage("fst.settings.showKaraoke") private var showKaraoke = true
    @AppStorage("fst.settings.showProCymbals") private var showProCymbals = true
    @AppStorage("fst.settings.showProDrums") private var showProDrums = true

    var body: some View {
        VStack(spacing: 10) {
            InstrumentSelector(
                instruments: visibleInstruments,
                selected: $selectedInstrument,
                required: true,
                look: .graph,
                identifier: "fst.first-run.demo.songinfo-chart"
            ) {
                EmptyView()
            }
            chart
            legend
        }
        .padding(14)
        .festivalCard(cornerRadius: 16)
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.18),
            value: currentInstrument
        )
        .onChange(of: visibleInstruments) { _, instruments in
            if !instruments.contains(currentInstrument) {
                selectedInstrument = instruments.first
            }
        }
        .onAppear {
            if !visibleInstruments.contains(currentInstrument) {
                selectedInstrument = visibleInstruments.first
            }
        }
    }

    /// The Settings-visible instrument order, with the standard chart fallback.
    private var visibleInstruments: [Instrument] {
        let toggles: [(Instrument, Bool)] = [
            (.lead, showLead), (.bass, showBass), (.drums, showDrums),
            (.vocals, showVocals), (.proLead, showProLead),
            (.proBass, showProBass), (.karaoke, showKaraoke),
            (.proCymbals, showProCymbals), (.proDrums, showProDrums),
        ]
        let visible = toggles.filter(\.1).map(\.0)
        return visible.isEmpty ? [.lead, .bass, .drums, .vocals] : visible
    }

    /// Effective instrument after Settings hides the stored selection.
    private var currentInstrument: Instrument {
        selectedInstrument.flatMap { visibleInstruments.contains($0) ? $0 : nil }
            ?? visibleInstruments[0]
    }

    /// The instrument-specific plot, decorative because its controls carry the lesson.
    private var chart: some View {
        let entries = FirstRunDemoPool.chartHistory(
            for: currentInstrument, now: presentationDate
        )
        return Chart(Array(entries.enumerated()), id: \.offset) { item in
            let entry = item.element
            let accuracy = SongScoreHistoryModel.accuracyPercent(entry)
            let fullCombo = SongScoreHistoryModel.isGold(entry)
            BarMark(
                x: .value("Date", SongScoreHistoryChartMath.dateLabel(entry)),
                y: .value("Accuracy", accuracy)
            )
            .foregroundStyle(firstRunAccuracyTint(
                accuracy, isFullCombo: fullCombo
            ))
            .cornerRadius(4)
            .annotation(position: .top) {
                Text(entry.newScore.formatted())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(FestivalText.primary)
            }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis { AxisMarks(position: .leading) }
        .frame(height: 150)
        .accessibilityHidden(true)
    }

    private var legend: some View {
        HStack(spacing: 16) {
            legendItem("Accuracy", BrandTokens.accentBlue)
            legendItem("Full Combo", BrandTokens.gold)
        }
        .font(.caption2)
        .foregroundStyle(FestivalText.deemphasized)
    }

    private func legendItem(_ label: String, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 10, height: 10)
            Text(label)
        }
    }
}

// MARK: - songinfo-bar-select

/// Ported from `pages/songinfo/firstRun/demo/BarSelectDemo.tsx`: the same chart with one bar
/// selected (a purple selection stroke) and its details in a card below. As on the web, every
/// 2.5 s the card fades out over 300 ms, the selection moves to the next bar and the card
/// fades back in.
struct FirstRunSongInfoBarSelectDemo: View {
    private static let barWidth: CGFloat = 28
    private var points: [FirstRunDemoPool.ScorePoint] { FirstRunDemoPool.scoreHistory }
    private var selected: FirstRunDemoPool.ScorePoint { points[selectedIndex % points.count] }

    @FirstRunReduceMotion private var reduceMotion
    @State private var selectedIndex = 0
    @State private var fading: Set<Int> = []

    var body: some View {
        VStack(spacing: 10) {
            Chart(points) { point in
                BarMark(
                    x: .value("Date", point.label), y: .value("Accuracy", point.accuracy),
                    width: .fixed(Self.barWidth)
                )
                .foregroundStyle(firstRunAccuracyTint(point.accuracy, isFullCombo: point.isFullCombo))
                .cornerRadius(4)
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(position: .leading) }
            .frame(height: 120)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    selectionStroke(proxy: proxy, geometry: geometry)
                }
            }
            HStack(spacing: 16) {
                Text(selected.label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(FestivalText.primary)
                Spacer(minLength: 0)
                Text(selected.score.formatted())
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(FestivalText.primary)
                Text("\(Int(selected.accuracy))%")
                    .font(.subheadline)
                    .foregroundStyle(FestivalText.primary)
                if selected.isFullCombo {
                    FirstRunStar(gold: true, size: 16)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(BrandTokens.accentPurple.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
            .firstRunSwapRow(0)
        }
        .padding(14)
        .festivalCard(cornerRadius: 16)
        .environment(\.firstRunFadingRows, fading)
        .firstRunDecorative()
        .firstRunDemoTicker(every: FirstRunDemoTiming.barSelectInterval) { await swap() }
    }

    /// The selected bar's purple outline, placed from the chart's own scales.
    @ViewBuilder
    private func selectionStroke(proxy: ChartProxy, geometry: GeometryProxy) -> some View {
        if let plot = proxy.plotFrame,
           let x = proxy.position(forX: selected.label),
           let top = proxy.position(forY: selected.accuracy),
           let bottom = proxy.position(forY: 0.0) {
            let frame = geometry[plot]
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(BrandTokens.accentPurple, lineWidth: 2)
                .frame(width: Self.barWidth + 4, height: max(0, bottom - top) + 4)
                .position(x: frame.minX + x, y: frame.minY + (top + bottom) / 2)
                // The selection jumps, as on the web; it never slides between bars.
                .transaction { $0.animation = nil }
        }
    }

    private func swap() async {
        await FirstRunDemoSwap.run(
            reduceMotion: reduceMotion, seconds: FirstRunDemoTiming.barSelectFadeSeconds,
            fadeOut: { fading = [0] },
            update: { selectedIndex = (selectedIndex + 1) % points.count },
            fadeIn: { fading = [] }
        )
    }
}

// MARK: - songinfo-view-all

/// Ported from `pages/songinfo/firstRun/demo/ViewAllDemo.tsx`: Song Detail's real Score
/// History rows (``ScoreHistoryListRow``), the last row faded like the web's bottom mask, and
/// the page's pulsing **View All Scores** button ending the card.
struct FirstRunSongInfoViewAllDemo: View {
    var body: some View {
        // Entries of one card ending with View All, like Song Detail's Score History card
        // (#381, #382).
        FestivalGlassSection(rows: .flush(separatorInset: 14)) {
            ForEach(Array(FirstRunDemoPool.ownHistory.enumerated()), id: \.offset) { index, entry in
                ScoreHistoryListRow(entry: entry, isBest: index == 0)
                    .opacity(index == FirstRunDemoPool.ownHistory.count - 1 ? 0.45 : 1)
                    .firstRunStagger(index)
            }
        } action: {
            FirstRunViewAllRow(title: ViewAllCta.viewAllScores)
                .firstRunStagger(FirstRunDemoPool.ownHistory.count)
        }
        .leaderboardSectionColumns(.scoreHistory(FirstRunDemoPool.ownHistory.map(\.newScore)))
        .firstRunDecorative()
    }
}

// MARK: - songinfo-top-scores

/// Ported from `pages/songinfo/firstRun/demo/TopScoresDemo.tsx`: the instrument's top leaderboard
/// entries with a pulsing "View Full Leaderboard" row.
struct FirstRunSongInfoTopScoresDemo: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FirstRunInstrumentHeader(instrument: .lead)
                .firstRunStagger(0)
            // The Song Detail card's real rows (`SongLeaderboardEntryRow`, operator batch 7)
            // in the same flush group card as the real preview (#381).
            FestivalGlassSection(rows: .flush(separatorInset: 14)) {
                ForEach(Array(FirstRunDemoPool.topScores.enumerated()), id: \.element.id) { index, entry in
                    SongLeaderboardEntryRow(entry: LeaderboardEntry(
                        accountId: "fre-\(entry.rank)", displayName: entry.name,
                        score: entry.score, rank: entry.rank,
                        accuracy: Double(entry.accuracyPercent) * 10_000,
                        isFullCombo: entry.isFullCombo, stars: entry.isFullCombo ? 6 : 5,
                        season: nil, difficulty: nil
                    ))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .firstRunStagger(index + 1)
                }
            } action: {
                FirstRunViewAllRow(title: ViewAllCta.viewFullLeaderboard)
                    .firstRunStagger(FirstRunDemoPool.topScores.count + 1)
            }
        }
        .firstRunDecorative()
    }
}

// MARK: - songinfo-paths

/// Ported from `pages/songinfo/firstRun/demo/PathPreviewDemo.tsx`: the Paths sheet's real
/// Instrument, Difficulty and View menus (``SongPathsSelectorRow``, inert) below the sheet's
/// path area. The web loads a real chart image over the network; a demo never does, so the
/// path area is a still placeholder. As on the web, the selectors fade in first and the path
/// area one step later.
struct FirstRunSongInfoPathsDemo: View {
    /// The web demo's four instruments, Lead selected.
    static let instruments: [Instrument] = [.lead, .bass, .drums, .vocals]

    var body: some View {
        VStack(spacing: 10) {
            pathArea
                .firstRunStagger(1)
            SongPathsSelectorRow(
                instrument: .constant(.lead), difficulty: .constant(.expert),
                viewMode: .constant(.image), instruments: Self.instruments,
                songUsesKeyboardIcon: false, isIllustration: true
            )
            .firstRunStagger(0)
        }
        .padding(14)
        .festivalCard(cornerRadius: 16)
        .allowsHitTesting(false)
        .firstRunDecorative()
    }

    private var pathArea: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(BrandTokens.surfaceMuted)
            .overlay(
                VStack(spacing: 6) {
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                        .font(.title2)
                    Text("Path Preview").font(.caption)
                }
                .foregroundStyle(FestivalText.primary)
            )
            .frame(maxWidth: .infinity, minHeight: 90)
    }
}

// MARK: - Item Shop action (songinfo-shop-button / -new-in-shop / -leaving-tomorrow)

/// Ported from `pages/songinfo/firstRun/demo/{ShopButtonDemo,LeavingTomorrowButtonDemo}.tsx`
/// ("matches the production Song Info header pill/circle exactly"): Song Detail's real Item
/// Shop action beside a catalogue song's header. Like the page (and the web demo's
/// `settings.disableShopHighlighting` gate), the disc breathes green, gold or red only while
/// Shop highlighting is on, and the action is a plain titled button otherwise or in the
/// vertical section bar (``SongDetailShopActionStyle``).
struct FirstRunSongInfoShopPillDemo: View {
    enum Tone { case shop, new, leaving }
    let tone: Tone

    @AppStorage("fst.settings.disableShopHighlighting") private var highlightingDisabled = false
    @AppStorage("fst.accessibility.lessTransparency") private var lessTransparency = false
    @AppStorage("fst.accessibility.moreContrast") private var moreContrast = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.firstRunDemoActive) private var active
    @Environment(\.festivalWindowVisible) private var windowVisible

    private var allowsDecoration: Bool {
        active && windowVisible && !ArtworkNetworkStatus.shared.isConstrained
            && !highlightingDisabled
            && !(reduceTransparency || lessTransparency || moreContrast)
    }

    private var statusTone: ShopStatusTone {
        switch tone {
        case .shop: .inShop
        case .new: .new
        case .leaving: .leaving
        }
    }

    var body: some View {
        FirstRunCatalogueSongs(count: 1) { songs, session in
            HStack(spacing: 12) {
                if let song = songs.first {
                    FirstRunSongArt(song: song, session: allowsDecoration ? session : nil, size: 56)
                    // Song Details' shared header column (song-header R1).
                    SongHeaderText(
                        title: song.title, artist: song.artist, titleFont: .headline, spacing: 2
                    ) { EmptyView() }
                    .firstRunRedacted(song)
                }
                Spacer(minLength: 8)
                action
            }
            .padding(14)
            .festivalCard(cornerRadius: 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .firstRunDecorative()
    }

    private var action: some View {
        FirstRunSongInfoShopCircle(
            tone: statusTone, allowsMotion: allowsDecoration
        )
    }
}

/// A large showcase-only Shop disc that keeps the canonical breathing fill.
private struct FirstRunSongInfoShopCircle: View {
    let tone: ShopStatusTone
    let allowsMotion: Bool

    var body: some View {
        Image(systemName: "bag")
            .font(.system(size: 30, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 68, height: 68)
            .modifier(ShopStatusBreathe(
                tone: tone, allowsMotion: allowsMotion
            ))
            .accessibilityHidden(true)
    }
}
