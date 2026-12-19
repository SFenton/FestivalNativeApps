import SwiftUI
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - BandDetailScreen

/// `/bands/:bandId` — one band's page, matching the web client's `BandPage`
/// (`FortniteFestivalWeb/src/pages/band/BandPage.tsx`): the member names as the large
/// navigation title with a "type • N appearances" line under it (web `PageHeader`),
/// then Members cards, Band Summary and Band Statistics stat cards, the Band Rank
/// History chart, and Five Best / Five Worst Songs (#555).
///
/// Every read here is the same pure `GET /api/rankings/bands/{bandType}` board
/// `BandRankingsScreen` uses, filtered to one `teamKey` — never
/// `/api/bands/{bandId}`, whose handler has a write side effect from a GET (see
/// `BandDetail`'s documentation in `Bands.swift`). Because a bare `bandId` cannot
/// be resolved to a `bandType`/`teamKey` by any safe endpoint, this screen needs
/// both carried from the row that linked here; without them it shows an explicit
/// "open from a band list" state rather than guessing or calling the unsafe route.
///
/// There is no "Select Band Profile" action: `FestivalSession` has no user-facing
/// selected-band identity (only a debug one), so the web's Songs Played / Full Combos
/// band-filter links are plain tiles here; adding that identity is a cross-cutting
/// session change out of this screen's scope.
struct BandDetailScreen: View {
    let session: FestivalSession
    let bandId: String
    let name: String?
    let bandType: BandType?
    let teamKey: String?

    @State private var detailState: RankLoadState<BandDetail> = .loading
    /// The board's ranked-team count, colouring the history chart's bars.
    @State private var totalRankedTeams: Int?
    @State private var historyState: RankLoadState<BandRankHistoryResponse> = .loading
    @State private var songsState: RankLoadState<BandSongExtremesResponse> = .loading
    /// The saved metric (Adjusted on first launch, web `BandPage`); read
    /// through ``rankBy``.
    @State private var selectedRankBy: BandRankingMetric
    @AppStorage(ExperimentalRanks.storageKey) private var experimentalRanks = ExperimentalRanks.defaultValue
    @State private var songsById: [String: Song] = [:]
    @State private var quickLinks = QuickLinksController()
    @State private var lastDataToken: SyncRefreshToken?
    @State private var lastOfflineToken: SyncRefreshToken?
    @State private var lastConnectivity: SyncConnectivityState?
    @State private var pendingOnlineRecovery = false
    @State private var pendingHistoryRecovery = false
    @State private var pendingSongsRecovery = false
    @State private var pendingSongLookupRecovery = false
    @State private var historyLoadToken = 0
    @State private var songsLoadToken = 0
    @State private var historyRestoreState: RankLoadState<BandRankHistoryResponse>?
    @State private var songsRestoreState: RankLoadState<BandSongExtremesResponse>?
    @State private var loadGeneration = 0
    @State private var summary = false
    @State private var summaryNotice: OfflineSyncAvailability?
    @State private var hasFullDetail = false
    @State private var tier = OfflineProfileTier.unknown
    @State private var committedBandMetrics: Set<BandRankingMetric> = []
    /// History card width, so the chart opens on its final page size.
    @State private var historyCardWidth: CGFloat = 0
    @Environment(\.deviceLayout) private var layout
    /// Set where page tools float above the iPhone tab bar (issues #92, #632).
    @Environment(\.pageToolsRegistry) private var pageTools
    /// Pushes stat-tile targets (band rankings, Song Detail); nil in hosted tests.
    @Environment(\.playerStatNavigator) private var navigator
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("fst.accessibility.reduceMotion") private var appReduceMotion = false

    /// Create the screen.
    ///
    /// - Parameters:
    ///   - session: Shared app session (API client, selected profile, caches).
    ///   - bandId: Band identifier from the originating link.
    ///   - name: Band member roster label known from the originating link, if any.
    ///   - bandType: Band size, when the originating row already knew it.
    ///   - teamKey: Stable member-account-id roster key, when already known.
    init(
        session: FestivalSession, bandId: String, name: String?,
        bandType: String? = nil, teamKey: String? = nil
    ) {
        self.session = session
        self.bandId = bandId
        self.name = name
        self.bandType = bandType.flatMap(BandType.init(rawValue:))
        self.teamKey = teamKey
        _selectedRankBy = State(
            initialValue: PagePreferenceStore().value(PagePreferences.bandDetailRankBy)
        )
    }

    private var isResolvable: Bool {
        bandType != nil && teamKey?.isEmpty == false
    }

    /// The metric in effect: Total Score while Settings › Experimental Ranks is off
    /// (web `BandPage`: `enableExperimentalRanks ? 'adjusted' : 'totalscore'`; pattern
    /// `experimental-ranks`).
    private var rankBy: BandRankingMetric { selectedRankBy.coerced(experimentalRanks: experimentalRanks) }

    /// Rank By is offered once a resolvable band's detail has loaded, and only with
    /// experimental ranks (Total Score is the only metric otherwise).
    private var showsRankBy: Bool {
        guard experimentalRanks, isResolvable, case .loaded = detailState else { return false }
        return true
    }

    /// The page title: the loaded roster's names (web `formatBandTitle`), else the
    /// originating link's label.
    private var title: String {
        if case let .loaded(detail) = detailState {
            return BandPageFormatting.title(memberNames: detail.members.map(\.resolvedName))
        }
        return name.map { BandPageFormatting.title(memberNames: [$0]) } ?? "Band"
    }

