#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore
import FestivalDesign

// MARK: - Overview

/// The top-ten instrument and band cards with native Quick Links and explicit card retry.
@MainActor
final class AKLeaderboardsViewController: AKPageController, AKListNavigable {
    private let scroll = NSScrollView()
    private let stack = AKScrollStack()
    private let links = QuickLinksController()
    private var cards: [String: AKOverviewCard] = [:]
    private var order: [String] = []
    private var states = LeaderboardsPreloader.Cards()
    private struct Inputs: Equatable {
        let metric: RankingMetric
        let instruments: [Instrument]
        let account: String?
        let selection: Int
        let publication: Int
    }
    private enum Retry: Hashable {
        case instrument(Instrument), band(BandType), spotlight(Instrument)
    }
    private var key: Inputs?
    private let defaults: UserDefaults
    private let preferences: PagePreferenceStore
    private let textScale: CGFloat
    private var experimental: Bool { defaults.bool(forKey: ExperimentalRanks.storageKey) }
    private var metric: RankingMetric {
        preferences.value(PagePreferences.leaderboardsRankBy).coerced(experimentalRanks: experimental)
    }
    private var generation = 0
    private var retries: [Retry: Task<Void, Never>] = [:]
    private var visible = true
    private var settled = false
    private var task: Task<Void, Never>?
    private var arrangedColumns = 0
    private let reflow = AKReflow()
    private var observer: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private var observation: AKObservation?
    private var linkObservation: AKObservation?
    private let initialState = NSView()

