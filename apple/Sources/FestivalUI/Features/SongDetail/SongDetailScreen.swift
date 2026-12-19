import Foundation
import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - Song detail

/// Catalog detail retains source section order for currently available data.
///
/// Like the web `SongDetailPage`, only a spinner shows until every visible chart's top
/// ten and (with a selected player) the song's score history have loaded; then the
/// page fades in and its sections stagger (operator batch 6.41). The selected player's
/// score history is a section of this page (batch 6.39), after Intensity: the best five
/// scores, with View All Scores opening the separate ``PlayerHistoryScreen`` (issue #324).
struct SongDetailScreen: View {
    @State private var song: Song
    let session: FestivalSession
    let visibleInstruments: Set<Instrument>
    /// Settings → Filter invalid scores: hide over-threshold scores in the previews.
    @AppStorage("fst.settings.filterInvalidScores") private var filterInvalidScores = false
    @AppStorage("fst.settings.leeway") private var leeway = 1.0
    /// Every card's first read (and the history) finished: the page may appear.
    @State private var ready = false
    @State private var previewPreloads: [Instrument: SongScorePreview.LoadState] = [:]
    @State private var historyEntries: [ScoreHistoryEntry] = []
    @State private var historyInstrument: Instrument?
    @State private var loadedGate: GateKey?
    /// Duos/Trios/Quads previews from the one `/bands/all` read.
    @State private var bandPreviews: SongBandPreviewState = .loading
    /// Publication and player the band previews were read for.
    @State private var bandKey: BandKey?
    @State private var lastSyncToken: SyncRefreshToken?
    @State private var gateGeneration = 0
    @State private var bandGeneration = 0
    @State private var historyGeneration = 0
    @AppStorage("fst.settings.pathDefaultView") private var pathDefaultView = PathDisplayMode.image
    @AppStorage("fst.settings.hideShop") private var hideShop = false
    @AppStorage("fst.settings.disableShopHighlighting")
    private var disableShopHighlighting = false
    @State private var pathsPresented = false
    @State private var shopRefreshFailure: String?
    @State private var quickLinks = QuickLinksController()
    /// Whether the hero title has scrolled under the navigation bar (gap #6). Only
    /// the Bool changes while scrolling, so the page body is not re-evaluated every frame.
    @State private var heroTitleHidden = false
    /// The hero title's bottom edge in the scroll content: scrolling past it pins the
    /// title in the bar (`songHeaderScrollAway`, like the song leaderboards).
    @State private var heroTitleBottom: CGFloat = 0
    /// The page's width (the web viewport), for Score History's season column (issue #32).
    @State private var pageWidth: CGFloat = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Section chrome: the iPhone Duo vertical bar needs a titled symbol Shop item.
    @Environment(\.deviceLayout) private var deviceLayout
    /// Set where page tools float above the iPhone tab bar (issues #92, #632).
    @Environment(\.pageToolsRegistry) private var pageTools

    /// What the page's first-appearance reads depend on.
    private struct GateKey: Hashable {

        let accountId: String?
        let leeway: Double?
    }

    /// What the band previews depend on (not leeway: band scores are unfiltered).
    private struct BandKey: Hashable {

        let accountId: String?
    }

    private var gateKey: GateKey {
        GateKey(
            accountId: session.selectedPlayer?.accountId,
            leeway: filterInvalidScores ? (leeway * 10).rounded() / 10 : nil
        )
    }

    private var previewInstruments: [Instrument] { SongDetailPlan.previewInstruments(song, visible: visibleInstruments) }

    /// Whether the Score History section is drawn (a selected player with rows).
    private var showsScoreHistory: Bool { session.selectedPlayer != nil && !historyEntries.isEmpty }

    private struct ShopDetailTaskKey: Equatable {

        let hidden: Bool
        let contentShown: Bool
    }

    private var charted: [Instrument] { SongDetailPlan.charted(song) }

    private var pathInstruments: [Instrument] { SongDetailPlan.pathInstruments(visible: visibleInstruments) }

    private var shopOffer: ShopSong? {
        hideShop || session.dataRouter.connectivity == .offline ? nil : session.shopOffersById[song.songId]
    }

