#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Global search

/// Global search (and the Profiles sheet's search): the UIKit counterpart of
/// ``GlobalSearchTab`` + ``GlobalSearchResults``.
///
/// A scope bar (a segmented control, All first) over song, player and band cards, with
/// one centred hint, spinner or empty state for the other phases. The query lives in the
/// shared ``GlobalSearchModel``, so it survives closing and reopening the tab. The field is
/// the system search bar in the navigation bar (the Search tab: a `UISearchTab` activates it
/// and returns to the previous tab when it is dismissed), or ``UKBottomSearchField`` on the
/// iPhone Duo inner display and in the Profiles sheet on either Duo display
/// (``GlobalSearchFieldPlacement``).
@MainActor
final class UKGlobalSearchViewController:
    UIViewController, UISearchResultsUpdating, UISearchBarDelegate, UICollectionViewDelegate,
    UKScrollReflowSource {
    // MARK: Types

    private enum CardID: Hashable {
        case song(String)
        case player(String)
        case band(String)
    }

    private enum Item: Hashable {
        case title(GlobalSearchScope, first: Bool)
        case failure(GlobalSearchScope)
        case cards([CardID])

        var logicalIDs: [String] {
            switch self {
            case let .title(scope, _): ["title:\(scope.rawValue)"]
            case let .failure(scope): ["failure:\(scope.rawValue)"]
            case let .cards(cards): cards.map { card in
                switch card {
                case let .song(id): "song:\(id)"
                case let .player(id): "player:\(id)"
                case let .band(id): "band:\(id)"
                }
            }
            }
        }
    }

    private enum EntranceID: Hashable {
        case title(GlobalSearchScope)
        case failure(GlobalSearchScope)
        case card(CardID)
    }

    // MARK: Inputs

    private let model: GlobalSearchModel
    private let session: FestivalSession
    private let asTab: Bool
    private let layoutProvider: () -> DeviceLayout
    private let open: (AppRoute) -> Void
    private let dismissSearch: () -> Void

    // MARK: Views

    private let scopeControl = UISegmentedControl()
    private let resultsHost = UIView()
    private lazy var collection = UKScrollReflowCollectionView(
        frame: .zero, collectionViewLayout: Self.makeLayout()
    )
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>?
    private let statusRegion = UILayoutGuide()
    private let hint = UILabel()
    /// The shared spinner-to-content transition (load-transition R3) over ``statusRegion``. Its
    /// content is the hint and empty state; the result list lies over it, is committed when
    /// the gate reveals and enters with its own card stagger.
    private lazy var gate = UKReloadGate(
        key: 0, isLoading: model.isSearching, spinnerLabel: "Searching", spinnerIdentifier: ids("loading")
    )
    /// Holds the current ``UKEmptyStateView`` (`GlobalSearchEmptyStateView`), replaced per query.
    private let emptyState = UIView()
    private let searchController = UISearchController(searchResultsController: nil)
    private var bottomField: UKBottomSearchField?
    /// Fades results out above ``bottomField`` (scroll-edge R1), as Songs' bottom row does.
    private var bottomEdge: UKScrollEdge?
    private var systemScopeConstraints: [NSLayoutConstraint] = []
    private var bottomFieldConstraints: [NSLayoutConstraint] = []
    /// Ends the hint, spinner and empty-state region above the keyboard, and above the system
    /// search field while it floats there (``updateSystemFieldReserve()``).
    private var statusKeyboardLimit: NSLayoutConstraint?

    // MARK: State

    private let observations = UKObservationBag()
    private var searchTask: Task<Void, Never>?
    private var catalogueTask: Task<Void, Never>?
    private var lastCatalogRevision = -1
    private var announceTask: Task<Void, Never>?
    private var ids: GlobalSearchIdentifiers { GlobalSearchIdentifiers(model.targets) }
    private var lastRunKey: GlobalSearchModel.RunKey?
    private var lastConnectivity: SyncConnectivityState?
    private var isSelectedTab = false
    private var needsBottomFieldFocus = false
    private var resultColumns = 1
    private var lastResultHinge: CGRect?
    private var lastRowGutters = NSDirectionalEdgeInsets(
        top: 0, leading: GlobalSearchResultLayout.resultHorizontalInset,
        bottom: 0, trailing: GlobalSearchResultLayout.resultHorizontalInset
    )
    private var lastResultsWidth: CGFloat = 0
    private let entranceScope = FestivalFadeInScope()
    /// A one-line result card at the default text size: sizes the entrance stagger before layout.
    private static let typicalResultHeight: CGFloat = 64
    private var entranceKey: [CardID]?
    private var entranceSlots: [EntranceID: Int] = [:]
    private var appearedItems: Set<EntranceID> = []
    private var entranceSettleTask: Task<Void, Never>?
    private var accessibilityObserver: UKAccessibilityObserver?
    private var diff = UKDiffableRefreshCoordinator<Int, Item, String>()
    private var displayedSongs: [String: Song] = [:]
    private var displayedPlayers: [String: PlayerSearchResult] = [:]
    private var displayedBands: [String: PlayerBandEntry] = [:]
    private var displayedSongIssue: ServiceIssue?
    private var displayedPlayerIssue: ServiceIssue?
    private var displayedBandIssue: ServiceIssue?

    /// Creates a search page.
    ///
    /// - Parameters:
    ///   - model: The search state, kept by the shell while Search is closed.
    ///   - session: The shared session.
    ///   - asTab: The phone Search tab (focuses the field when chosen, returns to the
    ///     previous tab on dismissal) rather than a full-width page.
    ///   - layout: The window layout provider.
    ///   - open: Opens a result on the previous tab.
    ///   - dismiss: The field was dismissed.
    init(
        model: GlobalSearchModel, session: FestivalSession, asTab: Bool, layout: @escaping () -> DeviceLayout,
        open: @escaping (AppRoute) -> Void, dismiss: @escaping () -> Void
    ) {
        self.model = model
        self.session = session
        self.asTab = asTab
        self.layoutProvider = layout
        self.open = open
        self.dismissSearch = dismiss
        super.init(nibName: nil, bundle: nil)
        title = "Search"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        diff.observeSettle(collection)
        view.backgroundColor = .clear
        view.accessibilityIdentifier = ids("surface")
        navigationItem.largeTitleDisplayMode = GlobalSearchTitleStyle.resolve(asTab: asTab) == .inlineLarge ? .inline : .always
        buildScopeBar()
        buildCollection()
        buildStates()
        configureField()
        accessibilityObserver = UKAccessibilityObserver { [weak self] in
            guard let self, UKAccessibility.reduceMotion else { return }
            self.entranceScope.close()
            for case let cell as UKSearchContentCell in self.collection.visibleCells { cell.finishEntrances() }
        }
        observations.observe { [weak self] in self?.render() }
        observations.observe { [weak self] in self?.driveSearch() }
        observations.observe { [weak self] in self?.catalogueMayHaveChanged() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshFieldPlacement()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        focusBottomFieldIfNeeded()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateSystemFieldReserve()
        let width = max(0, statusRegion.layoutFrame.width - 48)
        if hint.preferredMaxLayoutWidth != width { hint.preferredMaxLayoutWidth = width }
        let gutters = resolvedHorizontalGutters()
        systemScopeConstraints[0].constant = gutters.leading
        systemScopeConstraints[1].constant = -gutters.trailing
        bottomField?.contentColumn = ContentColumnInsets(leading: gutters.leading, trailing: gutters.trailing)
        bottomField?.refreshPlacement()
        updateResultsBottomInset()
        let layout = layoutProvider()
        let columnCount = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            ? 1
            : WideColumns.count(layout: layout, width: resultsHost.safeAreaLayoutGuide.layoutFrame.width)
        let hinge = columnCount > 1 ? layout.splitHinge : nil
        let resultsWidth = resultsHost.bounds.width
        let guttersChanged = gutters != lastRowGutters
        let columnsChanged = columnCount != resultColumns || hinge != lastResultHinge
        lastRowGutters = gutters
        if columnsChanged || guttersChanged {
            resultColumns = columnCount
            lastResultHinge = hinge
            lastResultsWidth = resultsWidth
            render(reflowing: true)
        } else if lastResultsWidth == 0 {
            lastResultsWidth = resultsWidth
        } else if resultsWidth > 0, abs(resultsWidth - lastResultsWidth) > 0.5 {
            lastResultsWidth = resultsWidth
            collection.collectionViewLayout.invalidateLayout()
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        view.setNeedsLayout()
    }

    /// Resolves result, scope and status gutters for the search's presentation surface.
    private func resolvedHorizontalGutters() -> NSDirectionalEdgeInsets {
        if navigationController is UKSheetNavigationController {
            return UKFormContentLayout.gutters(in: view, layout: layoutProvider())
        }
        let inset = GlobalSearchResultLayout.resultHorizontalInset
        return NSDirectionalEdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset)
    }

    /// Whether this is the Profiles sheet rather than the Search tab or page.
    private var inSheet: Bool { model.targets == .profiles }

    private var usesBottomField: Bool {
        GlobalSearchFieldPlacement.resolve(pose: layoutProvider().pose, asTab: asTab, inSheet: inSheet) == .bottom
    }

    /// Ends the results the shared page-end gap above the bottom field (R44), or above the
    /// safe area without one.
    private func updateResultsBottomInset() {
        let existing = GlobalSearchResultLayout.cardVerticalInset
        let inset = bottomField?.scrollBottomInset(in: view, existingBottomInset: existing)
            ?? BottomChromeSpacing.trailingScrollInset(existingBottomInset: existing)
        if abs(collection.contentInset.bottom - inset) > 0.5 { collection.contentInset.bottom = inset }
    }

    /// Reserves the system search field while it floats above the keyboard (iPhone, folded
    /// Duo): the keyboard guide stops at the keyboard (load-transition R15).
    ///
    /// UIKit moves the field only after the keyboard animation is laid out, so its height is
    /// reserved from the guide rather than its frame read back, and the region moves once,
    /// with the keyboard. At rest the safe area already excludes the field, and a field above
    /// the region (a navigation bar's) or ``UKBottomSearchField`` needs no reserve.
    private func updateSystemFieldReserve() {
        guard let window = view.window, let statusKeyboardLimit else { return }
        let field = searchController.searchBar.searchTextField
        let regionTop = view.convert(statusRegion.layoutFrame, to: window).minY
        let floats = bottomField == nil && view.ukActiveKeyboardTop != nil
            && field.ukLoadingChromeTop.map { $0 > regionTop } ?? false
        let reserve = floats ? field.bounds.height + 2 * BottomSearchFieldPlacement.rowPadding : 0
        if abs(statusKeyboardLimit.constant + reserve) > 0.01 { statusKeyboardLimit.constant = -reserve }
    }

    /// Marks whether this page's tab is selected (focuses the field when chosen).
    ///
    /// - Parameter selected: The Search tab is showing.
    func setSelected(_ selected: Bool) {
        guard selected != isSelectedTab else { return }
        isSelectedTab = selected
        needsBottomFieldFocus = selected && asTab
        if needsBottomFieldFocus {
            if usesBottomField { focusBottomFieldIfNeeded() } else { searchController.isActive = true }
        }
    }

    private func focusBottomFieldIfNeeded() {
        guard needsBottomFieldFocus, let field = bottomField?.field, field.window?.isKeyWindow == true else { return }
        if field.becomeFirstResponder() { needsBottomFieldFocus = false }
    }

    // MARK: Field

    private func configureField() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.hidesNavigationBarDuringPresentation = false
        searchController.searchBar.delegate = self
        searchController.searchBar.autocapitalizationType = .none
        searchController.searchBar.searchTextField.accessibilityIdentifier = ids.field
        searchController.searchBar.searchTextField.textColor = BrandUIColors.textPrimary
        // The Profiles sheet has its own Close; a second X beside the field is redundant (owner).
        searchController.automaticallyShowsCancelButton = !inSheet
        definesPresentationContext = true
        refreshFieldPlacement()
    }

    /// Switches between the system field and the Duo bottom field when the pose changes.
    func refreshFieldPlacement() {
        guard isViewLoaded else { return }
        if usesBottomField {
            navigationItem.searchController = nil
            if bottomField == nil {
                let field = UKBottomSearchField(
                    prompt: GlobalSearch.prompt(for: model.scope, targets: model.targets),
                    label: model.targets.fieldLabel, identifier: ids.field, clearIdentifier: ids.clear
                )
                field.onChange = { [weak self] in self?.model.query = $0 }
                field.onSubmit = { [weak self] in self?.model.submit() }
                field.onTopChange = { [weak self] _ in self?.updateResultsBottomInset() }
                field.sitsInSheet = inSheet
                field.install(in: self, layout: layoutProvider)
                field.text = model.query
                bottomField = field
                bottomEdge = UKScrollEdge(scrollView: collection, bottomOverlays: field)
                NSLayoutConstraint.deactivate(systemScopeConstraints)
                bottomFieldConstraints = [
                    scopeControl.leadingAnchor.constraint(equalTo: field.leadingAnchor),
                    scopeControl.trailingAnchor.constraint(equalTo: field.trailingAnchor),
                    statusRegion.bottomAnchor.constraint(
                        lessThanOrEqualTo: field.topAnchor, constant: -BottomSearchFieldPlacement.rowPadding
                    ),
                ]
                NSLayoutConstraint.activate(bottomFieldConstraints)
            }
            bottomField?.refreshPlacement()
            focusBottomFieldIfNeeded()
        } else {
            if let bottomField {
                NSLayoutConstraint.deactivate(bottomFieldConstraints)
                bottomFieldConstraints.removeAll()
                bottomEdge = nil
                bottomField.removeFromSuperview()
                self.bottomField = nil
                NSLayoutConstraint.activate(systemScopeConstraints)
            }
            if navigationItem.searchController == nil {
                navigationItem.searchController = searchController
                navigationItem.preferredSearchBarPlacement = .stacked
                navigationItem.hidesSearchBarWhenScrolling = false
            }
        }
        updateResultsBottomInset()
        view.setNeedsLayout()
    }

    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        if model.query != text { model.query = text }
    }

    #if FST_PERF_TOUCH_DRIVER
    /// Seeds the fixed song-only query used by the in-app physical-device perf driver.
    func ukPerfPopulateSongResults() {
        loadViewIfNeeded()
        model.ukPerfPopulateSongSearch()
        scopeControl.selectedSegmentIndex = GlobalSearchScope.allCases.firstIndex(of: .songs) ?? 0
        searchController.searchBar.text = model.query
        bottomField?.text = model.query
    }
    #endif

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        model.submit()
        searchBar.searchTextField.resignFirstResponder()
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        if asTab { dismissSearch() }
    }

    // MARK: Scope bar

    private func buildScopeBar() {
        for (index, scope) in model.targets.scopes.enumerated() {
            scopeControl.insertSegment(withTitle: scope.title, at: index, animated: false)
        }
        scopeControl.selectedSegmentIndex = model.targets.scopes.firstIndex(of: model.scope) ?? 0
        scopeControl.accessibilityLabel = "Search Scope"
        scopeControl.accessibilityIdentifier = ids("scope")
        scopeControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.model.scope = self.model.targets.scopes[self.scopeControl.selectedSegmentIndex]
        }, for: .valueChanged)
        scopeControl.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scopeControl)
        let gutters = resolvedHorizontalGutters()
        systemScopeConstraints = [
            scopeControl.leadingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: gutters.leading
            ),
            scopeControl.trailingAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -gutters.trailing
            ),
        ]
        NSLayoutConstraint.activate(systemScopeConstraints + [
            // Use the surrounding gaps for the larger target without moving the results.
            scopeControl.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 2),
            scopeControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    // MARK: Results

    private static func makeLayout() -> UICollectionViewCompositionalLayout {
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.backgroundColor = .clear
        configuration.showsSeparators = false
        return UICollectionViewCompositionalLayout.list(using: configuration)
    }

    private func buildCollection() {
        resultsHost.translatesAutoresizingMaskIntoConstraints = false
        collection.backgroundColor = .clear
        collection.keyboardDismissMode = .onDrag
        collection.allowsSelection = false
        collection.delegate = self
        collection.contentInset.bottom = BottomChromeSpacing.trailingScrollInset(
            existingBottomInset: GlobalSearchResultLayout.cardVerticalInset
        )
        view.addSubview(resultsHost)
        resultsHost.ukPin(collection)
        ukRegisterScrollReflow(collection, source: self)
        NSLayoutConstraint.activate([
            resultsHost.topAnchor.constraint(equalTo: scopeControl.bottomAnchor, constant: 4),
            resultsHost.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            resultsHost.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            resultsHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let contentCell = UICollectionView.CellRegistration<UKSearchContentCell, Item> { [weak self] cell, _, item in
            guard let self else { return }
            switch item {
            case let .title(scope, first):
                let heading = UKSectionHeaderView(scope.title, identifier: ids("section.\(scope.rawValue)"))
                let headingExtra = GlobalSearchResultLayout.headingHorizontalInset
                    - GlobalSearchResultLayout.resultHorizontalInset
                let gutters = resolvedHorizontalGutters()
                cell.show(heading, insets: UIEdgeInsets(
                    top: GlobalSearchResultLayout.headingTopInset(first: first),
                    left: gutters.leading + headingExtra,
                    bottom: GlobalSearchResultLayout.headingBottomInset,
                    right: gutters.trailing + headingExtra
                ))
                enter(heading, as: .title(scope), in: cell)
            case let .cards(ids):
                let gutters = resolvedHorizontalGutters()
                let resultInsets = Self.resultInsets(for: gutters)
                let rowInsets = resultColumns > 1 ? UIEdgeInsets.zero : resultInsets
                let cards = ids.compactMap { id in
                    makeCardInput(id, rowInsets: rowInsets).map { (id, $0) }
                }
                let contentInsets = resultColumns > 1 ? resultInsets : .zero
                let views = cell.showCards(
                    cards.map(\.1), columns: resultColumns, insets: contentInsets,
                    layout: self.layoutProvider
                )
                for ((id, _), card) in zip(cards, views) {
                    enter(card, as: .card(id), in: cell)
                }
            case let .failure(scope):
                let issue: ServiceIssue? = {
                    switch scope {
                    case .songs: return displayedSongIssue
                    case .players: return displayedPlayerIssue
                    case .bands: return displayedBandIssue
                    case .all: return nil
                    }
                }()
                guard let issue else { return }
                let status = UKServiceStatusInlineView(
                    issue, scope: "\(ids.statusScope).\(scope.rawValue)", showsRetryButton: false,
                    fallbackTitle: GlobalSearch.unavailableTitle(for: scope)
                ) { [weak self] in self?.model.retry() }
                status.accessibilityIdentifier = ids("\(scope.rawValue)-error")
                cell.show(status, insets: Self.resultInsets(for: resolvedHorizontalGutters()))
                enter(status, as: .failure(scope), in: cell)
            }
        }
        dataSource = UICollectionViewDiffableDataSource<Int, Item>(collectionView: collection) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: contentCell, for: indexPath, item: item)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView.isDragging || scrollView.isDecelerating else { return }
        entranceScope.noteContentOffset(scrollView.contentOffset.y)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { diff.scrollInteractionDidSettle() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        diff.scrollInteractionDidSettle()
    }

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        guard let collection = scrollView as? UICollectionView, let dataSource else { return nil }
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom = top + scrollView.bounds.height - scrollView.adjustedContentInset.bottom
            - scrollView.adjustedContentInset.top
        let visible = collection.indexPathsForVisibleItems.compactMap {
            indexPath -> (String, CGRect)? in
            guard let item = dataSource.itemIdentifier(for: indexPath),
                  let frame = collection.layoutAttributesForItem(at: indexPath)?.frame,
                  frame.maxY > top, frame.minY < bottom else { return nil }
            return ("search:\(item)", frame)
        }.sorted { $0.1.minY < $1.1.minY }
        guard let leading = visible.first else { return nil }
        return UKScrollReflowPosition(
            anchor: UKScrollReflowAnchor(identifier: leading.0),
            viewportY: leading.1.minY - top
        )
    }

    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        guard let collection = scrollView as? UICollectionView, let dataSource,
              let item = dataSource.snapshot().itemIdentifiers.first(where: {
                  "search:\($0)" == anchor.identifier
              }),
              let indexPath = dataSource.indexPath(for: item) else { return nil }
        return collection.layoutAttributesForItem(at: indexPath)?.frame
    }

    private func enter(_ content: UIView, as id: EntranceID, in cell: UKSearchContentCell) {
        guard let index = entranceSlots[id], appearedItems.insert(id).inserted else { return }
        cell.enter(content, index: index, scope: entranceScope)
    }

    /// Converts logical gutters to the row components that map onto leading and trailing anchors.
    ///
    /// - Parameter gutters: The search's logical leading and trailing content insets.
    /// - Returns: The vertical result spacing with those logical values in the row API.
    private static func resultInsets(for gutters: NSDirectionalEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(
            top: GlobalSearchResultLayout.cardVerticalInset, left: gutters.leading,
            bottom: GlobalSearchResultLayout.cardVerticalInset, right: gutters.trailing
        )
    }

    /// - Parameters:
    ///   - id: The result to show.
    ///   - rowInsets: Space inside a single-column button but outside its painted card.
    /// - Returns: The reusable result contents, if the model still contains the result.
    private func makeCardInput(
        _ id: CardID, rowInsets: UIEdgeInsets = .zero
    ) -> UKSearchResultCardInput? {
        switch id {
        case let .song(id):
            guard let song = displayedSongs[id] else { return nil }
            let subtitle = GlobalSearchResults.subtitle(for: song)
            return UKSearchResultCardInput(
                content: .song(song, session: session) { [open] in open(.songDetail(song)) },
                rowInsets: rowInsets,
                identifier: ids("result.song"), label: "\(song.title), \(subtitle)"
            )
        case let .player(id):
            guard let player = displayedPlayers[id] else { return nil }
            return UKSearchResultCardInput(
                content: .player(player) { [session, open] in
                    if session.selectedPlayer?.accountId == player.accountId {
                        open(.statistics)
                    } else {
                        open(.player(accountId: player.accountId, displayName: player.displayName))
                    }
                },
                rowInsets: rowInsets,
                identifier: ids.player(player.accountId), label: player.displayName
            )
        case let .band(id):
            guard let band = displayedBands[id] else { return nil }
            return UKSearchResultCardInput(
                content: .band(band, onOpen: open), rowInsets: rowInsets,
                identifier: ids("result.band"), label: PlayerBandRow.spokenLabel(band)
            )
        }
    }

    // MARK: States

    private func buildStates() {
        hint.numberOfLines = 0
        hint.textAlignment = .center
        hint.font = .preferredFont(forTextStyle: .body)
        hint.adjustsFontForContentSizeCategory = true
        hint.textColor = BrandUIColors.textPrimary
        hint.accessibilityIdentifier = ids("hint")
        gate.spinnerHingeProvider = { [weak self] in self?.layoutProvider().splitHinge }
        gate.onReveal = { [weak self] in self?.render(revealing: true) }
        // Under the list, so the gate never takes a card's touches.
        view.insertSubview(gate, belowSubview: resultsHost)
        for state in [hint, emptyState] as [UIView] {
            state.translatesAutoresizingMaskIntoConstraints = false
            gate.contentView.addSubview(state)
        }
        let region = statusRegion
        view.addLayoutGuide(region)
        let safeArea = view.safeAreaLayoutGuide
        let fill = region.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor)
        fill.priority = .defaultHigh
        let keyboardLimit = region.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor)
        statusKeyboardLimit = keyboardLimit
        NSLayoutConstraint.activate([
            region.topAnchor.constraint(equalTo: collection.topAnchor),
            region.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            region.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            region.bottomAnchor.constraint(lessThanOrEqualTo: safeArea.bottomAnchor),
            keyboardLimit,
            fill,
            hint.centerXAnchor.constraint(equalTo: region.centerXAnchor),
            hint.centerYAnchor.constraint(equalTo: region.centerYAnchor),
            hint.leadingAnchor.constraint(greaterThanOrEqualTo: region.leadingAnchor, constant: 24),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: region.trailingAnchor, constant: -24),
            gate.topAnchor.constraint(equalTo: region.topAnchor),
            gate.bottomAnchor.constraint(equalTo: region.bottomAnchor),
            gate.leadingAnchor.constraint(equalTo: region.leadingAnchor),
            gate.trailingAnchor.constraint(equalTo: region.trailingAnchor),
            emptyState.topAnchor.constraint(equalTo: region.topAnchor),
            emptyState.bottomAnchor.constraint(equalTo: region.bottomAnchor),
            emptyState.leadingAnchor.constraint(equalTo: region.leadingAnchor),
            emptyState.trailingAnchor.constraint(equalTo: region.trailingAnchor),
        ])
        emptyState.backgroundColor = .clear
    }

    // MARK: Rendering

    /// Renders the model: the placeholder or empty state, or the result cards, once the gate's
    /// spinner has faded out.
    ///
    /// - Parameters:
    ///   - reflowing: Only the layout changed, so nothing enters again.
    ///   - revealing: The gate is revealing this content after its spinner, so all of it enters.
    private func render(reflowing: Bool = false, revealing: Bool = false) {
        let scope = model.scope
        let query = model.query
        let outcomes = model.outcomes
        let hasQuery = model.hasQuery
        let searching = model.isSearching
        let empty = model.isEmpty
        _ = (model.songs, model.players, model.bands, model.songState, model.playerState, model.bandState)
        scopeControl.selectedSegmentIndex = model.targets.scopes.firstIndex(of: scope) ?? 0
        let prompt = GlobalSearch.prompt(for: scope, targets: model.targets)
        searchController.searchBar.placeholder = prompt
        let fieldLabel = model.targets == .profiles ? prompt : model.targets.fieldLabel
        searchController.searchBar.searchTextField.accessibilityLabel = fieldLabel
        bottomField?.setPrompt(prompt)
        bottomField?.field.accessibilityLabel = fieldLabel
        if searchController.searchBar.text != query, !searchController.searchBar.searchTextField.isFirstResponder {
            searchController.searchBar.text = query
        }
        bottomField?.text = query

        gate.update(key: 0, isLoading: searching)
        let waiting = !gate.showsContent
        let quiet = !revealing && (reflowing || model.lastUpdateWasBackground)
        var showsHint = false
        var showsEmptyState = false
        var items: [Item] = []
        if waiting {
            // The gate fades the outgoing hint or empty state; the next one waits for its reveal.
            showsHint = !hint.isHidden
            showsEmptyState = !emptyState.isHidden
        } else if !hasQuery {
            hint.text = GlobalSearch.enterQueryHint(for: scope, targets: model.targets)
            showsHint = true
        } else if empty, let state = GlobalSearch.emptyState(scope: scope, query: query, targets: model.targets) {
            // The shared empty state (empty-error-states R5/R8), read as one element (#299).
            emptyState.subviews.forEach { $0.removeFromSuperview() }
            let emptyView = UKEmptyStateView(
                state.title, systemImage: "magnifyingglass", subtitle: state.subtitle,
                reading: .combined, identifier: ids("hint")
            )
            emptyView.hingeProvider = { [weak self] in self?.layoutProvider().splitHinge }
            emptyView.translatesAutoresizingMaskIntoConstraints = false
            emptyState.addSubview(emptyView)
            NSLayoutConstraint.activate([
                emptyView.topAnchor.constraint(equalTo: emptyState.topAnchor),
                emptyView.bottomAnchor.constraint(equalTo: emptyState.bottomAnchor),
                emptyView.leadingAnchor.constraint(equalTo: emptyState.leadingAnchor),
                emptyView.trailingAnchor.constraint(equalTo: emptyState.trailingAnchor),
            ])
            showsEmptyState = true
        } else {
            for section in scope.sections(in: model.targets) {
                let shown = GlobalSearch.showsSectionTitle(section, scope: scope, outcomes: outcomes)
                var rows: [Item] = []
                switch section {
                case .songs:
                    switch model.songState {
                    case .failed: rows = [.failure(.songs)]
                    case .ready: rows = cardRows(model.songs.map { .song($0.id) })
                    default: break
                    }
                case .players:
                    switch model.playerState {
                    case .failed: rows = [.failure(.players)]
                    case .ready: rows = cardRows(model.players.map { .player($0.accountId) })
                    default: break
                    }
                case .bands:
                    switch model.bandState {
                    case .failed: rows = [.failure(.bands)]
                    case .ready: rows = cardRows(model.bands.map { .band($0.id) })
                    default: break
                    }
                case .all: break
                }
                guard !rows.isEmpty else { continue }
                if shown { items.append(.title(section, first: items.isEmpty)) }
                items += rows
            }
        }
        let nextSongs = Dictionary(model.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let nextPlayers = Dictionary(model.players.map { ($0.accountId, $0) }, uniquingKeysWith: { first, _ in first })
        let nextBands = Dictionary(model.bands.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let nextSongIssue: ServiceIssue? = {
            if case let .failed(issue) = model.songState { return issue }; return nil
        }()
        let nextPlayerIssue: ServiceIssue? = {
            if case let .failed(issue) = model.playerState { return issue }; return nil
        }()
        let nextBandIssue: ServiceIssue? = {
            if case let .failed(issue) = model.bandState { return issue }; return nil
        }()
        let commitDisplayed: () -> Void = { [weak self] in
            guard let self else { return }
            self.displayedSongs = nextSongs
            self.displayedPlayers = nextPlayers
            self.displayedBands = nextBands
            self.displayedSongIssue = nextSongIssue
            self.displayedPlayerIssue = nextPlayerIssue
            self.displayedBandIssue = nextBandIssue
        }
        updateEntrances(for: items, quiet: quiet, revealing: revealing)
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(items, toSection: 0)
        if let dataSource {
            let old = dataSource.snapshot().itemIdentifiers
            let previous = old.flatMap(\.logicalIDs)
            let next = items.flatMap(\.logicalIDs)
            let captureVisible: () -> [String] = { [weak self] in
                guard let self else { return [] }
                return self.collection.indexPathsForVisibleItems.sorted()
                    .compactMap { dataSource.itemIdentifier(for: $0) }
                    .flatMap(\.logicalIDs)
            }
            let captureFocus: () -> String? = { [weak self] in
                guard let self,
                      let path = UKInPlaceRefresh.focusedIndexPath(in: self.collection),
                      let item = dataSource.itemIdentifier(for: path) else { return nil }
                let ids = item.logicalIDs
                if let cell = self.collection.cellForItem(at: path) as? UKSearchContentCell,
                   let slotIndex = cell.focusedCardIndex(), ids.indices.contains(slotIndex) {
                    return ids[slotIndex]
                }
                return ids.first
            }
            let visible = captureVisible()
            let anchor = visible.first
            let focusedID = captureFocus()
            let changed = items.filter { old.contains($0) }
            diff.apply(snapshot, to: dataSource, collectionView: collection, old: previous, new: next,
                       visible: visible, anchor: anchor, changedItems: changed,
                       reason: quiet ? .backgroundSync : .userIntentChange,
                       anchorY: { [weak self] id in
                guard let self,
                      let item = dataSource.snapshot().itemIdentifiers.first(where: { $0.logicalIDs.contains(id) }),
                      let path = dataSource.indexPath(for: item),
                      let frame = self.collection.layoutAttributesForItem(at: path)?.frame else { return nil }
                return self.collection.convert(frame, to: self.view).minY
            }, focus: focusedID, focusView: { [weak self] id in
                guard let self,
                      let item = dataSource.snapshot().itemIdentifiers.first(where: { $0.logicalIDs.contains(id) }),
                      let path = dataSource.indexPath(for: item) else { return nil }
                if let cell = self.collection.cellForItem(at: path) as? UKSearchContentCell,
                   let slotIndex = item.logicalIDs.firstIndex(of: id),
                   let card = cell.cardView(at: slotIndex) {
                    return card
                }
                return self.collection.cellForItem(at: path)
            }, emptyFallbackView: { [weak self] in
                guard let self else { return nil }
                return self.emptyState.isHidden ? self.view : self.emptyState
            }, captureVisible: captureVisible, captureAnchor: { captureVisible().first },
               captureFocus: captureFocus, willApply: commitDisplayed, onApplied: { [weak self] in
                guard let self else { return }
                self.hint.isHidden = !showsHint
                self.emptyState.isHidden = !showsEmptyState
                self.resultsHost.isHidden = items.isEmpty
            })
        } else {
            commitDisplayed()
            hint.isHidden = !showsHint
            emptyState.isHidden = !showsEmptyState
            resultsHost.isHidden = items.isEmpty
        }
        if waiting {
            scheduleAnnouncement(nil)
        } else if !quiet {
            scheduleAnnouncement(model.resultAnnouncement)
        }
    }

    private func updateEntrances(for items: [Item], quiet: Bool, revealing: Bool) {
        let key = model.songs.map { CardID.song($0.id) }
            + model.players.map { CardID.player($0.accountId) }
            + model.bands.map { CardID.band($0.id) }
        // A reveal follows a spinner that replaced every card, so repeated results enter again too.
        if revealing { entranceKey = nil }
        if !items.isEmpty, entranceKey != key {
            let retained = entranceKey != nil
            entranceKey = key
            if quiet {
                entranceSettleTask?.cancel()
                entranceScope.close()
            } else {
                if retained {
                    appearedItems = appearedItems.filter { id in
                        if case let .card(card) = id { return key.contains(card) }
                        return true
                    }
                } else { appearedItems.removeAll() }
                entranceScope.noteContentOffset(collection.contentOffset.y)
                entranceScope.reset()
                let stagger = FestivalStagger(
                    viewportHeight: collection.bounds.height, itemHeight: Self.typicalResultHeight, columns: resultColumns
                )
                entranceScope.stagger = stagger
                entranceSettleTask?.cancel()
                let count = GlobalSearch.staggerSlotTotal(scope: model.scope, outcomes: model.outcomes, targets: model.targets)
                entranceSettleTask = Task { [weak self] in
                    await FadeStagger.settle(afterRevealing: count, stagger: stagger) { self?.entranceScope.close() }
                }
            }
        }
        entranceSlots = [:]
        var next = 0
        for item in items {
            let ids: [EntranceID] = switch item {
            case let .title(scope, _): [.title(scope)]
            case let .failure(scope): [.failure(scope)]
            case let .cards(cards): cards.map(EntranceID.card)
            }
            for id in ids {
                if quiet { appearedItems.insert(id) }
                entranceSlots[id] = next
                next += 1
            }
        }
    }

    private func cardRows(_ cards: [CardID]) -> [Item] {
        WideColumns.rows(cards, columns: resultColumns).map(Item.cards)
    }

    /// Runs the search for the current query (cancelling the previous run).
    private func driveSearch() {
        let key = model.runKey
        let connectivity = session.dataRouter.connectivity
        guard key != lastRunKey || connectivity != lastConnectivity else { return }
        lastRunKey = key
        lastConnectivity = connectivity
        searchTask?.cancel()
        let model = model
        let session = session
        searchTask = Task { @MainActor in await model.search(session: session) }
    }

    private func catalogueMayHaveChanged() {
        let revision = session.catalogRevision
        guard revision != lastCatalogRevision else { return }
        lastCatalogRevision = revision
        catalogueTask?.cancel()
        let model = model
        let session = session
        catalogueTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await model.refreshSongsAfterCatalogueRevision(session: session)
            guard !Task.isCancelled else { return }
            self.render()
        }
    }

    private func scheduleAnnouncement(_ text: String?) {
        announceTask?.cancel()
        guard let text else { return }
        announceTask = Task { @MainActor in
            try? await Task.sleep(for: GlobalSearchResults.announcementDelay)
            guard !Task.isCancelled else { return }
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }

    deinit {
        MainActor.assumeIsolated {
            searchTask?.cancel()
            catalogueTask?.cancel()
            announceTask?.cancel()
            entranceSettleTask?.cancel()
        }
    }
}

// MARK: - Result cards

/// One result's fresh identity, action and spacing inside a recycled Search slot.
struct UKSearchResultCardInput {
    /// Result-specific contents and navigation.
    enum Content {
        case song(Song, session: FestivalSession, onOpen: () -> Void)
        case player(PlayerSearchResult, onOpen: () -> Void)
        case band(PlayerBandEntry, onOpen: (AppRoute) -> Void)
    }

    let content: Content
    let rowInsets: UIEdgeInsets
    let identifier: String
    let label: String
}

/// A fixed Search-row slot. Its result card is retained only by this collection cell,
/// never by result identity, and is rebound while the hierarchy is compatible.
final class UKSearchResultCardSlot: UIView {
    private var content: UIView?

    /// Shows a song, player or band in this collection-row position.
    ///
    /// - Parameter input: The current result and action.
    /// - Returns: The named action view exposed in the accessibility tree.
    @discardableResult
    func configure(_ input: UKSearchResultCardInput) -> UIView {
        let next: UIView
        switch input.content {
        case let .song(song, session, onOpen):
            let button = content as? UKSearchSongResultButton ?? UKSearchSongResultButton()
            button.configure(
                song: song, session: session, rowInsets: input.rowInsets,
                identifier: input.identifier, label: input.label, onOpen: onOpen
            )
            next = button
        case let .player(player, onOpen):
            let button = content as? UKSearchPlayerResultButton ?? UKSearchPlayerResultButton()
            button.configure(
                player: player, rowInsets: input.rowInsets, identifier: input.identifier,
                label: input.label, onOpen: onOpen
            )
            next = button
        case let .band(band, onOpen):
            let row: UKPlayerBandRowView
            if let current = content as? UKPlayerBandRowView {
                current.update(band, cardInsets: input.rowInsets, onOpen: onOpen)
                row = current
            } else {
                row = UKPlayerBandRowView(
                    entry: band, grouped: false, identifier: input.identifier,
                    cardInsets: input.rowInsets, onOpen: onOpen
                )
            }
            row.accessibilityIdentifier = input.identifier
            next = row
        }
        replace(with: next)
        (next as? UIControl)?.isHighlighted = false
        return next
    }

    /// Cancels offscreen artwork and resets transient press state without releasing the slot.
    func prepareForReuse() {
        (content as? UIControl)?.isHighlighted = false
        (content as? UKSearchSongResultButton)?.prepareForReuse()
    }

    #if DEBUG
    /// The action currently held by this slot, for hosted reuse assertions.
    var debugResultView: UIView? { content }
    #endif

    private func replace(with next: UIView) {
        guard content !== next else { return }
        prepareForReuse()
        content?.removeFromSuperview()
        content = next
        ukPin(next)
    }
}

/// A persistent one- or two-column Search row that binds its stable slots in visual order.
final class UKSearchCardsRow: UIView, UKWidthDependent {
    private let grid = UKProfileColumnGrid(columns: .fixed(1), spacing: WideColumns.spacing)
    private var slots: [UKSearchResultCardSlot] = []
    private var shownSlotCount = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        ukPin(grid)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Rebinds one collection row without changing its card slot objects for the same shape.
    ///
    /// - Parameters:
    ///   - inputs: Results in reading order.
    ///   - columns: One or two cards in the row.
    ///   - layout: Current window layout, including a possible Duo hinge.
    /// - Returns: The named result actions, in reading order.
    @discardableResult
    func configure(
        _ inputs: [UKSearchResultCardInput], columns: Int, layout: @escaping () -> DeviceLayout
    ) -> [UIView] {
        let count = inputs.count
        while slots.count < count {
            slots.append(UKSearchResultCardSlot())
        }
        grid.layoutProvider = layout
        let fixedColumns = max(1, columns)
        if grid.columns != .fixed(fixedColumns) {
            grid.columns = .fixed(fixedColumns)
        }
        let visibleSlots = Array(slots.prefix(count))
        if shownSlotCount != count {
            if count < shownSlotCount { slots[count..<shownSlotCount].forEach { $0.prepareForReuse() } }
            grid.setCells(visibleSlots)
            shownSlotCount = count
        }
        return zip(inputs, visibleSlots).map { input, slot in slot.configure(input) }
    }

    func prepare(width: CGFloat) {
        grid.prepare(width: width)
    }

    /// Cancels every held result's in-flight decoration before the collection cell leaves.
    func prepareForReuse() {
        slots.forEach { $0.prepareForReuse() }
    }

    func focusedSlotIndex() -> Int? {
        guard let focused = UIAccessibility.focusedElement(using: .notificationVoiceOver) as? UIView else { return nil }
        return slots.prefix(shownSlotCount).firstIndex(where: { focused.isDescendant(of: $0) })
    }

    func slotView(at index: Int) -> UIView? {
        guard index >= 0, index < shownSlotCount, index < slots.count else { return nil }
        return slots[index]
    }

    #if DEBUG
    /// Current cards in visual and VoiceOver order, for hosted accessibility assertions.
    var debugResultViews: [UIView] {
        slots.prefix(shownSlotCount).compactMap(\.debugResultView)
    }
    #endif
}

/// Hosts a self-sizing result row without the native list-cell margins.
private final class UKSearchContentCell: UKSelfSizingCell {
    private var hosted: UIView?
    private var cards: UKSearchCardsRow?
    private var insets: UIEdgeInsets = .zero
    private var hostConstraints: [NSLayoutConstraint] = []
    private var entrances: [(UIView, Task<Void, Never>)] = []

    func focusedCardIndex() -> Int? { cards?.focusedSlotIndex() }

    func cardView(at index: Int) -> UIView? { cards?.slotView(at: index) }

    /// Pins the content inside the row's own insets.
    ///
    /// - Parameters:
    ///   - content: The heading or status card.
    ///   - insets: The spacing around that content.
    func show(_ content: UIView, insets: UIEdgeInsets) {
        finishEntrances()
        if hosted !== content {
            (hosted as? UKSearchCardsRow)?.prepareForReuse()
            NSLayoutConstraint.deactivate(hostConstraints)
            hosted?.removeFromSuperview()
            hosted = content
            content.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(content)
            hostConstraints = [
                content.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: insets.left),
                content.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -insets.right),
                content.topAnchor.constraint(equalTo: contentView.topAnchor, constant: insets.top),
                content.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -insets.bottom),
            ]
            NSLayoutConstraint.activate(hostConstraints)
        } else {
            hostConstraints[0].constant = insets.left
            hostConstraints[1].constant = -insets.right
            hostConstraints[2].constant = insets.top
            hostConstraints[3].constant = -insets.bottom
        }
        self.insets = insets
        isAccessibilityElement = false
    }

    /// Rebinds one or two result cards in a cell-owned row.
    ///
    /// - Parameters:
    ///   - inputs: Current results in reading order.
    ///   - columns: The row's one- or two-column shape.
    ///   - insets: Spacing outside the row, used by two-column cards.
    ///   - layout: Current window layout.
    /// - Returns: The fresh named result actions, in reading order.
    func showCards(
        _ inputs: [UKSearchResultCardInput], columns: Int, insets: UIEdgeInsets,
        layout: @escaping () -> DeviceLayout
    ) -> [UIView] {
        let row: UKSearchCardsRow
        if let cards {
            row = cards
        } else {
            row = UKSearchCardsRow()
            cards = row
        }
        let views = row.configure(inputs, columns: columns, layout: layout)
        show(row, insets: insets)
        return views
    }

    /// Gives one card (or heading) its own entrance slot, including in a two-column row.
    func enter(_ content: UIView, index: Int, scope: FestivalFadeInScope) {
        if let task = UKFadeIn.scopedEntrance(content, index: index, scope: scope) {
            entrances.append((content, task))
        }
    }

    /// Stops waiting and restores visibility before reuse or a motion-setting change.
    func finishEntrances() {
        for (view, task) in entrances {
            task.cancel()
            view.layer.removeAllAnimations()
            view.alpha = 1
            view.transform = .identity
        }
        entrances.removeAll()
    }

    override func preferredLayoutAttributesFitting(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        hosted?.ukPrepare(width: max(0, attributes.size.width - insets.left - insets.right))
        if UKFont.isAccessibilitySize(traitCollection) {
            // Wrapping labels learn their wrap width in layout; fitting before that measures a
            // band card a line short and drops its last words.
            contentView.bounds.size.width = attributes.size.width
            contentView.layoutIfNeeded()
        }
        return super.preferredLayoutAttributesFitting(attributes)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        finishEntrances()
        cards?.prepareForReuse()
        NSLayoutConstraint.deactivate(hostConstraints)
        hosted?.removeFromSuperview()
        hosted = nil
    }
}

