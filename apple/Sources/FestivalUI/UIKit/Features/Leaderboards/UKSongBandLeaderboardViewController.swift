#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Song band leaderboard

/// `/songs/:songId/bands/:bandType` (ports ``SongBandLeaderboardContent``): a song's band
/// leaderboard as band score cards, the selected player's band pinned above the pager
/// (jump to its page when off-page, open the band when on it), and a Band Size page tool.
@MainActor
final class UKSongBandLeaderboardViewController: UKSongBoardViewController, UKPageMenuProviding {
    private struct RequestKey: Hashable {
        let bandType: BandType
        let page: Int
        let accountId: String?
    }

    private struct Shown {
        let key: RequestKey
        let payload: SongBandLeaderboardPayload
    }

    private var bandType: BandType
    private var page: Int
    private var state: RankLoadState<SongBandLeaderboardPayload> = .loading
    private var shown: Shown?
    private lazy var chromeGate = UKChromeRevealGate(owner: self)
    private var focus: SongBandRowFocus?
    private var focusPending: Bool
    private var loadTask: Task<Void, Never>?
    private let observations = UKObservationBag()
    private var lastAccount: String??
    private var lastFreshness: (Int?, Int?, SyncConnectivityState)?
    private var lastRevealedKey: String?
    private var syncObserver: UKSyncRefreshObserver?
    private lazy var profileAccess = UKLeaderboardProfileAccess(session: session) { [weak self] in
        self?.render(refreshReason: .backgroundSync)
    }
    private lazy var bandSizeRailItem = makeBandSizeItem()

    /// Creates the screen.
    ///
    /// - Parameters:
    ///   - context: The screen's context.
    ///   - song: The board's song.
    ///   - bandType: Band size key.
    ///   - page: One-based page to open.
    ///   - focus: Band row to highlight and bring into view, if any.
    init(context: UKContext, song: Song, bandType: String, page: Int, focus: SongBandRowFocus?) {
        self.bandType = BandType(rawValue: bandType) ?? .duets
        self.page = max(1, page)
        self.focus = focus
        focusPending = focus != nil
        super.init(
            context: context, song: song, idPrefix: "fst.song-band-leaderboard", spinnerLabel: "Loading band scores",
            spinnerIdentifier: "fst.song-band-leaderboard.loading"
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Derived

    private var requestKey: RequestKey {
        RequestKey(bandType: bandType, page: page, accountId: session.selectedPlayer?.accountId)
    }

    override var rowGap: CGFloat { 6 }
    override var rowInset: CGFloat { 0 }
    override var headerBottomInset: CGFloat { SongBoardHeaderLayout.bandBottomGap }
    override var captionText: String? { bandType.label }
    override var captionInstrument: Instrument? { nil }
    override var boardSubtitle: String? {
        SongLeaderboardBoardLine.totalText(
            totalEntries: chromePayload?.leaderboard.totalEntries,
            showsTotals: chromePayload?.leaderboard.showLeaderboardEntryTotals
        )
    }

    private var chromePayload: SongBandLeaderboardPayload? {
        guard let shown, shown.key.bandType == requestKey.bandType, shown.key.accountId == requestKey.accountId else { return nil }
        return shown.payload
    }

    private var footerEntry: SongBandLeaderboardEntry? {
        guard session.selectedPlayer != nil else { return nil }
        return chromePayload?.leaderboard.selectedEntry
    }

    private func isFocused(_ entry: SongBandLeaderboardEntry) -> Bool { focus?.matches(entry) == true }

    private func isHighlighted(_ entry: SongBandLeaderboardEntry, in leaderboard: SongBandLeaderboardResponse) -> Bool {
        isFocused(entry) || leaderboard.isSelected(entry)
    }

    // MARK: Lifecycle

    private var keepsBandSizeMenuAnchor: Bool {
        // A trailing pane needs fresh items when UIKit attaches its rail, or both actions can disappear.
        ukWindowLayout.sectionChrome.isVerticalBar && !ukIsSplitSubPage
    }

    override var ukPageTools: [UKPageTool] {
        let vertical = ukWindowLayout.sectionChrome.isVerticalBar
        let duo = vertical || ukWindowLayout.pose != .standard
        let item = keepsBandSizeMenuAnchor ? bandSizeRailItem : makeBandSizeItem()
        if duo {
            item.title = bandType.label
            item.tintColor = BrandUIColors.textPrimary
        }
        return [UKPageTool(
            order: PageToolOrder.primary,
            item: item,
            verticalBarPlacement: .bottomRail,
            showsTitleInBottomRow: true
        )]
    }
    override var ukChromeRevealGate: UKChromeRevealGate? { chromeGate }

    func populatePageMenu(_ state: inout PageToolMenuState) {
        state.bandSize = BandSizeMenuCommands(selected: bandType) { [weak self] size in
            self?.select(bandType: size)
        }
    }

    private func makeBandSizeItem() -> UIBarButtonItem {
        let item = UIBarButtonItem(
            title: "Band Size", image: UIImage(systemName: "person.3.fill"), primaryAction: nil, menu: bandTypeMenu()
        )
        item.accessibilityIdentifier = "fst.song-band-leaderboard.band-type-menu"
        item.accessibilityLabel = "Band size: \(bandType.label)"
        return item
    }

    private func bandTypeMenu() -> UIMenu {
        UKBoardMenus.bandTypeMenu(selected: bandType, idPrefix: "fst.song-band-leaderboard.band-type") { [weak self] size in
            self?.select(bandType: size)
        }
    }

    private func select(bandType size: BandType) {
        guard size != bandType else { return }
        bandType = size
        focusPending = false
        page = 1
        bandSizeRailItem.title = size.label
        bandSizeRailItem.menu = bandTypeMenu()
        bandSizeRailItem.accessibilityLabel = "Band size: \(size.label)"
        ukPageToolsDidChange()
        startLoad()
    }

    override func boardDidLoad() {
        updatePinnedTitle()
        boardView.gate.onChromeReveal = { [weak self] in self?.revealChromeIfReady() }
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .offlineData], view: view) { [weak self] in
            guard let self, self.shown != nil || self.state.isOfflineFailure else { return false }
            self.startLoad(background: true)
            return true
        }
        observations.observe { [weak self] in
            guard let self else { return }
            let id = session.selectedPlayer?.accountId
            _ = session.offlineDataSyncRevision
            let freshness = (
                session.publicationId,
                session.unresolvedPublicationId,
                session.dataRouter.connectivity
            )
            let accountChanged = lastAccount != .some(id)
            let first = lastAccount == nil
            lastAccount = .some(id)
            let freshnessChanged = lastFreshness.map { $0 != freshness } ?? false
            lastFreshness = freshness
            if accountChanged && !first {
                startLoad()
            } else if freshnessChanged, case .loaded = state {
                render(refreshReason: .backgroundSync)
            }
        }
        startLoad()
    }

