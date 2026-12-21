#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

/// One of the Rivals hub's three page-level landmarks and Quick Links.
enum UKRivalsHubSection: Int, CaseIterable, Hashable {
    case song
    case instrument
    case leaderboard

    /// Heading text in page order.
    var title: String {
        switch self {
        case .song: "Song Rivals"
        case .instrument: "Instrument Rivals"
        case .leaderboard: "Leaderboard Rivals"
        }
    }

    /// The established semantic identifier, shared by Quick Links and the heading.
    var identifier: String {
        switch self {
        case .song: "song-rivals"
        case .instrument: "instrument-rivals"
        case .leaderboard: "leaderboard-rivals"
        }
    }

    /// Quick Links metadata in the hub's page order.
    var quickLink: QuickLinkSection {
        switch self {
        case .song: QuickLinkSection(id: identifier, title: title, icon: .system("music.note"))
        case .instrument: QuickLinkSection(
            id: identifier, title: title, icon: .system("music.note.list")
        )
        case .leaderboard: QuickLinkSection(
            id: identifier, title: title, icon: .system("chart.bar.fill")
        )
        }
    }
}

/// The three independent content groups rendered by the Rivals hub.
struct UKRivalsHubSectionPlan<Element> {
    let song: [Element]
    let instrument: [Element]
    let leaderboard: [Element]

    /// Returns a section's content without changing its semantic order.
    func values(for section: UKRivalsHubSection) -> [Element] {
        switch section {
        case .song: song
        case .instrument: instrument
        case .leaderboard: leaderboard
        }
    }
}

/// One retained card in a native Rivals collection section.
struct UKRivalsHubItem: Hashable, Sendable {
    let section: UKRivalsHubSection
    let index: Int
    let semantic: String

    init(section: UKRivalsHubSection, index: Int, semantic: String? = nil) {
        self.section = section
        self.index = index
        self.semantic = semantic ?? "index:\(index)"
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.section == rhs.section && lhs.semantic == rhs.semantic
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(section)
        hasher.combine(semantic)
    }
}

/// One self-sizing collection item that retains a hub section's card.
final class UKRivalsSectionCell: UKSelfSizingCell, UKPinnedFadeRow {
    private var hosted: UIView?
    private lazy var edgeFade = UKPinnedHeaderEdgeFade(maskedView: contentView)
    private(set) var hiddenInCut = false

    /// Hosts the section's retained card container.
    func host(_ view: UIView) {
        guard hosted !== view || view.superview !== contentView else { return }
        if hosted?.superview === contentView { hosted?.removeFromSuperview() }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            view.topAnchor.constraint(equalTo: contentView.topAnchor),
        ])
        hosted = view
    }

    override func preferredLayoutAttributesFitting(
        _ layoutAttributes: UICollectionViewLayoutAttributes
    ) -> UICollectionViewLayoutAttributes {
        guard let hosted, hosted.superview === contentView,
              layoutAttributes.size.width > 0 else {
            return super.preferredLayoutAttributesFitting(layoutAttributes)
        }
        let width = layoutAttributes.size.width
        hosted.ukPrepare(width: width)
        let attributes = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
        attributes.size.height = UKRivalsCardFitting.height(of: hosted, width: width)
        return attributes
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        edgeFade.layout()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        if hosted?.superview === contentView { hosted?.removeFromSuperview() }
        hosted = nil
        edgeFade.updateRow(top: 0, edge: nil, depth: 0)
        hiddenInCut = false
        accessibilityElementsHidden = false
        isUserInteractionEnabled = true
    }

    /// Fades the complete card and hides it from VoiceOver only while wholly covered.
    func updateFade(frame: CGRect, edge: CGFloat, visibleTop: CGFloat, fadeDepth: CGFloat) {
        edgeFade.updateRow(top: frame.minY, edge: edge, depth: fadeDepth)
        hiddenInCut = PinnedHeaderEdgeFade.hiddenInCut(
            rowTop: frame.minY, rowHeight: frame.height, edge: edge, visibleTop: visibleTop
        )
        accessibilityElementsHidden = hiddenInCut
        isUserInteractionEnabled = !hiddenInCut
    }

    #if DEBUG
    /// Core Animation writes issued by this card's pinned-heading fade.
    var debugSectionFadeLayerWriteCount: Int { edgeFade.debugLayerWriteCount }
    #endif
}

// MARK: - Rivals hub

