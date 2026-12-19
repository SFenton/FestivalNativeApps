import SwiftUI
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Load state

/// Explicit loading/loaded/failed state for one independently fetched Rivals section.
///
/// Each instrument/scope section owns its own instance (rather than the whole
/// page sharing one), mirroring the web's per-instrument `useQueries` — one
/// slow or failed instrument never blocks the others from rendering.
enum RivalsLoadState<Value> {
    case loading
    case loaded(Value)
    case failed(ServiceIssue)
}

// MARK: - Visible instruments

/// Reads the same nine per-instrument `@AppStorage` Settings switches as
/// `FestivalRootView`/`SettingsScreen` (`fst.settings.show*`), so Rivals/Compete
/// hide instruments the way Songs and the tab bar already do. Duplicated rather
/// than shared because those keys live in Lane A/Settings-owned files this lane
/// does not edit; the storage keys themselves are the shared contract.
struct VisibleInstrumentsReader: DynamicProperty {
    @AppStorage("fst.settings.showLead") private var showLead = true
    @AppStorage("fst.settings.showBass") private var showBass = true
    @AppStorage("fst.settings.showDrums") private var showDrums = true
    @AppStorage("fst.settings.showVocals") private var showVocals = true
    @AppStorage("fst.settings.showProLead") private var showProLead = true
    @AppStorage("fst.settings.showProBass") private var showProBass = true
    @AppStorage("fst.settings.showKaraoke") private var showKaraoke = true
    @AppStorage("fst.settings.showProCymbals") private var showProCymbals = true
    @AppStorage("fst.settings.showProDrums") private var showProDrums = true

    /// Saved-visible charts in the source's stable nine-instrument order.
    var instruments: [Instrument] {
        let flags: [(Instrument, Bool)] = [
            (.lead, showLead), (.bass, showBass), (.drums, showDrums), (.vocals, showVocals),
            (.proLead, showProLead), (.proBass, showProBass), (.karaoke, showKaraoke),
            (.proCymbals, showProCymbals), (.proDrums, showProDrums),
        ]
        return flags.filter(\.1).map(\.0)
    }
}

// MARK: - No player selected

/// Shared empty state for every player-only Rivals/Compete surface.
struct RivalsChooseProfileState: View {
    let action: () -> Void

    var body: some View {
        FestivalEmptyState(
            "No Player Selected", systemImage: "person.crop.circle.badge.questionmark",
            subtitle: "Choose a profile to see your rivals.",
            accessibilityIdentifier: "fst.rivals.chooseProfile"
        ) {
            Button("Choose Profile", action: action)
                .festivalProminentButton()
        }
    }
}

// MARK: - Rival row content

/// Flat row content for one rival, meant to sit inside a `FestivalGlassSection`
/// card (per `.agents/design/apple/liquid-glass.md`: Rivals groups get one material
/// card per group, with flat rows inside — never a card per row).
///
/// Field placement mirrors the web's `RivalRow.tsx`, including its slightly
/// surprising pairing: the "Ahead" pill shows `behindCount` and the "Behind"
/// pill shows `aheadCount` (both counts are from the rival's own perspective in
/// the wire payload). Unlike the web, it omits the trailing "N shared" count,
/// which is always ahead + behind (issue #40).
///
/// At accessibility text sizes the pills stack and wrapped text stays leading-aligned
/// (#411: side by side at AX5 they split "ahead" as "ahea/d", and the link's label
/// centred the wrapped name).
struct RivalRowContent<Rival: RivalRowDisplayable>: View {
    let rival: Rival
    let direction: RivalDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.rivalRowGated) private var isGated

    private var name: String { rival.displayName ?? "Unknown Player" }
    private var copy: RivalRowCopy { RivalRowCopy(name: rival.displayName, behindCount: rival.behindCount, aheadCount: rival.aheadCount) }

    /// Ahead/behind pill layout: a row, or a column at accessibility sizes (as
    /// ``RivalSongRowContent``'s rank comparison).
    private var pillLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Circle()
                .fill(direction == .below ? BrandTokens.statusGreen : BrandTokens.statusRed)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                MarqueeText(name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(BrandTokens.textPrimary)
                    .lineLimit(1)
                pillLayout {
                    RivalStatusPill(copy.aheadPill, tint: BrandTokens.statusGreen)
                    RivalStatusPill(copy.behindPill, tint: BrandTokens.statusRed)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward")
                .font(.caption.weight(.semibold))
                .foregroundStyle(FestivalText.deemphasized)
                .opacity(isGated ? 0 : 1)
        }
        // The row link's label centres wrapped text by default.
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(copy.accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isGated ? "Player profile is available when online." : "")
    }
}

