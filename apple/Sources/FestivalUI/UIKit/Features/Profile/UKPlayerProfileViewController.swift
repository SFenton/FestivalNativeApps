#if os(iOS)
import FestivalCore
import FestivalDesign
import UIKit
// MARK: - Player profile

/// `/player/:accountId` and the Statistics hub: a player's profile, ported from
/// ``PlayerProfileContent`` and ``StatisticsScreen`` (the web renders both from `PlayerPage`).
///
/// Reads only pure, keyless GETs through ``PlayerProfileLoader``: the compact scores, then in
/// parallel each played visible instrument's rankings-board row and 30-day rank history. Never
/// the player-stats GET. Nothing but a spinner shows until those reads settle; then the page
/// fades in and its cards stagger, so ranks and charts never pop into a half-drawn page.
///
/// The Statistics hub is this same page pointed at the selected player (``statistics``): it
/// restarts when the selection changes, shows "No Profile Selected" without one, and carries
/// the shell's root chrome (bell and avatar) wherever it is shown.
///
/// The dual-source graphs carousel (iPhone Duo inner display, portrait) is shelved
/// (``DualSourcePolicy/isEnabled`` is false), so the graphs stay inline.
@MainActor
class UKPlayerProfileViewController: UKProfileScrollViewController, UKPageMenuProviding {
    // MARK: Types

    private struct LoadKey: Hashable {
        let accountId: String
        let retry: Int
    }

    private struct InstrumentViews {
        var container: UIView
        var stats: UKInstrumentStatsCardView?
        var percentiles: UKPlayerPercentileTableCardView?
        var history: UKPlayerRankHistoryCardView?
    }

    /// What the page's content depends on besides the profile read.
    private struct Signature: Equatable {
        var instruments: [Instrument]
        var filterInvalid: Bool
        var leeway: Double
    }

    private struct NoticeState: Equatable {
        var identityMessage: String?
        var identityId: String?
        var actionError: String?
        var isPresent: Bool { identityMessage != nil || actionError != nil }
    }

    // MARK: Inputs

    private let fixedAccountId: String?
    private let routeDisplayName: String?
    /// The Statistics hub: always the selected player, with the shell's root chrome.
    private let statistics: Bool

    // MARK: State

    private var phase = PlayerProfilePhase.loading
    private var retryRevision = 0
    private var loadedKey: LoadKey?
    private var loadTask: Task<Void, Never>?
    private var rankPreloads: [Instrument: InstrumentStatsCard.Phase] = [:]
    private var historyPreloads: [Instrument: PlayerRankHistoryCard.Phase] = [:]
    private var songsById: [String: Song] = [:]
    private var actionError: String?
    private var identityBarItem: UIBarButtonItem?
    private var overviewGrid: UKStatGridView?
    private var overviewSection: UIView?
    private var noticeSection: UKGroupSectionView?
    private var instrumentViews: [Instrument: InstrumentViews] = [:]
    private var bandsSection: UIView?
    private var renderedSignature: Signature?
    private var renderedNoticeState = NoticeState()
    private var renderedAccountId: String?
    private var settingsTask: Task<Void, Never>?
    private var syncObserver: UKSyncRefreshObserver?
    private var mountedAccountId: String?
    private lazy var sessionObserver = PlayerProfileSessionObserver { [weak self] in
        self?.sessionChanged($0)
    }

    // MARK: Init

    /// Creates the pushed profile page.
    ///
    /// - Parameters:
    ///   - context: The screen's context.
    ///   - accountId: Public Epic account ID of the viewed player.
    ///   - displayName: Display name known from the originating link, if any.
    convenience init(context: UKContext, accountId: String, displayName: String?) {
        self.init(context: context, accountId: accountId, displayName: displayName, statistics: false)
    }

    init(context: UKContext, accountId: String?, displayName: String?, statistics: Bool) {
        fixedAccountId = accountId
        routeDisplayName = displayName
        self.statistics = statistics
        super.init(context: context)
    }

    deinit {
        loadTask?.cancel()
        settingsTask?.cancel()
    }

    // MARK: Derived state

