#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Full account and combo rankings

/// The 25-row instrument/combo board, with an account-scoped selected footer and pager.
@MainActor
final class AKFullRankingsViewController: AKRankingsPage {
    private let combo: RankingCombo?
    private var instrument: Instrument
    private var metric: RankingMetric
    private var page: Int
    private var focusPending: Bool
    private var payload: RankingsPayload?
    private var spotlight: RankLoadState<PlayerInstrumentRankingPayload> = .loading
    private var task: Task<Void, Never>?
    private var spotlightTask: Task<Void, Never>?
    private var generation = 0
    private var spotlightGeneration = 0
    private var account: String?
    private var interrupted = false
    private var spotlightInterrupted = false
    private var observer: NSObjectProtocol?
    private let rankedCount = AKRankingsCountHeader(identifier: "fst.full-rankings.ranked-count")

    /// - Parameters:
    ///   - context: The owning context.
    ///   - instrument: The initial chart.
    ///   - metric: The route metric.
    ///   - page: The initial one-based page.
    ///   - focus: Whether to reveal the selected row.
    ///   - defaults: The live ranking gate and shared metric preference domain.
    ///   - textScale: Native font scaling for the board heading and all rows.
    convenience init(context: AKContext, instrument: Instrument, metric: String, page: Int, focus: Bool,
                     defaults: UserDefaults = .standard, textScale: CGFloat = 1) {
        self.init(context: context, instrument: instrument, combo: nil, metric: metric, page: page, focus: focus,
                  defaults: defaults, textScale: textScale)
    }

    /// - Parameters:
    ///   - context: The owning context.
    ///   - combo: The within-group combo.
    ///   - metric: The route metric.
    ///   - page: The initial one-based page.
    ///   - focus: Whether to reveal the selected row.
    ///   - defaults: The live ranking gate and shared metric preference domain.
    convenience init(context: AKContext, combo: RankingCombo, metric: String, page: Int, focus: Bool, defaults: UserDefaults = .standard) {
        self.init(context: context, instrument: combo.instruments.first ?? .lead, combo: combo, metric: metric, page: page, focus: focus, defaults: defaults)
    }

    private init(context: AKContext, instrument: Instrument, combo: RankingCombo?, metric: String, page: Int, focus: Bool,
                 defaults: UserDefaults, textScale: CGFloat = 1) {
        self.instrument = instrument
        self.combo = combo
        self.metric = RankingMetric(rawValue: metric) ?? .totalscore
        self.page = max(1, page)
        focusPending = focus
        super.init(context: context, identifier: "fst.full-rankings.rows",
                   title: combo.map(FullRankingsScreen.title(for:)) ?? FullRankingsScreen.title(for: instrument),
                   textScale: textScale, defaults: defaults)
    }

    private var scope: RankingScope { combo.map(RankingScope.combo) ?? .instrument(instrument) }
    private var effective: RankingMetric { metric.coerced(experimentalRanks: experimental) }
    private var charts: [Instrument] {
        Instrument.allCases.filter { context.visibleInstruments.contains($0) || $0 == instrument }
    }