    override func revealChanged() {
        render()
        revealChromeIfReady()
    }
    override func layoutKeyChanged() { render() }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncObserver?.viewWillAppear()
    }

    // MARK: Loading

    private func startLoad(background: Bool = false) {
        loadTask?.cancel()
        let requested = requestKey
        let boardChanged = shown != nil && chromePayload == nil
        if !background {
            prepareScrollForReload(boardChanged: boardChanged)
            state = .loading
            boardView.gate.update(key: requested, isLoading: true)
            render()
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let payload = try await session.songBandLeaderboard(
                    songId: song.songId, bandType: requested.bandType, page: requested.page, pageSize: 25,
                    accountId: requested.accountId
                )
                try Task.checkCancellation()
                guard requested == requestKey else { return }
                let corrected = min(max(1, requested.page), payload.leaderboard.pageCount)
                if corrected != requested.page {
                    page = corrected
                    startLoad()
                    return
                }
                shown = Shown(key: requested, payload: payload)
                state = .loaded(payload)
                boardView.gate.update(key: requested, isLoading: false)
                revealChromeIfReady()
                syncObserver?.flushIfNeeded()
                render(refreshReason: background ? .backgroundSync : .userIntentChange)
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard requested == requestKey else { return }
                if !background || shown == nil { state = .failed(ServiceIssue(error)) }
                boardView.gate.update(key: requested, isLoading: false)
                render(refreshReason: background ? .backgroundSync : .userIntentChange)
            }
        }
    }

    private func jump(to destination: Int, focusing entry: SongBandLeaderboardEntry) {
        focus = SongBandRowFocus(entry)
        focusPending = true
        page = max(1, destination)
        startLoad()
    }

    private func revealChromeIfReady() {
        chromeGate.revealIfReady(chromePayload != nil && showsResult && boardView.gate.showsContent)
    }

    // MARK: Render

    private func footerColumns() -> LeaderboardRowColumns {
        let row = footerEntry.map { [$0.footerLeaderboardEntry] } ?? []
        let columns = LeaderboardRowColumns.fit(
            .songLeaderboard, width: Double(boardView.bounds.width), ranks: row.map(\.rank), scores: row.map(\.score)
        )
        let bandRows = chromePayload.map { payload in
            payload.leaderboard.entries.map {
                SongBandNameRow(members: $0.members, emphasized: isHighlighted($0, in: payload.leaderboard))
            }
        } ?? []
        return fittingSplitNames(
            columns, names: row.map { RankingRowName(name: SongLeaderboardEntryRow.displayName($0), emphasized: true) },
            template: row.first, bandRows: bandRows, starsAfterScore: true
        )
    }

    private func render(refreshReason: InPlaceRefreshReason = .userIntentChange) {
        guard isViewLoaded else { return }
        let columns = footerColumns()
        updatePinnedTitle()
        var heads: [(id: String, view: UIView)] = []
        var rows: [(id: String, row: UKLeaderboardRow)] = []
        var tails: [(id: String, view: UIView)] = []
        let loaded = shown.flatMap { $0.key.bandType == bandType ? $0.payload.leaderboard : nil }
        if let header = makeHeader(
            instrument: nil,
            text: SongLeaderboardBoardLine.text(
                name: bandType.label, totalEntries: loaded?.totalEntries, showsTotals: loaded?.showLeaderboardEntryTotals
            ),
            identifier: "fst.song-band-leaderboard.header"
        ) {
            heads.append(("header", header))
        }
        var shownPayload: SongBandLeaderboardPayload?
        switch state {
        case .loading:
            heads.append(("result", resultArea(nil)))
        case let .failed(issue):
            let status = UKServiceStatusView(issue, title: "Band scores unavailable", retry: { [weak self] in self?.startLoad() }, navigator: context.navigator, onViewTop: { [weak self] in self?.page = 1; self?.startLoad() })
            heads.append(("result", resultArea(showsResult ? status : nil)))
        case let .loaded(payload):
            if showsResult {
                shownPayload = payload
                if let disclosure = RankingBoardDisclosure.resolve(
                    isStale: payload.isStale,
                    provenPublicationId: payload.publicationId,
                    observedPublicationId: payload.observedPublicationId,
                    sessionPublicationId: session.publicationId,
                    sessionUnresolvedPublicationId: session.unresolvedPublicationId,
                    isOffline: session.dataRouter.connectivity == .offline,
                    identifier: "fst.song-band-leaderboard.board-stale",
                    content: .scores
                ) {
                    heads.insert((
                        "board-stale",
                        UKFreshnessDisclosureView(
                            message: disclosure.message,
                            symbol: disclosure.symbol,
                            identifier: "fst.song-band-leaderboard.board-stale"
                        )
                    ), at: 0)
                }
                profileAccess.update(bands: payload.leaderboard.entries.map { ($0.bandId, bandType, $0.teamKey) })
                if payload.leaderboard.entries.isEmpty {
                    let empty = UKEmptyStateView(
                        "No band scores found",
                        subtitle: "No \(bandType.label.lowercased()) scores have been recorded for this song yet.",
                        placement: .inline, identifier: "fst.song-band-leaderboard.empty"
                    )
                    heads.append(("empty", empty))
                }
                let entries = payload.leaderboard.entries.map { entry in
                    (entry: entry, highlighted: isHighlighted(entry, in: payload.leaderboard))
                }
                let footerLayout = UKSongBandScoreFooterView.layout(
                    for: entries, cardWidth: boardView.narrowestRowWidth, traits: boardView.traitCollection
                )
                for (entry, highlighted) in entries {
                    let route = SongBandRowNavigation.bandRoute(entry)
                    let allowed = profileAccess.allowsBand(entry.bandId, type: bandType, team: entry.teamKey)
                    let model = UKSongBandCardView.Model(
                        entry: entry, highlighted: highlighted, identifier: "fst.song-band-leaderboard.row.\(entry.id)",
                        route: route,
                        footerLayout: footerLayout, allowsBand: allowed
                    )
                    rows.append((entry.id, UKLeaderboardRow(
                        kind: .songBand, make: { UKSongBandCardView() }, apply: { ($0 as? UKSongBandCardView)?.apply(model) },
                        isSelectedBand: highlighted, onTap: allowed ? { [weak self] in self?.context.navigator?.push(route) } : nil
                    )))
                }
            } else {
                heads.append(("result", resultArea(nil)))
            }
        }
        let footer = footerEntry.map { makeFooter($0, columns: columns) }
        let pinned = footer.map { pins($0) } ?? true
        if let footer, !pinned, shownPayload != nil { tails.append(("footer", footer)) }
        boardView.setContent(
            headViews: heads, rowItems: rows, tailViews: tails,
            keepingHeadUnderBar: headerHidden ? "header" : nil, refreshReason: refreshReason
        )
        applyChrome(
            footer: footer, pinned: pinned,
            pagerState: chromePayload.map { RankingsPagerState(page: page, totalPages: $0.leaderboard.pageCount) }
        ) { [weak self] destination in
            self?.focusPending = false
            self?.page = destination
            self?.startLoad()
        }
        if let shownPayload { rowsRevealed(shownPayload) }
    }

    private func rowsRevealed(_ payload: SongBandLeaderboardPayload) {
        let key = "\(bandType.rawValue):\(page):\(payload.leaderboard.entries.first?.id ?? "")"
        guard key != lastRevealedKey else { return }
        boardView.fadeInRows(retainingHead: lastRevealedKey != nil)
        lastRevealedKey = key
        let entries = payload.leaderboard.entries
        if focusPending {
            guard let index = entries.firstIndex(where: isFocused) else {
                focusPending = false
                return
            }
            reveal(rowID: entries[WideColumns.rowStart(of: index, columns: boardView.columns)].id) { [weak self] in
                self?.focusPending = false
            }
        } else {
            landOnPage(firstRowID: entries.first?.id)
        }
    }

    private func footerAction(for entry: SongBandLeaderboardEntry) -> SelectedRowAction {
        if case let .loaded(payload) = state {
            return SongBandRowNavigation.footerAction(for: entry, pageEntries: payload.leaderboard.entries)
        }
        let pageSize = SongBandRowNavigation.pageSize
        return SelectedRowAction.footer(
            rank: entry.rank,
            isVisible: entry.rank > 0 && LeaderboardPaging.page(forRank: entry.rank, pageSize: pageSize) == page,
            pageSize: pageSize
        )
    }

    private func makeFooter(_ entry: SongBandLeaderboardEntry, columns: LeaderboardRowColumns) -> UIView {
        let action = footerAction(for: entry)
        let row = UKSongScoreRowView()
        row.apply(UKSongScoreRowView.Model(
            entry: entry.footerLeaderboardEntry, isPlayer: true, currentSeason: session.catalogCurrentSeason,
            starsAfterScore: true, columns: columns, identifier: "fst.song-band-leaderboard.footer-row"
        ))
        let footer = UKPinnedFooterView()
        switch action {
        case .openProfile:
            footer.setButton(
                row: row, containerIdentifier: "fst.song-band-leaderboard.spotlight-footer",
                buttonIdentifier: "fst.song-band-leaderboard.spotlight-open", label: action.footerLabel(for: .band, rank: entry.rank)
            )
            footer.onTap = { [weak self] in self?.context.navigator?.push(SongBandRowNavigation.bandRoute(entry)) }
        case let .jump(destination):
            footer.setButton(
                row: row, containerIdentifier: "fst.song-band-leaderboard.spotlight-footer",
                buttonIdentifier: "fst.song-band-leaderboard.spotlight-jump", label: action.footerLabel(for: .band, rank: entry.rank)
            )
            footer.setJumpEnabled(session.dataRouter.allowsSpotlight(rank: entry.rank))
            footer.onTap = { [weak self] in
                guard self?.session.dataRouter.allowsSpotlight(rank: entry.rank) == true else { return }
                self?.jump(to: destination, focusing: entry)
            }
        }
        return footer
    }
}
#endif
