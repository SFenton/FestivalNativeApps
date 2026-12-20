#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Full Rankings

/// `/leaderboards/all` (ports ``FullRankingsScreen``): paginated global rankings for one
/// instrument (or a within-group combo) and metric, 25 rows a page, the selected player's
/// row pinned above the pager on every page, instrument and Rank By page tools.
@MainActor
final class UKFullRankingsViewController: UIViewController, UKPageToolsProviding, UKPageMenuProviding {
    private struct BoardSummary: Equatable {
        let totalAccounts: Int
        let totalPages: Int
    }

    private struct RequestKey: Hashable {
        let instrument: Instrument
        let rankBy: RankingMetric
        let page: Int
    }

    /// Rows per page (web `PAGE_SIZE`).
    static let pageSize = FullRankingsScreen.pageSize

    private let context: UKContext
    private var session: FestivalSession { context.session }
    private let combo: RankingCombo?
    private var instrument: Instrument
    private var selectedRankBy: RankingMetric
    private var page: Int
    private var state: RankLoadState<RankingsPayload> = .loading
    private var board: BoardSummary?
    private lazy var chromeGate = UKChromeRevealGate(owner: self)
    private var spotlightState: RankLoadState<PlayerInstrumentRankingPayload> = .loading
    private var shownEntries: [AccountRankingEntry]?
    private var focusPending: Bool
    private var loadTask: Task<Void, Never>?
    private var spotlightTask: Task<Void, Never>?
    private let boardView: UKBoardView
    private let observations = UKObservationBag()
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    private var titleView: UIView?
    private var pageTopScrollEdge: UKScrollEdge?
    private var lastSelectedID: String??
    private var lastFreshness: (Int?, Int?, SyncConnectivityState)?
    private var lastFitKey = ""
    private var selectedRowHeight: CGFloat = 0
    private var pager: UKRankingsPagerView?
    private var coveredPosition: (key: RequestKey, viewport: CGSize, offset: CGPoint)?
    private var syncObserver: UKSyncRefreshObserver?
    private lazy var profileAccess = UKLeaderboardProfileAccess(session: session) { [weak self] in
        self?.render(refreshReason: .backgroundSync)
    }

    /// Creates the screen for an instrument's board.
    ///
    /// - Parameters:
    ///   - context: The screen's context.
    ///   - instrument: Chart being ranked.
    ///   - rankBy: Ranking metric raw value.
    ///   - page: 1-based page to open on.
    ///   - focusSelected: Bring the selected player's row into view once shown.
    convenience init(context: UKContext, instrument: Instrument, rankBy: String, page: Int, focusSelected: Bool) {
        self.init(
            context: context, combo: nil, instrument: instrument, rankBy: rankBy, page: page, focusSelected: focusSelected
        )
    }

    /// Creates the screen for a combo's board (issue #602).
    ///
    /// - Parameters:
    ///   - context: The screen's context.
    ///   - combo: The within-group combo being ranked.
    ///   - rankBy: Ranking metric raw value.
    ///   - page: 1-based page to open on.
    ///   - focusSelected: Bring the selected player's row into view once shown.
    convenience init(context: UKContext, combo: RankingCombo, rankBy: String, page: Int, focusSelected: Bool) {
        self.init(
            context: context, combo: combo, instrument: combo.instruments.first ?? .lead, rankBy: rankBy, page: page,
            focusSelected: focusSelected
        )
    }

