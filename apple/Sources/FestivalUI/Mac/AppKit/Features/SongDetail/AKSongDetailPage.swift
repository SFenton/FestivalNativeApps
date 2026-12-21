#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import Observation

// MARK: - Song Detail

/// The native Song Detail: one publication/account gate, retained rows, and independent
/// chart, band and history actions. The full boards are opened by the shell, not by a second stack.
@MainActor
final class AKSongDetailPage: AKPageController, AKListNavigable {
    private(set) var song: Song
    private let scroll = AKSongScroll("fst.song-detail.scroll")
    private let links = QuickLinksController()
    private var ready = false
    private var previews: [Instrument: SongScorePreview.LoadState] = [:]
    private var bands: SongBandPreviewState = .loading
    private var history: [ScoreHistoryEntry] = []
    private var historyAccount: String?
    private enum HistoryNotice {
        case retrying, syncing, unregistered, failed(ServiceIssue)
    }
    private var historyNotice: HistoryNotice?
    private var historyRetry: Task<Void, Never>?
    private var pendingHistoryRetry = false
    private var historyInstrument: Instrument?
    private var historyPage: Int?
    private var historySelection: ScoreHistoryEntry?
    private var openedRoute: AppRoute?
    private var lastPath: [AppRoute] = []
    private var resolvedPublication: Int?
    private var resolvedCatalogRevision: Int?
    private var songUnavailable = false
    private var songResolution: Task<Void, Never>?
    private var songGeneration = 0
    private var loaded: Gate?
    private var requested: Gate?
    private var bandKey: Gate?
    private var gateTask: Task<Void, Never>?
    private var gateGeneration = 0
    private var chartTasks: [Instrument: Task<Void, Never>] = [:]
    private var pendingChartRetries: Set<Instrument> = []
    private var bandTask: Task<Void, Never>?
    private var pendingBandRetry = false
    private var shopTask: Task<Void, Never>?
    private var shopGeneration = 0
    private var shopForce = false
    private var resumeShop = false
    private var resumeShopForce = false
    private var lastHideShop: Bool
    private var visible = false
    private var observation: AKObservation?
    private var linkObservation: AKObservation?
    private var settingsObserver: (any NSObjectProtocol)?
    private var scrollObserver: (any NSObjectProtocol)?
    private let preferences: UserDefaults
    private let textScale: CGFloat
    private var rows: [AKSongAction] = []
    private var sectionViews: [String: NSView] = [:]
    private var rowButtons: [NSButton] = []
    private var bandActions: [String: NSButton] = [:]
    private var lastFocus: Int?
    private var shopFailure: String?
    private var stateHost = NSView()

    private struct Gate: Equatable {
        let publication: Int
        let publicationID: Int?
        let account: String?
        let leeway: Double?
        let instruments: Set<Instrument>
        let charted: Set<Instrument>
    }

    private var gate: Gate {
        let filtering = preferences.bool(forKey: "fst.settings.filterInvalidScores")
        let raw = preferences.object(forKey: "fst.settings.leeway") as? Double ?? 1
        return Gate(publication: session.publicationRevision, publicationID: session.publicationId, account: session.selectedPlayer?.accountId,
                    leeway: filtering ? (raw * 10).rounded() / 10 : nil, instruments: context.visibleInstruments,
                    charted: Set(SongDetailPlan.previewInstruments(song, visible: context.visibleInstruments)))
    }

    private var session: FestivalSession { context.session }
    private var instruments: [Instrument] { SongDetailPlan.previewInstruments(song, visible: context.visibleInstruments) }
    private var paths: [Instrument] { SongDetailPlan.pathInstruments(visible: context.visibleInstruments) }
    private var hideShop: Bool { preferences.bool(forKey: "fst.settings.hideShop") }
    private var offer: ShopSong? { hideShop ? nil : session.shopOffersById[song.songId] }
    private var tools: SongDetailPageTools {
        .resolve(contentShown: ready && !songUnavailable, hasShopOffer: offer != nil, hasPathCharts: !paths.isEmpty)
    }
    private var showsHistory: Bool {
        guard let account = session.selectedPlayer?.accountId else { return false }
        return historyAccount == account && (historyNotice != nil || !history.isEmpty)
    }

    override var title: String? { get { song.title } set {} }
    override var quickLinks: QuickLinksController? { tools.quickLinks ? links : nil }
    override var activeScrollView: NSScrollView? { scroll }
    override var primaryList: (any AKListNavigable)? { ready ? self : nil }
    override var firstRunPage: FirstRunPageKey? { .songInfo }