/// Shared result-button surface with mutable identity and row spacing.
class UKSearchResultButton: UIButton {
    private let card = UKCardView(cornerRadius: UKProfileMetrics.rowCornerRadius)
    private var onOpen: (() -> Void)?
    private var cardConstraints: [NSLayoutConstraint] = []

    /// Creates a button around fixed, decorative contents that a subclass will rebind.
    ///
    /// - Parameters:
    ///   - content: The decorative result contents.
    ///   - insets: Padding inside the card.
    ///   - minimumCardHeight: The minimum height of the painted card in points.
    init(content: UIView, insets: UIEdgeInsets, minimumCardHeight: CGFloat = 0) {
        super.init(frame: .zero)
        card.embed(content, insets: insets)
        card.isUserInteractionEnabled = false
        card.accessibilityElementsHidden = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        cardConstraints = [
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]
        NSLayoutConstraint.activate(cardConstraints)
        if minimumCardHeight > 0 {
            card.heightAnchor.constraint(greaterThanOrEqualToConstant: minimumCardHeight).isActive = true
        }
        addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .primaryActionTriggered)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates the one-button accessibility action and its full-width touch-region insets.
    func apply(
        rowInsets: UIEdgeInsets, identifier: String, label: String, onOpen: @escaping () -> Void
    ) {
        cardConstraints[0].constant = rowInsets.left
        cardConstraints[1].constant = -rowInsets.right
        cardConstraints[2].constant = rowInsets.top
        cardConstraints[3].constant = -rowInsets.bottom
        accessibilityIdentifier = identifier
        accessibilityLabel = label
        self.onOpen = onOpen
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }

    #if DEBUG
    /// The inset material surface, for hosted layout assertions.
    var debugCard: UKCardView { card }
    #endif
}

/// A Search song action that reuses its artwork tile and labels for another song.
final class UKSearchSongResultButton: UKSearchResultButton {
    private let artwork = UKArtworkTileView(size: GlobalSearchResultLayout.artworkSize)
    private let songTitle = UKRowLabel(font: UKFont.font(.headline))
    private let songSubtitle = UKRowLabel(font: UKFont.font(.subheadline))
    private var artworkSession: FestivalSession?

    init() {
        let labels = UIStackView(arrangedSubviews: [songTitle, songSubtitle])
        labels.axis = .vertical
        labels.spacing = 4
        let row = UIStackView(arrangedSubviews: [artwork, labels])
        row.spacing = 12
        row.alignment = .center
        let vertical = GlobalSearchResultLayout.songVerticalPadding
        super.init(
            content: row,
            insets: UIEdgeInsets(top: vertical, left: 12, bottom: vertical, right: 12)
        )
    }

    /// Rebinds a song and its current navigation action.
    func configure(
        song: Song, session: FestivalSession, rowInsets: UIEdgeInsets, identifier: String,
        label: String, onOpen: @escaping () -> Void
    ) {
        songTitle.text = song.title
        songSubtitle.text = GlobalSearchResults.subtitle(for: song)
        artworkSession = session
        artwork.configure(raw: song.albumArt, session: session)
        apply(rowInsets: rowInsets, identifier: identifier, label: label, onOpen: onOpen)
    }