    private init(context: UKContext, combo: RankingCombo?, instrument: Instrument, rankBy: String, page: Int, focusSelected: Bool) {
        self.context = context
        self.combo = combo
        self.instrument = instrument
        selectedRankBy = RankingMetric(rawValue: rankBy) ?? .totalscore
        self.page = max(1, page)
        focusPending = focusSelected
        boardView = UKBoardView(
            gateKey: RequestKey(instrument: instrument, rankBy: .totalscore, page: 1), isLoading: true,
            spinnerLabel: "Loading rankings", spinnerIdentifier: "fst.full-rankings.loading",
            retainsFrame: false, shell: context.shell
        )
        super.init(nibName: nil, bundle: nil)
        gateKeyInitialize()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    private func gateKeyInitialize() {
        boardView.gate.update(key: requestKey, isLoading: true)
    }

    // MARK: Derived

    private var experimental: Bool { UKSettings.bool(ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue) }
    private var rankBy: RankingMetric { selectedRankBy.coerced(experimentalRanks: experimental) }
    private var scope: RankingScope { combo.map(RankingScope.combo) ?? .instrument(instrument) }
    private var pageTitle: String { combo.map(FullRankingsScreen.title(for:)) ?? FullRankingsScreen.title(for: instrument) }
    private var requestKey: RequestKey { RequestKey(instrument: instrument, rankBy: rankBy, page: page) }

    private var visibleInstruments: [Instrument] {
        let shown = UKSettings.visibleInstruments()
        return Instrument.allCases.filter { shown.contains($0) || $0 == instrument }
    }

    private func isSelectedAccount(_ accountId: String) -> Bool {
        guard let selected = session.selectedPlayer?.accountId else { return false }
        return selected.caseInsensitiveCompare(accountId) == .orderedSame
    }

    /// Opens a player without letting the folded board lose its on-screen position.
    private func openProfile(_ route: AppRoute) {
        guard let navigator = context.navigator else { return }
        if ukWindowLayout.pose == .folded {
            let list = boardView.collectionView
            coveredPosition = (requestKey, list.bounds.size, list.contentOffset)
            list.ukScrollReflowIntentDidChange()
        }
        navigator.push(route)
    }

    // MARK: Lifecycle

    override func loadView() { view = boardView }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        ukInstallAccountItems()
        ukSetPageTitle(
            pageTitle, mode: .inline, titleIcon: combo == nil ? instrument : nil,
            titleIdentifier: "fst.full-rankings.pane-title"
        )
        setContentScrollView(boardView.collectionView, for: .top)
        ukRegisterScrollReflow(boardView.collectionView, source: boardView)
        pageTopScrollEdge = UKScrollEdge(scrollView: boardView.collectionView)
        boardView.collectionView.accessibilityIdentifier = "fst.full-rankings.rows"
        #if DEBUG
        if ProcessInfo.processInfo.environment["FST_DEBUG_RANKINGS_VIEWPORT"] == "1" {
            installLoadingViewportProbe()
        }
        #endif
        boardView.columnsProvider = { [weak self] width in
            guard let self else { return 1 }
            return WideColumns.count(layout: ukLayout, size: CGSize(width: width, height: boardView.bounds.height), subPage: ukIsSplitSubPage)
        }
        boardView.onLayout = { [weak self] in self?.layoutChanged() }
        boardView.fadeContentOnReveal()
        boardView.rowsInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: UKLeaderboardMetrics.rowGap, trailing: 16)
        boardView.headInsets = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 0, trailing: 16)
        boardView.tailInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: UKLeaderboardMetrics.rowGap, trailing: 16)
        settingsObserver = NotificationCenter.default.addObserver(forName: UKSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        boardView.gate.onChromeReveal = { [weak self] in self?.revealChromeIfReady() }
        observations.observe { [weak self] in
            guard let self else { return }
            let id = session.selectedPlayer?.accountId
            selectedPlayerChanged(id)
        }
        observations.observe { [weak self] in
            guard let self else { return }
            let publication = session.publicationId
            let unresolved = session.unresolvedPublicationId
            _ = session.offlineDataSyncRevision
            let connectivity = session.dataRouter.connectivity
            if lastFreshness?.0 != publication || lastFreshness?.1 != unresolved || lastFreshness?.2 != connectivity {
                let first = lastFreshness == nil
                lastFreshness = (publication, unresolved, connectivity)
                if !first { render(refreshReason: .backgroundSync) }
            }
        }
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .offlineData], view: view) { [weak self] in
            guard let self, self.shownEntries != nil || self.state.isOfflineFailure else { return false }
            self.startLoad(background: true)
            self.startSpotlight(background: true)
            return true
        }
        lastRankBy = rankBy
        startLoad()
        startSpotlight()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        syncObserver?.viewWillAppear()
        guard let position = coveredPosition else { return }
        coveredPosition = nil
        guard ukWindowLayout.pose == .folded, position.key == requestKey else { return }
        let list = boardView.collectionView
        boardView.layoutIfNeeded()
        guard position.viewport == list.bounds.size else { return }
        // The native rail's top inset can adjust the hidden scroll view by one bar height.
        // Put the same rows back in place before the incoming page is drawn.
        list.setContentOffset(position.offset, animated: false)
    }

    #if DEBUG
    /// Reports the usable pane independently of the spinner that it contains.
    private func installLoadingViewportProbe() {
        let probe = UIView()
        probe.translatesAutoresizingMaskIntoConstraints = false
        probe.isUserInteractionEnabled = false
        probe.isAccessibilityElement = true
        probe.accessibilityLabel = "Full Rankings loading viewport"
        probe.accessibilityIdentifier = "fst.full-rankings.debug.loading-viewport"
        boardView.gate.addSubview(probe)
        let usable = boardView.gate.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            probe.leadingAnchor.constraint(equalTo: usable.leadingAnchor),
            probe.trailingAnchor.constraint(equalTo: usable.trailingAnchor),
            probe.topAnchor.constraint(equalTo: usable.topAnchor),
            probe.bottomAnchor.constraint(equalTo: usable.bottomAnchor),
        ])
    }
    #endif

    // MARK: Page tools

    private var instrumentItem: UIBarButtonItem?
    private var rankByItem: UIBarButtonItem?

    func populatePageMenu(_ state: inout PageToolMenuState) {
        state.rankBy = RankByMenuCommands(
            options: RankByMenuCommands.accountOptions(experimentalRanks: experimental), selected: rankBy.rawValue
        ) { [weak self] id in
            if let metric = RankingMetric(rawValue: id) { self?.select(rankBy: metric) }
        }
        if combo == nil {
            state.instrument = InstrumentMenuCommands(
                options: InstrumentMenuCommands.options(for: visibleInstruments), selected: instrument.rawValue
            ) { [weak self] id in
                if let chart = Instrument(rawValue: id) { self?.select(instrument: chart) }
            }
        }
    }

    var ukPageTools: [UKPageTool] {
        var tools: [UKPageTool] = []
        if combo == nil {
            let item = UKBoardMenus.instrumentItem(
                selected: instrument, choices: visibleInstruments, identifier: "fst.full-rankings.instrument-menu"
            ) { [weak self] chart in self?.select(instrument: chart) }
            tools.append(UKPageTool(
                order: PageToolOrder.primary,
                item: item,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ))
        }
        if experimental {
            let item = UKBoardMenus.rankByItem(selection: selectedRankBy, experimental: experimental) { [weak self] metric in
                self?.select(rankBy: metric)
            }
            tools.append(UKPageTool(
                order: PageToolOrder.secondary,
                item: item,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ))
        }
        return tools
    }
    var ukChromeRevealGate: UKChromeRevealGate? { chromeGate }

    // MARK: Selection

    private var lastRankBy: RankingMetric?

    private func select(instrument chart: Instrument) {
        guard chart != instrument else { return }
        instrument = chart
        resetBoard()
        ukPageToolsDidChange()
        startLoad()
        startSpotlight()
    }

    private func select(rankBy metric: RankingMetric) {
        guard metric != selectedRankBy else { return }
        selectedRankBy = metric
        PagePreferenceStore().set(PagePreferences.leaderboardsRankBy, metric)
        rankByChanged()
    }

    private func rankByChanged() {
        guard lastRankBy != rankBy else { return }
        lastRankBy = rankBy
        resetBoard()
        ukPageToolsDidChange()
        startLoad()
        if combo != nil { startSpotlight() }
    }

    private var lastToolsKey = ""

    private func settingsChanged() {
        rankByChanged()
        let key = "\(experimental)|\(visibleInstruments.map(\.rawValue))"
        if key != lastToolsKey {
            lastToolsKey = key
            ukPageToolsDidChange()
        }
    }

    private func resetBoard() {
        page = 1
        focusPending = false
        board = nil
        shownEntries = nil
    }

    private func go(to destination: Int) {
        guard destination != page else { return }
        page = destination
        startLoad()
    }

    private func selectedPlayerChanged(_ id: String?) {
        guard lastSelectedID != .some(id) else { return }
        let first = lastSelectedID == nil
        lastSelectedID = .some(id)
        if !first {
            startSpotlight()
            render()
        }
    }

    // MARK: Loading

    private func startLoad(background: Bool = false) {
        loadTask?.cancel()
        let requested = requestKey
        if !background {
            state = .loading
            render()
            boardView.reserveChromeForLoading()
            boardView.gate.update(key: requested, isLoading: true)
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let payload = try await session.rankings(
                    scope: scope, rankBy: requested.rankBy, page: requested.page, pageSize: Self.pageSize
                )
                try Task.checkCancellation()
                guard requested == requestKey else { return }
                let servedPage = max(1, payload.rankings.page)
                let corrected = min(servedPage, max(1, payload.rankings.pageCount))
                if servedPage != requested.page {
                    page = servedPage
                    board = BoardSummary(totalAccounts: payload.rankings.totalAccounts, totalPages: payload.rankings.pageCount)
                    shownEntries = payload.rankings.entries
                    state = .loaded(payload)
                    boardView.gate.syncKeyWithoutReload(requestKey)
                    if !background { boardView.gate.update(key: requestKey, isLoading: false) }
                    revealChromeIfReady()
                    syncObserver?.flushIfNeeded()
                    render(refreshReason: background ? .backgroundSync : .userIntentChange)
                    revealFocusIfNeeded(payload)
                    let focused = UKAccessibility.isVoiceOverRunning() ? UKAccessibility.focusedVoiceOverElement() as? UIView : nil
                    UKAccessibility.post(
                        focused.map({ $0.isDescendant(of: boardView) }) == true ? .pageScrolled : .layoutChanged,
                        argument: focused.map({ $0.isDescendant(of: boardView) }) == true ? "Page \(servedPage)" : nil
                    )
                    return
                } else if corrected != requested.page {
                    page = corrected
                    startLoad()
                    return
                }
                board = BoardSummary(totalAccounts: payload.rankings.totalAccounts, totalPages: payload.rankings.pageCount)
                shownEntries = payload.rankings.entries
                state = .loaded(payload)
                boardView.gate.update(key: requested, isLoading: false)
                revealChromeIfReady()
                syncObserver?.flushIfNeeded()
                render(refreshReason: background ? .backgroundSync : .userIntentChange)
                revealFocusIfNeeded(payload)
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard requested == requestKey else { return }
                if !background || shownEntries == nil { state = .failed(ServiceIssue(error)) }
                boardView.gate.update(key: requested, isLoading: false)
                render(refreshReason: background ? .backgroundSync : .userIntentChange)
            }
        }
    }

    private func startSpotlight(background: Bool = false) {
        spotlightTask?.cancel()
        guard let accountId = session.selectedPlayer?.accountId else {
            spotlightState = .loading
            return
        }
        if !background { spotlightState = .loading }
        spotlightTask = Task { [weak self] in
            guard let self else { return }
            do {
                let payload = try await session.playerRanking(scope: scope, accountId: accountId, rankBy: rankBy)
                try Task.checkCancellation()
                spotlightState = .loaded(payload)
            } catch is CancellationError {
                return
            } catch {
                if !background {
                    spotlightState = .failed(ServiceIssue(error))
                } else if case .loaded = spotlightState {
                } else {
                    spotlightState = .failed(ServiceIssue(error))
                }
            }
            render(refreshReason: background ? .backgroundSync : .userIntentChange)
        }
    }

    private func revealChromeIfReady() {
        if case .loaded = state {
            chromeGate.revealIfReady(boardView.gate.showsContent)
        }
    }

    private func revealFocusIfNeeded(_ payload: RankingsPayload) {
        guard focusPending else { return }
        let entries = payload.rankings.entries
        guard let target = entries.firstIndex(where: { isSelectedAccount($0.accountId) }) else {
            focusPending = false
            return
        }
        let id = entries[WideColumns.rowStart(of: target, columns: boardView.columns)].id
        Task { [weak self] in
            let animates = SelectedRowReveal.loadFadesPlay && !UKAccessibility.reduceMotion
            try? await Task.sleep(for: SelectedRowReveal.wait(staggerIndex: BoardCardEntrance.index, animates: animates))
            guard let self, !Task.isCancelled else { return }
            boardView.scrollToRow(id, animated: !UKAccessibility.reduceMotion)
            focusPending = false
        }
    }

    // MARK: Spotlight

    private func spotlightPlacement(entries: [AccountRankingEntry]) -> RankingSpotlightPlacement? {
        guard let accountId = session.selectedPlayer?.accountId else { return nil }
        let source: RankingSpotlightSource = {
            switch spotlightState {
            case .loading: return .notLoaded
            case let .loaded(payload): return payload.ranking.map { .available($0.entry) } ?? .unranked
            case .failed: return .notLoaded
            }
        }()
        return RankingSpotlight.pinnedFooter(selectedAccountId: accountId, visibleEntries: entries, source: source)
    }

    private func footerEntries(_ entries: [AccountRankingEntry]) -> [AccountRankingEntry] {
        var rows = entries
        if case let .footer(entry) = spotlightPlacement(entries: entries) { rows.append(entry) }
        return rows
    }

    private func fittedColumns() -> LeaderboardRowColumns? {
        guard let shownEntries else { return nil }
        let rows = footerEntries(shownEntries)
        let names = rows.map { RankingRowName(name: AccountRankingRow.displayName($0), emphasized: isSelectedAccount($0.accountId)) }
        return UKRankingRowModels.fittingSongs(
            LeaderboardRowColumns.rankings(rows, metric: rankBy), names: names, sectionWidth: boardView.bounds.width,
            rowInset: 32, pageColumns: boardView.columns, traits: traitCollection
        )
    }

    private func showsFooter(_ placement: RankingSpotlightPlacement?) -> Bool {
        switch placement {
        case .pending, .unranked, .footer: true
        case .some(.none), .inline, nil: false
        }
    }

    // MARK: Render

    private func layoutChanged() {
        let key = "\(Int(boardView.bounds.width))|\(boardView.columns)|\(traitCollection.preferredContentSizeCategory.rawValue)"
        guard key != lastFitKey else { return }
        lastFitKey = key
        guard boardView.bounds.width > 0 else { return }
        if case let .loaded(payload) = state {
            let columns = fittedColumns()
            if boardView.rebindFittedRows(makeRows(payload, columns: columns)) {
                let footer = (shownEntries != nil && showsFooter(spotlightPlacement(entries: shownEntries ?? [])))
                    ? makeFooter(columns: columns) : nil
                let pinned = footer.map { pins($0) } ?? true
                if pinned || footer == nil {
                    applyChrome(footer: pinned ? footer : nil)
                    return
                }
            }
        }
        render()
    }

    /// Prove the visible board has bound real entries even when its count header has scrolled offscreen.
    func ukDisplaysRankedRows(in scroll: UIScrollView) -> Bool {
        guard scroll === boardView.collectionView, case .loaded = state,
              shownEntries?.isEmpty == false, !boardView.rowIDs.isEmpty else { return false }
        return !boardView.collectionView.visibleCells.isEmpty
    }

    private func render(refreshReason: InPlaceRefreshReason = .userIntentChange) {
        guard isViewLoaded else { return }
        ukSetPageTitle(
            pageTitle, mode: .inline, titleIcon: combo == nil ? instrument : nil,
            titleIdentifier: "fst.full-rankings.pane-title"
        )
        let columns = fittedColumns()
        var heads: [(id: String, view: UIView)] = []
        var rows: [(id: String, row: UKLeaderboardRow)] = []
        var tails: [(id: String, view: UIView)] = []
        var statusView: UIView?
        switch state {
        case .loading:
            break
        case let .failed(issue):
            statusView = UKServiceStatusView(issue, title: "Rankings unavailable", retry: { [weak self] in self?.startLoad() }, navigator: context.navigator, onViewTop: { [weak self] in self?.go(to: 1) })
        case let .loaded(payload):
            let entries = payload.rankings.entries
            profileAccess.update(players: entries.map(\.accountId))
            if combo != nil {
                let titleKey = "\(scope.id)|\(pageTitle)"
                if titleView == nil || titleKey2 != titleKey {
                    titleKey2 = titleKey
                    titleView = ukPadded(UKInstrumentPageTitleView(
                        instruments: scope.instruments, title: pageTitle, style: .artwork,
                        identifier: "fst.full-rankings.title"
                    ), UIEdgeInsets(top: 0, left: 0, bottom: UKLeaderboardMetrics.rowGap, right: 0))
                }
            } else {
                titleView = nil
            }
            if let titleView {
                heads.append(("title", titleView))
            }
            if let disclosure = RankingBoardDisclosure.resolve(isStale: payload.isStale, provenPublicationId: payload.publicationId,
                observedPublicationId: payload.observedPublicationId, sessionPublicationId: session.publicationId,
                sessionUnresolvedPublicationId: session.unresolvedPublicationId,
                isOffline: session.dataRouter.connectivity == .offline, identifier: "fst.full-rankings.board-stale") {
                heads.append(("board-stale", UKFreshnessDisclosureView(message: disclosure.message, symbol: disclosure.symbol,
                    identifier: "fst.full-rankings.board-stale")))
            }
            if let board {
                let count = UKRankingsCountHeader(
                    text: RankingsCountText.rankedPlayers(board.totalAccounts), identifier: "fst.full-rankings.ranked-count"
                )
                heads.append(("count", ukPadded(count, UIEdgeInsets(top: 0, left: 0, bottom: UKLeaderboardMetrics.rowGap, right: 0))))
            }
            if entries.isEmpty {
                let empty = UKEmptyStateView("No ranked players yet", placement: .inline, identifier: "fst.full-rankings.empty")
                heads.append(("empty", ukPadded(empty, UIEdgeInsets(top: 0, left: 0, bottom: UKLeaderboardMetrics.rowGap, right: 0))))
            }
            rows = makeRows(payload, columns: columns)
        }
        // Footer and pager.
        let placement = shownEntries.flatMap { spotlightPlacement(entries: $0) }
        let footer = (shownEntries != nil && showsFooter(placement)) ? makeFooter(columns: columns) : nil
        let pinned = footer.map { pins($0) } ?? true
        if let footer, !pinned { tails.append(("footer", footer)) }
        boardView.setContent(headViews: heads, rowItems: rows, tailViews: tails, refreshReason: refreshReason)
        applyStatus(statusView)
        applyChrome(footer: pinned ? footer : nil)
    }

    private func makeRows(
        _ payload: RankingsPayload, columns: LeaderboardRowColumns?
    ) -> [(id: String, row: UKLeaderboardRow)] {
        payload.rankings.entries.map { entry in
            let selected = isSelectedAccount(entry.accountId)
            let allowed = entry.hasAccount && profileAccess.allowsPlayer(entry.accountId)
            let model = UKRankingRowModels.account(
                entry: entry, metric: rankBy, isSelected: selected, columns: columns, allowsProfile: allowed
            )
            let route = AccountRankingRow.route(entry)
            return (entry.id, UKRankingRowModels.row(
                model, selectedBand: selected,
                onTap: allowed ? { [weak self] in self?.openProfile(route) } : nil
            ))
        }
    }

    private var titleKey2: String?
    private var statusHost: UIView?

    private func applyStatus(_ status: UIView?) {
        statusHost?.removeFromSuperview()
        statusHost = status
        guard let status else { return }
        status.translatesAutoresizingMaskIntoConstraints = false
        boardView.gate.contentView.addSubview(status)
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: boardView.gate.contentView.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: boardView.gate.contentView.trailingAnchor),
            status.topAnchor.constraint(equalTo: boardView.gate.contentView.safeAreaLayoutGuide.topAnchor),
            status.bottomAnchor.constraint(equalTo: boardView.gate.contentView.bottomAnchor),
        ])
    }

    private func pins(_ footer: UIView) -> Bool {
        let width = max(1, boardView.bounds.width - 32)
        let height = UKSelfSizing.fittingHeight(of: footer, width: width)
        selectedRowHeight = height
        return SelectedRowPinning.pins(
            isAccessibilitySize: UKFont.isAccessibilitySize(traitCollection),
            rowHeight: Double(height), boardHeight: Double(boardView.bounds.height)
        )
    }

    private func makeFooter(columns: LeaderboardRowColumns?) -> UIView? {
        guard let entries = shownEntries, let placement = spotlightPlacement(entries: entries) else { return nil }
        let boardPublicationId: Int? = if case let .loaded(boardPayload) = state {
            boardPayload.observedPublicationId > 0 ? boardPayload.observedPublicationId : boardPayload.publicationId
        } else { nil }
        let spotlightDisclosure: (message: String, symbol: String, publicationMismatch: Bool)? = {
            guard case let .loaded(spotlightPayload) = spotlightState else { return nil }
            let disclosure = InstrumentStatsCard.RankProvenance.spotlightDisclosure(
                for: spotlightPayload,
                boardPublicationId: boardPublicationId,
                isOffline: session.dataRouter.connectivity == .offline
            )
            if let disclosure, !disclosure.publicationMismatch, case let .loaded(payload) = state,
               RankingBoardDisclosure.resolve(isStale: payload.isStale, provenPublicationId: payload.publicationId,
                   observedPublicationId: payload.observedPublicationId, sessionPublicationId: session.publicationId,
                   sessionUnresolvedPublicationId: session.unresolvedPublicationId,
                   isOffline: session.dataRouter.connectivity == .offline, identifier: "fst.full-rankings.board-stale") != nil { return nil }
            return disclosure
        }()
        let footer = UKPinnedFooterView()
        switch placement {
        case .none, .inline:
            return nil
        case .pending:
            if case let .failed(issue) = spotlightState {
                let inline = UKServiceStatusInlineView(issue, scope: "full-rankings.spotlight", retry: { [weak self] in self?.startSpotlight() }, navigator: context.navigator)
                footer.setMessage(ukPadded(inline, UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)), plated: true)
            } else {
                footer.setMessage(ukSpotlightLoadingRow(identifier: "fst.full-rankings.spotlight-footer.loading"), plated: false)
            }
        case .unranked:
            if let disclosure = spotlightDisclosure {
                let banner = UKFreshnessDisclosureView(message: disclosure.message, symbol: disclosure.symbol)
                banner.accessibilityIdentifier = "fst.full-rankings.spotlight-footer.stale"
                if disclosure.publicationMismatch {
                    footer.setMessage(ukPadded(banner, UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)), plated: true)
                    return footer
                }
                footer.setMessage(
                    ukCardMessage("You're not yet ranked on \(scope.label).", identifier: "fst.full-rankings.spotlight-footer.unranked"),
                    plated: true
                )
                let stack = UIStackView(arrangedSubviews: [footer, banner])
                stack.axis = .vertical
                stack.spacing = 8
                stack.translatesAutoresizingMaskIntoConstraints = false
                return stack
            }
            footer.setMessage(
                ukCardMessage("You're not yet ranked on \(scope.label).", identifier: "fst.full-rankings.spotlight-footer.unranked"),
                plated: true
            )
        case let .footer(entry):
            let metric = rankBy
            let rank = entry.rank(for: metric)
            let loadedRows: [String]? = if case let .loaded(payload) = state { payload.rankings.entries.map(\.accountId) } else { nil }
            let isVisible = LeaderboardPaging.isSelectedOnPage(
                accountId: entry.accountId, rank: rank, page: page, pageSize: Self.pageSize, entries: loadedRows
            )
            let action = SelectedRowAction.footer(rank: rank, isVisible: isVisible, pageSize: Self.pageSize)
            let row = UKRankingRowView()
            row.apply(UKRankingRowModels.account(entry: entry, metric: metric, isSelected: true, columns: columns, opensProfile: false))
            switch action {
            case .openProfile:
                footer.setButton(
                    row: row, containerIdentifier: "fst.full-rankings.spotlight-footer", buttonIdentifier: "fst.full-rankings.spotlight-open",
                    label: action.footerLabel(for: .player, rank: rank)
                )
                footer.onTap = { [weak self] in self?.openProfile(.statistics) }
            case let .jump(destination):
                let canJump = session.dataRouter.allowsSpotlight(rank: rank) && (spotlightDisclosure?.publicationMismatch != true)
                footer.setButton(
                    row: row, containerIdentifier: "fst.full-rankings.spotlight-footer", buttonIdentifier: "fst.full-rankings.spotlight-jump",
                    label: action.footerLabel(for: .player, rank: rank)
                )
                footer.setJumpEnabled(canJump)
                footer.onTap = { [weak self] in
                    guard canJump else { return }
                    self?.focusPending = true
                    self?.go(to: destination)
                }
            }
        }
        if case .footer = placement, let disclosure = spotlightDisclosure {
            let banner = UKFreshnessDisclosureView(message: disclosure.message, symbol: disclosure.symbol)
            banner.accessibilityIdentifier = "fst.full-rankings.spotlight-footer.stale"
            let stack = UIStackView(arrangedSubviews: [footer, banner])
            stack.axis = .vertical
            stack.spacing = 8
            stack.translatesAutoresizingMaskIntoConstraints = false
            return stack
        }
        return footer
    }

    private func applyChrome(footer: UIView?) {
        let chrome = boardView.chrome
        boardView.alignsToSearchRow = board != nil
        chrome.arrangedSubviews.forEach { chrome.removeArrangedSubview($0); $0.removeFromSuperview() }
        let hasFooter = footer != nil
        let spacing = PinnedChromeSpacing.resolve(
            rowGap: Double(UKLeaderboardMetrics.rowGap), rowBottomInset: Double(UKLeaderboardMetrics.rowGap), edgePadding: 8,
            hasFooter: hasFooter, hasPager: board != nil
        )
        if let footer {
            chrome.addArrangedSubview(ukChromePadded(footer, UIEdgeInsets(top: spacing.footerTop, left: 16, bottom: spacing.footerBottom, right: 16)))
        }
        if let board {
            let pager = self.pager ?? UKRankingsPagerView(idPrefix: "fst.full-rankings", shell: context.shell)
            self.pager = pager
            pager.onChange = { [weak self] destination in self?.go(to: destination) }
            let limit = session.dataRouter.connectivity == .offline ? min(board.totalPages, OfflineSyncLimits.maxOfflinePage) : board.totalPages
            pager.show(RankingsPagerState(page: page, totalPages: limit))
            chrome.addArrangedSubview(ukChromePadded(
                pager,
                UIEdgeInsets(
                    top: spacing.pagerTop,
                    left: 0,
                    bottom: UKBoardView.pagerBottomPadding,
                    right: 0
                )
            ))
            if session.dataRouter.connectivity == .offline, page >= OfflineSyncLimits.maxOfflinePage {
                let note = UKLabel("Only the Top \(OfflineSyncLimits.topN) entries are stored offline.", style: .footnote, color: BrandUIColors.textMuted)
                note.accessibilityIdentifier = "fst.full-rankings.offline-boundary"
                chrome.addArrangedSubview(ukChromePadded(note, UIEdgeInsets(top: 0, left: 16, bottom: 4, right: 16)))
            }
        }
        chrome.accessibilityElements = chrome.arrangedSubviews
    }
}

#endif
