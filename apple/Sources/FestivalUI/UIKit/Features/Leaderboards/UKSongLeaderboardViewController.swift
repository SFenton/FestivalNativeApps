#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Solo song leaderboard

/// `/songs/:songId/:instrument` (ports ``SoloLeaderboardScreen``): one 25-row page of a
/// song's Solo board under the song header, the selected player's footer and the pager
/// pinned over the bottom edge, one-based paging that updates the route.
@MainActor
final class UKSongLeaderboardViewController: UKSongBoardViewController {
    private struct RequestKey: Hashable {
        let page: Int

        let leeway: Double?
    }

    private let instrument: Instrument
    private var page: Int
    private var state: SoloLeaderboardScreen.LoadState = .loading
    private var shownPayload: LeaderboardPayload?
    private var shownRequest: RequestKey?
    private var scoreWidths = LeaderboardRowColumns.PagedSongScoreWidths()
    private var focusPending: Bool
    private var loadTask: Task<Void, Never>?
    private var lastRequest: RequestKey?
    private let observations = UKObservationBag()
    private var syncObserver: UKSyncRefreshObserver?
    private lazy var profileAccess = UKLeaderboardProfileAccess(session: session) { [weak self] in
        self?.render(refreshReason: .backgroundSync)
    }

    /// Creates the screen.
    ///
    /// - Parameters:
    ///   - context: The screen's context.
    ///   - song: The board's song.
    ///   - instrument: The chart.
    ///   - page: One-based page to open.
    ///   - focusSelected: Bring the selected player's row into view once the page loads.
    init(context: UKContext, song: Song, instrument: Instrument, page: Int, focusSelected: Bool) {
        self.instrument = instrument
        self.page = max(1, page)
        focusPending = focusSelected
        super.init(
            context: context, song: song, idPrefix: "fst.song-leaderboard", spinnerLabel: "Loading leaderboard",
            spinnerIdentifier: "fst.song-leaderboard.loading"
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Derived

    private var filterInvalidScores: Bool { UKSettings.bool("fst.settings.filterInvalidScores", default: false) }
    private var leeway: Double { UserDefaults.standard.object(forKey: "fst.settings.leeway") as? Double ?? 1.0 }

    private var requestKey: RequestKey {
        RequestKey(
            page: page,
            leeway: filterInvalidScores ? (leeway * 10).rounded() / 10 : nil
        )
    }

    override var captionText: String? { instrument.label }
    override var captionInstrument: Instrument? { instrument }
    override var boardSubtitle: String? {
        guard let shownPayload else { return nil }
        return SongLeaderboardBoardLine.totalText(
            totalEntries: shownPayload.leaderboard.totalEntries,
            showsTotals: shownPayload.leaderboard.showLeaderboardEntryTotals
        )
    }

    private var loadedPayload: LeaderboardPayload? {
        if case let .loaded(payload) = state { return payload }
        return nil
    }

    private var failedIssue: ServiceIssue? {
        if case let .failed(issue) = state { return issue }
        return nil
    }

    private func isSelectedAccount(_ accountId: String) -> Bool {
        guard let selected = session.selectedPlayer?.accountId else { return false }
        return selected.caseInsensitiveCompare(accountId) == .orderedSame
    }

    // MARK: Lifecycle

    override func boardDidLoad() {
        updatePinnedTitle()
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .offlineData], view: view) { [weak self] in
            guard let self, self.shownPayload != nil || self.failedIssue?.isOfflineUnavailable == true || self.failedIssue == .offline else { return false }
            self.startLoad(background: true)
            return true
        }
        observations.observe { [weak self] in
            guard let self else { return }
            _ = session.selectedPlayer?.accountId
            _ = session.selectedPlayerScores.count
            if isViewLoaded { render() }
        }
        startLoad()
    }

    override func settingsChanged() {
        if requestKey != lastRequest { startLoad() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncObserver?.viewWillAppear()
    }

    override func revealChanged() { render() }

    override func layoutKeyChanged() { render() }

    // MARK: Loading

    private func startLoad(background: Bool = false) {
        loadTask?.cancel()
        let requested = requestKey
        lastRequest = requested
        if !background {
            prepareScrollForReload()
            state = .loading
            boardView.gate.update(key: requested, isLoading: true)
            render()
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let payload = try await session.leaderboard(
                    songId: song.songId, instrument: instrument, page: requested.page, leeway: requested.leeway
                )
                // The board opens with the selected player's own row (`load-transition` R21).
                if shownPayload == nil { await session.awaitSelectedScores() }
                try Task.checkCancellation()
                guard requested == requestKey else { return }
                let corrected = LeaderboardPaging.corrected(requested: requested.page, totalPages: payload.leaderboard.pageCount)
                if corrected != requested.page {
                    move(to: corrected)
                    return
                }
                if shownRequest?.leeway != requested.leeway {
                    scoreWidths = .init()
                }
                shownRequest = requested
                scoreWidths.include(payload.leaderboard.entries, totalEntries: payload.leaderboard.totalEntries)
                shownPayload = payload
                state = .loaded(payload)
                boardView.gate.update(key: requested, isLoading: false)
                render(refreshReason: background ? .backgroundSync : .userIntentChange)
                syncObserver?.flushIfNeeded()
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard requested == requestKey else { return }
                if !background || shownPayload == nil { state = .failed(ServiceIssue(error)) }
                boardView.gate.update(key: requested, isLoading: false)
                render(refreshReason: background ? .backgroundSync : .userIntentChange)
            }
        }
    }