    /// Item Shop, Paths and Quick Links wait for the first-load gate and appear with the
    /// content (load-transition R1, issue #585).
    private var tools: SongDetailPageTools {
        .resolve(contentShown: ready, hasShopOffer: shopOffer != nil, hasPathCharts: !pathInstruments.isEmpty)
    }

    /// Breathing status colour for the Shop action (green / gold / red), or nil.
    private var shopTone: ShopStatusTone? {
        ShopStatusTone.tone(
            for: shopOffer, hidden: hideShop, highlightingDisabled: disableShopHighlighting
        )
    }

    /// Intensity, Score History (when shown), one entry per visible leaderboard card,
    /// then Duos/Trios/Quads (web `band-<bandType>`): the page's top-to-bottom order
    /// (`.agents/controls/quick-links/ios.md`). Uses the same predicates as the body so
    /// the menu cannot list a section the page does not draw.
    private var quickLinkSections: [QuickLinkSection] {
        SongDetailPlan.quickLinkSections(previewInstruments: previewInstruments, showsScoreHistory: showsScoreHistory)
    }

    /// Quick Links entry for one band-size preview section.
    ///
    /// - Parameter bandType: Band size.
    /// - Returns: The section's menu entry (web id `band-<bandType>`).
    private static func bandQuickLink(_ bandType: BandType) -> QuickLinkSection {
        SongDetailPlan.bandQuickLink(bandType)
    }

    /// Supply enabled chart links without hiding the PWA's full Intensity grid.
    ///
    /// - Parameters:
    ///   - song: Catalog record opened from the Songs route.
    ///   - session: Process-lifetime client and artwork state.
    ///   - visibleInstruments: Solo charts enabled in Settings.
    init(
        song: Song, session: FestivalSession,
        visibleInstruments: Set<Instrument> = Set(Instrument.allCases)
    ) {
        _song = State(initialValue: song)
        self.session = session
        self.visibleInstruments = visibleInstruments
    }

    var body: some View {
        let _ = MainThreadStallMonitor.count("songdetail.body")
        detailContent.festivalTitleDisplayMode(.inline)
            .task(id: session.catalogRevision) {
                guard let payload = session.committedCatalogPayload,
                      !payload.isStale,
                      (session.dataRouter.connectivity == .offline
                        || payload.observedPublicationId == session.publicationId),
                      let current = payload.catalog.songs.first(where: {
                          $0.songId == song.songId
                      }) else { return }
                song = current
            }
    }

    /// Branded detail beneath platform-owned compact back navigation: a spinner until
    /// the page's reads settle, then the content.
    private var detailContent: some View {
        Group {
            if ready {
                loadedScroll
            } else {
                FestivalLoadingView(accessibilityLabel: "Loading \(song.title)", placement: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("fst.song-detail.loading")
            }
        }
        .quickLinks(quickLinks, title: "Quick Links", sections: tools.quickLinks ? quickLinkSections : [])
        .detailFadeTestSafe()
        .festivalBackground(.song(song.albumArt), session: session)
        .festivalNavigationTitle(song.title)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: heroTitleHidden)
        .toolbar { detailToolbar }
        .songBarTitleKeepsBarVisible()
        // iPhone floating page tools (issues #92, #632): Item Shop, then Paths, then Quick Links,
        // all once the page has loaded (#585).
        .festivalPageTool(
            token: [shopOffer?.shopUrl.absoluteString ?? "", shopTone.map { "\($0)" } ?? ""],
            order: PageToolOrder.primary, isEnabled: tools.shop
        ) {
            if let offer = shopOffer { shopAction(offer, fillsSlot: true) }
        }
        .festivalPageTool(
            token: "paths", order: PageToolOrder.secondary, isEnabled: tools.paths
        ) {
            pathsButton
        }
        .macSongCommands(macSongCommands)
        #if os(macOS)
        #if DEBUG
        // `tools/mac_app.py command song:paths` (the Song menu needs a key window).
        .onReceive(NotificationCenter.default.publisher(for: MacDebugHooks.openPathsName)) { _ in
            if tools.paths { pathsPresented = true }
        }
        #endif
        #endif
        // A sheet on iPhone and the folded Duo; over the whole window on the Duo inner
        // display, iPad and Mac (owner, issue #368; modal-shell R2 variant).
        .festivalModalPresentation(isPresented: $pathsPresented, coverage: SongPathsPolicy.coverage) {
            if let first = pathInstruments.first {
                SongPathsSheet(
                    song: song, session: session, instruments: pathInstruments,
                    firstInstrument: first, defaultDisplay: pathDefaultView,
                    warnAboutKaraoke: visibleInstruments.contains(.karaoke)
                )
            }
        }
        .task(id: gateKey) { await loadGate() }
        .task(id: session.syncToken(for: [.publication, .songs, .shop, .selectedPlayerScores, .selectedBandScores, .offlineData])) {
            let token = session.syncToken(for: [.publication, .songs, .shop, .selectedPlayerScores, .selectedBandScores, .offlineData])
            guard let previous = lastSyncToken else {
                lastSyncToken = token
                return
            }
            guard previous != token else { return }
            lastSyncToken = token
            await InPlaceRefreshTask.run { await loadGate() }
        }
        // The first Shop read belongs to the gate (#585); this covers later changes
        // (new publication, Hide Item Shop turned off) once the page shows.
        .task(id: ShopDetailTaskKey(
            hidden: hideShop, contentShown: ready
        )) {
            guard ready else { return }
            await loadShopIfNeeded()
        }
    }

