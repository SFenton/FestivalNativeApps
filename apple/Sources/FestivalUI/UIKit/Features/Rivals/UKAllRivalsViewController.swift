#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - All Rivals

/// `/rivals/all`: the full rival list for one scope with sticky Ahead/Behind
/// landmarks, one grouped material card per non-empty direction, and Quick Links
/// when both directions are present.
final class UKAllRivalsViewController:
    UKRivalsPageViewController, UICollectionViewDelegate {
    private enum Section: Hashable {
        case hero
        case bucket(AllRivalsBucketSection)
    }

    private enum Item: Hashable {
        case hero
        case bucket(AllRivalsBucketSection)
    }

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
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>?
    private var fadeObserver: UKAccessibilityObserver?
    private var heroView: UIView?
    private var bucketViews: [AllRivalsBucketSection: UIView] = [:]
    private var collectionView: UICollectionView { scrollView as! UICollectionView }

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
    private static let heroReuseIdentifier = "UKAllRivalsHeroCell"
    private static let bucketReuseIdentifier = "UKAllRivalsBucketCell"

    /// Makes the one-column layout: a headerless hero followed by pinned bucket sections.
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
            if sectionIndex == 0 {
                section.boundarySupplementaryItems = []
                section.contentInsets = NSDirectionalEdgeInsets(
                    top: 12, leading: 0, bottom: 12, trailing: 0
                )
            } else {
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
                let bottom: CGFloat = sectionIndex + 1 < total ? 24 : 12
                section.contentInsets = NSDirectionalEdgeInsets(
                    top: sectionTopInset, leading: 0, bottom: bottom, trailing: 0
                )
            }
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
            UKSelfSizingCell.self, forCellWithReuseIdentifier: Self.heroReuseIdentifier
        )
        collectionView.register(
            UKRivalsSectionCell.self, forCellWithReuseIdentifier: Self.bucketReuseIdentifier
        )
        collectionView.register(
            UKPinnedSectionHeaderView.self,
            forSupplementaryViewOfKind: UKPinnedSectionHeaderView.kind,
            withReuseIdentifier: UKPinnedSectionHeaderView.kind
        )
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(
            collectionView: collectionView
        ) { [weak self] collection, indexPath, item in
            guard let self else { return nil }
            switch item {
            case .hero:
                let cell = collection.dequeueReusableCell(
                    withReuseIdentifier: Self.heroReuseIdentifier, for: indexPath
                ) as! UKSelfSizingCell
                cell.contentView.subviews.forEach { $0.removeFromSuperview() }
                if let heroView = self.heroView {
                    heroView.removeFromSuperview()
                    heroView.translatesAutoresizingMaskIntoConstraints = false
                    cell.contentView.addSubview(heroView)
                    NSLayoutConstraint.activate([
                        heroView.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
                        heroView.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
                        heroView.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                        heroView.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
                    ])
                }
                return cell
            case let .bucket(section):
                let cell = collection.dequeueReusableCell(
                    withReuseIdentifier: Self.bucketReuseIdentifier, for: indexPath
                ) as! UKRivalsSectionCell
                if let card = self.bucketViews[section] { cell.host(card) }
                return cell
            }
        }
        dataSource?.supplementaryViewProvider = { [weak self] collection, kind, indexPath in
            guard kind == UKPinnedSectionHeaderView.kind,
                  let self,
                  let dataSource = self.dataSource else { return nil }
            let sections = dataSource.snapshot().sectionIdentifiers
            guard sections.indices.contains(indexPath.section),
                  case let .bucket(bucket) = sections[indexPath.section] else { return nil }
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
        let scope = scope
        let title = AllRivalsScreen.title(for: scope)
        ukSetPageTitle(title, mode: .inline)
        setPinnedTitle(
            instrument: AllRivalsScreen.titleInstrument(for: scope), title: title,
            pinnedIdentifier: "fst.all-rivals.pinned-title"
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
        load(scope: scope, instruments: instruments, title: title)
    }

    private func load(scope: RivalScope, instruments: [Instrument], title: String) {
        showLoading("Loading rivals")
        runTask { [weak self] in
            guard let self else { return }
            do {
                let rows = try await Self.rows(
                    session: self.session, scope: scope, instruments: instruments
                )
                guard !Task.isCancelled else { return }
                self.show(rows, scope: scope, title: title)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self.showStatus(
                    ServiceIssue(error), title: "Rivals Unavailable", scope: nil
                ) { [weak self] in
                    self?.load(scope: scope, instruments: instruments, title: title)
                }
            }
        }
    }

    /// The scope's rivals, above first.
    private static func rows(
        session: FestivalSession, scope: RivalScope, instruments: [Instrument]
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
            for instrument in instruments {
                if let list = try? await session.rivalsList(instrument: instrument) {
                    lists.append(list)
                }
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

    private func show(_ rows: [Row], scope: RivalScope, title: String) {
        guard !rows.isEmpty else {
            showEmpty(
                "No Rivals Yet", systemImage: "person.2.slash",
                subtitle: "No rivals have been found for this scope yet."
            )
            return
        }
        clearScrollReflowAnchors()
        clearQuickLinks()
        showScroll()
        let hero = makeHeroTitle(
            instrument: AllRivalsScreen.titleInstrument(for: scope), title: title,
            identifier: "fst.all-rivals.title", pinnedIdentifier: "fst.all-rivals.pinned-title"
        )
        heroView = hero
        registerScrollReflowAnchor("fst.all-rivals.title", view: hero)

        let context = context
        let buckets = AllRivalsBucket.group(rows, direction: \.direction)
        bucketViews = [:]
        for bucket in buckets {
            let bucketRows = bucket.rows.map { row in
                let view = UKRivalRowView(
                    displayName: row.displayName,
                    behindCount: row.behindCount,
                    aheadCount: row.aheadCount,
                    direction: row.direction,
                    identifier: "fst.all-rivals.row.\(row.accountId)"
                )
                let route = AppRoute.rivalDetail(
                    rivalId: row.accountId, name: row.displayName, scope: scope
                )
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
            let card = UKRivalCards.section(rows: bucketRows)
            bucketViews[bucket.section] = card
            registerScrollReflowAnchor(
                "fst.all-rivals.section.\(bucket.id)", view: card
            )
        }

        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.hero])
        snapshot.appendItems([.hero], toSection: .hero)
        for bucket in buckets {
            let section = Section.bucket(bucket.section)
            snapshot.appendSections([section])
            snapshot.appendItems([.bucket(bucket.section)], toSection: section)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource?.apply(snapshot, animatingDifferences: false) { [weak self] in
            guard let self else { return }
            self.collectionView.layoutIfNeeded()
            self.updateRowFade()
            for bucket in buckets {
                guard let card = self.bucketViews[bucket.section] else { continue }
                self.registerQuickLink(bucket.section.quickLink, view: card)
                UKFadeIn.fadeIn(card)
            }
            UKFadeIn.fadeIn(hero)
        }
    }

    override func quickLinkFrame(
        for section: QuickLinkSection, view: UIView
    ) -> CGRect? {
        guard let bucket = AllRivalsBucketSection.allCases.first(where: { $0.id == section.id }),
              let sectionIndex = dataSource?.snapshot().sectionIdentifiers.firstIndex(
                of: .bucket(bucket)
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
