#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Cells

/// Hosts one category card in the Suggestions list.
final class UKSuggestionCell: UKSelfSizingCell {
    static let reuse = "UKSuggestionCell"
    private var card: UKSuggestionCardView?

    /// Shows a card, replacing the previous one.
    func show(_ view: UKSuggestionCardView) {
        if card === view, view.superview === contentView { return }
        if card?.superview === contentView { card?.removeFromSuperview() }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(view)
        view.ukPin(to: contentView)
        card = view
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        if card?.superview === contentView { card?.removeFromSuperview() }
        card = nil
    }

    override func preferredLayoutAttributesFitting(_ proposed: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let width = proposed.size.width
        guard let card, card.superview === contentView, width > 0, !traitCollection.preferredContentSizeCategory.isAccessibilityCategory else {
            return super.preferredLayoutAttributesFitting(proposed)
        }
        if let fit = card.measuredCell, fit.width == width, fit.traits == traitCollection {
            let result = proposed.copy() as! UICollectionViewLayoutAttributes
            result.size.height = fit.height
            return result
        }
        let result = super.preferredLayoutAttributesFitting(proposed)
        card.measuredCell = (width, traitCollection, result.size.height)
        return result
    }
}

/// Hosts the first compact batch so new collection cells need not be mounted on its first traversal.
final class UKSuggestionInitialBatchCell: UKFittedCardBatchCell<UKSuggestionCardView> {
    static let reuse = "UKSuggestionInitialBatchCell"
    static let spacing: CGFloat = 20
    /// Replaces the displayed cards without removing a card already claimed by another cell.
    func show(_ cards: [UKSuggestionCardView]) {
        setCards(cards, spacing: Self.spacing)
    }

    override func fittedHeight(_ card: UKSuggestionCardView, width: CGFloat) -> CGFloat {
        card.fittedHeight(at: width, traits: traitCollection)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        didPositionCards = nil
        show([])
    }
}

/// Inline disclosure shown above retained Suggestions cards when a newer publication mismatches.
private final class UKSuggestionPausedBannerCell: UKSelfSizingCell {
    static let reuse = "UKSuggestionPausedBannerCell"
    private var content: UIView?

    func configure(message: String) {
        content?.removeFromSuperview()
        let banner = UKFreshnessDisclosureView(
            message: message,
            symbol: "pause.circle",
            identifier: "fst.suggestions.paused"
        )
        contentView.addSubview(banner)
        banner.ukPin(to: contentView)
        content = banner
    }
}

/// The exhausted mix's "seen every suggestion" message with Start New Mix.
private final class UKSuggestionFooterCell: UKSelfSizingCell {
    static let reuse = "UKSuggestionFooterCell"
    private var content: UIView?

    func configure(startNewMix: @escaping () -> Void) {
        content?.removeFromSuperview()
        let label = UKLabel("You've seen every current suggestion.", style: .subheadline, alignment: .center)
        let button = UKProminentButton(title: "Start New Mix", identifier: "fst.suggestions.start-new-mix", onTap: startNewMix)
        let stack = UIStackView(arrangedSubviews: [label, button])
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .center
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 0, bottom: 0, trailing: 0)
        let view = stack
        view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(view)
        view.ukPin(to: contentView)
        content = view
    }
}

// MARK: - Suggestions

