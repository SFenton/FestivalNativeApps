#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Layout and data source

extension UKSongsViewController: UKContentColumnProviding {
    /// Cards per list row: UIKit regular windows use the same ordinary two-card grid.
    var songColumns: Int {
        traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            ? 1
            : WideColumns.count(layout: ukLayout)
    }

    /// UIKit Songs keeps ordinary catalogue cards on every device; profile data remains
    /// in the cards' shared score fields and never becomes a per-row split panel.
    var allowsProfilePanel: Bool {
        false
    }

    /// Whether the current presentation, or projected sort during loading, needs
    /// the trailing A–Z rail column.
    ///
    /// Beside the bottom row the applied sort decides, not the result count: a search that
    /// leaves one letter hides the index, and the row must not widen under the reader's
    /// thumb (page-tools R39).
    var reservesIndexColumn: Bool {
        if isFirstLoadPending { return makePipeline().reservesIndexColumn }
        return showsIndex || (lastPlacement == .bottom && SongSectionIndex.supports(effectiveMode))
    }

    /// Width to keep clear of the trailing A–Z rail beyond the rows' own margin.
    var scrubberExtraInset: CGFloat {
        guard reservesIndexColumn else { return 0 }
        let reserve = UKSongSectionIndexView.width(for: traitCollection.preferredContentSizeCategory)
            + max(2, ukLayout.cutoutInsets.trailing) + 6
        return max(0, reserve - BottomSearchFieldPlacement.margin)
    }

    var ukContentColumn: ContentColumnInsets {
        ContentColumnInsets(
            leading: BottomSearchFieldPlacement.margin,
            trailing: BottomSearchFieldPlacement.margin + scrubberExtraInset
        )
    }

    private var songRowInsets: NSDirectionalEdgeInsets {
        NSDirectionalEdgeInsets(
            top: 2,
            leading: ukContentColumn.leading,
            bottom: 2,
            trailing: ukContentColumn.trailing
        )
    }

    /// The gap between a section's native header and its first row.
    var songSectionTopInset: CGFloat { songRowInsets.top }
    /// The section's existing bottom padding, separate from the shared page-end gap.
    var songSectionBottomInset: CGFloat { songRowInsets.bottom }

    /// Horizontal bounds of the song section inside the collection's safe area and row margins.
    private var songRowFrame: CGRect {
        let insets = songRowInsets
        let rtl = collectionView.effectiveUserInterfaceLayoutDirection == .rightToLeft
        return collectionView.safeAreaLayoutGuide.layoutFrame.inset(by: UIEdgeInsets(
            top: 0, left: rtl ? insets.trailing : insets.leading,
            bottom: 0, right: rtl ? insets.leading : insets.trailing
        ))
    }

    /// The active book-pose band, expressed across the list row margins and scrubber reserve.
    var songGridFoldBand: HingeBand? {
        guard songColumns == 2, ukLayout.splitHinge != nil else { return nil }
        return UKHinge.band(
            in: collectionView, layout: ukLayout, gutter: SongGridPolicy.spacing,
            contentFrame: songRowFrame
        )
    }

    /// A selected profile uses one full-width row; measure the band inside its card padding.
    var profilePanelFoldBand: HingeBand? {
        let layout = ukLayout
        guard layout.splitHinge != nil, allowsProfilePanel,
              session.selectedPlayer != nil || session.selectedBand != nil else { return nil }
        return UKHinge.band(
            in: collectionView, layout: layout, gutter: SongProfilePanelPolicy.gap,
            contentFrame: songRowFrame.insetBy(dx: UKSongRowView.padH, dy: 0)
        )
    }

