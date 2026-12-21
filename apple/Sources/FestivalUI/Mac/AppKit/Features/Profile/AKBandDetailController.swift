#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Band detail

/// The band profile only reads the pure ranking board, history and song-extremes endpoints.
@MainActor
final class AKBandDetailController: AKProfilePage {
    private let bandId: String
    private let name: String?
    private let bandType: BandType?
    private let teamKey: String?
    private var detail: RankLoadState<BandDetail> = .loading
    private var history: RankLoadState<BandRankHistoryResponse> = .loading
    private var songs: RankLoadState<BandSongExtremesResponse> = .loading
    private var totalTeams: Int?
    private var catalogue: [String: Song] = [:]
    private var cataloguePublication: Int?
    private var metric: BandRankingMetric
    private let defaults: UserDefaults
    private let preferences: PagePreferenceStore
    private var task: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var songsTask: Task<Void, Never>?
    private var catalogueTask: Task<Void, Never>?
    private var catalogueRequestPublication: Int?
    private var catalogueGeneration = 0
    private var settings: NSObjectProtocol?
    private var generation = 0
    private var appliedMetric: BandRankingMetric?
    private var detailPublication: Int?
    private var historyPublication: Int?
    private var songsPublication: Int?
    private var historyPaused = false
    private var songsPaused = false
    private var observedPublication: Int?
    private var observedRevision: Int
    private var suspended = false
    private var resumeDetail = false
    private var pendingPosition: NSPoint?

    init(context: AKContext, bandId: String, name: String?, bandType: String?, teamKey: String?,
         settings: UserDefaults = .standard) {
        self.bandId = bandId; self.name = name; self.bandType = bandType.flatMap(BandType.init(rawValue:)); self.teamKey = teamKey
        defaults = settings
        preferences = PagePreferenceStore(defaults: settings)
        metric = preferences.value(PagePreferences.bandDetailRankBy)
        observedPublication = context.session.publicationId
        observedRevision = context.session.publicationRevision
        super.init(context: context)
        title = name.map { BandPageFormatting.title(memberNames: [$0]) } ?? "Band"
    }

    isolated deinit {
        for task in [task, historyTask, songsTask, catalogueTask] { task?.cancel() }
        if let settings { NotificationCenter.default.removeObserver(settings) }
    }

    private var resolvable: Bool { bandType != nil && teamKey?.isEmpty == false }
    private var experimental: Bool { defaults.bool(forKey: ExperimentalRanks.storageKey) }
    private var rankBy: BandRankingMetric { metric.coerced(experimentalRanks: experimental) }
    private func samePublication(_ publication: Int?) -> Bool {
        guard let publication else { return false }
        return context.session.publicationId == nil || context.session.publicationId == publication
    }
    private func verified(_ publication: Int?, observed: Int) -> Bool {
        (publication ?? observed) == observed && samePublication(observed)
    }
    private func matchesDetail(_ publication: Int?) -> Bool {
        guard let detailPublication else { return false }
        return publication == detailPublication && samePublication(publication)
    }
    private var best: String? {
        guard !songsPaused, matchesDetail(songsPublication), case let .loaded(value) = songs else { return nil }
        return value.best.first?.songId
    }
    private var currentCatalogue: [String: Song] {
        guard samePublication(cataloguePublication), detailPublication == nil || cataloguePublication == detailPublication else { return [:] }
        return catalogue
    }
    private var pageTitle: String {
        if case let .loaded(value) = detail { return BandPageFormatting.title(memberNames: value.members.map(\.resolvedName)) }
        return name.map { BandPageFormatting.title(memberNames: [$0]) } ?? "Band"
    }

