#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Player bands

/// `/bands/player/:accountId`: a player's Duo/Trio/Quad bands, matching the web client's
/// `PlayerBandsPage` (``PlayerBandsScreen``).
///
/// `GET /api/player/{accountId}/bands?group=&page=&pageSize=` is a pure read. A group or page
/// change fades the bands out, shows the spinner and fades the new list in (web
/// `usePageTransition`); the cards stagger in on first reveal, fade out above the pinned pager
/// and are not drawn beneath it (issue #305).
@MainActor
final class UKPlayerBandsViewController:
    UIViewController, UICollectionViewDelegate, UKPageToolsProviding, UKScrollReflowSource {
    // MARK: Types

    private struct RequestKey: Hashable {
        let accountId: String
        let group: PlayerBandGroup
        let page: Int
    }

    private enum Section { case bands }

    private static let rowGap: CGFloat = 8
    private static let pageSize = 25

    // MARK: Inputs

    private let context: UKContext
    private let accountId: String
    private let displayName: String?

    // MARK: State

    private var group: PlayerBandGroup
    private var page = 1
    private var state: RankLoadState<PlayerBandListPayload> = .loading
    private var staggerSettled = false
    private var entries: [String: PlayerBandEntry] = [:]
    private var loadTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?

    // MARK: Views

    private let picker = UISegmentedControl()
    private let gate: UKReloadGate
    private lazy var chromeGate = UKChromeRevealGate(owner: self)
    private lazy var pager = UKRankingsPagerView(idPrefix: "fst.player-bands", shell: context.shell)
    private lazy var pagerHost = ukChromePadded(
        pager,
        UIEdgeInsets(
            top: Self.rowGap,
            left: 0,
            bottom: BottomChromeSpacing.pagerBottomPadding,
            right: 0
        )
    )
    private lazy var collection = UKScrollReflowCollectionView(
        frame: .zero, collectionViewLayout: makeLayout()
    )
    private var dataSource: UICollectionViewDiffableDataSource<Section, [String]>?
    private var positions: [String: Int] = [:]
    /// The cards' entrance steps, sized to the window at each reveal.
    private var stagger = FestivalStagger.standard
    /// Card height before measurement: the layout's estimate and the entrance stagger's.
    private static let estimatedCardHeight: CGFloat = 80
    private var appliedBatchSize = 1
    private var columns = 1
    private var appliedSplitHinge: CGRect?
    private var pickerTrailingConstraint: NSLayoutConstraint?
    private var bottomEdge: UKScrollEdge?
    private var pagerBottom: NSLayoutConstraint?
    private lazy var rowAnchor: UKBottomRowAnchor? = pagerBottom.map {
        UKBottomRowAnchor(
            bottom: $0,
            slotBottomPadding: BottomChromeSpacing.pagerBottomPadding
        )
    }
    private var layoutObservation: UKObservation?
    private var syncObserver: UKSyncRefreshObserver?

    private var requestKey: RequestKey { RequestKey(accountId: accountId, group: group, page: page) }
    private var batchSize: Int {
        traitCollection.preferredContentSizeCategory.isAccessibilityCategory || traitCollection.horizontalSizeClass == .regular ? 1 : Self.pageSize
    }

    // MARK: Init

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - context: The screen's context.
    ///   - accountId: Player whose bands to list.
    ///   - displayName: Player name for the title.
    ///   - group: Band size the list opens on (the profile's per-group View All).
    init(context: UKContext, accountId: String, displayName: String?, group: PlayerBandGroup) {
        self.context = context
        self.accountId = accountId
        self.displayName = displayName
        self.group = group
        gate = UKReloadGate(
            key: RequestKey(accountId: accountId, group: group, page: 1), isLoading: true, spinnerLabel: "Loading bands"
        )
        super.init(nibName: nil, bundle: nil)
        ukSetPageTitle(displayName.map { "\($0)'s Bands" } ?? "Bands")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        loadTask?.cancel()
        settleTask?.cancel()
    }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        ukInstallAccountItems()
        buildPicker()
        chromeGate.manage(picker)
        buildContent()
        gate.onReveal = { [weak self] in self?.revealChromeIfReady() }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (self: UKPlayerBandsViewController, _) in
            self.updateColumns()
            guard self.batchSize != self.appliedBatchSize, case let .loaded(payload) = self.state else { return }
            self.apply(payload.list.entries, resettingOffset: false)
        }
        pager.onChange = { [weak self] destination in self?.go(to: destination) }
        layoutObservation = UKObservation { [weak self] in
            self?.updatePagerAnchor()
        }
        syncObserver = UKSyncRefreshObserver(session: context.session, domains: [.publication, .selectedPlayerScores, .selectedBandScores, .songs, .offlineData], view: view) { [weak self] in
            guard let self, case .loaded = self.state else {
                if let self, self.state.isOfflineFailure { self.load(background: true); return true }
                return false
            }
            self.load(background: true)
            return true
        }
        load()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncObserver?.viewWillAppear()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePagerAnchor()
        updateColumns()
        updatePickerReserve()
        let inset = pagerHost.isHidden
            ? 0
            : max(0, pagerHost.bounds.height - Self.rowGap - (rowAnchor?.offset ?? 0))
        if collection.contentInset.bottom != inset {
            collection.contentInset.bottom = inset
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updatePagerAnchor()
    }

    // MARK: Build

    private func buildPicker() {
        for (index, group) in PlayerBandGroup.allCases.enumerated() {
            picker.insertSegment(withTitle: group.label, at: index, animated: false)
        }
        picker.selectedSegmentIndex = PlayerBandGroup.allCases.firstIndex(of: group) ?? 0
        picker.accessibilityIdentifier = "fst.player-bands.group-picker"
        picker.accessibilityLabel = "Band Group"
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let next = PlayerBandGroup.allCases[self.picker.selectedSegmentIndex]
            guard next != self.group else { return }
            self.group = next
            self.page = 1
            self.load()
        }, for: .valueChanged)
        view.addSubview(picker)
        let trailing = picker.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12)
        pickerTrailingConstraint = trailing
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            picker.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            trailing,
        ])
    }

    private func buildContent() {
        gate.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(gate)
        pagerHost.scrollTarget = collection
        view.addSubview(pagerHost)
        let pagerBottom = pagerHost.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor
        )
        self.pagerBottom = pagerBottom
        NSLayoutConstraint.activate([
            gate.topAnchor.constraint(equalTo: picker.bottomAnchor, constant: 12),
            gate.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            gate.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            gate.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pagerHost.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            pagerHost.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            pagerBottom,
        ])
        collection.backgroundColor = .clear
        collection.delegate = self
        collection.ukScrollsOnlyWhenOverflowing()
        collection.accessibilityIdentifier = "fst.player-bands.list"
        ukRegisterScrollReflow(collection, source: self)
        let registration = UICollectionView.CellRegistration<UKPlayerBandCell, [String]> { [weak self] cell, _, ids in
            guard let self else { return }
            cell.configure(ids.compactMap { self.entries[$0] }, spacing: Self.rowGap) { [weak self] route in
                self?.context.navigator?.push(route)
            }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collection) { collection, indexPath, id in
            collection.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
        bottomEdge = UKScrollEdge(scrollView: collection, bottomOverlays: pagerHost)
    }

    private func updatePagerAnchor() {
        guard !pagerHost.isHidden else {
            rowAnchor?.reset()
            return
        }
        let layout = context.shell?.layout ?? .standardPhone
        rowAnchor?.update(
            in: view,
            chrome: layout.sectionChrome,
            controlHeight: pager.rowControlHeight
        )
    }

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        guard let collection = scrollView as? UICollectionView, let dataSource else { return nil }
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom = top + scrollView.bounds.height
            - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        let visible = collection.indexPathsForVisibleItems.compactMap {
            indexPath -> (String, CGRect)? in
            guard let ids = dataSource.itemIdentifier(for: indexPath),
                  let first = ids.first,
                  let frame = collection.layoutAttributesForItem(at: indexPath)?.frame,
                  frame.maxY > top, frame.minY < bottom else { return nil }
            return ("band:\(first)", frame)
        }.sorted {
            if abs($0.1.minY - $1.1.minY) < 0.5 {
                return $0.1.minX < $1.1.minX
            }
            return $0.1.minY < $1.1.minY
        }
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
                  $0.first.map { "band:\($0)" } == anchor.identifier
              }),
              let indexPath = dataSource.indexPath(for: item) else { return nil }
        return collection.layoutAttributesForItem(at: indexPath)?.frame
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] _, environment in
            let columns = self?.columns ?? 1
            let group: NSCollectionLayoutGroup
            if columns == 2, self?.appliedBatchSize == 1, let self {
                let width = environment.container.effectiveContentSize.width
                let frame = CGRect(
                    x: UKProfileMetrics.pagePadding, y: 0,
                    width: max(0, width - 2 * UKProfileMetrics.pagePadding),
                    height: environment.container.effectiveContentSize.height
                )
                group = UKHinge.rowGroup(
                    in: self.collection, layout: self.ukLayout, columns: columns,
                    contentFrame: frame, estimatedHeight: Self.estimatedCardHeight
                )
            } else {
                let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1), heightDimension: .estimated(Self.estimatedCardHeight)
                ))
                group = NSCollectionLayoutGroup.vertical(layoutSize: item.layoutSize, subitems: [item])
            }
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = UKPlayerBandsViewController.rowGap
            section.contentInsets = NSDirectionalEdgeInsets(
                top: 4, leading: UKProfileMetrics.pagePadding, bottom: UKPlayerBandsViewController.rowGap, trailing: UKProfileMetrics.pagePadding
            )
            return section
        }
    }

    private func updateColumns() {
        let next = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            ? 1
            : WideColumns.count(layout: ukLayout, size: collection.bounds.size, subPage: ukIsSplitSubPage)
        if next != columns {
            columns = next
            collection.collectionViewLayout.invalidateLayout()
        }
        let hinge = ukLayout.splitHinge
        if hinge != appliedSplitHinge {
            appliedSplitHinge = hinge
            if columns > 1 { collection.refitHorizontalColumns(animated: true) }
        }
    }

    private func updatePickerReserve() {
        let reserve = UKHinge.trailingReserve(
            in: view, layout: ukLayout,
            contentFrame: view.safeAreaLayoutGuide.layoutFrame
        )
        let constant = -12 - reserve
        if abs((pickerTrailingConstraint?.constant ?? constant) - constant) > 0.5 {
            pickerTrailingConstraint?.constant = constant
        }
    }

    // MARK: Load

    private func go(to destination: Int) {
        guard destination != page else { return }
        page = destination
        load()
    }

    /// Load the current page, rejecting late responses from a previous selection.
    private func load(background: Bool = false) {
        loadTask?.cancel()
        let requested = requestKey
        if !background {
            state = .loading
            staggerSettled = false
            settleTask?.cancel()
            render()
        }
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let payload = try await self.context.session.playerBands(
                    accountId: self.accountId, group: requested.group, page: requested.page, pageSize: Self.pageSize
                )
                try Task.checkCancellation()
                guard requested == self.requestKey else { return }
                let corrected = min(max(1, requested.page), payload.list.pageCount(pageSize: Self.pageSize))
                if corrected != requested.page {
                    self.page = corrected
                    self.load()
                    return
                }
                self.state = .loaded(payload)
                self.syncObserver?.flushIfNeeded()
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard requested == self.requestKey else { return }
                if !background { self.state = .failed(ServiceIssue(error)) }
                else if case .loaded = self.state {} else { self.state = .failed(ServiceIssue(error)) }
            }
            self.render()
        }
    }

    // MARK: Render

    private func render() {
        let content = gate.contentView
        content.subviews.forEach { $0.removeFromSuperview() }
        pagerHost.isHidden = true
        switch state {
        case .loading:
            break
        case let .failed(issue):
            let status = UKServiceStatusView(issue, title: "Bands unavailable", retry: { [weak self] in self?.load() }, navigator: context.navigator)
            content.ukPin(status)
        case let .loaded(payload):
            if payload.list.entries.isEmpty {
                let empty = UKEmptyStateView(
                    "No Bands Yet", systemImage: "person.3", subtitle: "No \(group.label.lowercased()) bands were found.",
                    identifier: "fst.player-bands.empty"
                )
                empty.hingeProvider = { [weak self] in self?.ukLayout.splitHinge }
                content.ukPin(empty)
            } else {
                content.ukPin(collection)
                apply(payload.list.entries)
                pager.show(RankingsPagerState(page: page, totalPages: payload.list.pageCount(pageSize: Self.pageSize)))
                pagerHost.isHidden = false
                startSettle(count: payload.list.entries.count)
            }
        }
        gate.update(key: requestKey, isLoading: state.isLoading)
        revealChromeIfReady()
        view.setNeedsLayout()
    }

    var ukPageTools: [UKPageTool] { [] }
    var ukChromeRevealGate: UKChromeRevealGate? { chromeGate }

    private func revealChromeIfReady() {
        if case .loaded = state {
            chromeGate.revealIfReady(gate.showsContent)
        }
    }

    private func apply(_ rows: [PlayerBandEntry], resettingOffset: Bool = true) {
        entries = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = rows.map(\.id)
        positions = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        stagger = FestivalStagger(
            viewportHeight: collection.bounds.height, itemHeight: Self.estimatedCardHeight, columns: columns
        )
        appliedBatchSize = batchSize
        let batches = stride(from: 0, to: ids.count, by: appliedBatchSize).map {
            Array(ids[$0..<min($0 + appliedBatchSize, ids.count)])
        }
        let existing = Set(dataSource?.snapshot().itemIdentifiers ?? [])
        var snapshot = NSDiffableDataSourceSnapshot<Section, [String]>()
        snapshot.appendSections([.bands])
        snapshot.appendItems(batches)
        snapshot.reconfigureItems(batches.filter(existing.contains))
        dataSource?.apply(snapshot, animatingDifferences: false)
        if resettingOffset, !staggerSettled {
            collection.ukScrollReflowIntentDidChange()
            collection.setContentOffset(CGPoint(x: 0, y: -collection.adjustedContentInset.top), animated: false)
        }
    }

    /// The first stagger is over once the last shown card has faded in; cards rebuilt after
    /// that (scrolled away and back) appear without a fade (issue #30).
    private func startSettle(count: Int) {
        settleTask = Task { @MainActor [weak self, stagger] in
            await FadeStagger.settle(afterRevealing: count, stagger: stagger) { self?.staggerSettled = true }
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard !staggerSettled, let cell = cell as? UKPlayerBandCell, let ids = dataSource?.itemIdentifier(for: indexPath) else { return }
        for (id, row) in zip(ids, cell.cards) {
            if let index = positions[id] { UKFadeIn.fadeIn(row, staggerIndex: index, stagger: stagger) }
        }
    }
}

// MARK: - Cell

/// The bounded compact page, or an individual card at large text or regular width.
final class UKPlayerBandCell: UKFittedCardBatchCell<UKPlayerBandRowView> {

    /// Shows a band.
    ///
    /// - Parameters:
    ///   - entry: The band.
    ///   - onOpen: Opens the band's page.
    func configure(entry: PlayerBandEntry, onOpen: @escaping (AppRoute) -> Void) {
        configure([entry], spacing: 0, onOpen: onOpen)
    }

    /// Binds every native card's current members, spoken values and destination before measuring.
    func configure(_ entries: [PlayerBandEntry], spacing: CGFloat, onOpen: @escaping (AppRoute) -> Void) {
        let next = entries.enumerated().map { index, entry in
            if index < cards.count {
                let row = cards[index]
                row.update(entry, onOpen: onOpen)
                return row
            }
            return UKPlayerBandRowView(entry: entry, grouped: false, onOpen: onOpen)
        }
        setCards(next, spacing: spacing, contentChanged: true)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        for row in cards {
            row.layer.removeAllAnimations()
            row.alpha = 1
            row.transform = .identity
        }
    }
}
#endif
