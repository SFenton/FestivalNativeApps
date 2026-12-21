#if os(macOS)
import AppKit
import FestivalAppSupport
import FestivalCore

// MARK: - Player and Statistics

/// The pushed player profile and selected-player Statistics share one native renderer.
@MainActor
final class AKPlayerProfileController: AKProfilePage {
    private struct Key: Equatable {
        let account: String
        let revision: Int
        let retry: Int
    }

    private struct ChartIdentity: Equatable {
        let account: String
        let instrument: Instrument
        let points: [PlayerRankHistorySnapshot]
    }

    private let fixedAccount: String?
    private let routeName: String?
    private let statistics: Bool
    private let settings: UserDefaults
    private let explicitTextScale: CGFloat
    private var key: Key?
    private var revision = 0
    private var phase = PlayerProfilePhase.loading
    private var songs: [String: Song] = [:]
    private var ranks: [Instrument: InstrumentStatsCard.Phase] = [:]
    private var histories: [Instrument: PlayerRankHistoryCard.Phase] = [:]
    private var bands: RankLoadState<PlayerBandsPreview> = .loading
    private var actionError: String?
    private var task: Task<Void, Never>?
    private var bandsTask: Task<Void, Never>?
    private var observedAccount: String?
    private var observedSelection: SelectedPlayerIdentity?
    private var observedPublication: Int?
    private var observedRevision: Int
    private var observation: AKObservation?
    private var settingsObservation: NSObjectProtocol?
    private var generation = 0
    private var suspended = false
    private var rankTasks: [Instrument: Task<Void, Never>] = [:]
    private var historyTasks: [Instrument: Task<Void, Never>] = [:]
    private var charts: [Instrument: (identity: ChartIdentity, view: AKProfileHistory)] = [:]

    /// - Parameters:
    ///   - context: The owning section's shared context.
    ///   - accountId: Fixed viewed account, or nil for Statistics.
    ///   - displayName: The name known before the read.
    ///   - statistics: Whether this page follows the selected player.
    ///   - settings: Preference storage; defaults to the app's standard suite.
    ///   - textScale: Explicit accessibility text size in addition to system sizing.
    init(context: AKContext, accountId: String?, displayName: String?, statistics: Bool = false,
         settings: UserDefaults = .standard, textScale: CGFloat = 1) {
        fixedAccount = accountId
        routeName = displayName
        self.statistics = statistics
        self.settings = settings
        explicitTextScale = textScale
        observedAccount = statistics ? context.session.selectedPlayer?.accountId : accountId
        observedPublication = context.session.publicationId
        observedRevision = context.session.publicationRevision
        super.init(context: context)
        title = statistics ? "Statistics" : displayName ?? "Player"
    }

    isolated deinit {
        task?.cancel()
        bandsTask?.cancel()
        rankTasks.values.forEach { $0.cancel() }
        historyTasks.values.forEach { $0.cancel() }
        observation?.cancel()
        if let settingsObservation { NotificationCenter.default.removeObserver(settingsObservation) }
    }

    private var account: String? { statistics ? context.session.selectedPlayer?.accountId : fixedAccount }
    private var selected: Bool {
        guard let account, let selected = context.session.selectedPlayer?.accountId else { return false }
        return account.caseInsensitiveCompare(selected) == .orderedSame
    }
    private var shown: PlayerProfilePhase { account.map { phase.shown(for: $0) } ?? .loading }
    private var name: String {
        if case let .available(payload) = shown, let name = payload.profile.displayName { return name }
        if statistics { return context.session.selectedPlayer?.displayName ?? account ?? "Statistics" }
        return routeName ?? account ?? "Player"
    }
    private var instruments: [Instrument] { Instrument.allCases.filter { context.visibleInstruments.contains($0) } }
    override var textScale: CGFloat { explicitTextScale }
    private var invalidLeeway: Double? {
        guard settings.bool(forKey: "fst.settings.filterInvalidScores") else { return nil }
        let value = settings.object(forKey: "fst.settings.leeway") as? Double ?? 1
        return (value * 10).rounded() / 10
    }
    private var identity: ProfileIdentityAction? {
        guard case let .available(payload) = shown else { return nil }
        return PlayerProfileTiles.identity(
            isSelected: selected, payloadPublicationId: payload.publicationId, sessionPublicationId: context.session.publicationId,
            hasSelectedPlayer: context.session.selectedPlayer != nil
        )
    }
    private var planned: ProfileIdentityAction {
        PlayerProfileTiles.plannedIdentity(isSelected: selected, hasSelectedPlayer: context.session.selectedPlayer != nil)
    }

