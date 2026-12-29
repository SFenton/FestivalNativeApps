#if os(iOS)
import FestivalAppSupport
import FestivalCore
import FestivalDesign
import UIKit

// MARK: - Band detail

/// `/bands/:bandId`: one band's page, matching the web client's `BandPage`
/// (``BandDetailScreen``): the member names as the large title with a "type • N appearances"
/// line under it, then Members, Band Summary and Band Statistics stat cards, the Band Rank
/// History chart, and Five Best / Five Worst Songs.
///
/// Every read is the same pure `GET /api/rankings/bands/{bandType}` board the Band Rankings
/// page uses, filtered to one `teamKey`, plus its `/history` and `/songs` sub-routes: never
/// `/api/bands/{bandId}` or the bare team route, whose handlers write on a GET (see
/// `.agents/platforms/service-safety.md`). A bare `bandId` cannot be resolved to a `bandType`
/// and `teamKey`, so without both this page shows an explicit "open from a band list" state
/// rather than guessing.
@MainActor
final class UKBandDetailViewController: UKProfileScrollViewController, UKPageMenuProviding {
    // MARK: Inputs

    private let bandId: String
    private let name: String?
    private let bandType: BandType?
    private let teamKey: String?

    // MARK: State

    private var detailState: RankLoadState<BandDetail> = .loading
    private var totalRankedTeams: Int?
    private var historyState: RankLoadState<BandRankHistoryResponse> = .loading
    private var songsState: RankLoadState<BandSongExtremesResponse> = .loading
    private var selectedRankBy: BandRankingMetric
    private var songsById: [String: Song] = [:]
    private var summary = false
    private var summaryNotice: OfflineSyncAvailability?
    private var hasFullDetail = false
    private var tier = OfflineProfileTier.unknown
    private var memberAccess: [String: Bool] = [:]
    private var accessTask: Task<Void, Never>?
    private var summaryNoticeHost = UKProfileHost()
    private var detailTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var songsTask: Task<Void, Never>?
    private var lookupTask: Task<Void, Never>?
    private var settingsTask: Task<Void, Never>?
    private var renderedExperimental: Bool?
    private var rankByItem: UIBarButtonItem?
    private var statisticsGrid: UKStatGridView?
    private var summaryGrid: UKStatGridView?
    private var subtitleLabel: UKLabel?
    private var memberGrid: UKProfileColumnGrid?
    private let memberReconciler = UKInPlaceStackReconciler<String>()
    private let memberStack = UIStackView()
    private let historyHost = UKProfileHost()
    private let bestSongsHost = UKProfileHost()
    private let worstSongsHost = UKProfileHost()
    private weak var cardGrid: UKProfileColumnGrid?
    private weak var historyChart: UKRankHistoryChartView?
    private let refresh = UIRefreshControl()
    private var syncObserver: UKSyncRefreshObserver?
    private var mounted = false
    private enum RenderedSongsState: Equatable {
        case none
        case loading
        case failed(ServiceIssue)
        case loaded([String], [String])
    }

    private var renderedRankBy: BandRankingMetric?
    private var statisticsTilesSignature: [String] = []
    private var renderedSongsState: RenderedSongsState = .none
    private var renderedSummaryNotice: (Bool, OfflineSyncAvailability?) = (false, nil)
    private var songNavigationAllowed = true
    private var songRows: [String: UKBandSongRowView] = [:]
    private var committedBandMetrics: Set<BandRankingMetric> = []
    private var coverageTask: Task<Void, Never>?
    private var lastDataToken: SyncRefreshToken?
    private var lastOfflineToken: SyncRefreshToken?
    private var lastConnectivity: SyncConnectivityState?
    private var pendingOnlineRecovery = false

    private static let dataSyncDomains: [SyncRefreshDomain] = [
        .publication, .selectedPlayerScores, .selectedBandScores, .songs,
    ]

    private var experimentalRanks: Bool {
        UKSettings.bool(ExperimentalRanks.storageKey, default: ExperimentalRanks.defaultValue)
    }

    // MARK: Init

    /// Creates the page.
    ///
    /// - Parameters:
    ///   - context: The screen's context.
    ///   - bandId: Band identifier from the originating link.
    ///   - name: Band member roster label known from the originating link, if any.
    ///   - bandType: Band size, when the originating row already knew it.
    ///   - teamKey: Stable member-account-id roster key, when already known.
    init(context: UKContext, bandId: String, name: String?, bandType: String?, teamKey: String?) {
        self.bandId = bandId
        self.name = name
        self.bandType = bandType.flatMap(BandType.init(rawValue:))
        self.teamKey = teamKey
        selectedRankBy = PagePreferenceStore().value(PagePreferences.bandDetailRankBy)
        super.init(context: context)
    }

    deinit {
        for task in [detailTask, historyTask, songsTask, lookupTask, settingsTask, accessTask, coverageTask] { task?.cancel() }
    }

    // MARK: Derived

    private var isResolvable: Bool { bandType != nil && teamKey?.isEmpty == false }

    /// The metric in effect: Total Score while Settings › Experimental Ranks is off.
    private var rankBy: BandRankingMetric { selectedRankBy.coerced(experimentalRanks: experimentalRanks) }

    private var showsRankBy: Bool {
        guard experimentalRanks, isResolvable, case .loaded = detailState else { return false }
        return true
    }

    /// The loaded roster's names (web `formatBandTitle`), else the originating link's label.
    private var pageTitle: String {
        if case let .loaded(detail) = detailState {
            return BandPageFormatting.title(memberNames: detail.members.map(\.resolvedName))
        }
        return name.map { BandPageFormatting.title(memberNames: [$0]) } ?? "Band"
    }

