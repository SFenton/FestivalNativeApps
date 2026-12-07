#if os(iOS)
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
struct UKRivalsHubItem: Hashable {
    let section: UKRivalsHubSection
    let index: Int
}

/// One self-sizing collection item that retains a hub section's card.
final class UKRivalsSectionCell: UKSelfSizingCell {
    private var hosted: UIView?
    private var clippedTop: CGFloat = 0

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

    /// Clips content before the live pinned heading's bottom edge.
    func clipContentAbove(_ y: CGFloat) {
        let next = min(bounds.height, max(0, y))
        guard abs(next - clippedTop) > 0.5
            || (next > 0) != (contentView.layer.mask != nil) else { return }
        clippedTop = next
        guard next > 0 else {
            contentView.layer.mask = nil
            return
        }
        let mask = CAShapeLayer()
        mask.frame = contentView.bounds
        mask.fillColor = UIColor.white.cgColor
        mask.path = CGPath(
            rect: CGRect(
                x: 0, y: next,
                width: contentView.bounds.width,
                height: max(0, contentView.bounds.height - next)
            ),
            transform: nil
        )
        contentView.layer.mask = mask
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let clipped = clippedTop
        clippedTop = -1
        contentView.layer.mask = nil
        clipContentAbove(clipped)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        if hosted?.superview === contentView { hosted?.removeFromSuperview() }
        hosted = nil
        clippedTop = 0
        contentView.layer.mask = nil
    }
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

    private let model = UKRivalsHubModel()
    private var gate: UKReloadGate?
    private var key: UKRivalsHubLoadKey?
    private var loadingObservation: UKObservation?
    private var revealed = false
    private var selectedRankBy: RivalRankMetric
    private var preparing = false
    private var initialSections: [UKRivalsHubSection: [UIView]]?
    private var entrances: [(UIView, Int)] = []
    private var sectionViews: [UKRivalsHubSection: [UIView]] = [:]
    private var dataSource: UICollectionViewDiffableDataSource<
        UKRivalsHubSection, UKRivalsHubItem
    >?
    private var collectionView: UICollectionView { scrollView as! UICollectionView }

    private struct SettingsSnapshot: Hashable {
        let instruments: [Instrument]
        let experimentalRanks: Bool
    }