/// `/rivals`: the selected player's Song Rivals and Leaderboard Rivals hub
/// (``RivalsScreen``). One page-level gate waits for every eligible initial read, then
/// three native sticky section headings lead their hinge-aware card grids. Common Rivals derives
/// from the per-instrument song reads, so no extra service request is needed.
final class UKRivalsViewController:
    UKRivalsPageViewController, UKPageMenuProviding, UICollectionViewDelegate {
    /// A people/rival affordance distinct from the shell's global Search magnifier.
    static let findRivalSymbol = "person.crop.circle.badge.questionmark"

    private struct HubRowSnapshot: Hashable {
        let accountId: String
        let displayName: String?
        let behindCount: Int
        let aheadCount: Int
        let direction: RivalDirection

        init<Rival: RivalRowDisplayable>(_ rival: Rival, direction: RivalDirection) {
            accountId = rival.accountId
            displayName = rival.displayName
            behindCount = rival.behindCount
            aheadCount = rival.aheadCount
            self.direction = direction
        }
    }

    @MainActor
    private final class MountedHubCard {
        let id: String
        let slot: UIView
        private let contentView: UIView
        private let group: UKGroupSectionView
        private var mounted = false
        private var rowViews: [String: UKRivalRowView] = [:]
        private var rowSnapshots: [String: HubRowSnapshot] = [:]
        private var currentRows: [HubRowSnapshot] = []
        private var currentScope: RivalScope?
        private var currentFailure: ServiceIssue?
        private var showingFailure = false
        private var actionKey: String?

        init(id: String, title: String? = nil, header: UIView? = nil) {
            self.id = id
            let group = UKGroupSectionView(title)
            self.group = group
            let padded: UIView
            if let header {
                let stack = UIStackView(arrangedSubviews: [header, group])
                stack.axis = .vertical
                stack.spacing = 8
                padded = stack.ukPadded()
            } else {
                padded = group.ukPadded()
            }
            padded.ukContain(identifier: id)
            contentView = padded
            let slot = UIView()
            slot.translatesAutoresizingMaskIntoConstraints = false
            slot.accessibilityIdentifier = id
            self.slot = slot
        }

        func ensureMounted() {
            guard !mounted else { return }
            mounted = true
            slot.ukPin(contentView)
        }

        @discardableResult
        func updateLoaded(
            rows: [HubRowSnapshot],
            rowScope: RivalScope?,
            viewAllRoute: AppRoute,
            viewAllIdentifier: String,
            viewAllCard: String,
            context: UKContext
        ) -> Bool {
            let nextActionKey = "\(viewAllIdentifier)|\(viewAllCard)|\(viewAllRoute)"
            if !showingFailure && currentRows == rows && currentScope == rowScope && actionKey == nextActionKey {
                return false
            }
            let activeIds = Set(rows.map(\.accountId))
            for accountId in rowViews.keys where !activeIds.contains(accountId) {
                rowViews.removeValue(forKey: accountId)
                rowSnapshots.removeValue(forKey: accountId)
            }
            let orderedViews = rows.map { row -> UKRivalRowView in
                let route = AppRoute.rivalDetail(
                    rivalId: row.accountId, name: row.displayName, scope: rowScope
                )
                if let existing = rowViews[row.accountId] {
                    existing.refreshProfileAccess(row.accountId, session: context.session)
                    if rowSnapshots[row.accountId] != row {
                        existing.update(
                            displayName: row.displayName,
                            behindCount: row.behindCount,
                            aheadCount: row.aheadCount,
                            direction: row.direction
                        )
                    }
                    if rowSnapshots[row.accountId]?.displayName != row.displayName || currentScope != rowScope {
                        existing.bindSelection(to: route, in: context)
                        existing.onSelect = { [weak navigator = context.navigator] in navigator?.selectDetail(route) }
                    }
                    rowSnapshots[row.accountId] = row
                    return existing
                }
                let created = UKRivalRowView(
                    displayName: row.displayName,
                    behindCount: row.behindCount,
                    aheadCount: row.aheadCount,
                    direction: row.direction,
                    identifier: "fst.rivals.row.\(row.accountId)"
                )
                created.bindSelection(to: route, in: context)
                created.refreshProfileAccess(row.accountId, session: context.session)
                created.onSelect = { [weak navigator = context.navigator] in navigator?.selectDetail(route) }
                rowViews[row.accountId] = created
                rowSnapshots[row.accountId] = row
                return created
            }
            let structureChanged = showingFailure || currentRows.map(\.accountId) != rows.map(\.accountId)
            if structureChanged {
                group.setRows(orderedViews)
            }
            if showingFailure || actionKey != nextActionKey {
                group.setAction(UKRivalCards.viewAll(
                    route: viewAllRoute, identifier: viewAllIdentifier, card: viewAllCard, context: context
                ))
            }
            currentRows = rows
            currentScope = rowScope
            currentFailure = nil
            showingFailure = false
            actionKey = nextActionKey
            return true
        }

        @discardableResult
        func updateFailed(
            issue: ServiceIssue, failureScope: String, navigator: (any UKNavigating)?, retry: @escaping () -> Void
        ) -> Bool {
            if showingFailure && currentFailure == issue { return false }
            rowViews.removeAll()
            rowSnapshots.removeAll()
            currentRows = []
            currentScope = nil
            actionKey = nil
            showingFailure = true
            currentFailure = issue
            group.setRows([UKRivalCards.failureRow(issue, scope: failureScope, retry: retry, navigator: navigator)])
            group.setAction(nil)
            return true
        }
    }

    private let model = UKRivalsHubModel()
    private var gate: UKReloadGate?
    private lazy var chromeGate = UKChromeRevealGate(owner: self)
    private var key: UKRivalsHubLoadKey?
    private var loadingObservation: UKObservation?
    private var revealed = false
    private var selectedRankBy: RivalRankMetric
    private var preparing = false
    private var initialSections: [UKRivalsHubSection: [UIView]]?
    private var entrances: [(UIView, Int)] = []
    private var sectionViews: [UKRivalsHubSection: [UIView]] = [:]
    private var mountedCards: [String: MountedHubCard] = [:]
    private var emptySectionViews: [UKRivalsHubSection: UIView] = [:]
    private var rankByControl: UIView?
    private var dataSource: UICollectionViewDiffableDataSource<
        UKRivalsHubSection, UKRivalsHubItem
    >?
    private var fadeObserver: UKAccessibilityObserver?
    private var syncObserver: UKSyncRefreshObserver?
    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration = 0
    private var pendingSyncRefresh = false
    private var deferredRefreshKey: UKRivalsHubLoadKey?
    private var reflowSettleObserver: NSObjectProtocol?
    private var collectionView: UICollectionView { scrollView as! UICollectionView }

    private struct SettingsSnapshot: Hashable {
        let instruments: [Instrument]
        let experimentalRanks: Bool
    }

    override init(context: UKContext) {
        selectedRankBy = PagePreferenceStore().value(PagePreferences.rivalsRankBy)
        let collection = UKPinnedFadeCollectionView(
            frame: .zero, collectionViewLayout: Self.makeCollectionLayout()
        )
        super.init(context: context, scrollView: collection)
        configureCollection()
        ukSetPageTitle("Rivals", role: .root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func makeCollectionLayout(
        layoutProvider: @escaping () -> DeviceLayout = { .standardPhone },
        hingeBand: @escaping (CGFloat) -> HingeBand? = { _ in nil },
        forcesSingleColumn: @escaping () -> Bool = { false }
    ) -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { index, environment in
            let width = environment.container.effectiveContentSize.width
            let traits = environment.traitCollection
            let layout = layoutProvider()
            let columns = traits.preferredContentSizeCategory.isAccessibilityCategory || forcesSingleColumn()
                ? 1
                : WideColumns.count(layout: layout, width: width + WideColumns.rowMargins)
            let height = NSCollectionLayoutDimension.estimated(UKLeaderboardMetrics.minHeight)
            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1), heightDimension: height
            )
            let group: NSCollectionLayoutGroup
            if columns > 1, let band = hingeBand(width) {
                let items = [band.leadingWidth, band.trailingWidth].map {
                    NSCollectionLayoutItem(
                        layoutSize: .init(
                            widthDimension: .absolute($0), heightDimension: height
                        )
                    )
                }
                group = .horizontal(layoutSize: groupSize, subitems: items)
                group.interItemSpacing = .fixed(band.gap)
            } else if columns > 1 {
                let item = NSCollectionLayoutItem(
                    layoutSize: .init(
                        widthDimension: .fractionalWidth(1 / CGFloat(columns)),
                        heightDimension: height
                    )
                )
                group = .horizontal(
                    layoutSize: groupSize, repeatingSubitem: item, count: columns
                )
                group.interItemSpacing = .fixed(WideColumns.spacing)
            } else {
                let item = NSCollectionLayoutItem(
                    layoutSize: .init(
                        widthDimension: .fractionalWidth(1), heightDimension: height
                    )
                )
                group = .vertical(layoutSize: groupSize, subitems: [item])
            }
            let section = NSCollectionLayoutSection(group: group)
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: .init(
                    widthDimension: .fractionalWidth(1),
                    heightDimension: .estimated(32)
                ),
                elementKind: UKPinnedSectionHeaderView.kind, alignment: .top
            )
            UKSongsSectionBar.pin(header)
            section.boundarySupplementaryItems = [header]
            section.supplementariesFollowContentInsets = false
            section.interGroupSpacing = 12
            section.contentInsets = NSDirectionalEdgeInsets(
                top: sectionTopInset,
                leading: 0,
                bottom: index == UKRivalsHubSection.allCases.count - 1 ? BottomChromeSpacing.pageEndGap : 24,
                trailing: 0
            )
            return section
        }
    }

    private static let sectionTopInset: CGFloat = 12

    private func configureCollection() {
        (collectionView as? UKPinnedFadeCollectionView)?.didLayOutRows = { [weak self] in
            self?.updateRowFade()
        }
        fadeObserver = UKAccessibilityObserver { [weak self] in self?.updateRowFade() }
        reflowSettleObserver = collectionView.ukScrollReflowOnSettle { [weak self] in
            self?.flushDeferredInPlaceRefresh()
        }
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.ukScrollsOnlyWhenOverflowing()
        collectionView.setCollectionViewLayout(
            Self.makeCollectionLayout(
                layoutProvider: { [weak self] in self?.ukLayout ?? .standardPhone },
                hingeBand: { [weak self] width in self?.rivalsCardBand(width: width) },
                forcesSingleColumn: { [weak self] in
                    self?.ukIsNarrowedBySplit ?? false
                }
            ),
            animated: false
        )
        var reuse = UKIdentityReusePool<UKRivalsHubSection>(
            identifierPrefix: "UKRivalsSectionCell",
            capacity: UKRivalsHubSection.allCases.count + 1
        )
        let reuseBySection = Dictionary(
            uniqueKeysWithValues: UKRivalsHubSection.allCases.map {
                ($0, reuse.identifier(for: $0))
            }
        )
        for identifier in reuse.allIdentifiers {
            collectionView.register(
                UKRivalsSectionCell.self,
                forCellWithReuseIdentifier: identifier
            )
        }
        collectionView.register(
            UKPinnedSectionHeaderView.self,
            forSupplementaryViewOfKind: UKPinnedSectionHeaderView.kind,
            withReuseIdentifier: UKPinnedSectionHeaderView.kind
        )
        dataSource = UICollectionViewDiffableDataSource<
            UKRivalsHubSection, UKRivalsHubItem
        >(collectionView: collectionView) { [weak self] collection, indexPath, item in
            guard let self else { return nil }
            let cell = collection.dequeueReusableCell(
                withReuseIdentifier: reuseBySection[item.section]!,
                for: indexPath
            ) as! UKRivalsSectionCell
            if let view = sectionViews[item.section]?.enumerated().first(where: {
                ($0.element.accessibilityIdentifier ?? "index:\($0.offset)") == item.semantic
            })?.element {
                cell.host(view)
            }
            return cell
        }
        dataSource?.supplementaryViewProvider = { [weak self] collection, kind, indexPath in
            guard kind == UKPinnedSectionHeaderView.kind,
                  let section = UKRivalsHubSection(rawValue: indexPath.section),
                  let self else { return nil }
            let header = collection.dequeueReusableSupplementaryView(
                ofKind: kind, withReuseIdentifier: kind, for: indexPath
            ) as! UKPinnedSectionHeaderView
            header.configure(
                title: section.title,
                identifier: "fst.rivals.section.\(section.identifier)",
                hingeProvider: { [weak self] in self?.ukLayout.splitHinge }
            )
            return header
        }
    }

    private func rivalsCardBand(width: CGFloat) -> HingeBand? {
        let safe = collectionView.safeAreaLayoutGuide.layoutFrame
        let frame = CGRect(x: safe.minX, y: safe.minY, width: width, height: safe.height)
        return UKHinge.band(
            in: collectionView,
            layout: ukLayout,
            gutter: WideColumns.spacing,
            contentFrame: frame
        )
    }

    override var columnInsets: (top: CGFloat, bottom: CGFloat) { (12, BottomChromeSpacing.pageEndGap) }
    override var columnSpacing: CGFloat { 24 }

    override var settingsSignature: AnyHashable { settingsSnapshot() }
    override var ukChromeRevealGate: UKChromeRevealGate? { chromeGate }

    private func settingsSnapshot() -> SettingsSnapshot {
        SettingsSnapshot(
            instruments: UKRivalsInstruments.visible(),
            experimentalRanks: UKSettings.bool(ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue)
        )
    }

    private var experimentalRanks: Bool { settingsSnapshot().experimentalRanks }
    private var rankBy: RivalRankMetric { selectedRankBy.coerced(experimentalRanks: experimentalRanks) }

    // MARK: Tools

    func populatePageMenu(_ state: inout PageToolMenuState) {
        state.page = PageMenuCommands(findRival: { [weak self] in self?.presentFindRival() })
    }

    override var pageTools: [UKPageTool] {
        var tool = Self.tool(
            title: "Find Rival", symbol: Self.findRivalSymbol,
            identifier: "fst.rivals.findRival"
        ) { [weak self] in self?.presentFindRival() }
        tool.verticalBarPlacement = .bottomRail
        tool.showsTitleInBottomRow = true
        return [tool]
    }

    private func presentFindRival() {
        let sheet = UKFindRivalViewController(context: context.with { $0.surface = .sheet })
        UKSheet.present(
            sheet, from: self, title: "Find Rival",
            closeIdentifier: "fst.rivals.findRival.close"
        )
    }

    // MARK: Build

    override func build() {
        refreshTask?.cancel()
        refreshTask = nil
        refreshGeneration += 1
        pendingSyncRefresh = false
        deferredRefreshKey = nil
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .selectedPlayerScores, .selectedBandScores, .offlineData], view: view) { [weak self] in
            guard let self else { return }
            guard self.revealed else {
                self.pendingSyncRefresh = true
                return
            }
            self.scheduleInPlaceRefresh()
        }
        chromeGate.reset()
        loadingObservation?.cancel()
        loadingObservation = nil
        preparing = false
        initialSections = nil
        entrances.removeAll()
        sectionViews.removeAll()
        mountedCards.removeAll()
        emptySectionViews.removeAll()
        rankByControl = nil
        dataSource?.apply(NSDiffableDataSourceSnapshot(), animatingDifferences: false)
        guard session.selectedPlayer != nil else {
            key = nil
            gate = nil
            revealed = false
            showChooseProfile()
            return
        }
        makeQuickLinks(activationOffset: 0)
        let key = UKRivalsHubLoadKey(
            instruments: UKRivalsInstruments.visible(), rankBy: rankBy, session: session
        )
        self.key = key
        revealed = false
        let initiallyLoading = model.isLoading(for: key)
        let gate = UKReloadGate(
            key: key, isLoading: initiallyLoading,
            spinnerLabel: "Loading Rivals", spinnerIdentifier: "fst.rivals.loading"
        )
        gate.spinnerHingeProvider = { [weak self] in self?.ukLayout.splitHinge }
        gate.onReveal = { [weak self] in self?.revealPage() }
        self.gate = gate
        showFill(gate, edgeToEdge: true)
        scrollView.isHidden = true
        placeScrollView(in: gate.contentView)
        if !initiallyLoading { revealPage() }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.load(key, session: session)
            self?.loadSettled()
        }
        loadingObservation = UKObservation(
            track: { _ = model.isLoading(for: key) },
            apply: { [weak self] in self?.loadSettled() }
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncObserver?.viewWillAppear()
        guard revealed, let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.load(key, session: session)
            self?.loadSettled()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncObserver?.viewDidAppear()
    }

    private func loadSettled() {
        guard let key, let gate else { return }
        let loading = model.isLoading(for: key)
        guard !loading, !revealed, !key.instruments.isEmpty else {
            gate.update(key: key, isLoading: loading)
            return
        }
        guard !preparing, initialSections == nil else { return }
        preparing = true
        runTask { [weak self] in
            let frame = UKOpeningFrame()
            await frame.next()
            guard let self, self.gate === gate, !Task.isCancelled else { return }
            var songs: [MountedHubCard] = []
            var instruments: [MountedHubCard] = []
            var boards: [MountedHubCard] = []
            let batches = cardBatches(for: key)
            for (index, make) in batches.enumerated() {
                if index > 0 {
                    await frame.next()
                    guard self.gate === gate, !Task.isCancelled else { return }
                }
                let batch = make()
                songs += batch.song
                instruments += batch.instrument
                boards += batch.leaderboard
            }
            render(
                key,
                sections: UKRivalsHubSectionPlan(
                    song: songs.map(\.slot),
                    instrument: instruments.map(\.slot),
                    leaderboard: boards.map(\.slot)
                )
            )
            collectionView.layoutIfNeeded()
            let cards = songs + instruments + boards
            for (index, card) in cards.enumerated() {
                if index.isMultiple(of: 2) {
                    await frame.next()
                    guard self.gate === gate, !Task.isCancelled else { return }
                }
                card.ensureMounted()
                if !index.isMultiple(of: 2) { collectionView.layoutIfNeeded() }
                self.registerScrollReflowCard(card.slot)
            }
            remeasureMountedCards(gate: gate, key: key)
        }
    }

    private func remeasureMountedCards(gate: UKReloadGate, key: UKRivalsHubLoadKey) {
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            guard let self else { return }
            self.collectionView.layoutIfNeeded()
            self.updateRowFade()
            self.preparing = false
            gate.update(key: key, isLoading: false)
        }
    }

    private func scheduleInPlaceRefresh() {
        guard revealed, let key else { return }
        pendingSyncRefresh = false
        refreshTask?.cancel()
        refreshGeneration += 1
        let generation = refreshGeneration
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.model.refreshInPlace(key, session: self.session)
            guard !Task.isCancelled, self.revealed, self.key == key, self.refreshGeneration == generation else { return }
            self.applyInPlaceRefresh(for: key)
        }
        refreshTask = task
        tasks.append(task)
    }

    private func revealPage() {
        revealed = true
        chromeGate.revealIfReady(true)
        if let initialSections {
            self.initialSections = nil
            publishSections(initialSections)
            for (view, index) in entrances { UKFadeIn.fadeIn(view, staggerIndex: index) }
            entrances.removeAll()
        } else if let key {
            let batches = cardBatches(for: key).map { $0() }
            let songs = batches.flatMap(\.song)
            let instruments = batches.flatMap(\.instrument)
            let boards = batches.flatMap(\.leaderboard)
            for card in songs + instruments + boards { card.ensureMounted() }
            render(
                key,
                sections: UKRivalsHubSectionPlan(
                    song: songs.map(\.slot),
                    instrument: instruments.map(\.slot),
                    leaderboard: boards.map(\.slot)
                )
            )
        }
        if pendingSyncRefresh {
            scheduleInPlaceRefresh()
        }
    }

    // MARK: Render

    /// Builds or updates Song, per-instrument and Leaderboard cards in Settings order.
    private func cardBatches(for key: UKRivalsHubLoadKey) -> [() -> (
        song: [MountedHubCard], instrument: [MountedHubCard], leaderboard: [MountedHubCard]
    )] {
        guard !key.instruments.isEmpty else { return [] }
        return [{ [self] in
            let common = key.instruments.count >= 2 ? commonCard(key)?.card : nil
            return ([common, comboCard(key)?.card].compactMap { $0 }, [], [])
        }] + key.instruments.map { instrument in
            { [self] in
                ([], [songCard(instrument, detailScope: nil)?.card].compactMap { $0 },
                 [leaderboardCard(instrument, key: key)?.card].compactMap { $0 })
            }
        }
    }

    /// Updates mounted cards in place after a background refresh without rebuilding unchanged views.
    private func applyInPlaceRefresh(for key: UKRivalsHubLoadKey) {
        guard !key.instruments.isEmpty else { return }
        let motionResult = UKInPlaceRefresh.motion(
            for: collectionView,
            isUserInteracting: false,
            reason: .backgroundSync,
            hasLoadedContent: true
        )
        if case .deferred = motionResult {
            deferredRefreshKey = key
            return
        }
        deferredRefreshKey = nil
        var changedIDs: Set<String> = []
        var activeCardIDs: Set<String> = []
        var songCards: [UIView] = []
        if key.instruments.count >= 2, let result = commonCard(key) {
            result.card.ensureMounted()
            activeCardIDs.insert(result.card.id)
            if result.changed { changedIDs.insert(result.card.id) }
            songCards.append(result.card.slot)
        }
        if let result = comboCard(key) {
            result.card.ensureMounted()
            activeCardIDs.insert(result.card.id)
            if result.changed { changedIDs.insert(result.card.id) }
            songCards.append(result.card.slot)
        }
        var instrumentCards: [UIView] = []
        var leaderboardCards: [UIView] = []
        for instrument in key.instruments {
            if let result = songCard(instrument, detailScope: nil) {
                result.card.ensureMounted()
                activeCardIDs.insert(result.card.id)
                if result.changed { changedIDs.insert(result.card.id) }
                instrumentCards.append(result.card.slot)
            }
            if let result = leaderboardCard(instrument, key: key) {
                result.card.ensureMounted()
                activeCardIDs.insert(result.card.id)
                if result.changed { changedIDs.insert(result.card.id) }
                leaderboardCards.append(result.card.slot)
            }
        }
        for id in mountedCards.keys where !activeCardIDs.contains(id) {
            mountedCards.removeValue(forKey: id)
        }
        let nextSections: [UKRivalsHubSection: [UIView]] = [
            .song: retainedSectionViews(for: .song, cards: songCards, emptyMessage: "No song rivals found yet."),
            .instrument: retainedSectionViews(for: .instrument, cards: instrumentCards, emptyMessage: "No instrument rivals found yet."),
            .leaderboard: retainedSectionViews(
                for: .leaderboard,
                cards: leaderboardCards,
                leading: experimentalRanks ? [retainedRankByMenu()] : [],
                emptyMessage: "No leaderboard rivals found yet."
            ),
        ]
        guard let dataSource else { return }
        let oldSnapshot = dataSource.snapshot()
        var nextSnapshot = NSDiffableDataSourceSnapshot<UKRivalsHubSection, UKRivalsHubItem>()
        nextSnapshot.appendSections(UKRivalsHubSection.allCases)
        for section in UKRivalsHubSection.allCases {
            let items = nextSections[section, default: []].enumerated().map { index, view in
                UKRivalsHubItem(section: section, index: index, semantic: view.accessibilityIdentifier ?? "index:\(index)")
            }
            nextSnapshot.appendItems(items, toSection: section)
        }
        let oldItems = oldSnapshot.itemIdentifiers
        let newItems = nextSnapshot.itemIdentifiers
        let structureChanged = oldItems != newItems
        guard structureChanged || !changedIDs.isEmpty else { return }
        let visibleItems = collectionView.indexPathsForVisibleItems.sorted().compactMap {
            dataSource.itemIdentifier(for: $0)
        }
        let oldSet = Set(oldItems)
        let toReconfigure = newItems.filter {
            oldSet.contains($0) && changedIDs.contains($0.semantic)
        }
        let plan = InPlaceDiffPlan(
            old: oldItems, new: newItems, visible: visibleItems,
            anchor: visibleItems.first, reconfigured: Set(toReconfigure)
        )
        let preOffset = collectionView.contentOffset.y
        let preMinOffset = -collectionView.adjustedContentInset.top
        let wasAtTop = preOffset <= preMinOffset + 0.5
        let capturedViewportY: CGFloat? = plan.survivingAnchor.flatMap { anchorItem in
            guard let path = dataSource.indexPath(for: anchorItem),
                  let attrs = collectionView.layoutAttributesForItem(at: path) else { return nil }
            return attrs.frame.minY - preOffset
        }
        sectionViews = nextSections
        if structureChanged {
            clearScrollReflowAnchors()
            clearQuickLinks()
            publishSections(sectionViews)
            for section in UKRivalsHubSection.allCases {
                sectionViews[section, default: []].forEach(registerScrollReflowCard)
            }
        }
        if !toReconfigure.isEmpty {
            nextSnapshot.reconfigureItems(toReconfigure)
        }
        let animate: Bool
        if case .animated = motionResult {
            animate = structureChanged && plan.animatesStructure && !UIAccessibility.isVoiceOverRunning
        } else {
            animate = false
        }
        UKInPlaceRefresh.reconcile {
            if animate {
                dataSource.apply(nextSnapshot, animatingDifferences: true) { [weak self] in
                    self?.collectionView.layoutIfNeeded()
                    self?.updateRowFade()
                }
            } else {
                UIView.performWithoutAnimation {
                    dataSource.apply(nextSnapshot, animatingDifferences: false)
                    collectionView.layoutIfNeeded()
                    if let capturedViewportY, let anchorItem = plan.survivingAnchor,
                       let path = dataSource.indexPath(for: anchorItem),
                       let currentFrameMinY = collectionView.layoutAttributesForItem(at: path)?.frame.minY {
                        let postOffset = collectionView.contentOffset.y
                        let postMinOffset = -collectionView.adjustedContentInset.top
                        let postMaxOffset = max(
                            postMinOffset,
                            collectionView.contentSize.height - collectionView.bounds.height
                                + collectionView.adjustedContentInset.bottom
                        )
                        let currentViewportY = currentFrameMinY - postOffset
                        collectionView.contentOffset.y = plan.clampedTargetOffset(
                            capturedViewportY: capturedViewportY,
                            currentViewportY: currentViewportY,
                            currentOffset: postOffset,
                            minOffset: postMinOffset,
                            maxOffset: postMaxOffset,
                            wasAtTop: wasAtTop
                        )
                    }
                    updateRowFade()
                }
            }
        }
    }

    private func flushDeferredInPlaceRefresh() {
        guard let pending = deferredRefreshKey else { return }
        guard revealed, key == pending else {
            deferredRefreshKey = nil
            return
        }
        applyInPlaceRefresh(for: pending)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { flushDeferredInPlaceRefresh() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        flushDeferredInPlaceRefresh()
    }

    private func retainedSectionViews(
        for section: UKRivalsHubSection,
        cards: [UIView],
        leading: [UIView] = [],
        emptyMessage: String
    ) -> [UIView] {
        var views = leading
        if cards.isEmpty {
            views.append(retainedEmptyView(for: section, message: emptyMessage))
        } else {
            views += cards
        }
        return views
    }

    private func retainedEmptyView(for section: UKRivalsHubSection, message: String) -> UIView {
        if let existing = emptySectionViews[section] { return existing }
        let empty = UKFootnoteLabel(message).ukPadded()
        empty.accessibilityIdentifier = "fst.rivals.empty.\(section.identifier)"
        emptySectionViews[section] = empty
        return empty
    }

    private func retainedRankByMenu() -> UIView {
        if let existing = rankByControl { return existing }
        let control = rankByMenu()
        control.accessibilityIdentifier = "fst.rivals.rankBy.holder"
        rankByControl = control
        return control
    }

    private func render(
        _ key: UKRivalsHubLoadKey,
        sections: UKRivalsHubSectionPlan<UIView>
    ) {
        clearScrollReflowAnchors()
        clearQuickLinks()
        scrollView.isHidden = false
        needsInitialOffset = !revealed
        guard !key.instruments.isEmpty else {
            let note = UKFootnoteLabel(
                "Enable at least one instrument in Settings to see rivals."
            ).ukPadded()
            collectionView.backgroundView = note
            sectionViews.removeAll()
            applySections()
            return
        }

        collectionView.backgroundView = nil
        let song = section(
            hubSection: .song,
            cards: sections.song, fadeIndex: 0,
            emptyMessage: "No song rivals found yet."
        )
        let instrumentIndex = sections.song.count + 1
        let instrument = section(
            hubSection: .instrument,
            cards: sections.instrument, fadeIndex: instrumentIndex,
            emptyMessage: "No instrument rivals found yet."
        )
        let leaderboardIndex = instrumentIndex + sections.instrument.count + 1
        let leaderboard = section(
            hubSection: .leaderboard,
            cards: sections.leaderboard, fadeIndex: leaderboardIndex,
            leading: experimentalRanks ? [retainedRankByMenu()] : [],
            emptyMessage: "No leaderboard rivals found yet."
        )
        sectionViews = [
            .song: song, .instrument: instrument, .leaderboard: leaderboard,
        ]
        applySections()
        if preparing {
            initialSections = sectionViews
        } else {
            publishSections(sectionViews)
        }
        for section in UKRivalsHubSection.allCases {
            sections.values(for: section).forEach(registerScrollReflowCard)
        }
    }

    private func registerScrollReflowCard(_ card: UIView) {
        guard let identifier = card.accessibilityIdentifier else { return }
        registerScrollReflowAnchor(identifier, view: card)
    }

    private func publishSections(_ sections: [UKRivalsHubSection: [UIView]]) {
        for section in UKRivalsHubSection.allCases {
            guard let view = sections[section]?.first else { continue }
            registerQuickLink(section.quickLink, view: view)
        }
    }

    override func quickLinkFrame(
        for section: QuickLinkSection, view: UIView
    ) -> CGRect? {
        guard let hubSection = UKRivalsHubSection.allCases.first(where: {
            $0.identifier == section.id
        }) else {
            return super.quickLinkFrame(for: section, view: view)
        }
        return Self.navigationHeaderFrame(in: collectionView, for: hubSection)
            ?? super.quickLinkFrame(for: section, view: view)
    }

    /// The unpinned frame for a retained section, including sections whose item is offscreen.
    static func navigationHeaderFrame(
        in collectionView: UICollectionView,
        for section: UKRivalsHubSection
    ) -> CGRect? {
        let path = IndexPath(item: 0, section: section.rawValue)
        guard let header = collectionView.layoutAttributesForSupplementaryElement(
            ofKind: UKPinnedSectionHeaderView.kind, at: path
        ), let firstRow = collectionView.layoutAttributesForItem(at: path) else {
            return nil
        }
        let liveHeader = collectionView.supplementaryView(
            forElementKind: UKPinnedSectionHeaderView.kind, at: path
        )
        let height = liveHeader.map { $0.bounds.height } ?? header.size.height
        return SongsScrollChrome.unpinnedHeaderFrame(
            headerFrame: header.frame,
            firstRowFrame: firstRow.frame,
            rowTopInset: sectionTopInset,
            headerHeight: height
        )
    }

    private func enter(_ view: UIView, at index: Int) {
        if preparing { entrances.append((view, index)) }
        else if !revealed { UKFadeIn.fadeIn(view, staggerIndex: index) }
    }

    private func section(
        hubSection: UKRivalsHubSection,
        cards: [UIView],
        fadeIndex: Int,
        leading: [UIView] = [],
        emptyMessage: String
    ) -> [UIView] {
        var views: [UIView] = []
        for (offset, control) in leading.enumerated() {
            enter(control, at: fadeIndex + 1 + offset)
            views.append(control)
        }
        let contentIndex = fadeIndex + 1 + leading.count
        if cards.isEmpty {
            let empty = retainedEmptyView(for: hubSection, message: emptyMessage)
            enter(empty, at: contentIndex)
            views.append(empty)
        } else {
            for (offset, card) in cards.enumerated() {
                enter(card, at: contentIndex + offset)
            }
            views += cards
        }
        return views
    }

    private func applySections() {
        guard let dataSource else { return }
        let old = dataSource.snapshot().itemIdentifiers
        var snapshot = NSDiffableDataSourceSnapshot<
            UKRivalsHubSection, UKRivalsHubItem
        >()
        if !sectionViews.isEmpty {
            snapshot.appendSections(UKRivalsHubSection.allCases)
            for section in UKRivalsHubSection.allCases {
                let items = sectionViews[section, default: []].enumerated().map { index, view in
                    UKRivalsHubItem(section: section, index: index, semantic: view.accessibilityIdentifier ?? "index:\(index)")
                }
                snapshot.appendItems(items, toSection: section)
            }
            snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { old.contains($0) })
        }
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            self?.collectionView.layoutIfNeeded()
            self?.updateRowFade()
        }
    }

    private func updateRowFade() {
        guard !collectionView.bounds.isEmpty else { return }
        UKPinnedRowFade.update(
            in: collectionView,
            headingKind: UKPinnedSectionHeaderView.kind,
            depthAnchor: .pinnedSection(contentGap: Self.sectionTopInset)
        )
    }

    // MARK: Cards

    private func card(id: String, title: String? = nil, makeHeader: (() -> UIView)? = nil) -> MountedHubCard {
        if let existing = mountedCards[id] { return existing }
        let created = MountedHubCard(id: id, title: title, header: makeHeader?())
        mountedCards[id] = created
        return created
    }

    private func commonCard(
        _ key: UKRivalsHubLoadKey
    ) -> (card: MountedHubCard, changed: Bool)? {
        let state = model.commonState(for: key) ?? .loading
        let scope = RivalScope.song(instruments: key.instruments.map(\.rawValue))
        let id = "fst.rivals.song-card.common"
        switch state {
        case .loading:
            return nil
        case let .failed(issue):
            let card = card(id: id, title: "Common Rivals")
            let changed = card.updateFailed(issue: issue, failureScope: "rivals.common", navigator: context.navigator) { [weak self] in
                self?.retryCommon()
            }
            return (card, changed)
        case let .loaded(result) where result.above.isEmpty && result.below.isEmpty:
            return nil
        case let .loaded(result):
            let rows = UKRivalCards.preview(above: result.above, below: result.below).map {
                HubRowSnapshot($0.rival, direction: $0.direction)
            }
            let card = card(id: id, title: "Common Rivals")
            let changed = card.updateLoaded(
                rows: rows,
                rowScope: scope,
                viewAllRoute: .allRivals(scope: scope),
                viewAllIdentifier: "fst.rivals.common.view-all",
                viewAllCard: "Common Rivals",
                context: context
            )
            return (card, changed)
        }
    }

    private func comboCard(_ key: UKRivalsHubLoadKey) -> (card: MountedHubCard, changed: Bool)? {
        guard let comboScope = RivalCombo.deriveScope(visible: key.instruments) else { return nil }
        let state = model.combo ?? .loading
        let scope = RivalScope.combo(
            token: comboScope.token, instruments: comboScope.instruments.map(\.rawValue)
        )
        let title = "\(comboScope.label) Rivals"
        let id = "fst.rivals.song-card.combo"
        switch state {
        case .loading:
            return nil
        case let .failed(issue):
            let card = card(id: id, title: title)
            let changed = card.updateFailed(issue: issue, failureScope: "rivals.combo.\(comboScope.token)", navigator: context.navigator) { [weak self] in
                self?.retryCombo()
            }
            return (card, changed)
        case let .loaded(response) where response.isEmpty:
            return nil
        case let .loaded(response):
            let rows = UKRivalCards.preview(above: response.above, below: response.below).map {
                HubRowSnapshot($0.rival, direction: $0.direction)
            }
            let card = card(id: id, title: title)
            let changed = card.updateLoaded(
                rows: rows,
                rowScope: scope,
                viewAllRoute: .allRivals(scope: scope),
                viewAllIdentifier: "fst.rivals.combo.view-all",
                viewAllCard: title,
                context: context
            )
            return (card, changed)
        }
    }

    private func songCard(_ instrument: Instrument, detailScope: RivalScope?) -> (card: MountedHubCard, changed: Bool)? {
        let state = model.songs[instrument] ?? .loading
        let ownScope = RivalScope.song(instruments: [instrument.rawValue])
        let title = "\(instrument.label) Rivals"
        let id = "fst.rivals.song-card.\(instrument.rawValue)"
        switch state {
        case .loading:
            return nil
        case let .failed(issue):
            let card = card(id: id) { UKInstrumentSectionHeaderView(scope: .instrument(instrument), title: title) }
            let changed = card.updateFailed(issue: issue, failureScope: "rivals.song.\(instrument.rawValue)", navigator: context.navigator) { [weak self] in
                self?.retrySong(instrument)
            }
            return (card, changed)
        case let .loaded(response) where response.isEmpty:
            return nil
        case let .loaded(response):
            let rows = UKRivalCards.preview(above: response.above, below: response.below).map {
                HubRowSnapshot($0.rival, direction: $0.direction)
            }
            let card = card(id: id) { UKInstrumentSectionHeaderView(scope: .instrument(instrument), title: title) }
            let changed = card.updateLoaded(
                rows: rows,
                rowScope: detailScope ?? ownScope,
                viewAllRoute: .allRivals(scope: ownScope),
                viewAllIdentifier: "fst.rivals.song.\(instrument.rawValue).view-all",
                viewAllCard: title,
                context: context
            )
            return (card, changed)
        }
    }

    private func leaderboardCard(_ instrument: Instrument, key: UKRivalsHubLoadKey) -> (card: MountedHubCard, changed: Bool)? {
        let title = "\(instrument.label) Rivals"
        let scope = RivalScope.leaderboard(instrument: instrument.rawValue, rankBy: key.rankBy)
        let state = model.leaderboards[instrument] ?? .loading
        let id = "fst.rivals.leaderboard-card.\(instrument.rawValue)"
        switch state {
        case .loading:
            return nil
        case let .failed(issue):
            let card = card(id: id) { UKInstrumentSectionHeaderView(scope: .instrument(instrument), title: title) }
            let changed = card.updateFailed(issue: issue, failureScope: "rivals.leaderboard.\(instrument.rawValue)", navigator: context.navigator) { [weak self] in
                self?.retryLeaderboard(instrument)
            }
            return (card, changed)
        case let .loaded(response) where response.isEmpty:
            return nil
        case let .loaded(response):
            let rows = UKRivalCards.preview(above: response.above, below: response.below).map {
                HubRowSnapshot($0.rival, direction: $0.direction)
            }
            let card = card(id: id) { UKInstrumentSectionHeaderView(scope: .instrument(instrument), title: title) }
            let changed = card.updateLoaded(
                rows: rows,
                rowScope: scope,
                viewAllRoute: .allRivals(scope: scope),
                viewAllIdentifier: "fst.rivals.leaderboard.\(instrument.rawValue).view-all",
                viewAllCard: title,
                context: context
            )
            return (card, changed)
        }
    }

    // MARK: Retry

    private func retryCommon() {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retryCommon(key, session: session)
            guard let self, !Task.isCancelled, self.key == key else { return }
            if self.revealed { self.applyInPlaceRefresh(for: key) } else { self.loadSettled() }
        }
    }

    private func retrySong(_ instrument: Instrument) {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retrySong(instrument, key: key, session: session)
            guard let self, !Task.isCancelled, self.key == key else { return }
            if self.revealed { self.applyInPlaceRefresh(for: key) } else { self.loadSettled() }
        }
    }

    private func retryCombo() {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retryCombo(key, session: session)
            guard let self, !Task.isCancelled, self.key == key else { return }
            if self.revealed { self.applyInPlaceRefresh(for: key) } else { self.loadSettled() }
        }
    }

    private func retryLeaderboard(_ instrument: Instrument) {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retryLeaderboard(instrument, key: key, session: session)
            guard let self, !Task.isCancelled, self.key == key else { return }
            if self.revealed { self.applyInPlaceRefresh(for: key) } else { self.loadSettled() }
        }
    }

    // MARK: Rank By

    /// The Leaderboard Rivals section's Rank By menu, shown only with experimental ranks.
    private func rankByMenu() -> UIView {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "arrow.up.arrow.down")
        configuration.imagePadding = 6
        configuration.baseForegroundColor = BrandUIColors.textPrimary
        configuration.title = rankBy.label
        configuration.titleTextAttributesTransformer = UKFont.titleTransformer(.footnote, weight: .semibold)
        let button = UIButton(configuration: configuration)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.menu = UIMenu(children: RivalRankMetric.enabled(
            experimentalRanks: experimentalRanks
        ).map { metric in
            UIAction(title: metric.label, state: metric == rankBy ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.selectedRankBy = metric
                PagePreferenceStore().set(PagePreferences.rivalsRankBy, metric)
                self.reloadPage()
            }
        })
        button.showsMenuAsPrimaryAction = true
        button.accessibilityIdentifier = "fst.rivals.rankBy"
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        let holder = UIView()
        holder.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(button)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            button.topAnchor.constraint(equalTo: holder.topAnchor),
            button.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            button.leadingAnchor.constraint(greaterThanOrEqualTo: holder.leadingAnchor),
        ])
        return holder.ukPadded()
    }
}
#endif