private struct RivalRowGatedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var rivalRowGated: Bool {
        get { self[RivalRowGatedKey.self] }
        set { self[RivalRowGatedKey.self] = newValue }
    }
}

/// Keeps a rival row's identity while gating absent offline profiles.
struct RivalProfileLink<Label: View>: View {
    let session: FestivalSession
    let accountId: String
    let route: AppRoute
    let label: Label
    @State private var allowed = true

    init(session: FestivalSession, accountId: String, route: AppRoute, @ViewBuilder label: () -> Label) {
        self.session = session
        self.accountId = accountId
        self.route = route
        self.label = label()
    }

    var body: some View {
        ListDetailLink(value: route) { label.environment(\.rivalRowGated, !allowed) }
            .disabled(!allowed)
            .task(id: session.syncToken(for: [.offlineData])) {
                allowed = await session.dataRouter.allowsProfile(accountId)
            }
    }
}

// MARK: - Rival row copy

/// The words on a hub rival row, shared by the SwiftUI row and the UIKit port: the pairing
/// of "ahead" with `behindCount` (and "behind" with `aheadCount`) lives here once.
struct RivalRowCopy: Equatable, Sendable {
    /// Display name, "Unknown Player" when the service sent none.
    let name: String
    /// The rival's `behindCount` (shown as the "ahead" pill).
    let behindCount: Int
    /// The rival's `aheadCount` (shown as the "behind" pill).
    let aheadCount: Int

    /// Creates the copy.
    ///
    /// - Parameters:
    ///   - name: The rival's display name, if known.
    ///   - behindCount: The wire payload's `behindCount`.
    ///   - aheadCount: The wire payload's `aheadCount`.
    init(name: String?, behindCount: Int, aheadCount: Int) {
        self.name = name ?? "Unknown Player"
        self.behindCount = behindCount
        self.aheadCount = aheadCount
    }

    /// The green pill, e.g. "12 Ahead".
    var aheadPill: String { "\(behindCount) Ahead" }
    /// The red pill, e.g. "3 Behind".
    var behindPill: String { "\(aheadCount) Behind" }
    /// The row's single VoiceOver label.
    var accessibilityLabel: String { "\(name), \(behindCount) songs ahead, \(aheadCount) songs behind" }
}

// MARK: - Rival status pill

/// The red/green capsule every Rivals card draws its standing in (pattern `rival-rows` R2):
/// the hub rows' "N Ahead" / "N Behind" counts and the song rows' "#rank Name" sides.
///
/// The text always carries the meaning, so colour is never the only signal (HIG Color:
/// "Avoid relying solely on color"); red text uses ``RivalStatusText/readable(_:)``.
struct RivalStatusPill: View {
    /// Visible label.
    let text: String
    /// Status tint: `BrandTokens.statusGreen`, `BrandTokens.statusRed` or a neutral text colour.
    let tint: Color
    /// Keep the label on one line with tail ellipsis and monospaced digits (song comparison pills).
    var singleLine: Bool = false
    /// Expand the capsule to fill its proposed width with leading-aligned text (equal-width chips).
    var fillsWidth: Bool = false