    override var firstRunPage: FirstRunPageKey? { statistics ? .statistics : nil }
    override var offersQuickLinks: Bool { true }
    override var copyText: String? { account == nil ? nil : name }
    override var pageMenus: PageToolMenuState {
        var state = PageToolMenuState()
        guard !statistics, planned != .deselect, PlayerProfileTiles.showsIdentityPlaceholder(shown) else { return state }
        var commands = ProfilePageMenuCommands(identity: planned)
        if let identity {
            commands.performIdentity = { [weak self] in self?.perform(identity) }
        }
        state.profile = commands
        return state
    }
    override var toolbarActions: [AKToolbarAction] {
        guard !statistics, account != nil, planned != .deselect,
              PlayerProfileTiles.showsIdentityPlaceholder(shown) else { return super.toolbarActions }
        return super.toolbarActions + [AKToolbarAction(NSToolbarItem.Identifier("fst.player.identity"), title: planned.title, symbol: planned.systemImage, action: #selector(identityAction(_:)), isEnabled: identity != nil)]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        refreshAction = { [weak self] in self?.reload() }
        observation = AKObservation(track: { [weak self] in
            guard let self else { return }
            _ = self.context.session.selectedPlayer
            _ = self.context.session.publicationId
            _ = self.context.session.publicationRevision
        }, apply: { [weak self] in self?.sessionChanged() })
        settingsObservation = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: settings, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, case .available = self.phase else { return }
                self.render()
            }
        }
        load()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        let returning = suspended
        suspended = false
        sessionChanged()
        guard let account else { return }
        switch phase {
        case .loading where key == nil || task?.isCancelled == true: load()
        case .failed where key == nil: load()
        case .available:
            if key == nil { load(); return }
            if bands.isLoading, bandsTask == nil || bandsTask?.isCancelled == true { loadBands(account: account) }
            else if case .failed = bands, returning { loadBands(account: account) }
            for (instrument, phase) in histories {
                if case .loading = phase, historyTasks[instrument] == nil || historyTasks[instrument]?.isCancelled == true {
                    retryHistory(instrument, account: account)
                } else if case .failed = phase, returning {
                    retryHistory(instrument, account: account)
                }
            }
            for (instrument, phase) in ranks {
                if case .loading = phase, rankTasks[instrument] == nil || rankTasks[instrument]?.isCancelled == true {
                    retryRank(instrument, account: account)
                } else if case .failed = phase, returning {
                    retryRank(instrument, account: account)
                }
            }
        default: break
        }
    }

