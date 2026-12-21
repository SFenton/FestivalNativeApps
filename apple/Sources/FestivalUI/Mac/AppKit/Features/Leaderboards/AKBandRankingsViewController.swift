#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Band rankings

/// The 25-row band board with a native band-size switch and retained pager.
@MainActor
final class AKBandRankingsViewController: AKRankingsPage {
    private var type: BandType
    private var metric: BandRankingMetric
    private var page: Int
    private var payload: BandRankingsPayload?
    private var task: Task<Void, Never>?
    private var generation = 0
    private var interrupted = false
    private var observer: NSObjectProtocol?
    private var lastMetric: BandRankingMetric?
    private let rankedCount = AKRankingsCountHeader(identifier: "fst.band-rankings.ranked-count")

    /// - Parameters:
    ///   - context: The owning section's context.
    ///   - type: The route's band size.
    ///   - metric: The route metric, or nil to use the shared preference.
    ///   - page: The one-based initial page.
    ///   - defaults: The live ranking gate and shared metric preference domain.
    ///   - textScale: The same native font scale for the board, rows and pager.
    init(context: AKContext, type: String, metric: String?, page: Int, defaults: UserDefaults = .standard,
         textScale: CGFloat = 1) {
        self.type = AKRankingSupport.band(type)
        self.metric = BandRankingMetric.initial(route: metric, store: PagePreferenceStore(defaults: defaults))
        self.page = max(1, page)
        super.init(context: context, identifier: "fst.band-rankings.rows", title: "\(AKRankingSupport.band(type).label) Rankings",
                   textScale: textScale, defaults: defaults)
    }

    private var effective: BandRankingMetric { metric.coerced(experimentalRanks: experimental) }

    override var pageMenus: PageToolMenuState {
        var state = PageToolMenuState()
        state.experimentalRanks = experimental
        state.bandSize = BandSizeMenuCommands(selected: type) { [weak self] in self?.select($0) }
        state.rankBy = RankByMenuCommands(options: RankByMenuCommands.bandOptions(experimentalRanks: experimental), selected: effective.rawValue) { [weak self] value in
            guard let metric = BandRankingMetric(rawValue: value) else { return }; self?.select(metric)
        }
        return state
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        lastMetric = effective
        header(title ?? "Band Rankings", identifier: "fst.band-rankings.title")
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
    }

    override func rankingsPublicationDidChange() { load() }

    override func rankingsDidDisappear() {
        interrupted = interrupted || task != nil
        task?.cancel(); task = nil; generation += 1
    }

    override func rankingsDidReturn() {
        if interrupted || rankingsFailed { load() }
    }

    private func settingsChanged() {
        if lastMetric != effective {
            lastMetric = effective
            page = 1
            payload = nil
            load()
        }
        pageToolsDidChange()
    }

    private func select(_ type: BandType) {
        guard type != self.type else { return }
        self.type = type
        updateHeader("\(type.label) Rankings")
        page = 1
        payload = nil
        load()
        pageToolsDidChange()
    }

    private func select(_ metric: BandRankingMetric) {
        guard metric != self.metric else { return }
        self.metric = metric
        lastMetric = effective
        PagePreferenceStore(defaults: rankingDefaults).set(PagePreferences.leaderboardsRankBy, metric.asRankingMetric)
        page = 1
        payload = nil
        load()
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
        let request = (type, effective, page, context.session.publicationRevision)
        if payload == nil { show(.loading("Loading rankings"), identifier: "fst.band-rankings.loading", pagingTo: keepingControls ? page : nil) }
        task = Task { [weak self, session = context.session] in
            do {
                let loaded = try await session.bandRankings(bandType: request.0, rankBy: request.1, page: request.2, pageSize: PlayerStatLinks.bandRankingsPageSize)
                guard !Task.isCancelled, let self, rankingsVisible, generation == requested,
                      request.3 == session.publicationRevision else { return }
                try await finishBoardReload()
                guard !Task.isCancelled, rankingsVisible, generation == requested,
                      request.3 == session.publicationRevision else { return }
                task = nil
                let corrected = LeaderboardPaging.corrected(requested: request.2, totalPages: loaded.rankings.pageCount)
                if corrected != page { go(corrected); return }
                payload = loaded
                show(nil)
                rankedCount.show(RankingsCountText.rankedBands(loaded.rankings.totalTeams))
                render()
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch {
                guard !Task.isCancelled, let self, rankingsVisible, generation == requested,
                      request.3 == session.publicationRevision else { return }
                task = nil
                payload = nil
                show(.failed(ServiceIssue(error), "Rankings unavailable"), retry: { [weak self] in self?.load() }, identifier: "fst.band-rankings.error")
            }
        }
    }

    private func render() {
        guard let payload else { return }
        let entries = payload.rankings.entries
        table.setRows(entries.map { entry in
            AKRankingRow.band(entry, metric: effective) { [weak self] in
                guard let self else { return }; AKRankingSupport.open(context, entry, type)
            }
        })
        if entries.isEmpty { show(.empty("No ranked \(type.label.lowercased()) yet", ""), identifier: "fst.band-rankings.empty") }
        let state = RankingsPagerState(page: page, totalPages: payload.rankings.pageCount)
        setPager(state) { [weak self] in self?.go($0) }
        pager.show(state, prefix: "fst.band-rankings")
    }

    private func go(_ destination: Int) {
        guard destination != page else { return }
        page = destination
        load(keepingControls: true)
    }

    isolated deinit {
        task?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
#endif