    /// Create a pill.
    ///
    /// - Parameters:
    ///   - text: Visible label.
    ///   - tint: Status tint for the fill, stroke and (readable) text.
    ///   - singleLine: Keep the label on one line with tail truncation.
    ///   - fillsWidth: Fill the container's proposed width with leading alignment.
    init(_ text: String, tint: Color, singleLine: Bool = false, fillsWidth: Bool = false) {
        self.text = text
        self.tint = tint
        self.singleLine = singleLine
        self.fillsWidth = fillsWidth
    }

    var body: some View {
        Text(text)
            .font(singleLine ? .caption2.weight(.semibold).monospacedDigit() : .caption2.weight(.semibold))
            .lineLimit(singleLine ? 1 : nil)
            .truncationMode(.tail)
            .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(RivalStatusText.readable(tint))
            .background(tint.opacity(0.16), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(0.4), lineWidth: 1))
    }
}

// MARK: - Equal-width standing pill sizing

/// Shared single-line chip-width benchmark across all rows in a Rivals card or page so
/// every player/rival standing pill renders at the same width and row layout.
struct RivalPillWidthBenchmark: Equatable, Sendable {
    /// Widest player pill sample text in scope (for example `"#888 SFentonX"`).
    let playerSample: String
    /// Widest rival pill sample text in scope (for example `"#888 Fixture Rival Golf"`).
    let rivalSample: String

    /// Builds a benchmark from song comparisons sharing the same player and rival.
    ///
    /// - Parameters:
    ///   - playerName: Selected player's display name.
    ///   - rivalName: Rival's display name.
    ///   - songs: Comparisons whose maximum ranks size the pills across every row and card.
    init(playerName: String, rivalName: String, songs: [RivalSongComparison]) {
        self.init(
            playerName: playerName,
            rivalName: rivalName,
            maxUserRank: songs.map(\.userRank).max() ?? 1,
            maxRivalRank: songs.map(\.rivalRank).max() ?? 1
        )
    }

    /// Builds a benchmark from explicit maximum ranks.
    ///
    /// - Parameters:
    ///   - playerName: Selected player's display name.
    ///   - rivalName: Rival's display name.
    ///   - maxUserRank: Largest player rank in scope.
    ///   - maxRivalRank: Largest rival rank in scope.
    init(playerName: String, rivalName: String, maxUserRank: Int, maxRivalRank: Int) {
        self.playerSample = Self.sample(maxRank: maxUserRank, name: playerName)
        self.rivalSample = Self.sample(maxRank: maxRivalRank, name: rivalName)
    }

    /// Shared benchmark across every rotating category in the First Run Head-to-Head demo.
    static var firstRunHeadToHead: RivalPillWidthBenchmark {
        let ranks = FirstRunDemoPool.rivalDetailCategories.flatMap(\.ranks)
        return RivalPillWidthBenchmark(
            playerName: "You",
            rivalName: FirstRunRivalDemoCopy.headToHeadRival,
            maxUserRank: ranks.map(\.userRank).max() ?? 1,
            maxRivalRank: ranks.map(\.rivalRank).max() ?? 1
        )
    }

    private static func sample(maxRank: Int, name: String) -> String {
        let digits = max(1, String(max(0, maxRank)).count)
        return "#\(String(repeating: "8", count: digits)) \(name)"
    }
}

/// Marks invisible benchmark pills inside ``RivalStandingPillsLayout`` so they contribute to
/// the shared equal width without rendering or occupying placed space.
private struct RivalPillBenchmarkKey: LayoutValueKey {
    static let defaultValue = false
}

/// Places the player and rival standing pills in one horizontal row when both fit at their
/// shared equal single-line width, or two stacked rows otherwise, capping each pill at the
/// available width so long names truncate with a tail ellipsis and never wrap.
struct RivalStandingPillsLayout: Layout {
    /// Horizontal gap between pills in one-row layout.
    static let horizontalSpacing: CGFloat = 6
    /// Vertical gap between pills in two-row layout.
    static let verticalSpacing: CGFloat = 4