    var body: some View {
        Group {
            if !isResolvable {
                unresolvedView
            } else {
                content
            }
        }
        .festivalBackground(.carousel, session: session)
        .festivalNavigationTitle(title)
        // The band name as the large title, collapsing on scroll, whichever page
        // pushed it (HIG Toolbars; same as the Player profile, #555); leading in the
        // bar's row on iPhone (#632).
        .festivalTitleDisplayMode(.large)
        // Mac: View › Rank By mirrors the toolbar menu (Total Score only while
        // Experimental Ranks is off; the menu bar keeps its submenu, pattern R1).
        .macRankByCommands($selectedRankBy, experimentalRanks: experimentalRanks)
        .toolbar {
            if pageTools == nil, showsRankBy {
                ToolbarItem(placement: .festivalPageAction) {
                    BandRankByMenu(selection: $selectedRankBy)
                }
            }
            QuickLinksToolbarItem(quickLinks)
        }
        // iPhone floating page tools (issues #92, #632): Rank By before Quick Links.
        .festivalPageTool(token: rankBy, order: PageToolOrder.primary, isEnabled: showsRankBy) {
            BandRankByMenu(selection: $selectedRankBy)
        }
        .onChange(of: selectedRankBy) { _, metric in
            PagePreferenceStore().set(PagePreferences.bandDetailRankBy, metric)
        }
        .task(id: teamKey) {
            loadGeneration += 1
            let generation = loadGeneration
            await loadDetail(generation: generation)
        }
        .task {
            await loadSongLookup(generation: loadGeneration)
        }
        .task(id: SyncTaskTrigger(token: session.syncToken(for: Self.syncDomains), canRefresh: canSyncRefresh)) {
            let dataToken = session.syncToken(for: Self.dataSyncDomains)
            let offlineToken = session.syncToken(for: [.offlineData])
            guard canSyncRefresh else { return }
            guard let previousData = lastDataToken, let previousOffline = lastOfflineToken else {
                lastDataToken = dataToken
                lastOfflineToken = offlineToken
                lastConnectivity = session.dataRouter.connectivity
                return
            }
            let dataChanged = previousData != dataToken
            let offlineChanged = previousOffline != offlineToken
            guard dataChanged || offlineChanged else { return }
            if !detailState.isOfflineFailure, !dataChanged, offlineChanged {
                if await refreshOfflineGatingInPlace(offlineToken: offlineToken) { return }
            }
            var delaySeconds: UInt64 = 2
            while !Task.isCancelled,
                  (lastDataToken != dataToken || lastOfflineToken != offlineToken),
                  session.syncToken(for: Self.dataSyncDomains) == dataToken,
                  session.syncToken(for: [.offlineData]) == offlineToken {
                if await refreshInPlace() { break }
                try? await Task.sleep(nanoseconds: delaySeconds * 1_000_000_000)
                delaySeconds = min(delaySeconds * 2, 30)
            }
        }
    }

    // MARK: Unresolvable bandId

    /// Shown when only a bare `bandId` is known (e.g. a debug deep link): honest
    /// rather than silently broken, since resolving it needs the unsafe endpoint.
    private var unresolvedView: some View {
        FestivalEmptyState(
            "Band Not Available",
            systemImage: "person.3",
            subtitle: "Open this band from Player Bands, Band Rankings or a song's "
                + "Band Scores to see its details.",
            accessibilityIdentifier: "fst.band.unresolved"
        )
    }

    // MARK: Loaded content

