#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - All Rivals

/// `/rivals/all`: the full rival list for one scope with a navigation-bar title,
/// sticky Ahead/Behind landmarks, one grouped material card per non-empty
/// direction, and Quick Links when both directions are present.
final class UKAllRivalsViewController:
    UKRivalsPageViewController, UICollectionViewDelegate {
    private struct Row: Hashable {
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

    private let routeScope: RivalScope
    private var dataSource: UICollectionViewDiffableDataSource<
        AllRivalsBucketSection, AllRivalsBucketSection
    >?
    private var fadeObserver: UKAccessibilityObserver?
    private var bucketViews: [AllRivalsBucketSection: UIView] = [:]
    private var bucketGroups: [AllRivalsBucketSection: UKGroupSectionView] = [:]
    private var rowViews: [String: UKRivalRowView] = [:]
    private var renderedRowsByBucket: [AllRivalsBucketSection: [Row]] = [:]
    private var collectionView: UICollectionView { scrollView as! UICollectionView }
    private var syncObserver: UKSyncRefreshObserver?
    private var currentLoadTask: Task<Void, Never>?
    private var loadGeneration = 0
    private var hasRows = false
    private var hasSettledState = false

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - context: The context it was created in.
    ///   - scope: The scope the route carried.
    init(context: UKContext, scope: RivalScope) {
        routeScope = scope
        let collection = UKPinnedFadeCollectionView(
            frame: .zero, collectionViewLayout: Self.makeCollectionLayout()
        )
        super.init(context: context, scrollView: collection)
        configureCollection()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var experimentalRanks: Bool {
        UKSettings.bool(ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue)
    }
    override var settingsSignature: AnyHashable { experimentalRanks }
    private var scope: RivalScope { routeScope.coerced(experimentalRanks: experimentalRanks) }

    private static let sectionTopInset: CGFloat = 12
    private static let bucketReuseIdentifier = "UKAllRivalsBucketCell"

    /// Makes the one-column layout of pinned Ahead/Behind bucket sections.
    private static func makeCollectionLayout(
        sectionCount: @escaping () -> Int = { 0 }
    ) -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { sectionIndex, _ in
            let itemHeight = NSCollectionLayoutDimension.estimated(44)
            let item = NSCollectionLayoutItem(
                layoutSize: .init(
                    widthDimension: .fractionalWidth(1), heightDimension: itemHeight
                )
            )
            let group = NSCollectionLayoutGroup.vertical(
                layoutSize: .init(
                    widthDimension: .fractionalWidth(1), heightDimension: itemHeight
                ),
                subitems: [item]
            )
            let section = NSCollectionLayoutSection(group: group)
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: .init(
                    widthDimension: .fractionalWidth(1), heightDimension: .estimated(32)
                ),
                elementKind: UKPinnedSectionHeaderView.kind, alignment: .top
            )
            UKSongsSectionBar.pin(header)
            section.boundarySupplementaryItems = [header]
            section.supplementariesFollowContentInsets = false
            let total = sectionCount()
            let bottom: CGFloat = sectionIndex + 1 < total ? 24 : BottomChromeSpacing.pageEndGap
            section.contentInsets = NSDirectionalEdgeInsets(
                top: sectionTopInset, leading: 0, bottom: bottom, trailing: 0
            )
            return section
        }
    }

    private func configureCollection() {
        (collectionView as? UKPinnedFadeCollectionView)?.didLayOutRows = { [weak self] in
            self?.updateRowFade()
        }
        fadeObserver = UKAccessibilityObserver { [weak self] in self?.updateRowFade() }
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.ukScrollsOnlyWhenOverflowing()
        collectionView.setCollectionViewLayout(
            Self.makeCollectionLayout(sectionCount: { [weak self] in
                self?.dataSource?.snapshot().numberOfSections ?? 0
            }),
            animated: false
        )
        collectionView.register(
            UKRivalsSectionCell.self, forCellWithReuseIdentifier: Self.bucketReuseIdentifier
        )
        collectionView.register(
            UKPinnedSectionHeaderView.self,
            forSupplementaryViewOfKind: UKPinnedSectionHeaderView.kind,
            withReuseIdentifier: UKPinnedSectionHeaderView.kind
        )
        dataSource = UICollectionViewDiffableDataSource<
            AllRivalsBucketSection, AllRivalsBucketSection
        >(
            collectionView: collectionView
        ) { [weak self] collection, indexPath, bucket in
            guard let self else { return nil }
            let cell = collection.dequeueReusableCell(
                withReuseIdentifier: Self.bucketReuseIdentifier, for: indexPath
            ) as! UKRivalsSectionCell
            if let card = self.bucketViews[bucket] { cell.host(card) }
            return cell
        }
        dataSource?.supplementaryViewProvider = { [weak self] collection, kind, indexPath in
            guard kind == UKPinnedSectionHeaderView.kind,
                  let self,
                  let dataSource = self.dataSource else { return nil }
            let sections = dataSource.snapshot().sectionIdentifiers
            guard sections.indices.contains(indexPath.section) else { return nil }
            let bucket = sections[indexPath.section]
            let header = collection.dequeueReusableSupplementaryView(
                ofKind: kind, withReuseIdentifier: kind, for: indexPath
            ) as! UKPinnedSectionHeaderView
            header.configure(
                title: bucket.title,
                identifier: "fst.all-rivals.section.\(bucket.id)",
                hingeProvider: { [weak self] in self?.ukLayout.splitHinge }
            )
            return header
        }
    }

    override func build() {
        currentLoadTask?.cancel()
        currentLoadTask = nil
        loadGeneration += 1
        bucketViews = [:]
        bucketGroups = [:]
        rowViews = [:]
        renderedRowsByBucket = [:]
        hasRows = false
        hasSettledState = false
        dataSource?.apply(NSDiffableDataSourceSnapshot(), animatingDifferences: false)
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .selectedPlayerScores, .selectedBandScores, .offlineData], view: view) { [weak self] in
            guard let self, self.session.selectedPlayer != nil else { return }
            let instruments = AllRivalsScreen.instruments(for: self.scope)
            guard !instruments.isEmpty else { return }
            self.load(scope: self.scope, instruments: instruments, background: true)
        }
        let scope = scope
        let title = AllRivalsScreen.title(for: scope)
        ukSetPageTitle(
            title,
            mode: .inline,
            titleIcon: AllRivalsScreen.titleInstrument(for: scope),
            titleIdentifier: "fst.all-rivals.title"
        )
        clearQuickLinks()
        guard session.selectedPlayer != nil else {
            showChooseProfile()
            return
        }
        let instruments = AllRivalsScreen.instruments(for: scope)
        guard !instruments.isEmpty else {
            showEmpty(
                "Unknown Category", systemImage: "questionmark.circle",
                subtitle: "This rivals list could not be identified."
            )
            return
        }
        makeQuickLinks(activationOffset: 0)
        load(scope: scope, instruments: instruments)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncObserver?.viewWillAppear()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncObserver?.viewDidAppear()
    }

    private func load(scope: RivalScope, instruments: [Instrument], background: Bool = false) {
        currentLoadTask?.cancel()
        loadGeneration += 1
        let generation = loadGeneration
        if !hasRows && !background { showLoading("Loading rivals") }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let rows = try await Self.rows(
                    session: self.session, scope: scope, instruments: instruments, background: background
                )
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                self.show(rows, scope: scope, background: background)
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch {
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                if background && self.hasSettledState { return }
                self.hasSettledState = true
                self.showStatus(
                    ServiceIssue(error), title: "Rivals Unavailable", scope: nil
                ) { [weak self] in
                    self?.load(scope: scope, instruments: instruments)
                }
            }
        }
        currentLoadTask = task
        tasks = [task]
    }

    /// The scope's rivals, above first.
    private static func rows(
        session: FestivalSession, scope: RivalScope, instruments: [Instrument], background: Bool
    ) async throws -> [Row] {
        func make<Rival: RivalRowDisplayable>(
            _ above: [Rival], _ below: [Rival]
        ) -> [Row] {
            above.map { Row($0, direction: .above) }
                + below.map { Row($0, direction: .below) }
        }
        switch scope {
        case .song where AllRivalsScreen.isCommon(scope):
            var lists: [RivalsListResponse] = []
            var firstError: (any Error)?
            for instrument in instruments {
                do {
                    lists.append(try await session.rivalsList(instrument: instrument))
                } catch is CancellationError {
                    throw CancellationError()
                } catch let error as URLError where error.code == .cancelled {
                    throw CancellationError()
                } catch {
                    if firstError == nil { firstError = error }
                }
            }
            if let firstError, lists.isEmpty || background {
                throw firstError
            }
            let result = RivalCommonRivals.intersect(lists)
            return make(result.above, result.below)
        case .song:
            guard let instrument = instruments.first else { return [] }
            let response = try await session.rivalsList(instrument: instrument)
            return make(response.above, response.below)
        case let .leaderboard(_, rankBy):
            guard let instrument = instruments.first else { return [] }
            let response = try await session.leaderboardRivals(
                instrument: instrument, rankBy: rankBy
            )
            return make(response.above, response.below)
        case let .combo(token, _):
            let response = try await session.rivalsComboList(token: token)
            return make(response.above, response.below)
        }
    }

    private func show(_ rows: [Row], scope: RivalScope, background: Bool) {
        let first = !hasRows
        hasRows = !rows.isEmpty
        hasSettledState = true
        guard !rows.isEmpty else {
            bucketViews = [:]
            bucketGroups = [:]
            rowViews = [:]
            renderedRowsByBucket = [:]
            dataSource?.apply(NSDiffableDataSourceSnapshot(), animatingDifferences: false)
            showEmpty(
                "No Rivals Yet", systemImage: "person.2.slash",
                subtitle: "No rivals have been found for this scope yet."
            )
            return
        }
        if first { showScroll() }
        let context = context
        let buckets = AllRivalsBucket.group(rows, direction: \.direction)
        let activeSections = Set(buckets.map(\.section))
        let activeAccountIds = Set(rows.map(\.accountId))
        for section in bucketViews.keys where !activeSections.contains(section) {
            bucketViews.removeValue(forKey: section)
            bucketGroups.removeValue(forKey: section)
            renderedRowsByBucket.removeValue(forKey: section)
        }
        for accountId in rowViews.keys where !activeAccountIds.contains(accountId) {
            rowViews.removeValue(forKey: accountId)
        }

        clearScrollReflowAnchors()
        for bucket in buckets {
            let previousRows = renderedRowsByBucket[bucket.section]
            let group: UKGroupSectionView
            let card: UIView
            if let existingGroup = bucketGroups[bucket.section], let existingCard = bucketViews[bucket.section] {
                group = existingGroup
                card = existingCard
            } else {
                group = UKGroupSectionView()
                card = group.ukPadded()
                bucketGroups[bucket.section] = group
                bucketViews[bucket.section] = card
            }
            if previousRows != bucket.rows {
                let bucketRowViews = bucket.rows.map { row -> UKRivalRowView in
                    let view: UKRivalRowView
                    if let existing = rowViews[row.accountId] {
                        existing.update(
                            displayName: row.displayName,
                            behindCount: row.behindCount,
                            aheadCount: row.aheadCount,
                            direction: row.direction
                        )
                        view = existing
                    } else {
                        let created = UKRivalRowView(
                            displayName: row.displayName,
                            behindCount: row.behindCount,
                            aheadCount: row.aheadCount,
                            direction: row.direction,
                            identifier: "fst.all-rivals.row.\(row.accountId)"
                        )
                        rowViews[row.accountId] = created
                        view = created
                    }
                    let route = AppRoute.rivalDetail(
                        rivalId: row.accountId, name: row.displayName, scope: scope
                    )
                    view.refreshProfileAccess(row.accountId, session: session)
                    view.onSelect = { [weak self, weak navigator = context.navigator] in
                        guard let self else { return }
                        if self.ukSplitPane == .trailing {
                            navigator?.push(route)
                        } else {
                            navigator?.selectDetail(route)
                        }
                    }
                    return view
                }
                if previousRows?.map(\.accountId) != bucket.rows.map(\.accountId) {
                    group.setRows(bucketRowViews)
                }
                renderedRowsByBucket[bucket.section] = bucket.rows
            }
            registerScrollReflowAnchor(
                "fst.all-rivals.section.\(bucket.id)", view: card
            )
        }

        let currentSections = dataSource?.snapshot().sectionIdentifiers ?? []
        let nextSections = buckets.map(\.section)
        let registerQuickLinks: () -> Void = { [weak self] in
            guard let self else { return }
            self.clearQuickLinks()
            for bucket in buckets {
                guard let card = self.bucketViews[bucket.section] else { continue }
                self.registerQuickLink(bucket.section.quickLink, view: card)
                if first { UKFadeIn.fadeIn(card) }
            }
        }
        if !first, currentSections == nextSections {
            collectionView.collectionViewLayout.invalidateLayout()
            collectionView.layoutIfNeeded()
            updateRowFade()
            registerQuickLinks()
            return
        }

        var snapshot = NSDiffableDataSourceSnapshot<
            AllRivalsBucketSection, AllRivalsBucketSection
        >()
        for bucket in buckets {
            snapshot.appendSections([bucket.section])
            snapshot.appendItems([bucket.section], toSection: bucket.section)
        }
        let motion = InPlaceRefreshMotion.resolve(
            reason: background ? .backgroundSync : .initialLoad,
            hasLoadedContent: !first,
            reduceMotion: UKAccessibility.reduceMotion,
            stillBackground: DebugAnimationOverride.stillBackground,
            keepFades: DebugAnimationOverride.keepFades,
            fadeInEnabled: !UKAccessibility.reduceMotion
        )
        dataSource?.apply(snapshot, animatingDifferences: motion.animatesDifferences) { [weak self] in
            guard let self else { return }
            self.collectionView.layoutIfNeeded()
            self.updateRowFade()
            registerQuickLinks()
        }
    }

    override func quickLinkFrame(
        for section: QuickLinkSection, view: UIView
    ) -> CGRect? {
        guard let bucket = AllRivalsBucketSection.allCases.first(where: { $0.id == section.id }),
              let sectionIndex = dataSource?.snapshot().sectionIdentifiers.firstIndex(
                of: bucket
              ) else {
            return super.quickLinkFrame(for: section, view: view)
        }
        return Self.navigationHeaderFrame(in: collectionView, sectionIndex: sectionIndex)
            ?? super.quickLinkFrame(for: section, view: view)
    }

    /// The unpinned header frame for an actual, currently populated snapshot section.
    private static func navigationHeaderFrame(
        in collectionView: UICollectionView, sectionIndex: Int
    ) -> CGRect? {
        let path = IndexPath(item: 0, section: sectionIndex)
        guard let header = collectionView.layoutAttributesForSupplementaryElement(
            ofKind: UKPinnedSectionHeaderView.kind, at: path
        ), let firstRow = collectionView.layoutAttributesForItem(at: path) else {
            return nil
        }
        let liveHeader = collectionView.supplementaryView(
            forElementKind: UKPinnedSectionHeaderView.kind, at: path
        )
        return SongsScrollChrome.unpinnedHeaderFrame(
            headerFrame: header.frame,
            firstRowFrame: firstRow.frame,
            rowTopInset: sectionTopInset,
            headerHeight: liveHeader?.bounds.height ?? header.size.height
        )
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        super.scrollViewDidScroll(scrollView)
        updateRowFade()
    }

    private func updateRowFade() {
        guard !collectionView.bounds.isEmpty else { return }
        UKPinnedRowFade.update(
            in: collectionView,
            headingKind: UKPinnedSectionHeaderView.kind,
            depthAnchor: .pinnedSection(contentGap: Self.sectionTopInset)
        )
    }
}
#endif