    private struct Metrics {
        let singleRow: Bool
        let pillWidth: CGFloat
        let pillHeight: CGFloat
        let totalSize: CGSize
    }

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
        computeMetrics(proposal: proposal, subviews: subviews).totalSize
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let metrics = computeMetrics(
            proposal: ProposedViewSize(width: bounds.width, height: proposal.height),
            subviews: subviews
        )
        let visible = subviews.filter { !$0[RivalPillBenchmarkKey.self] }
        for subview in subviews where subview[RivalPillBenchmarkKey.self] {
            subview.place(at: bounds.origin, proposal: .zero)
        }
        guard !visible.isEmpty else { return }
        if metrics.singleRow {
            var x = bounds.minX
            for subview in visible {
                subview.place(
                    at: CGPoint(x: x, y: bounds.midY),
                    anchor: .leading,
                    proposal: ProposedViewSize(width: metrics.pillWidth, height: metrics.pillHeight)
                )
                x += metrics.pillWidth + Self.horizontalSpacing
            }
        } else {
            var y = bounds.minY
            for subview in visible {
                subview.place(
                    at: CGPoint(x: bounds.minX, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: metrics.pillWidth, height: metrics.pillHeight)
                )
                y += metrics.pillHeight + Self.verticalSpacing
            }
        }
    }

    private func computeMetrics(proposal: ProposedViewSize, subviews: Subviews) -> Metrics {
        let visible = subviews.filter { !$0[RivalPillBenchmarkKey.self] }
        guard !visible.isEmpty else {
            return Metrics(singleRow: true, pillWidth: 0, pillHeight: 0, totalSize: .zero)
        }
        let allSizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let needed = ceil(allSizes.map(\.width).max() ?? 0)
        let pillHeight = ceil(visible.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
        let count = CGFloat(visible.count)
        let horizontalGaps = Self.horizontalSpacing * max(0, count - 1)
        let verticalGaps = Self.verticalSpacing * max(0, count - 1)
        let available = proposal.width.map { max(0, $0) }
        let fitsOneRow: Bool
        if let available {
            fitsOneRow = (count * needed + horizontalGaps) <= available + 0.5
        } else {
            fitsOneRow = true
        }
        let pillWidth: CGFloat
        if fitsOneRow {
            pillWidth = needed
        } else if let available {
            pillWidth = min(needed, available)
        } else {
            pillWidth = needed
        }
        let totalWidth = fitsOneRow ? (count * pillWidth + horizontalGaps) : pillWidth
        let totalHeight = fitsOneRow ? pillHeight : (count * pillHeight + verticalGaps)
        return Metrics(
            singleRow: fitsOneRow,
            pillWidth: pillWidth,
            pillHeight: pillHeight,
            totalSize: CGSize(width: totalWidth, height: totalHeight)
        )
    }
}

/// Equal-width single-line player and rival standing pills shared by ``RivalSongRowContent``
/// and First Run fallbacks.
struct RivalStandingPills: View {
    let playerText: String
    let rivalText: String
    let standing: RivalSongStanding
    var benchmark: RivalPillWidthBenchmark? = nil

    var body: some View {
        RivalStandingPillsLayout {
            RivalStatusPill(playerText, tint: standing.playerTint, singleLine: true, fillsWidth: true)
            RivalStatusPill(rivalText, tint: standing.rivalTint, singleLine: true, fillsWidth: true)
            if let benchmark {
                RivalStatusPill(benchmark.playerSample, tint: standing.playerTint, singleLine: true, fillsWidth: true)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .layoutValue(key: RivalPillBenchmarkKey.self, value: true)
                RivalStatusPill(benchmark.rivalSample, tint: standing.rivalTint, singleLine: true, fillsWidth: true)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .layoutValue(key: RivalPillBenchmarkKey.self, value: true)
            }
        }
    }
}

