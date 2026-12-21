#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Band Rankings

/// `/leaderboards/bands/:bandType` (ports ``BandRankingsScreen``): paginated band rankings
/// for one band size, the floating pager bar with the band-size switcher below the rows,
/// and Rank By as a page tool.
@MainActor
final class UKBandRankingsViewController: UIViewController, UKPageToolsProviding, UKPageMenuProviding {
    private struct BoardSummary: Equatable {
        let totalTeams: Int
        let totalPages: Int
    }

    private struct RequestKey: Hashable {
        let bandType: BandType
        let rankBy: BandRankingMetric
        let page: Int
    }

    private let context: UKContext
    private var session: FestivalSession { context.session }
    private var bandType: BandType
    private var selectedRankBy: BandRankingMetric
    private var page: Int
    private var state: RankLoadState<BandRankingsPayload> = .loading
    private var board: BoardSummary?
    private lazy var chromeGate = UKChromeRevealGate(owner: self)
    private var loadTask: Task<Void, Never>?
    private let boardView: UKBoardView
    private let observations = UKObservationBag()
    private var lastFreshness: (Int?, Int?, SyncConnectivityState)?
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    private var bar: UKRankingsFloatingBar?
    private var installedOfflineBoundary: Bool?
    private var lastRankBy: BandRankingMetric?
    private var statusHost: UIView?
    private var lastFitKey = ""
    private var pageTopScrollEdge: UKScrollEdge?
    private var syncObserver: UKSyncRefreshObserver?
    private lazy var profileAccess = UKLeaderboardProfileAccess(session: session) { [weak self] in
        self?.render(refreshReason: .backgroundSync)
    }