    private var bestSongId: String? {
        if case let .loaded(extremes) = songsState { return extremes.best.first?.songId }
        return nil
    }

    private var hasNavigator: Bool { context.navigator != nil }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        installQuickLinks()
        refresh.addAction(UIAction { [weak self] _ in self?.pullToRefresh() }, for: .valueChanged)
        scrollView.refreshControl = refresh
        scrollView.ukScrollsOnlyWhenOverflowing()
        updateTitle()
        renderedExperimental = experimentalRanks
        settingsTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UKSettings.didChange) {
                self?.settingsChanged()
            }
        }
        render()
        lastDataToken = session.syncToken(for: Self.dataSyncDomains)
        lastOfflineToken = session.syncToken(for: [.offlineData])
        lastConnectivity = session.dataRouter.connectivity
        syncObserver = UKSyncRefreshObserver(session: session, domains: Self.dataSyncDomains + [.offlineData], view: view) { [weak self] in
            guard let self, self.loaded || self.detailState.isOfflineFailure else { return false }
            let dataToken = self.session.syncToken(for: Self.dataSyncDomains)
            let offlineToken = self.session.syncToken(for: [.offlineData])
            let dataChanged = self.lastDataToken != dataToken
            let offlineChanged = self.lastOfflineToken != offlineToken
            self.lastDataToken = dataToken
            self.lastOfflineToken = offlineToken
            if self.detailState.isOfflineFailure {
                self.lastConnectivity = self.session.dataRouter.connectivity
                self.pendingOnlineRecovery = false
                self.loadDetail()
                self.loadSongLookup()
                return true
            }
            if dataChanged {
                self.lastConnectivity = self.session.dataRouter.connectivity
                self.pendingOnlineRecovery = false
                self.refreshLinks()
                self.loadDetail()
                self.loadSongLookup()
                return true
            }
            if offlineChanged {
                self.refreshOfflineGatingInPlace()
            }
            return true
        }
        if isResolvable {
            loadDetail()
            loadSongLookup()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncObserver?.viewWillAppear()
        if ukRoute != nil { ukInstallAccountItems() }
        UKRefreshCommands.shared.register(self) { [weak self] in await self?.refreshAll() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        UKRefreshCommands.shared.unregister(self)
    }

    override var usesShellBarItems: Bool { ukRoute != nil && ukShell != nil }

    override var ukPageTools: [UKPageTool] {
        var tools = super.ukPageTools
        if showsRankBy, let rankByItem {
            tools.append(UKPageTool(
                order: PageToolOrder.primary,
                item: rankByItem,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ))
        }
        return tools
    }

    private func updateTitle() {
        ukSetPageTitle(pageTitle, mode: .large, role: .root)
    }

    private func settingsChanged() {
        guard isViewLoaded, renderedExperimental != experimentalRanks else { return }
        renderedExperimental = experimentalRanks
        render()
    }

    // MARK: Render

    private func render() {
        guard isViewLoaded else { return }
        updateTitle()
        rebuildRankByItem()
        guard isResolvable else {
            let empty = UKEmptyStateView(
                "Band Not Available", systemImage: "person.3",
                subtitle: "Open this band from Player Bands, Band Rankings or a song's Band Scores to see its details.",
                identifier: "fst.band.unresolved"
            )
            empty.hingeProvider = hingeProvider
            showState(empty)
            pageToolsChanged()
            return
        }
        switch detailState {
        case .loading:
            let loading = UKLoadingView(accessibilityLabel: "Loading band", placement: .fill)
            loading.hingeProvider = hingeProvider
            showState(loading)
        case let .failed(issue):
            let status = UKServiceStatusView(issue, title: "Band unavailable", retry: { [weak self] in self?.loadDetail() }, navigator: context.navigator)
            status.ukContain(identifier: "fst.band.error")
            showState(status)
        case let .loaded(detail):
            renderLoaded(detail)
        }
        pageToolsChanged()
    }

    private func renderLoaded(_ detail: BandDetail) {
        if mounted {
            if let bandType { subtitleLabel?.text = BandPageFormatting.subtitle(bandType: bandType, appearances: detail.songsPlayed) }
            summaryGrid?.setTiles(BandDetailScreen.summaryTiles(detail, bandType: bandType).map { tile in
                var tile = tile
                tile.offlineGate = linkState(tile.link).hint
                return tile
            })
            statisticsGrid?.setTiles(statisticsTiles(detail))
            updateMembers(detail)
            renderSummaryNotice()
            renderHistory()
            renderSongs()
            return
        }
        var header: [UIView] = []
        header.append(summaryNoticeHost)
        if let bandType {
            let label = UKLabel(
                BandPageFormatting.subtitle(bandType: bandType, appearances: detail.songsPlayed), style: .subheadline, weight: .semibold
            )
            label.accessibilityIdentifier = "fst.band.subtitle"
            subtitleLabel = label
            header.append(UKProfileInset(label, horizontal: UKProfileMetrics.headerInset, bottom: -8))
        }
        let members = membersSection(detail)
        let summary = summarySection(detail)
        let statistics = statisticsSection(detail)
        let history = historySection(detail)
        let (bestSongs, worstSongs) = songsCells()
        let cards = [members, summary, statistics, history, bestSongs, worstSongs]
        let historyIndex = cards.firstIndex { $0 === history }
        cardGrid = reconcileProfileBody(UKProfilePageBody(
            header: header,
            cards: cards,
            cardFits: { [weak self] index, width, traits in
                guard !traits.preferredContentSizeCategory.isAccessibilityCategory else { return false }
                guard index == historyIndex else { return true }
                return self?.historyChart?.fitsColumn(cardWidth: width, traits: traits) ?? true
            }
        ), headerIDs: ["summary-note"] + (bandType == nil ? [] : ["subtitle"]),
            cardIDs: ["members", "summary", "statistics", "history", "best", "worst"], footerIDs: [],
            motion: .resolve(reason: .initialLoad, hasLoadedContent: false, reduceMotion: true,
                stillBackground: false, keepFades: false, fadeInEnabled: false))
        if !mounted {
            for (index, view) in ([header, cards].flatMap { $0 }).enumerated() { UKFadeIn.fadeIn(view, staggerIndex: index) }
        }
        mounted = true
        renderedRankBy = nil
        renderSummaryNotice()
        setQuickLinks([
            (QuickLinkSection(id: "members", title: "Members", icon: .system("person.3.fill")), members),
            (QuickLinkSection(id: "summary", title: "Summary", icon: .system("list.bullet")), summary),
            (QuickLinkSection(id: "statistics", title: "Statistics", icon: .system("chart.bar.fill")), statistics),
            (QuickLinkSection(id: "rank-history", title: "Rank History", icon: .system("chart.line.uptrend.xyaxis")), history),
            (QuickLinkSection(id: "songs", title: "Songs", icon: .system("music.note")), bestSongs),
        ])
        renderHistory()
        renderSongs()
    }

    private func heading(_ title: String, subtitle: String? = nil) -> UIView {
        let header = UKSectionHeaderView(title, subtitle: subtitle, usesSwiftUILeading: true, hingeProvider: hingeProvider)
        return UKProfileInset(header, horizontal: UKProfileMetrics.headerInset)
    }

    private func layoutProvider() -> DeviceLayout { layout }

    // MARK: Members

    /// Web `MembersSection`: one card per member (name, instrument icons, chevron) opening
    /// the player's profile, in the web's auto-fit card grid.
    private func membersSection(_ detail: BandDetail) -> UIView {
        let grid = UKProfileColumnGrid(columns: .adaptive(minimum: BandMemberCard.minimumWidth), spacing: 8)
        grid.layoutProvider = { [weak self] in self?.layout ?? .standardPhone }
        memberGrid = grid
        updateMembers(detail)
        let section = UKProfileSection([heading("Members"), grid], spacing: 8)
        section.ukContain(identifier: "fst.band.members-section")
        return section
    }

    private func updateMembers(_ detail: BandDetail) {
        guard let grid = memberGrid else { return }
        let ids = detail.members.map(\.accountId)
        let motion = InPlaceRefreshMotion.resolve(reason: .backgroundSync, hasLoadedContent: true,
            reduceMotion: UKAccessibility.reduceMotion, stillBackground: DebugAnimationOverride.stillBackground,
            keepFades: DebugAnimationOverride.keepFades, fadeInEnabled: UKFadeIn.isEnabled)
        memberReconciler.reconcile(ids, in: memberStack, make: { id in
            let member = detail.members.first { $0.accountId == id }!
            return UKBandMemberCardView(member: member) { [weak self] route in self?.context.navigator?.push(route) }
        }, update: { id, view in
            if let member = detail.members.first(where: { $0.accountId == id }), let view = view as? UKBandMemberCardView {
                view.update(member)
                view.setAllowsProfile(self.memberAccess[id] ?? (self.session.dataRouter.connectivity != .offline))
            }
        }, motion: motion)
        grid.setCells(ids.compactMap { memberReconciler.view(for: $0) })
        accessTask?.cancel()
        accessTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var access: [String: Bool] = [:]
            for member in detail.members { access[member.accountId] = await self.session.dataRouter.allowsProfile(member.accountId) }
            guard !Task.isCancelled else { return }
            self.memberAccess = access
            for (id, value) in access { (self.memberReconciler.view(for: id) as? UKBandMemberCardView)?.setAllowsProfile(value) }
        }
    }

    private func renderSummaryNotice() {
        let desired = (summary, summaryNotice)
        guard renderedSummaryNotice.0 != desired.0 || renderedSummaryNotice.1 != desired.1 else { return }
        renderedSummaryNotice = desired
        summaryNoticeHost.subviews.forEach { $0.removeFromSuperview() }
        guard summary else { return }
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        if let summaryNotice {
            stack.addArrangedSubview(UKServiceStatusInlineView(.offlineUnavailable(.sync(summaryNotice)), scope: "band-summary", retry: {}, navigator: context.navigator))
        }
        let note = UKLabel("Only unfiltered global ranking statistics are available offline.", style: .footnote, color: BrandUIColors.textMuted)
        note.accessibilityIdentifier = "fst.band.offline-summary-note"
        stack.addArrangedSubview(note)
        summaryNoticeHost.ukPin(stack)
    }

    // MARK: Summary and statistics

    private func summarySection(_ detail: BandDetail) -> UIView {
        let grid = makeGrid(BandDetailScreen.summaryTiles(detail, bandType: bandType), scope: "summary")
        summaryGrid = grid
        let section = UKProfileSection([heading("Band Summary"), grid], spacing: 8)
        section.ukContain(identifier: "fst.band.summary-section")
        return section
    }

    private func statisticsTiles(_ detail: BandDetail) -> [StatTile] {
        BandDetailScreen.statisticsTiles(
            detail, bandType: bandType, bestSongId: bestSongId, experimentalRanks: experimentalRanks,
            linkFilter: { [hasNavigator] link in hasNavigator ? link : nil }
        )
        .map { tile in
            var tile = tile
            tile.offlineGate = linkState(tile.link).hint
            return tile
        }
    }

    private func linkState(_ link: PlayerStatLink?) -> TileLinkState {
        ProfileLinkCapabilities.resolve(
            tier: tier,
            connectivity: session.dataRouter.connectivity,
            isRankingAvailable: { [committedBandMetrics] link in
                if case let .bandRankings(_, metric, _) = link {
                    return committedBandMetrics.contains(metric)
                }
                return false
            }
        )(link)
    }

    private func refreshOfflineGatingInPlace() {
        guard let bandType, let teamKey, !teamKey.isEmpty else { return }
        let currentConnectivity = session.dataRouter.connectivity
        let recoveredOnline = currentConnectivity != .offline && (pendingOnlineRecovery || lastConnectivity == .offline)
        lastConnectivity = currentConnectivity
        pendingOnlineRecovery = recoveredOnline
        coverageTask?.cancel()
        coverageTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let id = await self.resolvedBandId(bandType: bandType, teamKey: teamKey)
            let selected = self.session.selectedBand?.teamKey == teamKey
            let updatedMetrics = await self.session.dataRouter.committedBandRankingMetrics(bandType: bandType)
            let updatedTier = OfflineProfileTier.resolve(
                isSelectedSubject: selected,
                presence: await self.session.dataRouter.bandPresence(
                    id, artifacts: OfflineReadRequest.bandProfile(bandId: id, bandType: bandType, teamKey: teamKey).requiredArtifacts
                )
            )
            let decision = await self.session.offlineRoute(
                .bandProfile(bandId: id, bandType: bandType, teamKey: teamKey), selected: selected
            )
            guard !Task.isCancelled else { return }
            self.committedBandMetrics = updatedMetrics
            let transition = BandDetailOfflinePolicy.retainsGatedFullDetail(
                route: decision.route,
                hasFullDetail: self.hasFullDetail,
                isLoaded: self.loaded,
                connectivity: self.session.dataRouter.connectivity
            )
            if self.hasFullDetail {
                self.tier = updatedTier
                self.summary = transition.summary
                self.summaryNotice = transition.notice
                self.renderSummaryNotice()
                self.refreshLinks(refreshCoverage: false)
                if recoveredOnline {
                    self.pendingOnlineRecovery = false
                    if case .failed = self.historyState { self.loadHistory() }
                    if case .failed = self.songsState { self.loadSongs() }
                    if self.songsById.isEmpty { self.loadSongLookup() }
                }
                return
            }
            let hasLocalFullDetail: Bool
            if case .local = decision.route { hasLocalFullDetail = true } else { hasLocalFullDetail = false }
            if currentConnectivity != .offline || hasLocalFullDetail {
                self.pendingOnlineRecovery = false
                self.loadDetail()
                if self.songsById.isEmpty { self.loadSongLookup() }
                return
            }
            self.tier = selected ? .selectedUnsynced : .leaderboardSummary
            self.summary = transition.summary
            self.summaryNotice = transition.notice
            self.renderSummaryNotice()
            self.refreshLinks(refreshCoverage: false)
        }
    }

    private func refreshLinks(refreshCoverage: Bool = true) {
        if refreshCoverage, let bandType {
            coverageTask?.cancel()
            coverageTask = Task { @MainActor [weak self] in
                guard let self else { return }
                let updated = await self.session.dataRouter.committedBandRankingMetrics(bandType: bandType)
                guard !Task.isCancelled, updated != self.committedBandMetrics else { return }
                self.committedBandMetrics = updated
                self.refreshLinks(refreshCoverage: false)
            }
        }
        guard case let .loaded(detail) = detailState else { return }
        summaryGrid?.setTiles(BandDetailScreen.summaryTiles(detail, bandType: bandType).map { tile in
            var tile = tile
            tile.offlineGate = linkState(tile.link).hint
            return tile
        })
        statisticsGrid?.setTiles(statisticsTiles(detail))
        updateMembers(detail)
        songNavigationAllowed = BandDetailOfflinePolicy.allowsSongNavigation(
            connectivity: session.dataRouter.connectivity,
            summary: summary,
            tier: tier,
            hasCatalogSong: true
        )
        renderSongs()
    }

    private func allowsSongNavigation(for songId: String) -> Bool {
        BandDetailOfflinePolicy.allowsSongNavigation(
            connectivity: session.dataRouter.connectivity,
            summary: summary,
            tier: tier,
            hasCatalogSong: songsById[songId] != nil
        )
    }

    private func statisticsSection(_ detail: BandDetail) -> UIView {
        let grid = makeGrid(statisticsTiles(detail), scope: "statistics")
        statisticsGrid = grid
        let section = UKProfileSection([heading("Band Statistics"), grid], spacing: 8)
        section.ukContain(identifier: "fst.band.statistics-section")
        return section
    }

    private func makeGrid(_ tiles: [StatTile], scope: String) -> UKStatGridView {
        let grid = UKStatGridView(
            tiles: tiles, scope: scope, identifierPrefix: BandDetailScreen.statIdentifierPrefix,
            layoutProvider: { [weak self] in self?.layout ?? .standardPhone }
        )
        grid.onSelect = { [weak self] link in
            guard let self, !self.linkState(link).isGated else { return }
            UKProfileLinks.follow(link, context: self.context)
        }
        return grid
    }

    // MARK: Rank history

    /// Web `BandRankHistoryChart`: the Player profile's rank-history chart plotting the Rank
    /// By metric, in its card with the 30-day hint and history status.
    private func historySection(_ detail: BandDetail) -> UIView {
        historyHost.subviews.forEach { $0.removeFromSuperview() }
        historyHost.translatesAutoresizingMaskIntoConstraints = false
        historyHost.ukContain(identifier: "fst.band.history-section")
        return historyHost
    }

    private func historySubtitle(_ history: BandRankHistoryResponse?) -> String {
        BandPageFormatting.historySubtitle(
            days: history?.days ?? BandPageFormatting.historyDays,
            status: history?.historyStatus, message: history?.historyMessage
        )
    }

    private var historyWidth: CGFloat { historyHost.width }

    private func renderHistory() {
        guard case .loaded = detailState else { return }
        let history: BandRankHistoryResponse?
        if case let .loaded(response) = historyState { history = response } else { history = nil }
        let flushChart: Bool
        if case let .loaded(history) = historyState {
            flushChart = !history.rankedChronological(for: rankBy).isEmpty
        } else {
            flushChart = false
        }
        if case let .loaded(history) = historyState, let chart = historyChart, renderedRankBy == rankBy {
            let points = history.rankedChronological(for: rankBy)
            if !points.isEmpty {
                chart.update(RankHistoryCharts.points(points, metric: rankBy, totalRankedTeams: totalRankedTeams))
                return
            }
        }
        historyChart = nil
        historyHost.subviews.forEach { $0.removeFromSuperview() }
        let section = UKGroupSectionView(
            header: UKSectionHeaderView(
                "Band Rank History", subtitle: historySubtitle(history), usesSwiftUILeading: true
            ),
            rows: flushChart ? .flush(separatorInset: 0) : .padded
        )
        switch historyState {
        case .loading:
            let loading = UKLoadingView(accessibilityLabel: "Loading band rank history")
            loading.heightAnchor.constraint(equalToConstant: RankHistoryCharts.plotHeight).isActive = true
            section.setRows([loading])
        case let .failed(issue):
            let status = UKServiceStatusInlineView(issue, scope: "band.history", retry: { [weak self] in self?.loadHistory() }, navigator: context.navigator)
            section.ukContain(identifier: issue == .offlineUnavailable(.profileDetailRequiresConnection(.bandRankHistory)) ? "fst.band.rank-history.offline" : "fst.band.rank-history.error")
            section.setRows([status])
        case let .loaded(history):
            let ranked = history.rankedChronological(for: rankBy)
            if ranked.isEmpty {
                section.setRows([UKGroupSectionView.contentNote(
                    "No band rank history yet.", identifier: "fst.band.history-empty"
                )])
            } else {
                let chart = UKRankHistoryChartView(
                    points: RankHistoryCharts.points(ranked, metric: rankBy, totalRankedTeams: totalRankedTeams),
                    valueKind: .band(rankBy), title: "Band rank history", identifierPrefix: "fst.band.rank-history",
                    initialCardWidth: historyWidth,
                    layoutProvider: { [weak self] in self?.layout ?? .standardPhone }
                )
                historyChart = chart
                renderedRankBy = rankBy
                section.setRows([chart])
            }
        }
        historyHost.ukPin(section)
        cardGrid?.invalidateContentFit()
    }

    // MARK: Songs

    /// Web `BandSongsSection`: Five Best Songs then Five Worst Songs, each under its heading
    /// and description, one card per song opening Song Detail.
    private func songsCells() -> (UIView, UIView) {
        bestSongsHost.translatesAutoresizingMaskIntoConstraints = false
        worstSongsHost.translatesAutoresizingMaskIntoConstraints = false
        return (bestSongsHost, worstSongsHost)
    }

    private func renderSongs() {
        guard case .loaded = detailState else { return }
        switch songsState {
        case let .loaded(extremes):
            let best = extremes.best.map { "\($0.songId)|\(songsById[$0.songId]?.title ?? "")|\($0.percentile)" }
            let worst = extremes.worst.map { "\($0.songId)|\(songsById[$0.songId]?.title ?? "")|\($0.percentile)" }
            let next = RenderedSongsState.loaded(best, worst)
            if renderedSongsState == next {
                for (key, row) in songRows {
                    let songId = key.split(separator: "|", maxSplits: 1).last.map(String.init) ?? key
                    row.setAllowsNavigation(allowsSongNavigation(for: songId))
                }
                return
            }
            renderedSongsState = next
        case .loading:
            if renderedSongsState == .loading { return }
            renderedSongsState = .loading
        case let .failed(issue):
            let next = RenderedSongsState.failed(issue)
            if renderedSongsState == next { return }
            renderedSongsState = next
        }
        songRows.removeAll()
        bestSongsHost.subviews.forEach { $0.removeFromSuperview() }
        worstSongsHost.subviews.forEach { $0.removeFromSuperview() }
        bestSongsHost.ukPin(songList(
            "Five Best Songs", description: BandPageFormatting.bestSongsDescription(pageTitle),
            empty: "No ranked band songs yet.", id: "best", entries: \.best
        ))
        worstSongsHost.ukPin(songList(
            "Five Worst Songs", description: BandPageFormatting.worstSongsDescription(pageTitle),
            empty: "No additional ranked band songs yet.", id: "worst", entries: \.worst
        ))
    }

    private func songList(
        _ heading: String, description: String, empty: String, id: String,
        entries: KeyPath<BandSongExtremesResponse, [BandSongPerformanceEntry]>
    ) -> UIView {
        var views: [UIView] = [self.heading(heading, subtitle: description)]
        switch songsState {
        case .loading:
            let section = UKGroupSectionView()
            section.setRows([UKLoadingView(accessibilityLabel: "Loading \(heading)")])
            views.append(section)
        case let .failed(issue):
            let section = UKGroupSectionView()
            let status = UKServiceStatusInlineView(issue, scope: "band.songs.\(id)", retry: { [weak self] in self?.loadSongs() }, navigator: context.navigator)
            section.ukContain(identifier: issue == .offlineUnavailable(.profileDetailRequiresConnection(.bandExtremes)) ? "fst.band.extremes.offline" : "fst.band.songs.\(id).error")
            section.setRows([status])
            views.append(section)
        case let .loaded(extremes):
            let rows = extremes[keyPath: entries]
            if rows.isEmpty {
                let section = UKGroupSectionView()
                let title = UKLabel(empty, style: .headline, usesSwiftUILeading: true)
                let note = UKLabel(description, style: .footnote, usesSwiftUILeading: true)
                let stack = UIStackView(arrangedSubviews: [title, note])
                stack.axis = .vertical
                stack.spacing = 4
                stack.isAccessibilityElement = true
                stack.accessibilityLabel = "\(empty), \(description)"
                stack.accessibilityTraits = .staticText
                stack.accessibilityIdentifier = "fst.band.\(id)-songs-empty"
                section.setRows([stack])
                views.append(section)
            } else {
                let list = UKProfileSection(rows.map { entry in
                    let row = UKBandSongRowView(entry: entry, song: songsById[entry.songId], session: session, layoutProvider: { [weak self] in self?.layout ?? .standardPhone }) { [weak self] route in
                        self?.context.navigator?.push(route)
                    }
                    row.setAllowsNavigation(allowsSongNavigation(for: entry.songId))
                    songRows["\(id)|\(entry.songId)"] = row
                    return row
                }, spacing: 8)
                views.append(list)
                UKFadeIn.fadeIn(list)
            }
        }
        let section = UKProfileSection(views, spacing: 8)
        section.ukContain(identifier: "fst.band.\(id)-songs")
        return section
    }

    // MARK: Page tools

    func populatePageMenu(_ state: inout PageToolMenuState) {
        guard isResolvable, case .loaded = detailState else { return }
        state.rankBy = RankByMenuCommands(
            options: RankByMenuCommands.bandOptions(experimentalRanks: experimentalRanks), selected: rankBy.rawValue
        ) { [weak self] id in
            if let metric = BandRankingMetric(rawValue: id) { self?.selectRankBy(metric) }
        }
    }

    private func selectRankBy(_ metric: BandRankingMetric) {
        guard selectedRankBy != metric else { return }
        selectedRankBy = metric
        PagePreferenceStore().set(PagePreferences.bandDetailRankBy, metric)
        rebuildRankByItem()
        pageToolsChanged()
        loadHistory()
    }

    private func rebuildRankByItem() {
        guard showsRankBy else {
            rankByItem = nil
            return
        }
        let current = rankBy
        let actions = BandRankingMetric.enabled(experimentalRanks: experimentalRanks).map { metric in
            let action = UIAction(title: metric.label, state: metric == current ? .on : .off) { [weak self] _ in
                self?.selectRankBy(metric)
            }
            action.accessibilityIdentifier = "fst.band-rankings.rank-by.\(metric.rawValue)"
            return action
        }
        let item = UIBarButtonItem(title: current.label, image: UIImage(systemName: "arrow.up.arrow.down"), menu: UIMenu(title: "Rank By", options: .singleSelection, children: actions))
        item.preferredMenuElementOrder = .fixed
        item.tintColor = BrandUIColors.textPrimary
        item.accessibilityLabel = current.label
        item.accessibilityIdentifier = "fst.band-rankings.rank-by-menu"
        rankByItem = item
    }

    // MARK: Loading

    /// Load the band's ranking row, then its history and songs.
    ///
    /// - Parameter force: Reissue the read behind a spinner (pull-to-refresh).
    private func loadDetail(force: Bool = false) {
        guard let bandType, let teamKey, !teamKey.isEmpty else { return }
        lastConnectivity = session.dataRouter.connectivity
        pendingOnlineRecovery = false
        detailTask?.cancel()
        if !loaded { detailState = .loading }
        if force, !loaded { render() }
        detailTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.readDetail(bandType: bandType, teamKey: teamKey)
        }
    }

    private var loaded: Bool {
        if case .loaded = detailState { return true }
        return false
    }

    private func readDetail(bandType: BandType, teamKey: String) async {
        do {
            let id = await resolvedBandId(bandType: bandType, teamKey: teamKey)
            let selected = session.selectedBand?.teamKey == teamKey
            committedBandMetrics = await session.dataRouter.committedBandRankingMetrics(bandType: bandType)
            tier = OfflineProfileTier.resolve(isSelectedSubject: selected, presence: await session.dataRouter.bandPresence(id, artifacts: OfflineReadRequest.bandProfile(bandId: id, bandType: bandType, teamKey: teamKey).requiredArtifacts))
            let decision = await session.offlineRoute(.bandProfile(bandId: id, bandType: bandType, teamKey: teamKey), selected: selected)
            let transition = BandDetailOfflinePolicy.retainsGatedFullDetail(
                route: decision.route,
                hasFullDetail: hasFullDetail,
                isLoaded: loaded,
                connectivity: session.dataRouter.connectivity
            )
            if transition.retain {
                summary = transition.summary
                summaryNotice = transition.notice
                renderSummaryNotice()
                refreshLinks(refreshCoverage: false)
                return
            }
            let payload = try await session.bandProfile(bandType: bandType, teamKey: teamKey)
            try Task.checkCancellation()
            let isSummaryPayload = transition.summary || payload.isSummary
            summary = isSummaryPayload
            summaryNotice = isSummaryPayload ? transition.notice : nil
            if isSummaryPayload {
                if !hasFullDetail { tier = selected ? .selectedUnsynced : .leaderboardSummary }
            } else {
                hasFullDetail = true
            }
            totalRankedTeams = payload.totalRankedTeams
            detailState = .loaded(payload.detail)
            songNavigationAllowed = BandDetailOfflinePolicy.allowsSongNavigation(
                connectivity: session.dataRouter.connectivity,
                summary: summary,
                tier: tier,
                hasCatalogSong: true
            )
            render()
            loadHistory()
            syncObserver?.flushIfNeeded()
            loadSongs()
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            if !loaded {
                detailState = .failed(ServiceIssue(error))
                render()
                if detailState.isOfflineFailure {
                    syncObserver?.flushIfNeeded()
                }
            }
        }
    }

    private func resolvedBandId(bandType: BandType, teamKey: String) async -> String {
        await session.resolvedBandId(bandId, bandType: bandType, teamKey: teamKey)
    }

    private func loadHistory() {
        guard let bandType, let teamKey, !teamKey.isEmpty else { return }
        if summary, (!hasFullDetail || session.dataRouter.connectivity == .offline) {
            if case .loaded = historyState {} else { historyState = .failed(.offlineUnavailable(.profileDetailRequiresConnection(.bandRankHistory))) }
            renderHistory()
            return
        }
        historyTask?.cancel()
        if case .loaded = historyState {} else { historyState = .loading; renderHistory() }
        historyTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.readHistory(bandType: bandType, teamKey: teamKey)
        }
    }

    private func readHistory(bandType: BandType, teamKey: String) async {
        do {
            let payload = try await session.bandRankHistory(bandType: bandType, teamKey: teamKey)
            try Task.checkCancellation()
            historyState = .loaded(payload.response)
        } catch is CancellationError {
            return
        } catch {
            if case .loaded = historyState {} else { historyState = .failed(ServiceIssue(error)) }
        }
        renderHistory()
    }

    private func loadSongs() {
        guard let bandType, let teamKey, !teamKey.isEmpty else { return }
        if summary, (!hasFullDetail || session.dataRouter.connectivity == .offline) {
            if case .loaded = songsState {} else { songsState = .failed(.offlineUnavailable(.profileDetailRequiresConnection(.bandExtremes))) }
            renderSongs()
            return
        }
        songsTask?.cancel()
        if case .loaded = songsState {} else { songsState = .loading; renderSongs() }
        songsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.readSongs(bandType: bandType, teamKey: teamKey)
        }
    }

    private func readSongs(bandType: BandType, teamKey: String) async {
        do {
            let payload = try await session.bandSongExtremes(bandType: bandType, teamKey: teamKey)
            try Task.checkCancellation()
            songsState = .loaded(payload.response)
        } catch is CancellationError {
            return
        } catch {
            if case .loaded = songsState {} else { songsState = .failed(ServiceIssue(error)) }
        }
        renderSongs()
        if case let .loaded(detail) = detailState { statisticsGrid?.setTiles(statisticsTiles(detail)) }
    }

    /// Build the songId to catalogue lookup used to enrich Best/Worst Songs rows. Best-effort:
    /// a failed or not-yet-loaded catalogue leaves rows on the raw `songId` fallback.
    private func loadSongLookup() {
        lookupTask?.cancel()
        lookupTask = Task { @MainActor [weak self] in
            guard let self, let payload = try? await self.session.catalog() else { return }
            self.songsById = Dictionary(payload.catalog.songs.map { ($0.songId, $0) }, uniquingKeysWith: { first, _ in first })
            self.renderSongs()
        }
    }

    private func pullToRefresh() {
        Task { @MainActor [weak self] in
            await self?.refreshAll()
            self?.refresh.endRefreshing()
        }
    }

    private func refreshAll() async {
        guard let bandType, let teamKey, !teamKey.isEmpty else { return }
        if !loaded { detailState = .loading; render() }
        await readDetail(bandType: bandType, teamKey: teamKey)
    }
}