    func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self else { return nil }
            return self.sectionLayout(at: index)
        }
    }

    private func sectionLayout(at index: Int) -> NSCollectionLayoutSection {
        let ids = dataSource?.snapshot().sectionIdentifiers ?? []
        let id = ids.indices.contains(index) ? ids[index] : .notices
        let fullWidth = NSCollectionLayoutDimension.fractionalWidth(1)
        if id == .notices {
            let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: fullWidth, heightDimension: .estimated(60)))
            let group = NSCollectionLayoutGroup.vertical(
                layoutSize: NSCollectionLayoutSize(widthDimension: fullWidth, heightDimension: .estimated(60)), subitems: [item]
            )
            let section = NSCollectionLayoutSection(group: group)
            if usesCoverNoticeRows {
                section.contentInsetsReference = .none
            }
            section.contentInsets.trailing = noticeFoldReserve
            return section
        }
        let columns = max(1, songColumns)
        let estimatedHeight = estimatedSongRowHeight(section: index, columns: columns)
        let rowHeight = NSCollectionLayoutDimension.estimated(estimatedHeight)
        let groupSize = NSCollectionLayoutSize(widthDimension: fullWidth, heightDimension: rowHeight)
        let group: NSCollectionLayoutGroup
        if columns == 2, let band = songGridFoldBand {
            let items = [band.leadingWidth, band.trailingWidth].map {
                NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .absolute($0), heightDimension: rowHeight)
                )
            }
            group = .horizontal(layoutSize: groupSize, subitems: items)
            group.interItemSpacing = .fixed(band.gap)
        } else {
            let item = NSCollectionLayoutItem(
                layoutSize: NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1.0 / CGFloat(columns)), heightDimension: rowHeight
                )
            )
            group = .horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
            group.interItemSpacing = .fixed(SongGridPolicy.spacing)
        }
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 4
        section.contentInsets = songRowInsets
        if groups != nil {
            section.boundarySupplementaryItems = sectionHeaders(sharesLine: id.groupKeys.count == 2 && columns == 2)
            section.supplementariesFollowContentInsets = false
        }
        return section
    }

    /// The pinned titles of one line: a full-width title, or one over each card when two
    /// one-song sections share it. Both pin and push out together because they bound the
    /// same collection section.
    private func sectionHeaders(sharesLine: Bool) -> [NSCollectionLayoutBoundarySupplementaryItem] {
        func header(
            _ kind: String, width: NSCollectionLayoutDimension, alignment: NSRectAlignment
        ) -> NSCollectionLayoutBoundarySupplementaryItem {
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: width, heightDimension: .estimated(32)),
                elementKind: kind, alignment: alignment
            )
            pinSongsSectionHeader(header)
            return header
        }
        let insets = songRowInsets
        let content = songRowFrame.width
        guard sharesLine, content > 0 else {
            return [header(UKSongsSectionHeaderView.kind, width: .fractionalWidth(1), alignment: .top)]
        }
        // Each title keeps the page's leading margin before its own card, so both texts
        // start the same distance inside their cards, flat or around a book fold.
        let card = cellWidth(at: IndexPath(item: 1, section: 0))
        let trailing = insets.leading + card + insets.trailing
        let leading = insets.leading + content + insets.trailing - trailing
        return [
            header(UKSongsSectionHeaderView.kind, width: .absolute(leading), alignment: .topLeading),
            header(UKSongsSectionHeaderView.trailingKind, width: .absolute(trailing), alignment: .topTrailing),
        ]
    }

    /// Width a title keeps clear of the A–Z rail; a shared line's leading title ends before it.
    private func headerTrailingReserve(kind: String, section: Int) -> CGFloat {
        let ids = dataSource.snapshot().sectionIdentifiers
        let shared = songColumns == 2 && ids.indices.contains(section) && ids[section].groupKeys.count == 2
        return shared && kind == UKSongsSectionHeaderView.kind ? 0 : scrubberExtraInset
    }

    private func estimatedSongRowHeight(section: Int, columns: Int) -> CGFloat {
        guard case let .loaded(payload) = state,
              let snapshot = dataSource?.snapshot(),
              snapshot.sectionIdentifiers.indices.contains(section) else { return 72 }
        let sectionID = snapshot.sectionIdentifiers[section]
        let ids = snapshot.itemIdentifiers(inSection: sectionID).compactMap { item -> String? in
            if case let .song(id) = item { return id }
            return nil
        }
        guard !ids.isEmpty else { return 72 }
        let rowContext = makeRowContext(pipeline: makePipeline(), payload: payload)
        var height: CGFloat = 0
        for (offset, id) in ids.prefix(min(columns, ids.count)).enumerated() {
            guard let song = songsById[id] else { continue }
            var input = rowInput(for: song, context: rowContext)
            input.profilePanelFoldBand = profilePanelFoldBand
            let width = cellWidth(at: IndexPath(item: offset, section: section))
            guard width > 0 else { continue }
            height = max(
                height,
                rowHeightMeasurer.height(input: input, width: width, traits: collectionView.traitCollection)
            )
        }
        return height > 0 ? height : 72
    }

    func configureDataSource() {
        let songRegistration = UICollectionView.CellRegistration<UKSongRowCell, String> { [weak self] cell, indexPath, id in
            self?.configure(cell, songId: id, at: indexPath)
        }
        let noticeRegistration = UICollectionView.CellRegistration<UKSongsNoticeCell, UKSongsDisclosureKind> { [weak self] cell, _, kind in
            guard let self, let index = self.disclosures.firstIndex(where: { UKSongsDisclosureKind($0) == kind }) else { return }
            let disclosure = self.disclosures[index]
            var insets = self.noticeRowInsets
            if disclosure.isPlainProfileAction {
                insets.top = 0
                insets.bottom = 0
            }
            cell.host(self.noticeView(disclosure, inList: true), listInsets: insets, separated: index > 0)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collection, indexPath, item in
            switch item {
            case let .song(id): collection.dequeueConfiguredReusableCell(using: songRegistration, for: indexPath, item: id)
            case let .notice(kind): collection.dequeueConfiguredReusableCell(using: noticeRegistration, for: indexPath, item: kind)
            }
        }

        let headerRegistrations = Dictionary(uniqueKeysWithValues: UKSongsSectionHeaderView.kinds.enumerated().map { column, kind in
            (kind, UICollectionView.SupplementaryRegistration<UKSongsSectionHeaderView>(
                elementKind: kind
            ) { [weak self] header, _, indexPath in
                guard let self, let group = self.sectionGroup(at: IndexPath(item: column, section: indexPath.section)) else { return }
                header.trailingReserve = self.headerTrailingReserve(kind: kind, section: indexPath.section)
                header.configure(group: group, trailing: column == 1)
            })
        })
        dataSource.supplementaryViewProvider = { collection, kind, indexPath in
            headerRegistrations[kind].map {
                collection.dequeueConfiguredReusableSupplementary(using: $0, for: indexPath)
            }
        }
    }

    /// The titled section a line's card or title belongs to.
    ///
    /// - Parameter indexPath: The line and the card's position in it.
    /// - Returns: The section; on a line with one title, that one for every card.
    private func sectionGroup(at indexPath: IndexPath) -> SongsListGroup? {
        let ids = dataSource.snapshot().sectionIdentifiers
        guard ids.indices.contains(indexPath.section) else { return nil }
        let keys = ids[indexPath.section].groupKeys
        let key = keys.count == 2 && indexPath.item == 1 ? keys[1] : keys.first
        return groups?.first { "\($0.id)" == key }
    }

    /// The section name spoken with a card, only where two sections share its line.
    private func sharedLineSectionName(at indexPath: IndexPath) -> String? {
        let ids = dataSource.snapshot().sectionIdentifiers
        guard ids.indices.contains(indexPath.section), ids[indexPath.section].groupKeys.count == 2,
              let group = sectionGroup(at: indexPath) else { return nil }
        return "In \(group.spokenLabel ?? group.label)"
    }

    /// The observed shell layout updates these rows when the display or rail changes.
    private var noticeWindowLayout: DeviceLayout { context.shell?.layout ?? ukWindowLayout }

    /// Keep a full-width list notice and its recovery action clear of the active book fold.
    var noticeFoldReserve: CGFloat {
        guard !disclosures.isEmpty else { return 0 }
        return UKHinge.trailingReserve(
            in: collectionView, layout: noticeWindowLayout,
            contentFrame: collectionView.safeAreaLayoutGuide.layoutFrame
        )
    }

    /// The SwiftUI plain List draws the folded notice backing under the rail, not its content.
    private var usesCoverNoticeRows: Bool {
        noticeWindowLayout.pose == .folded && noticeWindowLayout.sectionChrome.isVerticalBar
    }

    /// Banner padding comes from the plain List; the folded rail already owns its side's gutter.
    private var noticeRowInsets: NSDirectionalEdgeInsets {
        var leading = BottomSearchFieldPlacement.margin
        var trailing = BottomSearchFieldPlacement.margin + scrubberExtraInset
        let layout = noticeWindowLayout
        if usesCoverNoticeRows, case let .verticalBar(edge) = layout.sectionChrome {
            leading = edge == .leading ? 0 : 20
            trailing = (edge == .trailing ? 0 : 20) + scrubberExtraInset
        }
        return NSDirectionalEdgeInsets(top: 15, leading: leading, bottom: 15, trailing: trailing)
    }

    // MARK: Row input

    /// The per-recompute facts every row shares.
    struct RowContext {
        var offers: [String: ShopSong]?
        var catalogueObservation: Int
        var chart: Instrument?
        var leeway: Double?
        var overThreshold: Set<Instrument>
        var currentSeason: Int?
        var sortMode: SongSortMode
        var highContrast: Bool
        var allowsPanel: Bool
    }

    func makeRowContext(pipeline: SongsPipeline, payload: CatalogPayload) -> RowContext {
        RowContext(
            offers: pipeline.shopOffersForCurrentSongs, catalogueObservation: payload.observedPublicationId,
            chart: instrument ?? Instrument.allCases.first(where: visibleInstruments.contains),
            leeway: pipeline.invalidScoreLeeway, overThreshold: pipeline.overThresholdCharts,
            currentSeason: pipeline.currentSeason, sortMode: pipeline.effectiveSortMode,
            highContrast: UKAccessibility.moreContrast || traitCollection.accessibilityContrast == .high,
            allowsPanel: allowsProfilePanel
        )
    }

    func rowInput(for song: Song, context row: RowContext) -> UKSongRowInput {
        let highlight = ShopPresentationPolicy.highlight(
            for: row.offers?[song.songId], hidden: settings.hideShop, highlightingDisabled: settings.disableShopHighlighting
        )
        var input = UKSongRowInput(song: song, instrument: instrument, session: session)
        input.highContrast = row.highContrast
        input.shopHighlight = highlight
        input.inShop = !settings.hideShop && !settings.disableShopHighlighting && row.offers?[song.songId] != nil
        input.inShop = input.inShop || highlight != nil
        input.profileChart = row.chart
        input.catalogueObservation = row.catalogueObservation
        input.metadata = settings.metadata
        input.fieldOrder = metadataOrder
        input.sortMode = row.sortMode
        input.invalidScoreLeeway = row.leeway
        input.overThresholdCharts = row.overThreshold
        input.showInstrumentIcons = settings.showInstrumentIcons
        input.visibleInstruments = visibleInstruments
        input.currentSeason = row.currentSeason
        input.allowsProfilePanel = row.allowsPanel
        return input
    }

    private func cellWidth(at indexPath: IndexPath) -> CGFloat {
        let columns = CGFloat(max(1, songColumns))
        let content = songRowFrame.width
        if let band = songGridFoldBand, columns == 2 {
            return indexPath.item.isMultiple(of: 2) ? band.leadingWidth : band.trailingWidth
        }
        return (content - (columns - 1) * SongGridPolicy.spacing) / columns
    }

    func configure(_ cell: UKSongRowCell, songId: String, at indexPath: IndexPath) {
        guard case let .loaded(payload) = state, let song = songsById[songId] else { return }
        let row = deferredPublicationRevision != nil
            ? renderedRowContext
                ?? makeRowContext(pipeline: makePipeline(), payload: payload)
            : makeRowContext(pipeline: makePipeline(), payload: payload)
        var input = rowInput(for: song, context: row)
        input.profilePanelFoldBand = profilePanelFoldBand
        cell.configure(input, width: cellWidth(at: indexPath), traits: collectionView.traitCollection)
        cell.sectionName = sharedLineSectionName(at: indexPath)
        cell.onOpen = { [weak self, songId] in
            guard let self else { return }
            self.open(self.songsById[songId] ?? song)
        }
        cell.onInvalidScore = { [weak self] warning in self?.explain(warning) }
    }

    func open(_ song: Song) {
        context.navigator?.push(.songDetail(song))
    }

    private func explain(_ warning: InvalidScoreWarning) {
        let alert = UIAlertController(title: InvalidScoreWarning.title, message: warning.message, preferredStyle: .alert)
        let ok = UIAlertAction(title: "OK", style: .cancel)
        ok.accessibilityIdentifier = "fst.songs.invalid-score.ok"
        alert.addAction(ok)
        if context.navigator != nil {
            let settingsAction = UIAlertAction(title: InvalidScoreWarning.settingsAction, style: .default) { [weak self] _ in
                self?.context.navigator?.select(.settings)
            }
            settingsAction.accessibilityIdentifier = "fst.songs.invalid-score.settings"
            alert.addAction(settingsAction)
        }
        present(alert, animated: true)
    }

    // MARK: Recompute

    /// Decides what the page shows from the session, settings and search, and applies it.
    func recompute() {
        guard isVisible, isViewLoaded, dataSource != nil else { return }
        if deferredPublicationRevision != nil {
            pendingRecomputeWhileDeferred = true
            return
        }
        if pendingRefreshReason == .backgroundSync, isUserInteractingWithList {
            pendingRecomputeWhileDeferred = true
            beginDeferredPublicationWait()
            return
        }
        if session.publicationRevision != shownRevision, !refreshing {
            let decision = publicationMayHaveChanged()
            if decision == .deferred || decision == .refreshing {
                return
            }
        }
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.songsRecompute)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        let pipeline = makePipeline()
        var next = Presented.loading
        var newDisclosures: [SongsDisclosure] = []
        var newVisible: [Song] = []
        var newGroups: [SongsListGroup]?
        var newShowsIndex = false
        var mode = pipeline.effectiveSortMode
        let waitsForFirstContent = isFirstLoadPending
        if state.isLoaded, !waitsForFirstContent { hasShownSongs = true }
        switch state {
        case .loading:
            next = .loading
        case .loaded where waitsForFirstContent:
            next = .loading
        case let .failed(issue):
            next = .failed(issue)
        case let .loaded(payload):
            if let error = pipeline.savedFilterError {
                next = .savedFiltersInvalid(error.localizedDescription)
            } else {
                if songsByIdPayload != payload.observedPublicationId
                    || songsById.count != payload.catalog.songs.count
                    || songsByIdCatalogRevision != session.catalogRevision {
                    songsById = Dictionary(payload.catalog.songs.map { ($0.songId, $0) }, uniquingKeysWith: { first, _ in first })
                    songsByIdPayload = payload.observedPublicationId
                    songsByIdCatalogRevision = session.catalogRevision
                }
                mode = pipeline.effectiveSortMode
                newDisclosures = pipeline.disclosures(refreshFailure: refreshFailure)
                switch pipeline.visibleSongs(in: payload, search: settledSearch) {
                case let .failure(error):
                    next = .sortFailed(error.localizedDescription)
                case let .success(visible):
                    newVisible = visible
                    if visible.isEmpty {
                        let general = pipeline.appliedGeneralFilter ?? SongGeneralFilter()
                        let restricting = pipeline.effectiveShopFilter.isActive || general.restrictsMetadata
                            || pipeline.effectivePlayerScoreFilter.isActive
                        next = .empty(
                            search: settledSearch, filtersApplied: pipeline.filtersApplied(general: general),
                            restricting: restricting, disclosures: newDisclosures
                        )
                    } else {
                        let result = pipeline.groups(visible: visible, payload: payload)
                        newGroups = result.groups
                        newShowsIndex = result.showsIndex
                        if newShowsIndex {
                            indexSections = SongSectionIndex.sections(visible, mode: mode)
                        }
                        next = .list
                    }
                }
            }
        }
        presented = next
        disclosures = newDisclosures
        visibleSongs = newVisible
        groups = newGroups
        showsIndex = newShowsIndex
        effectiveMode = mode
        if case .loaded = state, !refreshing, searchText.isEmpty, settledSearch.isEmpty {
            let hasLinks = (groups ?? []).contains { $0.quickLink != nil }
            quickLinksSlotMode = hasLinks ? mode : nil
        }
        gate.update(key: reloadKey, isLoading: isFirstLoadPending || searchText != settledSearch || refreshing)
        if gate.showsContent {
            chromeGate.revealIfReady(presented.allowsBottomFilterRow)
        }
        applyPresentation(pipeline: pipeline)
        updateHeaderSubtitle()
        updateTools(pipeline: pipeline)
        updateRefreshAnchor()
        captureRenderedVisibleInputs()
    }

    /// Freeze the inputs that produced a consistent, visibly rendered Songs frame.
    func captureRenderedVisibleInputs() {
        guard gate.showsContent, !refreshing,
              shownRevision == session.publicationRevision,
              case let .loaded(payload) = state else {
            return
        }
        let pipeline = SongsPipeline(
            session: session, payload: payload, settings: settings,
            instrument: instrument, visibleInstruments: visibleInstruments
        )
        renderedRowContext = makeRowContext(pipeline: pipeline, payload: payload)
        renderedVisibleInputs = SongsVisibleInputs.make(
            pipeline: pipeline, payload: payload
        )
    }

    /// Header subtitle showing the total catalogue size, or filtered vs total counts
    /// while search or filters narrow the list.
    var headerSubtitle: String? {
        guard case let .loaded(payload) = state else { return nil }
        switch presented {
        case .list, .empty:
            return SongsHeaderSubtitle.format(
                filteredCount: visibleSongs.count,
                totalCount: payload.catalog.songs.count
            )
        case .loading, .failed, .savedFiltersInvalid, .sortFailed:
            return nil
        }
    }

    /// Keeps the native navigation bar subtitle synchronized with the visible and total counts.
    ///
    /// Catalogue loading (initial or retry) shows "Loading Songs…"; publication, search and
    /// filter work show their higher-priority status. Terminal non-loading states
    /// (`.failed`, `.savedFiltersInvalid`, `.sortFailed`) settle to ``SongsHeaderSubtitleTransition/Phase/hidden``,
    /// which detaches the navigation subtitle slots entirely.
    func updateHeaderSubtitle() {
        guard isVisible else { return }
        let subtitle = headerSubtitle
        let workInFlight = isFirstLoadPending || searchText != settledSearch || refreshing
        guard let subtitle else {
            lastHeaderSubtitle = nil
            if workInFlight {
                // The header's own spinner waits with the list's: saved songs usually beat both.
                if gate.isInSpinnerGrace, headerSubtitleController.phase == .hidden { return }
                if headerSubtitleController.phase == .hidden || !headerTransitionPending {
                    let status: SongsHeaderSubtitleTransition.Status = refreshing
                        ? .updating
                        : (isFirstLoadPending ? .loading : .filtering)
                    headerTransitionRevision = headerSubtitleController.begin(status, publication: refreshing)
                    headerTransitionPending = true
                }
                return
            }
            if headerTransitionPending {
                // A terminal state supersedes any in-flight revision; settle regardless of it.
                headerSubtitleController.finish(nil, revealReady: true)
                headerTransitionPending = false
                headerTransitionRevision = nil
            } else {
                headerSubtitleController.hide()
            }
            return
        }
        if headerSubtitleController.phase == .hidden, !headerTransitionPending || !workInFlight {
            // Instant loads (fixtures, committed snapshots) reveal without a spinner.
            headerTransitionPending = false
            headerTransitionRevision = nil
            headerSubtitleController.revealFirst(subtitle)
            lastHeaderSubtitle = subtitle
            return
        }
        if headerTransitionPending {
            lastHeaderSubtitle = subtitle
            guard !workInFlight else { return }
            finishHeaderTransition(subtitle)
            return
        }
        guard subtitle != lastHeaderSubtitle else { return }
        lastHeaderSubtitle = subtitle
        headerSubtitleController.synchronize(subtitle)
        if !workInFlight {
            finishHeaderTransition(subtitle)
        }
    }

    /// Releases pending header work at the list reveal boundary.
    private func finishHeaderTransition(_ subtitle: String) {
        headerSubtitleController.finish(
            subtitle,
            revision: headerTransitionRevision,
            revealReady: gate.showsContent
        )
        if gate.showsContent {
            headerTransitionPending = false
            headerTransitionRevision = nil
        }
    }

    private func applyPresentation(pipeline: SongsPipeline) {
        switch presented {
        case .list:
            statusView?.removeFromSuperview()
            statusView = nil
            collectionView.isHidden = false
            applySnapshot(pipeline: pipeline)
        default:
            let hadVoiceOverFocus = !collectionView.isHidden
                && UKInPlaceRefresh.focusedIndexPath(in: collectionView) != nil
            cancelSongArtworkPrefetches()
            collectionView.isHidden = true
            installStatusView()
            indexView.isHidden = true
            quickLinks = nil
            quickLinksController.discover([])
            lastSnapshotKey = []
            lastDisclosures = []
            lastRowRenderSignature = nil
            if hadVoiceOverFocus {
                UIAccessibility.post(notification: .layoutChanged, argument: statusView ?? view)
            }
        }
        navigationItem.searchController?.searchBar.isEnabled = true
    }

    // MARK: Snapshot

    /// The notices and song sections for the current column count. One-song neighbours
    /// share a section, and so a line, in two columns (``WideColumns/sectionLines(sizes:columns:)``).
    private func makeSnapshot() -> NSDiffableDataSourceSnapshot<UKSongsSectionID, UKSongsItem> {
        sectionLineColumns = songColumns
        var snapshot = NSDiffableDataSourceSnapshot<UKSongsSectionID, UKSongsItem>()
        if !disclosures.isEmpty {
            snapshot.appendSections([.notices])
            snapshot.appendItems(disclosures.map { .notice(UKSongsDisclosureKind($0)) }, toSection: .notices)
        }
        if let groups {
            for line in WideColumns.sectionLines(sizes: groups.map(\.songs.count), columns: sectionLineColumns) {
                let id = UKSongsSectionID.group(
                    "\(groups[line.lowerBound].id)", beside: line.count == 2 ? "\(groups[line.lowerBound + 1].id)" : nil
                )
                snapshot.appendSections([id])
                snapshot.appendItems(groups[line].flatMap(\.songs).map { .song($0.songId) }, toSection: id)
            }
        } else {
            snapshot.appendSections([.group("all")])
            snapshot.appendItems(visibleSongs.map { .song($0.songId) }, toSection: .group("all"))
        }
        return snapshot
    }

    private static func snapshotKey(
        _ snapshot: NSDiffableDataSourceSnapshot<UKSongsSectionID, UKSongsItem>
    ) -> [String] {
        snapshot.sectionIdentifiers.map { "\($0)" } + snapshot.itemIdentifiers.map { "\($0)" }
    }

    /// Re-pairs one-song sections after a rotation, resize or text-size change alters the
    /// column count. Songs and their order stay the same; only the lines change.
    func regroupSectionLinesIfNeeded() {
        guard presented.isList, groups != nil, dataSource != nil, !lastSnapshotKey.isEmpty,
              songColumns != sectionLineColumns else { return }
        var snapshot = makeSnapshot()
        let key = Self.snapshotKey(snapshot)
        guard key != lastSnapshotKey else { return }
        lastSnapshotKey = key
        sectionLandingAnchor = nil
        cancelSongArtworkPrefetches()
        rebuildSongArtworkLookahead(from: snapshot)
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        UIView.performWithoutAnimation { dataSource.apply(snapshot, animatingDifferences: false) }
        configureQuickLinksAndIndex(pipeline: makePipeline())
    }

    private func applySnapshot(pipeline: SongsPipeline) {
        var snapshot = makeSnapshot()
        let key = Self.snapshotKey(snapshot)
        let layoutChanged = refreshSongLayout(animated: true)
        let disclosuresChanged = disclosures != lastDisclosures
        let reorderKey = [settings.sortMode.rawValue, String(settings.sortAscending), pipeline.filterAccessibilityValue, instrument?.rawValue ?? "", settledSearch]
        let rowSignature: RowRenderSignature?
        if case let .loaded(payload) = state {
            let row = makeRowContext(pipeline: pipeline, payload: payload)
            rowSignature = RowRenderSignature(
                visibleInputs: SongsVisibleInputs.make(pipeline: pipeline, payload: payload),
                metadata: settings.metadata,
                fieldOrder: metadataOrder,
                disableShopHighlighting: settings.disableShopHighlighting,
                showInstrumentIcons: settings.showInstrumentIcons,
                visibleInstruments: visibleInstruments,
                instrument: instrument,
                sortMode: row.sortMode,
                invalidScoreLeeway: row.leeway,
                overThresholdCharts: row.overThreshold,
                highContrast: row.highContrast,
                allowsPanel: row.allowsPanel,
                foldBand: profilePanelFoldBand,
                contentSizeCategory: collectionView.traitCollection.preferredContentSizeCategory
            )
        } else {
            rowSignature = nil
        }
        let reason = pendingRefreshReason
        pendingRefreshReason = .userIntentChange
        let top = reorderKey != lastReorderKey
        let didMutateRows: Bool
        var animatedDiff = false
        if key != lastSnapshotKey || layoutChanged {
            let oldSnapshot = dataSource.snapshot()
            let existing = Set(oldSnapshot.itemIdentifiers)
            let oldItems = oldSnapshot.itemIdentifiers
            let newItems = snapshot.itemIdentifiers
            let visibleItems: [UKSongsItem] = collectionView.indexPathsForVisibleItems
                .sorted()
                .compactMap { dataSource.itemIdentifier(for: $0) }
            let focusedItem = UKInPlaceRefresh.focusedIndexPath(in: collectionView)
                .flatMap { dataSource.itemIdentifier(for: $0) }
            let leading = ukScrollReflowPosition(in: collectionView)?.anchor.identifier
            let anchor = oldItems.first(where: { $0.ukScrollReflowIdentifier == leading }) ?? visibleItems.first
            let reconfiguredItems = newItems.filter { item in
                guard existing.contains(item) else { return false }
                if case .song = item { return true }
                return layoutChanged || disclosuresChanged
            }
            let plan = InPlaceDiffPlan(
                old: oldItems, new: newItems, visible: visibleItems,
                anchor: anchor, reconfigured: Set(reconfiguredItems)
            )
            let offset = collectionView.contentOffset.y
            let preMinOffset = -collectionView.adjustedContentInset.top
            let wasAtTop = offset <= preMinOffset + 0.5
            let capturedViewportY: CGFloat? = plan.survivingAnchor.flatMap { item in
                guard let path = dataSource.indexPath(for: item),
                      let attrs = collectionView.layoutAttributesForItem(at: path) else { return nil }
                return attrs.frame.minY - offset
            }
            if key != lastSnapshotKey {
                if !state.isLoaded { collectionView.ukScrollReflowIntentDidChange() }
                cancelSongArtworkPrefetches()
                rebuildSongArtworkLookahead(from: snapshot)
            }
            sectionLandingAnchor = nil
            lastSnapshotKey = key
            // A filter or sync can change membership and the content of surviving song or notice cells.
            if !reconfiguredItems.isEmpty {
                snapshot.reconfigureItems(reconfiguredItems)
            }
            let motion = InPlaceRefreshMotion.resolve(
                reason: reason, hasLoadedContent: !oldItems.isEmpty,
                reduceMotion: UKAccessibility.reduceMotion,
                stillBackground: DebugAnimationOverride.stillBackground,
                keepFades: DebugAnimationOverride.keepFades,
                fadeInEnabled: UKFadeIn.isEnabled
            )
            animatedDiff = reason == .backgroundSync && !top && !layoutChanged
                && !oldItems.isEmpty && plan.animatesStructure
                && motion.animatesDifferences && !UIAccessibility.isVoiceOverRunning
            UKInPlaceRefresh.reconcile {
                if animatedDiff {
                    dataSource.apply(snapshot, animatingDifferences: true)
                } else {
                    UIView.performWithoutAnimation {
                        dataSource.apply(snapshot, animatingDifferences: false)
                        collectionView.layoutIfNeeded()
                        if reason == .backgroundSync, !top,
                           let capturedViewportY, let anchorItem = plan.survivingAnchor,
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
                                capturedViewportY: capturedViewportY, currentViewportY: currentViewportY,
                                currentOffset: postOffset, minOffset: postMinOffset,
                                maxOffset: postMaxOffset, wasAtTop: wasAtTop
                            )
                        }
                    }
                }
            }
            UKInPlaceRefresh.postFocusFallbackIfDeleted(
                focus: focusedItem, old: oldItems, new: newItems,
                viewForItem: { [weak self] item in
                    guard let self, let path = self.dataSource.indexPath(for: item) else { return nil }
                    return self.collectionView.cellForItem(at: path)
                },
                emptyFallbackView: { [weak self] in self?.collectionView }
            )
            if top, lastReorderKey != [] { scrollToTop() }
            didMutateRows = true
        } else if rowSignature == nil || rowSignature != lastRowRenderSignature || disclosuresChanged {
            let songsChanged = rowSignature == nil || rowSignature != lastRowRenderSignature
            reconfigureItems(
                includeSongs: songsChanged,
                includeNotices: disclosuresChanged,
                preserveAnchor: reason == .backgroundSync && !top && disclosuresChanged
            )
            didMutateRows = true
        } else {
            didMutateRows = false
        }
        lastDisclosures = disclosures
        lastRowRenderSignature = rowSignature
        lastReorderKey = reorderKey
        if didMutateRows {
            configureQuickLinksAndIndex(pipeline: pipeline)
            if !animatedDiff { collectionView.layoutIfNeeded() }
            lookAheadSongArtworkForVisibleWindow()
            sectionBarNeedsUpdate()
        }
        if presented.isList { gate.update(key: reloadKey, isLoading: isFirstLoadPending || searchText != settledSearch || refreshing) }
    }

    /// A hinge-only width change keeps the installed collection layout and its
    /// measured vertical metrics. Other layout changes retain native transitions.
    @discardableResult
    func refreshSongLayout(animated: Bool) -> Bool {
        let fit = GridFit(columns: songColumns, band: songGridFoldBand, width: songRowFrame.width,
                          index: showsIndex, grouped: groups != nil, coverNotices: usesCoverNoticeRows,
                          noticeInsets: noticeRowInsets)
        let previous = lastGridFit
        guard fit != previous else { return false }
        let hadLayout = previous != nil
        lastGridFit = fit
        for kind in UKSongsSectionHeaderView.kinds {
            for path in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
                let header = collectionView.supplementaryView(forElementKind: kind, at: path) as? UKSongsSectionHeaderView
                header?.trailingReserve = headerTrailingReserve(kind: kind, section: path.section)
            }
        }
        let animates = hadLayout && animated && !UKAccessibility.reduceMotion
            && !UIAccessibility.isReduceMotionEnabled
        if let previous, fit.columns == 2, previous.columns == fit.columns,
           previous.index == fit.index, previous.grouped == fit.grouped, previous.band != fit.band {
            #if DEBUG
            let trace = songsReflowTrace
            let generation: Int? = if animates, let leading = songCell(songId: "fixture-orbit"),
                                      let trailing = songCell(songId: "fixture-pulse") {
                trace?.begin(leading: leading, trailing: trailing)
            } else { nil }
            #endif
            collectionView.refitHorizontalColumns(
                animated: animates, supplementaryKinds: [UKSongsSectionHeaderView.trailingKind]
            )
            #if DEBUG
            if let generation { trace?.finish(generation: generation, completed: true) }
            #endif
            return true
        }
        #if DEBUG
        if animates,
           let trace = songsReflowTrace,
           let leading = songCell(songId: "fixture-orbit"),
           let trailing = songCell(songId: "fixture-pulse"),
           let generation = trace.begin(leading: leading, trailing: trailing) {
            collectionView.setCollectionViewLayout(makeLayout(), animated: true) { [weak trace] completed in
                trace?.finish(generation: generation, completed: completed)
            }
            return true
        }
        #endif
        collectionView.setCollectionViewLayout(makeLayout(), animated: animates)
        return true
    }

    #if DEBUG
    /// Installs the one-element compositor probe only for its explicit Debug launch opt-in.
    func installSongsReflowTraceIfEnabled() {
        guard songsReflowTrace == nil,
              let trace = UKSongsReflowTraceView.makeIfEnabled() else { return }
        view.addSubview(trace)
    }

    private var songsReflowTrace: UKSongsReflowTraceView? {
        view.subviews.compactMap { $0 as? UKSongsReflowTraceView }.first
    }

    private func songCell(songId: String) -> UKSongRowCell? {
        for cell in collectionView.visibleCells {
            guard let row = cell as? UKSongRowCell,
                  let indexPath = collectionView.indexPath(for: row),
                  case let .song(itemSongID)? = dataSource.itemIdentifier(for: indexPath),
                  itemSongID == songId else { continue }
            return row
        }
        return nil
    }
    #endif

    /// Re-binds the visible rows after the session or settings changed under them.
    func reconfigureRows() {
        reconfigureItems(includeSongs: true, includeNotices: false)
    }

    private func reconfigureItems(includeSongs: Bool, includeNotices: Bool, preserveAnchor: Bool = false) {
        guard dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        let allItems = snapshot.itemIdentifiers
        let items = allItems.filter { item in
            switch item {
            case .song: includeSongs
            case .notice: includeNotices
            }
        }
        guard !items.isEmpty else { return }
        let visibleItems: [UKSongsItem] = collectionView.indexPathsForVisibleItems
            .sorted()
            .compactMap { dataSource.itemIdentifier(for: $0) }
        let leading = ukScrollReflowPosition(in: collectionView)?.anchor.identifier
        let anchor = allItems.first(where: { $0.ukScrollReflowIdentifier == leading }) ?? visibleItems.first
        let plan = InPlaceDiffPlan(
            old: allItems, new: allItems, visible: visibleItems,
            anchor: anchor, reconfigured: Set(items)
        )
        let preOffset = collectionView.contentOffset.y
        let preMinOffset = -collectionView.adjustedContentInset.top
        let wasAtTop = preOffset <= preMinOffset + 0.5
        let capturedViewportY: CGFloat? = preserveAnchor ? plan.survivingAnchor.flatMap { item in
            guard let path = dataSource.indexPath(for: item),
                  let attrs = collectionView.layoutAttributesForItem(at: path) else { return nil }
            return attrs.frame.minY - preOffset
        } : nil
        snapshot.reconfigureItems(items)
        UKInPlaceRefresh.reconcile {
            UIView.performWithoutAnimation {
                dataSource.apply(snapshot, animatingDifferences: false)
                if preserveAnchor, let capturedViewportY, let anchorItem = plan.survivingAnchor {
                    collectionView.layoutIfNeeded()
                    if let path = dataSource.indexPath(for: anchorItem),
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
                            capturedViewportY: capturedViewportY, currentViewportY: currentViewportY,
                            currentOffset: postOffset, minOffset: postMinOffset,
                            maxOffset: postMaxOffset, wasAtTop: wasAtTop
                        )
                    }
                }
            }
        }
    }

    func scrollToTop() {
        let top = -collectionView.adjustedContentInset.top
        collectionView.ukScrollReflowIntentDidChange()
        artworkScrollDirection = .forward
        lastArtworkScrollOffset = top
        UIView.performWithoutAnimation { collectionView.setContentOffset(CGPoint(x: 0, y: top), animated: false) }
    }

    // MARK: Scroll reflow

    func ukScrollReflowPosition(in scrollView: UIScrollView) -> UKScrollReflowPosition? {
        guard let collection = scrollView as? UICollectionView, let dataSource else { return nil }
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom = top + scrollView.bounds.height
            - scrollView.adjustedContentInset.top - scrollView.adjustedContentInset.bottom
        let visible = collection.indexPathsForVisibleItems.compactMap {
            indexPath -> (String, CGRect)? in
            guard let item = dataSource.itemIdentifier(for: indexPath),
                  let frame = collection.layoutAttributesForItem(at: indexPath)?.frame,
                  frame.maxY > top, frame.minY < bottom else { return nil }
            return (item.ukScrollReflowIdentifier, frame)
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

    func ukScrollReflowFrame(
        for anchor: UKScrollReflowAnchor, in scrollView: UIScrollView
    ) -> CGRect? {
        guard let collection = scrollView as? UICollectionView, let dataSource,
              let item = dataSource.snapshot().itemIdentifiers.first(where: {
                  $0.ukScrollReflowIdentifier == anchor.identifier
              }),
              let indexPath = dataSource.indexPath(for: item) else { return nil }
        return collection.layoutAttributesForItem(at: indexPath)?.frame
    }

    // MARK: Delegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case let .song(id)? = dataSource.itemIdentifier(for: indexPath), let song = songsById[id] else { return }
        open(song)
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if case .song? = dataSource.itemIdentifier(for: indexPath) { return true }
        return false
    }

    func collectionView(
        _ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        applyRowSectionFade(to: cell)
        lookAheadSongArtwork(after: indexPath)
    }

    private func rebuildSongArtworkLookahead(
        from snapshot: NSDiffableDataSourceSnapshot<UKSongsSectionID, UKSongsItem>
    ) {
        var entries: [SongsArtworkLookaheadIndex.Entry] = []
        for (section, identifier) in snapshot.sectionIdentifiers.enumerated() {
            for (item, song) in snapshot.itemIdentifiers(inSection: identifier).enumerated() {
                guard case let .song(id) = song else { continue }
                entries.append(.init(
                    indexPath: IndexPath(item: item, section: section),
                    artwork: songsById[id]?.albumArt
                ))
            }
        }
        artworkLookaheadIndex = SongsArtworkLookaheadIndex(entries: entries)
        lastArtworkScrollOffset = collectionView.contentOffset.y
    }

    private func lookAheadSongArtwork(after indexPath: IndexPath) {
        guard isVisible, let anchor = artworkLookaheadIndex.position(for: indexPath) else {
            return
        }
        #if DEBUG
        let measurement = UIKitLayoutCostProbe.begin(.songsArtworkLookahead)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        let policy = UKThumbnailArtworkPolicy.current(visible: isVisible)
        let visibleSongCount = collectionView.indexPathsForVisibleItems.reduce(into: 0) {
            count, path in
            if artworkLookaheadIndex.position(for: path) != nil { count += 1 }
        }
        let plan = SongsArtworkLookaheadPlan.make(
            anchor: anchor,
            visibleItemCount: visibleSongCount,
            direction: artworkScrollDirection,
            itemCount: artworkLookaheadIndex.count,
            active: Set(artworkLookaheadHandles.keys),
            policy: policy
        )
        for position in plan.cancel {
            if let handle = artworkLookaheadHandles.removeValue(forKey: position) {
                session.cancelArtworkPrefetch(handle)
            }
        }
        guard policy.mayLoad else { return }
        let edge = ArtworkTile.decodedEdge(for: 44)
        for position in plan.desired {
            guard artworkLookaheadHandles[position] == nil,
                  let raw = artworkLookaheadIndex.artwork(at: position), !raw.isEmpty else {
                continue
            }
            guard session.cachedArtwork(raw: raw, maxPixels: edge) == nil else { continue }
            #if DEBUG
            UIKitLayoutCostProbe.record(.artworkPrefetchAsked)
            #endif
            guard let handle = session.prefetchArtwork(
                    raw: raw, maxPixels: edge, policy: policy, owner: artworkPrefetchOwner
                  ) else { continue }
            artworkLookaheadHandles[position] = handle
            #if DEBUG
            UIKitLayoutCostProbe.record(.artworkPrefetchStarted)
            #endif
        }
    }

    private func lookAheadSongArtworkForVisibleWindow() {
        let positions = collectionView.indexPathsForVisibleItems.compactMap {
            artworkLookaheadIndex.position(for: $0)
        }
        guard let anchor = artworkScrollDirection == .forward
            ? positions.max() : positions.min() else { return }
        if let indexPath = collectionView.indexPathsForVisibleItems.first(where: {
            artworkLookaheadIndex.position(for: $0) == anchor
        }) {
            lookAheadSongArtwork(after: indexPath)
        }
    }

    /// Stop this page's queued or active prefetches after its window or contents change.
    func cancelSongArtworkPrefetches() {
        let reset = SongsArtworkLookaheadPlan.snapshotChange(
            active: Set(artworkLookaheadHandles.keys)
        )
        for position in reset.cancel {
            if let handle = artworkLookaheadHandles.removeValue(forKey: position) {
                session.cancelArtworkPrefetch(handle)
            }
        }
        session.cancelArtworkPrefetches(owner: artworkPrefetchOwner)
        artworkLookaheadHandles.removeAll()
    }

    /// Re-evaluate collection prefetch against the shared artwork visibility policy.
    func artworkPolicyMayHaveChanged() {
        let policy = UKThumbnailArtworkPolicy.current(visible: isVisible)
        if policy.mayLoad {
            lookAheadSongArtworkForVisibleWindow()
        } else {
            cancelSongArtworkPrefetches()
        }
    }

    func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard case let .song(id)? = dataSource.itemIdentifier(for: indexPath),
              let action = UKWindows.menuAction(for: .song(songId: id)) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu(children: [action]) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let next = scrollView.contentOffset.y
        if let previous = lastArtworkScrollOffset,
           let direction = SongsArtworkDirection.changed(from: previous, to: next) {
            if direction != artworkScrollDirection {
                cancelSongArtworkPrefetches()
                artworkScrollDirection = direction
            }
        }
        lastArtworkScrollOffset = next
        updateScrollChrome()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        jumpGeneration &+= 1
        restoreBottomEndOnTextSize = false
    }

    func scrollViewDidEndDragging(
        _ scrollView: UIScrollView, willDecelerate decelerate: Bool
    ) {
        if !decelerate {
            publicationScrollInteractionEnded()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        publicationScrollInteractionEnded()
    }

    func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
        layoutChrome()
        updateScrollChrome()
    }

}