    /// Creates the screen.
    ///
    /// - Parameters:
    ///   - context: The screen's context.
    ///   - bandType: Band size key (`Band_Duets`, `Band_Trios`, `Band_Quad`).
    ///   - rankBy: The route's metric raw value for this visit (not saved); nil reads the shared
    ///     saved Leaderboards Rank By, and unknown values fall back to Total Score.
    ///   - page: Initial 1-based page.
    init(context: UKContext, bandType: String, rankBy: String?, page: Int) {
        self.context = context
        self.bandType = BandType(rawValue: bandType) ?? .duets
        selectedRankBy = BandRankingMetric.initial(route: rankBy)
        self.page = max(1, page)
        boardView = UKBoardView(
            gateKey: RequestKey(bandType: BandType(rawValue: bandType) ?? .duets, rankBy: .totalscore, page: 1), isLoading: true,
            spinnerLabel: "Loading rankings", spinnerIdentifier: nil, retainsFrame: false, shell: context.shell
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    private var experimental: Bool { UKSettings.bool(ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue) }
    private var rankBy: BandRankingMetric { selectedRankBy.coerced(experimentalRanks: experimental) }
    private var requestKey: RequestKey { RequestKey(bandType: bandType, rankBy: rankBy, page: page) }
    private var verticalBar: Bool { ukWindowLayout.sectionChrome.isVerticalBar }

    // MARK: Lifecycle

    override func loadView() { view = boardView }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        ukInstallAccountItems()
        ukSetPageTitle("\(bandType.label) Rankings")
        setContentScrollView(boardView.collectionView, for: .top)
        ukRegisterScrollReflow(boardView.collectionView, source: boardView)
        pageTopScrollEdge = UKScrollEdge(scrollView: boardView.collectionView)
        boardView.columnsProvider = { [weak self] width in
            guard let self else { return 1 }
            return WideColumns.count(layout: ukLayout, size: CGSize(width: width, height: boardView.bounds.height), subPage: ukIsSplitSubPage)
        }
        boardView.collectionView.accessibilityIdentifier = "fst.band-rankings.rows"
        boardView.rowsInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16)
        boardView.headInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16)
        boardView.onLayout = { [weak self] in
            guard let self else { return }
            let key = "\(Int(boardView.bounds.width))|\(boardView.columns)|\(verticalBar)"
            if key != lastFitKey {
                lastFitKey = key
                if case let .loaded(payload) = state,
                   boardView.rebindFittedRows(makeRows(payload)) {
                    applyChrome()
                    return
                }
                render()
            }
        }
        settingsObserver = NotificationCenter.default.addObserver(forName: UKSettings.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        boardView.gate.onChromeReveal = { [weak self] in self?.revealChromeIfReady() }
        chromeGate.onChange = { [weak self] _ in self?.applyChrome() }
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
        lastRankBy = rankBy
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .offlineData], view: view) { [weak self] in
            guard let self, self.board != nil || self.state.isOfflineFailure else { return false }
            self.startLoad(background: true)
            return true
        }
        startLoad()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncObserver?.viewWillAppear()
    }

    // MARK: Tools

    func populatePageMenu(_ state: inout PageToolMenuState) {
        state.bandSize = BandSizeMenuCommands(selected: bandType) { [weak self] size in
            self?.select(bandType: size)
        }
        state.rankBy = RankByMenuCommands(
            options: RankByMenuCommands.bandOptions(experimentalRanks: experimental), selected: rankBy.rawValue
        ) { [weak self] id in
            if let metric = BandRankingMetric(rawValue: id) { self?.select(rankBy: metric) }
        }
    }

    var ukPageTools: [UKPageTool] {
        var tools: [UKPageTool] = []
        if !lastFitKey.isEmpty, !lastFitKey.hasSuffix("|\(verticalBar)") {
            // The shell re-reads tools when its window layout changes, which can follow the
            // board's own layout pass: lay out again so the pill follows the bar (#710).
            boardView.setNeedsLayout()
        }
        if verticalBar {
            // One bottom-row item for the page's life (as Song Band Leaderboard's): a fresh
            // item on every chrome refresh dropped taps and closed its open menu. A trailing
            // pane needs fresh items when UIKit attaches its rail.
            let item = ukIsSplitSubPage ? makeBandTypeRailItem() : bandTypeRailItem
            if item.title != bandType.label {
                item.title = bandType.label
                item.accessibilityValue = bandType.label
            }
            tools.append(UKPageTool(
                order: PageToolOrder.primary,
                item: item,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ))
        }
        if experimental {
            let item = UKBoardMenus.bandRankByItem(selection: selectedRankBy, experimental: experimental) { [weak self] metric in
                self?.select(rankBy: metric)
            }
            tools.append(UKPageTool(
                order: verticalBar ? PageToolOrder.secondary : PageToolOrder.primary,
                item: item,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ))
        }
        return tools
    }
    var ukChromeRevealGate: UKChromeRevealGate? { chromeGate }

    private lazy var bandTypeRailItem = makeBandTypeRailItem()

    private func makeBandTypeRailItem() -> UIBarButtonItem {
        let item = UIBarButtonItem(
            title: bandType.label, image: UIImage(systemName: "person.3.fill"), primaryAction: nil, menu: bandTypeMenu()
        )
        item.accessibilityIdentifier = "fst.band-rankings.band-type-menu"
        item.accessibilityLabel = "Band size"
        item.accessibilityValue = bandType.label
        item.tintColor = BrandUIColors.textPrimary
        return item
    }

    private func bandTypeMenu() -> UIMenu {
        UKBoardMenus.bandTypeMenu(selected: bandType, idPrefix: "fst.band-rankings.band-type") { [weak self] size in
            self?.select(bandType: size)
        }
    }

    // MARK: Selection

    private func select(bandType size: BandType) {
        guard size != bandType else { return }
        bandType = size
        page = 1
        board = nil
        // The bottom row's single-selection menu already shows a choice made in it; one made
        // elsewhere (the pill, the page menu) needs a new menu.
        bandTypeRailItem.title = size.label
        bandTypeRailItem.accessibilityValue = size.label
        bandTypeRailItem.menu = bandTypeMenu()
        ukSetPageTitle("\(bandType.label) Rankings")
        ukPageToolsDidChange()
        startLoad()
    }

    private func select(rankBy metric: BandRankingMetric) {
        guard metric != selectedRankBy else { return }
        selectedRankBy = metric
        PagePreferenceStore().set(
            PagePreferences.leaderboardsRankBy, metric.asRankingMetric
        )
        rankByChanged()
    }

    private func rankByChanged() {
        guard lastRankBy != rankBy else { return }
        lastRankBy = rankBy
        page = 1
        board = nil
        ukPageToolsDidChange()
        startLoad()
    }

    private var lastToolsKey = ""

    private func settingsChanged() {
        rankByChanged()
        let key = "\(experimental)"
        if key != lastToolsKey {
            lastToolsKey = key
            ukPageToolsDidChange()
        }
    }

    private func go(to destination: Int) {
        guard destination != page else { return }
        page = destination
        startLoad()
    }

    // MARK: Loading

    private func startLoad(background: Bool = false) {
        loadTask?.cancel()
        let requested = requestKey
        if !background {
            state = .loading
            boardView.gate.update(key: requested, isLoading: true)
            render()
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let payload = try await session.bandRankings(
                    bandType: requested.bandType, rankBy: requested.rankBy, page: requested.page,
                    pageSize: PlayerStatLinks.bandRankingsPageSize
                )
                try Task.checkCancellation()
                guard requested == requestKey else { return }
                let servedPage = max(1, payload.rankings.page)
                let corrected = min(servedPage, max(1, payload.rankings.pageCount))
                if servedPage != requested.page {
                    page = servedPage
                    board = BoardSummary(totalTeams: payload.rankings.totalTeams, totalPages: payload.rankings.pageCount)
                    state = .loaded(payload)
                    boardView.gate.syncKeyWithoutReload(requestKey)
                    if !background { boardView.gate.update(key: requestKey, isLoading: false) }
                    revealChromeIfReady()
                    syncObserver?.flushIfNeeded()
                    render(refreshReason: background ? .backgroundSync : .userIntentChange)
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
                board = BoardSummary(totalTeams: payload.rankings.totalTeams, totalPages: payload.rankings.pageCount)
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
                if !background || board == nil { state = .failed(ServiceIssue(error)) }
                boardView.gate.update(key: requested, isLoading: false)
                render(refreshReason: background ? .backgroundSync : .userIntentChange)
            }
        }
    }

    // MARK: Render

    private func render(refreshReason: InPlaceRefreshReason = .userIntentChange) {
        guard isViewLoaded else { return }
        var heads: [(id: String, view: UIView)] = []
        var rows: [(id: String, row: UKLeaderboardRow)] = []
        var status: UIView?
        switch state {
        case .loading:
            break
        case let .failed(issue):
            status = UKServiceStatusView(issue, title: "Rankings unavailable", retry: { [weak self] in self?.startLoad() }, navigator: context.navigator, onViewTop: { [weak self] in self?.go(to: 1) })
        case let .loaded(payload):
            let entries = payload.rankings.entries
            profileAccess.update(bands: entries.map { ($0.bandId, bandType, $0.teamKey) })
            let columns = entries.isEmpty ? nil : LeaderboardRowColumns.bandRankings(entries, metric: rankBy)
            if let disclosure = RankingBoardDisclosure.resolve(isStale: payload.isStale, provenPublicationId: payload.publicationId,
                observedPublicationId: payload.observedPublicationId, sessionPublicationId: session.publicationId,
                sessionUnresolvedPublicationId: session.unresolvedPublicationId,
                isOffline: session.dataRouter.connectivity == .offline, identifier: "fst.band-rankings.board-stale") {
                heads.append(("board-stale", UKFreshnessDisclosureView(message: disclosure.message, symbol: disclosure.symbol,
                    identifier: "fst.band-rankings.board-stale")))
            }
            if let board {
                let count = UKRankingsCountHeader(text: RankingsCountText.rankedBands(board.totalTeams), identifier: "fst.band-rankings.ranked-count")
                heads.append(("count", ukPadded(count, UIEdgeInsets(top: 0, left: 0, bottom: 6, right: 0))))
            }
            if entries.isEmpty {
                let empty = UKEmptyStateView(
                    "No ranked \(bandType.label.lowercased()) yet", placement: .inline, identifier: "fst.band-rankings.empty"
                )
                heads.append(("empty", ukPadded(empty, UIEdgeInsets(top: 0, left: 0, bottom: 6, right: 0))))
            }
            rows = makeRows(payload, columns: columns)
        }
        boardView.setContent(headViews: heads, rowItems: rows, refreshReason: refreshReason)
        statusHost?.removeFromSuperview()
        statusHost = status
        if let status {
            status.translatesAutoresizingMaskIntoConstraints = false
            boardView.gate.contentView.addSubview(status)
            NSLayoutConstraint.activate([
                status.leadingAnchor.constraint(equalTo: boardView.gate.contentView.leadingAnchor),
                status.trailingAnchor.constraint(equalTo: boardView.gate.contentView.trailingAnchor),
                status.topAnchor.constraint(equalTo: boardView.gate.contentView.safeAreaLayoutGuide.topAnchor),
                status.bottomAnchor.constraint(equalTo: boardView.gate.contentView.bottomAnchor),
            ])
        }
        applyChrome()
    }

    private func makeRows(
        _ payload: BandRankingsPayload, columns: LeaderboardRowColumns? = nil
    ) -> [(id: String, row: UKLeaderboardRow)] {
        let fitted = columns ?? (payload.rankings.entries.isEmpty
            ? nil
            : LeaderboardRowColumns.bandRankings(payload.rankings.entries, metric: rankBy))
        return payload.rankings.entries.map { entry in
            let route = BandRankingRow.route(entry, bandType: bandType)
            let allowed = profileAccess.allowsBand(entry.bandId, type: bandType, team: entry.teamKey)
            let model = UKRankingRowModels.band(entry: entry, metric: rankBy, columns: fitted, allowsBand: allowed)
            return (entry.teamKey, UKRankingRowModels.row(model, selectedBand: false, onTap: allowed ? { [weak self] in
                self?.context.navigator?.push(route)
            } : nil))
        }
    }

    /// Updates the pager in place and rebuilds chrome slots only when attachment or the
    /// offline boundary state actually changes, preserving VoiceOver focus on background refreshes.
    func applyChrome() {
        let chrome = boardView.chrome
        boardView.alignsToSearchRow = chromeGate.isRevealed && board != nil
        guard chromeGate.isRevealed else { return }
        let bar = self.bar ?? UKRankingsFloatingBar(
            idPrefix: "fst.band-rankings", menuIdentifier: "fst.band-rankings.band-type-menu",
            menuIcon: "person.3.fill", shell: context.shell
        )
        self.bar = bar
        bar.onChange = { [weak self] destination in self?.go(to: destination) }
        bar.show(
            state: board.map { RankingsPagerState(page: page, totalPages: session.dataRouter.connectivity == .offline ? min($0.totalPages, OfflineSyncLimits.maxOfflinePage) : $0.totalPages) },
            menu: bandTypeMenu(), menuTitle: bandType.label, verticalBar: verticalBar
        )
        let showsOfflineBoundary = session.dataRouter.connectivity == .offline
            && page >= OfflineSyncLimits.maxOfflinePage
        if bar.superview == nil || installedOfflineBoundary != showsOfflineBoundary {
            installedOfflineBoundary = showsOfflineBoundary
            chrome.arrangedSubviews.forEach { chrome.removeArrangedSubview($0); $0.removeFromSuperview() }
            bar.removeFromSuperview()
            let note: UKLabel?
            if showsOfflineBoundary {
                note = UKLabel("Only the Top \(OfflineSyncLimits.topN) entries are stored offline.", style: .footnote, color: BrandUIColors.textMuted)
                note?.accessibilityIdentifier = "fst.band-rankings.offline-boundary"
            } else {
                note = nil
            }
            boardView.installPagerChrome(bar, top: 0, footnote: note).forEach { chrome.addArrangedSubview($0) }
            chrome.accessibilityElements = chrome.arrangedSubviews
        }
        chromeGate.manage(bar)
    }

    private func revealChromeIfReady() {
        if case .loaded = state {
            chromeGate.revealIfReady(boardView.gate.showsContent)
        }
    }
}
#endif