// MARK: - Member card

/// Web `BandMemberCard` (``BandMemberCard``): the member's name over their instrument icons
/// (32 pt) and a chevron, on the shared band-row card, opening their profile.
final class UKBandMemberCardView: UIControl {
    private var member: BandMember
    private let onOpen: (AppRoute) -> Void
    private let name = UKRowLabel("", font: UKFont.font(.body, weight: .bold))
    private let icons = UIStackView()
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.forward"))

    /// Creates the card.
    ///
    /// - Parameters:
    ///   - member: The band member.
    ///   - onOpen: Opens the player's profile.
    init(member: BandMember, onOpen: @escaping (AppRoute) -> Void) {
        self.member = member
        self.onOpen = onOpen
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let card = UKCardView(cornerRadius: UKProfileMetrics.rowCornerRadius)
        card.isUserInteractionEnabled = false
        ukPin(card)
        name.text = member.resolvedName
        var column: [UIView] = [name]
        member.chartedInstruments.map {
            UKInstrumentIconView($0, size: 32, hidesFromAccessibility: true)
        }.forEach(icons.addArrangedSubview)
        icons.spacing = 6
        let holder = UIStackView(arrangedSubviews: [icons, UIView()])
        holder.isHidden = member.chartedInstruments.isEmpty
        column.append(holder)
        let details = UIStackView(arrangedSubviews: column)
        details.axis = .vertical
        details.spacing = 8
        chevron.tintColor = BrandUIColors.textMuted
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: UKFont.font(.footnote, weight: .semibold))
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [details, chevron])
        row.spacing = 8
        row.alignment = .center
        row.isUserInteractionEnabled = false
        ukPin(row, insets: UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
        heightAnchor.constraint(greaterThanOrEqualToConstant: UKLeaderboardRowMetrics.minHeight).isActive = true
        isAccessibilityElement = true
        accessibilityLabel = BandMemberCard.spokenLabel(member)
        accessibilityHint = "Opens player profile"
        accessibilityTraits = .button
        accessibilityIdentifier = "fst.band.member.\(member.accountId)"
        addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onOpen(.player(accountId: self.member.accountId, displayName: self.member.displayName))
        }, for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Updates metadata on a surviving member row.
    func update(_ member: BandMember) {
        if self.member.chartedInstruments != member.chartedInstruments {
            icons.arrangedSubviews.forEach { $0.removeFromSuperview() }
            member.chartedInstruments.map { UKInstrumentIconView($0, size: 32, hidesFromAccessibility: true) }
                .forEach(icons.addArrangedSubview)
            icons.superview?.isHidden = member.chartedInstruments.isEmpty
        }
        self.member = member
        name.text = member.resolvedName
        accessibilityLabel = BandMemberCard.spokenLabel(member)
        accessibilityHint = "Opens player profile"
    }

    /// Gates an absent offline member in place without dimming the data.
    func setAllowsProfile(_ allowed: Bool) {
        isUserInteractionEnabled = allowed
        chevron.alpha = allowed ? 1 : 0
        accessibilityTraits = allowed ? .button : [.button, .notEnabled]
        accessibilityHint = allowed ? "Opens player profile" : "Player profile is available when online."
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}