    /// - Parameters:
    ///   - context: The owning section's model and navigator.
    ///   - defaults: The live ranking gate and metric preference domain.
    ///   - textScale: The same native font scale for card headings, rows and actions.
    init(context: AKContext, defaults: UserDefaults? = nil, textScale: CGFloat = 1) {
        self.defaults = defaults ?? context.model.preferences
        self.textScale = textScale
        preferences = PagePreferenceStore(defaults: self.defaults)
        super.init(context: context)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var activeScrollView: NSScrollView? { scroll }
    override var quickLinks: QuickLinksController? { scroll.isHidden ? nil : links }
    override var primaryList: (any AKListNavigable)? { scroll.isHidden ? nil : self }
    override var copyText: String? {
        guard !scroll.isHidden, !selectedAction, let currentCard else { return nil }
        return cards[currentCard]?.table.copyText
    }
    override var firstRunPage: FirstRunPageKey? { .leaderboards }
    override var toolbarActions: [AKToolbarAction] {
        var actions: [AKToolbarAction] = []
        if experimental { actions.append(.init(.init("fst.rankings.rank-by-menu"), title: "Rank By", symbol: "arrow.up.arrow.down", action: #selector(rankMenu))) }
        if settled { actions.append(.init(.init("fst.leaderboards.quick-links"), title: "Quick Links", symbol: "list.bullet", action: #selector(showQuickLinks(_:)))) }
        return actions
    }
    override var pageMenus: PageToolMenuState {
        var state = PageToolMenuState()
        state.experimentalRanks = experimental
        state.rankBy = RankByMenuCommands(options: RankByMenuCommands.accountOptions(experimentalRanks: experimental),
            selected: metric.rawValue) { [weak self] value in
            guard let metric = RankingMetric(rawValue: value) else { return }
            self?.preferences.set(PagePreferences.leaderboardsRankBy, metric)
            self?.refreshIfNeeded()
        }
        return state
    }

    override func loadView() { view = NSView() }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Leaderboards"
        view.setAccessibilityIdentifier("fst.leaderboards")
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.documentView = stack
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 24
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let width = stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        width.priority = .dragThatCannotResizeWindow
        width.isActive = true
        AKLayout.pin(scroll, in: view)
        AKLayout.pin(initialState, in: view)
        let loading = AKStateView(.loading("Loading Leaderboards"))
        loading.setAccessibilityIdentifier("fst.leaderboards.loading")
        initialState.addSubview(loading)
        if let loading = initialState.subviews.first { AKLayout.pin(loading, in: initialState) }
        scroll.isHidden = true
        settingsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfNeeded() }
        }
        observation = AKObservation(track: { [weak self] in
            guard let self else { return }
            _ = context.visibleInstruments
            _ = context.session.selectedPlayer?.accountId
            _ = context.session.selectionRevision
            _ = context.session.publicationRevision
        }, apply: { [weak self] in self?.refreshIfNeeded() })
        linkObservation = AKObservation(track: { [weak self] in
            _ = self?.links.jumpSerial
        }, apply: { [weak self] in
            guard let self, let id = links.jumpTarget, let card = cards[id] else { return }
            landQuickLink(card.convert(card.bounds, to: stack), in: scroll)
            reportSections()
            links.jumpDidSettle()
        })
        observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportSections() }
        }
        refreshAction = { [weak self] in await self?.startReload()?.value }
        refreshIfNeeded()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        if !order.isEmpty, columns != arrangedColumns { arrangeCards() }
        reportSections()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        let returning = !visible
        visible = true
        refreshIfNeeded()
        if returning { resumeIncompleteCards() }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        visible = false
        cancelRetries()
        if !settled {
            task?.cancel()
            task = nil
            key = nil
        }
    }

    override func publicationDidChange() { refreshIfNeeded() }

    private var inputs: Inputs {
        let session = context.session
        return Inputs(metric: metric, instruments: AKRankingSupport.instruments(context),
                      account: session.selectedPlayer?.accountId, selection: session.selectionRevision,
                      publication: session.publicationRevision)
    }

    private func refreshIfNeeded() {
        guard visible else { return }
        let new = inputs
        guard key != new else { return }
        beginTransition(to: new)
        _ = startReload()
    }

    /// - Returns: The managed aggregate read, including explicit refreshes that must cancel on disappearance.
    private func startReload() -> Task<Void, Never>? {
        guard visible else { return nil }
        task?.cancel()
        let read = Task<Void, Never> { [weak self] in await self?.reload() }
        task = read
        return read
    }

    private func beginTransition(to new: Inputs) {
        if key != new {
            if let responder = view.window?.firstResponder as? NSView, responder.isDescendant(of: scroll) {
                view.window?.makeFirstResponder(nil)
            }
            scroll.isHidden = true
            initialState.isHidden = false
        }
        key = new
        settled = false
        cancelRetries()
        pageToolsDidChange()
    }

    private func cancelRetries() {
        for retry in retries.values { retry.cancel() }
        retries.removeAll()
    }

    /// Keep the prior grid interactive only during a refresh of the same inputs.
    private func reload() async {
        guard visible, !Task.isCancelled else { return }
        generation += 1
        let revision = generation
        let requested = inputs
        beginTransition(to: requested)
        let result = await LeaderboardsPreloader.load(session: context.session, instruments: requested.instruments,
                                                      rankBy: requested.metric, bandMetric: requested.metric.bandMetric)
        guard visible, !Task.isCancelled, revision == generation, key == requested, inputs == requested else { return }
        states = result
        settled = true
        buildCards()
        scroll.isHidden = false
        initialState.isHidden = true
        configureLinks()
        pageToolsDidChange()
    }

    private func configureLinks() {
        let sections = AKRankingSupport.instruments(context).map { LeaderboardsScreen.quickLink(for: $0) } + BandType.allCases.map { LeaderboardsScreen.quickLink(for: $0) }
        links.configure(title: "Leaderboards Quick Links", explicit: sections)
        reportSections()
    }

    private func reportSections() {
        guard settled else { return }
        let origin = stack.visibleRect.minY
        links.reportViewport(height: scroll.contentView.bounds.height, frames: cards.mapValues { card in
            let frame = card.convert(card.bounds, to: stack)
            return QuickLinkFrame(minY: frame.minY - origin, maxY: frame.maxY - origin)
        })
    }

    private func buildCards() {
        guard let key else { return }
        let instruments = key.instruments
        let bands = BandType.allCases
        let ids = instruments.map { LeaderboardsScreen.quickLink(for: $0).id } + bands.map { LeaderboardsScreen.quickLink(for: $0).id }
        for instrument in instruments {
            let id = LeaderboardsScreen.quickLink(for: instrument).id
            let card = cards[id] ?? AKOverviewCard(title: instrument.label, id: id, textScale: textScale)
            bind(card)
            card.removeSupplementaryViews()
            card.table.navigator = context.navigator
            let metric = key.metric
            switch states.instruments[instrument] {
            case let .loaded(payload)?:
                let entries = payload.rankings.entries
                let selected = context.session.selectedPlayer?.accountId
                let source: RankingSpotlightSource
                switch states.spotlights[instrument] {
                case let .loaded(payload)?: source = payload.ranking.map { .available($0.entry) } ?? .unranked
                default: source = .notLoaded
                }
                let placement = RankingSpotlight.placement(selectedAccountId: selected, visibleEntries: entries, source: source)
                var rows = entries.map { entry in AKRankingRow.account(entry, metric: metric, selected: AKRankingSupport.selected(context.session, entry.accountId),
                    action: entry.hasAccount ? { [weak self] in guard let self else { return }; AKRankingSupport.open(context, entry) } : nil) }
                if case let .footer(entry) = placement {
                    rows.append(AKRankingRow.account(entry, metric: metric, selected: true) { [weak self] in guard let self else { return }; AKRankingSupport.open(context, entry) })
                }
                card.setRows(rows)
                if case .pending = placement {
                    if case let .failed(issue)? = states.spotlights[instrument] {
                        card.failure(issue) { [weak self] in self?.retrySpotlight(instrument) }
                    } else {
                        card.message("Loading your rank…")
                    }
                }
                if case .unranked = placement { card.message("Not yet ranked on \(instrument.label).") }
                if entries.isEmpty { card.message("No ranked \(instrument.label) players yet.") }
                if !entries.isEmpty {
                    let route = AppRoute.fullRankings(instrument: instrument, rankBy: metric.rawValue)
                    card.action(RankingsCountText.viewAllRankings(totalAccounts: payload.rankings.totalAccounts),
                                identifier: "fst.leaderboards.card.\(instrument.rawValue).view-all", route: route) { [weak self] in
                        self?.context.navigator?.selectDetail(route)
                    }
                }
            case let .failed(issue)?:
                card.setRows([])
                card.failure(issue) { [weak self] in self?.retryInstrument(instrument) }
            default:
                card.setRows([])
                card.message("Loading \(instrument.label)…")
            }
            card.setAccessibilityIdentifier("fst.leaderboards.card.\(instrument.rawValue)")
            cards[card.id] = card
        }
        for band in bands {
            let id = LeaderboardsScreen.quickLink(for: band).id
            let card = cards[id] ?? AKOverviewCard(title: band.label, id: id, textScale: textScale)
            bind(card)
            card.removeSupplementaryViews()
            card.table.navigator = context.navigator
            let metric = key.metric.bandMetric
            switch states.bands[band] {
            case let .loaded(payload)?:
                let entries = payload.rankings.entries
                card.setRows(entries.map { entry in AKRankingRow.band(entry, metric: metric) { [weak self] in
                    guard let self else { return }; AKRankingSupport.open(context, entry, band)
                } })
                if entries.isEmpty { card.message("No ranked \(band.label.lowercased()) yet.") }
                else {
                    let route = AppRoute.bandRankings(bandType: band.rawValue, rankBy: metric.rawValue)
                    card.action(RankingsCountText.viewAllBandRankings(totalTeams: payload.rankings.totalTeams),
                                identifier: "fst.leaderboards.band-card.\(band.rawValue).view-all", route: route) { [weak self] in
                        self?.context.navigator?.selectDetail(route)
                    }
                }
            case let .failed(issue)?:
                card.setRows([])
                card.failure(issue) { [weak self] in self?.retryBand(band) }
            default:
                card.setRows([])
                card.message("Loading \(band.label)…")
            }
            card.setAccessibilityIdentifier("fst.leaderboards.band-card.\(band.rawValue)")
            cards[card.id] = card
        }
        for card in cards.values {
            card.updateReadingOrder()
            card.setActionSelected(selectedAction && currentCard == card.id || isSplitSelection(card))
        }
        if order != ids || columns != arrangedColumns {
            order = ids
            cards = cards.filter { ids.contains($0.key) }
            arrangeCards()
        }
        if let currentCard, !order.contains(currentCard) {
            self.currentCard = nil
            selectedAction = false
        } else if selectedAction, let currentCard, cards[currentCard]?.hasAction != true {
            selectedAction = false
        }
    }

    /// The page owns the aggregate list; each native table still owns its row identities.
    private func bind(_ card: AKOverviewCard) {
        card.table.onSelection = { [weak self, weak card] in
            guard let self, let card, card.table.selectedIndex != nil else { return }
            self.selectRow(in: card)
        }
        card.table.overviewKey = { [weak self, weak card] event in
            guard let self, let card else { return false }
            return self.handle(event, in: card)
        }
        card.onAction = { [weak self, weak card] in
            guard let self, let card else { return }
            self.selectAction(in: card)
        }
    }

    private var columns: Int { view.bounds.width >= 732 ? 2 : 1 }

    /// Reparent only at a column breakpoint; keep the actual tables and their selected identities.
    private func arrangeCards() {
        let all = order.compactMap { cards[$0] }
        let responder = view.window?.firstResponder
        let focused = responder.flatMap { target in
            all.contains { $0.table === target || $0.actionButton === target } ? target : nil
        }
        let anchor = all.first { $0.superview != nil && stack.visibleRect.intersects($0.convert($0.bounds, to: stack)) }
        let distance = anchor.map { $0.convert($0.bounds, to: stack).minY - stack.visibleRect.minY }
        let columns = columns
        let moving = arrangedColumns != 0 && arrangedColumns != columns
        if moving { reflow.capture(all.map { AKReflow.Item($0) }, in: stack) }
        arrangedColumns = columns
        for card in all { card.removeFromSuperview() }
        for row in stack.arrangedSubviews { row.removeFromSuperview() }
        for index in stride(from: 0, to: all.count, by: columns) {
            if columns == 1 { stack.addArrangedSubview(all[index]) }
            else {
                let row = NSStackView(views: Array(all[index..<min(index + 2, all.count)]))
                row.orientation = .horizontal
                row.alignment = .top
                row.spacing = 20
                row.distribution = .fillEqually
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
            }
        }
        if columns == 1 { all.forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true } }
        if let focused { view.window?.makeFirstResponder(focused) }
        if let anchor, let distance {
            scroll.layoutSubtreeIfNeeded()
            let y = anchor.convert(anchor.bounds, to: stack).minY - distance
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, y)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        if moving { reflow.play(all.map { AKReflow.Item($0) }, in: stack) }
    }

    /// A later retry for this card supersedes its prior read, including late failures.
    private func retry<Value>(_ target: Retry, read: @escaping @MainActor (FestivalSession, Inputs) async throws -> Value,
                              commit: @escaping @MainActor (inout LeaderboardsPreloader.Cards, RankLoadState<Value>) -> Void) {
        guard visible, settled, let requested = key, requested == inputs else { return }
        let revision = generation
        retries[target]?.cancel()
        retries[target] = Task { [weak self, session = context.session] in
            let result: RankLoadState<Value>
            do { result = .loaded(try await read(session, requested)) }
            catch { result = .failed(ServiceIssue(error)) }
            guard !Task.isCancelled, let self, self.visible, self.generation == revision, self.key == requested,
                  self.inputs == requested else { return }
            self.retries[target] = nil
            commit(&self.states, result)
            self.buildCards()
            if case let .instrument(chart) = target, let account = requested.account,
               case let .loaded(payload)? = self.states.instruments[chart],
               !payload.rankings.entries.contains(where: { $0.accountId.caseInsensitiveCompare(account) == .orderedSame }),
               self.retries[.spotlight(chart)] == nil {
                if case .loaded? = self.states.spotlights[chart] { return }
                self.retrySpotlight(chart)
            }
        }
    }

    /// Resume only failed cards and missing selected-player spotlights; settled cards keep their rows and requests.
    private func resumeIncompleteCards() {
        guard settled, let requested = key, requested == inputs else { return }
        for instrument in requested.instruments {
            if case .failed? = states.instruments[instrument] {
                if retries[.instrument(instrument)] == nil { retryInstrument(instrument) }
            } else if case let .loaded(payload)? = states.instruments[instrument],
                      let account = requested.account,
                      !payload.rankings.entries.contains(where: { $0.accountId.caseInsensitiveCompare(account) == .orderedSame }) {
                switch states.spotlights[instrument] {
                case .loaded?: break
                default:
                    if retries[.spotlight(instrument)] == nil { retrySpotlight(instrument) }
                }
            }
        }
        for band in BandType.allCases {
            if case .failed? = states.bands[band], retries[.band(band)] == nil { retryBand(band) }
        }
    }

    private func retryInstrument(_ instrument: Instrument) {
        retry(.instrument(instrument)) { session, inputs in
            try await session.rankings(instrument: instrument, rankBy: inputs.metric, page: 1, pageSize: 10)
        } commit: { $0.instruments[instrument] = $1 }
    }

    private func retryBand(_ band: BandType) {
        retry(.band(band)) { session, inputs in
            try await session.bandRankings(bandType: band, rankBy: inputs.metric.bandMetric, page: 1, pageSize: 10)
        } commit: { $0.bands[band] = $1 }
    }

    private func retrySpotlight(_ instrument: Instrument) {
        guard let account = context.session.selectedPlayer?.accountId else { return }
        if states.spotlights[instrument] == nil { states.spotlights[instrument] = .loading }
        retry(.spotlight(instrument)) { session, _ in
            try await session.playerInstrumentRanking(instrument: instrument, accountId: account)
        } commit: { $0.spotlights[instrument] = $1 }
    }

    private var currentCard: String?
    private var selectedAction = false
    private var writingSelection = false

    private func count(in card: AKOverviewCard) -> Int { card.table.selectionCount + (card.hasAction ? 1 : 0) }
    var selectionCount: Int { order.compactMap { cards[$0] }.reduce(0) { $0 + count(in: $1) } }
    var selectedIndex: Int? {
        get {
            var offset = 0
            for id in order {
                guard let card = cards[id] else { continue }
                if id == currentCard {
                    if selectedAction, card.hasAction { return offset + card.table.selectionCount }
                    if let row = card.table.selectedIndex { return offset + row }
                }
                offset += count(in: card)
            }
            return nil
        }
        set {
            clearSelection()
            guard var offset = newValue, offset >= 0 else { return }
            for id in order {
                guard let card = cards[id] else { continue }
                if offset < card.table.selectionCount {
                    writingSelection = true
                    currentCard = id
                    card.table.selectedIndex = offset
                    writingSelection = false
                    return
                }
                if offset == card.table.selectionCount, card.hasAction {
                    selectAction(in: card)
                    return
                }
                offset -= count(in: card)
            }
        }
    }

    private func clearSelection() {
        writingSelection = true
        for card in cards.values {
            card.table.selectedIndex = nil
            card.setActionSelected(isSplitSelection(card))
        }
        currentCard = nil
        selectedAction = false
        writingSelection = false
    }

    private func selectRow(in card: AKOverviewCard) {
        guard !writingSelection else { return }
        if currentCard == card.id, !selectedAction { return }
        writingSelection = true
        for other in cards.values where other !== card {
            other.table.selectedIndex = nil
            other.setActionSelected(isSplitSelection(other))
        }
        card.setActionSelected(isSplitSelection(card))
        currentCard = card.id
        selectedAction = false
        writingSelection = false
    }

    private func selectAction(in card: AKOverviewCard) {
        guard card.hasAction, !writingSelection else { return }
        if currentCard == card.id, selectedAction { return }
        writingSelection = true
        for other in cards.values {
            other.table.selectedIndex = nil
            other.setActionSelected(other === card || isSplitSelection(other))
        }
        currentCard = card.id
        selectedAction = true
        writingSelection = false
    }

    /// The shell may have selected this route independently of the keyboard highlight.
    private func isSplitSelection(_ card: AKOverviewCard) -> Bool {
        guard let route = card.actionRoute,
              let path = context.model.navigation.paths[.leaderboards],
              let selection = OnDemandSplitPolicy.cut(section: .leaderboards, path: path, renderer: .desktop)?.selection else { return false }
        switch (route, selection) {
        case let (.fullRankings(instrument, _, _, _), .fullRankings(selected, _, _, _)): return instrument == selected
        case let (.bandRankings(band, _, _), .bandRankings(selected, _, _)): return band == selected
        default: return false
        }
    }

    func activateSelection() {
        guard let currentCard, let card = cards[currentCard] else { return }
        if selectedAction { card.actionButton?.performClick(nil) }
        else { card.table.activateSelection() }
    }

    func scrollSelectionToVisible() {
        guard let currentCard, let card = cards[currentCard] else { return }
        if selectedAction, let button = card.actionButton {
            button.scrollToVisible(button.bounds)
        } else { card.table.scrollSelectionToVisible() }
    }

    func nextSection(_ forward: Bool) {
        guard !order.isEmpty else { return }
        let current = currentCard.flatMap(order.firstIndex(of:)) ?? (forward ? -1 : order.count)
        let candidates = forward ? Array(order.indices.filter { $0 > current }) : Array(order.indices.filter { $0 < current }.reversed())
        for index in candidates {
            guard let card = cards[order[index]], count(in: card) > 0 else { continue }
            selectedIndex = order.prefix(index).compactMap { cards[$0] }.reduce(0) { $0 + count(in: $1) }
            card.scrollToVisible(card.bounds)
            return
        }
    }

    func copySelection() {
        guard !selectedAction, let currentCard else { return }
        cards[currentCard]?.table.copySelection()
    }

    /// Arrows and Home/End traverse card rows and actions as one reading-order list.
    private func handle(_ event: NSEvent, in card: AKOverviewCard) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty else { return false }
        guard [125, 126, 115, 119, 36, 76, 53].contains(event.keyCode) else { return false }
        if let button = card.actionButton, view.window?.firstResponder === button, card.hasAction,
           (currentCard != card.id || !selectedAction) {
            selectAction(in: card)
        }
        switch event.keyCode {
        case 125, 126:
            let forward = event.keyCode == 125
            let current = selectedIndex ?? (forward ? -1 : selectionCount)
            let next = current + (forward ? 1 : -1)
            guard (0..<selectionCount).contains(next) else { return true }
            selectedIndex = next
            focusSelection()
        case 115, 119:
            guard selectionCount > 0 else { return true }
            selectedIndex = event.keyCode == 115 ? 0 : selectionCount - 1
            focusSelection()
        case 36, 76: activateSelection()
        case 53: selectedIndex = nil
        default: return false
        }
        return true
    }

