import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - BandRankingsScreen

/// `/leaderboards/bands/:bandType` — paginated band rankings for one band size
/// (`FortniteFestivalWeb/src/pages/leaderboards/BandRankingsPage.tsx`).
struct BandRankingsScreen: View {
    let session: FestivalSession
    @State private var bandType: BandType
    /// The picked metric; read through ``rankBy``.
    @State private var selectedRankBy: BandRankingMetric
    @AppStorage(ExperimentalRanks.storageKey) private var experimentalRanks = ExperimentalRanks.defaultValue
    @State private var page = 1
    @State private var state: RankLoadState<BandRankingsPayload> = .loading
    @State private var settledKey: RequestKey?
    @State private var loadGeneration = 0
    @State private var lastSyncToken: SyncRefreshToken?
    @State private var bandAccess: [String: Bool] = [:]
    /// Ranked-team count and page count for the current size and metric, kept
    /// across page loads (no pager/subtitle flicker); cleared on a size/metric change.
    @State private var board: BoardSummary?
    /// Top edge of the floating pager bar in ``pageSpace``; nil without one.
    @State private var bottomChromeTop: CGFloat?
    /// Height of the rows' bottom fade: the full 40 pt until the last row arrives
    /// above the bar, then shrinking to nothing (issues #293, #305).
    @State private var bottomFadeDistance = ScrollEdgeFade.distance
    /// Columns of rows: two on a full-width page in wide landscape, never on a split's
    /// sub-page (pattern `wide-columns`, issue #353).
    @State private var columns = 1
    @Environment(\.deviceLayout) private var layout
    /// Set where page tools float above the iPhone tab bar (issues #92, #632).
    @Environment(\.pageToolsRegistry) private var pageTools

    /// Count facts that survive a page change.
    private struct BoardSummary: Equatable {
        let totalTeams: Int
        let totalPages: Int
    }

    private struct RequestKey: Equatable {
        let bandType: BandType
        let rankBy: BandRankingMetric
        let page: Int
    }

    private var requestKey: RequestKey {
        RequestKey(bandType: bandType, rankBy: rankBy, page: page)
    }

    /// Coordinate space shared by the rows' fade mask and the floating pager bar.
    nonisolated private static let pageSpace = "fst.band-rankings.page"

    /// Create the screen.
    ///
    /// - Parameters:
    ///   - session: Shared app session (API client, selected profile, caches).
    ///   - bandType: Band size key (`Band_Duets`, `Band_Trios`, `Band_Quad`).
    ///   - rankBy: The route's metric raw value for this visit (not saved); nil reads the shared
    ///     saved Leaderboards Rank By, and unknown values fall back to Total Score.
    ///   - page: Initial 1-based page (Band Detail's rank tiles open the band's page).
    init(session: FestivalSession, bandType: String, rankBy: String? = nil, page: Int = 1) {
        self.session = session
        _bandType = State(initialValue: BandType(rawValue: bandType) ?? .duets)
        _selectedRankBy = State(initialValue: BandRankingMetric.initial(route: rankBy))
        _page = State(initialValue: max(1, page))
    }

    /// The metric in effect: Total Score while Settings › Experimental Ranks is off
    /// (pattern `experimental-ranks`, web `BandRankingsPage` `coerceBandRankingMetric`);
    /// turning the switch off restarts on a Total Score board (`onChange(of: rankBy)`).
    private var rankBy: BandRankingMetric { selectedRankBy.coerced(experimentalRanks: experimentalRanks) }