    override var pageMenus: PageToolMenuState {
        var state = PageToolMenuState()
        state.experimentalRanks = experimental
        state.rankBy = RankByMenuCommands(options: RankByMenuCommands.accountOptions(experimentalRanks: experimental), selected: effective.rawValue) { [weak self] value in
            guard let metric = RankingMetric(rawValue: value) else { return }; self?.select(metric)
        }
        if combo == nil {
            state.instrument = InstrumentMenuCommands(options: InstrumentMenuCommands.options(for: charts), selected: instrument.rawValue) { [weak self] value in
                guard let chart = Instrument(rawValue: value) else { return }; self?.select(chart)
            }
        }
        return state
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        lastMetric = effective
        header(title ?? "Rankings", identifier: "fst.full-rankings.title")
        add(rankedCount)
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] note in
            let source = (note.object as? UserDefaults).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, source == nil || source == ObjectIdentifier(self.rankingDefaults) else { return }
                self.settingsChanged()
            }
        }
        refreshAction = { [weak self] in self?.load(keepingControls: true) }
        load()
        loadSpotlight()
    }

    override func rankingsPublicationDidChange() {
        load()
        loadSpotlight()
    }

    override func inputsChanged(accountChanged: Bool, publicationChanged: Bool) {
        if accountChanged && !publicationChanged { loadSpotlight(); render() }
        super.inputsChanged(accountChanged: accountChanged, publicationChanged: publicationChanged)
    }

    override func selectionScoresChanged() { render() }

    override func rankingsDidDisappear() {
        interrupted = interrupted || task != nil
        spotlightInterrupted = spotlightInterrupted || spotlightTask != nil
        task?.cancel(); task = nil; generation += 1
        spotlightTask?.cancel(); spotlightTask = nil; spotlightGeneration += 1
    }

    override func rankingsDidReturn() {
        if interrupted || rankingsFailed { load() }
        if spotlightInterrupted { loadSpotlight() }
        else if case .failed = spotlight { loadSpotlight() }
    }

    private var lastMetric: RankingMetric?
    private func settingsChanged() {
        if lastMetric != effective {
            lastMetric = effective
            page = 1
            payload = nil
            load()
            loadSpotlight()
        }
        pageToolsDidChange()
    }

    private func select(_ chart: Instrument) {
        guard chart != instrument else { return }
        instrument = chart
        page = 1
        payload = nil
        updateHeader(FullRankingsScreen.title(for: chart))
        load()
        loadSpotlight()
        pageToolsDidChange()
    }

    private func select(_ metric: RankingMetric) {
        guard metric != self.metric else { return }
        self.metric = metric
        lastMetric = effective
        PagePreferenceStore(defaults: rankingDefaults).set(PagePreferences.leaderboardsRankBy, metric)
        page = 1
        payload = nil
        load()
        loadSpotlight()
        pageToolsDidChange()
    }

    private func load(keepingControls: Bool = false) {
        rankedCount.show(nil)
        guard rankingsVisible else { interrupted = true; return }
        interrupted = false
        if keepingControls { payload = nil }
        task?.cancel()
        generation += 1
        let requested = generation
        let request = (scope, effective, page, context.session.publicationRevision)
        if payload == nil { show(.loading("Loading rankings"), identifier: "fst.full-rankings.loading", pagingTo: keepingControls ? page : nil) }
        task = Task { [weak self, session = context.session] in
            do {
                let loaded = try await session.rankings(scope: request.0, rankBy: request.1, page: request.2, pageSize: FullRankingsScreen.pageSize)
                guard !Task.isCancelled, let self, rankingsVisible, requested == generation,
                      request.3 == session.publicationRevision else { return }
                try await finishBoardReload()
                guard !Task.isCancelled, rankingsVisible, requested == generation,
                      request.3 == session.publicationRevision else { return }
                task = nil
                let corrected = LeaderboardPaging.corrected(requested: request.2, totalPages: loaded.rankings.pageCount)
                if corrected != page { go(corrected); return }
                payload = loaded
                show(nil)
                rankedCount.show(RankingsCountText.rankedPlayers(loaded.rankings.totalAccounts))
                render()
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch {
                guard !Task.isCancelled, let self, rankingsVisible, requested == generation,
                      request.3 == session.publicationRevision else { return }
                task = nil
                payload = nil
                show(.failed(ServiceIssue(error), "Rankings unavailable"), retry: { [weak self] in self?.load() }, identifier: "fst.full-rankings.error")
            }
        }
    }

    private func loadSpotlight() {
        guard rankingsVisible else { spotlightInterrupted = true; return }
        spotlightInterrupted = false
        spotlightTask?.cancel()
        spotlightTask = nil
        spotlightGeneration += 1
        let generation = spotlightGeneration
        account = context.session.selectedPlayer?.accountId
        spotlight = .loading
        guard let account else { render(); return }
        let requested = (scope, effective, account, context.session.publicationRevision)
        spotlightTask = Task { [weak self, session = context.session] in
            do {
                let loaded = try await session.playerRanking(scope: requested.0, accountId: requested.2, rankBy: requested.1)
                try Task.checkCancellation()
                guard let self, rankingsVisible, generation == spotlightGeneration, requested.2 == self.account,
                      requested.0 == scope, requested.1 == effective,
                      requested.3 == session.publicationRevision else { return }
                spotlightTask = nil
                spotlight = .loaded(loaded)
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled, let self, rankingsVisible, generation == spotlightGeneration, requested.2 == self.account,
                      requested.0 == scope, requested.1 == effective,
                      requested.3 == session.publicationRevision else { return }
                spotlightTask = nil
                spotlight = .failed(ServiceIssue(error))
            }
            self?.render()
        }
    }

    private func render() {
        guard let payload else { return }
        let entries = payload.rankings.entries
        table.setRows(entries.map { entry in
            AKRankingRow.account(entry, metric: effective, selected: AKRankingSupport.selected(context.session, entry.accountId),
                action: entry.hasAccount ? { [weak self] in guard let self else { return }; AKRankingSupport.open(context, entry) } : nil)
        })
        if entries.isEmpty { show(.empty("No ranked players yet", ""), identifier: "fst.full-rankings.empty") }
        let source: RankingSpotlightSource
        switch spotlight {
        case let .loaded(payload): source = payload.ranking.map { .available($0.entry) } ?? .unranked
        default: source = .notLoaded
        }
        let placement = RankingSpotlight.pinnedFooter(selectedAccountId: context.session.selectedPlayer?.accountId, visibleEntries: entries, source: source)
        if case let .footer(entry) = placement {
            let row = AKRankingRow.account(entry, metric: effective, selected: true, action: nil)
            let visible = LeaderboardPaging.isSelectedOnPage(accountId: entry.accountId, rank: entry.rank(for: effective), page: page, pageSize: FullRankingsScreen.pageSize, entries: entries.map(\.accountId))
            setSelectedFooter(row, identifier: "fst.full-rankings.spotlight-footer", subject: .player,
                              visible: visible, pageSize: FullRankingsScreen.pageSize) { [weak self] action in
                guard let self else { return }
                switch action {
                case .openProfile: context.navigator?.push(.statistics)
                case let .jump(destination): go(destination, focus: true)
                }
            }
        } else {
            switch placement {
            case .pending:
                if case let .failed(issue) = spotlight {
                    setFooterMessage(issue.message, identifier: "fst.full-rankings.spotlight-footer.error") { [weak self] in self?.loadSpotlight() }
                } else {
                    setFooterMessage("Loading your rank…", identifier: "fst.full-rankings.spotlight-footer.loading")
                }
            case .unranked:
                setFooterMessage("You're not yet ranked on \(scope.label).", identifier: "fst.full-rankings.spotlight-footer.unranked")
            default:
                setFooter(nil, identifier: "fst.full-rankings.spotlight-footer")
            }
        }
        setPager(RankingsPagerState(page: page, totalPages: payload.rankings.pageCount)) { [weak self] in self?.go($0) }
        pager.show(RankingsPagerState(page: page, totalPages: payload.rankings.pageCount), prefix: "fst.full-rankings")
        if focusPending {
            focus(entries.first(where: { AKRankingSupport.selected(context.session, $0.accountId) })?.id)
            focusPending = false
        }
        if let account = context.session.selectedPlayer?.accountId, account != self.account { loadSpotlight() }
    }

    private func go(_ destination: Int, focus: Bool = false) {
        guard destination != page else { return }
        focusPending = focus
        page = destination
        load(keepingControls: true)
    }

    isolated deinit {
        task?.cancel()
        spotlightTask?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
#endif