    /// Cancels the previous offscreen artwork while retaining this cell's fixed paint tree.
    func prepareForReuse() {
        guard let artworkSession else { return }
        artwork.configure(raw: nil, session: artworkSession)
        self.artworkSession = nil
    }

    #if DEBUG
    /// The fixed tile retained by the cell, for hosted artwork-size assertions.
    var debugArtworkTile: UKArtworkTileView { artwork }
    /// Whether an artwork load still owns the prior session.
    var debugArtworkHasSession: Bool { artworkSession != nil }
    #endif
}

/// A Search player action that reuses its icon and name label for another player.
final class UKSearchPlayerResultButton: UKSearchResultButton {
    private let nameLabel = UKRowLabel()

    init() {
        let icon = UIImageView(image: UIImage(systemName: "person.crop.circle"))
        icon.tintColor = BrandUIColors.textPrimary
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body)
        icon.adjustsImageSizeForAccessibilityContentSizeCategory = true
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [icon, nameLabel])
        row.alignment = .center
        row.spacing = 8
        super.init(
            content: row,
            insets: UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16),
            minimumCardHeight: GlobalSearchResultLayout.playerCardMinimumHeight
        )
    }

    /// Rebinds a player and its current selected-player routing decision.
    func configure(
        player: PlayerSearchResult, rowInsets: UIEdgeInsets, identifier: String,
        label: String, onOpen: @escaping () -> Void
    ) {
        nameLabel.text = player.displayName
        apply(rowInsets: rowInsets, identifier: identifier, label: label, onOpen: onOpen)
    }
}
#endif