    /// Read the Item Shop feed unless it is hidden, already known or already failed.
    /// A failure is the explicit completed-no-offer state (the page shows the Shop
    /// status error instead of the action).
    private func loadShopIfNeeded() async {
        guard session.dataRouter.connectivity != .offline, !hideShop, session.currentShop == nil,
              session.shopError == nil else { return }
        do {
            _ = try await session.shop()
            try Task.checkCancellation()
            shopRefreshFailure = nil
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled else { return }
            shopRefreshFailure = error.localizedDescription
        }
    }

    /// The toolbar's Paths and Item Shop tools for the Song menu (macOS, iPadOS): listed
    /// but disabled until the page has loaded (#585).
    private var macSongCommands: SongMenuCommands {
        let presented: Binding<Bool> = $pathsPresented
        var commands = SongMenuCommands(
            songId: song.songId, paths: nil, shopURL: tools.shop ? shopOffer?.shopUrl : nil
        )
        if tools.paths {
            commands.paths = { presented.wrappedValue = true }
        }
        return commands
    }

    /// Song Detail's bar items.
    ///
    /// The pinned title is in every iOS chrome, the iPhone Duo vertical bar included:
    /// there the navigation bar stays at the top of the page
    /// (``SwiftUI/View/songBarTitleKeepsBarVisible(_:)``), empty until the hero title
    /// scrolls away, as on iPhone (owner, #363). Item Shop and Paths carry high
    /// visibility priority so they stay in the rail ahead of Quick Links (`/duo` D4,
    /// operator 2026-10-02: page-unique actions first; HIG iPhone Duo: "Set visibility
    /// priority by group").
    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        #if os(iOS)
        SongBarTitleToolbarItem(
            song: song, session: session, caption: nil, captionInstrument: nil, isShown: heroTitleHidden,
            identifier: "fst.song-detail.pinned-title"
        )
        #endif
        if pageTools == nil, tools.shop, let offer = shopOffer {
            ToolbarItem(placement: .festivalPageAction) {
                shopAction(offer)
            }
            .songDetailPagePriority()
        }
        if pageTools == nil, tools.paths {
            ToolbarItem(placement: .festivalPageAction) {
                pathsButton
            }
            .songDetailPagePriority()
        }
        QuickLinksToolbarItem(quickLinks)
    }

    /// One instrument's leaderboard preview card, with its fade and Quick Links entry.
    ///
    /// - Parameters:
    ///   - instrument: The card's instrument.
    ///   - index: Its position among the cards (fade stagger).
    /// - Returns: The card.
    private func instrumentCard(_ instrument: Instrument, index: Int) -> some View {
        SongScorePreview(
            song: song, instrument: instrument, session: session,
            preloaded: previewPreloads[instrument]
        )
        .festivalFadeIn(isLoaded: true, index: index + 3)
        .quickLinkSection(QuickLinkSection(
            id: "instrument-\(instrument.rawValue)", title: instrument.label,
            icon: .instrument(instrument)
        ))
    }

    /// Opens the Paths sheet.
    private var pathsButton: some View {
        Button {
            pathsPresented = true
        } label: {
            Label("Paths", systemImage: "map")
        }
        .accessibilityIdentifier("fst.song-detail.paths")
    }

    /// The loaded page: header, Intensity, Score History, then the chart cards, fading
    /// in with the web's stagger.
    private var loadedScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 16) {
                    ArtworkTile(raw: song.albumArt, session: session, size: 96)
                        .id(song.albumArt)
                        .accessibilityHidden(true)
                    SongHeaderText(
                        title: song.title, artist: song.artist, titleFont: .title.bold(), spacing: 8,
                        onTitleBottomChange: { heroTitleBottom = $0 }
                    ) {
                        if let year = song.year {
                            Text(year.formatted(.number.grouping(.never)))
                                .foregroundStyle(FestivalText.primary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                // The page's h1 (spec "Accessibility order"): the rotor's first heading.
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("fst.song-detail.hero-title")
                .festivalFadeIn(isLoaded: true, index: 0)

                if !hideShop, let error = session.shopError
                    ?? (session.currentShop == nil ? shopRefreshFailure : nil) {
                    FreshnessDisclosure(
                        message: "Item Shop status unavailable: \(error)",
                        symbol: "exclamationmark.triangle"
                    )
                    .accessibilityIdentifier("fst.song-detail.shop-error")
                }

                VStack(alignment: .leading, spacing: 12) {
                    FestivalSectionHeader("Intensity")
                    HingeGrid(
                        columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10
                    ) {
                        ForEach(charted) { instrument in
                            if let level = song.difficulty?.chartedValue(for: instrument) {
                                HStack(spacing: 8) {
                                    InstrumentIcon(
                                        instrument, keyboard: song.usesKeyboardIcon
                                            && (instrument == .lead || instrument == .proLead),
                                        size: 22
                                    )
                                    DifficultyMeter(level: level, raw: true)
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .festivalCard(cornerRadius: 16)
                }
                .accessibilityIdentifier("fst.song-detail.intensity")
                .festivalFadeIn(isLoaded: true, index: 1)
                .quickLinkSection(id: "intensity", title: "Intensity", symbol: "chart.bar.fill")

                if showsScoreHistory {
                    SongScoreHistorySection(
                        song: song, entries: historyEntries, pool: previewInstruments,
                        instrument: $historyInstrument,
                        viewportWidth: pageWidth, currentSeason: session.catalogCurrentSeason
                    )
                    .festivalFadeIn(isLoaded: true, index: 2)
                    .id(SongScoreHistorySection.anchor)
                    .quickLinkSection(
                        id: "score-history", title: "Score History", symbol: "chart.line.uptrend.xyaxis"
                    )
                }

                SongDetailCardGrid(items: previewInstruments) { index, instrument in
                    instrumentCard(instrument, index: index)
                }

                // Duos, Trios and Quads start on a new row in the instrument cards'
                // columns (#366), after them in page order like the web's band block.
                SongDetailCardGrid(items: BandType.allCases) { index, bandType in
                    SongBandPreviewSection(
                        song: song, bandType: bandType, state: bandPreviews, session: session,
                        onRetry: { Task { await reloadBands() } }
                    )
                    .festivalFadeIn(isLoaded: true, index: previewInstruments.count + index + 3)
                    .quickLinkSection(Self.bandQuickLink(bandType))
                }
            }
            .padding(16)
            .songHeaderContentSpace()
            // Only what is on screen at load fades; lazily built cards scrolled into
            // view afterwards appear without a fade (issue #30).
            .festivalFadeInScope()
        }
        .songHeaderScrollAway(headerBottom: heroTitleBottom) { heroTitleHidden = $0 }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width.rounded() }) { width in
            pageWidth = width
        }
    }

    // MARK: Load

    /// First appearance: read every visible chart's top ten, the selected player's
    /// history for this song, the band previews and the Item Shop feed in parallel, then
    /// show the page. The Shop read is part of the gate so the page tools (Item Shop,
    /// Paths, Quick Links) are decided before they appear, together (load-transition
    /// R1, #585). Later key changes (new publication, leeway, profile) refresh the
    /// history quietly; the cards reload themselves.
    private func loadGate() async {
        let key = gateKey
        let isBackground = InPlaceRefreshTask.isBackground
        guard loadedGate != key || isBackground else { return }
        gateGeneration += 1
        let generation = gateGeneration
        if ready {
            async let bands: Void = loadBandsIfNeeded()
            await loadHistory()
            await bands
            if !Task.isCancelled, gateGeneration == generation, gateKey == key { loadedGate = key }
            return
        }
        async let history: Void = loadHistory()
        async let bands: Void = loadBandsIfNeeded()
        async let shop: Void = loadShopIfNeeded()
        let previews = await SongDetailPreloader.previews(
            session: session, song: song, instruments: previewInstruments, leeway: key.leeway
        )
        await history
        await bands
        await shop
        guard !Task.isCancelled, gateGeneration == generation, gateKey == key else { return }
        previewPreloads = previews
        loadedGate = key
        ready = true
    }

    /// Read the band previews when the publication or selected player changed since the
    /// last read. Rows already shown stay until the new read settles.
    private func loadBandsIfNeeded() async {
        let key = BandKey(
            accountId: session.selectedPlayer?.accountId
        )
        let isBackground = InPlaceRefreshTask.isBackground
        guard bandKey != key || isBackground else { return }
        bandGeneration += 1
        let generation = bandGeneration
        guard let state = await SongBandPreviewLoader.load(
            session: session, songId: song.songId, accountId: key.accountId
        ) else { return }
        guard !Task.isCancelled, bandGeneration == generation else { return }
        if isBackground, case .failed = state, bandKey == key, case .loaded = bandPreviews { return }
        bandPreviews = state
        bandKey = key
    }

    /// Retry: show the spinner and read the band previews again.
    private func reloadBands() async {
        if !InPlaceRefreshTask.isBackground { bandPreviews = .loading }
        bandKey = nil
        await loadBandsIfNeeded()
    }

    /// Read the selected player's history for this song (every instrument). Anything
    /// but available rows hides the section, like the web.
    private func loadHistory() async {
        let isBackground = InPlaceRefreshTask.isBackground
        historyGeneration += 1
        let generation = historyGeneration
        guard let accountId = session.selectedPlayer?.accountId else {
            historyEntries = []
            return
        }
        do {
            let payload = try await session.songHistory(accountId: accountId, songId: song.songId)
            try Task.checkCancellation()
            guard historyGeneration == generation, session.selectedPlayer?.accountId == accountId else { return }
            historyEntries = payload.state == .available
                ? payload.response.history.filter { $0.songId == song.songId } : []
        } catch {
            guard !Task.isCancelled, historyGeneration == generation, session.selectedPlayer?.accountId == accountId else { return }
            if !(isBackground && !historyEntries.isEmpty) {
                historyEntries = []
            }
        }
    }
}

// MARK: - Pinned identity and Shop action

extension SongDetailScreen {
    /// Official Item Shop action. While Shop highlighting is on, its circle breathes
    /// in the song's Shop status colour like the web's `shopBreathe*` button.
    ///
    /// - Parameters:
    ///   - offer: Validated Shop row for this song.
    ///   - fillsSlot: As a floating page tool: the breathing glyph's hit target fills
    ///     its slot (at least 44×44 pt).
    /// - Returns: Toolbar link with a spoken status.
    @ViewBuilder
    private func shopAction(_ offer: ShopSong, fillsSlot: Bool = false) -> some View {
        let style = SongDetailShopActionStyle.resolve(
            floating: fillsSlot, vertical: deviceLayout.sectionChrome.isVerticalBar
        )
        switch style {
        case .breathing where shopTone != nil:
            let tone = shopTone!
            Link(destination: offer.shopUrl) {
                SongDetailShopGlyph(tone: tone)
                    // As a floating page tool the whole circle is the hit target (44 pt+).
                    .frame(maxWidth: fillsSlot ? .infinity : nil, maxHeight: fillsSlot ? .infinity : nil)
                    .frame(minWidth: fillsSlot ? 44 : nil, minHeight: fillsSlot ? 44 : nil)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Item Shop, \(tone.spokenStatus)")
            .accessibilityIdentifier("fst.song-detail.shop")
        case .breathing, .titledBar, .railIcon:
            let spokenLabel = shopTone.map {
                "Item Shop, \($0.spokenStatus)"
            } ?? "Item Shop"
            Link(destination: offer.shopUrl) {
                Label("Item Shop", systemImage: "bag")
            }
            .accessibilityLabel(spokenLabel)
            .accessibilityIdentifier("fst.song-detail.shop")
        }
    }
}

/// High visibility priority for Song Detail's page-unique actions (iOS 27+).
private extension ToolbarContent {
    @ToolbarContentBuilder
    func songDetailPagePriority() -> some ToolbarContent {
        #if os(iOS)
        if #available(iOS 27.0, *) {
            railVisibilityPriority(.songDetailAction)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

/// How Song Detail draws its official Item Shop toolbar action.
///
/// Floating chrome retains the breathing status fill. Horizontal native bars use a
/// titled item; the iPhone Duo vertical rail uses the production `bag` image only.
enum SongDetailShopActionStyle: Equatable, Sendable {
    /// Floating image-only action whose fill breathes in the status colour.
    case breathing
    /// Titled native bar item on a horizontal bar.
    case titledBar
    /// Image-only native item on the vertical rail.
    case railIcon

    /// Chooses the native presentation for floating and bar chrome.
    ///
    /// - Parameters:
    ///   - floating: The action lives in a floating page-tools row.
    ///   - vertical: The action lives in the Duo vertical rail.
    /// - Returns: The presentation used by the native shell.
    static func resolve(floating: Bool, vertical: Bool) -> Self {
        if vertical { return .railIcon }
        return floating ? .breathing : .titledBar
    }
}

/// Decide when Full Rankings' navigation bar should carry the page title (Song Details
/// now uses ``SwiftUI/View/songHeaderScrollAway(headerBottom:legacy:action:)``).
enum SongDetailPinnedTitlePolicy {
    /// The hero counts as scrolled away once its title's bottom edge passes the top
    /// of the scroll view.
    ///
    /// SwiftUI's `.scrollView` coordinate space starts at the scroll view's frame,
    /// which sits below the navigation bar (measured on iOS 26.5: frame minY 116 =
    /// the bar's bottom, title maxY 49 at rest), so 0 is the bar's lower edge.
    ///
    /// - Parameter titleMaxY: Hero title's bottom edge in `.scrollView` space.
    /// - Returns: True when the pinned nav-bar title should be visible.
    static func isHeroHidden(titleMaxY: CGFloat) -> Bool {
        titleMaxY.isFinite && titleMaxY <= 0
    }
}

/// Load a visible chart's top ten via the same public, publication-aware API as Solo.

/// Columns of Song Detail's instrument cards and Duos/Trios/Quads previews: as many
/// 360 pt columns as fit, at least one; in an iPhone Duo book pose, the gutter on the fold
/// (pattern `hinge-columns`).
enum SongDetailCardColumns {
    /// Narrowest card column.
    static let minimumWidth: CGFloat = 360
    /// Space between columns.
    static let spacing: CGFloat = 12
    /// Space between rows.
    static let rowSpacing: CGFloat = 20
}

/// Song Detail's preview cards in hinge-aware adaptive columns: the instrument cards,
/// and in a second grid the Duos, Trios and Quads previews (#366), so both share one
/// column rule and put the gutter on the fold in book pose (#343).
///
/// Every card is built at once (``HingeEagerGrid``) at every text size. A lazy grid of
/// these tall, unequal cards (a ten-row chart beside a one-line empty one) hung the main
/// thread in a lazy-layout loop once scrolled to them: first at AX5 (iPad portrait,
/// sampled 2026-10-05, Lane A11Y3), then at the default size on iPhone (issue #30's
/// render loop, sampled 2026-10-12 in `LazyLayoutViewCache.updateItemPhases`, #500).
/// The page preloads every card's chart before it appears, so building them all adds no reads.
struct SongDetailCardGrid<Item: Hashable, Card: View>: View {
    /// Cards' items (instruments or band sizes) in reading order.
    let items: [Item]
    /// One card, given its index and item.
    @ViewBuilder let card: (Int, Item) -> Card

    var body: some View {
        HingeEagerGrid(
            minimum: SongDetailCardColumns.minimumWidth, spacing: SongDetailCardColumns.spacing,
            rowSpacing: SongDetailCardColumns.rowSpacing
        ) {
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                card(index, item)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }
}

extension BandType {
    /// The band size's SF Symbol, shared by Song Details' band Quick Links and the
    /// Songs band score card (`songs-profile-panel`).
    var symbolName: String {
        switch self {
        case .duets: "person.2.fill"
        case .trios: "person.3.fill"
        case .quad: "person.3.sequence.fill"
        }
    }
}