    override var copyText: String? { pageTitle }
    override var offersQuickLinks: Bool { true }
    override var pageMenus: PageToolMenuState {
        var state = PageToolMenuState()
        state.experimentalRanks = experimental
        if resolvable, case .loaded = detail {
            state.rankBy = RankByMenuCommands(options: RankByMenuCommands.bandOptions(experimentalRanks: experimental), selected: rankBy.rawValue) { [weak self] id in
                if let value = BandRankingMetric(rawValue: id) { self?.select(value) }
            }
        }
        return state
    }
    override var toolbarActions: [AKToolbarAction] {
        guard experimental, resolvable, case .loaded = detail else { return super.toolbarActions }
        return super.toolbarActions + [AKToolbarAction(NSToolbarItem.Identifier("fst.band-rankings.rank-by-menu"), title: rankBy.label, symbol: "arrow.up.arrow.down", action: #selector(rankMenu(_:)))]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        render()
        if resolvable { load(); loadCatalogue() }
        settings = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
    }

    override func publicationDidChange() {
        let publication = context.session.publicationId
        let revision = context.session.publicationRevision
        guard publication != observedPublication || revision != observedRevision else { return }
        observedPublication = publication
        observedRevision = revision
        if case .loaded = detail, detailPublication != publication { clearPublication() }
        if suspended { return }
        load()
        loadCatalogue()
    }

    private func settingsChanged() {
        if case .loaded = detail, rankBy != appliedMetric { loadHistory() }
        render()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        guard !suspended else { return }
        suspended = true
        resumeDetail = task != nil
        for task in [task, historyTask, songsTask, catalogueTask] { task?.cancel() }
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        let returning = suspended
        suspended = false
        guard resolvable else { return }
        if returning, observedPublication != context.session.publicationId || observedRevision != context.session.publicationRevision {
            publicationDidChange()
            return
        }
        if resumeDetail { load() }
        else if case .loading = detail, task == nil || task?.isCancelled == true { load() }
        else if case .failed = detail, returning { load() }
        if case .loaded = detail, task == nil {
            if !historyPaused, historyTask?.isCancelled == true { loadHistory() }
            else if case .failed = history, returning { loadHistory() }
            if !songsPaused, songsTask?.isCancelled == true { loadSongs() }
            else if case .failed = songs, returning { loadSongs() }
        }
        if catalogue.isEmpty, catalogueTask?.isCancelled == true || (returning && catalogueTask == nil) { loadCatalogue() }
    }

    private func load() {
        guard !suspended, let bandType, let teamKey, !teamKey.isEmpty else { return }
        resumeDetail = false
        task?.cancel(); historyTask?.cancel(); songsTask?.cancel()
        generation += 1
        let requested = generation
        if case .loaded = detail, !samePublication(detailPublication) { clearPublication() }
        if case .loaded = detail {} else { detail = .loading }
        if case .loaded = history, matchesDetail(historyPublication) {} else if !historyPaused { history = .loading }
        if case .loaded = songs, matchesDetail(songsPublication) {} else if !songsPaused { songs = .loading }
        render()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.generation == requested { self.task = nil } }
            do {
                let payload = try await self.context.session.bandProfile(bandType: bandType, teamKey: teamKey)
                guard !Task.isCancelled, self.generation == requested else { return }
                guard self.verified(payload.publicationId, observed: payload.observedPublicationId) else {
                    self.detail = .failed(ServiceIssue(FestivalAPIError.invalidPublication)); self.render(); return
                }
                let publication = payload.publicationId ?? payload.observedPublicationId
                if let previous = self.detailPublication, previous != publication { self.clearPublication() }
                self.totalTeams = payload.totalRankedTeams; self.detail = .loaded(payload.detail)
                self.detailPublication = publication
                self.observedPublication = self.context.session.publicationId
                self.observedRevision = self.context.session.publicationRevision
                self.render(); self.loadHistory(); self.loadSongs()
                if self.cataloguePublication != publication { self.loadCatalogue() }
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch {
                guard !Task.isCancelled, self.generation == requested else { return }
                if case .loaded = self.detail, self.samePublication(self.detailPublication) {
                    if case .scrapeInProgress = ServiceIssue(error) { return }
                }
                self.detail = .failed(ServiceIssue(error)); self.render()
            }
        }
    }

    override func refresh() async {
        load()
        await task?.value
    }

    private func loadHistory() {
        guard !suspended, let bandType, let teamKey, !teamKey.isEmpty else { return }
        historyTask?.cancel()
        let requested = generation
        let metric = rankBy
        let previous = appliedMetric
        appliedMetric = metric
        if case .loaded = history, previous == metric, matchesDetail(historyPublication) {} else { history = .loading }
        historyPaused = false
        render()
        historyTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled, self.generation == requested { self.historyTask = nil } }
            do {
                let payload = try await self.context.session.bandRankHistory(bandType: bandType, teamKey: teamKey)
                guard !Task.isCancelled, self.generation == requested, self.rankBy == metric else { return }
                guard self.verified(payload.publicationId, observed: payload.observedPublicationId),
                      self.matchesDetail(payload.publicationId ?? payload.observedPublicationId) else {
                    self.history = .loading; self.historyPublication = nil; self.historyPaused = true; self.render(); return
                }
                self.history = .loaded(payload.response)
                self.historyPublication = payload.publicationId ?? payload.observedPublicationId
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch {
                guard !Task.isCancelled, self.generation == requested, self.rankBy == metric else { return }
                if case .loaded = self.history, self.matchesDetail(self.historyPublication) {
                    if case .scrapeInProgress = ServiceIssue(error) { return }
                }
                self.history = .failed(ServiceIssue(error))
            }
            self.render()
        }
    }

