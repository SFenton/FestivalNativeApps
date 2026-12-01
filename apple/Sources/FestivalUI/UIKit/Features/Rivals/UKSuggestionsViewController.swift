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
        let standard = !traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        if standard, let fit = card.measuredCell, fit.width == width && fit.traits == traitCollection { return fit.height }
        let height = UKSelfSizing.fittingHeight(of: card, width: width)
        if standard { card.measuredCell = (width, traitCollection, height) }
        return height
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        didPositionCards = nil
        show([])
    }
}

/// The list's last cell: a fixed-height spinner slot while more pages exist, else the
/// "seen every suggestion" message with Start New Mix.
private final class UKSuggestionFooterCell: UKSelfSizingCell {
    static let reuse = "UKSuggestionFooterCell"
    private var content: UIView?

    func configure(hasMore: Bool, isLoadingMore: Bool, startNewMix: @escaping () -> Void) {
        content?.removeFromSuperview()
        let view: UIView
        if hasMore {
            let loading = UKLoadingView(accessibilityLabel: "Loading more suggestions")
            loading.alpha = isLoadingMore ? 1 : 0
            loading.accessibilityElementsHidden = !isLoadingMore
            let holder = UIView()
            loading.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(loading)
            NSLayoutConstraint.activate([
                loading.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
                loading.topAnchor.constraint(equalTo: holder.topAnchor, constant: 12),
                loading.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -12),
            ])
            view = holder
        } else {
            let label = UKLabel("You've seen every current suggestion.", style: .subheadline, alignment: .center)
            let button = UKProminentButton(title: "Start New Mix", identifier: "fst.suggestions.start-new-mix", onTap: startNewMix)
            let stack = UIStackView(arrangedSubviews: [label, button])
            stack.axis = .vertical
            stack.spacing = 12
            stack.alignment = .center
            stack.isLayoutMarginsRelativeArrangement = true
            stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 16, leading: 0, bottom: 16, trailing: 0)
            view = stack
        }
        view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(view)
        view.ukPin(to: contentView)
        content = view
    }
}

