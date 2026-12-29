import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - SongBandLeaderboardScreen

/// `/songs/:songId/bands/:bandType` — per-song band leaderboard, matching the web
/// client's `SongBandLeaderboardPage`
/// (`FortniteFestivalWeb/src/pages/leaderboard/band/SongBandLeaderboardPage.tsx`).
///
/// `GET /api/leaderboard/{songId}/bands/{bandType}?top=&offset=[&accountId=]` is a pure
/// read (`MetaDatabase.GetSongBandLeaderboard` and, with `accountId`,
/// `GetSongBandLeaderboardEntryForAccount`, only `SELECT`s).
///
/// With a selected player who has a band score here, the band's row is pinned above
/// the pager like the Solo chart's player footer (web `FixedLeaderboardPlayerFooter`,
/// issue #306) and follows the Solo footer's rule (issue #307): off-page it jumps to
/// the band's row, on-page it opens the band.
///
/// Owns the band size and hands it to ``SongBandLeaderboardContent`` as a binding.
struct SongBandLeaderboardScreen: View {
    let session: FestivalSession
    let song: Song
    let initialPage: Int
    let focus: SongBandRowFocus?
    @State private var bandType: BandType

    /// Create the screen.
    ///
    /// - Parameters:
    ///   - session: Shared app session (API client, selected profile, caches).
    ///   - song: Song whose band leaderboard to show.
    ///   - bandType: Band size key (`Band_Duets`, `Band_Trios`, `Band_Quad`).
    ///   - initialPage: One-based page to open.
    ///   - focus: Band row to highlight and bring into view on that page, if any.
    init(
        session: FestivalSession, song: Song, bandType: String,
        initialPage: Int = 1, focus: SongBandRowFocus? = nil
    ) {
        self.session = session
        self.song = song
        self.initialPage = initialPage
        self.focus = focus
        _bandType = State(initialValue: BandType(rawValue: bandType) ?? .duets)
    }

    var body: some View {
        SongBandLeaderboardContent(
            session: session, song: song, bandType: $bandType, initialPage: initialPage, focus: focus
        )
    }
}

// MARK: - SongBandLeaderboardContent