    private func focusSelection() {
        guard let currentCard, let card = cards[currentCard] else { return }
        if selectedAction, let button = card.actionButton { view.window?.makeFirstResponder(button) }
        else { view.window?.makeFirstResponder(card.table) }
        scrollSelectionToVisible()
    }

    @objc private func rankMenu() {
        guard let command = pageMenus.rankBy else { return }
        AKRankingSupport.menu(command.options.map { ($0.id, $0.label) }, selected: command.selected, action: command.select, from: view)
    }

    isolated deinit {
        task?.cancel()
        cancelRetries()
        observation?.cancel()
        linkObservation?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }
}

/// One native overview group card; it is separate from the board pager.
@MainActor
private final class AKOverviewCard: AKCardView {
    let id: String
    let table: AKRankingTable
    private let stack = NSStackView()
    private let textScale: CGFloat
    private(set) var actionButton: AKViewAllButton?
    private(set) var actionRoute: AppRoute?
    var onAction: (() -> Void)?
    private var actionAvailable = false
    var hasAction: Bool { actionAvailable }

    init(title: String, id: String, textScale: CGFloat) {
        self.id = id
        self.textScale = textScale
        table = AKRankingTable(identifier: "fst.leaderboards.\(id).rows", title: title, textScale: textScale)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let heading = NSTextField(labelWithString: title)
        heading.font = font(.title3)
        heading.setAccessibilityLabel(title)
        AKLayout.heading(heading)
        stack.addArrangedSubview(heading)
        stack.addArrangedSubview(table)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            heading.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16),
            table.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
        setAccessibilityElement(true)
        table.setAccessibilityElement(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func setRows(_ rows: [AKRankingRow]) { table.setRows(rows) }

    /// Preserve the heading and table while replacing the card's status or action.
    func removeSupplementaryViews() {
        for child in stack.arrangedSubviews.dropFirst(2) where child !== actionButton { child.removeFromSuperview() }
        actionAvailable = false
        stack.setCustomSpacing(6, after: table)
        stack.edgeInsets.bottom = 8
    }

    private func addSupplementary(_ view: NSView) {
        let index = actionButton.map { stack.arrangedSubviews.firstIndex(of: $0) } ?? nil
        if let index { stack.insertArrangedSubview(view, at: index) }
        else { stack.addArrangedSubview(view) }
    }

    func message(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font(.body)
        addSupplementary(label)
        label.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16).isActive = true
    }