    override var toolbarActions: [AKToolbarAction] {
        var actions: [AKToolbarAction] = []
        if tools.shop {
            actions.append(AKToolbarAction(.init("fst.song-detail.shop"), title: "Item Shop", symbol: "bag",
                                           action: #selector(openShop)))
        }
        if tools.paths {
            actions.append(AKToolbarAction(.init("fst.song-detail.paths"), title: "Paths", symbol: "map",
                                           action: #selector(openPaths)))
        }
        if tools.quickLinks {
            actions.append(AKToolbarAction(.init("fst.quick-links.open"), title: "Quick Links", symbol: "list.bullet",
                                           action: #selector(showQuickLinks(_:))))
        }
        return actions
    }

    override var pageMenus: PageToolMenuState {
        var state = PageToolMenuState()
        var commands = SongMenuCommands(songId: song.songId)
        if tools.paths { commands.paths = { [weak self] in self?.openPaths() } }
        if tools.shop, let offer {
            commands.shopURL = offer.shopUrl
            commands.openShop = { [weak self] in self?.openShop() }
        }
        state.song = commands
        return state
    }

    override var copyText: String? { ready ? song.title : nil }

    /// - Parameters:
    ///   - song: The song opened from the catalogue.
    ///   - context: The one renderer-independent session and shell.
    ///   - preferences: The settings domain for Shop and invalid-score filtering; nil uses `context.model.preferences`.
    ///   - textScale: The page's additional scale for native card actions.
    init(song: Song, context: AKContext, preferences: UserDefaults? = nil, textScale: CGFloat = 1) {
        self.song = song
        let resolved = preferences ?? context.model.preferences
        self.preferences = resolved
        self.textScale = textScale
        lastHideShop = resolved.bool(forKey: "fst.settings.hideShop")
        super.init(context: context)
        identifier = NSUserInterfaceItemIdentifier("fst.song-detail")
        refreshAction = { [weak self] in await self?.reload() }
    }

    isolated deinit {
        gateTask?.cancel()
        historyRetry?.cancel()
        chartTasks.values.forEach { $0.cancel() }
        bandTask?.cancel()
        shopTask?.cancel()
        songResolution?.cancel()
        observation?.cancel()
        linkObservation?.cancel()
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
    }

    override func loadView() {
        view = NSView()
        AKLayout.pin(scroll, in: view)
        AKLayout.pin(stateHost, in: view)
        scroll.isHidden = true
        setLoading()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        visible = true
        observe()
        resolveSong()
        gateChanged()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard !visible else { return }
        visible = true
        observe()
        settingsChanged()
        resolveSong()
        gateChanged()
        if resumeShop {
            let force = resumeShopForce
            resumeShop = false
            resumeShopForce = false
            startShop(force: force)
        }
        if pendingHistoryRetry { retryHistory() }
        if pendingBandRetry { retryBand() }
        let charts = pendingChartRetries
        for instrument in charts { retryChart(instrument) }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        visible = false
        observation?.cancel(); observation = nil
        linkObservation?.cancel(); linkObservation = nil
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        settingsObserver = nil
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
        gateGeneration += 1
        gateTask?.cancel(); gateTask = nil
        if songResolution != nil {
            resolvedPublication = nil
            resolvedCatalogRevision = nil
        }
        songGeneration += 1
        songResolution?.cancel(); songResolution = nil
        historyRetry?.cancel(); historyRetry = nil
        chartTasks.values.forEach { $0.cancel() }; chartTasks.removeAll()
        bandTask?.cancel(); bandTask = nil
        if shopTask != nil {
            resumeShop = true
            resumeShopForce = shopForce
        }
        shopGeneration += 1
        shopTask?.cancel(); shopTask = nil
        shopForce = false
    }

    private func observe() {
        guard observation == nil else { return }
        settingsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: preferences, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        observation = AKObservation(track: { [weak self] in
            guard let self else { return }
            _ = self.session.publicationId
            _ = self.session.publicationRevision
            _ = self.session.catalogRevision
            _ = self.session.selectedPlayer?.accountId
            _ = self.session.shopOffersById
            _ = self.session.shopError
            _ = self.session.currentShop?.publicationId
            _ = self.session.selectedPlayerScoreObservation
            _ = self.context.model.navigation.paths
        }, apply: { [weak self] in
            guard let self, self.visible else { return }
            self.resolveSong()
            self.gateChanged()
            let path = self.context.model.navigation.currentPath
            if path != self.lastPath {
                self.lastPath = path
                if path.last != self.openedRoute { self.openedRoute = nil }
                self.updateBoardSelection()
            }
            if self.ready { self.rebuild() }
        })
        linkObservation = AKObservation(track: { [weak self] in _ = self?.links.jumpSerial }, apply: { [weak self] in
            guard let self, self.visible, let target = self.links.jumpTarget else { return }
            self.landSection(target)
        })
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                                                object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollChanged() }
        }
    }

    override func publicationDidChange() {
        guard visible else { return }
        resolveSong()
        gateChanged()
    }

    /// - Parameter forceLive: An explicit retry must not reuse the catalogue that lacked the song.
    private func resolveSong(forceLive: Bool = false) {
        guard visible, let publication = session.publicationId else { return }
        let revision = session.catalogRevision
        guard forceLive || publication != resolvedPublication || revision != resolvedCatalogRevision else { return }
        resolvedPublication = publication
        resolvedCatalogRevision = revision
        songGeneration += 1
        let token = songGeneration
        songResolution?.cancel()
        songResolution = Task { [weak self] in
            guard let self else { return }
            defer { if self.songGeneration == token { self.songResolution = nil } }
            if !forceLive, let committed = self.session.committedCatalogPayload, !committed.isStale,
               committed.observedPublicationId == publication {
                guard !Task.isCancelled, self.visible, self.songGeneration == token else { return }
                self.applySong(RouteSongRefresh.resolve(songId: self.song.songId, in: committed, publicationId: publication))
                return
            }
            do {
                let payload = try await self.session.catalog(
                    preferCommitted: false, forceLive: forceLive || self.session.committedCatalogPayload?.isStale == true
                )
                guard !Task.isCancelled, self.visible, self.songGeneration == token,
                      self.session.publicationId == publication, self.session.catalogRevision == revision else { return }
                self.applySong(RouteSongRefresh.resolve(songId: self.song.songId, in: payload, publicationId: publication))
            } catch {
                guard !Task.isCancelled, self.visible, self.songGeneration == token,
                      self.session.publicationId == publication, self.session.catalogRevision == revision else { return }
                self.applySong(.failed(ServiceIssue(error)))
            }
        }
    }

    private func applySong(_ resolution: RouteSongRefresh) {
        switch resolution {
        case let .current(song):
            let changed = self.song != song
            let wasUnavailable = songUnavailable
            songUnavailable = false
            self.song = song
            if let route { self.route = route.replacingSong(song) }
            if wasUnavailable {
                setLoading()
            } else if ready, changed {
                stateHost.isHidden = true
                scroll.isHidden = false
                lastInstruments = Set(instruments)
                rebuild()
            }
            gateChanged()
        case .route: break
        case .missing: songUnavailable(.notFound)
        case let .failed(issue): songUnavailable(issue)
        }
    }

    private func songUnavailable(_ issue: ServiceIssue) {
        songUnavailable = true
        ready = false
        gateGeneration += 1
        gateTask?.cancel()
        gateTask = nil
        requested = nil
        loaded = nil
        bandKey = nil
        cancelRetries()
        selectedIndex = nil
        rows.removeAll()
        rowButtons.removeAll()
        bandActions.removeAll()
        sectionViews.removeAll()
        stateHost.subviews.forEach { $0.removeFromSuperview() }
        let status = AKStateView(.failed(issue, "Song unavailable")) { [weak self] in
            self?.resolveSong(forceLive: true)
        }
        AKLayout.pin(status, in: stateHost)
        stateHost.isHidden = false
        scroll.isHidden = true
        pageToolsDidChange()
    }

    private func settingsChanged() {
        guard visible else { return }
        if hideShop != lastHideShop {
            lastHideShop = hideShop
            if hideShop {
                shopGeneration += 1
                shopTask?.cancel(); shopTask = nil
                shopForce = false
                resumeShop = false
                resumeShopForce = false
            } else {
                startShop(force: true)
            }
            if ready { rebuild() }
        }
        gateChanged()
        guard ready else { return }
        if lastInstruments != Set(instruments) {
            lastInstruments = Set(instruments)
            rebuild()
        }
        pageToolsDidChange()
    }

    private var lastInstruments: Set<Instrument> = []

    private func setLoading() {
        stateHost.subviews.forEach { $0.removeFromSuperview() }
        let loading = AKStateView(.loading("Loading \(song.title)"))
        loading.setAccessibilityIdentifier("fst.song-detail.loading")
        AKLayout.pin(loading, in: stateHost)
    }

    private func gateChanged() {
        guard visible, isViewLoaded, !songUnavailable else { return }
        let key = gate
        guard key != requested || (gateTask == nil && loaded != key) else { return }
        historyRetry?.cancel()
        historyRetry = nil
        if requested != key {
            pendingHistoryRetry = false
            pendingBandRetry = false
            pendingChartRetries.removeAll()
            chartTasks.values.forEach { $0.cancel() }; chartTasks.removeAll()
            bandTask?.cancel(); bandTask = nil
            gateGeneration += 1
            gateTask?.cancel(); gateTask = nil
        }
        if ready, requested?.account != key.account {
            history = []
            historyAccount = nil
            historyNotice = nil
            historyInstrument = nil
            historyPage = nil
            historySelection = nil
            bands = .loading
            bandKey = nil
        }
        requested = key
        if loaded == key { return }
        startGate(key)
    }

    private func startGate(_ key: Gate) {
        gateGeneration += 1
        let token = gateGeneration
        gateTask?.cancel()
        gateTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.gateGeneration == token { self.gateTask = nil } }
            await self.load(key)
        }
    }

    private func reload() async {
        guard visible else { return }
        if songUnavailable {
            resolveSong(forceLive: true)
            await songResolution?.value
            return
        }
        cancelRetries()
        loaded = nil
        let key = gate
        requested = key
        bandKey = nil
        startGate(key)
        guard let task = gateTask else { return }
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func cancelRetries() {
        historyRetry?.cancel(); historyRetry = nil
        pendingHistoryRetry = false
        chartTasks.values.forEach { $0.cancel() }; chartTasks.removeAll()
        pendingChartRetries.removeAll()
        bandTask?.cancel(); bandTask = nil
        pendingBandRetry = false
    }

    private func load(_ key: Gate) async {
        guard visible, !Task.isCancelled else { return }
        // The shell can publish a new chart set after the preferences notification.
        // A discarded completion must leave a replacement read, not a stuck spinner.
        defer {
            if visible, !Task.isCancelled, gate != key { gateChanged() }
        }
        if ready {
            async let shop: Void = awaitShop()
            await refreshCards(key)
            await shop
            guard !Task.isCancelled, visible, gate == key else { return }
            loaded = key
            return
        }
        async let history: Void = loadHistory(key)
        async let band: Void = loadBands(key)
        async let shop: Void = awaitShop()
        let next = await SongDetailPreloader.previews(session: session, song: song, instruments: instruments, leeway: key.leeway)
        await history
        await band
        await shop
        // Preview endpoints can answer for a removed song. Only the current catalogue
        // may authorize the first reveal, even when all the card reads won the race.
        await songResolution?.value
        guard !Task.isCancelled, visible, gate == key, !songUnavailable else { return }
        previews = next
        loaded = key
        lastInstruments = Set(instruments)
        ready = true
        stateHost.isHidden = true
        scroll.isHidden = false
        rebuild()
        pageToolsDidChange()
    }

    /// Let each warm card publish without waiting for a slower sibling. Batch completions
    /// from the same main-actor turn so a fast refresh doesn't rebuild once per chart.
    /// - Parameter key: The active account, publication and visible chart settings.
    private func refreshCards(_ key: Gate) async {
        let generation = gateGeneration
        await withTaskGroup(of: Void.self) { group in
            if key.account != nil {
                group.addTask { await self.loadHistory(key) }
            }
            if bandKey != key {
                group.addTask { await self.loadBands(key) }
            }
            for instrument in instruments {
                group.addTask { await self.loadChart(instrument, key: key) }
            }
            var render: Task<Void, Never>?
            defer { render?.cancel() }
            for await _ in group {
                guard !Task.isCancelled, visible, gate == key, gateGeneration == generation else {
                    group.cancelAll()
                    return
                }
                render?.cancel()
                render = Task { @MainActor [weak self] in
                    guard !Task.isCancelled, let self, visible, gateGeneration == generation, gate == key else { return }
                    rebuild()
                }
            }
            if !Task.isCancelled { await render?.value }
        }
    }

    private func loadHistory(_ key: Gate) async {
        guard visible, !Task.isCancelled else { return }
        guard let account = key.account else { history = []; historyAccount = nil; historyNotice = nil; return }
        if historyAccount != account { history = []; historyAccount = nil; historyNotice = nil }
        do {
            let payload = try await session.songHistory(accountId: account, songId: song.songId)
            try Task.checkCancellation()
            guard visible, gate == key else { return }
            historyAccount = account
            switch payload.state {
            case .available:
                historyNotice = nil
                history = payload.response.history.filter { $0.songId == song.songId }
            case .syncing: historyNotice = .syncing
            case .unregistered: historyNotice = .unregistered
            }
        } catch {
            guard !Task.isCancelled, visible, gate == key else { return }
            historyNotice = .failed(ServiceIssue(error))
            historyAccount = account
        }
    }

    private func retryHistory() {
        guard visible else { return }
        pendingHistoryRetry = true
        historyRetry?.cancel()
        let key = gate
        historyNotice = .retrying
        rebuild()
        historyRetry = Task { [weak self] in
            guard let self else { return }
            await self.loadHistory(key)
            guard !Task.isCancelled, self.visible, self.gate == key else { return }
            self.pendingHistoryRetry = false
            self.historyRetry = nil
            self.rebuild()
        }
    }

    private func loadBands(_ key: Gate) async {
        guard visible, !Task.isCancelled else { return }
        if bandKey == key { return }
        guard let next = await SongBandPreviewLoader.load(session: session, songId: song.songId, accountId: key.account) else { return }
        guard !Task.isCancelled, visible, gate == key else { return }
        bands = next
        bandKey = key
    }

    private func retryBand() {
        guard visible else { return }
        pendingBandRetry = true
        bandTask?.cancel()
        bandKey = nil
        bands = .loading
        rebuild()
        bandTask = Task { [weak self] in
            guard let self else { return }
            await self.loadBands(self.gate)
            guard !Task.isCancelled, self.visible else { return }
            self.pendingBandRetry = false
            self.bandTask = nil
            self.rebuild()
        }
    }

    private func retryChart(_ instrument: Instrument) {
        guard visible else { return }
        pendingChartRetries.insert(instrument)
        chartTasks[instrument]?.cancel()
        previews[instrument] = .loading
        rebuild()
        let key = gate
        chartTasks[instrument] = Task { [weak self] in
            guard let self else { return }
            await self.loadChart(instrument, key: key)
            guard !Task.isCancelled, self.visible, self.gate == key else { return }
            self.pendingChartRetries.remove(instrument)
            self.chartTasks.removeValue(forKey: instrument)
            self.rebuild()
        }
    }

    /// - Parameters:
    ///   - instrument: The card being refreshed or retried.
    ///   - key: The inputs that must still match when its read finishes.
    private func loadChart(_ instrument: Instrument, key: Gate) async {
        guard visible, !Task.isCancelled, gate == key else { return }
        let result: SongScorePreview.LoadState
        do {
            result = .loaded(try await session.leaderboard(songId: song.songId, instrument: instrument,
                                                           page: 1, top: 10, leeway: key.leeway))
        } catch {
            result = .failed(error.localizedDescription)
        }
        guard !Task.isCancelled, visible, gate == key else { return }
        previews[instrument] = result
    }

    private func awaitShop() async {
        if let task = startShop() { await task.value }
    }

    @discardableResult
    private func startShop(force: Bool = false) -> Task<Void, Never>? {
        guard visible, !hideShop else { return nil }
        if let shopTask { return shopTask }
        guard force || (session.currentShop == nil && session.shopError == nil) else { return nil }
        shopGeneration += 1
        let token = shopGeneration
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.shopGeneration == token {
                    self.shopTask = nil
                    self.shopForce = false
                }
            }
            await self.loadShop()
        }
        shopTask = task
        shopForce = force
        return task
    }

    private func loadShop() async {
        guard visible, !Task.isCancelled, !hideShop else { return }
        do {
            _ = try await session.shop()
            try Task.checkCancellation()
            guard visible, !hideShop else { return }
            shopFailure = nil
        } catch is CancellationError { return }
        catch let error as URLError where error.code == .cancelled { return }
        catch {
            guard !Task.isCancelled, visible, !hideShop else { return }
            shopFailure = error.localizedDescription
        }
        if ready { rebuild() }
    }

    @objc private func openShop() {
        guard tools.shop, let offer else { return }
        NSWorkspace.shared.open(offer.shopUrl)
    }

    @objc private func openPaths() {
        guard tools.paths, let page = AKSongDetailRoutes.paths(song: song, context: context) else { return }
        if let window = view.window {
            let size = window.contentLayoutRect.size
            page.preferredContentSize = NSSize(width: max(560, size.width), height: max(480, size.height))
        } else {
            page.preferredContentSize = NSSize(width: 560, height: 480)
        }
        context.navigator?.presentSheet(page)
    }

    private func navigate(_ route: AppRoute, detail: Bool) {
        guard !songUnavailable else { return }
        if case .songBandLeaderboard = route { openedRoute = route }
        if case .statistics = route { context.navigator?.select(.statistics) }
        else if detail { context.navigator?.selectDetail(route) }
        else { context.navigator?.push(route) }
        updateBoardSelection()
    }

    private func rebuild() {
        guard visible, ready, !songUnavailable else { return }
        let position = scroll.contentView.bounds.origin
        let previous = selectedIndex
        rows = []
        rowButtons = []
        bandActions = [:]
        sectionViews = [:]
        scroll.document.stack.arrangedSubviews.forEach { scroll.document.stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        let hero = AKSongDetailHero(song: song, session: session)
        scroll.document.add(hero)
        if !hideShop, let error = session.shopError ?? (session.currentShop == nil ? shopFailure : nil) {
            let status = AKSongViews.label("Item Shop status unavailable: \(error)")
            status.setAccessibilityIdentifier("fst.song-detail.shop-error")
            scroll.document.add(status)
        }
        let intensity = makeIntensity()
        sectionViews["intensity"] = intensity
        scroll.document.add(intensity)
        if showsHistory {
            let history = makeHistory()
            sectionViews["score-history"] = history
            scroll.document.add(history)
        }
        let charts = instruments.map { instrument -> NSView in
            let card = makeChart(instrument)
            sectionViews["instrument-\(instrument.rawValue)"] = card
            return card
        }
        if !charts.isEmpty { scroll.document.add(AKSongSectionGrid(charts, split: context.surface == .trailingPane)) }
        let bands = BandType.allCases.map { band -> NSView in
            let card = makeBand(band)
            sectionViews["band-\(band.rawValue)"] = card
            return card
        }
        scroll.document.add(AKSongSectionGrid(bands, split: context.surface == .trailingPane))
        let sections = scroll.document.stack.arrangedSubviews
        scroll.document.setAccessibilityChildren(sections)
        scroll.document.setAccessibilityChildrenInNavigationOrder(sections)
        links.configure(title: "Quick Links", explicit: SongDetailPlan.quickLinkSections(
            previewInstruments: instruments, showsScoreHistory: showsHistory))
        if let previous, rows.indices.contains(previous) { selectedIndex = previous }
        updateBoardSelection()
        pageToolsDidChange()
        if ready {
            scroll.document.layoutSubtreeIfNeeded()
            if scroll.contentView.bounds.origin != position {
                scroll.contentView.scroll(to: position)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    /// - Returns: All charted instruments in catalogue order, even when a preview is hidden.
    private func makeIntensity() -> NSView {
        let cells = SongDetailPlan.charted(song).compactMap { instrument -> NSView? in
            guard let value = song.difficulty?.chartedValue(for: instrument) else { return nil }
            let meter = AKDifficultyMeter(instrument: instrument, level: value)
            let icon = NSImageView()
            icon.image = InstrumentIcon.menuPlatformImage(for: instrument, keyboard: song.usesKeyboardIcon, side: 22)
            icon.setAccessibilityElement(false)
            icon.cell?.setAccessibilityElement(false)
            let cell = NSStackView(views: [icon, meter, NSView()])
            cell.alignment = .centerY
            cell.spacing = 8
            cell.setAccessibilityIdentifier("fst.song-detail.intensity.\(instrument.rawValue)")
            cell.setAccessibilityChildren([meter])
            cell.setAccessibilityChildrenInNavigationOrder([meter])
            return cell
        }
        let rows = stride(from: 0, to: cells.count, by: 2).map { start in
            let row = NSStackView(views: [cells[start], start + 1 < cells.count ? cells[start + 1] : NSView()])
            row.distribution = .fillEqually
            row.spacing = 8
            row.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
            return row
        }
        return AKSongViews.section("Intensity", id: "fst.song-detail.intensity", children: [AKSongViews.card(rows)])
    }

    private func makeChart(_ instrument: Instrument) -> NSView {
        let id = "fst.song-detail.card.\(instrument.rawValue)"
        let title = AKSongViews.heading(instrument.label, id: "fst.song-detail.card-header.\(instrument.rawValue)")
        var children: [NSView] = [title]
        switch previews[instrument] ?? .loading {
        case .loading:
            let state = AKStateView(.loading("Loading \(instrument.label) scores"))
            state.heightAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true
            children.append(state)
        case let .failed(message):
            let status = AKStateView(.failed(.other(message: message), "Scores unavailable")) { [weak self] in
                self?.retryChart(instrument)
            }
            status.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
            children.append(status)
            children.append(fullChart(instrument))
        case let .loaded(payload):
            if let subtitle = SongDetailPlan.entriesSubtitle(payload) { children.append(AKSongViews.label(subtitle)) }
            let entries = Array(payload.leaderboard.entries.prefix(10))
            let raw: PlayerScore? = {
                guard let publication = session.publicationId, session.selectedPlayerScoreObservation == publication else { return nil }
                return session.selectedPlayerScores[song.songId]?[instrument]
            }()
            let score = gate.leeway.map { value in raw.flatMap { InvalidScorePolicy.filtered($0, song: song, leeway: value) } } ?? raw
            let spotlight = SongPreviewSpotlightPolicy.footerEntry(selected: session.selectedPlayer, score: score, displayed: entries)
            if entries.isEmpty && spotlight == nil {
                children.append(AKSongViews.card([AKSongViews.label("When scores are submitted for \(instrument.label), they will show up here on the next leaderboard update.")]))
            } else {
                var rows: [NSView] = []
                for entry in entries {
                    rows.append(chartRow(entry, instrument: instrument, footer: false))
                }
                if let spotlight { rows.append(chartRow(spotlight, instrument: instrument, footer: true)) }
                if !entries.isEmpty { rows.append(fullChart(instrument)) }
                children.append(AKSongViews.card(rows))
            }
        }
        let group = NSStackView(views: children)
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 8
        group.translatesAutoresizingMaskIntoConstraints = false
        group.setAccessibilityIdentifier(id)
        group.setAccessibilityRole(.group)
        group.setAccessibilityLabel(instrument.label)
        group.setAccessibilityChildren(children)
        group.setAccessibilityChildrenInNavigationOrder(children)
        for child in children { child.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true }
        return group
    }

    private func chartRow(_ entry: LeaderboardEntry, instrument: Instrument, footer: Bool) -> NSView {
        let selected = SongPreviewSpotlightPolicy.isSelected(entry, selected: session.selectedPlayer)
        let route = SongPreviewSpotlightPolicy.route(for: entry, selected: session.selectedPlayer, song: song, instrument: instrument, isFooter: footer)
        let id = footer ? "fst.song-detail.spotlight.\(instrument.rawValue)"
            : "fst.song-detail.preview-row.\(instrument.rawValue).\(entry.accountId)"
        let name = SongLeaderboardEntryRow.displayName(entry)
        let text = "\(entry.rank.formatted()). \(name) · \(entry.score.formatted())"
        let spoken = [SongLeaderboardEntryRow.spokenRank(entry.rank, isPlayer: selected), name]
        let season = entry.season.flatMap { $0 > 0 ? ScoreSeasonPill.spokenLabel(season: $0, current: $0 == session.catalogCurrentSeason).lowercased() : nil }
        var suffix = ["score \(entry.score.formatted())"]
        if let accuracy = entry.accuracy { suffix.append("accuracy \(ScoreFormatting.accuracy(accuracy)) percent") }
        if entry.isFullCombo == true { suffix.append("full combo") }
        if let stars = StarRating.scoreLabel(entry.stars) { suffix.append(stars) }
        if let route {
            let button = AKSongViews.score(entry, id: id, selected: selected, currentSeason: session.catalogCurrentSeason) { [weak self] in
                self?.navigate(route, detail: footer)
            }
            button.setAccessibilityHelp(SongPreviewSpotlightPolicy.hint(for: route))
            button.setAccessibilitySelected(selected)
            button.setScoreSpoken(prefix: spoken.joined(separator: ", "), season: season, suffix: suffix.joined(separator: ", "))
            button.setAccessibilityIndex(rows.count)
            rows.append(AKSongAction(route: route, detail: footer, title: text))
            rowButtons.append(button)
            return button
        }
        let label = AKSongViews.label(text)
        label.setAccessibilityIdentifier(id)
        label.setAccessibilityLabel((spoken + [season].compactMap { $0 } + suffix).joined(separator: ", "))
        label.heightAnchor.constraint(greaterThanOrEqualToConstant: LeaderboardRowMetrics.minHeight).isActive = true
        return label
    }

    private func fullChart(_ instrument: Instrument) -> NSView {
        let title = ViewAllCta.viewFullLeaderboard
        return action(title, id: "fst.song-detail.leaderboard.\(instrument.rawValue)",
                      route: .songLeaderboard(song, instrument, 1), detail: true,
                      viewAllCard: instrument.label)
    }

    private func makeBand(_ band: BandType) -> NSView {
        let id = "fst.song-detail.band.\(band.rawValue)"
        var children: [NSView] = []
        switch bands {
        case .loading:
            let state = AKStateView(.loading("Loading \(band.label) scores"))
            state.heightAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true
            children.append(state)
        case let .failed(issue):
            let state = AKStateView(.failed(issue, "Scores unavailable")) { [weak self] in self?.retryBand() }
            state.setAccessibilityIdentifier("fst.song-detail.band-error.\(band.rawValue)")
            state.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
            children.append(state)
        case let .loaded(response):
            if let subtitle = SongDetailPlan.bandSubtitle(response, bandType: band) { children.append(AKSongViews.label(subtitle)) }
            let preview = response.preview(for: band)
            let displayed = Array(preview.entries.prefix(10))
            if displayed.isEmpty && preview.footerEntry == nil {
                let empty = AKSongViews.card([AKSongViews.label("When \(band.label) scores are submitted for this song, they will show up here on the next leaderboard update.")])
                empty.setAccessibilityIdentifier("fst.song-detail.band-empty.\(band.rawValue)")
                children.append(empty)
            } else {
                var rows: [NSView] = []
                for (index, entry) in displayed.enumerated() {
                    let route = SongBandRowNavigation.previewRoute(for: entry, song: song, bandType: band, isAppended: false)
                    let button = action("\(entry.rank.formatted()). \(entry.membersLabel) · \(entry.score.formatted())",
                                        id: "fst.song-detail.band-row.\(band.rawValue).\(index)", route: route, detail: false,
                                        hint: "\(SongBandRowNavigation.hint(for: route)). \(SongBandPreviewText.spokenLabel(entry, selected: preview.isSelected(entry)))",
                                        highlighted: preview.isSelected(entry), band: entry)
                    button.setAccessibilityLabel(SongBandPreviewText.spokenLabel(entry, selected: preview.isSelected(entry)))
                    rows.append(button)
                }
                if let footer = preview.footerEntry {
                    let route = SongBandRowNavigation.previewRoute(for: footer, song: song, bandType: band, isAppended: true)
                    let id = "fst.song-detail.band-selected.\(band.rawValue)"
                    let button = action("\(footer.rank.formatted()). \(footer.membersLabel) · \(footer.score.formatted())",
                                        id: id, route: route, detail: true,
                                        hint: SongBandRowNavigation.hint(for: route), highlighted: true, band: footer)
                    button.setAccessibilityLabel(SongBandPreviewText.spokenLabel(footer, selected: true))
                    bandActions[id] = button
                    rows.append(button)
                }
                let id = "fst.song-detail.band-leaderboard.\(band.rawValue)"
                let button = action(ViewAllCta.viewFullLeaderboard, id: id,
                                    route: .songBandLeaderboard(song, bandType: band.rawValue), detail: true,
                                    viewAllCard: band.label)
                bandActions[id] = button
                rows.append(button)
                children.append(AKSongViews.card(rows))
            }
        }
        return AKSongViews.section(band.label, id: id, headingID: "fst.song-detail.band-header.\(band.rawValue)", children: children)
    }

    private func makeHistory() -> NSView {
        if let historyNotice {
            let state: AKStateView.State
            let status: String
            switch historyNotice {
            case .retrying:
                state = .loading("Loading Score History")
                status = "loading"
            case .syncing:
                state = .failed(.other(message: "Score history is still syncing for this player. Check back soon."), "History Is Syncing")
                status = "syncing"
            case .unregistered:
                state = .failed(.other(message: "Score history is only available for registered users."), "History Unavailable")
                status = "unregistered"
            case let .failed(issue):
                state = .failed(issue, "History Unavailable")
                status = "error"
            }
            let retry: () -> Void = { [weak self] in self?.retryHistory() }
            let notice = AKStateView(state, retry: status == "loading" ? nil : retry)
            notice.setAccessibilityIdentifier("fst.song-detail.history.\(status)")
            notice.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
            return AKSongViews.section("Score History", id: SongScoreHistorySection.anchor, children: [notice])
        }
        let available = SongScoreHistoryModel.instruments(with: history, in: instruments)
        guard let instrument = SongScoreHistoryModel.resolvedInstrument(preferred: historyInstrument, available: available) else {
            return AKSongViews.section("Score History", id: SongScoreHistorySection.anchor, children: [])
        }
        historyInstrument = instrument
        let chronological = SongScoreHistoryModel.chronological(history, instrument: instrument)
        let paging = SongScoreHistoryModel.paging(count: chronological.count, chartWidth: Double(max(0, scroll.bounds.width - 72)))
        let start = historyPage ?? paging.latestStart
        historyPage = min(max(0, start), paging.latestStart)
        let range = paging.visibleRange(from: start)
        let chart = AKSongHistoryChart(rows: Array(chronological[range]), instrument: instrument, firstIndex: range.lowerBound,
                                       selected: historySelection, currentSeason: session.catalogCurrentSeason) { [weak self] entry in
            self?.historySelection = entry
        }
        let selector = NSPopUpButton()
        selector.addItems(withTitles: available.map(\.label))
        selector.selectItem(at: available.firstIndex(of: instrument) ?? 0)
        selector.target = self
        selector.action = #selector(historyInstrumentChanged(_:))
        AKLayout.label(selector, "fst.song-detail.history.instrument", "Instrument: \(instrument.label)", role: .popUpButton)
        let previous = AKSongViews.button("Previous Scores", id: "fst.song-detail.history.previous") { [weak self] in
            guard let self else { return }
            self.historyPage = max(0, (self.historyPage ?? paging.latestStart) - paging.pageSize)
            self.rebuild()
        }
        previous.isEnabled = start > 0
        if paging.needsPagination { previous.setAccessibilityHelp("Older scores") }
        let next = AKSongViews.button("Next Scores", id: "fst.song-detail.history.next") { [weak self] in
            guard let self else { return }
            self.historyPage = min(paging.latestStart, (self.historyPage ?? paging.latestStart) + paging.pageSize)
            self.rebuild()
        }
        next.isEnabled = start < paging.latestStart
        if paging.needsPagination { next.setAccessibilityHelp("Newer scores") }
        let controls = NSStackView(views: [previous, next])
        controls.orientation = .horizontal
        var content: [NSView] = [selector, chart]
        if paging.needsPagination { content.append(controls) }
        for (index, entry) in SongScoreHistoryModel.bestFirst(chronological, limit: SongScoreHistoryModel.listLimit).enumerated() {
            content.append(AKSongViews.historyRow(entry, index: index, currentSeason: session.catalogCurrentSeason))
        }
        if chronological.count > SongScoreHistoryModel.listLimit {
            content.append(action(ViewAllCta.viewAllScores, id: "fst.song-detail.history.view-all",
                                  route: .playerHistory(song, instrument), detail: true,
                                  viewAllCard: "\(instrument.label) Score History"))
        }
        return AKSongViews.section("Score History", id: SongScoreHistorySection.anchor, children: [AKSongViews.card(content)])
    }

    @objc private func historyInstrumentChanged(_ sender: NSPopUpButton) {
        let available = SongScoreHistoryModel.instruments(with: history, in: instruments)
        guard available.indices.contains(sender.indexOfSelectedItem) else { return }
        historyInstrument = available[sender.indexOfSelectedItem]
        historyPage = nil
        historySelection = nil
        rebuild()
    }

    private func action(_ text: String, id: String, route: AppRoute, detail: Bool, hint: String? = nil,
                        selected: Bool = false, highlighted: Bool? = nil, viewAllCard: String? = nil,
                        band: SongBandLeaderboardEntry? = nil) -> NSButton {
        let index = rows.count
        let open: () -> Void = { [weak self] in self?.navigate(route, detail: detail) }
        let button: NSButton
        if let viewAllCard {
            button = AKViewAllButton(text, identifier: id, name: PurpleActionName.spoken(text, card: viewAllCard),
                                     textScale: textScale, action: open)
            button.setAccessibilityHelp("Open the full list for \(viewAllCard)")
        } else if let band {
            button = AKSongViews.band(band, id: id, title: text, highlighted: highlighted ?? selected, action: open)
            button.bezelStyle = .regularSquare
            button.isBordered = false
            button.setAccessibilityHelp(hint)
        } else {
            button = AKSongViews.button(text, id: id, action: open)
            button.bezelStyle = .regularSquare
            button.isBordered = false
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: LeaderboardRowMetrics.minHeight).isActive = true
            button.setAccessibilityHelp(hint)
        }
        button.setAccessibilitySelected(selected)
        if highlighted ?? selected { button.contentTintColor = .controlAccentColor }
        rows.append(AKSongAction(route: route, detail: detail, title: text))
        rowButtons.append(button)
        button.setAccessibilityIndex(index)
        return button
    }

    private func updateBoardSelection() {
        let path = context.model.navigation.currentPath
        let open = path.last.flatMap { route -> AppRoute? in
            switch route {
            case let .songBandLeaderboard(board, _, _, _), let .songLeaderboard(board, _, _, _):
                return board.songId == song.songId ? route : nil
            default: return nil
            }
        } ?? (path.isEmpty ? openedRoute : nil)
        for (row, button) in zip(rows, rowButtons) {
            guard case let .songLeaderboard(_, instrument, _, _) = row.route,
                  button.accessibilityIdentifier().hasPrefix("fst.song-detail.leaderboard.") else { continue }
            let isOpen: Bool
            if case let .songLeaderboard(_, active, _, _)? = open { isOpen = instrument == active } else { isOpen = false }
            button.setAccessibilitySelected(isOpen)
        }
        for band in BandType.allCases {
            let cta = bandActions["fst.song-detail.band-leaderboard.\(band.rawValue)"]
            let row = bandActions["fst.song-detail.band-selected.\(band.rawValue)"]
            let selected: (cta: Bool, row: Bool)
            if case let .songBandLeaderboard(_, type, _, focus)? = open, type == band.rawValue {
                selected = (focus == nil, focus != nil)
            } else { selected = (false, open == nil && row != nil) }
            cta?.setAccessibilitySelected(selected.cta)
            row?.setAccessibilitySelected(selected.row)
        }
    }

    var selectionCount: Int { rows.count }
    var selectedIndex: Int? {
        get { lastFocus }
        set {
            lastFocus = newValue.flatMap { rows.indices.contains($0) ? $0 : nil }
            for (index, button) in rowButtons.enumerated() { button.setAccessibilityFocused(index == lastFocus) }
        }
    }

    func activateSelection() {
        guard let selectedIndex, rows.indices.contains(selectedIndex) else { return }
        let row = rows[selectedIndex]
        navigate(row.route, detail: row.detail)
    }

    func scrollSelectionToVisible() {
        guard let selectedIndex, rowButtons.indices.contains(selectedIndex) else { return }
        rowButtons[selectedIndex].scrollToVisible(rowButtons[selectedIndex].bounds)
    }

    func nextSection(_ forward: Bool) {
        guard let target = QuickLinksMenuCommand.neighbor(of: links.activeID, in: links.sections.map(\.id), offset: forward ? 1 : -1) else { return }
        jump(to: target)
    }

    func copySelection() {
        guard let selectedIndex, rows.indices.contains(selectedIndex) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rows[selectedIndex].title, forType: .string)
    }

    private func jump(to id: String) {
        guard sectionViews[id] != nil else { return }
        links.jump(to: id)
        landSection(id)
    }

    private func landSection(_ id: String) {
        guard let section = sectionViews[id] else { return }
        scroll.layoutSubtreeIfNeeded()
        landQuickLink(section.convert(section.bounds, to: scroll.document), in: scroll)
        scrollChanged()
        links.jumpDidSettle()
    }

    /// - Parameter id: A section from the page's Quick Links.
    func jumpToSection(_ id: String) { jump(to: id) }

    @objc private func scrollChanged() {
        guard visible, ready else { return }
        let viewport = scroll.contentView.bounds.height
        let origin = scroll.document.visibleRect.minY
        links.reportViewport(height: viewport, frames: sectionViews.mapValues { section in
            let frame = section.convert(section.bounds, to: scroll.document)
            return QuickLinkFrame(minY: frame.minY - origin, maxY: frame.maxY - origin)
        })
        if let target = links.jumpTarget, let frame = links.currentFrame(for: target),
           QuickLinks.isVisible(frame, viewportHeight: Double(viewport)) {
            links.jumpDidSettle()
        }
    }

}

private struct AKSongAction {
    let route: AppRoute
    let detail: Bool
    let title: String
}

/// The song's artwork and metadata stay decorative/semantic as in the shared song header.
@MainActor
final class AKSongDetailHero: NSView {
    private let image = AKArtworkTileView()
    private let title = AKSongHeaderField()
    private let artist = AKSongHeaderField()

    /// - Parameters:
    ///   - song: The opened catalogue song.
    ///   - session: The shared bounded artwork cache.
    init(song: Song, session: FestivalSession) {
        super.init(frame: .zero)
        image.bind(song.albumArt, session: session, allowNetwork: true, maxPixels: 192)
        title.stringValue = song.title
        AKLayout.label(title, "fst.song-detail.hero-title", song.title, role: .staticText)
        AKLayout.heading(title)
        title.font = .preferredFont(forTextStyle: .title1)
        artist.stringValue = song.artist
        artist.font = .preferredFont(forTextStyle: .body)
        artist.textColor = .labelColor
        artist.setAccessibilityLabel(song.artist)
        _ = AKSongHeaderMarquee(title: title, caption: artist)
        let stack = NSStackView(views: [title, artist] + [
            AKSongViews.metadata("Album", song.album), AKSongViews.metadata("Year", song.year.map { $0.formatted(.number.grouping(.never)) }),
            AKSongViews.metadata("Duration", song.formattedDuration),
        ].compactMap { $0 })
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        let row = NSStackView(views: [image, stack])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        title.translatesAutoresizingMaskIntoConstraints = false
        artist.translatesAutoresizingMaskIntoConstraints = false
        stack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        artist.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
            image.widthAnchor.constraint(equalToConstant: 96), image.heightAnchor.constraint(equalToConstant: 96),
            stack.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -112),
            title.widthAnchor.constraint(equalTo: stack.widthAnchor),
            artist.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        setAccessibilityIdentifier("fst.song-detail.hero")
        setAccessibilityRole(.group)
        setAccessibilityElement(false)
        setAccessibilityChildren([title, artist] + stack.arrangedSubviews.dropFirst(2))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

}

#endif