extension UKSongsViewController.Presented {
    var isList: Bool {
        if case .list = self { true } else { false }
    }
}

extension UKSongsItem {
    var ukScrollReflowIdentifier: String {
        switch self {
        case let .notice(kind): "notice:\(kind)"
        case let .song(identifier): "song:\(identifier)"
        }
    }
}

#if DEBUG
/// Bounded Debug evidence for the real composited Songs cells during an animated list reflow.
@MainActor
private final class UKSongsReflowTraceView: UIView {
    static func makeIfEnabled() -> UKSongsReflowTraceView? {
        ProcessInfo.processInfo.environment["FST_DEBUG_SONGS_REFLOW_TRACE"] == "1"
            ? UKSongsReflowTraceView()
            : nil
    }

    private struct Frames: Equatable {
        let leading: CGRect
        let trailing: CGRect
    }

    private struct Sample {
        let elapsed: CFTimeInterval
        let frames: Frames
    }

    private let ticker = FrameTicker()
    private weak var leadingLayer: CALayer?
    private weak var trailingLayer: CALayer?
    private weak var tracedWindow: UIWindow?
    private var activeGeneration: Int?
    private var generation = 0
    private var startedAt: CFTimeInterval = 0
    private var target: Frames?
    private var samples: [Sample] = []
    private let maximumSamples = 120
    private let maximumDuration: CFTimeInterval = 2