    override init(context: UKContext) {
        selectedRankBy = PagePreferenceStore().value(PagePreferences.rivalsRankBy)
        let collection = UICollectionView(
            frame: .zero, collectionViewLayout: Self.makeCollectionLayout()
        )
        super.init(context: context, scrollView: collection)
        configureCollection()
        ukSetPageTitle("Rivals")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func makeCollectionLayout(
        layoutProvider: @escaping () -> DeviceLayout = { .standardPhone },
        hingeBand: @escaping (CGFloat) -> HingeBand? = { _ in nil }
    ) -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { index, environment in
            let width = environment.container.effectiveContentSize.width
            let traits = environment.traitCollection
            let layout = layoutProvider()
            let columns = traits.preferredContentSizeCategory.isAccessibilityCategory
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
                bottom: index == UKRivalsHubSection.allCases.count - 1 ? 12 : 24,
                trailing: 0
            )
            return section
        }
    }

    private static let sectionTopInset: CGFloat = 12

    private func configureCollection() {
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.ukScrollsOnlyWhenOverflowing()
        collectionView.showsVerticalScrollIndicator = true
        collectionView.setCollectionViewLayout(
            Self.makeCollectionLayout(
                layoutProvider: { [weak self] in self?.ukLayout ?? .standardPhone },
                hingeBand: { [weak self] width in self?.rivalsCardBand(width: width) }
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
            if let view = sectionViews[item.section]?[item.index] {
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

    override var columnInsets: (top: CGFloat, bottom: CGFloat) { (12, 12) }
    override var columnSpacing: CGFloat { 24 }

    override var settingsSignature: AnyHashable { settingsSnapshot() }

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
        [Self.tool(
            title: "Find Rival", symbol: Self.findRivalSymbol,
            identifier: "fst.rivals.findRival"
        ) { [weak self] in self?.presentFindRival() }]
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
        loadingObservation?.cancel()
        loadingObservation = nil
        preparing = false
        initialSections = nil
        entrances.removeAll()
        sectionViews.removeAll()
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

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePinnedSectionClips()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard revealed, let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.load(key, session: session)
            self?.loadSettled()
        }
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
            var songs: [UIView] = []
            var instruments: [UIView] = []
            var boards: [UIView] = []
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
            let songSlots = songs.map { _ in UIView() }
            let instrumentSlots = instruments.map { _ in UIView() }
            let boardSlots = boards.map { _ in UIView() }
            render(
                key,
                sections: UKRivalsHubSectionPlan(
                    song: songSlots,
                    instrument: instrumentSlots,
                    leaderboard: boardSlots
                )
            )
            collectionView.layoutIfNeeded()
            let mounts = zip(
                songSlots + instrumentSlots + boardSlots,
                songs + instruments + boards
            )
            for (index, pair) in mounts.enumerated() {
                if index.isMultiple(of: 2) {
                    await frame.next()
                    guard self.gate === gate, !Task.isCancelled else { return }
                }
                pair.0.ukPin(pair.1)
                if !index.isMultiple(of: 2) { collectionView.layoutIfNeeded() }
                self.registerScrollReflowCard(pair.1)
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
            self.updatePinnedSectionClips()
            self.preparing = false
            gate.update(key: key, isLoading: false)
        }
    }

    private func revealPage() {
        revealed = true
        if let initialSections {
            self.initialSections = nil
            publishSections(initialSections)
            for (view, index) in entrances { UKFadeIn.fadeIn(view, staggerIndex: index) }
            entrances.removeAll()
        } else if let key {
            let batches = cardBatches(for: key).map { $0() }
            render(
                key,
                sections: UKRivalsHubSectionPlan(
                    song: batches.flatMap(\.song),
                    instrument: batches.flatMap(\.instrument),
                    leaderboard: batches.flatMap(\.leaderboard)
                )
            )
        }
    }

    // MARK: Render

    /// Builds Song, per-instrument and Leaderboard cards in Settings order.
    private func cardBatches(for key: UKRivalsHubLoadKey) -> [() -> (
        song: [UIView], instrument: [UIView], leaderboard: [UIView]
    )] {
        guard !key.instruments.isEmpty else { return [] }
        let detail = RivalDetailScopes.hubScope(visible: key.instruments)
        return [{ [self] in
            let common = key.instruments.count >= 2 ? commonCard(key) : nil
            return ([common, comboCard(key)].compactMap { $0 }, [], [])
        }] + key.instruments.map { instrument in
            { [self] in
                ([], [songCard(instrument, detailScope: detail)].compactMap { $0 },
                 [leaderboardCard(instrument, key: key)].compactMap { $0 })
            }
        }
    }

    private func render(
        _ key: UKRivalsHubLoadKey,
        sections: UKRivalsHubSectionPlan<UIView>
    ) {
        clearScrollReflowAnchors()
        clearQuickLinks()
        scrollView.isHidden = false
        needsInitialOffset = true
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
            cards: sections.song, fadeIndex: 0,
            emptyMessage: "No song rivals found yet."
        )
        let instrumentIndex = sections.song.count + 1
        let instrument = section(
            cards: sections.instrument, fadeIndex: instrumentIndex,
            emptyMessage: "No instrument rivals found yet."
        )
        let leaderboardIndex = instrumentIndex + sections.instrument.count + 1
        let leaderboard = section(
            cards: sections.leaderboard, fadeIndex: leaderboardIndex,
            leading: experimentalRanks ? [rankByMenu()] : [],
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
        else { UKFadeIn.fadeIn(view, staggerIndex: index) }
    }

    private func section(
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
            let empty = UKFootnoteLabel(emptyMessage).ukPadded()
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
        var snapshot = NSDiffableDataSourceSnapshot<
            UKRivalsHubSection, UKRivalsHubItem
        >()
        if !sectionViews.isEmpty {
            snapshot.appendSections(UKRivalsHubSection.allCases)
            for section in UKRivalsHubSection.allCases {
                let items = sectionViews[section, default: []].indices.map {
                    UKRivalsHubItem(section: section, index: $0)
                }
                snapshot.appendItems(items, toSection: section)
            }
            snapshot.reconfigureItems(snapshot.itemIdentifiers)
        }
        dataSource?.apply(snapshot, animatingDifferences: false) { [weak self] in
            self?.collectionView.layoutIfNeeded()
            self?.updatePinnedSectionClips()
        }
    }

    private func updatePinnedSectionClips() {
        guard !collectionView.bounds.isEmpty else { return }
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let cell = collectionView.cellForItem(at: indexPath) as? UKRivalsSectionCell
            else { continue }
            let header = collectionView.supplementaryView(
                forElementKind: UKPinnedSectionHeaderView.kind,
                at: IndexPath(item: 0, section: indexPath.section)
            )
            let cutoff = header.map {
                $0.convert($0.bounds, to: cell.contentView).maxY
            } ?? 0
            cell.clipContentAbove(cutoff)
        }
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        super.scrollViewDidScroll(scrollView)
        if scrollView === collectionView { updatePinnedSectionClips() }
    }

    // MARK: Cards

    private func commonCard(
        _ key: UKRivalsHubLoadKey
    ) -> UIView? {
        let state = model.commonState(for: key) ?? .loading
        let scope = RivalScope.song(instruments: key.instruments.map(\.rawValue))
        switch state {
        case .loading:
            return nil
        case let .failed(issue):
            let card = UKRivalCards.section(
                title: "Common Rivals",
                rows: [UKRivalCards.failureRow(issue, scope: "rivals.common") { [weak self] in
                    self?.retryCommon()
                }]
            )
            card.ukContain(identifier: "fst.rivals.song-card.common")
            return card
        case let .loaded(result) where result.above.isEmpty && result.below.isEmpty:
            return nil
        case let .loaded(result):
            let rows = UKRivalCards.preview(above: result.above, below: result.below).map {
                UKRivalCards.rivalRow(
                    $0.rival, direction: $0.direction, scope: scope,
                    identifier: "fst.rivals.row.\($0.rival.accountId)", context: context
                )
            }
            let card = UKRivalCards.section(
                title: "Common Rivals", rows: rows,
                action: UKRivalCards.viewAll(
                    route: .allRivals(scope: scope), identifier: "fst.rivals.common.view-all",
                    card: "Common Rivals", context: context
                )
            )
            card.ukContain(identifier: "fst.rivals.song-card.common")
            return card
        }
    }

    private func comboCard(_ key: UKRivalsHubLoadKey) -> UIView? {
        guard let comboScope = RivalCombo.deriveScope(visible: key.instruments) else { return nil }
        let state = model.combo ?? .loading
        let scope = RivalScope.combo(
            token: comboScope.token, instruments: comboScope.instruments.map(\.rawValue)
        )
        let title = "\(comboScope.label) Rivals"
        switch state {
        case .loading:
            return nil
        case let .failed(issue):
            let card = UKRivalCards.section(
                title: title,
                rows: [UKRivalCards.failureRow(issue, scope: "rivals.combo.\(comboScope.token)") { [weak self] in
                    self?.retryCombo()
                }]
            )
            card.ukContain(identifier: "fst.rivals.song-card.combo")
            return card
        case let .loaded(response) where response.isEmpty:
            return nil
        case let .loaded(response):
            let rows = UKRivalCards.preview(above: response.above, below: response.below).map {
                UKRivalCards.rivalRow(
                    $0.rival, direction: $0.direction, scope: scope,
                    identifier: "fst.rivals.row.\($0.rival.accountId)", context: context
                )
            }
            let card = UKRivalCards.section(
                title: title, rows: rows,
                action: UKRivalCards.viewAll(
                    route: .allRivals(scope: scope), identifier: "fst.rivals.combo.view-all",
                    card: title, context: context
                )
            )
            card.ukContain(identifier: "fst.rivals.song-card.combo")
            return card
        }
    }

    private func songCard(_ instrument: Instrument, detailScope: RivalScope?) -> UIView? {
        let card = UKRivalCards.songCard(
            scope: .instrument(instrument), state: model.songs[instrument] ?? .loading,
            detailScope: detailScope, context: context
        ) { [weak self] in self?.retrySong(instrument) }
        card?.ukContain(identifier: "fst.rivals.song-card.\(instrument.rawValue)")
        return card
    }

    private func leaderboardCard(_ instrument: Instrument, key: UKRivalsHubLoadKey) -> UIView? {
        let title = "\(instrument.label) Rivals"
        let scope = RivalScope.leaderboard(instrument: instrument.rawValue, rankBy: key.rankBy)
        let state = model.leaderboards[instrument] ?? .loading
        let header = UKInstrumentSectionHeaderView(scope: .instrument(instrument), title: title)
        switch state {
        case .loading:
            return nil
        case let .failed(issue):
            let card = UKRivalCards.section(
                header: header,
                rows: [UKRivalCards.failureRow(issue, scope: "rivals.leaderboard.\(instrument.rawValue)") { [weak self] in
                    self?.retryLeaderboard(instrument)
                }]
            )
            card.ukContain(identifier: "fst.rivals.leaderboard-card.\(instrument.rawValue)")
            return card
        case let .loaded(response) where response.isEmpty:
            return nil
        case let .loaded(response):
            let rows = UKRivalCards.preview(above: response.above, below: response.below).map {
                UKRivalCards.rivalRow(
                    $0.rival, direction: $0.direction, scope: scope,
                    identifier: "fst.rivals.row.\($0.rival.accountId)", context: context
                )
            }
            let card = UKRivalCards.section(
                header: header, rows: rows,
                action: UKRivalCards.viewAll(
                    route: .allRivals(scope: scope),
                    identifier: "fst.rivals.leaderboard.\(instrument.rawValue).view-all",
                    card: title, context: context
                )
            )
            card.ukContain(identifier: "fst.rivals.leaderboard-card.\(instrument.rawValue)")
            return card
        }
    }

    // MARK: Retry

    private func retryCommon() {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retryCommon(key, session: session)
            self?.loadSettled()
        }
    }

    private func retrySong(_ instrument: Instrument) {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retrySong(instrument, key: key, session: session)
            self?.loadSettled()
        }
    }

    private func retryCombo() {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retryCombo(key, session: session)
            self?.loadSettled()
        }
    }

    private func retryLeaderboard(_ instrument: Instrument) {
        guard let key else { return }
        let model = model
        let session = session
        runTask { [weak self] in
            await model.retryLeaderboard(instrument, key: key, session: session)
            self?.loadSettled()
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