    private func loadSongs() {
        guard !suspended, let bandType, let teamKey, !teamKey.isEmpty else { return }
        songsTask?.cancel()
        let requested = generation
        if case .loaded = songs, matchesDetail(songsPublication) {} else { songs = .loading }
        songsPaused = false
        songsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled, self.generation == requested { self.songsTask = nil } }
            do {
                let payload = try await self.context.session.bandSongExtremes(bandType: bandType, teamKey: teamKey)
                guard !Task.isCancelled, self.generation == requested else { return }
                guard self.verified(payload.publicationId, observed: payload.observedPublicationId),
                      self.matchesDetail(payload.publicationId ?? payload.observedPublicationId) else {
                    self.songs = .loading; self.songsPublication = nil; self.songsPaused = true; self.render(); return
                }
                self.songs = .loaded(payload.response)
                self.songsPublication = payload.publicationId ?? payload.observedPublicationId
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch {
                guard !Task.isCancelled, self.generation == requested else { return }
                if case .loaded = self.songs, self.matchesDetail(self.songsPublication) {
                    if case .scrapeInProgress = ServiceIssue(error) { return }
                }
                self.songs = .failed(ServiceIssue(error))
            }
            self.render()
        }
    }

    private func loadCatalogue() {
        guard !suspended else { return }
        let publication = context.session.publicationId
        if let catalogueTask, !catalogueTask.isCancelled,
           catalogueRequestPublication == nil || catalogueRequestPublication == publication { return }
        catalogueTask?.cancel()
        catalogueGeneration += 1
        let requested = catalogueGeneration
        catalogueRequestPublication = publication
        catalogueTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let payload = try await self.context.session.catalog()
                guard !Task.isCancelled, self.catalogueGeneration == requested else { return }
                guard self.context.session.publicationId == payload.observedPublicationId,
                      self.verified(payload.publicationId, observed: payload.observedPublicationId),
                      publication == nil || publication == self.context.session.publicationId else {
                    self.catalogue = [:]; self.cataloguePublication = nil; self.catalogueTask = nil
                    self.render(); return
                }
                self.catalogue = Dictionary(payload.catalog.songs.map { ($0.songId, $0) }, uniquingKeysWith: { first, _ in first })
                self.cataloguePublication = payload.publicationId ?? payload.observedPublicationId
                self.catalogueTask = nil
                self.render()
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch {
                guard !Task.isCancelled, self.catalogueGeneration == requested else { return }
                self.catalogue = [:]; self.cataloguePublication = nil
                self.catalogueTask = nil
                self.render()
            }
        }
    }

    private func clearPublication() {
        if case .loaded = detail, pendingPosition == nil { pendingPosition = scroll.contentView.bounds.origin }
        detail = .loading; detailPublication = nil
        history = .loading; historyPublication = nil; historyPaused = false
        songs = .loading; songsPublication = nil; songsPaused = false
        totalTeams = nil
        catalogueTask?.cancel(); catalogueTask = nil; catalogueRequestPublication = nil
        catalogue = [:]; cataloguePublication = nil
    }

    private func restorePosition() {
        guard let position = pendingPosition, case .loaded = detail,
              (!history.isLoading || historyPaused), (!songs.isLoading || songsPaused) else { return }
        view.layoutSubtreeIfNeeded()
        let constrained = scroll.contentView.constrainBoundsRect(NSRect(origin: position, size: scroll.contentView.bounds.size))
        scroll.contentView.scroll(to: constrained.origin)
        scroll.reflectScrolledClipView(scroll.contentView)
        pendingPosition = nil
    }

    private func paused(_ message: String, identifier: String, retry: @escaping () -> Void) -> NSView {
        let state = AKStateView(.paused(message), retry: retry)
        state.setAccessibilityIdentifier(identifier)
        expose(state)
        return state
    }

    private func render() {
        guard isViewLoaded else { return }
        title = pageTitle
        guard resolvable else {
            set([empty("Band Not Available", "Open this band from Player Bands, Band Rankings or a song's Band Scores to see its details.", identifier: "fst.band.unresolved")])
            return
        }
        switch detail {
        case .loading: set([loading("Loading band", identifier: "fst.band.loading")])
        case let .failed(issue): set([failure(issue, "Band unavailable", identifier: "fst.band.error") { [weak self] in self?.load() }])
        case let .loaded(value):
            var views: [NSView] = []
            var links: [(QuickLinkSection, NSView)] = []
            if let bandType { views.append(AKProfileUI.label(BandPageFormatting.subtitle(bandType: bandType, appearances: value.songsPlayed), identifier: "fst.band.subtitle")) }
            let members = section("Members", views: value.members.map { member in
                let name = member.resolvedName
                let button = AKProfileUI.button(name, identifier: "fst.band.member.\(member.accountId)") { [weak self] in
                    self?.context.navigator?.push(.player(accountId: member.accountId, displayName: member.displayName))
                }
                button.setAccessibilityLabel(BandMemberCard.spokenLabel(member))
                button.setAccessibilityValue(member.chartedInstruments.map(\.label).joined(separator: ", "))
                let icons = AKProfileUI.instruments(member.chartedInstruments)
                return AKProfileUI.stack([button, icons], spacing: 2)
            }, identifier: "fst.band.members-section")
            views.append(members); links.append((QuickLinkSection(id: "members", title: "Members", icon: .system("person.3.fill")), members))
            let summary = section("Band Summary", views: [AKProfileUI.tiles(BandDetailScreen.summaryTiles(value, bandType: bandType), prefix: "fst.band.stat", scope: "summary") { [weak self] in self?.follow($0) }], identifier: "fst.band.summary-section")
            views.append(summary); links.append((QuickLinkSection(id: "summary", title: "Summary", icon: .system("list.bullet")), summary))
            let stats = section("Band Statistics", views: [AKProfileUI.tiles(BandDetailScreen.statisticsTiles(value, bandType: bandType, bestSongId: best, experimentalRanks: experimental) { [weak self] in self?.context.navigator == nil ? nil : $0 }, prefix: "fst.band.stat", scope: "statistics") { [weak self] in self?.follow($0) }], identifier: "fst.band.statistics-section")
            views.append(stats); links.append((QuickLinkSection(id: "statistics", title: "Statistics", icon: .system("chart.bar.fill")), stats))
            let history = historySection()
            views.append(history); links.append((QuickLinkSection(id: "rank-history", title: "Rank History", icon: .system("chart.line.uptrend.xyaxis")), history))
            let best = songsSection(best: true)
            let worst = songsSection(best: false)
            views.append(best); views.append(worst); links.append((QuickLinkSection(id: "songs", title: "Songs", icon: .system("music.note")), best))
            set(views, sections: links)
        }
        restorePosition()
        pageToolsDidChange()
    }

    private func historySection() -> NSView {
        let subtitle: String
        var items: [NSView] = []
        if historyPaused {
            items.append(paused("Band rank history is waiting for the current published scores.", identifier: "fst.band.history.paused") { [weak self] in self?.loadHistory() })
            return section("Band Rank History", subtitle: BandPageFormatting.historySubtitle(days: 30, status: nil, message: nil), views: items, identifier: "fst.band.history-section")
        }
        switch history {
        case .loading:
            subtitle = BandPageFormatting.historySubtitle(days: 30, status: nil, message: nil)
            items.append(loading("Loading band rank history", identifier: "fst.band.rank-history.loading"))
        case let .failed(issue):
            subtitle = BandPageFormatting.historySubtitle(days: 30, status: nil, message: nil)
            items.append(failure(issue, "Band rank history unavailable", identifier: "fst.band.history.error") { [weak self] in self?.loadHistory() })
        case let .loaded(value):
            subtitle = BandPageFormatting.historySubtitle(days: value.days, status: value.historyStatus, message: value.historyMessage)
            let ranked = value.rankedChronological(for: rankBy)
            if ranked.isEmpty { items.append(AKProfileUI.label("No band rank history yet.", identifier: "fst.band.history-empty")) }
            else {
                items.append(AKProfileHistory(points: ranked.map {
                    AKProfileHistory.Point(date: $0.snapshotDate, rank: $0.rank(for: rankBy), value: $0.chartValue(for: rankBy) ?? 0, total: $0.totalRankedTeams ?? totalTeams)
                }, identifier: "fst.band.rank-history", valueKind: .band(rankBy)))
            }
        }
        return section("Band Rank History", subtitle: subtitle, views: items, identifier: "fst.band.history-section")
    }

    private func songsSection(best: Bool) -> NSView {
        let title = best ? "Five Best Songs" : "Five Worst Songs"
        let id = best ? "best" : "worst"
        let description = best ? BandPageFormatting.bestSongsDescription(pageTitle) : BandPageFormatting.worstSongsDescription(pageTitle)
        var items: [NSView] = []
        if songsPaused {
            items.append(paused("Band songs are waiting for the current published scores.", identifier: "fst.band.\(id)-songs.paused") { [weak self] in self?.loadSongs() })
            return section(title, subtitle: description, views: items, identifier: "fst.band.\(id)-songs")
        }
        switch songs {
        case .loading: items.append(loading("Loading \(title)", identifier: "fst.band.\(id)-songs.loading"))
        case let .failed(issue): items.append(failure(issue, "Songs unavailable", identifier: "fst.band.\(id)-songs.error") { [weak self] in self?.loadSongs() })
        case let .loaded(value):
            let rows = best ? value.best : value.worst
            if rows.isEmpty { items.append(AKProfileUI.label(best ? "No ranked band songs yet." : "No additional ranked band songs yet.", identifier: "fst.band.\(id)-songs-empty")) }
            for entry in rows {
                let song = currentCatalogue[entry.songId]
                let title = BandSongRow.title(song)
                let subtitle = BandSongRow.subtitle(song)
                let percentile = BandSongRow.percentileDisplay(entry)
                let value = [subtitle, percentile, entry.rank > 0 ? "rank \(entry.rank) of \(entry.totalEntries)" : nil]
                    .compactMap { $0 }.joined(separator: ", ")
                let spoken = BandSongRow.spokenLabel(entry, song: song)
                if let song {
                    let button = AKProfileUI.button(title, identifier: "fst.band.song-row.\(entry.songId)") { [weak self] in
                        self?.context.navigator?.push(.songDetail(song))
                    }
                    button.setAccessibilityLabel(spoken)
                    button.setAccessibilityValue(value)
                    let art = AKArtworkTileView(frame: NSRect(x: 0, y: 0, width: 44, height: 44))
                    art.translatesAutoresizingMaskIntoConstraints = false
                    art.widthAnchor.constraint(equalToConstant: 44).isActive = true
                    art.heightAnchor.constraint(equalToConstant: 44).isActive = true
                    art.bind(song.albumArt, session: context.session, allowNetwork: true)
                    var labels: [NSView] = [button]
                    if let subtitle { labels.append(AKProfileUI.label(subtitle, style: .caption1, secondary: true)) }
                    if let percentile {
                        let pill = AKProfileUI.label(percentile, style: .caption1)
                        pill.textColor = .systemYellow
                        labels.append(pill)
                    }
                    let text = AKProfileUI.stack(labels, spacing: 2)
                    let row = NSStackView(views: [art, text])
                    row.orientation = .horizontal; row.alignment = .centerY; row.spacing = 8
                    text.setAccessibilityElement(false)
                    text.setAccessibilityChildren([button])
                    items.append(row)
                } else {
                    let row = AKProfileUI.label(title, identifier: "fst.band.song-row.\(entry.songId)")
                    row.setAccessibilityLabel(spoken)
                    row.setAccessibilityValue(value)
                    items.append(row)
                }
            }
        }
        return section(title, subtitle: description, views: items, identifier: "fst.band.\(id)-songs")
    }

    private func follow(_ link: PlayerStatLink) {
        let navigator = PlayerStatNavigator(push: { [weak self] in self?.context.navigator?.push($0) }, showSongs: { _ in })
        navigator.follow(link, session: context.session)
    }

    @objc private func rankMenu(_ sender: Any?) {
        guard experimental, let sender = NSApp.currentEvent else { return }
        let menu = NSMenu()
        for value in BandRankingMetric.enabled(experimentalRanks: true) {
            let item = NSMenuItem(title: value.label, action: #selector(rankItem(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = value.rawValue; item.state = value == rankBy ? .on : .off
            item.identifier = NSUserInterfaceItemIdentifier("fst.band-rankings.rank-by.\(value.rawValue)")
            menu.addItem(item)
        }
        if let view = view.window?.contentView { NSMenu.popUpContextMenu(menu, with: sender, for: view) }
    }

    @objc private func rankItem(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let metric = BandRankingMetric(rawValue: raw) { select(metric) }
    }

    private func select(_ metric: BandRankingMetric) {
        guard metric != self.metric else { return }
        self.metric = metric
        preferences.set(PagePreferences.bandDetailRankBy, metric)
        render(); loadHistory()
    }
}
#endif
