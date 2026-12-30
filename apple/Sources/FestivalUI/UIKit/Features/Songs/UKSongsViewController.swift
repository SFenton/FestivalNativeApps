#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Identifiers

/// A section of the Songs list.
enum UKSongsSectionID: Hashable {
    case notices
    /// One titled section, or two one-song sections side by side on a two-column line.
    case group(String, beside: String? = nil)

    /// The section keys on this line, leading first.
    var groupKeys: [String] {
        switch self {
        case .notices: []
        case let .group(key, beside): [key] + (beside.map { [$0] } ?? [])
        }
    }
}

/// An item of the Songs list.
enum UKSongsItem: Hashable, Sendable {
    case notice(UKSongsDisclosureKind)
    case song(String)
}

/// Stable semantic identity for a notice, independent of its index or changing text.
enum UKSongsDisclosureKind: Hashable, Sendable {
    case refreshError, freshness(String), retryPlayer, chooseProfile

    init(_ disclosure: SongsDisclosure) {
        switch disclosure {
        case .refreshError: self = .refreshError
        case let .freshness(_, symbol, identifier): self = .freshness(identifier ?? symbol)
        case .retryPlayer: self = .retryPlayer
        case .chooseProfile: self = .chooseProfile
        }
    }
}

// MARK: - Songs

/// The Songs catalogue page (``SongsScreen``) in UIKit: a diffable compositional collection view
/// of material row cards under a floating section bar, with the A–Z rail, Quick Links, the
/// Sort and Filter tools, the Search Songs field and the loading, failed, empty and paused
/// states. All filtering, sorting, grouping and provenance rules come from ``SongsPipeline``.
final class UKSongsViewController: UIViewController, UICollectionViewDelegate, UKPageToolsProviding, UKScrollReflowSource {
    // MARK: State

    let context: UKContext
    var session: FestivalSession { context.session }

    /// The catalogue read, as ``SongsScreen/LoadState``.
    enum LoadState {
        case loading
        case loaded(CatalogPayload)
        case failed(ServiceIssue)

        var isLoading: Bool {
            if case .loading = self { return true }
            return false
        }

        var isLoaded: Bool {
            if case .loaded = self { return true }
            return false
        }
    }

    /// Rows have been shown with the selected profile's scores, or with no profile selected.
    var hasShownSongs = false

    /// What the content region shows.
    enum Presented {
        case loading
        case failed(ServiceIssue)
        case savedFiltersInvalid(String)
        case sortFailed(String)
        case empty(search: String, filtersApplied: Bool, restricting: Bool, disclosures: [SongsDisclosure])
        case list

        /// Whether this presentation exposes the Duo bottom filter/sort/filter row.
        var allowsBottomFilterRow: Bool {
            switch self {
            case .list, .empty, .sortFailed: true
            case .loading, .failed, .savedFiltersInvalid: false
            }
        }
    }

    var state: LoadState = .loading
    var refreshFailure: String?
    var searchText = ""
    var settledSearch = ""
    var instrument: Instrument? {
        didSet {
            PagePreferenceStore().set(PagePreferences.songsInstrument, instrument)
        }
    }
    var navigationNotice: String? {
        didSet {
            if navigationNotice != oldValue, isViewLoaded { updateNavigationNotice() }
        }
    }
    var settings = SongsSettings.load()
    private(set) var metadataOrder = UKSettings.songRowMetadataOrder()
    var visibleInstruments: Set<Instrument>
    var shownRevision: Int
    private var observedSongSettingsResetRevision = -1
    var refreshing = false
    /// A publication refresh has run, so the page anchor (focus target) exists.
    var hasRefreshed = false
    let refreshAnchor = UIView()
    let refreshMarker = UIView()
    #if DEBUG
    let debugPublicationMarker = UIView()
    #endif
    var isVisible = false
    var presented = Presented.loading
    var visibleSongs: [Song] = []
    var groups: [SongsListGroup]?
    var showsIndex = false
    var indexSections: [SongSection] = []
    var disclosures: [SongsDisclosure] = []
    var lastDisclosures: [SongsDisclosure] = []
    var songsById: [String: Song] = [:]
    var songsByIdPayload: Int?
    var songsByIdCatalogRevision = -1
    var effectiveMode = SongSortMode.title
    /// The sort whose unsearched list offered Quick Links. Their button keeps its place in
    /// the search row, unavailable, while a search leaves too few sections to jump between.
    var quickLinksSlotMode: SongSortMode?
    var lastReorderKey: [String] = []
    var lastSnapshotKey: [String] = []
    var pendingRefreshReason: InPlaceRefreshReason = .userIntentChange
    var tools: [UKPageTool] = []
    var toolsToken: [String] = []
    struct GridFit: Equatable {
        let columns: Int
        let band: HingeBand?
        let width: CGFloat
        let index: Bool
        let grouped: Bool
        let coverNotices: Bool
        let noticeInsets: NSDirectionalEdgeInsets
    }
    var lastGridFit: GridFit?
    /// The column count the applied section lines were built for.
    var sectionLineColumns = 1

