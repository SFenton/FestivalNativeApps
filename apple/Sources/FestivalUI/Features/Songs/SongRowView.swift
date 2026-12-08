import Foundation
import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - Item Shop decoration

/// The Item Shop list's decoration of the shared Song row (web `ShopPage` renders the
/// Songs `SongRow` with `externalHref` and the red/gold `shopHighlight*` flags).
///
/// The row keeps the Songs surface, art and marquee title/artist line; Shop replaces
/// the profile/score area with its own trailing badge, bag slot and Detail chevron.
struct SongRowShopOffer: Equatable {
    /// Effective New / Leaving Tomorrow badge after Hide Shop / highlighting settings.
    let highlight: ShopHighlight?
    /// A catalogue match opens Song Detail, so the row shows a trailing chevron.
    let navigable: Bool
    /// Leave room for the official bag link the Shop overlays as a sibling action.
    let reservesBag: Bool

    /// Row border pulse: gold for New, red for Leaving Tomorrow, none for a plain
    /// offer (the web passes only the red/gold flags to Shop rows).
    var pulseTone: ShopStatusTone? {
        highlight.map(ShopStatusTone.init(highlight:))
    }
}

/// Resolves which song and decoration one Item Shop offer renders with.
enum ShopRowPolicy {
    /// One Shop list row's inputs for the shared ``SongRowView``.
    struct Row: Equatable {
        /// Catalogue song when matched, otherwise a display-only offer song.
        let song: Song
        /// Matched catalogue song for the in-app Detail link; nil means bag only.
        let detailSong: Song?
        /// Shop-only trailing content and border.
        let decoration: SongRowShopOffer
    }

    /// Pair an offer with its catalogue song and effective Shop highlight.
    ///
    /// - Parameters:
    ///   - offer: Validated public Shop offer.
    ///   - catalogue: Current catalogue songs by ID (empty when that read failed).
    ///   - hidden: The Hide Item Shop setting.
    ///   - highlightingDisabled: The disable-highlighting setting.
    ///   - reservesBag: Whether the bag overlays the row (not at accessibility sizes).
    /// - Returns: The song to draw, the optional Detail target and the decoration.
    static func row(
        for offer: ShopSong, catalogue: [String: Song],
        hidden: Bool, highlightingDisabled: Bool, reservesBag: Bool
    ) -> Row {
        let match = catalogue[offer.songId]
        return Row(
            song: match ?? Song(shopOffer: offer),
            detailSong: match,
            decoration: SongRowShopOffer(
                highlight: ShopPresentationPolicy.highlight(
                    for: offer, hidden: hidden, highlightingDisabled: highlightingDisabled
                ),
                navigable: match != nil,
                reservesBag: reservesBag
            )
        )
    }
}

/// The Item Shop's only visible status glyph: the red Leaving Tomorrow clock circle
/// (web `SongRow` `leavingCircleMobile`, `IoTimerOutline`). Callers add its label and ID.
struct ShopLeavingIndicator: View {
    static let minimumSide: CGFloat = 30

    var body: some View {
        Image(systemName: "clock")
            .font(.subheadline)
            .foregroundStyle(FestivalText.primary)
            .frame(minWidth: Self.minimumSide, minHeight: Self.minimumSide)
            .background(BrandTokens.statusRed, in: Circle())
    }
}

/// Invisible carrier of the Item Shop "New" state on Songs rows, Shop list rows and
/// Shop grid cards.
///
/// The web marks a New song only with the gold outline (`shopHighlightGold`; no chip in
/// `SongRow` or `ShopCard`), so no visible New chip or symbol is drawn (operator
/// 2026-09-28 for Songs; issue #562 for the Shop). This 1 pt clear element keeps the
/// state for VoiceOver, combined into its row, and the stable test identifier.
/// HIG Color: "Avoid relying solely on color … also convey it another way, like text
/// labels".
struct ShopNewStatusMarker: View {
    /// Spoken state, e.g. "New" or "Item Shop: New".
    let label: String
    /// Registered accessibility identifier.
    let identifier: String

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
    }
}