    /// Changes the visible page without replacing the route selected in the split.
    ///
    /// - Parameters:
    ///   - destination: One-based page.
    ///   - focusSelected: Bring the selected player's row into view once it loads.
    private func move(to destination: Int, focusSelected: Bool = false) {
        focusPending = focusSelected
        page = destination
        startLoad()
    }

    // MARK: Selected player

    private func selectedPlayerEntry() -> LeaderboardEntry? {
        guard let selected = session.selectedPlayer,
              session.hasCurrentPlayerScores(forCatalogue: shownPayload?.observedPublicationId ?? session.publicationId),
              let score = session.selectedPlayerScores[song.songId]?[instrument],
              let rank = score.rank else { return nil }
        return LeaderboardEntry(
            accountId: selected.accountId, displayName: selected.displayName, score: score.score, rank: rank, localRank: nil,
            accuracy: score.accuracy, isFullCombo: score.isFullCombo, stars: score.stars, season: score.season,
            difficulty: score.difficulty
        )
    }

    private func sectionColumns(_ payload: LeaderboardPayload) -> LeaderboardRowColumns {
        let entries = payload.leaderboard.entries
        let selected = selectedPlayerEntry()
        let rows = entries + [selected].compactMap { $0 }
        let width = Double(WideColumns.columnPageWidth(boardView.bounds.width, columns: boardView.columns))
        let columns = selected.map { scoreWidths.fit(width: width, selected: $0) }
            ?? LeaderboardRowColumns.fit(.songLeaderboard, width: width, ranks: entries.map(\.rank), scores: entries.map(\.score))
        return fittingSplitNames(
            columns,
            names: rows.map { RankingRowName(name: SongLeaderboardEntryRow.displayName($0), emphasized: isSelectedAccount($0.accountId)) },
            template: rows.first
        )
    }

    private func playerRoute(for entry: LeaderboardEntry) -> AppRoute {
        if let selected = session.selectedPlayer, selected.accountId == entry.accountId { return .statistics }
        return .player(accountId: entry.accountId, displayName: entry.displayName)
    }

    // MARK: Render