    private init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        alpha = 0.02
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "fst.debug.songs-reflow-trace"
        accessibilityLabel = "Songs reflow trace"
        accessibilityValue = value(state: "idle")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Starts one trace immediately before the canonical collection layout animation.
    ///
    /// - Parameters:
    ///   - leading: The existing Fixture Orbit cell.
    ///   - trailing: The existing Fixture Pulse cell.
    func begin(leading: UKSongRowCell, trailing: UKSongRowCell) -> Int? {
        guard let window = leading.window, trailing.window === window,
              leading.layer.presentation() != nil, trailing.layer.presentation() != nil else { return nil }
        ticker.stop()
        generation += 1
        activeGeneration = generation
        leadingLayer = leading.layer
        trailingLayer = trailing.layer
        tracedWindow = window
        startedAt = CACurrentMediaTime()
        target = nil
        samples = []
        record(CACurrentMediaTime())
        accessibilityValue = value(state: "running")
        let generation = generation
        ticker.start { [weak self] timestamp in self?.tick(timestamp, generation: generation) }
        return generation
    }

    /// Records the model destination, then lets the next presented frame prove it settled.
    func finish(generation: Int, completed: Bool) {
        guard activeGeneration == generation else { return }
        guard completed, let target = modelFrames() else {
            end(state: "interrupted")
            return
        }
        self.target = target
        tick(CACurrentMediaTime(), generation: generation)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil, activeGeneration != nil { end(state: "interrupted") }
    }