// MARK: - Song row

/// Web `PlayerSongRow` in `BandSongsSection` (``BandSongRow``): album art, title,
/// "artist · year" and the percentile pill on its own Song row card, opening Song Detail.
/// The pill drops under the song on a compact width or at accessibility sizes.
final class UKBandSongRowView: UIControl {
    private let entry: BandSongPerformanceEntry
    private let song: Song?
    private let onOpen: (AppRoute) -> Void
    private let layoutProvider: () -> DeviceLayout
    private var content: UKPercentileSongRowContent?
    private var allowsNavigation = true

    /// Creates the row.
    ///
    /// - Parameters:
    ///   - entry: Band song performance.
    ///   - song: The catalogue song, or nil before the catalogue answers or for an unknown id.
    ///   - session: Shared app session (artwork).
    ///   - layoutProvider: The window layout.
    ///   - onOpen: Opens Song Detail.
    init(
        entry: BandSongPerformanceEntry, song: Song?, session: FestivalSession,
        layoutProvider: @escaping () -> DeviceLayout, onOpen: @escaping (AppRoute) -> Void
    ) {
        self.entry = entry
        self.song = song
        self.onOpen = onOpen
        self.layoutProvider = layoutProvider
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let card = UKCardView(cornerRadius: UKProfileMetrics.rowCornerRadius)
        card.isUserInteractionEnabled = false
        ukPin(card)
        build(session: session)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        isAccessibilityElement = true
        accessibilityLabel = BandSongRow.spokenLabel(entry, song: song)
        accessibilityIdentifier = "fst.band.song-row.\(entry.songId)"
        if let song {
            accessibilityTraits = .button
            accessibilityHint = "Opens the song"
            addAction(UIAction { [weak self] _ in
                guard let self, self.allowsNavigation else { return }
                self.onOpen(.songDetail(song))
            }, for: .touchUpInside)
        } else {
            isUserInteractionEnabled = false
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) { (self: UKBandSongRowView, _) in
            self.rebuild(session: session)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Offline band summary has no song navigation; a retained full page keeps known songs.
    func setAllowsNavigation(_ allowed: Bool) {
        allowsNavigation = allowed && song != nil
        content?.setChevronVisible(allowsNavigation)
        isUserInteractionEnabled = allowsNavigation
        accessibilityTraits = allowsNavigation ? .button : [.button, .notEnabled]
        accessibilityHint = allowsNavigation ? "Opens the song" : "Song details are available when online."
    }

    private var twoRow: Bool {
        traitCollection.horizontalSizeClass != .regular || UKFont.isAccessibilitySize(traitCollection)
    }

    private func rebuild(session: FestivalSession) {
        build(session: session)
    }

    private func build(session: FestivalSession) {
        if let content {
            content.update(
                model: .init(
                    title: BandSongRow.title(song),
                    subtitle: BandSongRow.subtitle(song),
                    albumArt: song?.albumArt,
                    percentile: BandSongRow.percentileDisplay(entry), showsChevron: allowsNavigation
                ),
                layout: twoRow ? .stacked : .inline,
                traits: traitCollection,
                session: session
            )
            return
        }
        let view = UKPercentileSongRowContent(
            model: .init(
                title: BandSongRow.title(song),
                subtitle: BandSongRow.subtitle(song),
                albumArt: song?.albumArt,
                percentile: BandSongRow.percentileDisplay(entry), showsChevron: allowsNavigation
            ),
            layout: twoRow ? .stacked : .inline,
            traits: traitCollection,
            session: session
        )
        ukPin(view)
        content = view
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.7 : 1 }
    }
}
#endif