// MARK: - Song row

/// The one Song row shared by Songs, the Item Shop list and first-run demos: art,
/// marquee title/artist line and the Songs row card surface (``festivalRowCard(cornerRadius:)``).
struct SongRowView: View {
    let song: Song
    let instrument: Instrument?
    let session: FestivalSession
    let highContrast: Bool
    let shopHighlight: ShopHighlight?
    /// In the current, publication-matched Shop with highlighting enabled (web
    /// `isShopHighlighted`): pulsing border and the bag icon.
    let inShop: Bool
    let profileChart: Instrument?
    let catalogueObservation: Int?
    let metadata: SongMetadataVisibility
    /// Settings leeway while **Filter Invalid Scores** is on, else nil: the row shows
    /// the player's effective scores (``InvalidScorePolicy``) and the invalid-score
    /// indicator.
    let invalidScoreLeeway: Double?
    /// Charts whose Songs **Over CHOpt Threshold** filter keeps an invalid score raw.
    let overThresholdCharts: Set<Instrument>
    let showInstrumentIcons: Bool
    let visibleInstruments: Set<Instrument>
    let currentSeason: Int?
    let sortMode: SongSortMode
    /// Item Shop list decoration; nil on Songs.
    let shopOffer: SongRowShopOffer?
    let isGuidePreview: Bool
    @AppStorage("fst.settings.enableVisualOrder") private var enableVisualOrder = false
    @AppStorage("fst.settings.songRowVisualOrder")
    private var songRowVisualOrderRaw = SettingsOrder.encode(MetadataField.defaultSongRowOrder)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.songRowsAllowSingleLine) private var allowsSingleLine
    @Environment(\.songRowsAllowProfilePanel) private var allowsProfilePanel
    /// Dynamic Type scale for the profile panel's pill-width estimates.
    @ScaledMetric(relativeTo: .body) private var panelScale: CGFloat = 1
    /// The card's content width, measured only where one-line or split rows are allowed.
    @Environment(\.deviceLayout) private var deviceLayout
    @State private var rowWidth: CGFloat = 0
    /// Row content's window span, measured only when the profile panel may show (its
    /// halves meet at an iPhone Duo fold, `hinge-columns` R1).
    @State private var rowSpan: HorizontalSpan?

    /// Decorate one real Shop offer without turning it into a new navigation action.
    ///
    /// - Parameters:
    ///   - song: Public catalogue row.
    ///   - instrument: Optional currently selected chart.
    ///   - session: Process-scoped artwork loader.
    ///   - highContrast: Explicit content contrast override.
    ///   - shopHighlight: Validated, effectively enabled Shop badge.
    ///   - inShop: Song is in the validated Shop with highlighting enabled.
    ///   - profileChart: First visible chart or explicit Songs chart filter.
    ///   - catalogueObservation: Observed generation for this validated Songs row.
    ///   - metadata: Persisted score-field visibility switches.
    ///   - invalidScoreLeeway: Settings leeway while Filter Invalid Scores is on.
    ///   - overThresholdCharts: Charts whose Over CHOpt Threshold filter is on.
    ///   - showInstrumentIcons: Saved status-chip setting.
    ///   - visibleInstruments: Enabled charts independent of chart availability.
    ///   - currentSeason: Current catalogue season for the inverted season badge.
    ///   - shopOffer: Item Shop list decoration; replaces the profile/score area.
    ///   - isGuidePreview: Whether the row is decorative and must omit live profile data and accessibility stops.
    init(
        song: Song, instrument: Instrument?, session: FestivalSession,
        highContrast: Bool, shopHighlight: ShopHighlight? = nil,
        inShop: Bool = false,
        profileChart: Instrument? = nil,
        catalogueObservation: Int? = nil,
        metadata: SongMetadataVisibility = SongMetadataVisibility(),
        invalidScoreLeeway: Double? = nil,
        overThresholdCharts: Set<Instrument> = [],
        showInstrumentIcons: Bool = true,
        visibleInstruments: Set<Instrument> = Set(Instrument.allCases),
        currentSeason: Int? = nil,
        sortMode: SongSortMode = .title,
        shopOffer: SongRowShopOffer? = nil,
        isGuidePreview: Bool = false
    ) {
        self.song = song
        self.instrument = instrument
        self.session = session
        self.highContrast = highContrast
        self.shopHighlight = shopHighlight
        self.inShop = inShop || shopHighlight != nil
        self.profileChart = profileChart
        self.catalogueObservation = catalogueObservation
        self.metadata = metadata
        self.invalidScoreLeeway = invalidScoreLeeway
        self.overThresholdCharts = overThresholdCharts
        self.showInstrumentIcons = showInstrumentIcons
        self.visibleInstruments = visibleInstruments
        self.currentSeason = currentSeason
        self.sortMode = sortMode
        self.shopOffer = shopOffer
        self.isGuidePreview = isGuidePreview
    }

    /// The shared decisions behind this row (``SongRowPresentation``).
    private var presentation: SongRowPresentation {
        SongRowPresentation(
            song: song, instrument: instrument, session: session, profileChart: profileChart,
            catalogueObservation: catalogueObservation, metadata: metadata,
            invalidScoreLeeway: invalidScoreLeeway, overThresholdCharts: overThresholdCharts,
            showInstrumentIcons: showInstrumentIcons, visibleInstruments: visibleInstruments,
            currentSeason: currentSeason, isShopRow: shopOffer != nil,
            fieldOrder: fieldOrder, sortMode: sortMode, showsProfile: !isGuidePreview
        )
    }

    private var trailingLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
    }

    private var scoreDataCurrent: Bool { presentation.scoreDataCurrent }

    /// Score-field order on this row: the saved Song Row Visual Order only while
    /// Independent Visual Order is on (web `SongsPage.visibleMetadataOrder`).
    private var fieldOrder: [MetadataField] {
        MetadataField.songRowOrder(independent: enableVisualOrder, saved: songRowVisualOrderRaw)
    }

    private var bandScoreDataCurrent: Bool { presentation.bandScoreDataCurrent }

    private var bandFields: [SongMetadataField]? { presentation.bandFields }

    /// Selected-band state under a plain row: loading, unavailable or paused (the
    /// player rows' copy and paused test ID), else the band's pills when it scored
    /// this song; nothing for a song the band hasn't scored.
    ///
    /// - Parameter band: The selected band.
    /// - Returns: The row's band content.
    @ViewBuilder private func bandContent(_ band: SelectedBandIdentity) -> some View {
        switch session.bandLoadState {
        case .loading:
            Label("Loading \(band.displayName)'s scores", systemImage: "hourglass")
                .font(.footnote)
                .foregroundStyle(FestivalText.primary)
                .accessibilityIdentifier("fst.songs.band-summary.\(song.songId)")
        case .failed:
            Label("Band scores unavailable", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(BrandTokens.gold)
                .accessibilityIdentifier("fst.songs.band-summary.\(song.songId)")
        case .available where !bandScoreDataCurrent:
            Label("Band scores paused until songs update", systemImage: "pause.circle")
                .font(.footnote)
                .foregroundStyle(BrandTokens.gold)
                .accessibilityIdentifier("fst.songs.profile-paused-row.\(song.songId)")
        case .available, .none, .syncing:
            if let bandFields {
                SongProfileMetadataPills(fields: bandFields, songId: song.songId)
            }
        }
    }

    private var usesInstrumentChips: Bool { presentation.usesInstrumentChips }

    private var playerScores: SongEffectiveScores { presentation.playerScores }

    private var invalidScoreWarning: InvalidScoreWarning? { presentation.invalidScoreWarning }

    /// The indicator's glyph; ``SwiftUI/View/songInvalidScoreIndicator(songId:)`` puts
    /// its button over it, outside the row's link.
    ///
    /// - Parameter readsAfterTallRow: The glyph sits above full-width chip lines.
    /// - Returns: The decorative warning glyph, when one applies.
    @ViewBuilder private func invalidScoreGlyph(readsAfterTallRow: Bool = false) -> some View {
        if let invalidScoreWarning {
            InvalidScoreGlyph(
                warning: invalidScoreWarning,
                readsAfterTallRow: readsAfterTallRow
            )
        }
    }

    private var structuredScore: (chart: Instrument, score: PlayerScore)? { presentation.structuredScore }

    private var structuredFields: Result<[SongMetadataField], Error>? { presentation.structuredFields }

    private var artworkTile: some View {
        ArtworkTile(raw: song.albumArt, session: session, size: 44)
            .id(song.albumArt)
            .accessibilityHidden(true)
    }

    private var songSubtitle: String { presentation.subtitle }

    /// Title/artist·year·duration, ported to `MarqueeText` (web `SongInfo.tsx` does
    /// the same) so a long combination auto-scrolls on one line instead of wrapping
    /// to a second line — the previous `.fixedSize(horizontal: false, vertical:
    /// true)` explicitly allowed that wrap, which is what grew rows like "6 Foot
    /// 7 Foot" tall on folded Duo's narrower card width.
    ///
    /// At accessibility text sizes both lines wrap instead (HIG Typography: "Keep
    /// text truncation to a minimum as font size increases"), as the Item Shop rows
    /// did before they reused this row (issue #18) and Android's marquee does at
    /// large text; a one-line marquee there fails the Text clipped audit.
    @ViewBuilder private var songInfo: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(songSubtitle)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(FestivalText.primary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                MarqueeText(song.title, font: .headline)
                    .foregroundStyle(FestivalText.primary)
                MarqueeText(songSubtitle, font: .subheadline)
                    .foregroundStyle(FestivalText.primary)
            }
            .marqueeSync()
        }
    }

    private var selectedChartInfo: some View {
        VStack(alignment: .leading, spacing: 4) {
            songInfo
            if let chart = structuredScore?.chart, chart != .lead {
                Text("\(chart.label) chart")
                    .font(.caption)
                    .foregroundStyle(FestivalText.primary)
                    .accessibilityIdentifier("fst.songs.metadata.chart.\(song.songId)")
            }
        }
    }

    @ViewBuilder private var profileContent: some View {
        if let selected = presentation.selectedPlayer {
            if session.playerLoadState == .available && !scoreDataCurrent {
                Label("Player scores paused until songs update", systemImage: "pause.circle")
                    .font(.footnote)
                    .foregroundStyle(BrandTokens.gold)
                    .accessibilityIdentifier("fst.songs.profile-paused-row.\(song.songId)")
            } else if usesInstrumentChips {
                SongInstrumentStatusChips(
                    songId: song.songId,
                    badges: SongInstrumentStatusPolicy.badges(
                        for: song, visibleInstruments: visibleInstruments,
                        scores: playerScores.scores
                    ),
                    keyboard: song.usesKeyboardIcon
                )
            } else {
                SongProfileSummary(
                    player: selected, chart: profileChart,
                    chartAvailable: profileChart.map(song.supports) ?? false,
                    score: scoreDataCurrent ? profileChart.flatMap {
                        playerScores.scores[$0]
                    } : nil,
                    state: session.playerLoadState, visibility: metadata,
                    songId: song.songId
                )
            }
        } else if let band = presentation.selectedBand {
            bandContent(band)
        }
    }

    /// The web row's shop bag (`IoBagHandle`) for every song in the Item Shop, before the
    /// Leaving Tomorrow clock (operator batch 7).
    @ViewBuilder private var shopIcons: some View {
        if inShop {
            HStack(spacing: SongRowLayoutPolicy.shopIconGap) {
                let bag = Image(systemName: "bag.fill")
                    .font(.subheadline)
                    .foregroundStyle(FestivalText.primary)
                if isGuidePreview {
                    bag.accessibilityHidden(true)
                } else {
                    bag.accessibilityLabel("In the Item Shop")
                        .accessibilityIdentifier("fst.songs.shop-bag.\(song.songId)")
                }
                shopBadge
            }
        }
    }

    @ViewBuilder private var shopBadge: some View {
        switch shopHighlight {
        case .new:
            if isGuidePreview {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            } else {
                ShopNewStatusMarker(
                    label: "Item Shop: \(ShopHighlight.new.label)",
                    identifier: "fst.songs.shop-badge.\(song.songId)"
                )
            }
        case .leavingTomorrow:
            if isGuidePreview {
                ShopLeavingIndicator().accessibilityHidden(true)
            } else {
                ShopLeavingIndicator()
                    .accessibilityLabel("Item Shop: \(ShopHighlight.leavingTomorrow.label)")
                    .accessibilityIdentifier("fst.songs.shop-badge.\(song.songId)")
            }
        case nil:
            EmptyView()
        }
    }

    /// Item Shop trailing content: the Leaving Tomorrow clock, the slot the Shop
    /// overlays its official bag link on, then the Detail chevron (PWA gap #17). New
    /// draws nothing here (web `SongRow` adds an indicator only for Leaving Tomorrow;
    /// issue #562): its invisible marker sits on the leading edge, outside the layout.
    ///
    /// - Parameter offer: Shop decoration for this row.
    /// - Returns: Leaving clock, bag reserve and chevron in web order.
    private func shopOfferTrailing(_ offer: SongRowShopOffer) -> some View {
        HStack(spacing: ShopRowMetrics.spacing) {
            if offer.highlight == .leavingTomorrow {
                ShopLeavingIndicator()
                    .accessibilityLabel(ShopHighlight.leavingTomorrow.label)
                    .accessibilityIdentifier("fst.shop.badge.leaving.\(song.songId)")
            }
            if offer.reservesBag {
                Color.clear
                    .frame(width: ShopRowMetrics.bagReserve, height: ShopRowMetrics.bagSlot)
                    .accessibilityHidden(true)
            }
            if offer.navigable {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(FestivalText.deemphasized)
                    .frame(width: ShopRowMetrics.chevronWidth)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .leading) {
            if offer.highlight == .new {
                ShopNewStatusMarker(
                    label: ShopHighlight.new.label,
                    identifier: "fst.shop.badge.new.\(song.songId)"
                )
            }
        }
    }

    /// Row border: the Item Shop pulse when this row is a Shop offer or a Songs row in
    /// the Shop; nil otherwise.
    private var pulseTone: ShopStatusTone? {
        if let shopOffer { return shopOffer.pulseTone }
        return inShop ? ShopStatusTone(highlight: shopHighlight) : nil
    }

    /// Draws compact-row invalid-score and Item Shop accessories.
    ///
    /// - Parameter readsAfterTallRow: The glyph sits above full-width chip lines.
    /// - Returns: The row's source-ordered trailing accessories.
    private func trailingContent(readsAfterTallRow: Bool = false) -> some View {
        trailingLayout {
            invalidScoreGlyph(readsAfterTallRow: readsAfterTallRow)
            shopIcons
        }
    }

    /// Keep a right-aligned primary field and a full-width wrapped secondary row.
    ///
    /// - Parameter fields: One validated, source-ordered selected-chart projection.
    /// - Returns: One opaque, noninteractive native Song card content layout.
    private func structuredMetadataRow(_ fields: [SongMetadataField]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                artworkTile
                if !dynamicTypeSize.isAccessibilitySize {
                    // The primary metric keeps its line; a long title/artist marquees
                    // instead of pushing it down (operator batch 7).
                    HStack(alignment: .top, spacing: 8) {
                        selectedChartInfo.frame(maxWidth: .infinity, alignment: .leading)
                        if let primary = fields.first {
                            SongMetadataFieldView(field: primary, songId: song.songId)
                                .fixedSize()
                                .layoutPriority(1)
                        }
                        invalidScoreGlyph()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        selectedChartInfo
                        if let primary = fields.first {
                            HStack {
                                Spacer(minLength: 0)
                                SongMetadataFieldView(field: primary, songId: song.songId)
                                invalidScoreGlyph()
                            }
                        }
                    }
                }
            }
            if fields.count > 1 {
                SongProfileMetadataPills(
                    fields: Array(fields.dropFirst()), songId: song.songId
                )
            }
            if inShop {
                HStack {
                    Spacer(minLength: 0)
                    shopIcons
                }
            }
        }
    }

    /// The selected profile's cards and their one-line arrangement for the wide split
    /// row, or nil for the plain row: not allowed, too narrow, no current score index,
    /// nothing scored, an invalid accuracy value, or compact cards that can't keep one
    /// line (`songs-profile-panel` R3).
    private var profilePanel: (tiles: [SongProfilePanelTile], arrangement: SongProfilePanelPolicy.Arrangement)? {
        let band = presentation.selectedBand
        guard SongProfilePanelPolicy.allows(
            allowed: allowsProfilePanel,
            hasSelectedProfile: band != nil || presentation.selectedPlayer != nil,
            scoresCurrent: band != nil ? bandScoreDataCurrent : scoreDataCurrent,
            accessibilitySize: dynamicTypeSize.isAccessibilitySize, shopRow: shopOffer != nil,
            rowWidth: rowWidth + 24
        ) else { return nil }
        let order = fieldOrder
        let tiles: [SongProfilePanelTile]?
        if let band {
            tiles = try? SongProfilePanelPolicy.bandTiles(
                band: band, entry: session.selectedBandScores[song.songId],
                currentSeason: currentSeason, visibility: metadata, order: order,
                sortMode: sortMode
            )
        } else {
            tiles = try? SongProfilePanelPolicy.tiles(
                song: song, scores: playerScores.scores,
                instrumentFilter: instrument, visibleInstruments: visibleInstruments,
                currentSeason: currentSeason, visibility: metadata, order: order,
                sortMode: sortMode
            )
        }
        guard let tiles, !tiles.isEmpty,
              let arrangement = SongProfilePanelPolicy.arrangement(
                  width: SongProfilePanelPolicy.panelWidth(contentWidth: rowWidth, band: panelFoldBand), tiles: tiles,
                  overview: band != nil || instrument == nil, scale: panelScale
              ) else { return nil }
        return (tiles, arrangement)
    }

    /// The iPhone Duo fold's band across the row content, the same band ``HingeRow``
    /// splits the panel row at; nil without a fold through it.
    private var panelFoldBand: HingeBand? {
        HingeColumns.band(
            span: rowSpan, fold: deviceLayout.splitHinge, gutter: SongProfilePanelPolicy.gap,
            minimumSide: HingeColumns.minimumSide
        )
    }

    /// Wide split row: the song (and a player's status chips) on the left half, the
    /// selected profile's score cards on the right half (issue #340). The halves meet at
    /// an iPhone Duo fold in book pose (``HingeRow``, `hinge-columns` R1).
    ///
    /// - Parameters:
    ///   - tiles: Non-empty scored cards.
    ///   - arrangement: Their one-line columns.
    /// - Returns: Two halves inside the one row card.
    private func profilePanelRow(
        _ tiles: [SongProfilePanelTile], arrangement: SongProfilePanelPolicy.Arrangement
    ) -> some View {
        HingeRow(spacing: SongProfilePanelPolicy.gap) {
            Group {
                if usesInstrumentChips {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 12) {
                            artworkTile
                            songInfo
                                .accessibilitySortPriority(2)
                            Spacer(minLength: SongRowLayoutPolicy.profileInfoSpacer)
                            invalidScoreGlyph()
                                .accessibilitySortPriority(0)
                            shopIcons
                                .accessibilitySortPriority(0)
                        }
                        profileContent
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.leading, 44 + 12)
                            .padding(.trailing, SongRowLayoutPolicy.profileInfoSpacer)
                            .accessibilitySortPriority(1)
                    }
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        artworkTile
                        VStack(alignment: .leading, spacing: 4) {
                            songInfo
                        }
                        Spacer(minLength: SongRowLayoutPolicy.profileInfoSpacer)
                        invalidScoreGlyph()
                        shopIcons
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SongProfilePanel(
                songId: song.songId, tiles: tiles, arrangement: arrangement,
                keyboard: song.usesKeyboardIcon, highContrast: highContrast
            )
        }
    }

    /// Chips sit beside the title (``SongRowLayoutPolicy``) when allowed and they fit.
    private var singleLine: Bool {
        guard allowsSingleLine, usesInstrumentChips, !dynamicTypeSize.isAccessibilitySize else { return false }
        let count = visibleInstruments.count
        // `rowWidth` is measured inside the 12 pt padding; the policy counts it.
        return SongRowLayoutPolicy.fitsSingleLine(width: rowWidth + 24, chipCount: count)
    }

    var body: some View {
        let _ = MainThreadStallMonitor.count("songs.row")
        if isGuidePreview {
            rowContent.accessibilityHidden(true)
        } else {
            rowContent.accessibilityElement(children: .combine)
        }
    }

    private var rowContent: some View {
        Group {
            if let shopOffer {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 12) {
                        songInfo
                        HStack(spacing: 12) {
                            artworkTile
                            Spacer(minLength: 0)
                            shopOfferTrailing(shopOffer)
                        }
                    }
                } else {
                    HStack(spacing: 12) {
                        artworkTile
                        songInfo
                        Spacer(minLength: 4)
                        shopOfferTrailing(shopOffer)
                    }
                }
            } else if let profilePanel {
                profilePanelRow(profilePanel.tiles, arrangement: profilePanel.arrangement)
            } else if let structuredFields, case let .success(fields) = structuredFields {
                structuredMetadataRow(fields)
            } else if dynamicTypeSize.isAccessibilitySize && usesInstrumentChips {
                VStack(alignment: .leading, spacing: 12) {
                    songInfo
                    HStack(alignment: .top, spacing: 12) {
                        artworkTile
                        Spacer(minLength: 0)
                        trailingContent()
                    }
                    profileContent
                }
            } else if singleLine {
                // Web desktop row: chips on one line beside the title.
                HStack(spacing: 12) {
                    artworkTile
                    songInfo.frame(minWidth: SongRowLayoutPolicy.infoMinimumWidth, maxWidth: .infinity, alignment: .leading)
                    profileContent.fixedSize()
                    trailingContent()
                        .frame(minWidth: SongRowLayoutPolicy.shopSlotWidth, alignment: .trailing)
                }
            } else if usesInstrumentChips {
                VStack(alignment: .leading, spacing: SongRowLayoutPolicy.chipLinesTopGap) {
                    HStack(spacing: 12) {
                        artworkTile
                        songInfo
                            .accessibilitySortPriority(2)
                        Spacer(minLength: 4)
                        trailingContent(readsAfterTallRow: true)
                            .accessibilitySortPriority(0)
                    }
                    profileContent
                        .frame(maxWidth: .infinity, alignment: .center)
                        .accessibilitySortPriority(1)
                }
            } else {
                HStack(spacing: 12) {
                    artworkTile
                    VStack(alignment: .leading, spacing: 4) {
                        songInfo
                        profileContent
                    }
                    Spacer(minLength: 4)
                    trailingContent()
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            allowsSingleLine || allowsProfilePanel ? $0.size.width : 0
        } action: { rowWidth = $0 }
        .onGeometryChange(for: HorizontalSpan?.self) {
            allowsProfilePanel ? HorizontalSpan($0.frame(in: .global)) : nil
        } action: { if rowSpan != $0 { rowSpan = $0 } }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .festivalRowCard(cornerRadius: 12)
        .overlay {
            if let pulseTone {
                // Web `shopPulse`: a 2pt border fading 0 → 0.7 → 0 every 2 s, green in
                // the shop, gold when new, red when leaving tomorrow.
                ShopRowPulseBorder(tone: pulseTone, cornerRadius: 12)
            } else if highContrast {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(FestivalText.primary, lineWidth: 2)
            }
        }
    }
}