    /// Every visual input that affects rendered song cells without changing snapshot membership.
    struct RowRenderSignature: Equatable {
        let visibleInputs: SongsVisibleInputs
        let metadata: SongMetadataVisibility
        let fieldOrder: [MetadataField]
        let disableShopHighlighting: Bool
        let showInstrumentIcons: Bool
        let visibleInstruments: Set<Instrument>
        let instrument: Instrument?
        let sortMode: SongSortMode
        let invalidScoreLeeway: Double?
        let overThresholdCharts: Set<Instrument>
        let highContrast: Bool
        let allowsPanel: Bool
        let foldBand: HingeBand?
        let contentSizeCategory: UIContentSizeCategory
    }
    var lastRowRenderSignature: RowRenderSignature?

    // MARK: Views

    let listContainer = UIView()
    var lastPlacement: SongsFilterFieldPlacement?
    var restoreBottomEndOnTextSize = false
    var quickLinksKey: [String] = []
    var teleporting = false
    var debugPushed = false
    var debugParked = false
    /// The pinned-heading fade most recently applied to visible and newly reused rows.
    var sectionFadeEdge: CGFloat?
    var sectionFadeVisibleTop: CGFloat = 0
    var sectionFadeDepth: CGFloat = 0
    /// Finishes a large title's part-way collapse once the list rests (issue #560).
    lazy var titleRest = LargeTitleRestWatch(
        isInteracting: { [weak self] in self?.indexScrollChrome.listNudger.isInteracting ?? false },
        settle: { [weak self] target in
            if self?.indexScrollChrome.listNudger.settleLargeTitle(at: target) == true {
                MainThreadStallMonitor.count("songs.largeTitle.settle")
            }
        }
    )
    lazy var collectionView = UKScrollReflowCollectionView(frame: .zero, collectionViewLayout: makeLayout())
    var dataSource: UICollectionViewDiffableDataSource<UKSongsSectionID, UKSongsItem>!
    let indexView = UKSongSectionIndexView()
    let indexScrollChrome = SongsScrollChrome()
    var gate: UKReloadGate!
    var gateTop: NSLayoutConstraint!
    var navigationBanner: UIView?
    var navigationBannerTrailing: NSLayoutConstraint?
    var statusView: UIView?
    weak var statusFieldLimit: NSLayoutConstraint?
    private var pageTopScrollEdge: UKScrollEdge?
    private var reflowSettleObserver: NSObjectProtocol?
    var bottomEdge: UKScrollEdge?
    var bottomField: UKBottomSearchField?
    var bottomFilterActions: UKSongsFilterActions?
    var topFilterRow: UKSongsTopFilterRow?
    var topFilterRowTop: NSLayoutConstraint?
    lazy var chromeGate = UKChromeRevealGate(owner: self)
    lazy var headerSubtitleController = UKSongsHeaderSubtitleController(navigationItem: navigationItem)
    var lastHeaderSubtitle: String?
    var headerTransitionRevision: Int?
    var headerTransitionPending = false
    var preFilterHeaderSubtitle: String?
    let searchController = UISearchController(searchResultsController: nil)
    let topSearchBar = UISearchBar()
    let rowHeightMeasurer = UKSongRowHeightMeasurer()
    let searchDrawerTransition = SearchDrawerTransitionFill.Controller()
    var searchDrawerAccessibility: UKAccessibilityObserver?
    var scrollChromeAccessibility: UKAccessibilityObserver?
    var scrollChromeUsesHardEdge = false
    let observations = UKObservationBag()
    private var listObservation: UKObservation?
    var quickLinks: UKQuickLinks?
    let quickLinksController = QuickLinksController()
    var tasks: [Task<Void, Never>] = []
    var searchTask: Task<Void, Never>?
    var lastTaskKey: [Int] = []
    private var syncObserver: UKSyncRefreshObserver?
    var lastCatalogRevision = 0
    var quietCatalogTask: Task<Void, Never>?
    var renderedVisibleInputs: SongsVisibleInputs?
    var renderedRowContext: RowContext?
    var deferredPublicationRevision: Int?
    var deferredPublicationTask: Task<Void, Never>?
    var pendingRecomputeWhileDeferred = false
    let artworkPrefetchOwner = UUID()
    var artworkLookaheadIndex = SongsArtworkLookaheadIndex(entries: [])
    var artworkLookaheadHandles: [Int: ArtworkPrefetchHandle] = [:]
    var artworkScrollDirection = SongsArtworkDirection.forward
    var lastArtworkScrollOffset: CGFloat?
    var jumpGeneration = 0
    var sectionLandingAnchor: (headerTop: CGFloat, inset: CGFloat)?
    nonisolated(unsafe) var defaultsObserver: NSObjectProtocol?
    nonisolated(unsafe) var presetObserver: NSObjectProtocol?
    nonisolated(unsafe) var artworkPolicyObservers: [NSObjectProtocol] = []