    override func publicationDidChange() { sessionChanged() }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        suspended = true
        if case .loading = phase { task?.cancel(); key = nil }
        bandsTask?.cancel()
        rankTasks.values.forEach { $0.cancel() }
        historyTasks.values.forEach { $0.cancel() }
    }

    private func sessionChanged() {
        let current = context.session.selectedPlayer
        let publication = context.session.publicationId
        let revision = context.session.publicationRevision
        let accountChanged = account?.lowercased() != observedAccount?.lowercased()
        let publicationChanged = (observedPublication != nil && publication != observedPublication) || revision != observedRevision
        guard current != observedSelection || publication != observedPublication || publicationChanged || accountChanged else { return }
        observedSelection = current
        observedPublication = publication
        observedRevision = revision
        observedAccount = account
        if accountChanged || publicationChanged {
            if accountChanged { resetReads() }
            key = nil
            if !suspended { if accountChanged { load() } else { reload() } }
            else if accountChanged { phase = .loading; render() }
        } else { render() }
    }

    private func resetReads() {
        generation += 1
        task?.cancel(); task = nil
        bandsTask?.cancel(); bandsTask = nil
        rankTasks.values.forEach { $0.cancel() }; rankTasks = [:]
        historyTasks.values.forEach { $0.cancel() }; historyTasks = [:]
        phase = .loading
        ranks = [:]; histories = [:]; songs = [:]
        bands = .loading
        actionError = nil
        charts = [:]
    }

    private func load() {
        guard !suspended else { return }
        guard let account else { resetReads(); key = nil; render(); return }
        let next = Key(account: account, revision: context.session.publicationRevision, retry: revision)
        guard key != next else { return }
        key = next
        task?.cancel(); bandsTask?.cancel()
        rankTasks.values.forEach { $0.cancel() }; rankTasks = [:]
        historyTasks.values.forEach { $0.cancel() }; historyTasks = [:]
        generation += 1
        phase = .loading
        ranks = [:]; histories = [:]; songs = [:]
        bands = .loading
        render()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            let requested = self.generation
            do {
                let loaded = try await PlayerProfileLoader.load(session: self.context.session, accountId: account, instruments: self.instruments)
                guard !Task.isCancelled, self.key == next, self.generation == requested, self.account?.lowercased() == account.lowercased() else { return }
                self.songs = loaded.songsById
                self.ranks = loaded.extras.ranks; self.histories = loaded.extras.histories
                self.phase = loaded.payload.map(PlayerProfilePhase.available) ?? .syncing
                self.render()
                if loaded.payload != nil { self.loadBands(account: account) }
            } catch is CancellationError { return }
            catch let error as URLError where error.code == .cancelled { return }
            catch {
                guard !Task.isCancelled, self.key == next, self.generation == requested, self.account?.lowercased() == account.lowercased() else { return }
                self.key = nil
                self.phase = .failed(ServiceIssue(error)); self.render()
            }
        }
    }

    private func reload() {
        revision += 1
        key = nil
        if suspended { return }
        load()
    }

    private func loadBands(account: String) {
        bandsTask?.cancel()
        let retrying = if case .failed = bands { true } else { false }
        bands = .loading
        if retrying { render() }
        let requested = generation
        bandsTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let value = try await self.context.session.playerBandsPreview(accountId: account)
                guard !Task.isCancelled, self.account?.lowercased() == account.lowercased(), self.generation == requested else { return }
                self.bands = .loaded(value)
            } catch is CancellationError { return }
            catch {
                guard !Task.isCancelled, self.account?.lowercased() == account.lowercased(), self.generation == requested else { return }
                self.bands = .failed(ServiceIssue(error))
            }
            self.render()
        }
    }

    private func render() {
        guard isViewLoaded else { return }
        title = statistics && account == nil ? "Statistics" : name
        scroll.setAccessibilityIdentifier(statistics ? "fst.statistics.screen" : "fst.player.screen")
        guard let account else {
            let choose = AKProfileUI.button("Choose Profile", identifier: "fst.statistics.choose-profile") { [weak self] in self?.context.navigator?.presentProfile() }
            set([empty("No Profile Selected", "Select a player to see their statistics.", identifier: "fst.statistics.empty"), choose], reset: true)
            return
        }
        switch shown {
        case .loading:
            set([loading("Loading Profile", identifier: "fst.player.loading")])
        case .syncing:
            let state = AKStateView(.empty("Scores Are Syncing", "\(name)'s public scores are still syncing. Try again shortly.")) { [weak self] in self?.reload() }
            state.setAccessibilityIdentifier("fst.player.syncing"); expose(state); set([state])
        case let .failed(issue):
            set([failure(issue, "Profile Unavailable", identifier: "fst.player.error") { [weak self] in self?.reload() }])
        case let .available(raw):
            let payload = raw.filteringInvalidScores(songsById: songs, leeway: invalidLeeway)
            synchronizeInstruments(payload, account: account)
            var views: [NSView] = []
            var anchors: [(QuickLinkSection, NSView)] = []
            if let notice = PlayerProfileIdentityNotice.notice(isSelected: selected, payloadPublicationId: raw.publicationId, sessionPublicationId: context.session.publicationId) {
                views.append(AKProfileUI.card(AKProfileUI.label(notice.message, identifier: notice.accessibilityIdentifier)))
            }
            if let actionError { views.append(AKProfileUI.card(AKProfileUI.label(actionError, identifier: "fst.player.action-error"))) }
            let overall = section("Global Statistics", views: [AKProfileUI.tiles(overall(payload), prefix: "fst.player.stat", scope: "overview", scale: textScale) { [weak self] in self?.open($0) }], identifier: "fst.player.overview")
            views.append(overall)
            anchors.append((QuickLinkSection(id: "global", title: "Global Statistics", icon: .system("chart.bar.fill")), overall))
            views.append(section("Instrument Statistics", subtitle: "A quick look at \(name)'s overall Festival statistics per instrument.", views: []))
            for instrument in instruments {
                let instrumentViews = instrumentSection(payload, instrument: instrument, account: account)
                views.append(instrumentViews.view)
                anchors.append((QuickLinkSection(id: "instrument:\(instrument.rawValue)", title: instrument.label, icon: .instrument(instrument)), instrumentViews.view))
                if let history = instrumentViews.history {
                    anchors.append((QuickLinkSection(id: "rank-history:\(instrument.rawValue)", title: "Rank History", icon: .system("chart.line.uptrend.xyaxis"), depth: 1, spokenTitle: "\(instrument.label) Rank History"), history))
                }
                if let percentiles = instrumentViews.percentiles {
                    anchors.append((QuickLinkSection(id: "percentiles:\(instrument.rawValue)", title: "Percentiles", icon: .system("chart.bar.xaxis"), depth: 1, spokenTitle: "\(instrument.label) Percentiles"), percentiles))
                }
            }
            let bandSection = bandsSection(account: account)
            views.append(bandSection)
            anchors.append((QuickLinkSection(id: "bands", title: "Bands", icon: .system("person.3.fill")), bandSection))
            set(views, sections: anchors)
            scroll.setAccessibilityIdentifier("fst.player.available")
        }
        pageToolsDidChange()
    }

    /// Starts newly visible played charts and cancels work that is no longer visible.
    /// - Parameters:
    ///   - payload: The validated profile currently rendered.
    ///   - account: The viewed account owning these reads.
    private func synchronizeInstruments(_ payload: PlayerProfilePayload, account: String) {
        let visible = Set(instruments)
        for instrument in Array(rankTasks.keys) where !visible.contains(instrument) {
            rankTasks.removeValue(forKey: instrument)?.cancel()
            if case .loading? = ranks[instrument] { ranks.removeValue(forKey: instrument) }
        }
        for instrument in Array(historyTasks.keys) where !visible.contains(instrument) {
            historyTasks.removeValue(forKey: instrument)?.cancel()
            if case .loading? = histories[instrument] { histories.removeValue(forKey: instrument) }
        }
        for instrument in instruments where payload.profile.instrumentStats(instrument).songsPlayed > 0 {
            if ranks[instrument] == nil {
                retryRank(instrument, account: account, render: false)
            }
            if histories[instrument] == nil {
                retryHistory(instrument, account: account, render: false)
            }
        }
    }

    private func link(_ link: PlayerStatLink?) -> PlayerStatLink? {
        PlayerProfileTiles.tileLink(link, hasNavigator: context.navigator != nil, isSelected: selected, hasIdentity: identity != nil)
    }

    private func overall(_ payload: PlayerProfilePayload) -> [StatTile] {
        PlayerProfileTiles.overall(payload.profile.overallStats(visibleInstruments: Set(instruments)), visible: Set(instruments), link: link)
    }

    private func instrumentSection(_ payload: PlayerProfilePayload, instrument: Instrument, account: String) -> (view: NSView, history: NSView?, percentiles: NSView?) {
        let stats = payload.profile.instrumentStats(instrument)
        var items: [NSView] = []
        var historyView: NSView?
        var percentileView: NSView?
        if stats.songsPlayed == 0 {
            items.append(AKProfileUI.card(AKProfileUI.label("No \(instrument.label) scores recorded yet.", identifier: "fst.player.instrument-empty.\(instrument.rawValue)")))
        } else {
            let phase = histories[instrument] ?? .loading
            switch phase {
            case .loading:
                items.append(loading("Loading \(instrument.label) Rank History", identifier: "fst.player.rank-history.\(instrument.rawValue).loading"))
            case let .failed(issue):
                items.append(failure(issue, "Rank History unavailable", identifier: "fst.player.rank-history.\(instrument.rawValue).error") { [weak self] in self?.retryHistory(instrument, account: account) })
            case let .loaded(points) where !points.isEmpty:
                let history = chart(account: account, instrument: instrument, points: points)
                let card = section("Rank History", subtitle: "Ranking progression over the past 30 days.", views: [history])
                historyView = card
                items.append(card)
            default:
                if case .loaded = phase { charts.removeValue(forKey: instrument) }
            }
            let rank = ranks[instrument] ?? .loading
            let tiles = PlayerProfileTiles.instrument(payload.profile, stats: stats, link: link)
                + PlayerProfileTiles.rank(rank, instrument: instrument, link: link)
            let grid = AKProfileUI.tiles(tiles, prefix: "fst.player.stat", scope: instrument.rawValue, scale: textScale) { [weak self] in self?.open($0) }
            grid.setAccessibilityIdentifier("fst.player.global-rank.\(instrument.rawValue).\(PlayerProfileTiles.rankPhaseIdentifier(rank))")
            items.append(grid)
            if case let .failed(message) = rank {
                items.append(failure(.other(message: message), "Global rank unavailable", identifier: "fst.player.global-rank.\(instrument.rawValue).error") { [weak self] in self?.retryRank(instrument, account: account) })
            }
            let buckets = payload.profile.percentileBuckets(instrument)
            if !buckets.isEmpty {
                let rows = PlayerPercentileTableRows.resolve(buckets: buckets, instrument: instrument, linkFilter: link)
                let views = rows.map { state -> NSView in
                    let id = "fst.player.percentile-row.\(instrument.rawValue).\(state.bucket.topPercent)"
                    let title = PlayerPercentileTableCard.label(state.bucket)
                    let value = "\(state.bucket.count.formatted()) \(state.bucket.count == 1 ? "song" : "songs")"
                    let text = NSMutableAttributedString(string: "\(title) · \(value)", attributes: [.font: AKProfileUI.font(.body, scale: textScale), .foregroundColor: NSColor.labelColor])
                    if state.bucket.topPercent <= 5 { text.addAttribute(.foregroundColor, value: NSColor.systemYellow, range: NSRange(location: 0, length: (title as NSString).length)) }
                    if let link = state.link {
                        let button = AKProfileUI.button("\(title) · \(value)", identifier: id, scale: textScale) { [weak self] in self?.open(link) }
                        button.attributedTitle = text
                        button.setAccessibilityLabel(title)
                        button.setAccessibilityValue(value)
                        button.setAccessibilityHelp("Shows these songs in Songs")
                        return button
                    }
                    let field = AKProfileUI.label("\(title) · \(value)", scale: textScale)
                    if state.bucket.topPercent <= 5 { field.attributedStringValue = text }
                    field.setAccessibilityElement(false)
                    field.cell?.setAccessibilityElement(false)
                    let row = NSView()
                    AKLayout.pin(field, in: row)
                    row.setAccessibilityElement(true)
                    row.setAccessibilityRole(.staticText)
                    row.setAccessibilityIdentifier(id)
                    row.setAccessibilityChildren([])
                    row.setAccessibilityLabel(title)
                    row.setAccessibilityValue(value)
                    return row
                }
                let chart = AKProfilePercentileChart(buckets: buckets, instrument: instrument, textScale: textScale)
                let percentiles = section("\(instrument.label) Percentiles", views: [chart] + views, identifier: "fst.player.percentiles.\(instrument.rawValue)")
                percentileView = percentiles
                items.append(percentiles)
            }
        }
        let view = section(instrument.label, views: items, identifier: "fst.player.instrument.\(instrument.rawValue)")
        if let stack = view as? NSStackView, let heading = stack.arrangedSubviews.first as? NSTextField {
            detach(heading)
            let icon = NSImageView()
            icon.image = InstrumentIcon.menuPlatformImage(for: instrument, keyboard: false, side: 48)
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.setAccessibilityIdentifier("fst.player.instrument.\(instrument.rawValue).icon")
            icon.setAccessibilityRole(.unknown)
            icon.setAccessibilityElement(false)
            icon.setAccessibilityChildren([])
            icon.cell?.setAccessibilityElement(false)
            icon.widthAnchor.constraint(equalToConstant: 48).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 48).isActive = true
            let header = NSStackView(views: [icon, heading])
            header.orientation = .horizontal
            header.alignment = .centerY
            header.spacing = 8
            header.translatesAutoresizingMaskIntoConstraints = false
            header.setAccessibilityRole(.unknown)
            header.setAccessibilityElement(false)
            header.setAccessibilityChildren([heading])
            header.setAccessibilityChildrenInNavigationOrder([heading])
            stack.insertArrangedSubview(header, at: 0)
            header.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            stack.setAccessibilityChildren([header] + items)
            stack.setAccessibilityChildrenInNavigationOrder([header] + items)
        }
        return (view, historyView, percentileView)
    }

    /// Removes constraints installed by the old parent before moving a retained view.
    /// - Parameter view: The view that will be placed in a new section.
    private func detach(_ view: NSView) {
        if let parent = view.superview {
            for constraint in parent.constraints where
                (constraint.firstItem as? NSView) === view || (constraint.secondItem as? NSView) === view {
                constraint.isActive = false
                parent.removeConstraint(constraint)
            }
            if let stack = parent as? NSStackView { stack.removeArrangedSubview(view) }
        }
        view.removeFromSuperview()
    }

    /// Retains a mounted chart's paging state only for the same account, instrument and data.
    /// - Parameters:
    ///   - account: The viewed account.
    ///   - instrument: The instrument that owns the chart.
    ///   - points: The ranked, chronological snapshots.
    /// - Returns: The retained chart, or a new chart for changed data.
    private func chart(account: String, instrument: Instrument, points: [PlayerRankHistorySnapshot]) -> AKProfileHistory {
        let identity = ChartIdentity(account: account.lowercased(), instrument: instrument, points: points)
        if let stored = charts[instrument], stored.identity == identity {
            detach(stored.view)
            return stored.view
        }
        let chart = AKProfileHistory(points: points.map { AKProfileHistory.Point(date: $0.snapshotDate, rank: $0.totalScoreRank, value: Double($0.totalScore ?? 0), total: $0.rankedAccountCount) }, identifier: "fst.player.rank-history.\(instrument.rawValue)", textScale: textScale)
        charts[instrument] = (identity, chart)
        return chart
    }

    private func retryHistory(_ instrument: Instrument, account: String, render: Bool = true) {
        histories[instrument] = .loading
        if render { self.render() }
        historyTasks[instrument]?.cancel()
        let requested = generation
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let history = try await self.context.session.playerRankHistory(instrument: instrument, accountId: account)
                guard !Task.isCancelled, self.account?.lowercased() == account.lowercased(), self.generation == requested else { return }
                self.histories[instrument] = .loaded(history.rankedChronological)
            } catch is CancellationError { return }
            catch { guard !Task.isCancelled, self.account?.lowercased() == account.lowercased(), self.generation == requested else { return }; self.histories[instrument] = .failed(ServiceIssue(error)) }
            self.render()
        }
        historyTasks[instrument] = task
    }

    private func retryRank(_ instrument: Instrument, account: String, render: Bool = true) {
        ranks[instrument] = .loading
        if render { self.render() }
        rankTasks[instrument]?.cancel()
        let requested = generation
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let payload = try await self.context.session.playerInstrumentRanking(instrument: instrument, accountId: account)
                guard !Task.isCancelled, self.account?.lowercased() == account.lowercased(), self.generation == requested else { return }
                self.ranks[instrument] = ProfileExtrasLoader.rankPhase(.success(payload))
            } catch is CancellationError { return }
            catch { guard !Task.isCancelled, self.account?.lowercased() == account.lowercased(), self.generation == requested else { return }; self.ranks[instrument] = .failed(error.localizedDescription) }
            self.render()
        }
        rankTasks[instrument] = task
    }

    private func bandsSection(account: String) -> NSView {
        let open = AKProfileUI.button(ViewAllCta.viewAll, identifier: "fst.player.bands-link") { [weak self] in
            self?.context.navigator?.push(.playerBands(accountId: account, displayName: self?.routeName ?? self?.name))
        }
        var items: [NSView] = [open]
        switch bands {
        case .loading: items.append(loading("Loading bands", identifier: "fst.player.bands.loading"))
        case let .failed(issue):
            items.append(failure(issue, "Bands unavailable", identifier: "fst.player.bands.error") { [weak self] in self?.loadBands(account: account) })
        case let .loaded(preview):
            let grid = AKProfileTileGrid(.bandGroups, scale: textScale)
            var sections: [NSView] = []
            for group in preview.groups {
                var rows: [NSView] = []
                if group.entries.isEmpty {
                    rows.append(AKProfileUI.emptyBand(group.group, scale: textScale))
                } else {
                    rows = group.entries.map { entry in
                        AKProfileUI.bandPreviewRow(entry, scale: textScale) { [weak self] in
                            self?.context.navigator?.push(AKProfileUI.band(entry))
                        }
                    }
                }
                var action: AKViewAllButton?
                if group.hasMore {
                    let title = PlayerBandsPreviewSection.viewAllTitle(group)
                    action = AKViewAllButton(title, identifier: "fst.player.bands.view-all.\(group.group.rawValue)",
                                             name: PurpleActionName.spoken(title, card: group.group.label), textScale: textScale) { [weak self] in
                        self?.context.navigator?.push(.playerBands(accountId: account, displayName: self?.routeName ?? self?.name, group: group.group))
                    }
                }
                let card = AKCardView.grouped(rows, action: action)
                card.setAccessibilityIdentifier("fst.player.bands.card.\(group.group.rawValue)")
                sections.append(section(group.group.label, views: [card], identifier: "fst.player.bands.group.\(group.group.rawValue)"))
            }
            grid.install(sections)
            items.append(grid)
        }
        let bands = section("\(name)'s Bands", views: items, identifier: "fst.player.bands")
        if let stack = bands as? NSStackView {
            stack.setAccessibilityChildren(stack.arrangedSubviews)
        }
        return bands
    }

    private func open(_ link: PlayerStatLink) {
        switch PlayerProfileTiles.decision(for: link, isSelected: selected, identity: identity) {
        case .navigate: follow(link)
        case .selectThenNavigate: if select() { follow(link) }
        case .confirmSwitch: confirm(switching: true, link: link)
        case .ignore: break
        }
    }

    private func follow(_ link: PlayerStatLink) {
        let navigator = PlayerStatNavigator(push: { [weak self] in self?.context.navigator?.push($0) }, showSongs: { [weak self] preset in
            guard let self else { return }
            let preferences = PagePreferenceStore(defaults: self.settings)
            let saved = SongsPresetStore.apply(preset, visibleInstruments: self.context.visibleInstruments,
                                               instrument: preferences.value(PagePreferences.songsInstrument), defaults: self.settings)
            var info: [AnyHashable: Any] = [:]
            if let instrument = saved.instrument { info["instrument"] = instrument.rawValue }
            self.context.navigator?.select(.songs)
            NotificationCenter.default.post(name: .akSongsPresetApplied, object: self.context.session, userInfo: info)
        })
        navigator.follow(link, session: context.session)
    }

    @objc private func identityAction(_ sender: Any?) { if let identity { perform(identity) } }

    private func perform(_ action: ProfileIdentityAction) {
        switch action {
        case .select: select()
        case .switchTo: confirm(switching: true)
        case .deselect: confirm(switching: false)
        }
    }

    @discardableResult
    private func select() -> Bool {
        guard case let .available(payload) = shown else { return false }
        do {
            try context.session.selectPlayer(PlayerSearchResult(accountId: payload.profile.accountId, displayName: name), from: payload)
            actionError = nil
            render()
            return true
        } catch { actionError = error.localizedDescription; render(); return false }
    }

    private func confirm(switching: Bool, link: PlayerStatLink? = nil) {
        let alert = NSAlert()
        alert.messageText = switching ? "Switch selected profile?" : "Deselect profile?"
        alert.informativeText = switching ? "Scores and profile-dependent pages will update to \(name)." : "Scores and profile-only content will be hidden; app Settings stay saved."
        alert.addButton(withTitle: switching ? "Switch Profile" : "Deselect Profile")
        alert.addButton(withTitle: "Cancel")
        guard let window = view.window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            if switching {
                if self.select(), let link { self.follow(link) }
            } else { self.context.session.deselectPlayer(); self.render() }
        }
    }
}

#endif