    @ViewBuilder private var content: some View {
        switch detailState {
        case .loading:
            FestivalLoadingView(accessibilityLabel: "Loading band", placement: .fill)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(issue):
            ServiceStatusView(issue, title: "Band unavailable") {
                Task { await loadDetail() }
            }
        case let .loaded(detail):
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Web `PageHeader` subtitle: the first line under the large title,
                    // as Band Rankings shows its ranked count (`RankingsCountHeader`).
                    if let bandType {
                        RankingsCountHeader(
                            text: BandPageFormatting.subtitle(bandType: bandType, appearances: detail.songsPlayed),
                            id: "fst.band.subtitle"
                        )
                        .padding(.horizontal, 4)
                        .padding(.bottom, -12)
                    }
                    if summary {
                        if let summaryNotice {
                            ServiceStatusInline(.offlineUnavailable(.sync(summaryNotice)), scope: "band-summary", fallbackTitle: summaryNotice.title, retry: {})
                        }
                        Text("Only unfiltered global ranking statistics are available offline.")
                            .font(.footnote)
                            .foregroundStyle(FestivalText.deemphasized)
                            .accessibilityIdentifier("fst.band.offline-summary-note")
                    }
                    // New content fades in as it loads (`Common/FadeInOnLoad.swift`).
                    membersSection(detail).festivalFadeIn(isLoaded: true, index: 0)
                    summarySection(detail).festivalFadeIn(isLoaded: true, index: 1)
                    statisticsSection(detail).festivalFadeIn(isLoaded: true, index: 2)
                    rankHistorySection(detail).festivalFadeIn(isLoaded: true, index: 3)
                    songsSection(detail).festivalFadeIn(isLoaded: true, index: 4)
                }
                .padding(16)
                // Scrolling or a Quick Links jump while the sections stagger in fades the
                // rest in together (#323).
                .festivalFadeInScope()
            }
            .quickLinks(quickLinks, title: "Quick Links")
            .festivalRefreshable {
                loadGeneration += 1
                let generation = loadGeneration
                let startedDataToken = session.syncToken(for: Self.dataSyncDomains)
                let startedOfflineToken = session.syncToken(for: [.offlineData])
                let detailOK = await loadDetail(force: true, generation: generation)
                let historyOK = await loadHistory(generation: generation)
                let songsOK = await loadSongs(generation: generation)
                let lookupOK = await loadSongLookup(generation: generation)
                if detailOK && historyOK && songsOK && lookupOK,
                   !Task.isCancelled, generation == loadGeneration {
                    lastDataToken = startedDataToken
                    lastOfflineToken = startedOfflineToken
                }
            }
        }
    }

    /// A white Title Case section heading above its cards (pattern `section-headers`;
    /// the Player profile's inset).
    private func heading(_ title: String, subtitle: String? = nil) -> some View {
        FestivalSectionHeader(title, subtitle: subtitle)
            .padding(.horizontal, 4)
    }

    // MARK: Members

    /// Web `MembersSection`: one card per member (name, instrument icons, chevron)
    /// opening the player's profile, in the web's auto-fit card grid.
    private func membersSection(_ detail: BandDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Members")
            HingeGrid(
                columns: [GridItem(.adaptive(minimum: BandMemberCard.minimumWidth), spacing: 8)],
                alignment: .leading, spacing: 8
            ) {
                ForEach(detail.members) { member in
                    BandMemberCard(member: member, session: session)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.band.members-section")
        .quickLinkSection(id: "members", title: "Members", symbol: "person.3.fill")
    }

    // MARK: Summary

    /// Web `BandSummarySection`: Type, Appearances and Members stat cards.
    private func summarySection(_ detail: BandDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Band Summary")
            PlayerStatGrid(
                tiles: Self.summaryTiles(detail, bandType: bandType),
                scope: "summary", identifierPrefix: Self.statIdentifierPrefix, onSelect: open
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.band.summary-section")
        .quickLinkSection(id: "summary", title: "Summary", symbol: "list.bullet")
    }

    /// Band Detail's stat-tile identifier prefix (`fst.band.stat.<scope>.<tile>`).
    static let statIdentifierPrefix = "fst.band.stat"

    /// Web `BandSummarySection` tiles.
    ///
    /// - Parameters:
    ///   - detail: The band's ranking row.
    ///   - bandType: The band's size.
    /// - Returns: Type, Appearances and Members tiles.
    static func summaryTiles(_ detail: BandDetail, bandType: BandType?) -> [StatTile] {
        [
            StatTile(id: "type", label: "Type", value: bandType?.label ?? "—"),
            StatTile(id: "appearances", label: "Appearances", value: detail.songsPlayed.formatted()),
            StatTile(id: "members", label: "Members", value: detail.members.count.formatted()),
        ]
    }

    // MARK: Statistics

    /// Web `BandStatisticsSection`: rank tiles open the band rankings at that metric and
    /// page, Best Song Rank opens the song.
    private func statisticsSection(_ detail: BandDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Band Statistics")
            PlayerStatGrid(
                tiles: PlayerProfileTiles.gate(Self.statisticsTiles(
                    detail, bandType: bandType, bestSongId: bestSongId,
                    experimentalRanks: experimentalRanks, linkFilter: tileLink
                ), using: linkState),
                scope: "statistics", identifierPrefix: Self.statIdentifierPrefix, onSelect: open
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.band.statistics-section")
        .quickLinkSection(id: "statistics", title: "Statistics", symbol: "chart.bar.fill")
    }

    /// The best song's id once Five Best Songs has loaded (web `bestSongId`).
    private var bestSongId: String? {
        if case let .loaded(extremes) = songsState { return extremes.best.first?.songId }
        return nil
    }

    /// Web `BandStatisticsSection` tiles, in its order. The Adjusted, Weighted and FC
    /// Rate rank tiles appear only with Settings › Experimental Ranks on (web
    /// `experimentalRanksEnabled`, pattern `experimental-ranks` R1/R4).
    ///
    /// - Parameters:
    ///   - detail: The band's ranking row.
    ///   - bandType: The band's size (rank links need it).
    ///   - bestSongId: Five Best Songs' first song, for the Best Song Rank link.
    ///   - experimentalRanks: The Settings switch.
    ///   - linkFilter: Drops links that cannot be followed here (no navigator).
    /// - Returns: The statistics tiles.
    static func statisticsTiles(
        _ detail: BandDetail, bandType: BandType?, bestSongId: String?, experimentalRanks: Bool,
        linkFilter: (PlayerStatLink?) -> PlayerStatLink? = { $0 }
    ) -> [StatTile] {
        func rankLink(_ rank: Int, _ metric: BandRankingMetric) -> PlayerStatLink? {
            guard let bandType else { return nil }
            return linkFilter(PlayerStatLinks.bandRank(
                rank, metric: metric.coerced(experimentalRanks: experimentalRanks), bandType: bandType
            ))
        }
        let total = detail.totalChartedSongs
        let experimental = !experimentalRanks ? [] : [
            StatTile(
                id: "adjusted-rank", label: "Adjusted Percentile Rank",
                value: BandPageFormatting.rank(detail.adjustedSkillRank),
                link: rankLink(detail.adjustedSkillRank, .adjusted)
            ),
            StatTile(
                id: "weighted-rank", label: "Weighted Percentile Rank",
                value: BandPageFormatting.rank(detail.weightedRank),
                link: rankLink(detail.weightedRank, .weighted)
            ),
            StatTile(
                id: "fc-rate-rank", label: "FC Rate Rank",
                value: BandPageFormatting.rank(detail.fcRateRank),
                link: rankLink(detail.fcRateRank, .fcrate)
            ),
        ]
        return experimental + [
            StatTile(
                id: "total-score-rank", label: "Total Score Rank",
                value: BandPageFormatting.rank(detail.totalScoreRank),
                link: rankLink(detail.totalScoreRank, .totalscore)
            ),
            StatTile(
                id: "songs-played", label: "Songs Played",
                value: BandPageFormatting.ofTotal(detail.songsPlayed, total)
            ),
            StatTile(
                id: "full-combos", label: "Full Combos",
                value: BandPageFormatting.ofTotal(detail.fullComboCount, total),
                tint: total > 0 && detail.fullComboCount >= total ? BrandTokens.gold : nil
            ),
            StatTile(id: "total-score", label: "Total Score", value: detail.totalScore.formatted()),
            StatTile(id: "fc-rate", label: "FC Rate", value: BandPageFormatting.fcRate(detail.fcRate)),
            StatTile(id: "avg-accuracy", label: "Avg Accuracy", value: BandPageFormatting.accuracy(detail.avgAccuracy)),
            StatTile(
                id: "avg-stars", label: "Avg Stars", value: BandPageFormatting.stars(detail.avgStars),
                goldStars: BandPageFormatting.isGoldStars(detail.avgStars)
            ),
            StatTile(
                id: "best-song-rank", label: "Best Song Rank",
                value: BandPageFormatting.rank(detail.bestRank),
                link: linkFilter(PlayerStatLinks.bandBestSong(bestRank: detail.bestRank, songId: bestSongId))
            ),
            StatTile(id: "avg-rank", label: "Avg Rank", value: BandPageFormatting.averageRank(detail.avgRank)),
        ]
    }

    /// A tile's link as drawn: nil (a plain tile) without the root navigator.
    private func tileLink(_ link: PlayerStatLink?) -> PlayerStatLink? {
        navigator == nil ? nil : link
    }

    private func linkState(_ link: PlayerStatLink?) -> TileLinkState {
        ProfileLinkCapabilities.resolve(
            tier: tier,
            connectivity: session.dataRouter.connectivity,
            isRankingAvailable: { link in
                if case let .bandRankings(_, metric, _) = link {
                    return committedBandMetrics.contains(metric)
                }
                return false
            }
        )(link)
    }

    /// Follow a tapped tile through the root navigator (web
    /// `onNavigateToBandLeaderboard` / `onNavigateToSongDetail`).
    ///
    /// - Parameter link: The tapped tile's link.
    private func open(_ link: PlayerStatLink) {
        guard !linkState(link).isGated else { return }
        navigator?.follow(link, session: session)
    }

    // MARK: Rank history

    /// Web `BandRankHistoryChart`: the Player profile's rank-history chart plotting the
    /// Rank By metric, in its card with the 30-day hint and history status.
    @ViewBuilder
    private func rankHistorySection(_ detail: BandDetail) -> some View {
        VStack(spacing: 0) {
            switch historyState {
            case .loading:
                FestivalGlassSection("Band Rank History", subtitle: historySubtitle(nil)) {
                    RankHistoryPlaceholder(label: "Loading band rank history")
                }
            case let .failed(issue):
                FestivalGlassSection("Band Rank History", subtitle: historySubtitle(nil)) {
                    ServiceStatusInline(issue, scope: "band.history") { Task { await loadHistory() } }
                }
            case let .loaded(history):
                let ranked = history.rankedChronological(for: rankBy)
                FestivalGlassSection("Band Rank History", subtitle: historySubtitle(history)) {
                    if ranked.isEmpty {
                        FestivalFootnote("No band rank history yet.")
                            .accessibilityIdentifier("fst.band.history-empty")
                    } else {
                        RankHistoryCharts(
                            points: RankHistoryCharts.points(
                                ranked, metric: rankBy, totalRankedTeams: totalRankedTeams
                            ),
                            valueKind: .band(rankBy), title: "Band rank history",
                            identifierPrefix: "fst.band.rank-history",
                            motion: ChartMotion(system: systemReduceMotion, app: appReduceMotion),
                            initialChartWidth: RankHistoryCharts.chartWidth(forCardWidth: historyCardWidth)
                        )
                        // A new metric is a new series: rebuild rather than morph paging.
                        .id(rankBy)
                    }
                }
                .festivalFadeIn(isLoaded: true)
            }
        }
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width.rounded() }) { historyCardWidth = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.band.history-section")
        .quickLinkSection(id: "rank-history", title: "Rank History", symbol: "chart.line.uptrend.xyaxis")
        .task(id: "\(detail.teamKey)|\(rankBy.rawValue)") { await loadHistory() }
    }

    private func historySubtitle(_ history: BandRankHistoryResponse?) -> String {
        BandPageFormatting.historySubtitle(
            days: history?.days ?? BandPageFormatting.historyDays,
            status: history?.historyStatus, message: history?.historyMessage
        )
    }

    // MARK: Songs

    /// Web `BandSongsSection`: Five Best Songs then Five Worst Songs, each under its
    /// heading and description, one card per song opening Song Detail.
    @ViewBuilder
    private func songsSection(_ detail: BandDetail) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            songList(
                "Five Best Songs", description: BandPageFormatting.bestSongsDescription(title),
                empty: "No ranked band songs yet.", id: "best", entries: \.best
            )
            songList(
                "Five Worst Songs", description: BandPageFormatting.worstSongsDescription(title),
                empty: "No additional ranked band songs yet.", id: "worst", entries: \.worst
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.band.songs-section")
        .quickLinkSection(id: "songs", title: "Songs", symbol: "music.note")
        .task(id: detail.teamKey) { await loadSongs() }
    }

    /// One songs list: heading, description, then loading, failure, the in-card empty
    /// (web `InstrumentEmptySection`) or the song cards.
    @ViewBuilder
    private func songList(
        _ heading: String, description: String, empty: String, id: String,
        entries: KeyPath<BandSongExtremesResponse, [BandSongPerformanceEntry]>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            self.heading(heading, subtitle: description)
            switch songsState {
            case .loading:
                FestivalGlassSection {
                    FestivalLoadingView(accessibilityLabel: "Loading \(heading)")
                        .frame(maxWidth: .infinity)
                }
            case let .failed(issue):
                FestivalGlassSection {
                    ServiceStatusInline(issue, scope: "band.songs.\(id)") { Task { await loadSongs() } }
                }
            case let .loaded(extremes):
                let rows = extremes[keyPath: entries]
                if rows.isEmpty {
                    FestivalGlassSection {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(empty)
                                .font(.headline)
                                .foregroundStyle(BrandTokens.textPrimary)
                            Text(description)
                                .font(.footnote)
                                .foregroundStyle(FestivalText.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("fst.band.\(id)-songs-empty")
                    }
                } else {
                    VStack(spacing: 8) {
                        ForEach(rows) { entry in
                            BandSongRow(
                                entry: entry, song: songsById[entry.songId], session: session,
                                isGated: !BandDetailOfflinePolicy.allowsSongNavigation(
                                    connectivity: session.dataRouter.connectivity,
                                    summary: summary,
                                    tier: tier,
                                    hasCatalogSong: songsById[entry.songId] != nil
                                )
                            )
                        }
                    }
                    .festivalFadeIn(isLoaded: true)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.band.\(id)-songs")
    }

    // MARK: Loading

    private struct SyncTaskTrigger: Equatable {
        let token: SyncRefreshToken
        let canRefresh: Bool
    }

    private var isDetailLoaded: Bool {
        if case .loaded = detailState { return true }
        return false
    }

    private var canSyncRefresh: Bool {
        isDetailLoaded || detailState.isOfflineFailure
    }

    private static let dataSyncDomains: [SyncRefreshDomain] = [
        .publication, .selectedPlayerScores, .selectedBandScores, .songs,
    ]

    private static let syncDomains: [SyncRefreshDomain] = dataSyncDomains + [.offlineData]

    /// Re-evaluates offline link gating and summary state in place without issuing HTTP reads
    /// when full detail is already loaded; returns `false` when summary-only detail needs a
    /// promotion reload (reconnected online or band SQLite committed).
    @discardableResult
    private func refreshOfflineGatingInPlace(offlineToken: SyncRefreshToken) async -> Bool {
        guard let bandType, let teamKey, !teamKey.isEmpty else { return true }
        let currentConnectivity = session.dataRouter.connectivity
        let becameOnline = lastConnectivity == .offline && currentConnectivity != .offline
        lastConnectivity = currentConnectivity
        if currentConnectivity == .offline {
            pendingOnlineRecovery = false
            pendingHistoryRecovery = false
            pendingSongsRecovery = false
            pendingSongLookupRecovery = false
            if case .loading = historyState {
                historyState = historyRestoreState ?? .failed(.offlineUnavailable(.profileDetailRequiresConnection(.bandRankHistory)))
                historyRestoreState = nil
            }
            if case .loading = songsState {
                songsState = songsRestoreState ?? .failed(.offlineUnavailable(.profileDetailRequiresConnection(.bandExtremes)))
                songsRestoreState = nil
            }
        } else if becameOnline {
            pendingOnlineRecovery = true
            if case .loaded = historyState {} else { pendingHistoryRecovery = true }
            if case .loaded = songsState {} else { pendingSongsRecovery = true }
            if songsById.isEmpty { pendingSongLookupRecovery = true }
        }
        let recoveredOnline = currentConnectivity != .offline && pendingOnlineRecovery
        let id = await session.dataRouter.bandId(bandType: bandType, teamKey: teamKey) ?? bandId
        let selected = session.selectedBand?.teamKey == teamKey
        let updatedMetrics = await session.dataRouter.committedBandRankingMetrics(bandType: bandType)
        let updatedTier = OfflineProfileTier.resolve(
            isSelectedSubject: selected,
            presence: await session.dataRouter.bandPresence(
                id, artifacts: OfflineReadRequest.bandProfile(bandId: id, bandType: bandType, teamKey: teamKey).requiredArtifacts
            )
        )
        let decision = await session.offlineRoute(
            .bandProfile(bandId: id, bandType: bandType, teamKey: teamKey), selected: selected
        )
        guard !Task.isCancelled else { return true }
        committedBandMetrics = updatedMetrics
        let transition = BandDetailOfflinePolicy.retainsGatedFullDetail(
            route: decision.route,
            hasFullDetail: hasFullDetail,
            isLoaded: isDetailLoaded,
            connectivity: session.dataRouter.connectivity
        )
        if hasFullDetail {
            tier = updatedTier
            summary = transition.summary
            summaryNotice = transition.notice
            if recoveredOnline {
                let needsHistory: Bool
                if case .failed = historyState { needsHistory = true } else { needsHistory = pendingHistoryRecovery }
                if needsHistory {
                    pendingHistoryRecovery = true
                    _ = await loadHistory(generation: loadGeneration)
                    guard !Task.isCancelled else { return true }
                    pendingHistoryRecovery = false
                }
                let needsSongs: Bool
                if case .failed = songsState { needsSongs = true } else { needsSongs = pendingSongsRecovery }
                if needsSongs {
                    pendingSongsRecovery = true
                    _ = await loadSongs(generation: loadGeneration)
                    guard !Task.isCancelled else { return true }
                    pendingSongsRecovery = false
                }
                if pendingSongLookupRecovery || songsById.isEmpty {
                    pendingSongLookupRecovery = true
                    let nonSongsBefore = session.syncToken(for: [.publication, .selectedBandScores])
                    let songsBefore = session.syncToken(for: [.songs])
                    _ = await loadSongLookup(generation: loadGeneration)
                    guard !Task.isCancelled else { return true }
                    pendingSongLookupRecovery = false
                    // Absorb only the `.songs` revision emitted by our own `session.catalog()` call
                    // so a freshly recovered lookup does not trigger a redundant full-band reload.
                    if session.syncToken(for: [.publication, .selectedBandScores]) == nonSongsBefore,
                       session.syncToken(for: [.songs]) != songsBefore,
                       lastDataToken != nil {
                        lastDataToken = session.syncToken(for: Self.dataSyncDomains)
                    }
                }
                pendingOnlineRecovery = false
            }
            lastOfflineToken = offlineToken
            return true
        }
        let hasLocalFullDetail: Bool
        if case .local = decision.route { hasLocalFullDetail = true } else { hasLocalFullDetail = false }
        if currentConnectivity != .offline || hasLocalFullDetail {
            pendingOnlineRecovery = false
            pendingHistoryRecovery = false
            pendingSongsRecovery = false
            pendingSongLookupRecovery = false
            return false
        }
        tier = selected ? .selectedUnsynced : .leaderboardSummary
        summary = transition.summary
        summaryNotice = transition.notice
        lastOfflineToken = offlineToken
        return true
    }

    /// Load the band's ranking row, then its history and songs.
    ///
    /// - Parameters:
    ///   - force: Reissue every read (pull-to-refresh) rather than only the first attempt.
    ///   - generation: Generation token guarding against superseded responses overwriting newer state.
    @discardableResult
    private func loadDetail(force: Bool = false, generation: Int? = nil) async -> Bool {
        guard let bandType, let teamKey, !teamKey.isEmpty else { return false }
        let expectedGeneration: Int
        if let generation {
            expectedGeneration = generation
        } else if force {
            loadGeneration += 1
            expectedGeneration = loadGeneration
        } else {
            expectedGeneration = loadGeneration
        }
        let startedDataToken = session.syncToken(for: Self.dataSyncDomains)
        let startedOfflineToken = session.syncToken(for: [.offlineData])
        lastConnectivity = session.dataRouter.connectivity
        pendingOnlineRecovery = false
        pendingHistoryRecovery = false
        pendingSongsRecovery = false
        pendingSongLookupRecovery = false
        historyRestoreState = nil
        songsRestoreState = nil
        if force, case .loaded = detailState {} else if force { detailState = .loading }
        do {
            let id = await session.dataRouter.bandId(bandType: bandType, teamKey: teamKey) ?? bandId
            let selected = session.selectedBand?.teamKey == teamKey
            committedBandMetrics = await session.dataRouter.committedBandRankingMetrics(bandType: bandType)
            tier = OfflineProfileTier.resolve(isSelectedSubject: selected, presence: await session.dataRouter.bandPresence(
                id, artifacts: OfflineReadRequest.bandProfile(bandId: id, bandType: bandType, teamKey: teamKey).requiredArtifacts))
            let decision = await session.offlineRoute(.bandProfile(bandId: id, bandType: bandType, teamKey: teamKey), selected: selected)
            let transition = BandDetailOfflinePolicy.retainsGatedFullDetail(
                route: decision.route,
                hasFullDetail: hasFullDetail,
                isLoaded: isDetailLoaded,
                connectivity: session.dataRouter.connectivity
            )
            if transition.retain {
                summary = transition.summary
                summaryNotice = transition.notice
                return true
            }
            let payload = try await session.bandProfile(bandType: bandType, teamKey: teamKey)
            try Task.checkCancellation()
            guard expectedGeneration == loadGeneration else { return false }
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
            if !InPlaceRefreshTask.isBackground {
                lastDataToken = startedDataToken
                lastOfflineToken = startedOfflineToken
            }
            return true
        } catch {
            guard !Task.isCancelled, expectedGeneration == loadGeneration else { return false }
            if case .loaded = detailState {} else {
                detailState = .failed(ServiceIssue(error))
                if !InPlaceRefreshTask.isBackground {
                    lastDataToken = startedDataToken
                    lastOfflineToken = startedOfflineToken
                }
            }
            if summary { return false }
            return false
        }
    }

    @discardableResult
    private func loadHistory(generation: Int? = nil) async -> Bool {
        guard let bandType, let teamKey, !teamKey.isEmpty else { return false }
        if summary, (!hasFullDetail || session.dataRouter.connectivity == .offline) {
            if case .loaded = historyState {} else { historyState = .failed(.offlineUnavailable(.profileDetailRequiresConnection(.bandRankHistory))) }
            return true
        }
        let expectedGeneration = generation ?? loadGeneration
        historyLoadToken += 1
        let token = historyLoadToken
        if case .loading = historyState {} else { historyRestoreState = historyState }
        if case .loaded = historyState {} else { historyState = .loading }
        do {
            let payload = try await session.bandRankHistory(bandType: bandType, teamKey: teamKey)
            try Task.checkCancellation()
            guard expectedGeneration == loadGeneration, token == historyLoadToken else { return false }
            historyRestoreState = nil
            historyState = .loaded(payload.response)
            return true
        } catch {
            guard expectedGeneration == loadGeneration, token == historyLoadToken else { return false }
            if Task.isCancelled {
                if case .loading = historyState {
                    historyState = historyRestoreState ?? .failed(.offlineUnavailable(.profileDetailRequiresConnection(.bandRankHistory)))
                }
                historyRestoreState = nil
                return false
            }
            historyRestoreState = nil
            if case .loaded = historyState {} else { historyState = .failed(ServiceIssue(error)) }
            return false
        }
    }

    @discardableResult
    private func loadSongs(generation: Int? = nil) async -> Bool {
        guard let bandType, let teamKey, !teamKey.isEmpty else { return false }
        if summary, (!hasFullDetail || session.dataRouter.connectivity == .offline) {
            if case .loaded = songsState {} else { songsState = .failed(.offlineUnavailable(.profileDetailRequiresConnection(.bandExtremes))) }
            return true
        }
        let expectedGeneration = generation ?? loadGeneration
        songsLoadToken += 1
        let token = songsLoadToken
        if case .loading = songsState {} else { songsRestoreState = songsState }
        if case .loaded = songsState {} else { songsState = .loading }
        do {
            let payload = try await session.bandSongExtremes(bandType: bandType, teamKey: teamKey)
            try Task.checkCancellation()
            guard expectedGeneration == loadGeneration, token == songsLoadToken else { return false }
            songsRestoreState = nil
            songsState = .loaded(payload.response)
            return true
        } catch {
            guard expectedGeneration == loadGeneration, token == songsLoadToken else { return false }
            if Task.isCancelled {
                if case .loading = songsState {
                    songsState = songsRestoreState ?? .failed(.offlineUnavailable(.profileDetailRequiresConnection(.bandExtremes)))
                }
                songsRestoreState = nil
                return false
            }
            songsRestoreState = nil
            if case .loaded = songsState {} else { songsState = .failed(ServiceIssue(error)) }
            return false
        }
    }

    @discardableResult
    private func refreshInPlace() async -> Bool {
        guard canSyncRefresh else { return false }
        loadGeneration += 1
        let generation = loadGeneration
        let startedDataToken = session.syncToken(for: Self.dataSyncDomains)
        let startedOfflineToken = session.syncToken(for: [.offlineData])
        var allSucceeded = false
        await InPlaceRefreshTask.run {
            let detailOK = await loadDetail(generation: generation)
            guard detailOK else {
                allSucceeded = false
                return
            }
            allSucceeded = await withTaskGroup(of: Bool.self) { group in
                group.addTask { await loadHistory(generation: generation) }
                group.addTask { await loadSongs(generation: generation) }
                group.addTask { await loadSongLookup(generation: generation) }
                var ok = true
                for await result in group { ok = ok && result }
                return ok
            }
        }
        guard allSucceeded, !Task.isCancelled, generation == loadGeneration else { return false }
        lastDataToken = startedDataToken
        lastOfflineToken = startedOfflineToken
        return true
    }

    /// Build the songId → catalog lookup used to enrich Best/Worst Songs rows.
    ///
    /// Best-effort on initial load: a failed or not-yet-loaded catalogue leaves rows on the raw
    /// `songId` fallback, while background refresh tracks its outcome so stale metadata retries.
    @discardableResult
    private func loadSongLookup(generation: Int? = nil) async -> Bool {
        let expectedGeneration = generation ?? loadGeneration
        do {
            let payload = try await session.catalog()
            try Task.checkCancellation()
            guard expectedGeneration == loadGeneration else { return false }
            songsById = Dictionary(
                payload.catalog.songs.map { ($0.songId, $0) }, uniquingKeysWith: { first, _ in first }
            )
            return true
        } catch {
            return session.dataRouter.connectivity == .offline && (!songsById.isEmpty || summary)
        }
    }
}

// MARK: - BandDetailOfflinePolicy

/// Pure offline-transition rules shared by macOS (`BandDetailScreen`) and UIKit
/// (`UKBandDetailViewController`).
enum BandDetailOfflinePolicy {
    /// Whether a band song row can open Song Detail for the current connectivity, tier and
    /// summary mode.
    ///
    /// - Parameters:
    ///   - connectivity: Current router connectivity.
    ///   - summary: Whether the band detail is in offline summary / gated mode.
    ///   - tier: Resolved offline capability tier for the band.
    ///   - hasCatalogSong: Whether the song exists in the loaded song lookup.
    /// - Returns: `true` when tapping the row may navigate to Song Detail.
    static func allowsSongNavigation(
        connectivity: SyncConnectivityState,
        summary: Bool,
        tier: OfflineProfileTier,
        hasCatalogSong: Bool
    ) -> Bool {
        if connectivity != .offline { return !summary && hasCatalogSong }
        return !summary && tier == .selectedSynced && hasCatalogSong
    }

    /// Whether an already-loaded full band detail should retain its mounted sections in gated
    /// summary mode instead of tearing down or keeping ungated links after going offline.
    ///
    /// - Parameters:
    ///   - route: Router decision for the band profile read.
    ///   - hasFullDetail: Whether full band detail was previously loaded in this screen.
    ///   - isLoaded: Whether `detailState` is currently `.loaded`.
    ///   - connectivity: Current router connectivity.
    /// - Returns: Whether to retain the mounted full detail, the new `summary` flag, and any
    ///   inline availability notice.
    static func retainsGatedFullDetail(
        route: OfflineRoute,
        hasFullDetail: Bool,
        isLoaded: Bool,
        connectivity: SyncConnectivityState
    ) -> (retain: Bool, summary: Bool, notice: OfflineSyncAvailability?) {
        guard connectivity == .offline, hasFullDetail, isLoaded else {
            if case let .summary(notice) = route { return (false, true, notice) }
            return (false, false, nil)
        }
        switch route {
        case let .summary(notice): return (true, true, notice)
        case .unavailable: return (true, true, nil)
        case .local, .localClampedPage, .live: return (false, false, nil)
        }
    }
}

// MARK: - BandMemberCard

/// Web `BandMemberCard`: the member's name over their instrument icons (32 pt) and a
/// chevron, on the shared band-row surface (``PlayerBandRow``), opening their profile.
struct BandMemberCard: View {
    /// Narrowest card before the grid drops a column (web `autoFitDetailCards`).
    static let minimumWidth: CGFloat = 240

    let member: BandMember
    var session: FestivalSession? = nil
    @State private var localAllowsProfile: Bool?
    private var isGated: Bool { session?.dataRouter.connectivity == .offline && localAllowsProfile != true }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationLink(value: AppRoute.player(accountId: member.accountId, displayName: member.displayName)) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(member.resolvedName)
                        .font(.body.weight(.bold))
                        .foregroundStyle(BrandTokens.textPrimary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    if !member.chartedInstruments.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(member.chartedInstruments) { instrument in
                                InstrumentIcon(instrument, size: 32)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(FestivalText.deemphasized)
                    .accessibilityHidden(true)
                    .opacity(isGated ? 0 : 1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: LeaderboardRowMetrics.minHeight, alignment: .leading)
            .modifier(RankingRowSurface(isSelected: false))
            .contentShape(Rectangle())
        }
        .festivalRowButtonStyle()
        .disabled(isGated)
        // `.combine` keeps the link's press for VoiceOver on the Mac (#467).
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spokenLabel(member))
        .accessibilityHint(isGated ? "Profile unavailable" : "Opens player profile")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("fst.band.member.\(member.accountId)")
        .task(id: session?.syncToken(for: [.offlineData])) {
            if let session { localAllowsProfile = await session.dataRouter.allowsProfile(member.accountId) }
        }
    }

    /// Web `aria-label` "View {name}", plus the instruments the card shows.
    ///
    /// - Parameter member: Band member.
    /// - Returns: For example "View SFentonX, Lead, Drums".
    static func spokenLabel(_ member: BandMember) -> String {
        ([ "View \(member.resolvedName)" ] + member.chartedInstruments.map(\.label)).joined(separator: ", ")
    }
}

// MARK: - BandSongRow

/// Web `PlayerSongRow` in `BandSongsSection`: album art, title, "artist · year" and the
/// percentile pill on its own Song row card (owner #381: song rows stay separate
/// cards), opening Song Detail. The pill drops under the song on a compact width or at
/// accessibility sizes, like the web's narrow two-row layout.
struct BandSongRow: View {
    let entry: BandSongPerformanceEntry
    /// The catalogue song, or nil before the catalogue answers or for an unknown id.
    let song: Song?
    let session: FestivalSession
    var isGated = false
    @Environment(\.festivalFadeInEnabled) private var fadeEnabled
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("fst.accessibility.reduceMotion") private var appReduceMotion = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationLink(value: song.map(AppRoute.songDetail) ?? .bands) {
            card
        }
        .festivalRowButtonStyle(cornerRadius: 12)
        .disabled(song == nil || isGated)
        .accessibilityAddTraits(song == nil ? [] : .isButton)
        .accessibilityHint(isGated ? "Song details are available when online." : song == nil ? "" : "Opens the song")
        // `.combine` keeps the link's press for VoiceOver on the Mac (#467).
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spokenLabel(entry, song: song))
        .accessibilityIdentifier("fst.band.song-row.\(entry.songId)")
    }

    private var twoRow: Bool { sizeClass != .regular || dynamicTypeSize.isAccessibilitySize }

    private var card: some View {
        Group {
            if twoRow {
                VStack(alignment: .trailing, spacing: 6) {
                    songInfo
                    percentile
                }
            } else {
                HStack(spacing: 12) {
                    songInfo
                    percentile
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .festivalRowCard(cornerRadius: 12)
        .contentShape(Rectangle())
    }

    private var songInfo: some View {
        HStack(spacing: 12) {
            ArtworkTile(raw: song?.albumArt, session: session, size: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(Self.title(song), font: .subheadline.weight(.semibold))
                    .foregroundStyle(BrandTokens.textPrimary)
                if let subtitle = Self.subtitle(song) {
                    MarqueeText(subtitle, font: .caption)
                        .foregroundStyle(FestivalText.primary)
                }
            }
            .marqueeSync()
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold)).foregroundStyle(FestivalText.deemphasized)
                .opacity(song != nil && !isGated ? 1 : 0).accessibilityHidden(true)
                .animation(InPlaceRefreshMotion.swiftUIAnimation(reduceMotion: systemReduceMotion || appReduceMotion,
                    stillBackground: DebugAnimationOverride.stillBackground, keepFades: DebugAnimationOverride.keepFades,
                    fadeInEnabled: fadeEnabled), value: isGated)
        }
    }

    @ViewBuilder private var percentile: some View {
        if let display = Self.percentileDisplay(entry) {
            SongMetadataFieldView(
                field: .percentile(display, tier: SuggestionSongRowView.tier(display)), songId: entry.songId
            )
        }
    }

    /// Web `band.unknownSong` when the catalogue has no such song.
    ///
    /// - Parameter song: Catalogue song, if known.
    /// - Returns: The row title.
    static func title(_ song: Song?) -> String { song?.title ?? "Unknown Song" }

    /// Web `SongInfo` subtitle: "artist · year".
    ///
    /// - Parameter song: Catalogue song, if known.
    /// - Returns: The subtitle, or nil without a song.
    static func subtitle(_ song: Song?) -> String? {
        guard let song else { return nil }
        let text = [song.artist, song.year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: " \u{00B7} ")
        return text.isEmpty ? nil : text
    }

    /// The pill's "Top N%" bucket (web `formatPercentileBucket`), from the row's rank in
    /// the song's band board. The service's `percentile` is a 0–1 fraction, which the
    /// web clamps to "Top 1%" for every row; rank over entries gives the true bucket
    /// (agent decision, #555), falling back to the fraction when the board size is unknown.
    ///
    /// - Parameter entry: Band song performance.
    /// - Returns: For example "Top 5%", or nil when neither is usable.
    static func percentileDisplay(_ entry: BandSongPerformanceEntry) -> String? {
        ScoreFormatting.percentileBucket(rank: entry.rank, totalEntries: entry.totalEntries)
            ?? ScoreFormatting.percentileBucket(percentile: entry.percentile * 100)
    }

    /// One spoken label: title, percentile and rank.
    ///
    /// - Parameters:
    ///   - entry: Band song performance.
    ///   - song: Catalogue song, if known.
    /// - Returns: For example "Song A, Top 5%, rank 12 of 340".
    static func spokenLabel(_ entry: BandSongPerformanceEntry, song: Song?) -> String {
        var parts = [title(song)]
        if let display = percentileDisplay(entry) { parts.append(display) }
        if entry.rank > 0 {
            let field = entry.totalEntries > 0 ? " of \(entry.totalEntries.formatted())" : ""
            parts.append("rank \(entry.rank.formatted())\(field)")
        }
        return parts.joined(separator: ", ")
    }
}