    /// - Parameter style: The native text style used by this card.
    /// - Returns: The same style at the controller's requested scale.
    private func font(_ style: NSFont.TextStyle) -> NSFont {
        let base = NSFont.preferredFont(forTextStyle: style)
        return NSFontManager.shared.convert(base, toSize: base.pointSize * textScale)
    }

    func failure(_ issue: ServiceIssue, retry: @escaping () -> Void) {
        let state = AKStateView(.failed(issue, "Rankings unavailable"), retry: retry)
        state.heightAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
        addSupplementary(state)
        state.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -16).isActive = true
    }

    func action(_ title: String, identifier: String, route: AppRoute, action: @escaping () -> Void) {
        actionRoute = route
        actionAvailable = true
        let name = ViewAllCta.name(label: title, card: accessibilityLabel() ?? id)
        let button = actionButton ?? AKViewAllButton(title, identifier: identifier, name: name) {}
        actionHandler = action
        button.configure(title, identifier: identifier, name: name, textScale: textScale) { [weak self] in
            self?.onAction?()
            self?.actionHandler?()
        }
        let inset = FestivalGroupCardMetrics.actionInset
        if let last = stack.arrangedSubviews.last(where: { $0 !== button }) { stack.setCustomSpacing(inset, after: last) }
        stack.edgeInsets.bottom = inset
        if actionButton == nil {
            actionButton = button
            stack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * inset).isActive = true
            button.navigationKey = table.overviewKey
        }
        button.refusesFirstResponder = false
        button.isEnabled = true
        button.isHidden = false
    }

    private var actionHandler: (() -> Void)?

    func setActionSelected(_ selected: Bool) {
        actionButton?.setAccessibilitySelected(selected)
    }

    /// Include the reused table between its heading and the newly bound status or action.
    func updateReadingOrder() {
        if !actionAvailable {
            actionButton?.isEnabled = false
            actionButton?.isHidden = true
        }
        let children = stack.arrangedSubviews.filter { !$0.isHidden }
        setAccessibilityChildren(children)
        setAccessibilityChildrenInNavigationOrder(children)
    }
}

#endif