    /// The account shown: the route's, or the selected player's on Statistics.
    private var accountId: String? {
        statistics ? session.selectedPlayer?.accountId : fixedAccountId
    }

    private var isSelected: Bool { accountId != nil && session.selectedPlayer?.accountId == accountId }

    private var shownPhase: PlayerProfilePhase {
        guard let accountId else { return .loading }
        return phase.shown(for: accountId)
    }

    private var displayName: String {
        if case let .available(payload) = shownPhase, let name = payload.profile.displayName { return name }
        if statistics { return session.selectedPlayer?.displayName ?? accountId ?? "Statistics" }
        return routeDisplayName ?? accountId ?? "Player"
    }

    private var loadKey: LoadKey? {
        accountId.map { LoadKey(accountId: $0, retry: retryRevision) }
    }

    private static let instrumentToggles: [(Instrument, String)] = [
        (.lead, "fst.settings.showLead"), (.bass, "fst.settings.showBass"), (.drums, "fst.settings.showDrums"),
        (.vocals, "fst.settings.showVocals"), (.proLead, "fst.settings.showProLead"), (.proBass, "fst.settings.showProBass"),
        (.karaoke, "fst.settings.showKaraoke"), (.proCymbals, "fst.settings.showProCymbals"), (.proDrums, "fst.settings.showProDrums"),
    ]

    /// Settings-visible solo charts, in the Songs tab's order.
    private var visibleInstruments: [Instrument] {
        Self.instrumentToggles.compactMap { UKSettings.bool($0.1, default: true) ? $0.0 : nil }
    }

    private var signature: Signature {
        let leeway = UserDefaults.standard.object(forKey: "fst.settings.leeway") as? Double ?? 1.0
        return Signature(
            instruments: visibleInstruments,
            filterInvalid: UKSettings.bool("fst.settings.filterInvalidScores", default: false), leeway: leeway
        )
    }

    /// The Settings leeway rounded to 0.1 while Filter Invalid Scores is on, else nil.
    private var invalidScoreLeeway: Double? {
        let value = signature
        return value.filterInvalid ? (value.leeway * 10).rounded() / 10 : nil
    }

    private func effective(_ payload: PlayerProfilePayload) -> PlayerProfilePayload {
        payload.filteringInvalidScores(songsById: songsById, leeway: invalidScoreLeeway)
    }

    private var identity: ProfileIdentityAction? {
        guard case let .available(payload) = shownPhase else { return nil }
        return PlayerProfileTiles.identity(
            isSelected: isSelected, payloadPublicationId: payload.publicationId,
            sessionPublicationId: session.publicationId, hasSelectedPlayer: session.selectedPlayer != nil
        )
    }

    private var plannedIdentity: ProfileIdentityAction {
        PlayerProfileTiles.plannedIdentity(isSelected: isSelected, hasSelectedPlayer: session.selectedPlayer != nil)
    }

    private var hasNavigator: Bool { context.navigator != nil }