// MARK: - Rival song standing

/// Who leads one shared song, from ``RivalSongComparison/rankDelta`` (positive: the player
/// has the better rank).
enum RivalSongStanding: Equatable {
    case playerAhead
    case rivalAhead
    case tied

    /// Classify a rank delta.
    ///
    /// - Parameter rankDelta: The comparison's `rankDelta`.
    init(rankDelta: Int) {
        self = rankDelta > 0 ? .playerAhead : (rankDelta < 0 ? .rivalAhead : .tied)
    }

    /// Pill tint for the player's side: green when ahead, red when behind, neutral when tied.
    var playerTint: Color {
        switch self {
        case .playerAhead: BrandTokens.statusGreen
        case .rivalAhead: BrandTokens.statusRed
        case .tied: FestivalText.primary
        }
    }

    /// Pill tint for the rival's side, the mirror of ``playerTint``.
    var rivalTint: Color {
        switch self {
        case .playerAhead: BrandTokens.statusRed
        case .rivalAhead: BrandTokens.statusGreen
        case .tied: FestivalText.primary
        }
    }

    /// Spoken leader phrase for the row's VoiceOver label.
    ///
    /// - Parameter rivalName: Rival display name.
    /// - Returns: "you lead", "<rival> leads" or "tied".
    func spokenLeader(rivalName: String) -> String {
        switch self {
        case .playerAhead: "you lead"
        case .rivalAhead: "\(rivalName) leads"
        case .tied: "tied"
        }
    }
}

/// "View All Rivals" link that ends a rivals preview card (#41): the shared
/// ``PurpleActionLink`` that Rival Detail's category cards and "View Full Leaderboard"
/// also draw, passed as the card's `action` so it sits inside the card after the last
/// row (#382), where the web's shared `viewAllButton` follows its rows.
struct RivalsViewAllButton: View {
    /// Full rivals list to push.
    let route: AppRoute
    /// Per-section `…view-all` accessibility identifier.
    let identifier: String
    /// Card title spoken after the label ("View All Rivals, Lead Rivals"; view-all-cta R4).
    var card: String? = nil

    var body: some View {
        PurpleActionLink(
            title: ViewAllCta.viewAllRivals, route: route, identifier: identifier, card: card
        )
    }
}

// MARK: - Rival song row content

/// Flat row content comparing one shared song between the player and a rival
/// (pattern `rival-rows`): Rival Detail category cards, Rivalry and the Duo category cards.
///
/// The leading column shows the song's album art (the shared ``ArtworkTile``), above the
/// instrument icon when there is one; the column is vertically centred, so art alone sits
/// in the middle of the row (owner, #558). The bottom line is the player's and the rival's
/// "#rank Name" as ``RivalStatusPill``s, green for the side that leads and red for the
/// side behind (agent decision #558, rival-rows R3).
struct RivalSongRowContent: View {
    /// Album art edge, the native song rows' 44 pt (Songs, Suggestions, Search).
    static let artSize: CGFloat = 44

    let song: RivalSongComparison
    /// Catalogue artwork path for the song, or nil for the placeholder.
    let albumArt: String?
    /// Shared session whose bounded artwork caches draw the art.
    let session: FestivalSession
    let playerName: String
    let rivalName: String
    /// Shared width benchmark across sibling cards/rows; nil sizes to this row's two pills.
    var pillBenchmark: RivalPillWidthBenchmark? = nil
    /// Decoded art for hosted visual tests; nil loads `albumArt`.
    var previewArtwork: CGImage? = nil

    private var instrument: Instrument? { Instrument(rawValue: song.instrument) }
    private var standing: RivalSongStanding { RivalSongStanding(rankDelta: song.rankDelta) }