/// A scroll view that only holds the Suggestions collection view, so VoiceOver and UI tests find
/// the list as a ScrollView (as the SwiftUI page's `ScrollView`); it never scrolls itself.
private final class UKSuggestionsListHolder: UIScrollView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isScrollEnabled = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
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
    UKRivalsPageViewController, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching, UKPageMenuProviding {
    private enum Section: Hashable { case cards, footer }
    private enum Item: Hashable {
        case categories([String])
        case footer
    }

    private enum Mode: Equatable {
        case noProfile, syncing, playerFailed, list
    }

    private let viewModel = SuggestionsViewModel(filter: .defaults())
    private lazy var collection = UKScrollReflowCollectionView(
        frame: .zero, collectionViewLayout: makeLayout()
    )
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>?
    private var gate: UKReloadGate?
    private var inner: UIView?
    private var mode: Mode?
    private var cards: [String: (category: SuggestionCategory, view: UKSuggestionCardView)] = [:]
    private var visibleList: [SuggestionCategory] = []
    private var groupSize = 1
    private var logicalIndices: [String: Int] = [:]
    private var previousVisible: Set<Int> = []
    private var previousDirection: SongsArtworkDirection?
    private var reflowPending = false
    private var lastGridBand: HingeBand?
    private var desiredGroupSize: Int {
        collection.traitCollection.preferredContentSizeCategory.isAccessibilityCategory || ukLayout.widthClass == .regular ? 1 : SuggestionsViewModel.pageSize
    }

    private var renderedCategories: [String: SuggestionCategory] = [:]
    private var renderedInstruments: Set<Instrument> = []
    private var initialBatch: (mix: Int, batch: Int)?
    private var fadeIndexes: [String: Int] = [:]
    private var entered: Set<String> = []
    private var settledGenerations: Set<Int> = []
    private var entranceScopes: [Int: FestivalFadeInScope] = [:]
    private var entranceTasks: [UIView: Task<Void, Never>] = [:]
    private var entranceSettleTasks: [Int: Task<Void, Never>] = [:]
    private var continuationClaims = SuggestionsPaginationPolicy.Claims()
    private var loadedAccountId: String?
    private var toolSignature: [Bool] = []
    private let artworkOwner = UUID()
    private var artworkHandles: [String: ArtworkPrefetchHandle] = [:]
    private var cardWarmTask: Task<Void, Never>?
    private var cardWarmInterruptionTask: Task<Void, Never>?
    private var cardWarmToken: SuggestionCardWarmupPolicy.Token?
    private var presentationGeneration = 0
    private var renderedBatchGeneration: Int?
    private var artworkVisible = false
    private var artworkDirection: SongsArtworkDirection = .forward
    private var lastArtworkOffset: CGFloat?
    #if DEBUG
    private let drivesPerfContinuation =
        ProcessInfo.processInfo.environment["FST_PERF_PROBE_CONTINUATION"] == "1"
    private let perfWarmupInterruption =
        ProcessInfo.processInfo.environment["FST_PERF_SUGGESTIONS_INTERRUPT"]
    private var didPerfInterruptWarmup = false
    #endif
    nonisolated(unsafe) private var artworkObservers: [NSObjectProtocol] = []
    private var handledPublication: Int?

    override var columnInsets: (top: CGFloat, bottom: CGFloat) { (0, 0) }

    /// Creates the page.
    ///
    /// - Parameter context: The context it was created in.
    override init(context: UKContext) {
        super.init(context: context)
        ukSetPageTitle("Suggestions")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var settingsSignature: AnyHashable { UKSettings.visibleInstruments() }

    private var visibleInstruments: Set<Instrument> { UKSettings.visibleInstruments() }
    private var showsFilter: Bool { session.selectedPlayer != nil && session.playerLoadState == .available }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        collection.accessibilityIdentifier = "fst.suggestions.collection"
        observations.observe { [weak self] in
            _ = FestivalSheetCoverage.shared.count
            self?.updateArtworkWindow()
            self?.viewIfLoaded?.setNeedsLayout()
        }
        artworkObservers = UKThumbnailArtworkPolicy.notifications.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateArtworkWindow() }
            }
        }
        observations.observe { [weak self] in self?.refreshState() }
        observations.observe { [weak self] in
            guard let self else { return }
            let revision = self.session.publicationRevision
            guard self.handledPublication != revision else { return }
            self.handledPublication = revision
            self.cancelArtworkWindow()
            guard self.mode == .list else { return }
            self.runTask { [weak self] in
                guard let self else { return }
                await self.viewModel.ensureLoaded(session: self.session)
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentationGeneration &+= 1
        artworkVisible = true
        if groupSize > 1 { refreshVisibleBatch() }
        updateArtworkWindow()
        UKRefreshCommands.shared.register(self) { [weak self] in await self?.refresh() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let band = suggestionsGridBand
        if band != lastGridBand {
            lastGridBand = band
            collection.collectionViewLayout.invalidateLayout()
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
        case let .categories(ids): "categories:\(ids.joined(separator: ","))"
        case .footer: "footer"
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cancelCardWarmup()
        artworkVisible = false
        cancelArtworkWindow()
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
        let visibleItems = collection.indexPathsForVisibleItems.filter { $0.section == 0 }.map(\.item)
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
        let tool = Self.tool(
            title: "Filter", symbol: "line.3.horizontal.decrease.circle", identifier: "fst.suggestions.filter-button"
        ) { [weak self] in self?.presentFilter() }
        tool.item.tintColor = viewModel.filter.isActive() ? BrandUIColors.gold : BrandUIColors.textPrimary
        return [tool]
    }

    private func presentFilter() {
        let sheet = UKSuggestionsFilterViewController(
            applied: viewModel.filter, visibleInstruments: Instrument.allCases.filter(visibleInstruments.contains)
        ) { [weak self] updated in
            guard let self else { return }
            self.viewModel.filter = updated
            if let data = try? updated.encoded() { UserDefaults.standard.set(data, forKey: SuggestionFilterSettings.storageKey) }
        }
        UKSheet.present(sheet, from: self, title: "Filter Suggestions", closeIdentifier: "fst.suggestions.filter.done")
    }

    // MARK: Build

    override func build() {
        mode = nil
        gate = nil
        inner = nil
        viewModel.filter = SuggestionFilterSettings.decodeSaved(UserDefaults.standard.data(forKey: SuggestionFilterSettings.storageKey) ?? Data())
        let accountId = session.selectedPlayer?.accountId
        if loadedAccountId != accountId {
            loadedAccountId = accountId
            viewModel.invalidate()
            resetRenderedMix()
        }
        if accountId != nil {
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
        if session.selectedPlayer == nil {
            next = .noProfile
        } else if session.playerLoadState == .syncing {
            next = .syncing
        } else if case .failed = session.playerLoadState {
            next = .playerFailed
        } else {
            next = .list
        }
        if next != mode {
            if next != .list { cancelArtworkWindow() }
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
            case .playerFailed:
                if case let .failed(issue) = session.playerLoadState {
                    showStatus(issue, title: "Could Not Load Player") { [weak self] in
                        guard let self else { return }
                        Task { await self.session.refreshSelectedPlayer() }
                    }
                }
            case .list:
                installList()
            }
        }
        if mode == .list { updateList() }
        let signature = [showsFilter, viewModel.filter.isActive()]
        if signature != toolSignature {
            toolSignature = signature
            ukPageToolsDidChange()
        }
    }

    // MARK: List

    private func installList() {
        let key = session.selectedPlayer?.accountId
        let gate = UKReloadGate(
            key: key ?? "", isLoading: isFirstPageLoading, spinnerLabel: "Loading Suggestions", spinnerIdentifier: "fst.suggestions.loading"
        )
        gate.onReveal = { [weak self] in self?.view.setNeedsLayout() }
        self.gate = gate
        showFill(gate, edgeToEdge: true)
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.prefetchDataSource = self
        collection.alwaysBounceVertical = true
        collection.translatesAutoresizingMaskIntoConstraints = false
        // The list reads as a ScrollView named `fst.suggestions.list` (the SwiftUI element type); a
        // plain scroll view holds the collection view, which does the scrolling.
        let holder = UKSuggestionsListHolder()
        holder.accessibilityIdentifier = "fst.suggestions.list"
        holder.translatesAutoresizingMaskIntoConstraints = false
        gate.contentView.addSubview(holder)
        holder.ukPin(to: gate.contentView)
        collection.translatesAutoresizingMaskIntoConstraints = true
        collection.frame = holder.bounds
        collection.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(collection)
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
        configureDataSource()
    }

    private var isFirstPageLoading: Bool {
        switch viewModel.loadState {
        case .idle, .loading: viewModel.categories.isEmpty
        case .failed, .loaded: false
        }
    }

    private func refresh() async {
        viewModel.startNewMix()
        resetRenderedMix()
        await viewModel.ensureLoaded(session: session)
    }

    private func updateList() {
        cancelCardWarmup()
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.suggestionListUpdate)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        gate?.update(key: session.selectedPlayer?.accountId ?? "", isLoading: isFirstPageLoading)
        inner?.removeFromSuperview()
        inner = nil
        visibleList = viewModel.visibleCategories(appVisibleInstruments: visibleInstruments)
        var showsCollection = false
        switch viewModel.loadState {
        case .idle, .loading:
            showsCollection = !viewModel.categories.isEmpty
        case let .failed(issue):
            overlay(UKServiceStatusView(issue, title: "Could Not Load Suggestions") { [weak self] in
                guard let self else { return }
                Task { await self.viewModel.ensureLoaded(session: self.session) }
            })
        case .loaded:
            if visibleList.isEmpty {
                let empty = UKEmptyStateView(
                    "No Suggestions", systemImage: "sparkles",
                    subtitle: viewModel.filter.isActive() ? "No suggestions match your filters." : "Play some songs to get personalized suggestions.",
                    identifier: "fst.suggestions.no-results"
                )
                empty.hingeProvider = { [weak self] in self?.ukLayout.splitHinge }
                overlay(empty)
            } else {
                showsCollection = true
            }
        }
        if collection.isHidden == showsCollection {
            collection.isHidden = !showsCollection
            view.setNeedsLayout()
        }
        let generation = viewModel.batchGeneration
        let mix = viewModel.mixGeneration
        let appendedBatch = renderedBatchGeneration != generation
        if initialBatch?.mix != mix, !viewModel.categories.isEmpty {
            initialBatch = (mix, generation)
        }
        guard showsCollection, let dataSource else { cancelArtworkWindow(); return }
        // A prefetched continuation must be painted on its first visible frame, even during a fling.
        let playsEntrance = initialBatch?.batch == generation && !settledGenerations.contains(generation)
        fadeIndexes = FadeStagger.batchIndexes(
            order: visibleList.map(\.id), batch: viewModel.latestBatchIds, settled: !playsEntrance
        )
        if playsEntrance, entranceScopes[generation] == nil {
            beginBatchEntrance(generation: generation, count: fadeIndexes.count)
        }
        let instruments = visibleInstruments
        let instrumentsChanged = renderedInstruments != instruments
        if instrumentsChanged { cards.removeAll() }
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        groupSize = desiredGroupSize
        let first = Array(visibleList.prefix(groupSize))
        let groups = (first.isEmpty ? [] : [first]) + visibleList.dropFirst(first.count).map { [$0] }
        logicalIndices = Dictionary(uniqueKeysWithValues: visibleList.enumerated().map { ($1.id, $0) })
        previousVisible.removeAll()
        let changed: [Item] = groups.compactMap { group in
            let item = Item.categories(group.map(\.id))
            return existing.contains(item) && (instrumentsChanged || group.contains { renderedCategories[$0.id] != $0 }) ? item : nil
        }
        renderedCategories = Dictionary(uniqueKeysWithValues: visibleList.map { ($0.id, $0) })
        renderedInstruments = instruments
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.cards, .footer])
        snapshot.appendItems(groups.map { .categories($0.map(\.id)) }, toSection: .cards)
        snapshot.appendItems([.footer], toSection: .footer)
        if instrumentsChanged || Set(snapshot.itemIdentifiers) != existing {
            collection.ukScrollReflowIntentDidChange()
        }
        snapshot.reconfigureItems(existing.contains(.footer) ? changed + [.footer] : changed)
        dataSource.apply(snapshot, animatingDifferences: false)
        warmAppendedCards(after: existing, appendedBatch: appendedBatch, mix: mix, batch: generation)
        renderedBatchGeneration = generation
        updateArtworkWindow()
    }

    private func overlay(_ view: UIView) {
        guard let host = gate?.contentView else { return }
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        view.ukPin(to: host)
        inner = view
    }

    private func configureDataSource() {
        collection.register(UKSuggestionCell.self, forCellWithReuseIdentifier: UKSuggestionCell.reuse)
        collection.register(UKSuggestionInitialBatchCell.self, forCellWithReuseIdentifier: UKSuggestionInitialBatchCell.reuse)
        collection.register(UKSuggestionFooterCell.self, forCellWithReuseIdentifier: UKSuggestionFooterCell.reuse)
        dataSource = UICollectionViewDiffableDataSource(collectionView: collection) { [weak self] collection, indexPath, item in
            guard let self else { return nil }
            switch item {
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
            case .footer:
                let cell = collection.dequeueReusableCell(withReuseIdentifier: UKSuggestionFooterCell.reuse, for: indexPath) as! UKSuggestionFooterCell
                cell.configure(hasMore: self.viewModel.hasMore, isLoadingMore: self.viewModel.isLoadingMore) { [weak self] in
                    Task { @MainActor in await self?.refresh() }
                }
                return cell
            }
        }
    }

    private func card(for category: SuggestionCategory, defersArtwork: Bool = false) -> UKSuggestionCardView {
        if let cached = cards[category.id], cached.category == category { return cached.view }
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.suggestionCardBuild)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        let card = UKSuggestionCardView(
            category: category, context: context, currentSeason: viewModel.currentSeason, visibleInstruments: visibleInstruments, defersArtwork: defersArtwork
        )
        cards[category.id] = (category, card)
        return card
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
            return []
        })
        let pending = SuggestionCardWarmupPolicy.appended(
            categories: visibleList,
            latestBatchIDs: viewModel.latestBatchIds,
            previousIDs: previousIDs,
            builtIDs: Set(cards.keys),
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
                guard self.cards[category.id]?.category != category,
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

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, _ in
            let grid = sectionIndex == 0 && (self?.ukLayout.widthClass == .regular)
            let columns = grid ? 2 : 1
            let height = NSCollectionLayoutDimension.estimated(320)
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
            section.contentInsets = NSDirectionalEdgeInsets(
                top: sectionIndex == 0 ? 16 : 0, leading: 16, bottom: sectionIndex == 0 ? 20 : 16, trailing: 16
            )
            return section
        }
    }

    private var suggestionsGridBand: HingeBand? {
        guard ukLayout.widthClass == .regular else { return nil }
        let content = collection.safeAreaLayoutGuide.layoutFrame.insetBy(dx: 16, dy: 0)
        return UKHinge.band(
            in: collection, layout: ukLayout, gutter: 20, contentFrame: content
        )
    }

    // MARK: Delegate

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        #if DEBUG
        if indexPath.section == 0 {
            FirstContentProbe.markFirstContent()
        }
        #endif
        enterSuggestion(cell, at: indexPath)
        if groupSize == 1, indexPath.section == 0 { updateArtworkWindow(entering: indexPath.item) }
        else if groupSize > 1 { refreshVisibleBatch() }
    }

    func collectionView(
        _ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath
    ) {
        finishSuggestionEntrance(cell)
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let index = indexPaths.filter { $0.section == 0 }.compactMap { path -> Int? in
            guard case let .categories(ids) = dataSource?.itemIdentifier(for: path), ids.count == 1,
                  let id = ids.first else { return nil }
            return logicalIndices[id]
        }.max()
        guard let index,
              SuggestionsPaginationPolicy.shouldContinue(prefetchedIndex: index, itemCount: visibleList.count)
        else { return }
        requestContinuation()
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collection else {
            super.scrollViewDidScroll(scrollView)
            return
        }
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
            remainingHeight: remaining, viewportHeight: scrollView.bounds.height
        ) else { return }
        requestContinuation()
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
            guard let path = collection.indexPath(for: cell), case let .categories(ids) = dataSource.itemIdentifier(for: path) else { continue }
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
        entranceScopes[generation] = scope
        scope.noteContentOffset(collection.contentOffset.y)
        for cell in collection.visibleCells {
            guard let indexPath = collection.indexPath(for: cell) else { continue }
            enterSuggestion(cell, at: indexPath)
        }
        entranceSettleTasks[generation] = Task { @MainActor [weak self] in
            await FadeStagger.settle(afterRevealing: count) {
                guard let self else { return }
                self.settledGenerations.insert(generation)
                self.entranceScopes.removeValue(forKey: generation)?.close()
                self.entranceSettleTasks[generation] = nil
            }
        }
    }

    /// Fades a card from the first batch once, without replaying on reuse.
    private func enterSuggestion(_ cell: UICollectionViewCell, at indexPath: IndexPath) {
        guard indexPath.section == 0, case let .categories(ids) = dataSource?.itemIdentifier(for: indexPath) else { return }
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
        cancelCardWarmup()
        renderedBatchGeneration = nil
        cancelArtworkWindow()
        lastArtworkOffset = nil
        artworkDirection = .forward
        stopBatchEntrances()
        cards = [:]
        entered = []
        settledGenerations = []
        continuationClaims.reset()
    }

    // MARK: Local pagination

    /// Generates the next category batch once for the current list boundary.
    private func requestContinuation() {
        let token = SuggestionsPaginationPolicy.Token(
            mixGeneration: viewModel.mixGeneration,
            batchGeneration: viewModel.batchGeneration,
            filter: viewModel.filter,
            visibleInstruments: visibleInstruments
        )
        guard continuationClaims.claim(
            token, canContinue: !collection.isHidden && viewModel.hasMore && !viewModel.isLoadingMore
        ) else { return }
        runTask { [weak self] in
            guard let self else { return }
            let current = SuggestionsPaginationPolicy.Token(
                mixGeneration: self.viewModel.mixGeneration,
                batchGeneration: self.viewModel.batchGeneration,
                filter: self.viewModel.filter,
                visibleInstruments: self.visibleInstruments
            )
            guard current == token else { return }
            await self.viewModel.loadMore(expectedMixGeneration: token.mixGeneration)
        }
    }
}
#endif