    private func render(refreshReason: InPlaceRefreshReason = .userIntentChange) {
        guard isViewLoaded else { return }
        updatePinnedTitle()
        guard let shown = shownPayload else {
            // The first page has not loaded: failure shows alone.
            if case let .failed(issue) = state, showsResult {
                showStatus(UKServiceStatusView(issue, title: "Leaderboard unavailable", retry: { [weak self] in self?.startLoad() }, navigator: context.navigator, onViewTop: { [weak self] in self?.move(to: 1) }))
            } else {
                showStatus(nil)
            }
            boardView.setContent(headViews: [], rowItems: [])
            applyChrome(footer: nil, pinned: true, pagerState: nil) { _ in }
            return
        }
        showStatus(nil)
        let rowsPayload = showsResult ? loadedPayload : nil
        profileAccess.update(players: rowsPayload?.leaderboard.entries.map(\.accountId) ?? [])
        let columns = sectionColumns(shown)
        var heads: [(id: String, view: UIView)] = []
        var rows: [(id: String, row: UKLeaderboardRow)] = []
        var tails: [(id: String, view: UIView)] = []
        if shown.isStale {
            heads.append(("banner", UKFreshnessDisclosureView(
                message: OfflineDisclosure.label(.scores, publicationId: shown.publicationId), symbol: "wifi.slash",
                identifier: "fst.song-leaderboard.board-stale"
            )))
        }
        let total = shown.leaderboard.totalEntries
        let totals = shown.leaderboard.showLeaderboardEntryTotals
        if let header = makeHeader(
            instrument: instrument,
            text: SongLeaderboardBoardLine.text(name: instrument.label, totalEntries: total, showsTotals: totals),
            identifier: "fst.song-leaderboard.header"
        ) {
            heads.append(("header", header))
        }
        if rowsPayload == nil {
            let status = (showsResult ? failedIssue : nil).map { issue in
                UKServiceStatusView(issue, title: "Leaderboard unavailable", retry: { [weak self] in self?.startLoad() }, navigator: context.navigator, onViewTop: { [weak self] in self?.move(to: 1) }) as UIView
            }
            heads.append(("result", resultArea(status)))
        }
        for entry in rowsPayload?.leaderboard.entries ?? [] {
            let route = playerRoute(for: entry)
            let allowed = !entry.accountId.isEmpty && profileAccess.allowsPlayer(entry.accountId)
            let open: (() -> Void)? = allowed ? { [weak self] in self?.context.navigator?.push(route) } : nil
            let model = UKSongScoreRowView.Model(
                entry: entry, isPlayer: isSelectedAccount(entry.accountId), currentSeason: session.catalogCurrentSeason,
                columns: columns, identifier: "fst.song-leaderboard.row.\(entry.accountId)", onOpen: open, showsChevron: allowed
            )
            rows.append((entry.id, UKLeaderboardRow(
                kind: .song, make: { UKSongScoreRowView() }, apply: { ($0 as? UKSongScoreRowView)?.apply(model) },
                isSelectedBand: false, onTap: open
            )))
        }
        let footer = makeFooter(columns: columns)
        let pinned = footer.map { pins($0) } ?? true
        if let footer, !pinned, rowsPayload != nil { tails.append(("footer", footer)) }
        boardView.setContent(
            headViews: heads, rowItems: rows, tailViews: tails,
            keepingHeadUnderBar: headerHidden ? "header" : nil, refreshReason: refreshReason
        )
        applyChrome(
            footer: footer, pinned: pinned, pagerState: RankingsPagerState(page: page, totalPages: shown.leaderboard.pageCount)
        ) { [weak self] destination in self?.move(to: destination) }
        if let rowsPayload, showsResult { rowsRevealed(rowsPayload) }
    }

    private var lastRevealedKey: String?

    private func rowsRevealed(_ payload: LeaderboardPayload) {
        let key = "\(page):\(payload.leaderboard.entries.first?.accountId ?? "")"
        guard key != lastRevealedKey else { return }
        boardView.fadeInRows(retainingHead: lastRevealedKey != nil)
        lastRevealedKey = key
        if focusPending {
            let entries = payload.leaderboard.entries
            guard let index = entries.firstIndex(where: { isSelectedAccount($0.accountId) }) else {
                focusPending = false
                return
            }
            reveal(rowID: entries[WideColumns.rowStart(of: index, columns: boardView.columns)].id) { [weak self] in
                self?.focusPending = false
            }
        } else {
            landOnPage(firstRowID: payload.leaderboard.entries.first?.id)
        }
    }

    // MARK: Footer

    private func makeFooter(columns: LeaderboardRowColumns) -> UIView? {
        guard let selected = session.selectedPlayer, let entry = selectedPlayerEntry() else { return nil }
        let rank = entry.rank
        let isVisible = LeaderboardPaging.isSelectedOnPage(
            accountId: selected.accountId, rank: rank, page: page, pageSize: 25,
            entries: loadedPayload?.leaderboard.entries.map(\.accountId)
        )
        let action = SelectedRowAction.footer(rank: rank, isVisible: isVisible, pageSize: 25)
        let row = UKSongScoreRowView()
        row.apply(UKSongScoreRowView.Model(
            entry: entry, isPlayer: true, currentSeason: session.catalogCurrentSeason, columns: columns,
            identifier: "fst.song-leaderboard.footer-row.\(entry.accountId)"
        ))
        let footer = UKPinnedFooterView()
        switch action {
        case .openProfile:
            footer.setButton(
                row: row, containerIdentifier: "fst.song-leaderboard.spotlight-footer",
                buttonIdentifier: "fst.song-leaderboard.spotlight-open", label: action.footerLabel(for: .player, rank: rank)
            )
            footer.onTap = { [weak self] in self?.context.navigator?.push(.statistics) }
        case let .jump(destination):
            footer.setButton(
                row: row, containerIdentifier: "fst.song-leaderboard.spotlight-footer",
                buttonIdentifier: "fst.song-leaderboard.spotlight-jump", label: action.footerLabel(for: .player, rank: rank)
            )
            footer.setJumpEnabled(session.dataRouter.allowsSpotlight(rank: rank))
            footer.onTap = { [weak self] in
                guard self?.session.dataRouter.allowsSpotlight(rank: rank) == true else { return }
                self?.move(to: destination, focusSelected: true)
            }
        }
        return footer
    }
}
#endif