/// `/suggestions`: score-driven song suggestions for the selected player
/// (``SuggestionsScreen``). One titled card per generated category, ten categories a page,
/// the next page loaded as the player nears the end, a Filter sheet for instrument and
/// category switches, pull to refresh for a new mix, and two card columns at regular width.
///
/// The Duo dual-source Item Shop pane (``SuggestionsCarouselPane``) is shelved with
/// ``DualSourcePolicy``, so only the page itself is drawn.
final class UKSuggestionsViewController:
    UKRivalsPageViewController, UICollectionViewDelegateFlowLayout, UICollectionViewDataSourcePrefetching, UKPageMenuProviding {
    /// Above the generator's 282 current non-rival category slots, with room for rival families.
    private static let cardCacheCapacity = 384

    private struct CachedCard {
        let category: SuggestionCategory
        let view: UKSuggestionCardView
    }

    private enum Section: Hashable { case banner, cards, continuations, footer }
    private enum Item: Hashable {
        case pausedBanner
        case categories([String])
        case compactBatch(Int)
        case heading(String)
        case song(String, String)
        case footer

        var continuationCategory: String? {
            switch self {
            case .heading(let id), .song(let id, _): id
            case .pausedBanner, .categories, .compactBatch, .footer: nil
            }
        }
    }

    private enum Mode: Equatable {
        case noProfile, syncing, profileFailed, list
    }

    private let viewModel: SuggestionsViewModel
    private lazy var collection = UKScrollReflowCollectionView(
        frame: .zero, collectionViewLayout: makeLayout()
    )
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>?
    private var gate: UKReloadGate?
    private lazy var chromeGate = UKChromeRevealGate(owner: self)
    private var inner: UIView?
    private var mode: Mode?
    private var cards = UKIdentityLRU<String, CachedCard>(
        capacity: UKSuggestionsViewController.cardCacheCapacity
    )
    private var visibleList: [SuggestionCategory] = []
    private var groupSize = 1
    private var usesCompactRows: Bool { groupSize > 1 && collection.traitCollection.userInterfaceIdiom == .phone }
    private var compactItems: [[Item]] = []
    private var lastPopulatedSectionID: Section?
    private var heights: [Item: CGFloat] = [:]
    private var rowHeights: [UKSuggestionRowHeightKey: CGFloat] = [:]
    private var measuredAt: (width: CGFloat, traits: UITraitCollection)?
    private var headings: [String: UIView] = [:]
    private var logicalIndices: [String: Int] = [:]
    private var previousVisible: Set<Int> = []
    private var previousDirection: SongsArtworkDirection?
    private var reflowPending = false
    private var pendingVoiceOverFocusToCollection = false
    private var lastGridBand: HingeBand?
    private var desiredGroupSize: Int {
        collection.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            || ukLayout.widthClass == .regular
            ? 1
            : viewModel.effectivePageSize
    }

    private var renderedCategories: [String: SuggestionCategory] = [:]
    private var renderedInstruments: Set<Instrument> = []
    private var renderedScores: [String: [Instrument: PlayerScore]] = [:]
    private var renderedSeason: Int?
    private var compactBatchIDs: [String] = []
    private var renderedRevision: SyncRefreshToken?
    private var renderedRetainedPause: OfflineUnavailability?
    private var initialBatch: (mix: Int, batch: Int)?
    private var fadeIndexes: [String: Int] = [:]
    private var entered: Set<String> = []
    private var settledGenerations: Set<Int> = []
    private var entranceScopes: [Int: FestivalFadeInScope] = [:]
    /// Card height before measurement: the layout's estimate and the entrance stagger's.
    private static let estimatedCardHeight: CGFloat = 320
    private var entranceTasks: [UIView: Task<Void, Never>] = [:]
    private var entranceSettleTasks: [Int: Task<Void, Never>] = [:]
    private var continuationClaims = SuggestionsPaginationPolicy.Claims()
    private var continuationBudget = SuggestionsPaginationPolicy.ChainBudget()
    private var continuationChainTask: Task<Void, Never>?
    private var lastProjectedCoast: CGFloat = 0
    private var lastReleaseVelocityPointsPerSecond: CGFloat = 0
    private var lastContinuationReason: ContinuationReason?
    private var groupedDrag: (start: CGFloat, boundary: SuggestionsPaginationPolicy.Token)?
    private var loadedSubjectKey: String?
    private var toolSignature: [Bool] = []
    private let artworkOwner = UUID()
    private var artworkHandles: [String: ArtworkPrefetchHandle] = [:]
    private var cardWarmTask: Task<Void, Never>?
    private var cardWarmInterruptionTask: Task<Void, Never>?
    private var cardWarmToken: SuggestionCardWarmupPolicy.Token?
    private var presentationGeneration = 0
    private var renderedBoundary: SuggestionsPaginationPolicy.Token?
    private struct FooterState: Equatable {
        let more: Bool
    }
    private var renderedFooter: FooterState?
    private var loadMoreFooter: UKLoadMoreFooter?
    private var zeroYieldAppends = 0
    private var boundaryPaused = false
    private var hasDeferredSyncRefresh = false
    private var artworkVisible = false
    private var artworkDirection: SongsArtworkDirection = .forward
    private var lastArtworkOffset: CGFloat?
    #if DEBUG
    private let drivesPerfContinuation =
        ProcessInfo.processInfo.environment["FST_PERF_PROBE_CONTINUATION"] == "1"
    private let forcesLoadMoreBoundary =
        ProcessInfo.processInfo.environment["FST_DEBUG_SUGGESTIONS_FORCE_BOUNDARY"] == "1"
    private let perfWarmupInterruption =
        ProcessInfo.processInfo.environment["FST_PERF_SUGGESTIONS_INTERRUPT"]
    private var didPerfInterruptWarmup = false
    private var didForceLoadMoreBoundary = false
    #endif
    nonisolated(unsafe) private var artworkObservers: [NSObjectProtocol] = []
    private var handledSync: SyncRefreshToken?

    enum ContinuationReason: String {
        case scroll, prefetch, settle, fling, chain, fill, boundary

        var perfCode: Int32 {
            switch self {
            case .scroll: 1
            case .prefetch: 2
            case .settle: 3
            case .fling: 4
            case .chain: 5
            case .fill: 6
            case .boundary: 7
            }
        }
    }

    override var columnInsets: (top: CGFloat, bottom: CGFloat) { (0, 0) }

    /// Creates the page.
    ///
    /// - Parameter context: The context it was created in.
    override init(context: UKContext) {
        viewModel = SuggestionsViewModel(filter: .defaults())
        super.init(context: context)
        ukSetPageTitle("Suggestions", role: .root)
    }

    #if DEBUG
    /// Creates a hosted Suggestions page with deterministic fixture cards.
    ///
    /// - Parameters:
    ///   - context: The context it was created in.
    ///   - fixedDisplayCount: Number of songs in every generated fixture category.
    init(context: UKContext, fixedDisplayCount: Int) {
        viewModel = SuggestionsViewModel(
            filter: .defaults(), fixedDisplayCount: fixedDisplayCount
        )
        super.init(context: context)
        ukSetPageTitle("Suggestions", role: .root)
    }
    #endif

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var settingsSignature: AnyHashable { UKSettings.visibleInstruments() }
    override var ukChromeRevealGate: UKChromeRevealGate? { chromeGate }

    private var visibleInstruments: Set<Instrument> { UKSettings.visibleInstruments() }
    override var observedSubjectKey: String? {
        if let player = session.selectedPlayer { return "p:\(player.accountId)" }
        if let band = session.selectedBand { return "b:\(band.bandType.rawValue):\(band.teamKey)" }
        return nil
    }
    private var activeMode: SuggestionMode {
        session.selectedBand != nil && session.selectedPlayer == nil ? .band() : .solo
    }
    private var showsFilter: Bool {
        ((session.selectedPlayer != nil && session.playerLoadState == .available)
            || (session.selectedBand != nil && session.bandLoadState == .available))
            && viewModel.loadState == .loaded
            && viewModel.retainedPause == nil
    }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitLegibilityWeight.self]) {
            (page: UKSuggestionsViewController, _) in page.collection.collectionViewLayout.invalidateLayout()
        }
        observations.observe { [weak self] in
            let covered = FestivalSheetCoverage.shared.isCovered
            if covered {
                self?.cancelContinuationCheck()
            } else {
                self?.scheduleContinuationCheck()
            }
            self?.updateArtworkWindow()
            self?.viewIfLoaded?.setNeedsLayout()
        }
        artworkObservers = UKThumbnailArtworkPolicy.notifications.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateArtworkWindow() }
            }
        }
        artworkObservers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.purgeNonVisibleCards() }
        })
        observations.observe { [weak self] in self?.refreshState() }
        observations.observe { [weak self] in
            guard let self else { return }
            let token = self.session.syncToken(for: [.publication, .songs, .selectedPlayerScores, .selectedBandScores, .offlineData])
            guard self.handledSync != token else { return }
            self.handledSync = token
            self.cancelArtworkWindow()
            guard self.mode == .list else { return }
            self.runTask { [weak self] in
                guard let self else { return }
                await self.viewModel.refreshInPlace(session: self.session)
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isViewActive = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentationGeneration &+= 1
        isViewActive = true
        artworkVisible = true
        if groupSize > 1 { refreshVisibleBatch() }
        loadMoreFooter?.layoutSlot()
        updateArtworkWindow()
        scheduleContinuationCheck()
        UKRefreshCommands.shared.register(self) { [weak self] in await self?.refresh() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let band = suggestionsGridBand
        if band != lastGridBand {
            lastGridBand = band
            collection.refitHorizontalColumns(animated: true)
        }
        if mode == .list, dataSource != nil, desiredGroupSize != groupSize, !reflowPending {
            reflowPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                reflowPending = false
                if mode == .list, desiredGroupSize != groupSize { updateList() }
            }
        }
        if groupSize > 1 { refreshVisibleBatch() }
        loadMoreFooter?.layoutSlot()
    }

    override func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        guard let collection = scrollView as? UICollectionView, collection === self.collection,
              let dataSource else {
            return super.ukScrollReflowPosition(in: scrollView)
        }
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom = top + scrollView.bounds.height
            - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        let visible = collection.indexPathsForVisibleItems.compactMap {
            indexPath -> (String, CGRect)? in
            guard let item = dataSource.itemIdentifier(for: indexPath),
                  let identifier = scrollIdentifier(item),
                  let frame = collection.layoutAttributesForItem(at: indexPath)?.frame,
                  frame.maxY > top, frame.minY < bottom else { return nil }
            return (identifier, frame)
        }.sorted {
            if abs($0.1.minY - $1.1.minY) < 0.5 { return $0.1.minX < $1.1.minX }
            return $0.1.minY < $1.1.minY
        }
        guard let leading = visible.first else { return nil }
        return UKScrollReflowPosition(
            anchor: UKScrollReflowAnchor(identifier: leading.0),
            viewportY: leading.1.minY - top
        )
    }

    override func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        guard let collection = scrollView as? UICollectionView, collection === self.collection,
              let item = dataSource?.snapshot().itemIdentifiers.first(where: {
                  self.scrollIdentifier($0) == anchor.identifier
              }), let dataSource,
              let indexPath = dataSource.indexPath(for: item) else {
            return super.ukScrollReflowFrame(for: anchor, in: scrollView)
        }
        return collection.layoutAttributesForItem(at: indexPath)?.frame
    }

    private func scrollIdentifier(_ item: Item) -> String? {
        switch item {
        case .pausedBanner: "pausedBanner"
        case let .categories(ids): "categories:\(ids.joined(separator: ","))"
        case let .compactBatch(index): "compact:\(index)"
        case let .heading(id): "heading:\(id)"
        case let .song(category, song): "song:\(category):\(song)"
        case .footer: "footer"
        }
    }

    private func item(for group: [SuggestionCategory], index: Int) -> Item {
        usesCompactRows && index == 0 ? .compactBatch(0) : .categories(group.map(\.id))
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isViewActive = false
        groupedDrag = nil
        pendingVoiceOverFocusToCollection = false
        cancelContinuationCheck()
        cancelCardWarmup()
        loadMoreFooter?.reset()
        artworkVisible = false
        cancelArtworkWindow()
    }

    private var isViewActive = false

    #if DEBUG
    var debugVoiceOverRunning: (() -> Bool)?
    var debugFocusedVoiceOverElement: (() -> Any?)?
    var debugPostAccessibilityNotification: ((UIAccessibility.Notification, Any?) -> Void)?
    var debugMixState: (categoriesCount: Int, visibleCount: Int, hasMore: Bool, hasRetainedPause: Bool) {
        (
            viewModel.categories.count,
            viewModel.visibleCategories(appVisibleInstruments: visibleInstruments).count,
            viewModel.hasMore,
            viewModel.retainedPause != nil
        )
    }
    var debugHasExhaustedFooter: Bool {
        dataSource?.snapshot().itemIdentifiers.contains(.footer) == true
    }
    #endif

    private func isVoiceOverRunning() -> Bool {
        #if DEBUG
        if let debugVoiceOverRunning { return debugVoiceOverRunning() }
        #endif
        return UKAccessibility.isVoiceOverRunning()
    }

    private func focusedVoiceOverElement() -> Any? {
        #if DEBUG
        if let debugFocusedVoiceOverElement { return debugFocusedVoiceOverElement() }
        #endif
        return UKAccessibility.focusedVoiceOverElement()
    }

    private func postAccessibility(_ notification: UIAccessibility.Notification, argument: Any?) {
        #if DEBUG
        if let debugPostAccessibilityNotification {
            debugPostAccessibilityNotification(notification, argument)
            return
        }
        #endif
        UKAccessibility.post(notification, argument: argument)
    }

    private var canTransferVoiceOverFocus: Bool {
        isVoiceOverRunning()
            && isViewActive
            && isViewLoaded
            && view.window != nil
            && presentedViewController == nil
            && (navigationController == nil || navigationController?.topViewController === self)
    }

    private func isVoiceOverFocusInsidePage(_ element: Any?) -> Bool {
        if let focusedView = element as? UIView {
            return focusedView === view || focusedView.isDescendant(of: view)
        }
        if let accessible = element as? UIAccessibilityElement {
            var container = accessible.accessibilityContainer
            while let current = container {
                if let containerView = current as? UIView {
                    return containerView === view || containerView.isDescendant(of: view)
                }
                if let nested = current as? UIAccessibilityElement {
                    container = nested.accessibilityContainer
                } else {
                    break
                }
            }
        }
        return false
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        UKRefreshCommands.shared.unregister(self)
        stopBatchEntrances()
    }

    deinit { artworkObservers.forEach(NotificationCenter.default.removeObserver) }

    // MARK: Artwork

    private func cancelArtworkWindow() {
        guard !artworkHandles.isEmpty else { return }
        session.cancelArtworkPrefetches(owner: artworkOwner)
        artworkHandles.removeAll()
    }

    /// Warms only the generated cards in the next two visible windows. Never generates a new category.
    ///
    /// - Parameter index: A card about to appear that isn't yet in the visible index paths.
    private func updateArtworkWindow(entering index: Int? = nil) {
        let visible = artworkVisible && viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
        let policy = UKThumbnailArtworkPolicy.current(visible: visible)
        guard policy.mayLoad, mode == .list, collection.window != nil, !collection.isHidden else {
            cancelArtworkWindow()
            return
        }
        let visibleItems = collection.indexPathsForVisibleItems.filter { isCardsSection($0.section) }.map(\.item)
        var showing = groupSize > 1 ? previousVisible : Set(visibleItems)
        if let index { showing.insert(index) }
        guard let anchor = artworkDirection == .forward ? showing.max() : showing.min() else {
            cancelArtworkWindow()
            return
        }
        let plan = SongsArtworkLookaheadPlan.make(
            anchor: anchor, visibleItemCount: showing.count, direction: artworkDirection,
            itemCount: visibleList.count, active: [], policy: policy
        )
        let paths = plan.desired.flatMap { visibleList[$0].songs.compactMap(\.song.albumArt) }
        var uniquePaths: Set<String> = []
        let desiredPaths = paths.filter { uniquePaths.insert($0).inserted }
        let wanted = Set(desiredPaths)
        for path in Array(artworkHandles.keys) where !wanted.contains(path) {
            if let handle = artworkHandles.removeValue(forKey: path) { session.cancelArtworkPrefetch(handle) }
        }
        let thumbnailEdge = ArtworkTile.decodedEdge(for: UKSuggestionSongRowView.artworkSide)
        for path in desiredPaths where artworkHandles[path] == nil
                && session.cachedArtwork(raw: path, maxPixels: thumbnailEdge) == nil {
            #if DEBUG
            UIKitLayoutCostProbe.record(.artworkPrefetchAsked)
            #endif
            let handle = session.prefetchArtwork(
                raw: path, maxPixels: thumbnailEdge,
                policy: policy, owner: artworkOwner
            )
            if handle != nil {
                #if DEBUG
                UIKitLayoutCostProbe.record(.artworkPrefetchStarted)
                #endif
                artworkHandles[path] = handle
            }
        }
    }

    // MARK: Tools

    func populatePageMenu(_ state: inout PageToolMenuState) {
        guard showsFilter else { return }
        state.page = PageMenuCommands(filter: { [weak self] in self?.presentFilter() })
    }

    override var pageTools: [UKPageTool] {
        guard showsFilter else { return [] }
        var tool = Self.tool(
            title: "Filter", symbol: PageToolSymbols.filter, identifier: "fst.suggestions.filter-button"
        ) { [weak self] in self?.presentFilter() }
        UKPageToolAppearance.apply(active: viewModel.filter.isActive(mode: activeMode), to: tool.item)
        tool.verticalBarPlacement = .bottomRail
        tool.showsTitleInBottomRow = true
        return [tool]
    }

    private func presentFilter() {
        let sheet = UKSuggestionsFilterViewController(
            applied: viewModel.filter, visibleInstruments: Instrument.allCases.filter(visibleInstruments.contains),
            mode: activeMode
        ) { [weak self] updated in
            guard let self else { return }
            self.viewModel.filter = updated
            PagePreferenceStore(defaults: self.session.syncSettingsStorage).set(PagePreferences.suggestionsFilter, updated)
        }
        UKSheet.present(sheet, from: self, title: "Filter Suggestions", closeIdentifier: "fst.suggestions.filter.done")
    }

    // MARK: Build

    override func build() {
        chromeGate.reset()
        mode = nil
        gate = nil
        inner = nil
        viewModel.filter = PagePreferenceStore(defaults: session.syncSettingsStorage).value(PagePreferences.suggestionsFilter)
        let subjectKey = observedSubjectKey
        if loadedSubjectKey != subjectKey {
            loadedSubjectKey = subjectKey
            viewModel.invalidate()
            resetRenderedMix()
        }
        if subjectKey != nil {
            runTask { [weak self] in
                guard let self else { return }
                await self.viewModel.ensureLoaded(session: self.session)
            }
        }
        refreshState()
    }

    /// Chooses what the page shows for the session and view-model state, and keeps it current.
    private func refreshState() {
        guard isViewLoaded else { return }
        let next: Mode
        if session.selectedPlayer != nil {
            switch session.playerLoadState {
            case .syncing: next = .syncing
            case let .failed(issue) where issue.isOfflineUnavailable: next = .list
            case .failed: next = .profileFailed
            default: next = .list
            }
        } else if session.selectedBand != nil {
            switch session.bandLoadState {
            case .syncing: next = .syncing
            case let .failed(issue) where issue.isOfflineUnavailable: next = .list
            case .failed: next = .profileFailed
            default: next = .list
            }
        } else {
            next = .noProfile
        }
        if next != mode {
            if next != .list {
                cancelArtworkWindow()
                pendingVoiceOverFocusToCollection = false
            }
            mode = next
            switch next {
            case .noProfile:
                showEmpty(
                    "No Profile Selected", systemImage: "sparkles", subtitle: "Select a player to see personalized suggestions.",
                    identifier: "fst.suggestions.empty",
                    actions: [UKProminentButton(title: "Choose Profile", identifier: "fst.suggestions.choose-profile") { [weak self] in
                        self?.context.navigator?.presentProfile()
                    }]
                )
            case .syncing:
                let status = UKServiceStatusView(
                    .other(message: "This player's scores are still being published. Check back soon."), title: "Scores Syncing",
                    systemImage: "arrow.triangle.2.circlepath"
                ) { [weak self] in
                    guard let self else { return }
                    Task { await self.session.refreshSelectedPlayer() }
                }
                status.accessibilityIdentifier = "fst.suggestions.syncing"
                showFill(status)
            case .profileFailed:
                if session.selectedPlayer != nil, case let .failed(issue) = session.playerLoadState {
                    showStatus(issue, title: "Could Not Load Player") { [weak self] in
                        guard let self else { return }
                        Task { await self.session.refreshSelectedPlayer() }
                    }
                } else if session.selectedBand != nil, case let .failed(issue) = session.bandLoadState {
                    showStatus(issue, title: "Could Not Load Band") { [weak self] in
                        guard let self else { return }
                        Task { await self.session.refreshSelectedBand() }
                    }
                }
            case .list:
                installList()
            }
        }
        if mode == .list { updateList() }
        let signature = [showsFilter, viewModel.filter.isActive(mode: activeMode)]
        if signature != toolSignature {
            toolSignature = signature
            ukPageToolsDidChange()
        }
    }

    // MARK: List

    private func installList() {
        renderedBoundary = nil
        let key = loadedSubjectKey
        let gate = UKReloadGate(
            key: key ?? "", isLoading: isFirstPageLoading, spinnerLabel: "Loading Suggestions",
            spinnerIdentifier: "fst.suggestions.loading", prefersDisplayRateOnReload: true
        )
        gate.onReveal = { [weak self] in self?.revealFirstPage() }
        self.gate = gate
        showFill(gate, edgeToEdge: true)
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.prefetchDataSource = self
        collection.accessibilityIdentifier = "fst.suggestions.list"
        gate.contentView.addSubview(collection)
        pinPageViewport(collection, in: gate.contentView)
        setStateScrollView(collection)
        collection.refreshControl = {
            let control = UIRefreshControl()
            control.tintColor = BrandUIColors.textPrimary
            control.addAction(UIAction { [weak self, weak control] _ in
                guard let self else { return }
                Task { @MainActor in
                    await self.refresh()
                    control?.endRefreshing()
                }
            }, for: .valueChanged)
            return control
        }()
        collection.ukScrollsOnlyWhenOverflowing()
        loadMoreFooter?.reset()
        let loadMore = UKLoadMoreFooter(
            scrollView: collection,
            accessibilityLabel: "Loading more suggestions",
            identifier: "fst.suggestions.loading-more"
        )
        loadMore.hingeProvider = { [weak self] in self?.ukLayout.splitHinge }
        loadMore.onReachEnd = { [weak self] in self?.footerReachedEnd() }
        loadMore.onHandOff = { [weak self] fades, announces in
            self?.applyHandOff(fades: fades, announces: announces)
        }
        loadMoreFooter = loadMore
        configureDataSource()
    }

    private var isFirstPageLoading: Bool {
        switch viewModel.loadState {
        case .idle, .loading: viewModel.categories.isEmpty
        case .failed, .loaded, .paused, .offlineUnavailable: false
        }
    }

    private func revealFirstPage() {
        view.setNeedsLayout()
        if case .loaded = viewModel.loadState {
            chromeGate.revealIfReady(true)
        }
    }

    private func refresh() async {
        if viewModel.retainedPause != nil {
            await viewModel.refreshInPlace(session: session)
            return
        }
        viewModel.startNewMix()
        resetRenderedMix()
        await viewModel.ensureLoaded(session: session)
    }

    private func updateList() {
        // A publication notification can precede its replacement catalogue. Do not fit the old
        // mix against new score/artwork state and then fit the real replacement a second time.
        let token = SuggestionsPaginationPolicy.Token(
            mixGeneration: viewModel.mixGeneration, batchGeneration: viewModel.batchGeneration,
            filter: viewModel.filter, visibleInstruments: visibleInstruments
        )
        let currentSync = session.syncToken(for: [.publication, .songs, .selectedPlayerScores, .selectedBandScores, .offlineData])
        let nextVisible = viewModel.visibleCategories(appVisibleInstruments: visibleInstruments)
        let sameView = renderedBoundary.map {
            $0.mixGeneration == token.mixGeneration
                && $0.filter == token.filter
                && $0.visibleInstruments == token.visibleInstruments
        } == true && renderedRevision == currentSync && renderedScores == viewModel.renderedScores
            && renderedRetainedPause == viewModel.retainedPause && visibleList == nextVisible
        if loadMoreFooter?.isActive == true, !sameView {
            loadMoreFooter?.reset()
        }
        let footer = FooterState(more: viewModel.hasMore)
        if loadMoreFooter?.defersContent == true, sameView,
           renderedBoundary?.batchGeneration != token.batchGeneration
                || renderedFooter?.more != footer.more {
            loadMoreFooter?.contentReady()
            return
        }
        if renderedBoundary == token, renderedRevision == currentSync,
           renderedScores == viewModel.renderedScores, visibleList == nextVisible,
           renderedRetainedPause == viewModel.retainedPause,
           groupSize == desiredGroupSize, footer == renderedFooter, !collection.isHidden,
           inner == nil, viewModel.loadState == .loaded, dataSource != nil {
            hasDeferredSyncRefresh = false
            loadMoreFooter?.update(
                hasMore: footer.more,
                isLoading: viewModel.isLoadingMore,
                enabled: viewModel.retainedPause == nil
            )
            return
        }
        let existingChangedOrRemoved = renderedBoundary != nil && (
            renderedRevision != currentSync
                || renderedScores != viewModel.renderedScores
                || !visibleList.allSatisfy { old in
                    nextVisible.first(where: { $0.id == old.id }) == old
                }
        )
        let isBackgroundStructuralUpdate = renderedBoundary != nil
            && renderedBoundary?.mixGeneration == token.mixGeneration
            && renderedBoundary?.filter == token.filter
            && renderedBoundary?.visibleInstruments == token.visibleInstruments
            && groupSize == desiredGroupSize
            && existingChangedOrRemoved
            && !collection.isHidden && inner == nil && viewModel.loadState == .loaded && dataSource != nil
        let isScrollAnimating: Bool
        if #available(iOS 17.4, *) {
            isScrollAnimating = collection.isScrollAnimating
        } else {
            isScrollAnimating = false
        }
        if isBackgroundStructuralUpdate,
           collection.isTracking || collection.isDragging || collection.isDecelerating || isScrollAnimating {
            hasDeferredSyncRefresh = true
            return
        }
        hasDeferredSyncRefresh = false
        cancelCardWarmup()
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.suggestionListUpdate)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        let rawFocused = isVoiceOverRunning()
            ? focusedVoiceOverElement()
            : nil
        let focusedView = rawFocused as? UIView
        let focusOwnedByPage = canTransferVoiceOverFocus
            && (rawFocused == nil || isVoiceOverFocusInsidePage(rawFocused))
        let hadVoiceOverFocusInCollection = !collection.isHidden
            && collection.window != nil
            && focusedView.map { $0 === collection || $0.isDescendant(of: collection) } == true
        let hadVoiceOverFocusInOverlay = inner.map { overlayView in
            overlayView.window != nil
                && (focusedView === overlayView || focusedView?.isDescendant(of: overlayView) == true)
        } == true
        gate?.update(key: loadedSubjectKey ?? "", isLoading: isFirstPageLoading)
        if gate?.showsContent == true {
            revealFirstPage()
        }
        inner?.removeFromSuperview()
        inner = nil
        visibleList = viewModel.visibleCategories(appVisibleInstruments: visibleInstruments)
        var showsCollection = false
        switch viewModel.loadState {
        case .idle, .loading:
            showsCollection = !viewModel.categories.isEmpty
        case let .offlineUnavailable(availability):
            let status = UKOfflineSyncUnavailableView(availability, placement: .page, navigator: context.navigator)
            status.hingeProvider = { [weak self] in self?.ukLayout.splitHinge }
            status.accessibilityIdentifier = "fst.suggestions.offline-unavailable"
            overlay(status)
        case let .paused(unavailability):
            let status = UKServiceStatusView(.offlineUnavailable(unavailability),
                title: unavailability.title ?? "Suggestions Paused", retry: { [weak self] in
                    guard let self else { return }
                    Task { await self.viewModel.ensureLoaded(session: self.session) }
                }, navigator: context.navigator)
            status.hingeProvider = { [weak self] in self?.ukLayout.splitHinge }
            status.accessibilityIdentifier = "fst.suggestions.paused"
            overlay(status)
        case let .failed(issue):
            overlay(UKServiceStatusView(issue, title: "Could Not Load Suggestions") { [weak self] in
                guard let self else { return }
                Task { await self.viewModel.ensureLoaded(session: self.session) }
            })
        case .loaded:
            if visibleList.isEmpty {
                if let retainedPause = viewModel.retainedPause {
                    let status = UKServiceStatusView(
                        .offlineUnavailable(retainedPause),
                        title: retainedPause.title ?? "Suggestions Paused",
                        retry: { [weak self] in
                            guard let self else { return }
                            Task { await self.viewModel.ensureLoaded(session: self.session) }
                        },
                        navigator: context.navigator
                    )
                    status.hingeProvider = { [weak self] in self?.ukLayout.splitHinge }
                    status.accessibilityIdentifier = "fst.suggestions.paused"
                    overlay(status)
                } else {
                    let empty = UKEmptyStateView(
                        "No Suggestions", systemImage: "sparkles",
                        subtitle: viewModel.filter.isActive(mode: activeMode) ? "No suggestions match your filters." : "Play some songs to get personalized suggestions.",
                        identifier: "fst.suggestions.no-results"
                    )
                    empty.hingeProvider = { [weak self] in self?.ukLayout.splitHinge }
                    overlay(empty)
                }
            } else {
                showsCollection = true
            }
        }
        if collection.isHidden == showsCollection {
            collection.isHidden = !showsCollection
            view.setNeedsLayout()
        }
        setStateScrollView(showsCollection || isFirstPageLoading ? collection : nil)
        let generation = viewModel.batchGeneration
        let mix = viewModel.mixGeneration
        let previousBoundary = renderedBoundary
        let appendedBatch = renderedBoundary?.batchGeneration != generation
        let filterOrInstrumentChanged = previousBoundary != nil
            && (
                previousBoundary?.filter != token.filter
                    || previousBoundary?.visibleInstruments != token.visibleInstruments
            )
        if filterOrInstrumentChanged {
            cancelContinuationCheck()
            continuationBudget.noteTouchDown()
            lastContinuationReason = nil
            zeroYieldAppends = 0
            boundaryPaused = false
        }
        let fillEligible = previousBoundary == nil
            || previousBoundary?.mixGeneration != token.mixGeneration
            || previousBoundary?.filter != token.filter
            || previousBoundary?.visibleInstruments != token.visibleInstruments
            || appendedBatch
        if initialBatch?.mix != mix, !viewModel.categories.isEmpty {
            initialBatch = (mix, generation)
        }
        guard showsCollection, let dataSource else {
            loadMoreFooter?.update(
                hasMore: viewModel.hasMore,
                isLoading: viewModel.isLoadingMore,
                enabled: false
            )
            if viewModel.loadState == .loaded, viewModel.retainedPause == nil, visibleList.isEmpty {
                if appendedBatch,
                   lastContinuationReason == .chain || lastContinuationReason == .fill {
                    continuationBudget.noteAppend(
                        addedVisibleHeight: 0, viewportHeight: collection.bounds.height
                    )
                    lastContinuationReason = nil
                }
                renderedBoundary = token
                renderedFooter = footer
                renderedRevision = currentSync
                renderedScores = viewModel.renderedScores
                renderedSeason = viewModel.currentSeason
                renderedCategories = [:]
                if existingChangedOrRemoved {
                    continuationClaims.release(token)
                }
                if fillEligible || existingChangedOrRemoved { scheduleContinuationCheck() }
            } else {
                renderedBoundary = nil
            }
            if hadVoiceOverFocusInCollection || hadVoiceOverFocusInOverlay {
                if inner == nil, case .loading = viewModel.loadState {
                    pendingVoiceOverFocusToCollection = canTransferVoiceOverFocus
                } else {
                    pendingVoiceOverFocusToCollection = false
                }
                if canTransferVoiceOverFocus {
                    postAccessibility(.layoutChanged, argument: inner ?? view)
                }
            } else if pendingVoiceOverFocusToCollection, let overlayView = inner {
                pendingVoiceOverFocusToCollection = false
                if focusOwnedByPage {
                    postAccessibility(.layoutChanged, argument: overlayView)
                }
            } else if pendingVoiceOverFocusToCollection, !focusOwnedByPage {
                pendingVoiceOverFocusToCollection = false
            }
            cancelArtworkWindow()
            return
        }
        // A prefetched continuation must be painted on its first visible frame, even during a fling.
        let playsEntrance = initialBatch?.batch == generation && !settledGenerations.contains(generation)
        fadeIndexes = FadeStagger.batchIndexes(
            order: visibleList.map(\.id), batch: viewModel.latestBatchIds, settled: !playsEntrance
        )
        if playsEntrance, entranceScopes[generation] == nil {
            beginBatchEntrance(generation: generation, count: fadeIndexes.count)
        }
        let instruments = visibleInstruments
        let inputsChanged = renderedInstruments != instruments
        let seasonChanged = renderedSeason != viewModel.currentSeason
        let globalInputsChanged = inputsChanged || seasonChanged
        let changedSongIDs: Set<String> = {
            guard !globalInputsChanged, renderedScores != viewModel.renderedScores else { return [] }
            var diff = Set<String>()
            let old = renderedScores
            let new = viewModel.renderedScores
            for (id, scores) in old where new[id] != scores { diff.insert(id) }
            for (id, scores) in new where old[id] != scores { diff.insert(id) }
            return diff
        }()
        let categoryScoreChanged: (SuggestionCategory) -> Bool = { category in
            !changedSongIDs.isEmpty && category.songs.contains { changedSongIDs.contains($0.song.songId) }
        }
        let previousItems = dataSource.snapshot().itemIdentifiers
        let existing = Set(previousItems)
        var focusedItem: Item?
        var focusedIndex: Int?
        var focusedCompactCard: (id: String, index: Int)?
        if isVoiceOverRunning(), !collection.isHidden, collection.window != nil,
           let focusedView = focusedVoiceOverElement() as? UIView {
            for cell in collection.visibleCells where focusedView === cell || focusedView.isDescendant(of: cell) {
                if let path = collection.indexPath(for: cell),
                   let item = dataSource.itemIdentifier(for: path) {
                    focusedItem = item
                    focusedIndex = previousItems.firstIndex(of: item)
                    if case .compactBatch = item, let batchCell = cell as? UKSuggestionInitialBatchCell {
                        for (idx, cardView) in batchCell.cards.enumerated()
                        where focusedView === cardView || focusedView.isDescendant(of: cardView) {
                            if idx < compactBatchIDs.count {
                                focusedCompactCard = (compactBatchIDs[idx], idx)
                            }
                            break
                        }
                    }
                    break
                }
            }
        }
        if globalInputsChanged {
            cards.removeAll()
            heights.removeAll()
            rowHeights.removeAll()
        }
        let currentById = Dictionary(viewModel.categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, category) in renderedCategories {
            let current = currentById[id]
            if current != category || current.map(categoryScoreChanged) == true {
                cards.remove(id)?.view.removeFromSuperview()
                heights[.categories([id])] = nil
                heights[.compactBatch(0)] = nil
            }
        }
        for id in cards.identities.subtracting(Set(viewModel.categories.map(\.id))) {
            cards.remove(id)?.view.removeFromSuperview()
        }
        groupSize = desiredGroupSize
        let first: [SuggestionCategory]
        if usesCompactRows, viewModel.categories.count > groupSize, visibleList.count < viewModel.categories.count {
            // A filtered-out first-page card isn't a slot for a later page. Keep the existing batch cell's identity.
            let firstPageIDs = Set(viewModel.categories.prefix(groupSize).map(\.id))
            first = Array(visibleList.prefix { firstPageIDs.contains($0.id) })
        } else {
            first = Array(visibleList.prefix(groupSize))
        }
        let previousCompactBatchIDs = compactBatchIDs
        compactBatchIDs = usesCompactRows ? first.map(\.id) : []
        let compactBatchChanged = usesCompactRows && previousCompactBatchIDs != compactBatchIDs
        if compactBatchChanged { heights[.compactBatch(0)] = nil }
        let groups = (first.isEmpty ? [] : [first]) + (usesCompactRows ? [] : visibleList.dropFirst(first.count).map { [$0] })
        logicalIndices = Dictionary(uniqueKeysWithValues: visibleList.enumerated().map { ($1.id, $0) })
        previousVisible.removeAll()
        let changedCards = groups.enumerated().compactMap { index, group -> Item? in
            let item = item(for: group, index: index)
            let batchChanged = index == 0 && compactBatchChanged
            return existing.contains(item) && (
                globalInputsChanged || batchChanged
                    || group.contains { renderedCategories[$0.id] != $0 || categoryScoreChanged($0) }
            ) ? item : nil
        }
        let continuations = usesCompactRows ? visibleList.dropFirst(first.count) : []
        var changed = changedCards
        let rows: [Item] = continuations.flatMap { category -> [Item] in
            let items: [Item] = [.heading(category.id)] + category.songs.map { .song(category.id, $0.id) }
            if globalInputsChanged || renderedCategories[category.id] != category {
                headings[category.id] = nil
                changed.append(contentsOf: items.filter(existing.contains))
            } else if categoryScoreChanged(category) {
                let affectedSongs: [Item] = category.songs.compactMap { item in
                    changedSongIDs.contains(item.song.songId) ? .song(category.id, item.id) : nil
                }
                changed.append(contentsOf: affectedSongs.filter(existing.contains))
            }
            return items
        }
        renderedCategories = Dictionary(uniqueKeysWithValues: visibleList.map { ($0.id, $0) })
        renderedInstruments = instruments
        renderedScores = viewModel.renderedScores
        renderedSeason = viewModel.currentSeason
        renderedRevision = currentSync
        let pauseChanged = renderedRetainedPause != viewModel.retainedPause
        renderedRetainedPause = viewModel.retainedPause
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        let showsPauseBanner = viewModel.retainedPause != nil
        var sections: [Section] = showsPauseBanner ? [.banner] : []
        sections.append(contentsOf: usesCompactRows ? [.cards, .continuations, .footer] : [.cards, .footer])
        snapshot.appendSections(sections)
        if showsPauseBanner { snapshot.appendItems([.pausedBanner], toSection: .banner) }
        snapshot.appendItems(groups.enumerated().map { index, group in item(for: group, index: index) }, toSection: .cards)
        if usesCompactRows { snapshot.appendItems(rows, toSection: .continuations) }
        if !footer.more && !showsPauseBanner { snapshot.appendItems([.footer], toSection: .footer) }
        if inputsChanged {
            collection.ukScrollReflowIntentDidChange()
        }
        let reconfiguredFooter: [Item] = existing.contains(.footer)
            && snapshot.itemIdentifiers.contains(.footer) ? [.footer] : []
        let reconfiguredBanner: [Item] = pauseChanged && existing.contains(.pausedBanner)
            && snapshot.itemIdentifiers.contains(.pausedBanner) ? [.pausedBanner] : []
        snapshot.reconfigureItems(changed + reconfiguredFooter + reconfiguredBanner)
        for removed in existing.subtracting(snapshot.itemIdentifiers) {
            heights[removed] = nil
            if case let .heading(id) = removed { headings[id] = nil }
        }
        compactItems = usesCompactRows ? snapshot.sectionIdentifiers.map { snapshot.itemIdentifiers(inSection: $0) } : []
        lastPopulatedSectionID = snapshot.sectionIdentifiers.last { section in
            (section == .cards || section == .continuations || section == .footer)
                && snapshot.numberOfItems(inSection: section) > 0
        }
        for id in changed { heights[id] = nil }
        if pauseChanged { heights[.pausedBanner] = nil }
        heights[.footer] = nil
        if (collection.collectionViewLayout is UICollectionViewFlowLayout) != usesCompactRows {
            collection.setCollectionViewLayout(usesCompactRows ? UKSuggestionCompactLayout() : makeLayout(), animated: false)
        }
        let previousContentHeight = collection.contentSize.height
        let previousPrefix = previousItems.last == .footer
            ? Array(previousItems.dropLast())
            : previousItems
        if #available(iOS 17.4, *), usesCompactRows, appendedBatch, !inputsChanged, changed.isEmpty,
           let previous = renderedBoundary, continuationClaims.latest == previous,
           previous.mixGeneration == token.mixGeneration, previous.filter == token.filter,
           previous.visibleInstruments == token.visibleInstruments,
           !collection.isTracking, !collection.isDragging, !collection.isDecelerating, !collection.isScrollAnimating,
           !collection.ukScrollReflowIsActive, !collection.isHidden, collection.window != nil,
           snapshot.numberOfItems > previousPrefix.count,
           snapshot.itemIdentifiers.starts(with: previousPrefix) {
            // UIKit may keep the visible footer in place by scrolling by the full height of the appended rows.
            // Restore the reader before the update is painted, never while a gesture or scroll animation is active.
            let offset = collection.contentOffset
            let height = collection.contentSize.height
            UIView.performWithoutAnimation {
                dataSource.apply(snapshot, animatingDifferences: false)
                let growth = collection.contentSize.height - height
                let displacement = collection.contentOffset.y - offset.y
                if growth > 1, abs(displacement - growth) <= 1 {
                    collection.setContentOffset(offset, animated: false)
                }
            }
        } else if (!appendedBatch || existingChangedOrRemoved), !inputsChanged,
                  !(pauseChanged && showsPauseBanner), renderedBoundary != nil,
                  !collection.isHidden, collection.window != nil, !previousItems.isEmpty {
            let anchorCandidates: [(item: Item, offsetFromTop: CGFloat)] = collection.indexPathsForVisibleItems
                .sorted()
                .compactMap { path in
                    guard let item = dataSource.itemIdentifier(for: path),
                          let frame = collection.layoutAttributesForItem(at: path)?.frame else { return nil }
                    return (item, frame.minY - collection.contentOffset.y)
                }
            UIView.performWithoutAnimation {
                dataSource.apply(snapshot, animatingDifferences: false)
                collection.layoutIfNeeded()
                for candidate in anchorCandidates {
                    guard let newPath = dataSource.indexPath(for: candidate.item),
                          let newFrame = collection.layoutAttributesForItem(at: newPath)?.frame else { continue }
                    let minY = -collection.adjustedContentInset.top
                    let maxY = max(
                        minY,
                        collection.contentSize.height - collection.bounds.height + collection.adjustedContentInset.bottom
                    )
                    let targetY = min(max(newFrame.minY - candidate.offsetFromTop, minY), maxY)
                    if abs(collection.contentOffset.y - targetY) > 0.5 {
                        collection.setContentOffset(CGPoint(x: collection.contentOffset.x, y: targetY), animated: false)
                    }
                    break
                }
            }
            if canTransferVoiceOverFocus {
                if let focusedCompactCard {
                    if let batchPath = dataSource.indexPath(for: .compactBatch(0)),
                       let batchCell = collection.cellForItem(at: batchPath) as? UKSuggestionInitialBatchCell,
                       !batchCell.cards.isEmpty {
                        if let survivingIdx = compactBatchIDs.firstIndex(of: focusedCompactCard.id),
                           survivingIdx < batchCell.cards.count {
                            let currentFocused = focusedVoiceOverElement() as? UIView
                            let targetCard = batchCell.cards[survivingIdx]
                            if currentFocused?.isDescendant(of: targetCard) != true && currentFocused !== targetCard {
                                postAccessibility(.layoutChanged, argument: targetCard)
                            }
                        } else {
                            let fallbackCard = batchCell.cards[min(focusedCompactCard.index, batchCell.cards.count - 1)]
                            postAccessibility(.layoutChanged, argument: fallbackCard)
                        }
                    } else {
                        let newItems = snapshot.itemIdentifiers
                        if let idx = focusedIndex, !newItems.isEmpty {
                            let fallbackItem = newItems[min(idx, newItems.count - 1)]
                            let target: Any = dataSource.indexPath(for: fallbackItem)
                                .flatMap { collection.cellForItem(at: $0) } ?? collection
                            postAccessibility(.layoutChanged, argument: target)
                        } else {
                            postAccessibility(.layoutChanged, argument: collection)
                        }
                    }
                } else if let focusedItem, dataSource.indexPath(for: focusedItem) == nil {
                    let newItems = snapshot.itemIdentifiers
                    if let idx = focusedIndex, !newItems.isEmpty {
                        let fallbackItem = newItems[min(idx, newItems.count - 1)]
                        let target: Any = dataSource.indexPath(for: fallbackItem)
                            .flatMap { collection.cellForItem(at: $0) } ?? collection
                        postAccessibility(.layoutChanged, argument: target)
                    } else {
                        postAccessibility(.layoutChanged, argument: collection)
                    }
                }
            }
        } else {
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        let hadPendingVoiceOverFocus = pendingVoiceOverFocusToCollection
        pendingVoiceOverFocusToCollection = false
        if canTransferVoiceOverFocus,
           hadVoiceOverFocusInOverlay || (hadPendingVoiceOverFocus && focusOwnedByPage) {
            collection.layoutIfNeeded()
            let firstVisible = collection.indexPathsForVisibleItems.sorted().first
                .flatMap { collection.cellForItem(at: $0) }
            postAccessibility(.layoutChanged, argument: firstVisible ?? collection)
        } else if pauseChanged, showsPauseBanner, canTransferVoiceOverFocus, hadVoiceOverFocusInCollection {
            collection.layoutIfNeeded()
            postAccessibility(.layoutChanged, argument: nil)
        }
        #if FST_PERF_TOUCH_DRIVER
        let addedHeight = max(0, collection.contentSize.height - previousContentHeight)
        if appendedBatch, renderedBoundary != nil, snapshot.numberOfItems > previousItems.count {
            UKPerfTouchTrace.suggestionsBatchAppend(
                addedHeight: addedHeight,
                remainingHeight: continuationRemainingHeight,
                releaseVelocityPointsPerSecond: lastReleaseVelocityPointsPerSecond
            )
        }
        #else
        let addedHeight = max(0, collection.contentSize.height - previousContentHeight)
        #endif
        if appendedBatch, lastContinuationReason == .chain || lastContinuationReason == .fill {
            continuationBudget.noteAppend(
                addedVisibleHeight: addedHeight,
                viewportHeight: collection.bounds.height
            )
            lastContinuationReason = nil
        }
        var repeatsBoundary = false
        if appendedBatch, lastContinuationReason == .boundary {
            if addedHeight < 1 {
                zeroYieldAppends += 1
                if zeroYieldAppends < SuggestionsPaginationPolicy.zeroYieldLimit {
                    repeatsBoundary = true
                } else {
                    boundaryPaused = true
                    loadMoreFooter?.reset()
                }
            } else {
                zeroYieldAppends = 0
            }
            lastContinuationReason = nil
        }
        if !usesCompactRows { warmAppendedCards(after: existing, appendedBatch: appendedBatch, mix: mix, batch: generation) }
        renderedBoundary = token
        renderedFooter = footer
        loadMoreFooter?.update(
            hasMore: footer.more,
            isLoading: viewModel.isLoadingMore,
            enabled: showsCollection && viewModel.loadState == .loaded && viewModel.retainedPause == nil
        )
        updateArtworkWindow()
        if fillEligible || existingChangedOrRemoved { scheduleContinuationCheck() }
        #if DEBUG
        forceLoadMoreBoundaryIfRequested()
        #endif
        if repeatsBoundary, !boundaryPaused {
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.requestContinuation(reason: .boundary)
            }
        }
    }

    private func overlay(_ view: UIView) {
        guard let host = gate?.contentView else { return }
        host.addSubview(view)
        pinPageViewport(view, in: host)
        inner = view
    }

    private func configureDataSource() {
        collection.register(UKSuggestionHeadingCell.self, forCellWithReuseIdentifier: "suggestions.heading")
        for kind: SuggestionRowLayout in [.hidden, .season, .singleInstrument, .percentile, .unfcAccuracy, .rival, .instrumentChips] {
            collection.register(UKSuggestionContinuationCell.self, forCellWithReuseIdentifier: "suggestions.row.\(kind)")
        }
        collection.register(UKSuggestionPausedBannerCell.self, forCellWithReuseIdentifier: UKSuggestionPausedBannerCell.reuse)
        collection.register(UKSuggestionCell.self, forCellWithReuseIdentifier: UKSuggestionCell.reuse)
        collection.register(UKSuggestionInitialBatchCell.self, forCellWithReuseIdentifier: UKSuggestionInitialBatchCell.reuse)
        collection.register(UKSuggestionFooterCell.self, forCellWithReuseIdentifier: UKSuggestionFooterCell.reuse)
        dataSource = UICollectionViewDiffableDataSource(collectionView: collection) { [weak self] collection, indexPath, item in
            guard let self else { return nil }
            switch item {
            case .pausedBanner:
                let cell = collection.dequeueReusableCell(
                    withReuseIdentifier: UKSuggestionPausedBannerCell.reuse, for: indexPath
                ) as! UKSuggestionPausedBannerCell
                let message = self.viewModel.retainedPause?.message
                    ?? OfflineUnavailability.publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: 0, domainPub: 0).message
                cell.configure(message: message)
                return cell
            case let .heading(id):
                let cell = collection.dequeueReusableCell(withReuseIdentifier: "suggestions.heading", for: indexPath) as! UKSuggestionHeadingCell
                cell.show(self.heading(for: id))
                return cell
            case let .song(id, songID):
                let (song, segment) = self.continuationSong(id: songID, categoryID: id)
                let reuse = "suggestions.row.\(SuggestionRowLayout.forCategory(id))"
                let cell = collection.dequeueReusableCell(withReuseIdentifier: reuse, for: indexPath) as! UKSuggestionContinuationCell
                cell.bind(
                    song, key: id, segment: segment, context: self.context,
                    season: self.viewModel.currentSeason, instruments: self.renderedInstruments,
                    scoresBySong: self.viewModel.renderedScores
                )
                return cell
            case let .categories(ids):
                if ids.count > 1 {
                    let cell = collection.dequeueReusableCell(
                        withReuseIdentifier: UKSuggestionInitialBatchCell.reuse, for: indexPath
                    ) as! UKSuggestionInitialBatchCell
                    cell.didPositionCards = { [weak self] in self?.refreshVisibleBatch() }
                    cell.show(ids.compactMap { self.renderedCategories[$0] }.map { self.card(for: $0, defersArtwork: true) })
                    return cell
                }
                let cell = collection.dequeueReusableCell(withReuseIdentifier: UKSuggestionCell.reuse, for: indexPath) as! UKSuggestionCell
                if let id = ids.first, let category = self.renderedCategories[id] {
                    let card = self.card(for: category)
                    cell.show(card)
                    card.beginDeferredArtwork()
                }
                return cell
            case .compactBatch:
                let ids = self.compactBatchIDs
                let cell = collection.dequeueReusableCell(
                    withReuseIdentifier: UKSuggestionInitialBatchCell.reuse, for: indexPath
                ) as! UKSuggestionInitialBatchCell
                cell.didPositionCards = { [weak self] in self?.refreshVisibleBatch() }
                cell.show(ids.compactMap { self.renderedCategories[$0] }.map { self.card(for: $0, defersArtwork: true) })
                return cell
            case .footer:
                let cell = collection.dequeueReusableCell(withReuseIdentifier: UKSuggestionFooterCell.reuse, for: indexPath) as! UKSuggestionFooterCell
                cell.configure { [weak self] in
                    Task { @MainActor in await self?.refresh() }
                }
                return cell
            }
        }
    }

    private func card(for category: SuggestionCategory, defersArtwork: Bool = false) -> UKSuggestionCardView {
        if let cached = cards.value(for: category.id), cached.category == category { return cached.view }
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.suggestionCardBuild)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        let card = UKSuggestionCardView(
            category: category, context: context, currentSeason: viewModel.currentSeason,
            visibleInstruments: visibleInstruments, scoresBySong: viewModel.renderedScores,
            defersArtwork: defersArtwork
        )
        let protected = cards.count >= cards.capacity ? protectedCardIDs() : []
        let evicted = cards.set(CachedCard(category: category, view: card), for: category.id, protected: protected)
        evicted.forEach { $0.view.removeFromSuperview() }
        return card
    }

    /// Keeps one page before and after the visible logical cards during a pressure purge.
    private func protectedCardIDs() -> Set<String> {
        guard let dataSource, !visibleList.isEmpty else { return [] }
        var visibleIndices: [Int] = []
        for path in collection.indexPathsForVisibleItems {
            guard let item = dataSource.itemIdentifier(for: path) else { continue }
            if let categoryID = item.continuationCategory {
                if let index = logicalIndices[categoryID] { visibleIndices.append(index) }
            } else if case let .categories(ids) = item {
                visibleIndices.append(contentsOf: ids.compactMap { logicalIndices[$0] })
            } else if case .compactBatch = item {
                visibleIndices.append(contentsOf: compactBatchIDs.compactMap { logicalIndices[$0] })
            }
        }
        guard let first = visibleIndices.min(), let last = visibleIndices.max() else { return [] }
        return Self.protectedCardIDs(
            visibleIDs: visibleList.map(\.id), visibleIndices: [first, last],
            radius: SuggestionsViewModel.pageSize
        )
    }

    /// Clamps a visible-card window to the IDs that still exist.
    ///
    /// - Parameters:
    ///   - visibleIDs: Current logical card order.
    ///   - visibleIndices: Logical indices collected before the latest list assignment.
    ///   - radius: Number of adjacent cards to protect on either side.
    /// - Returns: IDs inside the bounded protection window.
    static func protectedCardIDs(
        visibleIDs: [String], visibleIndices: [Int], radius: Int
    ) -> Set<String> {
        guard !visibleIDs.isEmpty, radius >= 0,
              let first = visibleIndices.min(), let last = visibleIndices.max() else { return [] }
        let maximum = visibleIDs.count - 1
        let lower = min(max(0, first - radius), maximum)
        let upper = min(max(0, last + radius), maximum)
        guard lower <= upper else { return [] }
        return Set(visibleIDs[lower...upper])
    }

    /// Releases cached cards outside the visible and prefetch window under memory pressure.
    private func purgeNonVisibleCards() {
        cancelCardWarmup()
        cards.removeAll(except: protectedCardIDs()).forEach {
            $0.view.removeFromSuperview()
        }
    }

    /// Builds a newly appended page before native recycling asks for it during a fast fling.
    ///
    /// One card is prepared per display-sized yield, while the data-source provider keeps
    /// its synchronous fallback for a card that reaches the viewport before the warmup.
    ///
    /// - Parameter existing: Snapshot items present before the current batch applied.
    private func warmAppendedCards(
        after existing: Set<Item>, appendedBatch: Bool, mix: Int, batch: Int
    ) {
        guard appendedBatch, canWarmCards() else { return }
        let previousIDs = Set(existing.flatMap {
            if case let .categories(ids) = $0 { return ids }
            if case .compactBatch = $0 { return compactBatchIDs }
            return []
        })
        let pending = SuggestionCardWarmupPolicy.appended(
            categories: visibleList,
            latestBatchIDs: viewModel.latestBatchIds,
            previousIDs: previousIDs,
            builtIDs: cards.identities,
            maximum: SuggestionsViewModel.pageSize
        )
        guard !pending.isEmpty else { return }
        let token = SuggestionCardWarmupPolicy.Token(
            presentation: presentationGeneration, mix: mix, batch: batch,
            forward: artworkDirection == .forward
        )
        cardWarmToken = token
        cardWarmTask = Task { @MainActor [weak self] in
            defer {
                if self?.cardWarmToken == token {
                    self?.cardWarmToken = nil
                    self?.cardWarmTask = nil
                }
            }
            for category in pending {
                do {
                    try await Task.sleep(for: .milliseconds(16))
                } catch {
                    return
                }
                guard let self else { return }
                guard self.canWarm(token) else { return }
                guard self.cards.value(for: category.id)?.category != category,
                      self.renderedCategories[category.id] == category else { continue }
                _ = self.card(for: category, defersArtwork: true)
            }
        }
        #if DEBUG
        schedulePerfWarmupInterruption(token)
        #endif
    }

    private func cancelCardWarmup() {
        guard cardWarmTask != nil || cardWarmToken != nil || cardWarmInterruptionTask != nil else { return }
        presentationGeneration &+= 1
        cardWarmTask?.cancel()
        cardWarmInterruptionTask?.cancel()
        cardWarmTask = nil
        cardWarmInterruptionTask = nil
        cardWarmToken = nil
        #if DEBUG
        UIKitLayoutCostProbe.record(.suggestionWarmupCancellation)
        #endif
    }

    #if DEBUG
    private func schedulePerfWarmupInterruption(_ token: SuggestionCardWarmupPolicy.Token) {
        guard !didPerfInterruptWarmup, let perfWarmupInterruption,
              ["filter", "leave"].contains(perfWarmupInterruption) else { return }
        didPerfInterruptWarmup = true
        cardWarmInterruptionTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(32))
            } catch {
                return
            }
            guard let self, self.canWarm(token) else { return }
            if perfWarmupInterruption == "filter" {
                var filter = self.viewModel.filter
                filter.setInstrumentEnabled(.bass, enabled: false)
                self.viewModel.filter = filter
                self.refreshState()
            } else {
                self.context.navigator?.push(.statistics)
            }
        }
    }
    #endif

    private func canWarmCards() -> Bool {
        artworkVisible
            && mode == .list
            && viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
            && !FestivalSheetCoverage.shared.isCovered
            && !collection.isHidden
    }

    private func canWarm(_ token: SuggestionCardWarmupPolicy.Token) -> Bool {
        SuggestionCardWarmupPolicy.isLive(
            token,
            presentation: presentationGeneration,
            mix: viewModel.mixGeneration,
            batch: viewModel.batchGeneration,
            forward: artworkDirection == .forward,
            active: canWarmCards()
        )
    }

    private func sectionID(at index: Int) -> Section? {
        let sections = dataSource?.snapshot().sectionIdentifiers ?? []
        return sections.indices.contains(index) ? sections[index] : nil
    }

    private func isCardsSection(_ index: Int) -> Bool {
        sectionID(at: index) == .cards
    }

    /// Spacing below a populated section, reserving the page-end gap only at the end.
    private func sectionBottomInset(_ section: Section?) -> CGFloat {
        if section == .banner { return 12 }
        guard section == .cards || section == .continuations || section == .footer else { return 0 }
        return section == lastPopulatedSectionID ? BottomChromeSpacing.pageEndGap : UKSuggestionInitialBatchCell.spacing
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            let width = environment.container.effectiveContentSize.width
            let isAX = environment.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            let sectionID = self?.sectionID(at: sectionIndex)
            let grid = sectionID == .cards
                && !isAX
                && (self.map { WideColumns.count(layout: $0.ukLayout, width: width) == 2 } ?? false)
            let columns = grid ? 2 : 1
            let height = NSCollectionLayoutDimension.estimated(Self.estimatedCardHeight)
            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1), heightDimension: height
            )
            let group: NSCollectionLayoutGroup
            if columns == 2, let band = self?.suggestionsGridBand {
                let subitems = [band.leadingWidth, band.trailingWidth].map {
                    NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
                        widthDimension: .absolute($0), heightDimension: height
                    ))
                }
                group = .horizontal(layoutSize: groupSize, subitems: subitems)
                group.interItemSpacing = .fixed(band.gap)
            } else {
                let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1.0 / CGFloat(columns)), heightDimension: height
                ))
                group = .horizontal(
                    layoutSize: groupSize, repeatingSubitem: item, count: columns
                )
                group.interItemSpacing = .fixed(20)
            }
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = UKSuggestionInitialBatchCell.spacing
            let isEmptyFooter = sectionID == .footer
                && self?.dataSource?.snapshot().numberOfItems(inSection: .footer) == 0
            section.contentInsets = isEmptyFooter ? .zero : NSDirectionalEdgeInsets(
                top: sectionIndex == 0 ? 16 : 0,
                leading: 16,
                bottom: self?.sectionBottomInset(sectionID) ?? 0,
                trailing: 16
            )
            return section
        }
    }

    private var suggestionsGridBand: HingeBand? {
        guard !traitCollection.preferredContentSizeCategory.isAccessibilityCategory,
              WideColumns.count(layout: ukLayout, width: collection.safeAreaLayoutGuide.layoutFrame.width) == 2 else {
            return nil
        }
        let content = collection.safeAreaLayoutGuide.layoutFrame.insetBy(dx: 16, dy: 0)
        return UKHinge.band(
            in: collection, layout: ukLayout, gutter: 20, contentFrame: content
        )
    }

    // MARK: Delegate

    /// The compact feed keeps the measured first batch intact and virtualizes each subsequent song.
    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout,
                        insetForSectionAt section: Int) -> UIEdgeInsets {
        guard compactItems.indices.contains(section), !compactItems[section].isEmpty else {
            return .zero
        }
        let id = sectionID(at: section)
        return .init(
            top: section == 0 ? 16 : 0,
            left: 16,
            bottom: sectionBottomInset(id),
            right: 16
        )
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout,
                        minimumLineSpacingForSectionAt section: Int) -> CGFloat {
        isCardsSection(section) ? UKSuggestionInitialBatchCell.spacing : 0
    }

    func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout,
                        sizeForItemAt path: IndexPath) -> CGSize {
        // The viewport already excludes the rail. Adjusted insets can still describe the previous edge mid-rotation.
        let width = max(1, collectionView.bounds.width - 32)
        if measuredAt?.width != width || measuredAt?.traits != collectionView.traitCollection {
            heights.removeAll()
            rowHeights.removeAll()
            measuredAt = (width, collectionView.traitCollection)
        }
        // UIKit can ask about disappearing sections while replacing layouts at a text-size change.
        guard compactItems.indices.contains(path.section), compactItems[path.section].indices.contains(path.item) else { return .zero }
        let item = compactItems[path.section][path.item]
        if let height = heights[item] { return .init(width: width, height: height) }
        let height: CGFloat
        switch item {
        case .pausedBanner:
            let banner = UKSuggestionPausedBannerCell()
            let message = viewModel.retainedPause?.message
                ?? OfflineUnavailability.publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: 0, domainPub: 0).message
            banner.configure(message: message)
            height = UKSelfSizing.fittingHeight(of: banner.contentView, width: width)
        case .categories(let ids):
            height = ids.reduce(CGFloat(max(0, ids.count - 1)) * UKSuggestionInitialBatchCell.spacing) { sum, id in
                guard let category = renderedCategories[id] else { preconditionFailure("Missing Suggestions batch category") }
                let view = card(for: category, defersArtwork: true)
                return sum + view.fittedHeight(at: width, traits: collectionView.traitCollection)
            }
        case .compactBatch:
            let ids = compactBatchIDs
            height = ids.reduce(CGFloat(max(0, ids.count - 1)) * UKSuggestionInitialBatchCell.spacing) { sum, id in
                guard let category = renderedCategories[id] else { return sum }
                return sum + card(for: category, defersArtwork: true).fittedHeight(at: width, traits: collectionView.traitCollection)
            }
        case .heading(let id):
            height = 8 + UKSelfSizing.fittingHeight(of: heading(for: id), width: max(1, width - 8))
        case .song(let categoryID, let songID):
            let (song, segment) = continuationSong(id: songID, categoryID: categoryID)
            let key = UKSuggestionRowHeightKey(key: categoryID, item: song)
            let body: CGFloat
            if let key, let cached = rowHeights[key] { body = cached }
            else {
                let row = UKSuggestionContinuationCell.makeRow(song, key: categoryID, context: context,
                                                               season: viewModel.currentSeason, instruments: renderedInstruments,
                                                               scoresBySong: viewModel.renderedScores)
                body = UKSuggestionContinuationCell.fittedBody(of: row, width: width)
                if let key { rowHeights[key] = body }
            }
            height = body + (segment.isFirst ? 0 : FestivalLeadingHairline.height)
                + (segment.isLast ? UKSuggestionInitialBatchCell.spacing : 0)
        case .footer:
            let footer = UKSuggestionFooterCell()
            footer.configure(startNewMix: {})
            height = UKSelfSizing.fittingHeight(of: footer.contentView, width: width)
        }
        heights[item] = height
        return .init(width: width, height: height)
    }

    private func heading(for id: String) -> UIView {
        if let heading = headings[id] { return heading }
        guard let category = renderedCategories[id] else { preconditionFailure("Missing Suggestions heading") }
        let heading = UKSuggestionCardView.makeHeading(for: category)
        heading.accessibilityIdentifier = "fst.suggestions.category.\(id)"
        headings[id] = heading
        return heading
    }

    private func continuationSong(id: String, categoryID: String) -> (SuggestionSongItem, FestivalGroupSegment) {
        guard let category = renderedCategories[categoryID], let i = category.songs.firstIndex(where: { $0.id == id })
        else { preconditionFailure("Missing song in the installed Suggestions snapshot") }
        return (category.songs[i], .position(index: i, count: category.songs.count, columns: 1))
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        #if DEBUG
        if isCardsSection(indexPath.section) {
            FirstContentProbe.markFirstContent()
        }
        #endif
        enterSuggestion(cell, at: indexPath)
        if groupSize == 1, isCardsSection(indexPath.section) { updateArtworkWindow(entering: indexPath.item) }
        else if groupSize > 1 { refreshVisibleBatch() }
    }

    func collectionView(
        _ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath
    ) {
        finishSuggestionEntrance(cell)
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let index = indexPaths.compactMap { path -> Int? in
            guard let item = dataSource?.itemIdentifier(for: path) else { return nil }
            if let id = item.continuationCategory { return logicalIndices[id] }
            if case .compactBatch = item { return 0 }
            guard case let .categories(ids) = item, ids.count == 1,
                  let id = ids.first else { return nil }
            return logicalIndices[id]
        }.max()
        guard let index,
              SuggestionsPaginationPolicy.shouldContinue(prefetchedIndex: index, itemCount: visibleList.count)
        else { return }
        requestContinuation(reason: .prefetch)
    }

    /// Verify the actual populated collection rather than searching its offscreen card subviews.
    func ukDisplaysSuggestedRows(in scroll: UIScrollView) -> Bool {
        scroll === collection && mode == .list && inner == nil && !collection.isHidden
            && visibleList.contains { !$0.songs.isEmpty } && !collection.visibleCells.isEmpty
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        guard scrollView === collection, mode == .list, !visibleList.isEmpty,
              collection.window != nil, !collection.isHidden else { return }
        continuationBudget.noteTouchDown()
        zeroYieldAppends = 0
        boundaryPaused = false
        lastProjectedCoast = 0
        lastReleaseVelocityPointsPerSecond = 0
        cancelContinuationCheck()
        groupedDrag = nil
        if usesCompactRows, visibleList.count == groupSize, let boundary = renderedBoundary,
           initialBatch?.mix == boundary.mixGeneration, initialBatch?.batch == boundary.batchGeneration {
            groupedDrag = (collection.contentOffset.y, boundary)
        }
        ProductionEventSignposts.suggestionsDragBegan()
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset _: UnsafeMutablePointer<CGPoint>
    ) {
        guard scrollView === collection, mode == .list else { return }
        guard velocity.y > 0 else {
            lastProjectedCoast = 0
            lastReleaseVelocityPointsPerSecond = 0
            return
        }
        let projected = SuggestionsPaginationPolicy.projectedCoast(
            velocityPerMillisecond: velocity.y,
            decelerationRate: UIScrollView.DecelerationRate.normal.rawValue
        )
        lastProjectedCoast = projected
        lastReleaseVelocityPointsPerSecond = velocity.y * 1_000
        if continuationShouldRun(
            remainingHeight: continuationRemainingHeight,
            viewportHeight: scrollView.bounds.height,
            projectedCoast: projected
        ) {
            requestContinuation(reason: .fling)
        }
    }

    func scrollViewDidEndDragging(
        _ scrollView: UIScrollView, willDecelerate decelerate: Bool
    ) {
        guard scrollView === collection, mode == .list, !visibleList.isEmpty,
              collection.window != nil, !collection.isHidden else { return }
        ProductionEventSignposts.suggestionsDragEnded()
        if !decelerate {
            loadMoreFooter?.noteSettled()
            prefetchSettledFirstBatch()
            scheduleContinuationCheck()
            flushDeferredSyncRefreshIfNeeded()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        guard scrollView === collection else { return }
        loadMoreFooter?.noteSettled()
        prefetchSettledFirstBatch()
        scheduleContinuationCheck()
        flushDeferredSyncRefreshIfNeeded()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === collection else { return }
        flushDeferredSyncRefreshIfNeeded()
    }

    private func flushDeferredSyncRefreshIfNeeded() {
        let isScrollAnimating: Bool
        if #available(iOS 17.4, *) {
            isScrollAnimating = collection.isScrollAnimating
        } else {
            isScrollAnimating = false
        }
        guard hasDeferredSyncRefresh,
              !collection.isTracking, !collection.isDragging,
              !collection.isDecelerating, !isScrollAnimating else { return }
        hasDeferredSyncRefresh = false
        sync()
    }

    /// UIKit prefetches cells, not the ten logical cards inside the first compact cell.
    /// Offer the next logical card to the same prefetch rule when forward scrolling settles.
    private func prefetchSettledFirstBatch() {
        guard let drag = groupedDrag else { return }
        groupedDrag = nil
        guard usesCompactRows, canWarmCards(), gate?.contentView.isUserInteractionEnabled == true,
              drag.boundary == renderedBoundary, renderedRevision == session.syncToken(for: [.publication, .songs, .selectedPlayerScores, .selectedBandScores, .offlineData]),
              observedSubjectKey == loadedSubjectKey,
              visibleList.count == groupSize, collection.contentOffset.y > drag.start,
              let last = previousVisible.max(),
              SuggestionsPaginationPolicy.shouldContinue(
                  prefetchedIndex: min(last + 1, visibleList.count - 1), itemCount: visibleList.count
              )
        else { return }
        requestContinuation(reason: .settle)
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collection else {
            super.scrollViewDidScroll(scrollView)
            return
        }
        loadMoreFooter?.noteScroll()
        entranceScopes.values.forEach { $0.noteContentOffset(scrollView.contentOffset.y) }
        let offset = scrollView.contentOffset.y
        if let lastArtworkOffset, let next = SongsArtworkDirection.changed(from: lastArtworkOffset, to: offset), next != artworkDirection {
            artworkDirection = next
            updateArtworkWindow()
        }
        lastArtworkOffset = offset
        if groupSize > 1 { refreshVisibleBatch() }
        #if DEBUG
        let drivesContinuation = drivesPerfContinuation
        #else
        let drivesContinuation = false
        #endif
        guard scrollView.isDragging || scrollView.isDecelerating || drivesContinuation else { return }
        let visibleBottom = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        let remaining = scrollView.contentSize.height - visibleBottom
        guard SuggestionsPaginationPolicy.shouldContinue(
            remainingHeight: remaining,
            viewportHeight: scrollView.bounds.height,
            projectedCoast: scrollView.isDecelerating ? lastProjectedCoast : 0
        ) else { return }
        requestContinuation(reason: .scroll)
    }

    // MARK: Entrances

    /// Starts covers and entrances only for cards that intersect the real scrolling viewport.
    private func refreshVisibleBatch() {
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.suggestionVisibleScan)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        guard artworkVisible, !collection.isHidden, collection.window?.windowScene?.activationState == .foregroundActive,
              !FestivalSheetCoverage.shared.isCovered, let dataSource else { return }
        var visible: Set<Int> = []
        for cell in collection.visibleCells {
            guard let path = collection.indexPath(for: cell), let item = dataSource.itemIdentifier(for: path) else { continue }
            if let id = item.continuationCategory, let index = logicalIndices[id] {
                visible.insert(index)
                continue
            }
            let ids: [String]
            if case let .categories(values) = item { ids = values }
            else if case .compactBatch = item { ids = compactBatchIDs }
            else { continue }
            if let batch = cell as? UKSuggestionInitialBatchCell {
                let viewport = collection.convert(collection.bounds, to: batch.contentView)
                for (id, card) in zip(ids, batch.cards) where !card.frame.isEmpty && viewport.intersects(card.frame) {
                    if let index = logicalIndices[id] { visible.insert(index) }
                    card.beginDeferredArtwork()
                    enterCard(id, view: card)
                }
            } else if let id = ids.first, let index = logicalIndices[id] { visible.insert(index) }
        }
        if visible != previousVisible || previousDirection != artworkDirection {
            previousVisible = visible
            previousDirection = artworkDirection
            updateArtworkWindow()
        }
    }

    /// Opens the entrance window for the initial batch of the current mix.
    private func beginBatchEntrance(generation: Int, count: Int) {
        let scope = FestivalFadeInScope()
        let stagger = FestivalStagger(
            viewportHeight: collection.bounds.height, itemHeight: Self.estimatedCardHeight,
            columns: WideColumns.count(layout: ukLayout, width: collection.safeAreaLayoutGuide.layoutFrame.width)
        )
        scope.stagger = stagger
        entranceScopes[generation] = scope
        scope.noteContentOffset(collection.contentOffset.y)
        for cell in collection.visibleCells {
            guard let indexPath = collection.indexPath(for: cell) else { continue }
            enterSuggestion(cell, at: indexPath)
        }
        entranceSettleTasks[generation] = Task { @MainActor [weak self] in
            await FadeStagger.settle(afterRevealing: count, stagger: stagger) {
                guard let self else { return }
                self.settledGenerations.insert(generation)
                self.entranceScopes.removeValue(forKey: generation)?.close()
                self.entranceSettleTasks[generation] = nil
            }
        }
    }

    /// Fades a card from the first batch once, without replaying on reuse.
    private func enterSuggestion(_ cell: UICollectionViewCell, at indexPath: IndexPath) {
        guard isCardsSection(indexPath.section), let item = dataSource?.itemIdentifier(for: indexPath) else { return }
        let ids: [String]
        if case let .categories(values) = item { ids = values }
        else if case .compactBatch = item { ids = compactBatchIDs }
        else { return }
        if ids.count == 1, let id = ids.first { enterCard(id, view: cell.contentView) }
    }

    private func enterCard(_ id: String, view target: UIView) {
        guard let index = fadeIndexes[id], entered.insert(id).inserted,
              let scope = entranceScopes[viewModel.batchGeneration],
              let task = UKFadeIn.scopedEntrance(target, index: index, scope: scope) else { return }
        entranceTasks[target] = task
    }

    /// Finishes a reused cell so scrolling away never leaves it transparent on return.
    private func finishSuggestionEntrance(_ cell: UICollectionViewCell) {
        let views: [UIView] = (cell as? UKSuggestionInitialBatchCell)?.cards.map { $0 as UIView } ?? [cell.contentView]
        views.forEach(finishEntrance)
    }
    private func finishEntrance(_ target: UIView) {
        guard let task = entranceTasks.removeValue(forKey: target) else { return }
        task.cancel()
        target.layer.removeAllAnimations()
        target.alpha = 1
        target.transform = .identity
    }

    /// Ends active batch entrances before the page leaves or a fresh mix replaces them.
    private func stopBatchEntrances() {
        entranceSettleTasks.values.forEach { $0.cancel() }
        entranceSettleTasks.removeAll()
        settledGenerations.formUnion(entranceScopes.keys)
        entranceScopes.values.forEach { $0.close() }
        entranceScopes.removeAll()
        Array(entranceTasks.keys).forEach(finishEntrance)
    }

    /// Clears UI-owned reuse and continuation state after a mix or account change.
    private func resetRenderedMix() {
        loadMoreFooter?.reset()
        zeroYieldAppends = 0
        boundaryPaused = false
        headings.removeAll()
        heights.removeAll()
        rowHeights.removeAll()
        cancelCardWarmup()
        cancelContinuationCheck()
        renderedBoundary = nil
        renderedRetainedPause = nil
        renderedScores.removeAll()
        renderedSeason = nil
        compactBatchIDs.removeAll()
        cancelArtworkWindow()
        lastArtworkOffset = nil
        artworkDirection = .forward
        stopBatchEntrances()
        cards.removeAll()
        entered = []
        settledGenerations = []
        continuationBudget.noteTouchDown()
        lastProjectedCoast = 0
        lastReleaseVelocityPointsPerSecond = 0
        lastContinuationReason = nil
        continuationClaims.reset()
        #if DEBUG
        didForceLoadMoreBoundary = false
        #endif
    }

    // MARK: Local pagination

    private var continuationRemainingHeight: CGFloat {
        guard !collection.isHidden else { return 0 }
        let visibleBottom = collection.contentOffset.y + collection.bounds.height
            - (collection.adjustedContentInset.bottom - (loadMoreFooter?.appliedSlot ?? 0))
        return max(0, collection.contentSize.height - visibleBottom)
    }

    private func footerReachedEnd() {
        guard !boundaryPaused else { return }
        requestContinuation(reason: .boundary)
    }

    #if DEBUG
    private func forceLoadMoreBoundaryIfRequested() {
        guard forcesLoadMoreBoundary, !didForceLoadMoreBoundary, viewModel.hasMore else { return }
        didForceLoadMoreBoundary = true
        DispatchQueue.main.async { [weak self] in
            guard let self, mode == .list, !collection.isHidden else { return }
            collection.layoutIfNeeded()
            let maximum = max(
                -collection.adjustedContentInset.top,
                collection.contentSize.height + collection.adjustedContentInset.bottom
                    - collection.bounds.height
            )
            collection.setContentOffset(
                CGPoint(x: collection.contentOffset.x, y: maximum),
                animated: false
            )
            loadMoreFooter?.noteScroll()
        }
    }
    #endif

    private func applyHandOff(fades: Bool, announces: Bool) {
        let before = Set(dataSource?.snapshot().itemIdentifiers ?? [])
        let previousCount = renderedCategories.count
        updateList()
        collection.layoutIfNeeded()
        if fades, let dataSource {
            for cell in collection.visibleCells {
                guard let path = collection.indexPath(for: cell),
                      let item = dataSource.itemIdentifier(for: path),
                      !before.contains(item) else { continue }
                finishSuggestionEntrance(cell)
                entranceTasks[cell.contentView] = UKFadeIn.handOffEntrance(
                    cell.contentView,
                    after: loadMoreFooter?.resizeSeconds ?? 0
                )
            }
        }
        guard announces else { return }
        let text = viewModel.hasMore
            ? Self.loadedText(renderedCategories.count - previousCount)
            : "You've seen every current suggestion."
        loadMoreFooter?.announce(text)
    }

    private static func loadedText(_ count: Int) -> String {
        count == 1
            ? "Loaded 1 more suggestion"
            : "Loaded \(count) more suggestions"
    }

    private func continuationShouldRun(
        remainingHeight: CGFloat,
        viewportHeight: CGFloat,
        projectedCoast: CGFloat
    ) -> Bool {
        SuggestionsPaginationPolicy.shouldContinue(
            remainingHeight: remainingHeight,
            viewportHeight: viewportHeight,
            projectedCoast: projectedCoast
        )
    }

    private func cancelContinuationCheck() {
        continuationChainTask?.cancel()
        continuationChainTask = nil
    }

    private func scheduleContinuationCheck() {
        guard continuationChainTask == nil else { return }
        continuationChainTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            self.continuationChainTask = nil
            self.chainContinuationIfNeeded()
        }
    }

    private func chainContinuationIfNeeded() {
        guard canRequestContinuation(),
              continuationBudget.allowsChain,
              mode == .list,
              renderedBoundary != nil else { return }
        let viewport = collection.bounds.height
        let projected = collection.isDecelerating ? lastProjectedCoast : 0
        let runway = SuggestionsPaginationPolicy.runway(
            viewportHeight: viewport, projectedCoast: projected
        )
        let isShort = visibleList.isEmpty
            || collection.contentSize.height < viewport + runway
        let isNearEnd = continuationShouldRun(
            remainingHeight: continuationRemainingHeight,
            viewportHeight: viewport,
            projectedCoast: projected
        )
        guard isShort || (isNearEnd && artworkDirection == .forward) else { return }
        requestContinuation(reason: isShort ? .fill : .chain)
    }

    private func canRequestContinuation() -> Bool {
        mode == .list
            && viewModel.retainedPause == nil
            && (inner == nil || viewModel.loadState == .loaded && visibleList.isEmpty)
            && artworkVisible
            && !FestivalSheetCoverage.shared.isCovered
            && viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
            && collection.bounds.height > 0
    }

    /// Generates the next category batch once for the current rendered list boundary.
    ///
    /// - Parameter reason: Trigger responsible for this claim.
    func requestContinuation(reason: ContinuationReason = .scroll) {
        guard canRequestContinuation() else { return }
        let token = SuggestionsPaginationPolicy.Token(
            mixGeneration: viewModel.mixGeneration,
            batchGeneration: viewModel.batchGeneration,
            filter: viewModel.filter,
            visibleInstruments: visibleInstruments
        )
        guard continuationClaims.claim(
            token, rendered: renderedBoundary,
            canContinue: viewModel.hasMore && !viewModel.isLoadingMore
        ) else { return }
        lastContinuationReason = reason
        #if FST_PERF_TOUCH_DRIVER
        let remaining = continuationRemainingHeight
        let projectedCoast = reason == .fling
            ? lastProjectedCoast
            : collection.isDecelerating ? lastProjectedCoast : 0
        let runway = SuggestionsPaginationPolicy.runway(
            viewportHeight: collection.bounds.height,
            projectedCoast: projectedCoast
        )
        UKPerfTouchTrace.suggestionsClaim(
            reason: reason.rawValue,
            reasonCode: reason.perfCode,
            remainingHeight: remaining,
            runway: runway
        )
        #endif
        runTask { [weak self] in
            guard let self else { return }
            let current = SuggestionsPaginationPolicy.Token(
                mixGeneration: self.viewModel.mixGeneration,
                batchGeneration: self.viewModel.batchGeneration,
                filter: self.viewModel.filter,
                visibleInstruments: self.visibleInstruments
            )
            guard current == token, self.renderedBoundary == token else {
                self.continuationClaims.release(token)
                return
            }
            await self.viewModel.loadMore(expectedMixGeneration: token.mixGeneration)
            if self.viewModel.mixGeneration == token.mixGeneration,
               self.viewModel.batchGeneration == token.batchGeneration,
               self.viewModel.hasMore,
               !self.viewModel.isLoadingMore {
                self.continuationClaims.release(token)
            }
        }
    }
}

#if DEBUG
extension UKSuggestionsViewController {
    var ukDebugCanPresentFilter: Bool {
        mode == .list
            && inner == nil
            && !collection.isHidden
            && !visibleList.isEmpty
            && !collection.visibleCells.isEmpty
    }

    func ukDebugPresentFilter() {
        presentFilter()
    }
}
#endif

#if FST_PERF_TOUCH_DRIVER
extension UKSuggestionsViewController: UKPerfTouchContentExtending {
    var ukPerfCanExtendContent: Bool {
        canRequestContinuation() && (viewModel.hasMore || viewModel.isLoadingMore)
    }

    func ukPerfPresentFilter() {
        presentFilter()
    }
}
#endif
#endif