    // MARK: Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        installQuickLinks()
        render()
        syncObserver = UKSyncRefreshObserver(session: session, domains: [.publication, .selectedPlayerScores, .selectedBandScores, .songs, .offlineData], view: view) { [weak self] in
            guard let self, let key = self.loadKey, self.loadedKey == key else { return false }
            self.startLoad(key, background: true)
            return true
        }
        observations.observe { [weak self] in
            guard let self else { return }
            self.sessionObserver.receive(PlayerProfileSessionInput(
                fixedAccountId: self.fixedAccountId, statistics: self.statistics,
                selectedPlayer: self.session.selectedPlayer,
                publicationId: self.session.publicationId,
                sync: self.session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .songs, .offlineData])
            ))
        }
        settingsTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UKSettings.didChange) {
                self?.settingsChanged()
            }
        }
        loadIfNeeded()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if ukRoute != nil { ukInstallAccountItems() }
        syncObserver?.viewWillAppear()
        // Back from a pushed page keeps the shown ranks: the key is unchanged, so nothing reloads.
        loadIfNeeded()
    }

    override var usesShellBarItems: Bool { statistics || (ukRoute != nil && ukShell != nil) }

    override var ukPageTools: [UKPageTool] {
        var tools = super.ukPageTools
        if usesShellBarItems, let identityBarItem {
            tools.append(UKPageTool(
                order: PageToolOrder.primary,
                item: identityBarItem,
                verticalBarPlacement: .bottomRail,
                showsTitleInBottomRow: true
            ))
        }
        return tools
    }

    override var ukPinnedBarItems: [UIBarButtonItem] {
        usesShellBarItems ? [] : identityBarItem.map { [$0] } ?? []
    }

    func populatePageMenu(_ state: inout PageToolMenuState) {
        guard !statistics, !isSelected else { return }
        state.profile = ProfilePageMenuCommands(identity: plannedIdentity)
        if let identity {
            state.profile?.performIdentity = { [weak self] in self?.perform(identity) }
        }
    }

    // MARK: Observation

    /// Follows the session: a new selected player (Statistics), a new publication, or a change
    /// to which links and actions the page offers.
    ///
    /// - Parameter input: Immutable values captured inside the observation scope. Rendering,
    ///   bar composition and Quick Links run later, outside that scope.
    private func sessionChanged(_ input: PlayerProfileSessionInput) {
        let id = input.accountId
        guard isViewLoaded else { return }
        if statistics, id != renderedAccountId {
            // This tab root survives a profile switch: key its per-account state by the account.
            resetForAccountChange()
            return
        }
        let key = id.map {
            LoadKey(
                accountId: $0, retry: retryRevision
            )
        }
        if let key, loadedKey != key, loadedKey != nil || loadTask == nil {
            loadIfNeeded()
            return
        }
        refreshLinks()
    }

    private func settingsChanged() {
        guard isViewLoaded, case .available = shownPhase, let rendered = renderedSignature, rendered != signature else { return }
        renderAvailable(fadeIn: false)
    }

    private func resetForAccountChange() {
        loadTask?.cancel()
        loadedKey = nil
        phase = .loading
        actionError = nil
        rankPreloads = [:]
        historyPreloads = [:]
        mountedAccountId = nil
        overviewGrid = nil
        overviewSection = nil
        noticeSection = nil
        bandsSection = nil
        renderedNoticeState = NoticeState()
        instrumentViews = [:]
        resetProfileBody()
        render()
        loadIfNeeded()
    }

    // MARK: Load

    private func loadIfNeeded() {
        guard let key = loadKey, loadedKey != key else {
            if loadKey == nil { render() }
            return
        }
        if loadTask != nil, loadTaskKey == key { return }
        startLoad(key)
    }

    private var loadTaskKey: LoadKey?

    private func startLoad(_ key: LoadKey, background: Bool = false) {
        loadTask?.cancel()
        loadTaskKey = key
        renderedAccountId = key.accountId
        if !background {
            phase = .loading
            render()
        }
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.load(key, background: background)
            if !Task.isCancelled, self.loadFinished {
                self.loadedKey = key
                self.syncObserver?.flushIfNeeded()
            }
            if self.loadTaskKey == key { self.loadTaskKey = nil }
        }
    }

    private var loadFinished: Bool {
        switch phase {
        case .available, .syncing: true
        case .loading, .failed: false
        }
    }

    /// Read the public profile without selecting or persisting it, with the catalogue
    /// alongside, then every played visible instrument's ranking and rank history.
    private func load(_ key: LoadKey, background: Bool = false) async {
        do {
            let loaded = try await PlayerProfileLoader.load(
                session: session, accountId: key.accountId, instruments: visibleInstruments
            )
            guard !Task.isCancelled else { return }
            songsById = loaded.songsById
            guard let payload = loaded.payload else {
                if !background {
                    phase = .syncing
                    render()
                }
                return
            }
            rankPreloads = loaded.extras.ranks
            historyPreloads = loaded.extras.histories
            phase = .available(payload)
            render(fadeIn: !background)
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled else { return }
            if !background || !loadFinished {
                phase = .failed(ServiceIssue(error))
                render()
            }
        }
    }

    private func retry() {
        retryRevision += 1
        loadIfNeeded()
    }

    // MARK: Render

    private func render(fadeIn: Bool = false) {
        guard isViewLoaded else { return }
        updateTitle()
        scrollView.accessibilityIdentifier = nil
        guard accountId != nil else {
            showNoProfile()
            updateBar()
            return
        }
        switch shownPhase {
        case .loading:
            let loading = UKLoadingView(accessibilityLabel: "Loading Profile", placement: .fill)
            loading.hingeProvider = hingeProvider
            loading.accessibilityIdentifier = "fst.player.loading"
            showState(loading)
        case .syncing:
            let status = UKServiceStatusView(
                .other(message: "\(displayName)'s public scores are still syncing. Try again shortly."),
                title: "Scores Are Syncing"
            ) { [weak self] in self?.retry() }
            status.ukContain(identifier: "fst.player.syncing")
            showState(status)
        case let .failed(issue):
            let status = UKServiceStatusView(issue, title: "Profile Unavailable") { [weak self] in self?.retry() }
            status.ukContain(identifier: "fst.player.error")
            showState(status)
        case .available:
            renderAvailable(fadeIn: fadeIn)
        }
        updateBar()
    }

    private func updateTitle() {
        if statistics, accountId == nil {
            ukSetPageTitle("Statistics", role: .root)
        } else {
            ukSetPageTitle(displayName, role: .root)
        }
    }

    /// Statistics with nobody selected: the brief moment between a deselect and the tab bar
    /// hiding Statistics.
    private func showNoProfile() {
        var configuration = UIButton.Configuration.filled()
        configuration.title = "Choose Profile"
        let colors = UKAccentText.prominentColors(increasedContrast: UKAccessibility.systemIncreasedContrast(traitCollection))
        configuration.baseBackgroundColor = colors.fill
        configuration.baseForegroundColor = colors.label
        configuration.cornerStyle = .capsule
        let choose = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
            self?.context.navigator?.presentProfile()
        })
        choose.accessibilityIdentifier = "fst.statistics.choose-profile"
        choose.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        let empty = UKEmptyStateView(
            "No Profile Selected", systemImage: "chart.bar", subtitle: "Select a player to see their statistics.",
            identifier: "fst.statistics.empty", actions: [choose]
        )
        empty.hingeProvider = hingeProvider
        showState(empty)
    }

    // MARK: Available page

    private func renderAvailable(fadeIn: Bool) {
        guard let accountId, case let .available(raw) = shownPhase else { return }
        let offset = scrollView.contentOffset
        let payload = effective(raw)
        let notice = identityNotice(payload)
        let noticeState = NoticeState(
            identityMessage: notice?.message,
            identityId: notice?.accessibilityIdentifier,
            actionError: actionError
        )
        renderedSignature = signature
        let instruments = visibleInstruments
        let headers = (noticeState.isPresent ? ["notice"] : []) + ["overview", "instruments"]
        let cardIDs = instruments.map(\.rawValue)
        let instrumentModesMatch = instruments.allSatisfy { instrument in
            guard let views = instrumentViews[instrument] else { return false }
            let isEmpty = payload.profile.instrumentStats(instrument).songsPlayed == 0
            return isEmpty == (views.stats == nil)
        }
        if mountedAccountId == accountId, instrumentModesMatch,
           hasProfileBody(headers: headers, cards: cardIDs, footers: ["bands"]) {
            if noticeState.isPresent, noticeState != renderedNoticeState {
                _ = noticesCard(notice)
            }
            renderedNoticeState = noticeState
            overviewGrid?.setTiles(overallTiles(payload))
            for instrument in instruments {
                guard let views = instrumentViews[instrument] else { continue }
                let stats = payload.profile.instrumentStats(instrument)
                views.stats?.update(tiles: PlayerProfileTiles.instrument(payload.profile, stats: stats, link: tileLink))
                if let rank = rankPreloads[instrument] { views.stats?.update(rank: rank) }
                views.history?.update(historyPreloads[instrument])
                views.percentiles?.update(payload.profile.percentileBuckets(instrument))
            }
            refreshLinks()
            return
        }
        if mountedAccountId != accountId {
            instrumentViews = [:]
            overviewSection = nil
            overviewGrid = nil
            bandsSection = nil
            noticeSection = nil
        }
        renderedNoticeState = noticeState
        var sections: [UIView] = []
        var anchors: [(QuickLinkSection, UIView)] = []
        if noticeState.isPresent {
            sections.append(noticesCard(notice))
        } else {
            noticeSection = nil
        }
        let overview = overviewSection ?? overallSection(payload)
        overviewSection = overview
        overviewGrid?.setTiles(overallTiles(payload))
        sections.append(overview)
        anchors.append((QuickLinkSection(id: "global", title: "Global Statistics", icon: .system("chart.bar.fill")), overview))
        let header = UKSectionHeaderView(
            "Instrument Statistics",
            subtitle: "A quick look at \(displayName)'s overall Festival statistics per instrument.",
            usesSwiftUILeading: true, hingeProvider: hingeProvider
        )
        sections.append(UKProfileInset(header, horizontal: UKProfileMetrics.headerInset))
        let tiles = instruments.map { instrumentSection(payload, instrument: $0, accountId: accountId) }
        let histories = instruments.map { instrumentViews[$0]?.history }
        for instrument in instruments {
            guard let views = instrumentViews[instrument] else { continue }
            anchors.append((
                QuickLinkSection(id: "instrument:\(instrument.rawValue)", title: instrument.label, icon: .instrument(instrument)),
                views.container
            ))
            if let history = views.history, history.showsChart {
                anchors.append((
                    QuickLinkSection(
                        id: "rank-history:\(instrument.rawValue)", title: "Rank History",
                        icon: .system("chart.line.uptrend.xyaxis"), depth: 1, spokenTitle: "\(instrument.label) Rank History"
                    ), history
                ))
            }
            if let percentiles = views.percentiles, !percentiles.isHidden {
                anchors.append((
                    QuickLinkSection(
                        id: "percentiles:\(instrument.rawValue)", title: "Percentiles", icon: .system("chart.bar.xaxis"),
                        depth: 1, spokenTitle: "\(instrument.label) Percentiles"
                    ), percentiles
                ))
            }
        }
        // Web `PlayerContent` appends the bands after the instrument sections: inline, not behind a link.
        let bands = bandsSection ?? UKPlayerBandsPreviewSectionView(
            session: session, accountId: accountId, displayName: displayName, routeDisplayName: routeDisplayName,
            layoutProvider: { [weak self] in self?.layout ?? .standardPhone },
            navigate: { [weak self] route in self?.context.navigator?.push(route) }
        )
        bandsSection = bands
        anchors.append((QuickLinkSection(id: "bands", title: "Bands", icon: .system("person.3.fill")), bands))
        let grid = reconcileProfileBody(UKProfilePageBody(
            header: sections,
            cards: tiles,
            cardFits: { index, width, traits in
                histories[index]?.fitsColumn(width: width, traits: traits) ?? true
            },
            footer: [bands]
        ), headerIDs: headers, cardIDs: cardIDs, footerIDs: ["bands"],
            motion: .resolve(reason: fadeIn ? .initialLoad : .backgroundSync, hasLoadedContent: !fadeIn,
                reduceMotion: UKAccessibility.reduceMotion, stillBackground: DebugAnimationOverride.stillBackground,
                keepFades: DebugAnimationOverride.keepFades, fadeInEnabled: UKFadeIn.isEnabled))
        if fadeIn {
            for (index, section) in (sections + tiles + [bands]).enumerated() { UKFadeIn.fadeIn(section, staggerIndex: index) }
        }
        mountedAccountId = accountId
        scrollView.accessibilityIdentifier = "fst.player.available"
        setQuickLinks(anchors)
        for views in instrumentViews.values {
            views.history?.onChange = { [weak self, weak grid] in
                grid?.invalidateContentFit()
                self?.recollectQuickLinks()
            }
        }
        if !fadeIn { scrollView.contentOffset = offset }
    }

    /// The history cards show or hide as their reads settle: re-collect the Quick Links.
    private func recollectQuickLinks() {
        var anchors = quickLinkViews.filter { !$0.section.id.hasPrefix("rank-history:") }.map { ($0.section, $0.view) }
        for instrument in visibleInstruments {
            guard let history = instrumentViews[instrument]?.history, history.showsChart,
                  let index = anchors.firstIndex(where: { $0.0.id == "instrument:\(instrument.rawValue)" }) else { continue }
            anchors.insert((
                QuickLinkSection(
                    id: "rank-history:\(instrument.rawValue)", title: "Rank History",
                    icon: .system("chart.line.uptrend.xyaxis"), depth: 1, spokenTitle: "\(instrument.label) Rank History"
                ), history
            ), at: index + 1)
        }
        setQuickLinks(anchors)
    }

    // MARK: Sections

    /// Selection-pause notice and Select/Switch error, in one card shown only while either
    /// applies. The page title already names the player, so there is no avatar or name here.
    private func noticesCard(_ notice: PlayerProfileIdentityNotice?) -> UIView {
        let section = noticeSection ?? UKGroupSectionView(rows: .flush(separatorInset: 16))
        noticeSection = section
        var rows: [UIView] = []
        if let notice { rows.append(ukProfileNoticeRow(text: notice.message, identifier: notice.accessibilityIdentifier)) }
        if let actionError { rows.append(ukProfileNoticeRow(text: actionError, identifier: "fst.player.action-error")) }
        section.setRows(rows)
        return section
    }

    private func identityNotice(_ payload: PlayerProfilePayload) -> PlayerProfileIdentityNotice? {
        PlayerProfileIdentityNotice.notice(
            isSelected: isSelected, payloadPublicationId: payload.publicationId, sessionPublicationId: session.publicationId
        )
    }

    private func tileLink(_ link: PlayerStatLink?) -> PlayerStatLink? {
        PlayerProfileTiles.tileLink(link, hasNavigator: hasNavigator, isSelected: isSelected, hasIdentity: identity != nil)
    }

    private func overallTiles(_ payload: PlayerProfilePayload) -> [StatTile] {
        let visible = Set(visibleInstruments)
        let stats = payload.profile.overallStats(visibleInstruments: visible)
        return PlayerProfileTiles.overall(stats, visible: visible, link: tileLink)
    }

    private func overallSection(_ payload: PlayerProfilePayload) -> UIView {
        let grid = UKStatGridView(
            tiles: overallTiles(payload), scope: "overview", layoutProvider: { [weak self] in self?.layout ?? .standardPhone }
        )
        grid.onSelect = { [weak self] link in self?.open(link) }
        overviewGrid = grid
        let header = UKProfileInset(UKSectionHeaderView("Global Statistics"), horizontal: UKProfileMetrics.headerInset)
        let section = UKProfileSection([header, grid], spacing: 8)
        section.ukContain(identifier: "fst.player.overview")
        return section
    }

    /// One instrument's block: header, Rank History, stat cards and Percentiles (each its own
    /// card). The header sits above its card, never inside it.
    private func instrumentSection(_ payload: PlayerProfilePayload, instrument: Instrument, accountId: String) -> UIView {
        let stats = payload.profile.instrumentStats(instrument)
        if let existing = instrumentViews[instrument], (stats.songsPlayed == 0) == (existing.stats == nil) {
            existing.stats?.update(tiles: PlayerProfileTiles.instrument(payload.profile, stats: stats, link: tileLink))
            if let rank = rankPreloads[instrument] { existing.stats?.update(rank: rank) }
            existing.history?.update(historyPreloads[instrument])
            existing.percentiles?.update(payload.profile.percentileBuckets(instrument))
            return existing.container
        }
        if instrumentViews[instrument] != nil { forgetProfileCard(instrument.rawValue) }
        var views: [UIView] = [UKProfileInstrumentHeader(instrument)]
        var entry = InstrumentViews(container: UIView())
        if stats.songsPlayed == 0 {
            let section = UKGroupSectionView()
            section.setRows([UKGroupSectionView.contentNote(
                "No \(instrument.label) scores recorded yet.", identifier: "fst.player.instrument-empty.\(instrument.rawValue)"
            )])
            views.append(section)
        } else {
            let history = UKPlayerRankHistoryCardView(
                session: session, accountId: accountId, instrument: instrument, preloaded: historyPreloads[instrument]
            )
            let card = UKInstrumentStatsCardView(
                session: session, accountId: accountId, instrument: instrument,
                tiles: PlayerProfileTiles.instrument(payload.profile, stats: stats, link: tileLink),
                preloaded: rankPreloads[instrument], linkFilter: { [weak self] in self?.tileLink($0) },
                layoutProvider: { [weak self] in self?.layout ?? .standardPhone },
                onSelect: { [weak self] link in self?.open(link) }
            )
            let percentiles = UKPlayerPercentileTableCardView(
                buckets: payload.profile.percentileBuckets(instrument), instrument: instrument,
                linkFilter: { [weak self] in self?.tileLink($0) }, onSelect: { [weak self] link in self?.open(link) }
            )
            views += [history, card, percentiles]
            entry.history = history
            entry.stats = card
            entry.percentiles = percentiles
        }
        let section = UKProfileSection(views, spacing: 12)
        section.ukContain(identifier: "fst.player.instrument.\(instrument.rawValue)")
        entry.container = section
        instrumentViews[instrument] = entry
        return section
    }

    /// Re-evaluates which tiles link and the identity action (selection or publication changed).
    private func refreshLinks() {
        guard case let .available(raw) = shownPhase else {
            updateBar()
            return
        }
        let payload = effective(raw)
        let notice = identityNotice(payload)
        let noticeState = NoticeState(
            identityMessage: notice?.message,
            identityId: notice?.accessibilityIdentifier,
            actionError: actionError
        )
        let modesMatch = visibleInstruments.allSatisfy { instrument in
            guard let views = instrumentViews[instrument] else { return false }
            return (payload.profile.instrumentStats(instrument).songsPlayed == 0) == (views.stats == nil)
        }
        if noticeState.isPresent != renderedNoticeState.isPresent || !modesMatch {
            renderAvailable(fadeIn: false)
            updateBar()
            return
        }
        if noticeState.isPresent, noticeState != renderedNoticeState {
            _ = noticesCard(notice)
            renderedNoticeState = noticeState
        }
        overviewGrid?.setTiles(overallTiles(payload))
        for (instrument, views) in instrumentViews {
            let stats = payload.profile.instrumentStats(instrument)
            views.stats?.update(tiles: PlayerProfileTiles.instrument(payload.profile, stats: stats, link: tileLink))
            views.percentiles?.refreshLinks()
        }
        updateBar()
    }

    // MARK: Actions

    private func open(_ link: PlayerStatLink) {
        switch PlayerProfileTiles.decision(for: link, isSelected: isSelected, identity: identity) {
        case .navigate:
            navigate(link)
        case .selectThenNavigate:
            if select() { navigate(link) }
        case .confirmSwitch:
            confirmSwitch(then: link)
        case .ignore:
            break
        }
    }

    private func navigate(_ link: PlayerStatLink) {
        UKProfileLinks.follow(link, context: context)
    }

    private func perform(_ action: ProfileIdentityAction) {
        switch action {
        case .select: select()
        case .switchTo: confirmSwitch()
        case .deselect: confirmDeselect()
        }
    }

    /// Promote the current viewed, response-proven read to the selected profile.
    ///
    /// - Returns: Whether the player is now selected.
    @discardableResult
    private func select() -> Bool {
        guard case let .available(payload) = shownPhase else { return false }
        let result = PlayerSearchResult(accountId: payload.profile.accountId, displayName: displayName)
        do {
            try session.selectPlayer(result, from: payload)
            actionError = nil
            return true
        } catch {
            actionError = error.localizedDescription
            refreshLinks()
            return false
        }
    }

    /// Confirms a profile switch before optionally following a statistics link.
    ///
    /// - Parameter link: The link to open only if this confirmation selects the profile.
    private func confirmSwitch(then link: PlayerStatLink? = nil) {
        present(
            title: "Switch selected profile?", message: "Scores and profile-dependent pages will update to \(displayName).",
            confirm: "Switch Profile", anchorsToPhonePage: true,
            onConfirm: { [weak self] in
                guard let self else { return }
                if self.select(), let link { self.navigate(link) }
            }
        )
    }

    private func confirmDeselect() {
        present(
            title: "Deselect profile?", message: "Scores and profile-only content will be hidden; app Settings stay saved.",
            confirm: "Deselect Profile", onConfirm: { [weak self] in self?.session.deselectPlayer() }
        )
    }

    /// A destructive confirmation dialog (`.confirmationDialog` with a visible title).
    private func present(
        title: String, message: String, confirm: String, anchorsToPhonePage: Bool = false,
        onConfirm: @escaping () -> Void
    ) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: confirm, style: .destructive) { _ in onConfirm() })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let popover = alert.popoverPresentationController {
            let edge: UKSheet.ConfirmationEdge = .bottom
            if usesShellBarItems || layout.sectionChrome.isVerticalBar {
                if !UKSheet.anchorPhoneConfirmation(popover, to: view, layout: layout, edge: edge) {
                    popover.sourceView = view
                    popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
                    popover.permittedArrowDirections = []
                }
            } else if !anchorsToPhonePage || !UKSheet.anchorPhoneConfirmation(popover, to: view, layout: layout, edge: edge) {
                if let item = identityBarItem {
                    popover.sourceItem = item
                } else {
                    popover.sourceView = view
                    popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 0, height: 0)
                    popover.permittedArrowDirections = []
                }
            }
        }
        present(alert, animated: true)
    }

    // MARK: Bar

    /// Select / Switch as a prominent page tool (Deselect lives in the drawer), disabled
    /// while the read is in flight or paused; shell-hosted pages use the reusable row with
    /// its symbol and short title.
    private func updateBar() {
        identityBarItem = makeIdentityItem()
        pageToolsChanged()
    }

    private func makeIdentityItem() -> UIBarButtonItem? {
        guard !statistics else { return nil }
        let action: ProfileIdentityAction
        let enabled: Bool
        if let identity, identity != .deselect {
            action = identity
            enabled = true
        } else if PlayerProfileTiles.showsIdentityPlaceholder(shownPhase), plannedIdentity != .deselect {
            action = plannedIdentity
            enabled = false
        } else {
            return nil
        }
        if usesShellBarItems {
            if layout.sectionChrome.isVerticalBar {
                guard enabled else { return nil }
            }
            let item = UIBarButtonItem(title: action.shortTitle, image: UIImage(systemName: action.systemImage), primaryAction: UIAction(title: action.shortTitle) { [weak self] _ in
                self?.perform(action)
            })
            item.accessibilityLabel = action.title
            item.accessibilityIdentifier = layout.sectionChrome.isVerticalBar
                ? action.railAccessibilityIdentifier
                : enabled ? action.accessibilityIdentifier : action.accessibilityIdentifier + ".pending"
            item.isEnabled = enabled
            item.tintColor = action.isDestructive ? BrandUIColors.statusRed : UKAccentText.prominentFill
            if #available(iOS 26.0, *) { item.style = .prominent }
            return item
        }
        if layout.sectionChrome.isVerticalBar { guard enabled else { return nil } }
        return ProfileIdentityItemFactory.make(
            action: action,
            enabled: enabled,
            chrome: layout.sectionChrome
        ) { [weak self] in
            self?.perform(action)
        }
    }
}

// MARK: - Statistics

/// `/statistics`: the selected player's own profile statistics hub (``StatisticsScreen``).
/// The web renders this route by pointing `PlayerPage` at the tracked account; this page is
/// ``UKPlayerProfileViewController`` always in its selected state, carrying the shell's bell
/// and avatar.
@MainActor
final class UKStatisticsViewController: UKPlayerProfileViewController {
    /// Creates the page.
    ///
    /// - Parameter context: The screen's context.
    init(context: UKContext) {
        super.init(context: context, accountId: nil, displayName: nil, statistics: true)
    }
}
#endif