    var body: some View {
        // Read here, not only inside the reload gate's content or the mask's lazy
        // `GeometryReader`, so measuring the pinned chrome always rebuilds the mask:
        // otherwise the first page kept an opaque mask, and rows showed behind the
        // pager, until something else re-rendered the page (issues #294, #305).
        let chromeTop = bottomChromeTop
        // Band size, metric and page changes fade the board out, show the spinner and
        // fade the new page in (web LoadGate, issue #71).
        FestivalReloadGate(key: requestKey, isLoading: state.isLoading, spinnerLabel: "Loading rankings") {
            switch state {
            case .loading:
                EmptyView()
            case let .failed(issue):
                ServiceStatusView(issue, title: "Rankings unavailable", retry: {
                    Task { await load() }
                }, onViewTop: { page = 1 })
            case let .loaded(payload):
                ScrollView {
                    // Rows abut as segments of the page's group card (owner #543); the
                    // items above them keep the 6 pt row gap below themselves.
                    let entries = payload.rankings.entries
                    LazyVStack(spacing: 0) {
                        if let board {
                            RankingsCountHeader(
                                text: RankingsCountText.rankedBands(board.totalTeams),
                                id: "fst.band-rankings.ranked-count"
                            )
                            .padding(.bottom, 6)
                        }
                        if entries.isEmpty {
                            FestivalEmptyState(
                                "No ranked \(bandType.label.lowercased()) yet", placement: .inline,
                                accessibilityIdentifier: "fst.band-rankings.empty"
                            )
                            .padding(.bottom, 6)
                        }
                        // Row-major pairs in wide landscape (wide-columns R2, #353), one
                        // group card per column (leaderboard-row R10).
                        ForEach(WideColumns.indexedRows(entries, columns: columns)) { row in
                            WideColumnsRow(columns: columns, count: row.items.count, matchesHeights: true) {
                                ForEach(row.indexed, id: \.item.id) { index, entry in
                                    BandRankingRow(entry: entry, metric: rankBy, bandType: bandType, cardSurface: true, routingSession: session)
                                        .frame(maxWidth: .infinity)
                                        .macKeyboardRow(entry.teamKey)
                                        .festivalGroupSegment(
                                            .position(index: index, count: entries.count, columns: columns),
                                            separatorInset: RankingRowLayout.horizontalPadding
                                        )
                                }
                            }
                        }
                    }
                    // Arrow keys follow the pairs: ↓/↑ a line, ←/→ across it (wide-columns
                    // R8, the Item Shop list's grid; #484).
                    .macKeyboardRows(
                        columns: columns, BandRankingRow.keyRows(payload.rankings.entries, bandType: bandType, allows: {
                            session.dataRouter.connectivity != .offline || bandAccess[$0.teamKey] == true
                        })
                    )
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    // Each loaded page fades in once (web load-in), not per row on scroll.
                    .festivalFadeInOnAppear()
                }
                // Rows fade out above the floating pager bar and are not drawn beneath
                // it or the tab bar, like every other paginated board (issue #305).
                .bottomChromeFade(
                    chromeTop: chromeTop, distance: $bottomFadeDistance, in: Self.pageSpace
                )
                // One rank and rating width for the page (issue #37).
                .leaderboardSectionColumns(.bandRankings(payload.rankings.entries, metric: rankBy))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .wideColumnsCount($columns)
        // Read after the rows (#461).
        .boardBottomChrome {
            RankingsFloatingBar(
                pager: board.map { RankingsPagerState(page: page, totalPages: $0.totalPages) },
                idPrefix: "fst.band-rankings",
                offlinePageLimit: session.dataRouter.connectivity == .offline ? OfflineSyncLimits.maxOfflinePage : nil
            ) { destination in
                page = destination
            } menu: { showsTitle in
                bandTypeMenu(showsTitle: showsTitle)
            }
            .boardBottomChrome(in: Self.pageSpace) { bottomChromeTop = $0 }
        }
        .coordinateSpace(.named(Self.pageSpace))
        .festivalBackground(.carousel, session: session)
        .festivalNavigationTitle("\(bandType.label) Rankings")
        // Mac: View › Rank By and Band Size mirror the page's menus (issue #633).
        .macRankByCommands($selectedRankBy, experimentalRanks: experimentalRanks)
        .macBandSizeCommands($bandType)
        .toolbar {
            if layout.sectionChrome.isVerticalBar {
                // `/duo` J1: band size and Rank By as two titled rail items, not one
                // custom `HStack` item that keeps a horizontal top bar.
                ToolbarItemGroup(placement: .festivalPageAction) {
                    bandTypeMenu(showsTitle: false)
                    // Rank By only with experimental ranks, as on the web.
                    if experimentalRanks {
                        BandRankByMenu(selection: $selectedRankBy)
                    }
                }
            } else if pageTools == nil && experimentalRanks {
                ToolbarItem(placement: .festivalPageAction) {
                    HStack(spacing: 4) {
                        BandRankByMenu(selection: $selectedRankBy)
                    }
                }
            }
        }
        // iPhone floating page tools (issues #92, #632): Rank By.
        .festivalPageTool(token: rankBy, order: PageToolOrder.primary, isEnabled: experimentalRanks) {
            BandRankByMenu(selection: $selectedRankBy)
        }
        .onChange(of: selectedRankBy) { _, metric in
            PagePreferenceStore().set(
                PagePreferences.leaderboardsRankBy, metric.asRankingMetric
            )
        }
        .onChange(of: bandType) { _, _ in
            page = 1
            board = nil
        }
        .onChange(of: rankBy) { _, _ in
            page = 1
            board = nil
        }
        .task(id: session.syncToken(for: [.publication, .offlineData])) {
            let token = session.syncToken(for: [.publication, .offlineData])
            guard let previous = lastSyncToken else {
                lastSyncToken = token
                return
            }
            guard previous != token else { return }
            lastSyncToken = token
            await InPlaceRefreshTask.run { await load() }
        }
        .task(id: requestKey) { await load() }
    }

    /// Band-size switcher: a material pill in the floating bar, or a titled toolbar
    /// item (`Label` with the band symbol) in the iPhone Duo rail (`/duo` J1).
    ///
    /// - Parameter showsTitle: Whether the pill shows the band size's name.
    /// - Returns: The native `Menu`, keeping `fst.band-rankings.band-type-menu`.
    @ViewBuilder
    private func bandTypeMenu(showsTitle: Bool) -> some View {
        if layout.sectionChrome.isVerticalBar {
            Menu {
                bandTypeChoices
            } label: {
                Label(bandType.label, systemImage: "person.3.fill")
            }
            .accessibilityIdentifier("fst.band-rankings.band-type-menu")
            .festivalBarItemAccessibility(label: "Band size", value: bandType.label)
        } else {
            Menu {
                bandTypeChoices
            } label: {
                RankingsSwitcherPillLabel(title: bandType.label, showsTitle: showsTitle) {
                    Image(systemName: "person.3.fill")
                        .font(.title3)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fst.band-rankings.band-type-menu")
            .accessibilityLabel("Band size")
            .accessibilityValue(bandType.label)
        }
    }

    /// Band sizes as a picker, shared by the rail item and the pill.
    private var bandTypeChoices: some View {
        Picker("Band Size", selection: $bandType) {
            ForEach(BandType.allCases) { size in
                Text(size.label).tag(size)
            }
        }
    }

    /// Load the current page, rejecting late responses from a previous selection.
    private func load() async {
        let requested = requestKey
        let isBackground = InPlaceRefreshTask.isBackground
        loadGeneration += 1
        let generation = loadGeneration
        if !isBackground { state = .loading }
        do {
            let payload = try await session.bandRankings(
                bandType: requested.bandType, rankBy: requested.rankBy,
                page: requested.page, pageSize: PlayerStatLinks.bandRankingsPageSize
            )
            try Task.checkCancellation()
            guard requested == requestKey, loadGeneration == generation else { return }
            let corrected = min(max(1, requested.page), max(1, payload.rankings.pageCount))
            if corrected != requested.page, session.dataRouter.connectivity != .offline || requested.page <= OfflineSyncLimits.maxOfflinePage {
                page = corrected
                return
            }
            board = BoardSummary(
                totalTeams: payload.rankings.totalTeams,
                totalPages: payload.rankings.pageCount
            )
            settledKey = requested
            state = .loaded(payload)
            for entry in payload.rankings.entries {
                let id = entry.bandId.isEmpty ? await session.dataRouter.bandId(bandType: requested.bandType, teamKey: entry.teamKey) : entry.bandId
                if let id { bandAccess[entry.teamKey] = await session.dataRouter.allowsBand(id) }
                else { bandAccess[entry.teamKey] = session.dataRouter.connectivity != .offline }
            }
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard requested == requestKey, loadGeneration == generation else { return }
            if isBackground, settledKey == requested, case .loaded = state { return }
            state = .failed(ServiceIssue(error))
        }
    }
}