    private func end(state: String) {
        ticker.stop()
        activeGeneration = nil
        accessibilityValue = value(state: state)
    }

    private func tick(_ timestamp: CFTimeInterval, generation: Int) {
        guard activeGeneration == generation else { return }
        record(timestamp)
        if let target, samples.last?.frames == target {
            end(state: "settled")
        } else if timestamp - startedAt >= maximumDuration || samples.count >= maximumSamples {
            end(state: "timed-out")
        }
    }

    private func record(_ timestamp: CFTimeInterval) {
        guard let frames = presentedFrames() else { return }
        guard frames != samples.last?.frames else { return }
        samples.append(Sample(elapsed: max(0, timestamp - startedAt), frames: frames))
    }

    private func presentedFrames() -> Frames? {
        guard let leading = leadingLayer?.presentation(),
              let trailing = trailingLayer?.presentation(),
              let window = tracedWindow?.layer.presentation() else { return nil }
        return convertedFrames(leading: leading, trailing: trailing, window: window)
    }

    private func modelFrames() -> Frames? {
        guard let leadingLayer, let trailingLayer, let window = tracedWindow?.layer else { return nil }
        return convertedFrames(leading: leadingLayer, trailing: trailingLayer, window: window)
    }

    private func convertedFrames(leading: CALayer, trailing: CALayer, window: CALayer) -> Frames {
        Frames(leading: leading.convert(leading.bounds, to: window),
               trailing: trailing.convert(trailing.bounds, to: window))
    }

    private func value(state: String) -> String {
        let targetValue = target.map(encode) ?? "none"
        let sampleValue = samples.map {
            "\(Int(($0.elapsed * 1_000).rounded()))@\(encode($0.frames))"
        }.joined(separator: "|")
        return [
            "format=songs-reflow-presentation-v1",
            "generation=\(generation)",
            "state=\(state)",
            "target=\(targetValue)",
            "samples=\(sampleValue)",
        ].joined(separator: ";")
    }

    private func encode(_ frames: Frames) -> String {
        "\(encode(frames.leading))/\(encode(frames.trailing))"
    }

    private func encode(_ frame: CGRect) -> String {
        [frame.minX, frame.minY, frame.width, frame.height]
            .map { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double($0)) }
            .joined(separator: ",")
    }
}
#endif

#endif
