#if os(iOS)
import Accessibility
import FestivalCore
import FestivalDesign
import UIKit

/// A score preview's inner rows. The heading and the sized outer card remain in the page
/// even when UIKit need not draw the rows far outside a compact viewport.
@MainActor
protocol UKSongPreviewCard: UIView {
    var currentBody: UIView? { get }
}

// MARK: - Song Detail

/// The song page (``SongDetailScreen``): a spinner until every visible chart's top ten, the
/// selected player's history, the band previews and the Item Shop feed have loaded, then a
/// scrolling page that fades in with the web's stagger: the hero (cover, title, artist,
/// year), Intensity, Score History, one leaderboard card per visible chart, and the Duos,
/// Trios and Quads previews.
///
/// Page tools are Item Shop, Paths and Quick Links (all after the first load); the song's
/// cover is the shared backdrop while the page is on screen (``UKBackgroundProviding``).
final class UKSongDetailViewController:
    UIViewController, UKPageToolsProviding, UKBackgroundProviding, UIScrollViewDelegate,
    UKPageMenuProviding, UKScrollReflowSource {
    private var song: Song
    private let context: UKContext
    private var session: FestivalSession { context.session }

    // State (the SwiftUI screen's @State)
    private var ready = false
    private var previewPreloads: [Instrument: SongScorePreview.LoadState] = [:]
    private var historyEntries: [ScoreHistoryEntry] = []
    private var historyInstrument: Instrument?
    private var loadedGate: GateKey?
    private var requestedGate: GateKey?
    private var bandPreviews: SongBandPreviewState = .loading
    private var bandKey: BandKey?
    private var heroTitleBottom: CGFloat = 0
    private var heroTitleHidden = false
    private var gateTask: Task<Void, Never>?
    private var firstMount: Task<Void, Never>?
    private var hasDensePreviews = false
    private var shopTask: Task<Void, Never>?
    private var shopTaskKey: ShopTaskKey?
    private var visibleInstruments: Set<Instrument>
    private static let historySyncDomains: [SyncRefreshDomain] = [.publication, .selectedPlayerScores, .offlineData]
    private static let bandSyncDomains: [SyncRefreshDomain] = [.publication, .selectedPlayerScores, .selectedBandScores, .offlineData]
    private let refreshGate = UKInPlaceRefreshGate()
    private var historySyncObserver: UKSyncRefreshObserver?
    private var bandSyncObserver: UKSyncRefreshObserver?
    private let historyRefresh = UKBackgroundRefresh<SyncRefreshToken>()
    private let bandRefresh = UKBackgroundRefresh<SyncRefreshToken>()
    private var gateGeneration = 0
    private var pendingHistoryPreToken: SyncRefreshToken?
    private var pendingBandPreToken: SyncRefreshToken?
    private var pendingHistoryEntries: (entries: [ScoreHistoryEntry], accountId: String?)?
    private var pendingHistoryReason: InPlaceRefreshReason = .backgroundSync
    private var pendingBandState: (state: SongBandPreviewState, key: BandKey)?
    private var pendingSessionInput: SessionInput?
    private var lastSessionInput: SessionInput?
    private var lastQuickLinkSectionIDs: [String]?
    private var needsQuickLinksMeasure = false
    private var reflowSettleToken: NSObjectProtocol?

    private struct SessionInput: Equatable {
        let accountId: String?
        let bandType: BandType?
        let bandTeamKey: String?
        let shopOffer: ShopSong?
        let hasCurrentShop: Bool
        let shopPublicationId: Int?
        let catalogCurrentSeason: Int?
        let songsSyncToken: SyncRefreshToken
    }

    /// What the page's first-appearance reads depend on.
    private struct GateKey: Hashable {

        let accountId: String?
        let leeway: Double?
    }

    /// What the band previews depend on (not leeway: band scores are unfiltered).
    private struct BandKey: Hashable {

        let accountId: String?
        let bandType: BandType?
        let bandTeamKey: String?
    }

    private struct ShopTaskKey: Equatable {

        let hidden: Bool
        let contentShown: Bool
    }

    // Views
    private let scrollView = UKControlScrollView()
    private let contentStack = UIStackView()
    private var hero: UIView?
    private var heroArt: UKArtworkTileView?
    private var heroTitle: UKMarqueeLabel?
    private var heroArtist: UKMarqueeLabel?
    private var heroYearLabel: UKLabel?
    private var intensity: UIStackView?
    private var intensityHeader: UIView?
    private var intensityCard: UIView?
    private var historyHolder = UIView()
    private var historyView: UKSongScoreHistoryView?
    private var deferredSwapHistoryReason: InPlaceRefreshReason?
    #if DEBUG
    var hasDeferredSwapHistoryUpdateForTesting: Bool { deferredSwapHistoryReason != nil }
    var deferredSwapHistoryReasonForTesting: InPlaceRefreshReason? { deferredSwapHistoryReason }
    #endif
    private var cardViews: [Instrument: UKSongScorePreviewView] = [:]
    private var bandViews: [BandType: UKSongBandPreviewView] = [:]
    private var cardGrid: UKProfileColumnGrid?
    private var bandGrid: UKProfileColumnGrid?
    private struct PreviewLayoutKey: Equatable {
        let width: CGFloat
        let contentSize: CGSize
        let cardCount: Int
        let bandCount: Int
        let limited: Bool
    }
    private var previewFrames: [(CGRect, any UKSongPreviewCard)] = []
    private var previewLayoutKey: PreviewLayoutKey?
    private var limitsPreviewDrawing = false
    nonisolated(unsafe) private var accessibilityObservers: [NSObjectProtocol] = []
    private lazy var titleSlot = UKPinnedTitleSlot(item: navigationItem)
    private var barTitleView: UKSongBarTitleView?
    private var barTitleKey: String?
    private var pageTopScrollEdge: UKScrollEdge?
    private var needsInitialOffset = true

    // Seams
    var ukBackgroundMode: ArtworkBackgroundMode { .song(song.albumArt) }
    private lazy var quickLinks = UKQuickLinks(controller: QuickLinksController(), title: "Quick Links", sections: [])
    private let observations = UKObservationBag()
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    private var cachedShop: (key: String, tool: UKPageTool)?
    private var cachedPaths: (vertical: Bool, item: UIBarButtonItem)?

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - song: Catalogue record opened from the Songs route.
    ///   - context: The pushing screen's context.
    init(song: Song, context: UKContext) {
        self.song = song
        self.context = context
        visibleInstruments = context.visibleInstruments
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    isolated deinit {
        gateTask?.cancel()
        firstMount?.cancel()
        shopTask?.cancel()
        historyRefresh.cancel()
        bandRefresh.cancel()
        refreshGate.cancel()
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        for observer in accessibilityObservers { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: State derived

    private var previewInstruments: [Instrument] { SongDetailPlan.previewInstruments(song, visible: visibleInstruments) }
    private var pathInstruments: [Instrument] { SongDetailPlan.pathInstruments(visible: visibleInstruments) }
    private var hideShop: Bool { UKSettings.bool("fst.settings.hideShop", default: false) }
    private var showsScoreHistory: Bool {
        session.selectedPlayer != nil && !SongScoreHistoryModel.instruments(with: historyEntries, in: previewInstruments).isEmpty
    }

    private var shopOffer: ShopSong? { hideShop ? nil : session.shopOffersById[song.songId] }

    private var shopTone: ShopStatusTone? {
        ShopStatusTone.tone(
            for: shopOffer, hidden: hideShop, highlightingDisabled: UKSettings.bool("fst.settings.disableShopHighlighting", default: false)
        )
    }

    private var tools: SongDetailPageTools {
        .resolve(contentShown: ready, hasShopOffer: shopOffer != nil, hasPathCharts: !pathInstruments.isEmpty)
    }

    private var gateKey: GateKey {
        let filter = UKSettings.bool("fst.settings.filterInvalidScores", default: false)
        let leeway = UserDefaults.standard.object(forKey: "fst.settings.leeway") as? Double ?? 1.0
        return GateKey(
            accountId: session.selectedPlayer?.accountId,
            leeway: filter ? (leeway * 10).rounded() / 10 : nil
        )
    }

    private var fadesEnabled: Bool { !DebugAnimationOverride.stillBackground || DebugAnimationOverride.keepFades }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        configureScroll()
        configureLoading()
        refreshGate.attach(to: scrollView)
        reflowSettleToken = scrollView.ukScrollReflowOnSettle { [weak self] in self?.refreshGate.flush() }
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            accessibilityObservers.append(NotificationCenter.default.addObserver(
                forName: AccessibilitySettings.applicationAccessibilityEnabledDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.invalidatePreviewFramesAndLocate() } })
        } else {
            for name in [UIAccessibility.voiceOverStatusDidChangeNotification, UIAccessibility.switchControlStatusDidChangeNotification] {
                accessibilityObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.invalidatePreviewFramesAndLocate() }
                })
            }
        }
        #else
        for name in [UIAccessibility.voiceOverStatusDidChangeNotification, UIAccessibility.switchControlStatusDidChangeNotification] {
            accessibilityObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.invalidatePreviewFramesAndLocate() }
            })
        }
        #endif
        #if DEBUG
        configureSafeAreaProbe()
        #endif
        observations.observe(
            track: { [weak self] in self?.pendingSessionInput = self?.readSessionInput() },
            apply: { [weak self] in self?.applySessionInputIfChanged() }
        )
        historySyncObserver = UKSyncRefreshObserver(session: session, domains: Self.historySyncDomains, view: view, gate: refreshGate) { [weak self] in
            guard let self, self.ready, self.gateTask == nil, self.loadedGate == self.gateKey else { return false }
            self.scheduleHistoryBackgroundRefresh(token: self.session.syncToken(for: Self.historySyncDomains))
            return true
        }
        bandSyncObserver = UKSyncRefreshObserver(session: session, domains: Self.bandSyncDomains, view: view, gate: refreshGate) { [weak self] in
            guard let self, self.ready, self.gateTask == nil, self.loadedGate == self.gateKey else { return false }
            self.scheduleBandBackgroundRefresh(token: self.session.syncToken(for: Self.bandSyncDomains), force: false)
            return true
        }
        settingsObserver = NotificationCenter.default.addObserver(forName: UKSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        quickLinks.onToolChange = { [weak self] in self?.ukPageToolsDidChange() }
        quickLinks.attach(
            to: scrollView,
            rect: { [weak self] id in self?.rect(forSection: id) },
            element: { [weak self] id in self?.element(forSection: id) },
            viewportTopInset: { [weak self] in self?.scrolledBarTopInset ?? 0 }
        )
        gateChanged()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyReclaimedTopInset()
        ukSetPageTitle(
            song.title,
            mode: .inline,
            keepsNavigationBarVisible: true,
            managesCustomTitleView: true
        )
        applyBarTitle(animated: false)
        ukInstallAccountItems()
        quickLinks.didAppear()
        historySyncObserver?.viewWillAppear()
        bandSyncObserver?.viewWillAppear()
        refreshGate.flush()
        if !ready, loadedGate == gateKey, firstMount == nil { prepareFirstContent(for: gateKey) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        historySyncObserver?.viewDidAppear()
        bandSyncObserver?.viewDidAppear()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        firstMount?.cancel()
        firstMount = nil
        quickLinks.willDisappear()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyReclaimedTopInset()
        let columns = previewColumns
        for grid in [cardGrid, bandGrid].compactMap({ $0 }) {
            if grid.columns != .fixed(columns) { grid.columns = .fixed(columns) }
            if grid.bounds.width > 0 { grid.prepare(width: grid.bounds.width) }
        }
        locatePreviewBodies()
        if needsInitialOffset, !scrollView.ukScrollReflowIsActive,
           UKPageScrollViewport.placeAtInitialTop(scrollView) {
            needsInitialOffset = false
        }
        measureHeroTitle()
        if needsQuickLinksMeasure {
            needsQuickLinksMeasure = false
            contentStack.layoutIfNeeded()
        }
        quickLinks.invalidateSectionFrames()
        scrollView.ukScrollReflowLayoutDidFinish()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyReclaimedTopInset()
    }

    private var reclaimedTopInset: CGFloat {
        UKScrollRevealHeaderTopInset.reclaimedInset(
            sectionChrome: ukWindowLayout.sectionChrome,
            hidesBarTitleAtRest: true,
            splitPane: ukSplitPane,
            pageSafeAreaTop: view.safeAreaInsets.top,
            containerSafeAreaTop: navigationController?.view.safeAreaInsets.top
                ?? view.window?.safeAreaInsets.top
                ?? 0
        )
    }

    private var scrolledBarTopInset: CGFloat {
        UKScrollRevealHeaderTopInset.scrolledBarTopInset(
            reclaimed: reclaimedTopInset,
            pageSafeAreaTop: view.safeAreaInsets.top,
            adjustedContentInsetTop: scrollView.adjustedContentInset.top
        )
    }

    private func applyReclaimedTopInset() {
        UKPageScrollViewport.applyReclaimedTopInset(reclaimedTopInset, to: scrollView)
        updateTopScrollEdge()
    }

    private func updateTopScrollEdge() {
        pageTopScrollEdge?.setHidden(reclaimedTopInset > 0 && !heroTitleHidden)
    }

    private func configureScroll() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.delegate = self
        scrollView.ukScrollsOnlyWhenOverflowing()
        scrollView.contentInsetAdjustmentBehavior = .automatic
        scrollView.accessibilityIdentifier = "fst.song-detail.scroll"
        view.addSubview(scrollView)
        contentStack.axis = .vertical
        contentStack.spacing = 20
        contentStack.alignment = .fill
        contentStack.isLayoutMarginsRelativeArrangement = true
        contentStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: BottomChromeSpacing.pageEndGap, trailing: 16)
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor), scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor), scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
        setContentScrollView(scrollView)
        ukRegisterScrollReflow(scrollView, source: self)
        scrollView.isHidden = true
    }

    private func configureLoading() {
        let loading = UKLoadingView(
            accessibilityLabel: "Loading \(song.title)", placement: .fill, identifier: "fst.song-detail.loading"
        )
        loading.hingeProvider = { [weak self] in self?.ukLayout.splitHinge }
        loading.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loading)
        NSLayoutConstraint.activate([
            loading.leadingAnchor.constraint(equalTo: view.leadingAnchor), loading.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            loading.topAnchor.constraint(equalTo: view.topAnchor), loading.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        loadingFill = loading
    }

    private var loadingFill: UKLoadingView?

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        UKScrollReflowStack.position(
            in: scrollView,
            sections: contentStack.arrangedSubviews.enumerated().map {
                ($0.element.accessibilityIdentifier ?? "song-detail-section:\($0.offset)", $0.element)
            }
        )
    }

    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        UKScrollReflowStack.frame(for: anchor, in: scrollView)
    }

    #if DEBUG
    /// Installs an opt-in, non-interactive accessibility measurement surface on the
    /// controller's actual safe-area guide. UI tests use it to read held-load geometry
    /// without inferring it from a later scroller or from the loader's placement policy.
    private func configureSafeAreaProbe() {
        guard ProcessInfo.processInfo.environment["FST_DEBUG_SONG_DETAIL_SAFE_AREA"] == "1" else { return }
        let probe = UKSongDetailSafeAreaProbe()
        probe.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(probe)
        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            probe.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            probe.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            probe.topAnchor.constraint(equalTo: safeArea.topAnchor),
            probe.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),
        ])
    }
    #endif

    // MARK: Observation

    private func readSessionInput() -> SessionInput {
        SessionInput(accountId: session.selectedPlayer?.accountId, bandType: session.selectedBand?.bandType,
                     bandTeamKey: session.selectedBand?.teamKey, shopOffer: shopOffer, hasCurrentShop: session.currentShop != nil,
                     shopPublicationId: session.currentShop?.publicationId, catalogCurrentSeason: session.catalogCurrentSeason,
                     songsSyncToken: session.syncToken(for: [.songs]))
    }

    /// Applies only changed model inputs, outside observation tracking.
    private func applySessionInputIfChanged() {
        guard isViewLoaded, let input = pendingSessionInput else { return }
        guard let previous = lastSessionInput else {
            lastSessionInput = input
            gateChanged(); shopTaskMaybeChanged(); ukPageToolsDidChange()
            return
        }
        guard input != previous else { return }
        lastSessionInput = input
        if input.songsSyncToken != previous.songsSyncToken {
            if let latest = session.committedCatalog?.catalog.songs.first(where: { $0.songId == song.songId }), latest != song {
                refreshGate.perform("song-detail.metadata") { [weak self] in
                    guard let self,
                          let current = self.session.committedCatalog?.catalog.songs.first(where: { $0.songId == self.song.songId }),
                          current != self.song else { return }
                    let previous = self.song
                    self.song = current
                    self.updateSongMetadata(from: previous)
                }
            } else {
                refreshGate.cancel(key: "song-detail.metadata")
            }
        }
        if input.accountId != previous.accountId {
            gateChanged()
        } else if input.bandType != previous.bandType || input.bandTeamKey != previous.bandTeamKey {
            if ready, gateTask == nil { scheduleBandBackgroundRefresh(token: session.syncToken(for: Self.bandSyncDomains), force: true) }
        }
        if input.catalogCurrentSeason != previous.catalogCurrentSeason, ready, gateTask == nil {
            schedulePendingHistoryAdoption(reason: .backgroundSync)
        }
        if input.shopOffer != previous.shopOffer || input.hasCurrentShop != previous.hasCurrentShop
            || input.shopPublicationId != previous.shopPublicationId {
            shopTaskMaybeChanged(); ukPageToolsDidChange()
        }
    }

    private func settingsChanged() {
        let visible = context.visibleInstruments
        if visible != visibleInstruments {
            visibleInstruments = visible
            if ready { rebuildContent() }
            else {
                loadedGate = nil
                requestedGate = nil
            }
        }
        gateChanged()
        shopTaskMaybeChanged()
        cachedShop = nil
        ukPageToolsDidChange()
    }

    // MARK: Tools

    var ukPinnedBarItems: [UIBarButtonItem] {
        guard !ukPageToolsFloat, let tool = shopTool(floating: false) else { return [] }
        return [tool.item]
    }

    var ukPageTools: [UKPageTool] {
        var result: [UKPageTool] = []
        let floating = ukPageToolsFloat
        let chrome = ukWindowLayout.sectionChrome
        if floating, let tool = shopTool(floating: true) {
            result.append(tool)
        }
        if tools.paths {
            let vertical = chrome.isVerticalBar
            if cachedPaths?.vertical != vertical {
                let identifier = "fst.song-detail.paths"
                let image = UIImage(systemName: "map")
                let open = UIAction(title: "Paths", image: image) { [weak self] _ in self?.presentPaths() }
                open.accessibilityIdentifier = identifier
                let item = UIBarButtonItem(title: "Paths", image: image, primaryAction: open)
                item.menuRepresentation = open
                item.accessibilityIdentifier = identifier
                item.accessibilityLabel = "Paths"
                item.tintColor = BrandUIColors.textPrimary
                UKRootChrome.applyRailPriority(.songDetailAction, to: item, chrome: chrome)
                cachedPaths = (vertical, item)
            }
            if let item = cachedPaths?.item {
                result.append(
                    UKPageTool(
                        order: PageToolOrder.secondary, item: item,
                        verticalBarPlacement: .bottomRail, showsTitleInBottomRow: true
                    )
                )
            }
        }
        if tools.quickLinks, let tool = quickLinks.tool { result.append(tool) }
        return result
    }

    private func shopTool(floating: Bool) -> UKPageTool? {
        guard tools.shop, let offer = shopOffer else { return nil }
        let chrome = ukWindowLayout.sectionChrome
        let key = "\(offer.shopUrl.absoluteString)|\(shopTone.map { "\($0)" } ?? "")|\(floating)|\(chrome.isVerticalBar)"
        if cachedShop?.key != key {
            let tool = floating
                ? UKSongDetailShopAction.tool(
                    tone: shopTone, chrome: chrome, floating: true
                ) { [weak self] in self?.presentShop() }
                : UKPageTool(
                    order: PageToolOrder.primary,
                    item: UKSongDetailShopItemFactory.make(
                        tone: shopTone, chrome: chrome
                    ) { [weak self] in self?.presentShop() }
                )
            cachedShop = (key, tool)
        }
        return cachedShop?.tool
    }

    func populatePageMenu(_ state: inout PageToolMenuState) {
        var commands = SongMenuCommands(songId: song.songId)
        if tools.paths { commands.paths = { [weak self] in self?.presentPaths() } }
        if tools.shop, shopOffer != nil { commands.openShop = { [weak self] in self?.presentShop() } }
        state.song = commands
    }

    private func presentShop() {
        guard tools.shop, let offer = shopOffer else { return }
        UKOfficialShopBrowser.present(offer.shopUrl, from: self)
    }

    private func presentPaths() {
        guard let first = pathInstruments.first else { return }
        let layout = ukWindowLayout
        let coverage = SongPathsPolicy.coverage(layout)
        let pathDefault = PathDisplayMode(rawValue: UserDefaults.standard.string(forKey: "fst.settings.pathDefaultView") ?? "") ?? .image
        let page = UKSongPathsViewController(
            song: song, context: context.with { $0.surface = .sheet }, instruments: pathInstruments, firstInstrument: first,
            defaultDisplay: pathDefault, warnAboutKaraoke: visibleInstruments.contains(.karaoke), coverage: coverage
        )
        UKSheet.present(page, from: self, title: nil, closeIdentifier: "fst.paths.close", size: .large, sizing: .page, coverage: coverage)
    }

    // MARK: Loading

    private func gateChanged() {
        guard isViewLoaded else { return }
        let key = gateKey
        guard requestedGate != key else { return }
        requestedGate = key
        firstMount?.cancel()
        firstMount = nil
        gateTask?.cancel()
        gateTask = nil
        gateGeneration &+= 1
        pendingHistoryPreToken = nil; pendingBandPreToken = nil
        let cancelledHistory = historyRefresh.cancel() || pendingHistoryEntries != nil || deferredSwapHistoryReason != nil
        let cancelledBands = bandRefresh.cancel() || pendingBandState != nil
        pendingHistoryEntries = nil; pendingBandState = nil; deferredSwapHistoryReason = nil
        refreshGate.cancel(key: "song-detail.history"); refreshGate.cancel(key: "song-detail.bands")
        if cancelledHistory { historySyncObserver?.invalidateApplied() }
        if cancelledBands { bandSyncObserver?.invalidateApplied() }
        if loadedGate == key {
            if !ready { prepareFirstContent(for: key) }
            else { finalizeGateSyncTokensIfReady() }
            return
        }
        gateTask = Task { [weak self] in await self?.loadGate(key) }
    }

    /// First appearance: read every visible chart's top ten, the selected player's history
    /// for this song, the band previews and the Item Shop feed in parallel, then show the
    /// page. Later key changes refresh the history quietly; the cards reload themselves.
    private func loadGate(_ key: GateKey) async {
        guard loadedGate != key else { return }
        let generation = gateGeneration
        func clearTask() {
            if gateGeneration == generation { gateTask = nil }
        }
        if ready {
            pendingHistoryPreToken = session.syncToken(for: Self.historySyncDomains)
            pendingBandPreToken = bandKey != currentBandKey ? session.syncToken(for: Self.bandSyncDomains) : nil
            async let bands: Void = loadBandsIfNeeded()
            await loadHistory()
            await bands
            guard !Task.isCancelled, key == gateKey else { clearTask(); return }
            clearTask()
            loadedGate = key
            applyHistory(reason: .userIntentChange)
            finalizeGateSyncTokensIfReady()
            return
        }
        pendingHistoryPreToken = session.syncToken(for: Self.historySyncDomains)
        pendingBandPreToken = bandKey != currentBandKey ? session.syncToken(for: Self.bandSyncDomains) : nil
        async let history: Void = loadHistory()
        async let bands: Void = loadBandsIfNeeded()
        async let shop: Void = loadShopIfNeeded()
        let previews = await SongDetailPreloader.previews(
            session: session, song: song, instruments: previewInstruments, leeway: key.leeway
        )
        await history
        await bands
        await shop
        guard !Task.isCancelled, key == gateKey else { clearTask(); return }
        clearTask()
        previewPreloads = previews
        loadedGate = key
        let scoreCount = previews.values.reduce(0) { count, state in
            if case let .loaded(payload) = state { return count + payload.leaderboard.entries.count }
            return count
        }
        let bandCount: Int
        if case let .loaded(payload, _) = bandPreviews {
            bandCount = payload.response.bands.reduce(0) { $0 + $1.entries.count }
        } else { bandCount = 0 }
        let viewport = scrollView.bounds.height
        hasDensePreviews = viewport > 0 && CGFloat(scoreCount + bandCount) * UKLeaderboardRowMetrics.minHeight > 2 * viewport
        prepareFirstContent(for: key)
    }

    private func finalizeGateSyncTokensIfReady() {
        guard ready, gateTask == nil else { return }
        if let token = pendingHistoryPreToken { pendingHistoryPreToken = nil; historySyncObserver?.markApplied(token) }
        if let token = pendingBandPreToken { pendingBandPreToken = nil; bandSyncObserver?.markApplied(token) }
        historySyncObserver?.flushIfNeeded()
        bandSyncObserver?.flushIfNeeded()
    }

    private func loadBandsIfNeeded(force: Bool = false) async {
        let key = currentBandKey
        guard force || bandKey != key else { return }
        pendingBandState = nil
        guard let state = await SongBandPreviewLoader.load(session: session, songId: song.songId, accountId: key.accountId) else { return }
        guard !Task.isCancelled, key == currentBandKey else { return }
        if force, bandKey == key, case .failed = state, case .loaded = bandPreviews { return }
        bandPreviews = state
        bandKey = key
        for view in bandViews.values { view.state = state }
    }

    private func reloadBands() async {
        if case .loaded = bandPreviews {} else {
            bandPreviews = .loading
            for view in bandViews.values { view.state = .loading }
        }
        await loadBandsIfNeeded(force: true)
    }

    private func loadHistory() async {
        guard let accountId = session.selectedPlayer?.accountId else {
            historyEntries = []
            return
        }
        if let entries = await fetchHistoryEntries() {
            guard !Task.isCancelled, session.selectedPlayer?.accountId == accountId else { return }
            historyEntries = entries
        } else if !Task.isCancelled, !(ready && !historyEntries.isEmpty) { historyEntries = [] }
    }

    private func fetchHistoryEntries() async -> [ScoreHistoryEntry]? {
        guard let accountId = session.selectedPlayer?.accountId else { return [] }
        do {
            let payload = try await session.songHistory(accountId: accountId, songId: song.songId)
            try Task.checkCancellation()
            return payload.state == .available ? payload.response.history.filter { $0.songId == song.songId } : []
        } catch {
            return nil
        }
    }

    private func schedulePendingHistoryAdoption(reason: InPlaceRefreshReason) {
        pendingHistoryReason = reason
        refreshGate.perform("song-detail.history") { [weak self] in self?.adoptPendingHistory() }
    }

    private func adoptPendingHistory() {
        guard ready, gateTask == nil, loadedGate == gateKey else { return }
        if let pending = pendingHistoryEntries {
            pendingHistoryEntries = nil
            if pending.accountId == session.selectedPlayer?.accountId { historyEntries = pending.entries }
        }
        applyHistory(reason: pendingHistoryReason)
    }

    private func scheduleHistoryBackgroundRefresh(token: SyncRefreshToken) {
        let expectedGateGeneration = gateGeneration
        historyRefresh.refresh(token) { [weak self] in
            guard let self else { return }
            let expectedAccountId = self.session.selectedPlayer?.accountId
            guard let entries = await self.fetchHistoryEntries() else { return }
            guard !Task.isCancelled, self.gateGeneration == expectedGateGeneration,
                  self.session.selectedPlayer?.accountId == expectedAccountId, self.ready,
                  self.gateTask == nil, self.loadedGate == self.gateKey else { return }
            self.pendingHistoryEntries = (entries, expectedAccountId)
            self.schedulePendingHistoryAdoption(reason: .backgroundSync)
        }
    }

    private var currentBandKey: BandKey {
        BandKey(accountId: session.selectedPlayer?.accountId, bandType: session.selectedBand?.bandType,
                bandTeamKey: session.selectedBand?.teamKey)
    }

    private func scheduleBandBackgroundRefresh(token: SyncRefreshToken, force: Bool) {
        if force { bandRefresh.cancel(); pendingBandState = nil }
        let expectedGateGeneration = gateGeneration
        bandRefresh.refresh(token) { [weak self] in
            guard let self else { return }
            let expected = self.currentBandKey
            guard let state = await SongBandPreviewLoader.load(session: self.session, songId: self.song.songId, accountId: expected.accountId) else { return }
            guard !Task.isCancelled, self.gateGeneration == expectedGateGeneration,
                  self.ready, self.gateTask == nil, self.loadedGate == self.gateKey, self.currentBandKey == expected else { return }
            if case .failed = state, case .loaded = self.bandPreviews { return }
            self.pendingBandState = (state, expected)
            self.refreshGate.perform("song-detail.bands") { [weak self] in self?.adoptPendingBandState() }
        }
    }

    private func adoptPendingBandState() {
        guard ready, gateTask == nil, loadedGate == gateKey, let pending = pendingBandState else { return }
        pendingBandState = nil
        guard pending.key == currentBandKey else { return }
        bandKey = pending.key; bandPreviews = pending.state
        for view in bandViews.values { view.state = pending.state }
    }

    private func shopTaskMaybeChanged() {
        let key = ShopTaskKey(hidden: hideShop, contentShown: ready)
        guard key != shopTaskKey else { return }
        shopTaskKey = key
        guard ready else { return }
        shopTask?.cancel()
        shopTask = Task { [weak self] in
            await self?.loadShopIfNeeded()
            self?.ukPageToolsDidChange()
        }
    }

    /// Read the Item Shop feed unless it is hidden or already loaded/synced.
    private func loadShopIfNeeded() async {
        guard !hideShop, session.currentShop == nil else { return }
        if session.dataRouter.connectivity == .offline {
            await session.loadShopFromDisk()
            return
        }
        _ = try? await session.shop()
    }

    // MARK: Content

    private enum Preview {
        case chart(Instrument), band(BandType)
    }

    /// Spreads first-load card construction and layout across display updates behind the
    /// existing spinner. No preview issues a speculative request as part of this layout.
    private func prepareFirstContent(for key: GateKey) {
        firstMount?.cancel()
        firstMount = nil
        guard hasDensePreviews, viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive,
              !UKAccessibility.reduceMotion, !UIAccessibility.isVoiceOverRunning else {
            ready = true
            showContent(prepared: false)
            return
        }
        scrollView.isHidden = false
        scrollView.alpha = 0
        scrollView.isUserInteractionEnabled = false
        scrollView.accessibilityElementsHidden = true
        let mounts = rebuildContent(covered: true, historyReason: .initialLoad)
        firstMount = Task { @MainActor [weak self] in
            let frame = UKOpeningFrame()
            for (slot, preview) in mounts {
                await frame.next()
                guard !Task.isCancelled, let self, self.loadedGate == key, self.gateKey == key else { return }
                slot.ukPin(self.makePreview(preview))
                self.view.layoutIfNeeded()
            }
            guard !Task.isCancelled, let self, self.loadedGate == key, self.gateKey == key else { return }
            self.firstMount = nil
            self.ready = true
            self.showContent(prepared: true)
        }
    }

    private func showContent(prepared: Bool) {
        loadingFill?.removeFromSuperview()
        loadingFill = nil
        scrollView.isHidden = false
        scrollView.alpha = 1
        scrollView.isUserInteractionEnabled = true
        scrollView.accessibilityElementsHidden = false
        pageTopScrollEdge = UKScrollEdge(scrollView: scrollView)
        updateTopScrollEdge()
        if prepared {
            applyHistory(reason: .initialLoad)
            fadeContent()
        } else { rebuildContent(historyReason: .initialLoad) }
        previewPreloads = [:]
        finalizeGateSyncTokensIfReady()
        shopTaskKey = ShopTaskKey(hidden: hideShop, contentShown: true)
        ukPageToolsDidChange()
        refreshQuickLinks(measureAfterLayout: true)
    }

    @discardableResult
    private func rebuildContent(covered: Bool = false, historyReason: InPlaceRefreshReason = .userIntentChange) -> [(UIView, Preview)] {
        previewFrames.removeAll()
        previewLayoutKey = nil
        cardViews.values.forEach { $0.teardown() }
        bandViews.values.forEach { $0.teardown() }
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        cardViews = [:]
        bandViews = [:]
        let hero = makeHero()
        self.hero = hero
        contentStack.addArrangedSubview(hero)
        let intensity = makeIntensity()
        contentStack.addArrangedSubview(intensity)
        historyHolder.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(historyHolder)
        applyHistory(reason: historyReason)
        var mounts: [(UIView, Preview)] = []
        func place(_ preview: Preview) -> UIView {
            guard covered else { return makePreview(preview) }
            let slot = UIView()
            mounts.append((slot, preview))
            return slot
        }
        let cards = previewInstruments.map { place(.chart($0)) }
        let grid = makePreviewGrid(cards)
        cardGrid = grid
        contentStack.addArrangedSubview(grid)
        let bands = BandType.allCases.map { place(.band($0)) }
        let bandGrid = makePreviewGrid(bands)
        self.bandGrid = bandGrid
        contentStack.addArrangedSubview(bandGrid)
        if !covered { fadeContent() }
        refreshQuickLinks(measureAfterLayout: true)
        view.setNeedsLayout()
        return mounts
    }

    private func makePreview(_ preview: Preview) -> UIView {
        switch preview {
        case let .chart(instrument):
            let card = UKSongScorePreviewView(song: song, instrument: instrument, context: context,
                                              preloaded: previewPreloads.removeValue(forKey: instrument),
                                              refreshGate: refreshGate)
            cardViews[instrument] = card
            return card
        case let .band(bandType):
            let view = UKSongBandPreviewView(song: song, bandType: bandType, state: bandPreviews, context: context, refreshGate: refreshGate) { [weak self] in
                guard let self else { return }
                Task { await self.reloadBands() }
            }
            bandViews[bandType] = view
            return view
        }
    }

    private func fadeContent() {
        guard fadesEnabled else { return }
        if let hero { UKFadeIn.fadeIn(hero, staggerIndex: 0) }
        if let intensity { UKFadeIn.fadeIn(intensity, staggerIndex: 1) }
        let cards: [UIView] = previewInstruments.compactMap { cardViews[$0] as UIView? }
            + BandType.allCases.compactMap { bandViews[$0] as UIView? }
        for (index, card) in cards.enumerated() {
            UKFadeIn.fadeIn(card, staggerIndex: index + 3)
        }
    }

    /// Reuses the measured UIKit grid for both preview groups; each card remains
    /// one accessibility container, read in catalogue order.
    private func makePreviewGrid(_ cards: [UIView]) -> UKProfileColumnGrid {
        let grid = UKProfileColumnGrid(
            columns: .fixed(previewColumns),
            spacing: SongDetailCardColumns.spacing, rowSpacing: SongDetailCardColumns.rowSpacing
        )
        grid.layoutProvider = { [weak self] in self?.ukLayout ?? .standardPhone }
        let width = contentStack.layoutMarginsGuide.layoutFrame.width
        if width > 0 { grid.prepare(width: width) }
        grid.setCells(cards)
        grid.accessibilityElements = cards
        return grid
    }

    /// The instrument and band preview grids share one two-column, split- and AX-aware rule.
    private var previewColumns: Int {
        guard !ukIsNarrowedBySplit,
              !traitCollection.preferredContentSizeCategory.isAccessibilityCategory else { return 1 }
        let width = contentStack.layoutMarginsGuide.layoutFrame.width + WideColumns.rowMargins
        return WideColumns.count(
            layout: ukLayout,
            width: width > WideColumns.rowMargins ? width : nil
        )
    }

    // MARK: Hero

    private func makeHero() -> UIView {
        let art = UKArtworkTileView(size: 96)
        art.configure(raw: song.albumArt, session: session)
        heroArt = art
        let yearLabel = UKLabel(song.year.map { $0.formatted(.number.grouping(.never)) })
        yearLabel.isHidden = song.year == nil
        heroYearLabel = yearLabel
        let text = UKSongHeaderTextView(
            title: song.title, artist: song.artist, titleFont: UKFont.font(.title1, weight: .bold), spacing: 8, details: [yearLabel]
        )
        heroTitle = text.titleView
        heroArtist = text.artistView
        let row = UIStackView(arrangedSubviews: [art, text])
        row.spacing = 16
        row.alignment = .top
        let holder = UIView()
        row.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: holder.leadingAnchor), row.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            row.topAnchor.constraint(equalTo: holder.topAnchor), row.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
        ])
        // The page's h1: the rotor's first heading.
        holder.isAccessibilityElement = true
        holder.accessibilityTraits = .header
        holder.accessibilityLabel = heroAccessibilityLabel(for: song)
        holder.accessibilityIdentifier = "fst.song-detail.hero-title"
        return holder
    }

    private func heroAccessibilityLabel(for song: Song) -> String {
        var parts = [song.title, song.artist]
        if let year = song.year { parts.append(year.formatted(.number.grouping(.never))) }
        return parts.joined(separator: ", ")
    }

    private func updateSongMetadata(from previous: Song) {
        let motion = InPlaceRefreshMotion.resolve(
            reason: .backgroundSync, hasLoadedContent: ready,
            reduceMotion: UKAccessibility.reduceMotion || UIAccessibility.isVoiceOverRunning,
            stillBackground: DebugAnimationOverride.stillBackground,
            keepFades: DebugAnimationOverride.keepFades,
            fadeInEnabled: UKFadeIn.isEnabled
        )
        if song.title != previous.title {
            if let heroTitle {
                UKInPlaceValueUpdater.crossfade(heroTitle, motion: motion) { heroTitle.text = self.song.title }
            }
            ukSetPageTitle(
                song.title, mode: .inline,
                keepsNavigationBarVisible: true, managesCustomTitleView: true
            )
        }
        if song.artist != previous.artist, let heroArtist {
            UKInPlaceValueUpdater.crossfade(heroArtist, motion: motion) { heroArtist.text = self.song.artist }
        }
        if song.year != previous.year, let heroYearLabel {
            let text = song.year.map { $0.formatted(.number.grouping(.never)) }
            UKInPlaceValueUpdater.crossfade(heroYearLabel, motion: motion) {
                heroYearLabel.text = text
                heroYearLabel.isHidden = text == nil
            }
        }
        if song.albumArt != previous.albumArt {
            heroArt?.configure(raw: song.albumArt, session: session)
        }
        hero?.accessibilityLabel = heroAccessibilityLabel(for: song)
        if song.title != previous.title || song.artist != previous.artist
            || song.year != previous.year || song.albumArt != previous.albumArt {
            applyBarTitle(animated: false)
        }
        if song.difficulty != previous.difficulty || song.usesKeyboardIcon != previous.usesKeyboardIcon,
           let intensity {
            let nextCard = makeIntensityCard()
            if let previousCard = intensityCard {
                intensity.removeArrangedSubview(previousCard)
                previousCard.removeFromSuperview()
            }
            intensityCard = nextCard
            intensity.addArrangedSubview(nextCard)
        }
    }

    private func measureHeroTitle() {
        let measured: UIView? = reclaimedTopInset > 0 ? hero : heroTitle
        guard let measured, measured.window != nil else { return }
        let bottom = measured.convert(measured.bounds, to: scrollView).maxY
        if abs(bottom - heroTitleBottom) > 0.5 {
            heroTitleBottom = bottom
            updateHeroHidden()
        }
    }

    private func updateHeroHidden() {
        let offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let hidden = SongHeaderScrollAway.isHidden(offset: offset, headerBottom: heroTitleBottom)
        guard hidden != heroTitleHidden else { return }
        heroTitleHidden = hidden
        applyBarTitle(animated: !UKAccessibility.reduceMotion)
        updateTopScrollEdge()
    }

    /// The pinned bar title: one persistent view mounted in ``UKPinnedTitleSlot``, hidden
    /// until the hero title scrolls away so crossing the threshold mid-scroll allocates no
    /// views, starts no artwork spinner, and triggers no `UINavigationBar` transition.
    private func applyBarTitle(animated: Bool) {
        let key = "\(song.songId)|\(song.title)|\(song.artist)|\(song.year.map(String.init) ?? "")|\(song.albumArt ?? "")"
        if barTitleKey != key || barTitleView == nil {
            let title = UKSongBarTitleView(
                song: song, session: session, caption: UKSongBarTitleView.detailCaption(for: song),
                identifier: "fst.song-detail.pinned-title"
            )
            barTitleView = title
            barTitleKey = key
            titleSlot.setTitle(title)
        } else {
            titleSlot.ensureAttached()
        }
        titleSlot.setShown(heroTitleHidden, animated: animated)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if limitsPreviewDrawing { updatePreviewPaint() }
        updateHeroHidden()
        quickLinks.scrollViewDidScroll()
    }

    private var isPreviewCullingBlocked: Bool {
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory { return true }
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            return AccessibilitySettings.isApplicationAccessibilityEnabled
        }
        #endif
        if UIAccessibility.isVoiceOverRunning
            || UIAccessibility.isSwitchControlRunning
            || UIAccessibility.isAssistiveTouchRunning {
            return true
        }
        return ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private func invalidatePreviewFramesAndLocate() {
        previewLayoutKey = nil
        locatePreviewBodies()
    }

    /// Cache preview card frames after layout changes, never during a scroll. Applies on
    /// both compact and regular widths (including iPhone Duo unfolded and iPad) while
    /// keeping the entire tree available whenever assistive technology or an accessibility
    /// text size is active.
    private func locatePreviewBodies() {
        let limited = hasDensePreviews && !isPreviewCullingBlocked && view.window != nil
        guard limited || limitsPreviewDrawing else { return }
        let key = PreviewLayoutKey(
            width: scrollView.bounds.width,
            contentSize: scrollView.contentSize,
            cardCount: cardViews.count,
            bandCount: bandViews.count,
            limited: limited
        )
        if previewLayoutKey == key, limitsPreviewDrawing == limited {
            updatePreviewPaint()
            return
        }
        previewLayoutKey = key
        limitsPreviewDrawing = limited
        if limited {
            previewFrames.removeAll(keepingCapacity: true)
            previewFrames.reserveCapacity(cardViews.count + bandViews.count)
            for card in cardViews.values {
                previewFrames.append((card.convert(card.bounds, to: scrollView), card))
            }
            for card in bandViews.values {
                previewFrames.append((card.convert(card.bounds, to: scrollView), card))
            }
            updatePreviewPaint()
        } else {
            for (_, card) in previewFrames {
                if let body = card.currentBody, body.isHidden { body.isHidden = false }
            }
            previewFrames.removeAll()
        }
    }

    private func updatePreviewPaint() {
        let viewport = scrollView.bounds
        let lead = viewport.insetBy(dx: 0, dy: -120)
        for (frame, card) in previewFrames {
            let hidden = limitsPreviewDrawing && !viewport.isEmpty && !frame.isEmpty && !lead.intersects(frame)
            if let body = card.currentBody, body.isHidden != hidden { body.isHidden = hidden }
        }
    }

    // MARK: Intensity

    private func makeIntensity() -> UIView {
        let header = UKSectionHeaderView("Intensity")
        intensityHeader = header
        let card = makeIntensityCard()
        intensityCard = card
        let column = UIStackView(arrangedSubviews: [header, card])
        column.axis = .vertical
        column.spacing = 12
        column.accessibilityContainerType = .semanticGroup
        column.accessibilityIdentifier = "fst.song-detail.intensity"
        intensity = column
        return column
    }

    private func makeIntensityCard() -> UIView {
        let iconSide: CGFloat = 22
        let cells: [UIView] = Instrument.allCases.compactMap { instrument in
            guard SongDetailPlan.charted(song).contains(instrument), let level = song.difficulty?.chartedValue(for: instrument) else { return nil }
            let icon = UKInstrumentIconView(
                instrument, keyboard: song.usesKeyboardIcon && (instrument == .lead || instrument == .proLead), size: iconSide
            )
            let row = UIStackView(arrangedSubviews: [icon, UKDifficultyMeterView(level: level, raw: true), UIView()])
            row.spacing = 8
            row.alignment = .center
            return row
        }
        let card = UKCardView(cornerRadius: 16)
        let rows = UIStackView()
        rows.axis = .vertical
        rows.spacing = 10
        for start in stride(from: 0, to: cells.count, by: 2) {
            let pair = UKHingeColumnsView()
            pair.spacing = HingeColumns.defaultGridGutter
            pair.layoutProvider = { [weak self] in self?.ukLayout ?? .standardPhone }
            pair.translatesAutoresizingMaskIntoConstraints = false
            for (offset, cell) in cells[start ..< min(start + 2, cells.count)].enumerated() {
                let host = offset == 0 ? pair.leadingContent : pair.trailingContent
                cell.translatesAutoresizingMaskIntoConstraints = false
                host.addSubview(cell)
                NSLayoutConstraint.activate([
                    cell.leadingAnchor.constraint(equalTo: host.leadingAnchor), cell.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                    cell.topAnchor.constraint(equalTo: host.topAnchor), cell.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                ])
            }
            pair.heightAnchor.constraint(equalToConstant: iconSide).isActive = true
            rows.addArrangedSubview(pair)
        }
        card.embed(rows, insets: UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14))
        return card
    }

    // MARK: Score History

    private func applyHistory(reason: InPlaceRefreshReason = .initialLoad) {
        guard ready else { return }
        let motion: InPlaceRefreshMotion
        switch UKInPlaceRefresh.motion(for: scrollView, isUserInteracting: refreshGate.isUserInteracting,
                                       reason: reason, hasLoadedContent: historyView != nil) {
        case .deferred:
            schedulePendingHistoryAdoption(reason: reason)
            return
        case let .instant(value), let .animated(value): motion = value
        }
        let shows = showsScoreHistory
        if shows {
            if let existing = historyView {
                if existing.isSwapping {
                    deferredSwapHistoryReason = (deferredSwapHistoryReason == .backgroundSync || reason == .backgroundSync) ? .backgroundSync : reason
                    return
                }
                let changed = preserveHistoryAnchor(reason: reason) {
                    existing.update(song: song, entries: historyEntries, pool: previewInstruments,
                                    currentSeason: session.catalogCurrentSeason, viewportWidth: view.bounds.width.rounded(), motion: motion)
                }
                if changed {
                    needsQuickLinksMeasure = true
                    view.setNeedsLayout()
                }
                return
            }
            let preferred = historyView?.chosen ?? historyInstrument
            let section = UKSongScoreHistoryView(
                song: song, entries: historyEntries, pool: previewInstruments, preferred: preferred,
                currentSeason: session.catalogCurrentSeason, viewportWidth: view.bounds.width.rounded(), context: context
            )
            section.onContentSizeChange = { [weak self] in
                self?.applyHistory(reason: .backgroundSync)
            }
            section.onSwapFinished = { [weak self] in
                guard let self, let pending = self.deferredSwapHistoryReason else { return }
                self.deferredSwapHistoryReason = nil
                self.applyHistory(reason: pending)
            }
            historyView = section
            historyHolder.addSubview(section)
            NSLayoutConstraint.activate([
                section.leadingAnchor.constraint(equalTo: historyHolder.leadingAnchor), section.trailingAnchor.constraint(equalTo: historyHolder.trailingAnchor),
                section.topAnchor.constraint(equalTo: historyHolder.topAnchor), section.bottomAnchor.constraint(equalTo: historyHolder.bottomAnchor),
            ])
            preserveHistoryAnchor(reason: reason) { historyHolder.isHidden = false; return true }
            if reason == .initialLoad, fadesEnabled { UKFadeIn.fadeIn(section, staggerIndex: 2) }
            refreshQuickLinks(measureAfterLayout: true)
        } else {
            deferredSwapHistoryReason = nil
            guard historyView != nil || !historyHolder.isHidden else { return }
            let focused = historyView.flatMap { history in
                (UKAccessibility.focusedVoiceOverElement() as? UIView)?.isDescendant(of: history) == true ? history : nil
            }
            historyInstrument = historyView?.chosen ?? historyInstrument
            historyView?.removeFromSuperview()
            historyView = nil
            preserveHistoryAnchor(reason: reason) { historyHolder.isHidden = true; return true }
            if focused != nil {
                UKInPlaceRefresh.postFocusFallbackIfDeleted(focus: "history", old: ["history", "cards"], new: ["cards"],
                    viewForItem: { _ in self.cardGrid }, emptyFallbackView: { self.bandGrid })
            }
            refreshQuickLinks(measureAfterLayout: true)
        }
    }

    @discardableResult
    private func preserveHistoryAnchor(reason: InPlaceRefreshReason, changes: () -> Bool) -> Bool {
        guard reason == .backgroundSync, let anchor = cardGrid ?? bandGrid,
              anchor.window != nil, anchor.superview != nil else { return changes() }
        let captured = anchor.convert(anchor.bounds, to: scrollView).minY - scrollView.contentOffset.y
        let min = -scrollView.adjustedContentInset.top
        let wasAtTop = scrollView.contentOffset.y <= min + 1
        let changed = changes()
        guard changed else { return false }
        view.layoutIfNeeded()
        let current = anchor.convert(anchor.bounds, to: scrollView).minY - scrollView.contentOffset.y
        let postMin = -scrollView.adjustedContentInset.top
        let postMax = max(postMin, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        let target = InPlaceDiffPlan<String>.clampedTargetOffset(capturedViewportY: captured, currentViewportY: current,
            currentOffset: scrollView.contentOffset.y, minOffset: postMin, maxOffset: postMax, wasAtTop: wasAtTop)
        if abs(target - scrollView.contentOffset.y) > 0.5 { scrollView.contentOffset.y = target }
        return true
    }

    // MARK: Quick Links

    private func refreshQuickLinks(measureAfterLayout: Bool = false) {
        let sections = tools.quickLinks
            ? SongDetailPlan.quickLinkSections(previewInstruments: previewInstruments, showsScoreHistory: showsScoreHistory) : []
        let ids = sections.map(\.id)
        if lastQuickLinkSectionIDs != ids {
            lastQuickLinkSectionIDs = ids
            quickLinks.controller.configure(title: "Quick Links", explicit: sections)
        }
        if measureAfterLayout {
            needsQuickLinksMeasure = true
            view.setNeedsLayout()
        } else { quickLinks.scrollViewDidScroll() }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { refreshGate.setUserInteracting(true) }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { refreshGate.setUserInteracting(false) }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { refreshGate.setUserInteracting(false) }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { refreshGate.flush() }

    private func sectionView(_ id: String) -> UIView? {
        if id == "intensity" { return intensity }
        if id == "score-history" { return historyView }
        if id.hasPrefix("instrument-"), let instrument = Instrument(rawValue: String(id.dropFirst("instrument-".count))) { return cardViews[instrument] }
        if id.hasPrefix("band-"), let band = BandType(rawValue: String(id.dropFirst("band-".count))) { return bandViews[band] }
        return nil
    }

    private func rect(forSection id: String) -> CGRect? {
        guard let view = sectionView(id), view.window != nil, !view.isHidden, view.superview != nil else { return nil }
        return view.convert(view.bounds, to: scrollView)
    }

    private func element(forSection id: String) -> NSObject? {
        switch id {
        case "intensity": intensityHeader
        case "score-history": historyView?.headerElement
        default:
            if id.hasPrefix("band-"), let band = BandType(rawValue: String(id.dropFirst("band-".count))) { bandViews[band]?.headerElement } else { sectionView(id) }
        }
    }
}

#if DEBUG
/// A clear, inert element whose frame and accessibility frame follow the Song Detail
/// controller's `safeAreaLayoutGuide`; absent unless a Debug journey opts in.
private final class UKSongDetailSafeAreaProbe: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "fst.song-detail.debug.safe-area"
        accessibilityLabel = "Song Detail safe area"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let measured = window.map { convert(bounds, to: $0) } ?? bounds
        accessibilityValue = [
            "x=\(measured.minX)", "y=\(measured.minY)",
            "width=\(measured.width)", "height=\(measured.height)",
        ].joined(separator: ";")
    }
}
#endif
#endif