    // MARK: Init

    /// Creates the page.
    ///
    /// - Parameter context: The section's context.
    init(context: UKContext) {
        self.context = context
        instrument = PagePreferenceStore().value(PagePreferences.songsInstrument)
        visibleInstruments = context.visibleInstruments
        shownRevision = context.session.publicationRevision
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        if let presetObserver { NotificationCenter.default.removeObserver(presetObserver) }
        artworkPolicyObservers.forEach(NotificationCenter.default.removeObserver)
        quietCatalogTask?.cancel()
        deferredPublicationTask?.cancel()
    }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "fst.songs.page"
        ukSetPageTitle("Songs", role: .root)
        headerSubtitleController.attach()
        updateHeaderSubtitle()
        chromeGate.onChange = { [weak self] _ in
            guard let self, self.lastPlacement == .system,
                  self.context.shell?.pageToolsRowEdge != .top else { return }
            self.navigationItem.searchController = self.chromeGate.isRevealed ? self.searchController : nil
        }
        buildViews()
        configureDataSource()
        configureSearch()
        gate = UKReloadGate(key: reloadKey, isLoading: true, spinnerLabel: "Loading songs")
        gate.spinnerBottomChromeTopProvider = { [weak self] in self?.bottomField?.ukLoadingChromeTop }
        gate.onReveal = { [weak self] in self?.revealList() }
        gate.onFirstSpinner = { [weak self] in self?.updateHeaderSubtitle() }
        gate.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(gate, at: 0)
        gateTop = gate.topAnchor.constraint(equalTo: view.topAnchor)
        NSLayoutConstraint.activate([
            gate.leadingAnchor.constraint(equalTo: view.leadingAnchor), gate.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            gateTop, gate.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        if navigationNotice != nil { updateNavigationNotice() }
        gate.contentView.addSubview(listContainer)
        listContainer.frame = gate.contentView.bounds
        listContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        listContainer.addSubview(collectionView)
        collectionView.frame = listContainer.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        for proxy in [refreshAnchor, refreshMarker] {
            proxy.isUserInteractionEnabled = false
            proxy.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
            view.addSubview(proxy)
        }
        #if DEBUG
        debugPublicationMarker.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        debugPublicationMarker.isAccessibilityElement = true
        debugPublicationMarker.accessibilityIdentifier = "fst.songs.debug.publication"
        view.addSubview(debugPublicationMarker)
        updateDebugPublicationMarker()
        #endif
        // Inside the gate, the A–Z rail fades, ignores touches and leaves VoiceOver with the rows.
        gate.contentView.addSubview(indexView)
        pageTopScrollEdge = UKScrollEdge(scrollView: collectionView)
        reflowSettleObserver = collectionView.ukScrollReflowOnSettle { [weak self] in
            self?.publicationScrollInteractionEnded()
        }
        indexView.onSelect = { [weak self] id in self?.jumpToSection(id: AnyHashable(id)) }
        refreshScrollChromePolicy()
        scrollChromeAccessibility = UKAccessibilityObserver { [weak self] in
            self?.refreshScrollChromePolicy()
        }
        #if DEBUG
        installSongsReflowTraceIfEnabled()
        #endif
        observeEverything()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isVisible = true
        syncObserver?.viewWillAppear()
        showSavedSongsIfRead()
        observeVisibleList()
        _ = publicationMayHaveChanged()
        updateHeaderSubtitle()
        UKRefreshCommands.shared.register(self) { [weak self] in
            await self?.reloadCatalogue(userInitiated: true)
        }
        quickLinks?.didAppear()
        artworkPolicyMayHaveChanged()
        restartTasks()
        installFilterPlacement()
        #if DEBUG
        startDebugPush()
        startDebugPark()
        #endif
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        listObservation?.cancel()
        listObservation = nil
        UKRefreshCommands.shared.unregister(self)
        quickLinks?.willDisappear()
        cancelSongArtworkPrefetches()
        cancelTasks()
        cancelDeferredPublication()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutNavigationNotice(in: ukWindowLayout)
        bottomField?.refreshPlacement()
        layoutChrome()
        if scrollChromeNeedsTextSizeUpdate {
            scrollChromeNeedsTextSizeUpdate = false
            updateScrollChrome()
        }
        let width = collectionView.bounds.width
        let widthChanged = width != lastLayoutWidth
        let band = profilePanelFoldBand
        let bandChanged = band != lastProfilePanelFoldBand
        let gridBand = songGridFoldBand
        let gridBandChanged = gridBand != lastSongGridFoldBand
        let noticeReserve = noticeFoldReserve
        let noticeWidthChanged = noticeReserve != lastNoticeFoldReserve
        lastLayoutWidth = width
        lastProfilePanelFoldBand = band
        lastSongGridFoldBand = gridBand
        lastNoticeFoldReserve = noticeReserve
        let layoutChanged = widthChanged || noticeWidthChanged || gridBandChanged
        if layoutChanged { sectionLandingAnchor = nil }
        regroupSectionLinesIfNeeded()
        if presented.isList, refreshSongLayout(animated: layoutChanged) {
            if layoutChanged { reconfigureRows() }
        } else if widthChanged || noticeWidthChanged {
            collectionView.collectionViewLayout.invalidateLayout()
        }
        if (widthChanged || bandChanged) && (session.selectedPlayer != nil || session.selectedBand != nil) {
            reconfigureRows()
        }
    }

    private var lastLayoutWidth: CGFloat = 0
    private var lastProfilePanelFoldBand: HingeBand?
    private var lastSongGridFoldBand: HingeBand?
    private var lastNoticeFoldReserve: CGFloat = 0
    private var scrollChromeNeedsTextSizeUpdate = false

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if previous?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory {
            if lastPlacement == .bottom && isRestingAtBottomEnd { restoreBottomEndOnTextSize = true }
            reconfigureRows()
            scrollChromeNeedsTextSizeUpdate = true
            view.setNeedsLayout()
            // Wait one turn so the headers' and rows' `UKFontRefresh` handlers apply the
            // new fonts before the layout re-measures them; once per text-size change.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.collectionView.collectionViewLayout.invalidateLayout()
                self.collectionView.layoutIfNeeded()
                self.updateScrollChrome()
                // Duo bottom actions drop their labels at accessibility sizes.
                if self.lastPlacement == .bottom { self.updateTools(pipeline: self.makePipeline()) }
                if self.restoreBottomEndOnTextSize {
                    self.restoreBottomEndOnTextSize = false
                    self.view.layoutIfNeeded()
                    self.restoreBottomEndIfIdle()
                }
            }
        }
        if previous?.accessibilityContrast != traitCollection.accessibilityContrast {
            refreshScrollChromePolicy()
        }
    }

    // MARK: Views

    private func buildViews() {
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        indexScrollChrome.listNudger.scrollView = collectionView
        collectionView.contentInsetAdjustmentBehavior = .automatic
        collectionView.accessibilityIdentifier = "fst.songs.list"
        collectionView.keyboardDismissMode = .onDrag
        collectionView.refreshControl = nil
        collectionView.ukScrollsOnlyWhenOverflowing()
        setContentScrollView(collectionView)
        ukRegisterScrollReflow(collectionView, source: self)
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self, weak refresh] _ in
            Task { @MainActor in
                await self?.reloadCatalogue(userInitiated: true)
                refresh?.endRefreshing()
            }
        }, for: .valueChanged)
        collectionView.refreshControl = refresh
        collectionView.ukScrollsOnlyWhenOverflowing()
    }

    // MARK: Observation

    /// Re-read all dependencies when this tab or navigation page returns. A covered page
    /// need not sort the catalogue or apply diffable snapshots for intermediate generations.
    private func observeVisibleList() {
        listObservation = UKObservation { [weak self] in
            guard let self else { return }
            // Diffable cell configuration can read the band state after observation has ended.
            _ = self.session.bandLoadState
            _ = self.session.pausedPublicationId
            _ = self.context.shell?.layout
            self.recompute()
        }
    }

    private func observeEverything() {
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.songs, .shop, .selectedPlayerScores, .selectedBandScores, .publication, .offlineData], view: view) { [weak self] in
            self?.adoptInPlace()
        }
        observations.observe { [weak self] in self?.installFilterPlacement() }
        observations.observe { [weak self] in
            guard let self else { return }
            let resetRevision = self.session.songSettingsResetRevision
            if self.observedSongSettingsResetRevision >= 0,
               resetRevision != self.observedSongSettingsResetRevision {
                self.instrument = nil
            }
            self.observedSongSettingsResetRevision = resetRevision
            let key = [self.session.selectionRevision]
            let initialTaskKey = self.lastTaskKey.isEmpty
            let selectionChanged = !initialTaskKey && self.lastTaskKey != key
            if key != self.lastTaskKey {
                self.lastTaskKey = key
                let shopIsOutdated = !self.settings.hideShop
                    && self.session.currentShop?.observedPublicationId
                        != self.session.publicationId
                if initialTaskKey || selectionChanged
                    || shopIsOutdated {
                    self.cancelSongArtworkPrefetches()
                    self.restartTasks()
                }
            }
        }
        observations.observe { [weak self] in
            self?.artworkPolicyMayHaveChanged()
        }
        artworkPolicyObservers = UKThumbnailArtworkPolicy.notifications
            .filter { $0 != UKSettings.didChange }
            .map { name in
                NotificationCenter.default.addObserver(
                    forName: name, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.artworkPolicyMayHaveChanged() }
                }
            }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UKSettings.didChange, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.settingsMayHaveChanged() } }
        // A Profile stat tile saved a Songs preset: apply its instrument and clear the search,
        // as the SwiftUI root's `showSongs` does.
        presetObserver = NotificationCenter.default.addObserver(
            forName: UKProfileLinks.songsPresetApplied, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?["instrument"] as? String
            MainActor.assumeIsolated { self?.applyPreset(instrument: raw.flatMap(Instrument.init(rawValue:))) }
        }
    }

    private func applyPreset(instrument preset: Instrument?) {
        instrument = preset
        searchController.searchBar.text = ""
        topSearchBar.text = ""
        bottomField?.text = ""
        searchTask?.cancel()
        searchText = ""
        settledSearch = ""
        settings = SongsSettings.load()
        recompute()
    }

    private func settingsMayHaveChanged() {
        artworkPolicyMayHaveChanged()
        refreshScrollChromePolicy()
        let loaded = SongsSettings.load()
        let order = UKSettings.songRowMetadataOrder()
        let orderChanged = order != metadataOrder
        metadataOrder = order
        let visible = UKSettings.visibleInstruments()
        var changed = false
        if loaded != settings {
            let shopHidden = loaded.hideShop != settings.hideShop
            settings = loaded
            changed = true
            if shopHidden { restartTasks() }
        }
        if visible != visibleInstruments {
            visibleInstruments = visible
            if let current = instrument, !visible.contains(current) {
                navigationNotice = "\(current.label) was hidden. Showing all instruments."
                instrument = nil
            }
            changed = true
        }
        if changed {
            recompute()
        } else if orderChanged {
            reconfigureRows()
        }
    }

    /// Reads the pipeline's inputs from the current state.
    func makePipeline() -> SongsPipeline {
        var payload: CatalogPayload?
        if case let .loaded(loaded) = state { payload = loaded }
        return SongsPipeline(
            session: session, payload: payload, settings: settings, instrument: instrument,
            visibleInstruments: visibleInstruments
        )
    }

    // MARK: Reload gate

    /// Whether the page still waits for its first content: the songs, then the selected profile's scores, which the rows
    /// open with (`load-transition` R21). Rows once shown stay through later score reads.
    var isFirstLoadPending: Bool {
        state.isLoading || (state.isLoaded && !hasShownSongs && session.isAwaitingSelectedScores)
    }

    /// The list settings whose change replays the load sequence (web `settingsKey`).
    struct ReloadKey: Hashable {
        let sortMode: SongSortMode
        let sortAscending: Bool
        let generalFilter: Data
        let legacyShopFilter: [Bool]
        let playerScoreFilter: Data
        let instrument: Instrument?
        let search: String
    }

    var reloadKey: ReloadKey {
        ReloadKey(
            sortMode: settings.sortMode, sortAscending: settings.sortAscending, generalFilter: settings.generalFilterData,
            legacyShopFilter: [settings.legacyFilterInShop, settings.legacyFilterLeavingTomorrow],
            playerScoreFilter: settings.playerScoreFilterData, instrument: instrument, search: settledSearch,
        )
    }

    private func revealList() {
        updateIndexVisibility()
        sectionBarNeedsUpdate()
        chromeGate.revealIfReady(presented.allowsBottomFilterRow)
        captureRenderedVisibleInputs()
        updateHeaderSubtitle()
    }

    // MARK: Loading

    func cancelTasks() {
        tasks.forEach { $0.cancel() }
        tasks = []
        quietCatalogTask?.cancel()
        quietCatalogTask = nil
    }

    func cancelDeferredPublication() {
        deferredPublicationTask?.cancel()
        deferredPublicationTask = nil
        deferredPublicationRevision = nil
        pendingRecomputeWhileDeferred = false
    }

    /// Restarts the catalogue, Shop and selected-profile reads the SwiftUI page keys on
    /// publication, selection and visibility.
    func restartTasks() {
        cancelTasks()
        guard isVisible else { return }
        tasks.append(Task { @MainActor [weak self] in
            guard let self else { return }
            switch self.state {
            case .loading, .failed:
                await self.reloadCatalogue()
            case let .loaded(payload):
                if self.shownRevision == self.session.publicationRevision,
                   let current = self.session.publicationId, payload.observedPublicationId != current {
                    await self.reloadCatalogue()
                }
            }
        })
        if !settings.hideShop {
            tasks.append(Task { @MainActor [weak self] in await self?.reloadShop() })
        }
        catalogRevisionMayHaveChanged()
        tasks.append(Task { @MainActor [weak self] in
            guard let self else { return }
            let session = self.session
            await session.loadSelectedScores()
        })
    }

    /// A new publication refreshes the list in place: it fades out, the spinner holds while the
    /// new catalogue is read and the rebuilt list fades in (issue #304).
    enum PublicationDecision: Equatable {
        case none
        case silent
        case deferred
        case refreshing
    }

    @discardableResult
    func publicationMayHaveChanged() -> PublicationDecision {
        let revision = session.publicationRevision
        guard isVisible, revision != shownRevision, !refreshing else { return .none }
        if case .loaded = state,
           let committed = session.committedCatalogPayload,
           SongsCatalogSource.canApplyQuietUpdate(committed, publicationId: session.publicationId,
               pendingPublicationId: session.unresolvedPublicationId) {
            guard session.selectedPlayer == nil || session.hasCurrentPlayerScores(forCatalogue: committed.observedPublicationId)
                || session.playerLoadState == .syncing,
                session.selectedBand == nil || session.hasCurrentBandScores(forCatalogue: committed.observedPublicationId)
                || session.bandLoadState == .syncing else { return .none }
            let nextPipeline = SongsPipeline(
                session: session, payload: committed, settings: settings,
                instrument: instrument, visibleInstruments: visibleInstruments
            )
            let nextInputs = SongsVisibleInputs.make(
                pipeline: nextPipeline, payload: committed
            )
            if isUserInteractingWithList { return deferOrRefreshPublication(revision) }
            state = .loaded(committed)
            shownRevision = revision
            lastCatalogRevision = session.catalogRevision
            songsById = Dictionary(
                committed.catalog.songs.map { ($0.songId, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            songsByIdPayload = committed.observedPublicationId
            songsByIdCatalogRevision = session.catalogRevision
            self.renderedVisibleInputs = nextInputs
            renderedRowContext = makeRowContext(
                pipeline: nextPipeline, payload: committed
            )
            session.consumeAtomicSongsRolloverIfMatching(
                publicationId: committed.observedPublicationId
            )
            #if DEBUG
            updateDebugPublicationMarker()
            #endif
            deferredPublicationTask?.cancel()
            deferredPublicationTask = nil
            deferredPublicationRevision = nil
            let needsRecompute = pendingRecomputeWhileDeferred
            pendingRecomputeWhileDeferred = false
            if headerTransitionPending {
                headerSubtitleController.cancel(headerSubtitle)
                headerTransitionPending = false
                headerTransitionRevision = nil
            }
            pendingRefreshReason = .backgroundSync
            recompute()
            return .silent
        }
        return .none
    }

    var isUserInteractingWithList: Bool {
        collectionView.isTracking
            || collectionView.isDragging
            || collectionView.isDecelerating
            || collectionView.ukScrollReflowIsActive
            || collectionView.refreshControl?.isRefreshing == true
            || presentedViewController != nil
            || searchText != settledSearch
    }

    /// Adopts coherent rows and notices silently without a page gate or entrance replay.
    func adoptInPlace() {
        guard isVisible else { return }
        if isUserInteractingWithList {
            pendingRecomputeWhileDeferred = true
            beginDeferredPublicationWait()
            return
        }
        let decision = publicationMayHaveChanged()
        if decision == .silent || decision == .deferred { return }
        catalogRevisionMayHaveChanged()
        if state.isLoaded {
            pendingRefreshReason = .backgroundSync
            recompute()
        }
    }

    private func deferOrRefreshPublication(_ revision: Int) -> PublicationDecision {
        if isUserInteractingWithList {
            let isNewDeferral = deferredPublicationRevision != revision
            deferredPublicationRevision = revision
            beginDeferredPublicationWait()
            return .deferred
        }
        deferredPublicationTask?.cancel()
        deferredPublicationTask = nil
        deferredPublicationRevision = nil
        pendingRecomputeWhileDeferred = false
        return .none
    }

    func beginDeferredPublicationWait() {
        deferredPublicationTask?.cancel()
        deferredPublicationTask = Task { @MainActor [weak self] in
            var settledPolls = 0
            while !Task.isCancelled, let self {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                if self.isUserInteractingWithList {
                    settledPolls = 0
                } else {
                    settledPolls += 1
                }
                if settledPolls >= 2 { break }
            }
            guard !Task.isCancelled, let self, self.isVisible,
                  !self.refreshing else { return }
            self.deferredPublicationTask = nil
            self.deferredPublicationRevision = nil
            let needsRecompute = self.pendingRecomputeWhileDeferred
            self.pendingRecomputeWhileDeferred = false
            let decision = self.publicationMayHaveChanged()
            if decision != .refreshing, decision != .deferred {
                self.catalogRevisionMayHaveChanged()
                if needsRecompute, decision != .silent, self.state.isLoaded {
                    self.pendingRefreshReason = .backgroundSync
                    self.recompute()
                }
            }
        }
    }

    /// Wake the 50 ms deferral poll immediately after a scroll gesture ends.
    func publicationScrollInteractionEnded() {
        guard deferredPublicationRevision != nil || pendingRecomputeWhileDeferred else { return }
        beginDeferredPublicationWait()
    }

    /// The invisible heading VoiceOver focus rests on during and after a refresh
    /// (`fst.publication.page-anchor`, "Loading new scores" while it runs) and the spinner's marker.
    func updateRefreshAnchor() {
        let forced = ProcessInfo.processInfo.environment["FST_UI_TEST_PAGE_ANCHOR"] == "inside"
        let shows = hasRefreshed && (forced || UIAccessibility.isVoiceOverRunning)
        refreshAnchor.isAccessibilityElement = shows
        refreshAnchor.isHidden = !shows
        refreshAnchor.accessibilityIdentifier = shows ? "fst.publication.page-anchor" : nil
        refreshAnchor.accessibilityLabel = "Songs"
        refreshAnchor.accessibilityTraits = .header
        refreshAnchor.accessibilityValue = refreshing ? "Loading new scores" : nil
        refreshMarker.isAccessibilityElement = refreshing
        refreshMarker.isHidden = !refreshing
        refreshMarker.accessibilityIdentifier = refreshing ? "fst.publication.refreshing" : nil
        refreshMarker.accessibilityLabel = "Loading new scores"
        #if DEBUG
        updateDebugPublicationMarker()
        #endif
    }

    #if DEBUG
    func updateDebugPublicationMarker() {
        if let publicationId = session.publicationId {
            debugPublicationMarker.accessibilityLabel = "Publication \(publicationId)"
        } else {
            debugPublicationMarker.accessibilityLabel = "Publication unknown"
        }
    }
    #endif

    /// Puts the saved songs in the page's first frame when their read has already finished.
    ///
    /// Otherwise ``restartTasks()`` waits for that read. The live catalogue updates the rows in place either way.
    private func showSavedSongsIfRead() {
        guard state.isLoading, let saved = session.installSavedSongsIfRead(),
              SongsCatalogSource.canAdoptReloadedPayload(
                  saved, publicationId: session.publicationId, pendingPublicationId: session.unresolvedPublicationId,
                  revision: session.publicationRevision, startedRevision: session.publicationRevision
              ) else { return }
        SongsPipeline.warmFirstArtwork(
            raws: SongsPipeline.firstArtworkRaws(for: saved, instrument: instrument, settings: settings), session: session
        )
        state = .loaded(saved)
        LaunchTimeline.mark("songs.first.frame")
    }

    /// Refreshes the public catalogue, preserving the last-viewed process cache.
    func reloadCatalogue(
        publicationRefresh: Bool = false, userInitiated: Bool = false
    ) async {
        let startedRevision = session.publicationRevision
        if !publicationRefresh, !state.isLoading {
            // A retry after failure without user input reads as loading; a pull or a loaded
            // catalogue's reload reads as refreshing.
            let status: SongsHeaderSubtitleTransition.Status = userInitiated || state.isLoaded
                ? .refreshing
                : .loading
            headerTransitionRevision = headerSubtitleController.begin(status)
            headerTransitionPending = true
        }
        let prior: CatalogPayload?
        if case let .loaded(payload) = state {
            prior = payload
        } else {
            prior = nil
            state = .loading
            recompute()
        }

        do {
            let updated: CatalogPayload
            if prior == nil, !publicationRefresh, !userInitiated {
                LaunchTimeline.mark("songs.catalog.request")
                updated = try await session.currentCatalog()
                LaunchTimeline.mark("songs.catalog.ready stale=\(updated.isStale)")
            } else {
                if userInitiated,
                   ProcessInfo.processInfo.environment["FST_FIXTURE_SCENARIO"] == nil {
                    session.songsSyncEngine.sync(.pull)
                }
                updated = try await session.catalog(
                    preferCommitted: false, forceLive: userInitiated
                )
            }
            try Task.checkCancellation()
            if prior == nil || publicationRefresh {
                let raws = SongsPipeline.firstArtworkRaws(
                    for: updated, instrument: instrument, settings: settings
                )
                SongsPipeline.warmFirstArtwork(raws: raws, session: session)
                await SongsPipeline.primeFirstArtwork(for: updated, session: session, instrument: instrument, settings: settings)
                LaunchTimeline.mark("songs.artwork.primed")
                try Task.checkCancellation()
            }
            var adopted = updated
            if !SongsCatalogSource.canAdoptReloadedPayload(adopted, publicationId: session.publicationId,
                pendingPublicationId: session.unresolvedPublicationId, revision: session.publicationRevision,
                startedRevision: startedRevision) {
                guard prior == nil else {
                    if userInitiated { recompute() }
                    return
                }
                await session.awaitPublicationStaging()
                try Task.checkCancellation()
                guard session.publicationRevision == startedRevision else { return }
                if let committed = session.committedCatalog,
                   SongsCatalogSource.canAdoptReloadedPayload(committed, publicationId: session.publicationId,
                       pendingPublicationId: session.unresolvedPublicationId, revision: session.publicationRevision,
                       startedRevision: startedRevision) {
                    adopted = committed
                } else if !SongsCatalogSource.canAdoptReloadedPayload(adopted, publicationId: session.publicationId,
                    pendingPublicationId: session.unresolvedPublicationId, revision: session.publicationRevision,
                    startedRevision: startedRevision) {
                    let refreshed = try await session.currentCatalog()
                    try Task.checkCancellation()
                    await session.awaitPublicationStaging()
                    try Task.checkCancellation()
                    guard session.publicationRevision == startedRevision else { return }
                    if let committed = session.committedCatalog,
                       SongsCatalogSource.canAdoptReloadedPayload(committed, publicationId: session.publicationId,
                           pendingPublicationId: session.unresolvedPublicationId, revision: session.publicationRevision,
                           startedRevision: startedRevision) {
                        adopted = committed
                    } else if SongsCatalogSource.canAdoptReloadedPayload(refreshed, publicationId: session.publicationId,
                        pendingPublicationId: session.unresolvedPublicationId, revision: session.publicationRevision,
                        startedRevision: startedRevision) {
                        adopted = refreshed
                    } else {
                        state = .failed(.unavailable(retryAfter: nil))
                        recompute()
                        return
                    }
                }
            }
            state = .loaded(adopted)
            refreshFailure = nil
            if publicationRefresh { pendingRefreshReason = .backgroundSync }
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled else { return }
            if let prior {
                state = .loaded(prior)
                refreshFailure = error.localizedDescription
            } else {
                state = .failed(ServiceIssue(error))
            }
        }
        recompute()
    }

    /// Apply same-publication deltas in place, waiting for active user input to stop.
    func catalogRevisionMayHaveChanged() {
        let revision = session.catalogRevision
        guard isVisible, revision != lastCatalogRevision else { return }
        if deferredPublicationRevision != nil {
            quietCatalogTask?.cancel()
            quietCatalogTask = nil
            pendingRecomputeWhileDeferred = true
            return
        }
        quietCatalogTask?.cancel()
        quietCatalogTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let busy = self.refreshing || self.searchText != self.settledSearch
                    || self.isUserInteractingWithList || self.session.isCatalogLoading
                if !busy { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled,
                  self.isVisible, !self.refreshing, self.searchText == self.settledSearch,
                  let payload = self.session.committedCatalogPayload,
                  SongsCatalogSource.canApplyQuietUpdate(payload, publicationId: self.session.publicationId,
                      pendingPublicationId: self.session.unresolvedPublicationId) else {
                return
            }
            let revision = self.session.catalogRevision
            if case let .loaded(displayed) = self.state,
               displayed.catalog == payload.catalog,
               displayed.isStale == payload.isStale,
               displayed.observedPublicationId == payload.observedPublicationId {
                self.lastCatalogRevision = revision
                return
            }
            self.lastCatalogRevision = revision
            self.state = .loaded(payload)
            self.refreshFailure = nil
            self.pendingRefreshReason = .backgroundSync
            self.recompute()
        }
    }

    private func reloadShop() async {
        if session.dataRouter.connectivity == .offline {
            if session.currentShop == nil {
                await session.loadShopFromDisk()
            }
        } else {
            _ = try? await session.shop()
        }
        guard !Task.isCancelled else { return }
        pendingRefreshReason = .backgroundSync
        recompute()
    }

    // MARK: Search

    /// Sets the Search Songs text and settles it after 250 ms.
    func setSearch(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        searchTask?.cancel()
        if text == settledSearch {
            headerTransitionPending = false
            headerTransitionRevision = nil
            headerSubtitleController.cancel(lastHeaderSubtitle)
        } else {
            headerTransitionRevision = headerSubtitleController.begin(.filtering)
            headerTransitionPending = true
        }
        recompute()
        searchTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.settledSearch = self.searchText
            self.recompute()
        }
    }

    // MARK: UKPageToolsProviding

    var ukChromeRevealGate: UKChromeRevealGate? { chromeGate }
    var ukPageTools: [UKPageTool] { pageTools() }
}
#endif