/// The song band leaderboard page for a band size the caller owns
/// (``SongBandLeaderboardScreen``; hosted tests drive the binding directly).
///
/// The song header sits in the scroll view **above** the reload gate, like the web's
/// `SongInfoHeader` in the page's `before` slot outside its `LoadGate`: a band size,
/// page or selected-player change keeps the header and backdrop, and only the rows
/// reload (song-leaderboard-header R5, issue #317).
struct SongBandLeaderboardContent: View {
    let session: FestivalSession
    let song: Song
    @Binding var bandType: BandType
    @State private var page: Int
    @State private var state: RankLoadState<Shown> = .loading
    @State private var settledKey: RequestKey?
    @State private var loadGeneration = 0
    @State private var lastSyncToken: SyncRefreshToken?
    /// The last loaded page and the request it answered: keeps the footer and pager in
    /// place while the next page loads, so only the rows reload (issue #93).
    @State private var shown: Shown?
    /// The band whose row is highlighted and brought into view: Song Detail's selected
    /// band row and the footer's jump open this board at its page (issue #307, web
    /// `navToPlayer`).
    @State private var focus: SongBandRowFocus?
    /// The focused row still needs scrolling into view once its page loads.
    @State private var focusPending: Bool
    /// The cards' first-load fade window: a scroll rushes their stagger, rows the
    /// focused-row scroll realizes fade in with it, and once it closes recycled cards
    /// appear without a fade (load-transition R5, issue #323).
    @State private var fadeScope = FestivalFadeInScope()
    /// Counts the reload gate's reveals: each revealed page re-arms ``fadeScope`` (web
    /// `resetRush` on paginate).
    @State private var rowsReveal = 0
    /// Top edge of the pinned footer and pager in ``pageSpace``; nil without chrome.
    @State private var bottomChromeTop: CGFloat?
    /// Height of the rows' bottom fade, shrinking to 0 at the end of the list (#293).
    @State private var bottomFadeDistance = ScrollEdgeFade.distance
    /// The page's measured width, for the footer's fitted columns.
    @State private var chartWidth: CGFloat = 0
    /// Columns of rows: two on a full-width page in wide landscape, never beside Song
    /// Detail in a split (pattern `wide-columns`, issue #353).
    @State private var columns = 1
    /// The song header has scrolled under the bar: show art, title and band size in the
    /// bar instead, like the solo board (issues #315, #317).
    @State private var headerHidden = false
    /// Visible height of the scroll view, for the reload gate's spinner area.
    @State private var viewportHeight: CGFloat = 0
    /// The selected band row's height and the board's, for ``SelectedRowPinning`` (R12).
    @State private var selectedRowHeight: CGFloat = 0
    @State private var boardHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Height of the song header with its padding, for the reload gate's spinner area.
    @State private var headerHeight: CGFloat = 0
    /// A page change under the collapsed header: the gate stays a full visible page tall
    /// until the new rows are revealed, so the page starts at its first row with the
    /// header still under the bar (``LeaderboardPaging/reloadScroll(headerUnderBar:boardChanged:)``,
    /// issue #316).
    @State private var rowsAtTop = false
    @Environment(\.deviceLayout) private var layout
    /// The list page beside this board in a split (Song Detail drops the song header, #342).
    @Environment(\.splitDetailBesideList) private var besideList
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set where page tools float above the iPhone tab bar (issues #92, #632).
    @Environment(\.pageToolsRegistry) private var pageTools

    /// Space between two band cards, between the last card and the footer or pager,
    /// and below the last card in the list (issues #293, #305).
    nonisolated private static let rowGap: CGFloat = 6
    /// Coordinate space shared by the rows' fade mask and the pinned chrome.
    nonisolated private static let pageSpace = "fst.song-band-leaderboard.page"
    /// Scroll identity of the song header, the top of the page.
    nonisolated private static let headerAnchor = "fst.song-band-leaderboard.top"
    /// Scroll identity of the reload gate, where the rows start.
    nonisolated private static let rowsAnchor = "fst.song-band-leaderboard.rows"
    /// Space between the bar and the song header, like the solo board's header row.
    nonisolated private static let headerTopInset: CGFloat = 20

    private struct RequestKey: Equatable {
        let bandType: BandType
        let page: Int
        /// Selected player sent as the `accountId` query, so a selection change reloads.
        let accountId: String?
    }

    /// A loaded page together with the request it answered.
    private struct Shown {
        let key: RequestKey
        let payload: SongBandLeaderboardPayload
    }

    private var requestKey: RequestKey {
        RequestKey(bandType: bandType, page: page, accountId: session.selectedPlayer?.accountId)
    }

    /// Create the page.
    ///
    /// - Parameters:
    ///   - session: Shared app session (API client, selected profile, caches).
    ///   - song: Song whose band leaderboard to show.
    ///   - bandType: The band size shown; the Band Size tool writes it.
    ///   - initialPage: One-based page to open.
    ///   - focus: Band row to highlight and bring into view on that page, if any.
    init(
        session: FestivalSession, song: Song, bandType: Binding<BandType>,
        initialPage: Int = 1, focus: SongBandRowFocus? = nil
    ) {
        self.session = session
        self.song = song
        _bandType = bandType
        _page = State(initialValue: max(1, initialPage))
        _focus = State(initialValue: focus)
        _focusPending = State(initialValue: focus != nil)
    }

    /// Whether a row is the focused band's: the band Song Detail or the footer opened
    /// this page for.
    ///
    /// - Parameter entry: A page row.
    /// - Returns: True for the band to bring into view.
    private func isFocused(_ entry: SongBandLeaderboardEntry) -> Bool {
        focus?.matches(entry) == true
    }

    /// Whether a row gets the selected purple highlight: the focused band, or the
    /// selected player's band (web `isSameSongBandEntry` against `selectedEntry`).
    ///
    /// - Parameters:
    ///   - entry: A page row.
    ///   - leaderboard: The page's response.
    /// - Returns: True for the selected or focused band's row.
    private func isHighlighted(
        _ entry: SongBandLeaderboardEntry, in leaderboard: SongBandLeaderboardResponse
    ) -> Bool {
        isFocused(entry) || leaderboard.isSelected(entry)
    }

    /// Open the page holding a band's row, then highlight it and bring it into view: the
    /// selected-band footer's off-page action (``SongBandRowNavigation/footerAction(for:pageEntries:)``).
    ///
    /// - Parameters:
    ///   - destination: One-based page containing the band's rank.
    ///   - entry: The band's row.
    private func jump(to destination: Int, focusing entry: SongBandLeaderboardEntry) {
        focus = SongBandRowFocus(entry)
        focusPending = true
        page = max(1, destination)
    }

    var body: some View {
        // Read here, not only inside the reload gate's content or the mask's lazy
        // `GeometryReader`, so measuring the pinned chrome always rebuilds the mask:
        // otherwise the first page kept an opaque mask, and rows showed behind the
        // pager, until something else re-rendered the page (issues #294, #305).
        let chromeTop = bottomChromeTop
        // A `ScrollView`, not a `List`: the cards are `NavigationLink`s, and a `List`
        // would draw a second disclosure chevron outside each card.
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    // The solo board's song header, with the band size where the
                    // instrument goes (web `SongInfoHeader`, issue #317). Outside the
                    // reload gate, so a band size, page or player change keeps it and
                    // only updates its board line (song-leaderboard-header R5). It sits
                    // 20 pt below the bar and 12 pt above the first card, like the solo
                    // board's header row.
                    songHeader
                        .padding(.top, Self.headerTopInset)
                        .padding(.bottom, SongBoardHeaderLayout.bandBottomGap)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            headerHeight = height
                        }
                        .id(Self.headerAnchor)
                    // Band size and page changes fade the rows out, show the spinner
                    // and fade the new page in (web usePageTransition, issue #71).
                    FestivalReloadGate(
                        key: requestKey, isLoading: state.isLoading, spinnerLabel: "Loading band scores",
                        spinnerIdentifier: "fst.song-band-leaderboard.loading",
                        onReveal: { rowsReveal += 1 }
                    ) {
                        gatedContent(proxy: proxy)
                    }
                    // The rest of the visible page, so the spinner and error state sit
                    // centred below the header rather than against it.
                    .frame(minHeight: gateMinHeight)
                    .id(Self.rowsAnchor)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, Self.rowGap)
            }
            // One fade window per revealed page (web `resetRush` on paginate): scrolling
            // while the cards stagger in, or the focused-row scroll, fades the rest in
            // together (#323).
            .festivalScrollFadeInScope(fadeScope, resetKey: rowsReveal)
            // Read from the scroll offset, like the solo board's `List` (song-header R4):
            // the header's bottom edge is its padded height less the gap under it.
            .songHeaderScrollAway(headerBottom: max(0, headerHeight - SongBoardHeaderLayout.bandBottomGap)) {
                headerHidden = $0
            }
            // Cards fade out above the pinned footer and pager like the solo board's
            // rows (issues #305, #306): a sibling pager under the scroll view cut them
            // off with a hard edge. On the scroll view itself, which now outlives every
            // reload.
            .bottomChromeFade(
                chromeTop: chromeTop, distance: $bottomFadeDistance, in: Self.pageSpace
            )
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                viewportHeight = height
            }
            // A reload starts from the top, as the web resets scroll on these reloads
            // (the gate's rows rebuild, but the scroll view now outlives them). A page
            // change under the collapsed header starts at the new page's first row and
            // keeps the header under the bar, as the web pins its collapsed header
            // while paging (issue #316).
            .onChange(of: requestKey) { old, new in
                let target = LeaderboardPaging.reloadScroll(
                    headerUnderBar: headerHidden,
                    boardChanged: old.bandType != new.bandType || old.accountId != new.accountId
                )
                rowsAtTop = target == .firstRow
                switch target {
                case .top:
                    proxy.scrollTo(Self.headerAnchor, anchor: .top)
                case .firstRow:
                    // Once the gate has grown to a full visible page.
                    Task { @MainActor in proxy.scrollTo(Self.rowsAnchor, anchor: .top) }
                }
            }
        }
        .rankingsListRailClearance(layout)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Pinned outside the reload gate, as a bottom safe-area inset like the Solo
        // chart's: the footer and pager stay put while another page loads, and the
        // scroll view keeps its frame while only its content inset changes. Read after
        // the header and rows (#461).
        .boardBottomChrome {
            bottomChrome
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            boardHeight = height
        }
        // The pinned band row's columns. In the trailing pane, when any member name on
        // the page's band cards or the pinned row's names would scroll, the cards wrap
        // their member names in full and the pinned row becomes a multi-row card (#364).
        .songLeaderboardSectionColumns(
            footerColumns,
            names: footerEntry.map {
                [RankingRowName(name: SongLeaderboardEntryRow.displayName($0.footerLeaderboardEntry), emphasized: true)]
            } ?? [],
            bandRows: sectionBandRows,
            template: footerEntry?.footerLeaderboardEntry, currentSeason: session.catalogCurrentSeason,
            starsAfterScore: true, rowInset: WideColumns.rowMargins + layout.cutoutInsets.trailing
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            chartWidth = width
        }
        .wideColumnsCount($columns)
        .coordinateSpace(.named(Self.pageSpace))
        // A song-scoped page: the song's static, dimmed art like the solo board and
        // Song Detail (web `PageBackground src={song.albumArt}`, issue #317).
        .festivalBackground(.song(song.albumArt), session: session)
        // Kept for the back menu and window title; the principal item below holds the
        // bar empty until the header scrolls away (issue #93).
        .festivalNavigationTitle(showsSongHeader ? song.title : bandType.label)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: headerHidden)
        .toolbar {
            // iOS and iPadOS: the Mac keeps its window title (song-header R4).
            #if os(iOS)
            if showsSongHeader {
                SongBarTitleToolbarItem(
                    song: song, session: session, caption: bandType.label,
                    captionInstrument: nil, isShown: headerHidden,
                    identifier: "fst.song-band-leaderboard.pinned-title"
                )
            } else if !layout.sectionChrome.isVerticalBar {
                // Beside Song Detail: the band size alone (#342), as the solo board.
                InstrumentPageTitleToolbarItem(
                    instrument: nil, title: bandType.label, isShown: headerHidden,
                    identifier: "fst.song-band-leaderboard.pinned-title"
                )
            }
            #endif
            if pageTools == nil {
                ToolbarItem(placement: .festivalPageAction) { bandTypeMenu }
            }
        }
        .songBarTitleKeepsBarVisible(showsSongHeader)
        .festivalTitleDisplayMode(.inline)
        // iPhone floating page tools (issues #92, #632): Band Size.
        .festivalPageTool(token: bandType, order: PageToolOrder.primary) {
            bandTypeMenu
        }
        // Mac and iPad menu bar: View › Band Size mirrors the toolbar menu (issue #633).
        .macBandSizeCommands($bandType)
        .onChange(of: bandType) { _, _ in
            focusPending = false
            page = 1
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
        .onChange(of: session.dataRouter.connectivity) { old, new in
            guard old != new else { return }
            if new == .offline {
                shown = nil
                settledKey = nil
                state = .failed(.offlineUnavailable(.profileDetailRequiresConnection(.bandSongLeaderboard)))
            } else {
                // Coming online (also the first reading after launch) refreshes loaded rows in place.
                Task {
                    if case .loaded = state {
                        await InPlaceRefreshTask.run { await load() }
                    } else {
                        await load()
                    }
                }
            }
        }
        .task(id: requestKey) { await load() }
    }

    // MARK: Pinned bottom chrome

    /// The last loaded page while it still answers the current band size and selected
    /// player: paging keeps the footer and pager, while a band-size or player change
    /// drops them until the new page arrives, so a Duos footer never sits on Trios.
    private var chromePayload: SongBandLeaderboardPayload? {
        guard let shown, shown.key.bandType == requestKey.bandType,
              shown.key.accountId == requestKey.accountId else { return nil }
        return shown.payload
    }

    /// The selected player's band row for the footer; nil without a selected player
    /// or a band score of this size on this song.
    private var footerEntry: SongBandLeaderboardEntry? {
        guard session.selectedPlayer != nil else { return nil }
        return chromePayload?.leaderboard.selectedEntry
    }

    /// Every band card's members on the shown page, bold for the highlighted band, for
    /// the trailing pane's multi-row card decision (#364). The last shown page while
    /// the next one loads, so the pinned row keeps its layout through a page change.
    private var sectionBandRows: [SongBandNameRow] {
        guard let leaderboard = chromePayload?.leaderboard else { return [] }
        return leaderboard.entries.map {
            SongBandNameRow(members: $0.members, emphasized: isHighlighted($0, in: leaderboard))
        }
    }

    /// The footer's columns: rank and score fitted to the footer row (web
    /// `selectedFooterRankWidth`), season from 520 pt and stars from 768 pt of width,
    /// matching the web footer's desktop-only season/stars.
    private var footerColumns: LeaderboardRowColumns {
        let row = footerEntry.map { [$0] } ?? []
        return LeaderboardRowColumns.fit(
            .songLeaderboard, width: Double(chartWidth),
            ranks: row.map(\.rank), scores: row.map(\.score)
        )
    }

    /// The player's band footer and the pager, floating over the page background with
    /// no band behind them, like the Solo chart (HIG Materials: "Let content scroll and
    /// peek through while preserving control and navigation legibility").
    private var bottomChrome: some View {
        let spacing = chromeSpacing
        return VStack(spacing: 0) {
            if pinsFooter, let entry = footerEntry {
                selectedBandFooter(entry, horizontalPadding: 16)
                    .padding(.top, spacing.footerTop)
                    .padding(.bottom, spacing.footerBottom)
            }
            if let payload = chromePayload {
                RankingsPagerView(
                    page: page, totalPages: payload.leaderboard.pageCount,
                    idPrefix: "fst.song-band-leaderboard", topPadding: spacing.pagerTop,
                    offlinePageLimit: nil
                ) { destination in
                    page = destination
                }
            }
        }
        .boardBottomChrome(in: Self.pageSpace) { bottomChromeTop = $0 }
    }

    /// Whether the band's row is pinned above the pager; at accessibility text sizes a
    /// row that would cover more than a third of the board follows the cards instead
    /// (leaderboard-row R12, #386).
    private var pinsFooter: Bool {
        SelectedRowPinning.pins(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize,
            rowHeight: Double(selectedRowHeight), boardHeight: Double(boardHeight)
        )
    }

    /// Padding that rests the last card one gap above the footer (or the pager without
    /// one) and the footer one gap above the pager (issue #293).
    private var chromeSpacing: PinnedChromeSpacing {
        PinnedChromeSpacing.resolve(
            rowGap: Double(Self.rowGap), rowBottomInset: Double(Self.rowGap), edgePadding: 8,
            hasFooter: pinsFooter && footerEntry != nil,
            hasPager: chromePayload != nil
        )
    }

    /// The footer's action. The loaded page's rows decide; while the next page loads,
    /// the band's rank against the requested page does, so the footer keeps its place
    /// and action (Solo board, issue #93).
    ///
    /// - Parameter entry: The selected player's band row.
    /// - Returns: Open Band Detail when the row is on this page, otherwise jump to it.
    private func footerAction(for entry: SongBandLeaderboardEntry) -> SelectedRowAction {
        if case let .loaded(result) = state, result.key == requestKey {
            return SongBandRowNavigation.footerAction(for: entry, pageEntries: result.payload.leaderboard.entries)
        }
        let pageSize = SongBandRowNavigation.pageSize
        return SelectedRowAction.footer(
            rank: entry.rank,
            isVisible: entry.rank > 0 && LeaderboardPaging.page(forRank: entry.rank, pageSize: pageSize) == page,
            pageSize: pageSize
        )
    }

    /// The selected player's band as one Solo-style footer row (the shared
    /// ``SelectedScoreFooterRow``: rank, the members' names scrolling when long (a
    /// multi-row card in a crowded trailing pane, #364), score, stars on wide layouts
    /// and the accuracy/full-combo badge), following the Solo
    /// footer's rule (issue #307, ``SongBandRowNavigation/footerAction(for:pageEntries:)``):
    /// while the band's row is on this page it opens Band Detail (web
    /// `getBandProfileRoute`); otherwise it jumps to the page holding the band's rank
    /// and brings the highlighted row into view.
    ///
    /// - Parameters:
    ///   - entry: The selected player's band row.
    ///   - horizontalPadding: 16 pinned; 0 after the cards, which the page already insets.
    /// - Returns: The footer button or link.
    private func selectedBandFooter(_ entry: SongBandLeaderboardEntry, horizontalPadding: CGFloat) -> some View {
        let action = footerAction(for: entry)
        let row = SelectedScoreFooterRow(
            entry: entry.footerLeaderboardEntry, currentSeason: session.catalogCurrentSeason,
            starsAfterScore: true
        )
        return Group {
            switch action {
            case .openProfile:
                NavigationLink(value: SongBandRowNavigation.bandRoute(entry)) { row }
                    .accessibilityLabel(action.footerLabel(for: .band, rank: entry.rank))
                    .accessibilityIdentifier("fst.song-band-leaderboard.spotlight-open")
            case let .jump(destination):
                Button {
                    jump(to: destination, focusing: entry)
                } label: {
                    row
                }
                .accessibilityLabel(action.footerLabel(for: .band, rank: entry.rank))
                .accessibilityIdentifier("fst.song-band-leaderboard.spotlight-jump")
                .disabled(!SelectedScoreFooterRow.allowsJump(rank: entry.rank, connectivity: session.dataRouter.connectivity))
            }
        }
        .reportsSelectedRowHeight($selectedRowHeight)
        .pinnedFooterControl(
            identifier: "fst.song-band-leaderboard.spotlight-footer", horizontalPadding: horizontalPadding
        )
    }

    // MARK: Song header

    /// The shared song header (``SongHeaderRow``: title and artist on one full-width
    /// marqueeing line each, issue #315) with the band size as its board line.
    ///
    /// The line names the band size chosen now, so it reads "Trios" the moment Trios is
    /// picked; the entry total joins only once a Trios page has answered (a Duos total
    /// never sits under "Trios").
    ///
    /// Beside Song Detail in a split it is the band size's own title instead
    /// (``InstrumentPageTitle`` with no artwork, the entry total under it; #342).
    @ViewBuilder
    private var songHeader: some View {
        let loaded = shown.flatMap { $0.key.bandType == bandType ? $0.payload.leaderboard : nil }
        if showsSongHeader {
            SongHeaderRow(song: song, session: session) {
                // A band size has no instrument, so no icon (R1, #542).
                SongBoardLine(instrument: nil, text: SongLeaderboardBoardLine.text(
                    name: bandType.label, totalEntries: loaded?.totalEntries,
                    showsTotals: loaded?.showLeaderboardEntryTotals
                ))
            }
            .accessibilityIdentifier("fst.song-band-leaderboard.header")
        } else {
            InstrumentPageTitle(
                instrument: nil, title: bandType.label,
                subtitle: SongLeaderboardBoardLine.totalText(
                    totalEntries: loaded?.totalEntries, showsTotals: loaded?.showLeaderboardEntryTotals
                ),
                style: .header, identifier: "fst.song-band-leaderboard.board-title"
            )
        }
    }

    /// Whether the song header leads the board: not in a split beside Song Detail,
    /// where the song is on screen already (owner-approved variant, #342).
    private var showsSongHeader: Bool {
        SongLeaderboardBoardLine.showsSongHeader(besideList: besideList)
    }

    // MARK: Gated rows

    /// Height of the visible page below the header, so the reload spinner and the error
    /// state sit centred in it; the whole visible page while a page change keeps the
    /// header under the bar (``rowsAtTop``).
    private var gateMinHeight: CGFloat {
        max(0, viewportHeight - (rowsAtTop ? 0 : headerHeight) - Self.rowGap)
    }

    /// The reload gate's content: the band cards, the empty line or the error state.
    ///
    /// - Parameter proxy: The page's scroll reader, to bring a focused row into view.
    /// - Returns: The content for the current state; nothing while loading.
    private func fullBoardRetryAction(for issue: ServiceIssue) -> StatusAction? {
        if case .offlineUnavailable(.profileDetailRequiresConnection(.bandSongLeaderboard)) = issue {
            return .retry {
                session.dataRouter.retry()
                Task { await load() }
            }
        }
        return nil
    }

    @ViewBuilder
    private func gatedContent(proxy: ScrollViewProxy) -> some View {
        switch state {
        case .loading:
            EmptyView()
        case let .failed(issue):
            ServiceStatusView(issue, title: "Band scores unavailable", retry: {
                Task { await load() }
            }, action: fullBoardRetryAction(for: issue), onViewTop: nil)
            .frame(maxWidth: .infinity, minHeight: gateMinHeight)
        case let .loaded(result):
            let payload = result.payload
            let revealKey = focusPending && result.key == requestKey ? result.key : nil
            // The same band row as the Song Detail previews (web `PlayerBandCard` on
            // both pages, issue #90), the page's rows segments of one group card per
            // column like the previews' card (leaderboard-row R10, owner #543).
            let entries = payload.leaderboard.entries
            LazyVStack(spacing: 0) {
                if payload.leaderboard.entries.isEmpty {
                    // Web `songBandLeaderboard.emptyTitle` / `emptySubtitle`.
                    FestivalEmptyState(
                        "No band scores found",
                        subtitle: "No \(bandType.label.lowercased()) scores have been "
                            + "recorded for this song yet.",
                        placement: .inline,
                        accessibilityIdentifier: "fst.song-band-leaderboard.empty"
                    )
                }
                // Row-major pairs in wide landscape (wide-columns R2, #353).
                ForEach(WideColumns.indexedRows(entries, columns: columns)) { row in
                    WideColumnsRow(columns: columns, count: row.items.count, matchesHeights: true) {
                        ForEach(row.indexed, id: \.item.id) { index, entry in
                            // The selected player's band, or the band this page was
                            // opened for, gets the purple highlight (web `isSelected`).
                            SongBandPreviewRow(
                                entry: entry, highlighted: isHighlighted(entry, in: payload.leaderboard), routingSession: session
                            )
                            .accessibilityIdentifier("fst.song-band-leaderboard.row.\(entry.id)")
                            .frame(maxWidth: .infinity)
                            // The preview card's hairline inset (the row's padding).
                            .festivalGroupSegment(
                                .position(index: index, count: entries.count, columns: columns),
                                separatorInset: 12
                            )
                            // The card and every row in it fade in as one (owner #614);
                            // the page scope decides whether it still fades (R5).
                            .festivalCardSegmentFadeIn(cardIndex: BoardCardEntrance.index)
                        }
                    }
                }
                // Too tall to pin at this text size: the band's row follows the cards
                // (leaderboard-row R12, #386).
                if !pinsFooter, !payload.leaderboard.entries.isEmpty, let entry = footerEntry {
                    selectedBandFooter(entry, horizontalPadding: 0)
                }
            }
            // Rows start under the header even when they are fewer than a screen.
            .frame(maxWidth: .infinity, minHeight: gateMinHeight, alignment: .top)
            // Revealed: the page no longer holds a full visible page of height.
            .onAppear { rowsAtTop = false }
            // The departing page can still be mounted when Jump requests the next one.
            // Only the matching result can consume the pending reveal.
            .task(id: revealKey) {
                guard revealKey != nil, focusPending, result.key == requestKey else { return }
                guard let targetIndex = entries.firstIndex(where: isFocused) else {
                    focusPending = false
                    return
                }
                // After the card's entrance (web `navToBand`, #323, #614).
                // A pair's identity is its first row's (wide-columns, #353).
                if await SelectedRowReveal.reveal(
                    entries[WideColumns.rowStart(of: targetIndex, columns: columns)].id,
                    proxy: proxy, reduceMotion: reduceMotion,
                    staggerIndex: BoardCardEntrance.index, scope: fadeScope
                ), result.key == requestKey {
                    focusPending = false
                }
            }
        }
    }

    // MARK: Band size

    private var bandTypeMenu: some View {
        PageToolMenu("Band Size", choices: bandTypeChoices) {
            Picker("Band Size", selection: $bandType) {
                ForEach(BandType.allCases) { size in
                    Text(size.label).tag(size)
                }
            }
        } label: {
            // A label (icon-only in bars) so a floating page tool can fill its 44 pt circle.
            Label("Band Size", systemImage: "person.3.fill")
        }
        .accessibilityIdentifier("fst.song-band-leaderboard.band-type-menu")
        .accessibilityLabel("Band size: \(bandType.label)")
    }

    /// The band sizes for the floating tool's sheet (``PageToolMenu``).
    private func bandTypeChoices() -> [PageToolMenuChoice] {
        BandType.allCases.map { size in
            PageToolMenuChoice(
                id: "fst.song-band-leaderboard.band-type.\(size.rawValue)", label: AnyView(Text(size.label)),
                isSelected: size == bandType, action: { bandType = size }
            )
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
            let payload = try await session.songBandLeaderboard(
                songId: song.songId, bandType: requested.bandType, page: requested.page, pageSize: 25,
                accountId: requested.accountId
            )
            try Task.checkCancellation()
            guard requested == requestKey, loadGeneration == generation else { return }
            let corrected = min(max(1, requested.page), payload.leaderboard.pageCount)
            if corrected != requested.page {
                page = corrected
                return
            }
            let result = Shown(key: requested, payload: payload)
            shown = result
            settledKey = requested
            state = .loaded(result)
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard requested == requestKey, loadGeneration == generation else { return }
            if error is OfflineRoutingError {
                shown = nil
                settledKey = nil
                state = .failed(ServiceIssue(error))
                return
            }
            if isBackground, settledKey == requested, case .loaded = state { return }
            state = .failed(ServiceIssue(error))
        }
    }
}
