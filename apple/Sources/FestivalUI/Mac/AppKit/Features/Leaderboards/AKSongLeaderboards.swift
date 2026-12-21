#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Song board

/// The song's solo board with a selected-player footer and publication-safe score reads.
@MainActor
final class AKSongLeaderboardViewController: AKRankingsPage {
    private var song: Song
    private let instrument: Instrument
    private let settings: UserDefaults
    private var page: Int
    private var focusPending: Bool
    private var payload: LeaderboardPayload?
    private var task: Task<Void, Never>?
    private var generation = 0
    private var interrupted = false
    private var observer: NSObjectProtocol?

    /// - Parameters:
    ///   - context: The owning context.
    ///   - song: The board's song.
    ///   - instrument: The board's chart.
    ///   - page: The initial one-based page.
    ///   - focus: Whether to reveal the selected player's row.
    ///   - settings: The board and selected footer's shared filter preferences.
    ///   - textScale: The same scale for the board title and pinned row.
    ///   - reduceMotion: The shared row transition preference.
    init(context: AKContext, song: Song, instrument: Instrument, page: Int, focus: Bool,
         settings: UserDefaults = .standard, textScale: CGFloat = 1, reduceMotion: @escaping () -> Bool = AKLayout.motionReader()) {
        self.song = song
        self.instrument = instrument
        self.settings = settings
        self.page = max(1, page)
        focusPending = focus
        super.init(context: context, identifier: "fst.song-leaderboard.rows", title: song.title, textScale: textScale, reduceMotion: reduceMotion)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        songHeader(song, board: instrument.label, instrument: instrument, identifier: "fst.song-leaderboard.header")
        lastLeeway = leeway
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: settings, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        refreshAction = { [weak self] in self?.load(keepingControls: true) }
        load()
    }

    override func rankingsPublicationDidChange() {
        generation += 1
        task?.cancel()
        task = nil
        interrupted = false
        payload = nil
        resolveSong(song.songId, prefix: "fst.song-leaderboard") { [weak self] resolved in
            guard let self else { return }
            song = resolved
            updateSongHeading(resolved, board: instrument.label)
            load()
        }
    }

    override func inputsChanged(accountChanged: Bool, publicationChanged: Bool) {
        if accountChanged { render() }
        super.inputsChanged(accountChanged: accountChanged, publicationChanged: publicationChanged)
    }

    override func selectionScoresChanged() { render() }

    override func rankingsDidDisappear() {
        interrupted = interrupted || task != nil
        task?.cancel(); task = nil; generation += 1
    }

    override func rankingsDidReturn() {
        if interrupted || rankingsFailed { load(keepingControls: pendingPage != nil) }
    }

    private var leeway: Double? {
        guard settings.bool(forKey: "fst.settings.filterInvalidScores") else { return nil }
        let value = settings.object(forKey: "fst.settings.leeway") as? Double ?? 1
        return (value * 10).rounded() / 10
    }
    private var lastLeeway: Double?
    private func settingsChanged() {
        guard leeway != lastLeeway else { return }
        lastLeeway = leeway
        payload = nil
        load()
    }