    /// The row's single VoiceOver label: song, instrument, both ranks and who leads.
    ///
    /// The instrument is spoken, like the web icon's alt text, because a combo scope lists one
    /// song once per instrument (#444); an unknown chart is left out.
    ///
    /// - Parameters:
    ///   - song: The comparison.
    ///   - rivalName: Rival display name.
    /// - Returns: For example "Song, Lead, you rank 12, Rival ranks 13, you lead".
    nonisolated static func accessibilityLabel(for song: RivalSongComparison, rivalName: String) -> String {
        let instrumentPart = Instrument(rawValue: song.instrument).map { ", \($0.label)" } ?? ""
        return "\(song.title ?? song.songId)\(instrumentPart), you rank \(song.userRank), "
            + "\(rivalName) ranks \(song.rivalRank), "
            + RivalSongStanding(rankDelta: song.rankDelta).spokenLeader(rivalName: rivalName)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            leadingColumn
            VStack(alignment: .leading, spacing: 4) {
                MarqueeText(song.title ?? song.songId)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(BrandTokens.textPrimary)
                    .lineLimit(1)
                if let artist = song.artist {
                    MarqueeText(artist)
                        .font(.caption)
                        .foregroundStyle(FestivalText.primary)
                        .lineLimit(1)
                }
                standingPills
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 8)
            deltaBadge
        }
        // The row link's label centres wrapped text by default (#411).
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.accessibilityLabel(for: song, rivalName: rivalName))
    }

    /// Album art, with the instrument icon under it when the chart is known.
    private var leadingColumn: some View {
        VStack(spacing: 6) {
            ArtworkTile(raw: albumArt, session: session, size: Self.artSize, previewImage: previewArtwork)
                .id(albumArt)
                .accessibilityHidden(true)
            if let instrument {
                InstrumentIcon(instrument, size: 22)
            }
        }
    }

    /// "#rank Name" pills for both sides: equal width across rows/cards, one row when both
    /// fit without truncation, two rows otherwise, single line with tail ellipsis (never wraps).
    private var standingPills: some View {
        RivalStandingPills(
            playerText: "#\(song.userRank) \(playerName)",
            rivalText: "#\(song.rivalRank) \(rivalName)",
            standing: standing,
            benchmark: pillBenchmark
        )
    }

    @ViewBuilder private var deltaBadge: some View {
        let magnitude = abs(song.rankDelta)
        let color: Color = song.rankDelta == 0
            ? FestivalText.primary
            : (song.rankDelta > 0 ? BrandTokens.statusGreen : BrandTokens.statusRed)
        VStack(spacing: 0) {
            Image(systemName: song.rankDelta == 0 ? "equal" : (song.rankDelta > 0 ? "arrow.up" : "arrow.down"))
                .font(.caption.weight(.bold))
            Text("\(magnitude)")
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(RivalStatusText.readable(color))
        .frame(minWidth: 28)
    }
}

/// Text colours for the rivals status tints.
///
/// `BrandTokens.statusRed` (198, 40, 40) as caption text on the dark cards measured
/// 2.6–3.0:1 rendered on iPad (the audit's "behind" pills and rank-drop deltas), below
/// WCAG AA 4.5:1 for small text (HIG Accessibility). The red pill keeps its tinted fill
/// and stroke; only its text uses a lighter red (≈ 6.5:1). Green already passes.
enum RivalStatusText {
    /// Lighter red for text on dark surfaces.
    static let red = Color(.sRGB, red: 1.0, green: 0.45, blue: 0.45, opacity: 1)

    /// The readable text colour for a status tint.
    ///
    /// - Parameter tint: A status tint (or any other colour, returned unchanged).
    /// - Returns: ``red`` for `BrandTokens.statusRed`, else `tint`.
    static func readable(_ tint: Color) -> Color {
        tint == BrandTokens.statusRed ? red : tint
    }
}
