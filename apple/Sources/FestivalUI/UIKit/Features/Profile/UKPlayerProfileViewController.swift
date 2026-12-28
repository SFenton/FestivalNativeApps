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
        var syncingMessage: String?
        var freshnessMessage: String?
        var freshnessSymbol: String?
        var isPresent: Bool { identityMessage != nil || actionError != nil || syncingMessage != nil }
        var hasFreshness: Bool { freshnessMessage != nil }
    }

    private struct PendingSummaryUpgrade {
        var accountId: String
        var payload: PlayerProfilePayload
        var songsById: [String: Song]
        var summaryNotice: OfflineSyncAvailability?
        var tier: OfflineProfileTier
        var committedRankingScopes: Set<String>
        var instruments: [Instrument]
        var rankPreloads: [Instrument: InstrumentStatsCard.Phase]
        var historyPreloads: [Instrument: PlayerRankHistoryCard.Phase]
        var selectedReadStamp: SelectedProfileReadStamp?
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
    private var summary: PlayerProfileSummary?
    private var summaryNotice: OfflineSyncAvailability?
    private var tier = OfflineProfileTier.unknown
    private var actionError: String?
    private var identityBarItem: UIBarButtonItem?
    private var overviewGrid: UKStatGridView?
    private var overviewSection: UIView?
    private var noticeSection: UKGroupSectionView?
    private var freshnessHost: UIView?
    private var instrumentViews: [Instrument: InstrumentViews] = [:]
    private var bandsSection: UIView?
    private var renderedSignature: Signature?
    private var renderedNoticeState = NoticeState()
    private var renderedAccountId: String?
    private var settingsTask: Task<Void, Never>?
    private var syncObserver: UKSyncRefreshObserver?
    private var lastDataToken: SyncRefreshToken?
    private var lastOfflineToken: SyncRefreshToken?
    private static let dataSyncDomains: [SyncRefreshDomain] = [
        .publication, .selectedPlayerScores, .selectedBandScores, .songs,
    ]
    private static let syncDomains: [SyncRefreshDomain] = dataSyncDomains + [.offlineData]
    private var mountedAccountId: String?
    private var summaryMounted = false
    private var summaryHost = UKProfileHost()
    private var summaryStack: UIStackView?
    private var summaryNoticeView: UIView?
    private var renderedSummaryNotice: OfflineSyncAvailability?
    private var summarySyncingNoticeView: UIView?
    private var renderedSummarySyncingMessage: String?
    private var summaryNoteView: UIView?
    private var summaryGrids: [Instrument: (card: UKGroupSectionView, grid: UKStatGridView)] = [:]
    private var pendingSummaryUpgrade: PendingSummaryUpgrade?
    /// True after a newer background read returned HTTP 202 while retaining earlier coherent content;
    /// pauses profile selection until a subsequent validated full payload arrives.
    private var selectionPausedBySyncing = false
    private var isUserInteracting = false
    private var reflowSettleToken: NSObjectProtocol?
    private var lastVerticalBarChrome: Bool?
    private var committedRankingScopes: Set<String> = []
    private var coverageInstruments: [Instrument] = []
    private var coverageTask: Task<Void, Never>?
    internal private(set) var loadCompletionCountForTesting = 0
    internal var pendingConfirmationActionForTesting: (() -> Void)?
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
        coverageTask?.cancel()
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

    /// True whenever the shared selected-player state is currently paused by HTTP 202
    /// syncing (including across subsequent `.loading`/`.failed` refresh retries, or an
    /// uncommitted pending 202 read for the unresolved publication).
    private var isSelectedSessionSyncingPaused: Bool {
        guard isSelected, let accountId else { return false }
        return session.playerLoadState == .syncing
            || session.selectedPlayerSyncingPaused
            || session.isSelectedPlayerPendingSyncing(accountId: accountId)
    }

    /// True when the currently mounted profile is a stale snapshot or a retained profile behind
    /// an unresolved or mismatched publication that should refresh in place once connectivity returns.
    private var isShowingStaleLocalProfile: Bool {
        if case let .available(payload) = shownPhase {
            let mismatch = session.publicationId.map { live in
                payload.observedPublicationId > 0 && payload.observedPublicationId != live
            } ?? false
            return payload.isStale
                || session.unresolvedPublicationId != nil
                || mismatch
        }
        return false
    }

    /// True whenever profile actions/links must be paused because the profile's scores are
    /// syncing: either this page's own background read returned HTTP 202 while retaining
    /// earlier coherent content, or this page is showing the selected player whose shared
    /// session state is paused by HTTP 202 syncing.
    private var isSyncingPaused: Bool {
        selectionPausedBySyncing || isSelectedSessionSyncingPaused
    }

    /// Validated live full profile payload eligible for profile selection. Uses a deferred
    /// validated upgrade when visual promotion is waiting for scroll settle, and never
    /// returns a locally sourced score pack, synthetic offline summary placeholder, or
    /// previously mounted payload after a newer HTTP 202 syncing response.
    private var selectionPayload: PlayerProfilePayload? {
        guard !isSyncingPaused else { return nil }
        if let pending = pendingSummaryUpgrade,
           pending.accountId == accountId,
           session.dataRouter.connectivity == .online,
           pending.payload.isSelectionEligible,
           pending.selectedReadStamp.map({ !session.isSelectedPlayerReadSuperseded($0) }) ?? true {
            return pending.payload
        }
        if case let .available(payload) = shownPhase, payload.isSelectionEligible {
            return payload
        }
        return nil
    }

    private var identity: ProfileIdentityAction? {
        guard case .available = shownPhase else { return nil }
        if isSelected { return .deselect }
        guard let payload = selectionPayload else { return nil }
        return PlayerProfileTiles.identity(
            isSelected: false, payloadPublicationId: payload.publicationId,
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
        reflowSettleToken = scrollView.ukScrollReflowOnSettle { [weak self] in
            self?.flushPendingSummaryUpgrade()
        }
        render()
        lastDataToken = session.syncToken(for: Self.dataSyncDomains)
        lastOfflineToken = session.syncToken(for: [.offlineData])
        syncObserver = UKSyncRefreshObserver(session: session, domains: Self.syncDomains, view: view) { [weak self] in
            guard let self, let key = self.loadKey else { return false }
            if self.loadTaskKey != nil { return false }
            let data = self.session.syncToken(for: Self.dataSyncDomains)
            let offline = self.session.syncToken(for: [.offlineData])
            let dataChanged = self.lastDataToken != data
            let offlineChanged = self.lastOfflineToken != offline
            guard dataChanged || offlineChanged else { return false }
            if case let .failed(issue) = self.shownPhase,
               issue == .offline || issue.isOfflineUnavailable {
                self.lastDataToken = data
                self.lastOfflineToken = offline
                self.startLoad(key, background: true)
                return true
            }
            if case .syncing = self.shownPhase {
                self.lastDataToken = data
                self.lastOfflineToken = offline
                self.startLoad(key, background: true)
                return true
            }
            guard self.loadedKey == key else { return false }
            if !dataChanged, offlineChanged {
                guard case .available = self.shownPhase else { return false }
                self.lastDataToken = data
                self.lastOfflineToken = offline
                self.refreshLinks()
                let shouldRefreshStaleLocal = self.isShowingStaleLocalProfile && self.session.dataRouter.connectivity != .offline
                if self.summary != nil || self.isSyncingPaused || shouldRefreshStaleLocal {
                    self.startLoad(key, background: true)
                }
                return true
            }
            self.lastDataToken = data
            self.lastOfflineToken = offline
            self.startLoad(key, background: true)
            return true
        }
        observations.observe { [weak self] in
            guard let self else { return }
            let observedAccountId = self.statistics ? self.session.selectedPlayer?.accountId : self.fixedAccountId
            let pendingSyncing = observedAccountId.map { self.session.isSelectedPlayerPendingSyncing(accountId: $0) } ?? false
            self.sessionObserver.receive(PlayerProfileSessionInput(
                fixedAccountId: self.fixedAccountId, statistics: self.statistics,
                selectedPlayer: self.session.selectedPlayer,
                publicationId: self.session.publicationId,
                sync: self.session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .songs, .offlineData]),
                playerLoadState: self.session.playerLoadState,
                selectedPlayerSyncingPaused: self.session.selectedPlayerSyncingPaused,
                isSelectedPlayerPendingSyncing: pendingSyncing,
                unresolvedPublicationId: self.session.unresolvedPublicationId
            ))
        }
        observations.observe { [weak self] in
            guard let self else { return }
            _ = self.context.shell?.layout
            let vertical = self.layout.sectionChrome.isVerticalBar
            guard self.lastVerticalBarChrome != vertical else { return }
            self.lastVerticalBarChrome = vertical
            if self.isViewLoaded { self.updateBar() }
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
        let instrumentsChanged = rendered.instruments != signature.instruments
        if let summary {
            renderSummary(summary)
        } else {
            renderAvailable(fadeIn: false)
        }
        if instrumentsChanged || coverageInstruments != visibleInstruments {
            refreshRankingCoverage()
        }
    }

    private func resetForAccountChange() {
        loadTask?.cancel()
        loadTaskKey = nil
        loadedKey = nil
        coverageTask?.cancel()
        committedRankingScopes = []
        coverageInstruments = []
        phase = .loading
        actionError = nil
        rankPreloads = [:]
        historyPreloads = [:]
        songsById = [:]
        summary = nil
        summaryNotice = nil
        tier = .unknown
        mountedAccountId = nil
        overviewGrid = nil
        overviewSection = nil
        noticeSection = nil
        bandsSection = nil
        renderedSignature = nil
        renderedNoticeState = NoticeState()
        instrumentViews = [:]
        summaryMounted = false
        summaryHost = UKProfileHost()
        summaryStack = nil
        summaryNoticeView = nil
        renderedSummaryNotice = nil
        summarySyncingNoticeView = nil
        renderedSummarySyncingMessage = nil
        summaryNoteView = nil
        summaryGrids = [:]
        pendingSummaryUpgrade = nil
        selectionPausedBySyncing = false
        pendingConfirmationActionForTesting = nil
        isUserInteracting = false
        resetProfileBody()
        render()
        loadIfNeeded()
    }

    // MARK: Scroll settle

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if pendingSummaryUpgrade != nil, !isUserInteracting {
            flushPendingSummaryUpgrade()
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        isUserInteracting = true
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            isUserInteracting = false
            flushPendingSummaryUpgrade()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        isUserInteracting = false
        flushPendingSummaryUpgrade()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        flushPendingSummaryUpgrade()
    }

    /// Adopts the newest deferred summary-to-full promotion once active scroll/reflow settles.
    private func flushPendingSummaryUpgrade() {
        guard let pending = pendingSummaryUpgrade else { return }
        guard summaryMounted, pending.accountId == accountId, session.dataRouter.connectivity == .online else {
            pendingSummaryUpgrade = nil
            return
        }
        if let stamp = pending.selectedReadStamp, session.isSelectedPlayerReadSuperseded(stamp) {
            pendingSummaryUpgrade = nil
            if isSelectedSessionSyncingPaused {
                selectionPausedBySyncing = true
            }
            refreshLinks(refreshCoverage: false)
            updateBar()
            return
        }
        let motion = UKInPlaceRefresh.motion(
            for: scrollView,
            isUserInteracting: isUserInteracting,
            reason: .backgroundSync,
            hasLoadedContent: true
        )
        if case .deferred = motion { return }
        pendingSummaryUpgrade = nil
        songsById = pending.songsById
        summary = nil
        summaryNotice = pending.summaryNotice
        tier = pending.tier
        rankPreloads = pending.rankPreloads
        historyPreloads = pending.historyPreloads
        phase = .available(pending.payload)
        adoptRankingCoverage(pending.committedRankingScopes, for: pending.instruments)
        render(fadeIn: false)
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
            pendingSummaryUpgrade = nil
            phase = .loading
            render()
        }
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let needsSupersededReload = await self.load(key, background: background)
            if self.loadTaskKey == key { self.loadTaskKey = nil }
            if !Task.isCancelled {
                self.loadCompletionCountForTesting += 1
                if self.loadFinished {
                    self.loadedKey = key
                } else if self.loadedKey == key {
                    self.loadedKey = nil
                }
                if needsSupersededReload {
                    self.startLoad(key, background: false)
                } else {
                    self.syncObserver?.flushIfNeeded()
                }
            }
        }
    }

    private var loadFinished: Bool {
        switch phase {
        case .available, .syncing: true
        case .loading, .failed: false
        }
    }

    private var hasCoherentContent: Bool {
        if case .available = phase { return true }
        return false
    }

    /// Read the public profile without selecting or persisting it, with the catalogue
    /// alongside, then every played visible instrument's ranking and rank history.
    /// Returns `true` when an initial load was superseded by a newer non-syncing selected-player
    /// read and needs an immediate follow-up reload.
    @discardableResult
    private func load(_ key: LoadKey, background: Bool = false) async -> Bool {
        do {
            let loadInstruments = visibleInstruments
            let loaded = try await PlayerProfileLoader.load(
                session: session, accountId: key.accountId, instruments: loadInstruments
            )
            guard !Task.isCancelled else { return false }
            let isSuperseded = loaded.supersededSelectedRead
                || loaded.selectedReadStamp.map { session.isSelectedPlayerReadSuperseded($0) } == true
            if !isSuperseded {
                acknowledgeSelfSelectedPlayerSync(revision: loaded.selfSyncedSelectedRevision)
            }
            if isSuperseded {
                if hasCoherentContent {
                    if isSelectedSessionSyncingPaused {
                        pendingSummaryUpgrade = nil
                        selectionPausedBySyncing = true
                    }
                    adoptRankingCoverage(loaded.committedRankingScopes, for: loadInstruments)
                    refreshLinks(refreshCoverage: false)
                    updateBar()
                    return false
                }
                if isSelectedSessionSyncingPaused {
                    pendingSummaryUpgrade = nil
                    selectionPausedBySyncing = false
                    songsById = loaded.songsById
                    summary = nil
                    summaryNotice = nil
                    adoptRankingCoverage(loaded.committedRankingScopes, for: loadInstruments)
                    phase = .syncing
                    render()
                    return false
                }
                if let stamp = loaded.selectedReadStamp,
                   stamp.isLocal,
                   session.isLocalReadSupersededOnlyByPendingAvailable(stamp),
                   let retained = loaded.payload {
                    pendingSummaryUpgrade = nil
                    selectionPausedBySyncing = false
                    songsById = loaded.songsById
                    summary = loaded.summary
                    summaryNotice = loaded.notice
                    tier = loaded.tier
                    rankPreloads = loaded.extras.ranks
                    historyPreloads = loaded.extras.histories
                    phase = .available(retained)
                    adoptRankingCoverage(loaded.committedRankingScopes, for: loadInstruments)
                    render(fadeIn: !background)
                    return false
                }
                if let stamp = loaded.selectedReadStamp,
                   stamp.isLocal,
                   session.dataRouter.connectivity == .offline,
                   stamp == session.currentSelectedProfileReadStamp(accountId: stamp.accountId, isLocal: true) {
                    pendingSummaryUpgrade = nil
                    selectionPausedBySyncing = false
                    songsById = [:]
                    summary = nil
                    summaryNotice = nil
                    tier = .unknown
                    committedRankingScopes = []
                    coverageInstruments = []
                    phase = .failed(.offline)
                    render()
                    return false
                }
                return true
            }
            if background, summaryMounted, loaded.summary == nil, let payload = loaded.payload {
                let motion = UKInPlaceRefresh.motion(
                    for: scrollView,
                    isUserInteracting: isUserInteracting,
                    reason: .backgroundSync,
                    hasLoadedContent: true
                )
                if case .deferred = motion {
                    // Pattern R5: defer structural promotion while actively scrolling/reflowing,
                    // keeping only the newest upgrade while applying link gating immediately.
                    selectionPausedBySyncing = false
                    pendingSummaryUpgrade = PendingSummaryUpgrade(
                        accountId: key.accountId,
                        payload: payload,
                        songsById: loaded.songsById,
                        summaryNotice: loaded.notice,
                        tier: loaded.tier,
                        committedRankingScopes: loaded.committedRankingScopes,
                        instruments: loadInstruments,
                        rankPreloads: loaded.extras.ranks,
                        historyPreloads: loaded.extras.histories,
                        selectedReadStamp: loaded.selectedReadStamp
                    )
                    adoptRankingCoverage(loaded.committedRankingScopes, for: loadInstruments)
                    refreshLinks(refreshCoverage: false)
                    updateBar()
                    return false
                }
            }
            guard let payload = loaded.payload else {
                if !background || !hasCoherentContent {
                    pendingSummaryUpgrade = nil
                    selectionPausedBySyncing = false
                    songsById = loaded.songsById
                    summary = loaded.summary
                    summaryNotice = loaded.notice
                    tier = loaded.tier
                    adoptRankingCoverage(loaded.committedRankingScopes, for: loadInstruments)
                    phase = .syncing
                    render()
                } else {
                    pendingSummaryUpgrade = nil
                    selectionPausedBySyncing = true
                    adoptRankingCoverage(loaded.committedRankingScopes, for: loadInstruments)
                    refreshLinks(refreshCoverage: false)
                    updateBar()
                }
                return false
            }
            pendingSummaryUpgrade = nil
            selectionPausedBySyncing = false
            songsById = loaded.songsById
            summary = loaded.summary
            summaryNotice = loaded.notice
            tier = loaded.tier
            rankPreloads = loaded.extras.ranks
            historyPreloads = loaded.extras.histories
            phase = .available(payload)
            adoptRankingCoverage(loaded.committedRankingScopes, for: loadInstruments)
            render(fadeIn: !background)
            return false
        } catch is CancellationError {
            return false
        } catch let error as URLError where error.code == .cancelled {
            return false
        } catch {
            guard !Task.isCancelled else { return false }
            if !background || !hasCoherentContent {
                pendingSummaryUpgrade = nil
                selectionPausedBySyncing = false
                songsById = [:]
                summary = nil
                summaryNotice = nil
                tier = .unknown
                committedRankingScopes = []
                coverageInstruments = []
                phase = .failed(ServiceIssue(error))
                render()
            } else if isSelectedSessionSyncingPaused {
                pendingSummaryUpgrade = nil
                selectionPausedBySyncing = true
                refreshLinks(refreshCoverage: false)
                updateBar()
            }
            return false
        }
    }

    private func retry() {
        session.dataRouter.retry()
        retryRevision += 1
        loadIfNeeded()
    }

    /// Re-checks a retained profile paused by HTTP 202 in place without tearing down the
    /// mounted content to a full-screen loading spinner.
    private func retryRetainedSyncing() {
        session.dataRouter.retry()
        guard let key = loadKey else { return }
        startLoad(key, background: true)
    }

    /// Advances `lastDataToken` and `syncObserver` when this controller's own live read was
    /// the sole cause of a `.selectedPlayerScores` revision bump, preventing a redundant
    /// self-reload while preserving any concurrent external sync revisions.
    private func acknowledgeSelfSelectedPlayerSync(revision: Int?) {
        guard let revision, revision == session.selectedPlayerScoresSyncRevision,
              let idx = Self.dataSyncDomains.firstIndex(of: .selectedPlayerScores) else { return }
        let currentData = session.syncToken(for: Self.dataSyncDomains)
        guard let previousData = lastDataToken,
              previousData.values.count == currentData.values.count,
              previousData.values[idx] == revision - 1 else { return }
        var expected = previousData.values
        expected[idx] = revision
        guard currentData.values == expected else { return }
        lastDataToken = currentData
        if lastOfflineToken == session.syncToken(for: [.offlineData]) {
            syncObserver?.markApplied(session.syncToken(for: Self.syncDomains))
        }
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
            setQuickLinks([])
            let loading = UKLoadingView(accessibilityLabel: "Loading Profile", placement: .fill)
            loading.hingeProvider = hingeProvider
            loading.accessibilityIdentifier = "fst.player.loading"
            showState(loading)
        case .syncing:
            setQuickLinks([])
            let status = UKServiceStatusView(
                .other(message: "\(displayName)'s public scores are still syncing. Try again shortly."),
                title: "Scores Are Syncing"
            ) { [weak self] in self?.retry() }
            status.ukContain(identifier: "fst.player.syncing")
            showState(status)
        case let .failed(issue):
            setQuickLinks([])
            let status = UKServiceStatusView(issue, title: "Profile Unavailable", retry: { [weak self] in self?.retry() }, navigator: context.navigator)
            status.ukContain(identifier: "fst.player.error")
            showState(status)
        case .available:
            if let summary {
                renderSummary(summary)
            } else {
                renderAvailable(fadeIn: fadeIn)
            }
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
        setQuickLinks([])
        showState(empty)
    }

    // MARK: Available page

    private func renderSummary(_ summary: PlayerProfileSummary) {
        renderedSignature = signature
        var rows: [UIView] = []
        if let summaryNotice, retainedSyncingMessage == nil {
            if renderedSummaryNotice != summaryNotice {
                summaryNoticeView?.removeFromSuperview()
                summaryNoticeView = nil
            }
            let view = summaryNoticeView ?? UKServiceStatusInlineView(.offlineUnavailable(.sync(summaryNotice)), scope: "player-summary", retry: {}, navigator: context.navigator)
            summaryNoticeView = view
            renderedSummaryNotice = summaryNotice
            rows.append(view)
        } else {
            summaryNoticeView?.removeFromSuperview()
            summaryNoticeView = nil
            renderedSummaryNotice = nil
        }
        if let syncingMessage = retainedSyncingMessage {
            if renderedSummarySyncingMessage != syncingMessage {
                summarySyncingNoticeView?.removeFromSuperview()
                summarySyncingNoticeView = nil
            }
            let view = summarySyncingNoticeView ?? makeSyncingNoticeView(message: syncingMessage)
            summarySyncingNoticeView = view
            renderedSummarySyncingMessage = syncingMessage
            rows.append(view)
        } else {
            summarySyncingNoticeView?.removeFromSuperview()
            summarySyncingNoticeView = nil
            renderedSummarySyncingMessage = nil
        }
        if signature.filterInvalid {
            let note = summaryNoteView ?? UKLabel("Only unfiltered global ranking statistics are available offline.", style: .footnote, color: BrandUIColors.textMuted)
            note.accessibilityIdentifier = "fst.player.offline-summary-note"
            note.isAccessibilityElement = true
            summaryNoteView = note
            rows.append(note)
        } else {
            summaryNoteView?.removeFromSuperview()
            summaryNoteView = nil
        }
        var retained = Set<Instrument>()
        var anchors: [(QuickLinkSection, UIView)] = []
        for instrument in visibleInstruments {
            guard summary.ranks[instrument] != nil else { continue }
            retained.insert(instrument)
            let tiles = PlayerProfileTiles.gate(PlayerProfileTiles.summary(summary, instrument: instrument, link: tileLink), using: linkState)
            let card: UKGroupSectionView
            if let existing = summaryGrids[instrument] {
                card = existing.card
                existing.grid.setTiles(tiles)
            } else {
                let grid = UKStatGridView(tiles: tiles, scope: instrument.rawValue, layoutProvider: { [weak self] in self?.layout ?? .standardPhone })
                grid.onSelect = { [weak self] link in self?.open(link) }
                card = UKGroupSectionView()
                card.ukContain(identifier: "fst.player.instrument.\(instrument.rawValue)")
                card.setRows([UKProfileInstrumentHeader(instrument), grid])
                summaryGrids[instrument] = (card, grid)
            }
            rows.append(card)
            anchors.append((
                QuickLinkSection(id: "instrument:\(instrument.rawValue)", title: instrument.label, icon: .instrument(instrument)),
                card
            ))
        }
        for (instrument, views) in summaryGrids where !retained.contains(instrument) {
            views.card.removeFromSuperview()
            summaryGrids.removeValue(forKey: instrument)
        }
        let stack = summaryStack ?? UIStackView()
        if summaryStack == nil {
            summaryStack = stack
            stack.axis = .vertical
            stack.spacing = 16
            summaryHost.ukPin(stack)
        }
        if stack.arrangedSubviews != rows {
            for view in stack.arrangedSubviews where !rows.contains(view) { stack.removeArrangedSubview(view); view.removeFromSuperview() }
            for (index, view) in rows.enumerated() where index >= stack.arrangedSubviews.count || stack.arrangedSubviews[index] !== view {
                stack.removeArrangedSubview(view)
                stack.insertArrangedSubview(view, at: index)
            }
        }
        if !summaryMounted {
            overviewGrid = nil
            overviewSection = nil
            noticeSection = nil
            freshnessHost = nil
            bandsSection = nil
            renderedNoticeState = NoticeState()
            instrumentViews = [:]
            let body = UKProfilePageBody(header: [summaryHost], cards: [], footer: [])
            _ = reconcileProfileBody(body, headerIDs: ["summary"], cardIDs: [], footerIDs: [], motion: .resolve(reason: .backgroundSync, hasLoadedContent: true, reduceMotion: UKAccessibility.reduceMotion, stillBackground: DebugAnimationOverride.stillBackground, keepFades: DebugAnimationOverride.keepFades, fadeInEnabled: UKFadeIn.isEnabled))
            summaryMounted = true
        }
        scrollView.accessibilityIdentifier = "fst.player.available"
        setQuickLinks(anchors)
    }

    private func renderAvailable(fadeIn: Bool) {
        guard let accountId, case let .available(raw) = shownPhase else { return }
        if let summary {
            renderSummary(summary)
            return
        }
        let offset = scrollView.contentOffset
        let payload = effective(raw)
        if summaryMounted {
            reconcileSummaryUpgrade(payload, fadeIn: fadeIn)
            return
        }
        let notice = identityNotice(payload)
        let freshness = retainedFreshnessDisclosure(payload)
        let noticeState = NoticeState(
            identityMessage: notice?.message,
            identityId: notice?.accessibilityIdentifier,
            actionError: actionError,
            syncingMessage: retainedSyncingMessage,
            freshnessMessage: freshness?.message,
            freshnessSymbol: freshness?.symbol
        )
        renderedSignature = signature
        let instruments = visibleInstruments
        let headers = (noticeState.isPresent ? ["notice"] : [])
            + (noticeState.hasFreshness ? ["freshness"] : [])
            + ["overview", "instruments"]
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
            if let freshness,
               noticeState.freshnessMessage != renderedNoticeState.freshnessMessage
                || noticeState.freshnessSymbol != renderedNoticeState.freshnessSymbol {
                _ = freshnessBanner(message: freshness.message, symbol: freshness.symbol)
            }
            renderedNoticeState = noticeState
            overviewGrid?.setTiles(overallTiles(payload))
            for instrument in instruments {
                guard let views = instrumentViews[instrument] else { continue }
                let stats = payload.profile.instrumentStats(instrument)
                let expectedPub = payload.observedPublicationId > 0 ? payload.observedPublicationId : payload.publicationId
                views.stats?.update(tiles: PlayerProfileTiles.instrument(payload.profile, stats: stats, link: tileLink),
                    expectedPublicationId: expectedPub,
                    linkState: { [weak self] in self?.linkState($0) ?? .none })
                if let rank = rankPreloads[instrument] { views.stats?.update(rank: rank) }
                views.history?.update(historyPreloads[instrument])
                views.percentiles?.update(payload.profile.percentileBuckets(instrument))
            }
            scrollView.accessibilityIdentifier = "fst.player.available"
            refreshLinks()
            return
        }
        if mountedAccountId != accountId {
            instrumentViews = [:]
            overviewSection = nil
            overviewGrid = nil
            bandsSection = nil
            noticeSection = nil
            freshnessHost = nil
        }
        renderedNoticeState = noticeState
        var sections: [UIView] = []
        var anchors: [(QuickLinkSection, UIView)] = []
        if noticeState.isPresent {
            sections.append(noticesCard(notice))
        } else {
            noticeSection = nil
        }
        if let freshness {
            sections.append(freshnessBanner(message: freshness.message, symbol: freshness.symbol))
        } else {
            freshnessHost = nil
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
            layoutProvider: { [weak self] in self?.layout ?? .standardPhone }, navigator: context.navigator,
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

    /// Adopts a full reconnect into the mounted summary without replaying entrances, losing
    /// the scrolled semantic anchor, or dropping VoiceOver focus from a focused summary tile.
    private func reconcileSummaryUpgrade(_ raw: PlayerProfilePayload, fadeIn: Bool) {
        guard let accountId else { return }
        view.layoutIfNeeded()
        scrollView.layoutIfNeeded()
        let preMinOffset = Double(-scrollView.adjustedContentInset.top)
        let wasAtTop = Double(scrollView.contentOffset.y) <= preMinOffset + 0.5
        let oldTargets = Self.collectSemanticTargets(in: summaryHost)
        let visibleBounds = scrollView.bounds
        let visibleIDs = oldTargets.ids.filter { id in
            guard let target = oldTargets.views[id] else { return false }
            return target.convert(target.bounds, to: scrollView).intersects(visibleBounds)
        }
        let capturedViewportY: [String: Double] = oldTargets.views.mapValues {
            Double($0.convert($0.bounds, to: scrollView).minY - scrollView.contentOffset.y)
        }
        let focusedID = Self.focusedSemanticIdentifier(in: scrollView)
        let focusedInstrument: Instrument? = {
            guard UKAccessibility.isVoiceOverRunning(),
                  let focused = UKAccessibility.focusedVoiceOverElement() as? UIView else { return nil }
            return visibleInstruments.first { instrument in
                summaryGrids[instrument].map { focused.isDescendant(of: $0.card) } ?? false
            }
        }()
        let preferredAnchor = focusedID.flatMap { oldTargets.views[$0] != nil ? $0 : nil } ?? visibleIDs.first

        summaryMounted = false
        summaryGrids.removeAll()
        summaryNoticeView = nil
        renderedSummaryNotice = nil
        summarySyncingNoticeView = nil
        renderedSummarySyncingMessage = nil
        summaryNoteView = nil
        summaryStack = nil

        let payload = effective(raw)
        let notice = identityNotice(payload)
        let freshness = retainedFreshnessDisclosure(payload)
        let noticeState = NoticeState(
            identityMessage: notice?.message,
            identityId: notice?.accessibilityIdentifier,
            actionError: actionError,
            syncingMessage: retainedSyncingMessage,
            freshnessMessage: freshness?.message,
            freshnessSymbol: freshness?.symbol
        )
        renderedNoticeState = noticeState
        let instruments = visibleInstruments
        let overview = overallSection(payload)
        overviewSection = overview
        let header = UKSectionHeaderView("Instrument Statistics",
            subtitle: "A quick look at \(displayName)'s overall Festival statistics per instrument.",
            usesSwiftUILeading: true, hingeProvider: hingeProvider)
        var headerViews: [UIView] = []
        var headerIDs: [String] = []
        if noticeState.isPresent {
            headerViews.append(noticesCard(notice))
            headerIDs.append("notice")
        } else {
            noticeSection = nil
        }
        if let freshness {
            headerViews.append(freshnessBanner(message: freshness.message, symbol: freshness.symbol))
            headerIDs.append("freshness")
        } else {
            freshnessHost = nil
        }
        headerViews += [overview, UKProfileInset(header, horizontal: UKProfileMetrics.headerInset)]
        headerIDs += ["overview", "instruments"]
        let tiles = instruments.map { instrumentSection(payload, instrument: $0, accountId: accountId) }
        let bands = UKPlayerBandsPreviewSectionView(session: session, accountId: accountId,
            displayName: displayName, routeDisplayName: routeDisplayName,
            layoutProvider: { [weak self] in self?.layout ?? .standardPhone }, navigator: context.navigator,
            navigate: { [weak self] route in self?.context.navigator?.push(route) })
        bandsSection = bands
        renderedSignature = signature
        let histories = instruments.map { instrumentViews[$0]?.history }
        let instantMotion = InPlaceRefreshMotion.resolve(
            reason: .backgroundSync,
            hasLoadedContent: true,
            reduceMotion: true,
            stillBackground: false,
            keepFades: false,
            fadeInEnabled: false
        )
        var grid: UKProfileColumnGrid!
        UIView.performWithoutAnimation {
            grid = reconcileProfileBody(UKProfilePageBody(
                header: headerViews, cards: tiles,
                cardFits: { index, width, traits in histories[index]?.fitsColumn(width: width, traits: traits) ?? true },
                footer: [bands]
            ), headerIDs: headerIDs, cardIDs: instruments.map(\.rawValue), footerIDs: ["bands"],
                motion: instantMotion)
            view.layoutIfNeeded()
            scrollView.layoutIfNeeded()
        }
        summaryHost = UKProfileHost()
        mountedAccountId = accountId
        scrollView.accessibilityIdentifier = "fst.player.available"
        setQuickLinks([(QuickLinkSection(id: "global", title: "Global Statistics", icon: .system("chart.bar.fill")), overview)] +
            instruments.compactMap { instrument in instrumentViews[instrument].map { (QuickLinkSection(id: "instrument:\(instrument.rawValue)", title: instrument.label, icon: .instrument(instrument)), $0.container) } } +
            [(QuickLinkSection(id: "bands", title: "Bands", icon: .system("person.3.fill")), bands)])
        for views in instrumentViews.values {
            views.history?.onChange = { [weak self, weak grid] in grid?.invalidateContentFit(); self?.recollectQuickLinks() }
        }
        recollectQuickLinks()

        let newTargets = Self.collectSemanticTargets(in: column)
        let plan = InPlaceDiffPlan(
            old: oldTargets.ids, new: newTargets.ids, visible: visibleIDs,
            anchor: preferredAnchor, reconfigured: []
        )
        if let anchorID = plan.survivingAnchor,
           let capturedY = capturedViewportY[anchorID],
           let targetView = newTargets.views[anchorID] {
            let currentY = Double(targetView.convert(targetView.bounds, to: scrollView).minY - scrollView.contentOffset.y)
            let postMinOffset = Double(-scrollView.adjustedContentInset.top)
            let postMaxOffset = max(
                postMinOffset,
                Double(scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
            )
            let targetOffset = plan.clampedTargetOffset(
                capturedViewportY: capturedY, currentViewportY: currentY,
                currentOffset: Double(scrollView.contentOffset.y),
                minOffset: postMinOffset, maxOffset: postMaxOffset, wasAtTop: wasAtTop
            )
            if abs(targetOffset - Double(scrollView.contentOffset.y)) > 0.5 {
                scrollView.contentOffset.y = CGFloat(targetOffset)
                scrollView.layoutIfNeeded()
            }
        }
        if UKAccessibility.isVoiceOverRunning(), let focusedID {
            let restoredFocus = newTargets.views[focusedID].flatMap(Self.firstAccessibleElement(in:))
                ?? focusedInstrument.flatMap { instrument in
                    newTargets.views["fst.player.stat.\(instrument.rawValue).global-rank"]
                        .flatMap(Self.firstAccessibleElement(in:))
                        ?? instrumentViews[instrument].flatMap {
                            Self.accessibleFallback(in: $0.container, preferredIdentifier: "fst.player.instrument-empty.\(instrument.rawValue)")
                        }
                }
                ?? UKInPlaceRefresh.nearestSibling(to: focusedID, old: oldTargets.ids, new: newTargets.ids)
                    .flatMap { newTargets.views[$0] }
                    .flatMap(Self.firstAccessibleElement(in:))
                ?? overviewSection.flatMap(Self.firstAccessibleElement(in:))
            if let restoredFocus, restoredFocus.isAccessibilityElement, restoredFocus.window != nil {
                UKAccessibility.post(.layoutChanged, argument: restoredFocus)
            }
        }
    }

    /// Collects semantic leaf stat tiles in reading order for viewport anchor and focus continuity.
    private static func collectSemanticTargets(in root: UIView) -> (ids: [String], views: [String: UIView]) {
        var ids: [String] = []
        var views: [String: UIView] = [:]
        func walk(_ node: UIView) {
            if let tile = node as? UKStatTileView,
               let id = tile.accessibilityIdentifier, !id.isEmpty,
               views[id] == nil {
                ids.append(id)
                views[id] = tile
            }
            for child in node.subviews { walk(child) }
        }
        walk(root)
        return (ids, views)
    }

    /// Returns a preferred accessible descendant inside `root`, falling back to the first
    /// mounted, visible accessibility element in reading order.
    private static func accessibleFallback(in root: UIView, preferredIdentifier: String) -> UIView? {
        if let preferred = findAccessibleDescendant(in: root, identifier: preferredIdentifier) {
            return preferred
        }
        return firstAccessibleElement(in: root)
    }

    private static func findAccessibleDescendant(in root: UIView, identifier: String) -> UIView? {
        guard !root.isHidden, root.alpha > 0.01, !root.accessibilityElementsHidden else { return nil }
        if root.accessibilityIdentifier == identifier, let element = firstAccessibleElement(in: root) {
            return element
        }
        for child in root.subviews {
            if let found = findAccessibleDescendant(in: child, identifier: identifier) { return found }
        }
        return nil
    }

    /// Returns the first mounted, visible accessibility element in reading order within `root`.
    private static func firstAccessibleElement(in root: UIView) -> UIView? {
        guard !root.isHidden, root.alpha > 0.01, !root.accessibilityElementsHidden else { return nil }
        if root.isAccessibilityElement { return root }
        for child in root.subviews {
            if let found = firstAccessibleElement(in: child) { return found }
        }
        return nil
    }

    /// Returns the nearest non-empty accessibility identifier for the currently focused VoiceOver element inside `root`.
    private static func focusedSemanticIdentifier(in root: UIView) -> String? {
        guard UKAccessibility.isVoiceOverRunning(),
              let focused = UKAccessibility.focusedVoiceOverElement() as? UIView,
              focused.isDescendant(of: root) else { return nil }
        var cursor: UIView? = focused
        while let current = cursor {
            if let id = current.accessibilityIdentifier, !id.isEmpty { return id }
            if current === root { break }
            cursor = current.superview
        }
        return nil
    }

    /// The history cards show or hide as their reads settle: re-collect the Quick Links.
    private func recollectQuickLinks() {
        guard summary == nil else { return }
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

    /// Selection-pause notice, retained-syncing notice with Retry, and Select/Switch error,
    /// in one card shown only while any applies. The page title already names the player,
    /// so there is no avatar or name here.
    private func noticesCard(_ notice: PlayerProfileIdentityNotice?) -> UIView {
        let section = noticeSection ?? UKGroupSectionView(rows: .flush(separatorInset: 16))
        noticeSection = section
        var rows: [UIView] = []
        if let syncingMessage = retainedSyncingMessage {
            rows.append(UKGroupSectionView.paddedRow(makeSyncingNoticeView(message: syncingMessage)))
        }
        if let notice { rows.append(ukProfileNoticeRow(text: notice.message, identifier: notice.accessibilityIdentifier)) }
        if let actionError { rows.append(ukProfileNoticeRow(text: actionError, identifier: "fst.player.action-error")) }
        section.setRows(rows)
        return section
    }

    /// Page-level freshness disclosure for stale, syncing-paused, or publication-mismatched
    /// retained profiles (both local and retained live), shown directly in the profile header
    /// (independent of whether any instrument rank card is mounted) whenever no online HTTP 202
    /// syncing banner is already explaining the pause.
    private func retainedFreshnessDisclosure(_ payload: PlayerProfilePayload) -> (message: String, symbol: String)? {
        guard retainedSyncingMessage == nil else { return nil }
        let offline = session.dataRouter.connectivity == .offline
        let unresolved = session.unresolvedPublicationId != nil
        let mismatch = session.publicationId.map { live in
            payload.observedPublicationId > 0 && payload.observedPublicationId != live
        } ?? false
        if isSyncingPaused {
            let base = OfflineDisclosure.label(.scores, publicationId: payload.publicationId)
            return ("\(base) Updated scores are paused until syncing finishes.", offline ? "wifi.slash" : "arrow.triangle.2.circlepath")
        }
        guard payload.isStale || unresolved || mismatch else { return nil }
        let message = OfflineDisclosure.label(.scores, publicationId: payload.publicationId)
        let symbol = offline ? "wifi.slash" : "arrow.triangle.2.circlepath"
        return (message, symbol)
    }

    private func freshnessBanner(message: String, symbol: String) -> UIView {
        let host = freshnessHost ?? UIView()
        host.translatesAutoresizingMaskIntoConstraints = false
        freshnessHost = host
        host.subviews.forEach { $0.removeFromSuperview() }
        let banner = UKFreshnessDisclosureView(message: message, symbol: symbol)
        banner.accessibilityIdentifier = "fst.player.stale-disclosure"
        host.ukPin(banner)
        return host
    }

    private var retainedSyncingMessage: String? {
        guard isSyncingPaused, session.dataRouter.connectivity != .offline else { return nil }
        if isSelected {
            return "\(displayName)'s public scores are still syncing. Updated score filters are paused until syncing finishes."
        }
        return "\(displayName)'s public scores are still syncing. Profile selection is paused until updated scores arrive."
    }

    private func makeSyncingNoticeView(message: String) -> UKServiceStatusInlineView {
        let inline = UKServiceStatusInlineView(
            .other(message: message),
            scope: "player-syncing",
            showsRetryButton: true,
            fallbackTitle: "Scores Are Syncing",
            retry: { [weak self] in self?.retryRetainedSyncing() },
            action: .custom(
                title: "Retry",
                identifier: "fst.player.syncing-notice.retry",
                handler: { [weak self] in self?.retryRetainedSyncing() }
            ),
            message: message,
            systemImage: "arrow.triangle.2.circlepath",
            titleIdentifier: "fst.player.syncing-notice.title",
            messageIdentifier: "fst.player.syncing-notice.message"
        )
        inline.accessibilityIdentifier = "fst.player.syncing-notice"
        return inline
    }

    private func identityNotice(_ payload: PlayerProfilePayload) -> PlayerProfileIdentityNotice? {
        PlayerProfileIdentityNotice.notice(
            isSelected: isSelected, payloadPublicationId: payload.publicationId, sessionPublicationId: session.publicationId
        )
    }

    private func tileLink(_ link: PlayerStatLink?) -> PlayerStatLink? {
        if session.dataRouter.connectivity == .offline { return hasNavigator ? link : nil }
        if isSyncingPaused, let link, link.requiresSelection { return nil }
        return PlayerProfileTiles.tileLink(link, hasNavigator: hasNavigator, isSelected: isSelected, hasIdentity: identity != nil)
    }

    private func linkState(_ link: PlayerStatLink?) -> TileLinkState {
        ProfileLinkCapabilities.resolve(
            tier: tier,
            connectivity: session.dataRouter.connectivity,
            isRankingAvailable: { [committedRankingScopes] link in
                if case let .fullRankings(instrument, rankBy) = link {
                    return committedRankingScopes.contains("\(instrument.rawValue)|\(rankBy)")
                }
                return false
            }
        )(link)
    }

    private func overallTiles(_ payload: PlayerProfilePayload) -> [StatTile] {
        let visible = Set(visibleInstruments)
        let stats = payload.profile.overallStats(visibleInstruments: visible)
        return PlayerProfileTiles.gate(PlayerProfileTiles.overall(stats, visible: visible, link: tileLink), using: linkState)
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
        let expectedPub = payload.observedPublicationId > 0 ? payload.observedPublicationId : payload.publicationId
        if let existing = instrumentViews[instrument], (stats.songsPlayed == 0) == (existing.stats == nil) {
            existing.stats?.update(tiles: PlayerProfileTiles.instrument(payload.profile, stats: stats, link: tileLink),
                expectedPublicationId: expectedPub,
                linkState: { [weak self] in self?.linkState($0) ?? .none })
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
                session: session, accountId: accountId, instrument: instrument, preloaded: historyPreloads[instrument],
                navigator: context.navigator,
                layoutProvider: { [weak self] in self?.layout ?? .standardPhone }
            )
            let card = UKInstrumentStatsCardView(
                session: session, accountId: accountId, instrument: instrument,
                tiles: PlayerProfileTiles.instrument(payload.profile, stats: stats, link: tileLink),
                preloaded: rankPreloads[instrument], expectedPublicationId: expectedPub,
                linkFilter: { [weak self] in self?.tileLink($0) },
                layoutProvider: { [weak self] in self?.layout ?? .standardPhone },
                onSelect: { [weak self] link in self?.open(link) },
                linkState: { [weak self] in self?.linkState($0) ?? .none }
            )
            let percentiles = UKPlayerPercentileTableCardView(
                buckets: payload.profile.percentileBuckets(instrument), instrument: instrument,
                linkFilter: { [weak self] in self?.tileLink($0) }, onSelect: { [weak self] link in self?.open(link) },
                linkState: { [weak self] in self?.linkState($0) ?? .none }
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

    private func adoptRankingCoverage(_ scopes: Set<String>, for loadInstruments: [Instrument]) {
        if loadInstruments == visibleInstruments {
            coverageTask?.cancel()
            committedRankingScopes = scopes
            coverageInstruments = loadInstruments
            return
        }
        if coverageInstruments != visibleInstruments {
            committedRankingScopes = scopes
            coverageInstruments = loadInstruments
        }
        refreshRankingCoverage()
    }

    private func refreshRankingCoverage() {
        let instruments = visibleInstruments
        coverageTask?.cancel()
        coverageTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let updated = await self.session.dataRouter.committedPlayerRankingScopes(
                instruments: instruments, metrics: RankingMetric.enabled(experimentalRanks: true).map(\.rawValue)
            )
            guard !Task.isCancelled else { return }
            if self.visibleInstruments != instruments {
                self.refreshRankingCoverage()
                return
            }
            self.coverageInstruments = instruments
            guard updated != self.committedRankingScopes else { return }
            self.committedRankingScopes = updated
            self.refreshLinks(refreshCoverage: false)
        }
    }

    /// Re-evaluates which tiles link and the identity action (selection or publication changed).
    private func refreshLinks(refreshCoverage: Bool = true) {
        if session.dataRouter.connectivity != .online {
            pendingSummaryUpgrade = nil
        }
        if isSelectedSessionSyncingPaused {
            pendingSummaryUpgrade = nil
        }
        if refreshCoverage {
            refreshRankingCoverage()
        }
        if let summary {
            renderSummary(summary)
            updateBar()
            return
        }
        guard case let .available(raw) = shownPhase else {
            updateBar()
            return
        }
        let payload = effective(raw)
        let notice = identityNotice(payload)
        let freshness = retainedFreshnessDisclosure(payload)
        let noticeState = NoticeState(
            identityMessage: notice?.message,
            identityId: notice?.accessibilityIdentifier,
            actionError: actionError,
            syncingMessage: retainedSyncingMessage,
            freshnessMessage: freshness?.message,
            freshnessSymbol: freshness?.symbol
        )
        let modesMatch = visibleInstruments.allSatisfy { instrument in
            guard let views = instrumentViews[instrument] else { return false }
            return (payload.profile.instrumentStats(instrument).songsPlayed == 0) == (views.stats == nil)
        }
        if noticeState.isPresent != renderedNoticeState.isPresent
            || noticeState.hasFreshness != renderedNoticeState.hasFreshness
            || !modesMatch {
            renderAvailable(fadeIn: false)
            updateBar()
            return
        }
        if noticeState.isPresent, noticeState != renderedNoticeState {
            _ = noticesCard(notice)
        }
        if let freshness,
           noticeState.freshnessMessage != renderedNoticeState.freshnessMessage
            || noticeState.freshnessSymbol != renderedNoticeState.freshnessSymbol {
            _ = freshnessBanner(message: freshness.message, symbol: freshness.symbol)
        }
        renderedNoticeState = noticeState
        overviewGrid?.setTiles(overallTiles(payload))
        for (instrument, views) in instrumentViews {
            let stats = payload.profile.instrumentStats(instrument)
            views.stats?.update(tiles: PlayerProfileTiles.instrument(payload.profile, stats: stats, link: tileLink),
                linkState: { [weak self] in self?.linkState($0) ?? .none })
            views.percentiles?.refreshLinks()
        }
        updateBar()
    }

    // MARK: Actions

    private func open(_ link: PlayerStatLink) {
        if isSyncingPaused, link.requiresSelection { return }
        switch PlayerProfileTiles.decision(for: linkState(link), isSelected: isSelected, identity: identity,
                                           connectivity: session.dataRouter.connectivity) {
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
        if session.dataRouter.connectivity == .offline, !isSelected { return }
        switch action {
        case .select: select()
        case .switchTo: confirmSwitch()
        case .deselect: confirmDeselect()
        }
    }

    /// Promote the current viewed, response-proven read to the selected profile.
    ///
    /// - Parameter expectedIdentity: Optional action that must still be proven at confirmation time.
    /// - Returns: Whether the player is now selected.
    @discardableResult
    private func select(expectedIdentity: ProfileIdentityAction? = nil) -> Bool {
        guard session.dataRouter.connectivity != .offline || isSelected else { return false }
        guard let currentIdentity = identity,
              currentIdentity == .select || currentIdentity == .switchTo,
              expectedIdentity == nil || currentIdentity == expectedIdentity,
              let payload = selectionPayload,
              let payloadPublicationId = payload.publicationId,
              payloadPublicationId == session.publicationId else {
            refreshLinks()
            return false
        }
        let result = PlayerSearchResult(accountId: payload.profile.accountId, displayName: displayName)
        do {
            try session.selectPlayer(result, from: payload, requireResponseProof: true)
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
                if self.select(expectedIdentity: .switchTo), let link { self.navigate(link) }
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
        let runConfirm: () -> Void = { [weak self] in
            self?.pendingConfirmationActionForTesting = nil
            onConfirm()
        }
        pendingConfirmationActionForTesting = runConfirm
        alert.addAction(UIAlertAction(title: confirm, style: .destructive) { _ in runConfirm() })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
            self?.pendingConfirmationActionForTesting = nil
        })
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
            enabled = session.dataRouter.connectivity != .offline
        } else if PlayerProfileTiles.showsIdentityPlaceholder(shownPhase), plannedIdentity != .deselect {
            action = plannedIdentity
            enabled = false
        } else {
            return nil
        }
        if usesShellBarItems {
            if layout.sectionChrome.isVerticalBar {
                guard enabled || ((session.dataRouter.connectivity == .offline || isSyncingPaused) && !isSelected && loadFinished) else { return nil }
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
        if layout.sectionChrome.isVerticalBar {
            guard enabled || ((session.dataRouter.connectivity == .offline || isSyncingPaused) && !isSelected && loadFinished) else { return nil }
        }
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