    private func load(keepingControls: Bool = false) {
        guard rankingsVisible else { interrupted = true; return }
        guard songReady else { return }
        interrupted = false
        if !keepingControls, pendingPage != nil { payload = nil }
        task?.cancel()
        generation += 1
        let requested = generation
        let request = (page, leeway, context.session.publicationRevision)
        route = .songLeaderboard(song, instrument, page, focusSelected: focusPending)
        if keepingControls || payload == nil {
            show(.loading("Loading leaderboard"), identifier: "fst.song-leaderboard.loading",
                 pagingTo: keepingControls ? page : nil)
        }
        task = Task { [weak self, session = context.session, songID = song.songId, instrument] in
            do {
                let loaded = try await session.leaderboard(songId: songID, instrument: instrument, page: request.0, leeway: request.1)
                guard !Task.isCancelled, let self, rankingsVisible, requested == generation,
                      request.2 == session.publicationRevision else { return }
                try await finishBoardReload()
                guard !Task.isCancelled, rankingsVisible, requested == generation,
                      request.2 == session.publicationRevision else { return }
                task = nil
                let corrected = LeaderboardPaging.corrected(requested: request.0, totalPages: loaded.leaderboard.pageCount)
                if corrected != page { go(corrected); return }
                payload = loaded
                show(nil)
                render()
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch {
                guard !Task.isCancelled, let self, rankingsVisible, requested == generation,
                      request.2 == session.publicationRevision else { return }
                task = nil
                payload = nil
                show(.failed(ServiceIssue(error), "Leaderboard unavailable"),
                     retry: { [weak self] in self?.load(keepingControls: keepingControls) },
                     identifier: "fst.song-leaderboard.error", pagingTo: keepingControls ? request.0 : nil)
            }
        }
    }

    private func playerRoute(_ entry: LeaderboardEntry) -> AppRoute {
        AKRankingSupport.selected(context.session, entry.accountId) ? .statistics : .player(accountId: entry.accountId, displayName: entry.displayName)
    }

    private func selectedEntry() -> LeaderboardEntry? {
        let session = context.session
        guard session.hasCurrentPlayerScores(forCatalogue: payload?.observedPublicationId),
              let selected = session.selectedPlayer, let scores = session.selectedPlayerScores[song.songId],
              let score = InvalidScorePolicy.filtered(scores, song: song, leeway: lastLeeway)[instrument],
              let rank = score.rank, rank > 0 else { return nil }
        return LeaderboardEntry(accountId: selected.accountId, displayName: selected.displayName, score: score.score, rank: rank,
            accuracy: score.accuracy, isFullCombo: score.isFullCombo, stars: score.stars, season: score.season, difficulty: score.difficulty)
    }

    private func render() {
        guard let payload else { return }
        if pendingPage != nil {
            renderFooter(entries: nil)
            return
        }
        let board = payload.leaderboard
        updateSongHeading(song, board: instrument.label,
                          total: board.totalEntries, showsTotals: board.showLeaderboardEntryTotals)
        table.setRows(board.entries.map { entry in
            AKRankingRow.score(entry, selected: AKRankingSupport.selected(context.session, entry.accountId),
                               currentSeason: context.session.catalogCurrentSeason) { [weak self] in
                guard let self else { return }; context.navigator?.push(playerRoute(entry))
            }
        })
        if board.entries.isEmpty { show(.empty("No ranked players yet", ""), identifier: "fst.song-leaderboard.empty") }
        renderFooter(entries: board.entries)
        let state = RankingsPagerState(page: page, totalPages: board.pageCount)
        setPager(state) { [weak self] in self?.go($0) }
        pager.show(state, prefix: "fst.song-leaderboard")
        if focusPending {
            focus(board.entries.first(where: { AKRankingSupport.selected(context.session, $0.accountId) })?.id)
            focusPending = false
            route = .songLeaderboard(song, instrument, page)
        }
    }

    /// - Parameter entries: Current page entries, or nil when only the score index is ready.
    private func renderFooter(entries: [LeaderboardEntry]?) {
        if let selected = selectedEntry() {
            let visible = LeaderboardPaging.isSelectedOnPage(accountId: selected.accountId, rank: selected.rank, page: page, pageSize: 25, entries: entries?.map(\.accountId))
            setSelectedFooter(AKRankingRow.score(selected, selected: true, currentSeason: context.session.catalogCurrentSeason) {},
                              identifier: "fst.song-leaderboard.spotlight-footer",
                              subject: .player, visible: visible, pageSize: 25) { [weak self] action in
                guard let self else { return }
                switch action {
                case .openProfile: context.navigator?.push(.statistics)
                case let .jump(destination): go(destination, focus: true)
                }
            }
        } else { setFooter(nil, identifier: "fst.song-leaderboard.spotlight-footer") }
    }

    private func go(_ destination: Int, focus: Bool = false) {
        guard destination != page else { return }
        focusPending = focus
        page = destination
        load(keepingControls: true)
    }

    isolated deinit {
        task?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}

// MARK: - Song band board

/// The song's band board; band-size changes replace only this board, never the song.
@MainActor
final class AKSongBandLeaderboardViewController: AKRankingsPage {
    private var song: Song
    private var type: BandType
    private var page: Int
    private var focusTarget: SongBandRowFocus?
    private var payload: SongBandLeaderboardPayload?
    private var task: Task<Void, Never>?
    private var generation = 0
    private var interrupted = false

    /// - Parameters:
    ///   - context: The owning context.
    ///   - song: The board's song.
    ///   - type: The route's band size.
    ///   - page: The initial one-based page.
    ///   - focus: The specific band row to reveal.
    ///   - textScale: The same scale for the board title and pinned row.
    ///   - reduceMotion: The shared row transition preference.
    init(context: AKContext, song: Song, type: String, page: Int, focus: SongBandRowFocus?, textScale: CGFloat = 1,
         reduceMotion: @escaping () -> Bool = AKLayout.motionReader()) {
        self.song = song
        self.type = AKRankingSupport.band(type)
        self.page = max(1, page)
        focusTarget = focus
        super.init(context: context, identifier: "fst.song-band-leaderboard.rows", title: song.title, textScale: textScale, reduceMotion: reduceMotion)
    }

    override var pageMenus: PageToolMenuState {
        var state = PageToolMenuState()
        guard songReady else { return state }
        state.bandSize = BandSizeMenuCommands(selected: type) { [weak self] in self?.select($0) }
        return state
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        songHeader(song, board: type.label, instrument: nil, identifier: "fst.song-band-leaderboard.header")
        refreshAction = { [weak self] in self?.load(keepingControls: true) }
        load()
    }

    override func rankingsPublicationDidChange() {
        generation += 1
        task?.cancel()
        task = nil
        interrupted = false
        payload = nil
        resolveSong(song.songId, prefix: "fst.song-band-leaderboard") { [weak self] resolved in
            guard let self else { return }
            song = resolved
            updateSongHeading(resolved, board: type.label)
            load()
        }
    }

    override func inputsChanged(accountChanged: Bool, publicationChanged: Bool) {
        if accountChanged && !publicationChanged { payload = nil; load() }
        super.inputsChanged(accountChanged: accountChanged, publicationChanged: publicationChanged)
    }

    override func rankingsDidDisappear() {
        interrupted = interrupted || task != nil
        task?.cancel(); task = nil; generation += 1
    }

    override func rankingsDidReturn() {
        if interrupted || rankingsFailed { load(keepingControls: pendingPage != nil) }
    }

    private func select(_ type: BandType) {
        guard songReady, type != self.type else { return }
        self.type = type
        focusTarget = nil
        updateSongHeading(song, board: type.label)
        page = 1
        payload = nil
        load()
        pageToolsDidChange()
    }

    private func load(keepingControls: Bool = false) {
        guard rankingsVisible else { interrupted = true; return }
        guard songReady else { return }
        interrupted = false
        if keepingControls { payload = nil }
        task?.cancel()
        generation += 1
        let requested = generation
        let request = (type, page, context.session.selectedPlayer?.accountId, context.session.publicationRevision)
        route = .songBandLeaderboard(song, bandType: type.rawValue, page: page, focus: focusTarget)
        if payload == nil { show(.loading("Loading band scores"), identifier: "fst.song-band-leaderboard.loading", pagingTo: keepingControls ? page : nil) }
        task = Task { [weak self, session = context.session, songID = song.songId] in
            do {
                let loaded = try await session.songBandLeaderboard(songId: songID, bandType: request.0, page: request.1, pageSize: 25, accountId: request.2)
                guard !Task.isCancelled, let self, rankingsVisible, requested == generation,
                      request.2 == session.selectedPlayer?.accountId,
                      request.3 == session.publicationRevision else { return }
                try await finishBoardReload()
                guard !Task.isCancelled, rankingsVisible, requested == generation,
                      request.2 == session.selectedPlayer?.accountId,
                      request.3 == session.publicationRevision else { return }
                task = nil
                let corrected = LeaderboardPaging.corrected(requested: request.1, totalPages: loaded.leaderboard.pageCount)
                if corrected != page { go(corrected); return }
                payload = loaded
                show(nil)
                render()
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch {
                guard !Task.isCancelled, let self, rankingsVisible, requested == generation,
                      request.2 == session.selectedPlayer?.accountId,
                      request.3 == session.publicationRevision else { return }
                task = nil
                payload = nil
                show(.failed(ServiceIssue(error), "Band leaderboard unavailable"),
                     retry: { [weak self] in self?.load(keepingControls: keepingControls) },
                     identifier: "fst.song-band-leaderboard.error", pagingTo: keepingControls ? request.1 : nil)
            }
        }
    }

    private func render() {
        guard let payload else { return }
        let board = payload.leaderboard
        updateSongHeading(song, board: type.label,
                          total: board.totalEntries, showsTotals: board.showLeaderboardEntryTotals)
        table.setRows(board.entries.map { entry in
            AKRankingRow.songBand(entry, selected: focusTarget?.matches(entry) == true || board.isSelected(entry),
                                  currentSeason: context.session.catalogCurrentSeason) { [weak self] in
                guard let self else { return }; context.navigator?.push(AKRankingSupport.route(entry, type))
            }
        })
        if board.entries.isEmpty { show(.empty("No ranked bands yet", ""), identifier: "fst.song-band-leaderboard.empty") }
        if let entry = board.selectedEntry {
            let visible = board.entries.contains { SongBandLeaderboardPreview.isSameBand($0, entry) }
            setSelectedFooter(AKRankingRow.songBand(entry, selected: true, currentSeason: context.session.catalogCurrentSeason) {},
                              identifier: "fst.song-band-leaderboard.spotlight-footer",
                              subject: .band, visible: visible, pageSize: 25) { [weak self] action in
                guard let self else { return }
                switch action {
                case .openProfile: context.navigator?.push(AKRankingSupport.route(entry, type))
                case let .jump(destination): go(destination, focus: SongBandRowFocus(entry))
                }
            }
        } else { setFooter(nil, identifier: "fst.song-band-leaderboard.spotlight-footer") }
        let state = RankingsPagerState(page: page, totalPages: board.pageCount)
        setPager(state) { [weak self] in self?.go($0) }
        pager.show(state, prefix: "fst.song-band-leaderboard")
        if let target = focusTarget {
            focus(board.entries.first(where: target.matches)?.id)
            focusTarget = nil
            route = .songBandLeaderboard(song, bandType: type.rawValue, page: page)
        }
    }

    private func go(_ destination: Int, focus: SongBandRowFocus? = nil) {
        guard destination != page else { return }
        focusTarget = focus
        page = destination
        load(keepingControls: true)
    }

    isolated deinit { task?.cancel() }
}
#endif
