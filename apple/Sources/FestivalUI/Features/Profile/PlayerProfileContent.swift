import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - PlayerProfileContent

/// Loading, syncing, error and available states for one player-profile read.
enum PlayerProfilePhase {
    case loading
    case syncing
    case available(PlayerProfilePayload)
    case failed(ServiceIssue)

    /// The phase that may be drawn for `accountId`.
    ///
    /// `task(id:)` only restarts a load *after* SwiftUI has already re-rendered with
    /// the new `accountId`, so a view whose identity survives an account change
    /// (e.g. the Statistics root after a profile switch) would otherwise draw one
    /// frame of the previous account's validated payload under the new identity.
    /// An available payload for any other account is therefore shown as loading.
    ///
    /// - Parameter accountId: Account the view currently represents.
    /// - Returns: `self`, or `.loading` when the payload belongs to another account.
    func shown(for accountId: String) -> PlayerProfilePhase {
        if case let .available(payload) = self,
           payload.profile.accountId.caseInsensitiveCompare(accountId) != .orderedSame {
            return .loading
        }
        return self
    }
}

/// Why Select/Switch is paused for a viewed player, shown above the page content.
enum PlayerProfileIdentityNotice: Equatable {
    /// The read's publication differs from the session's current one.
    case publicationChanged

    /// The notice to show for a read, if any.
    ///
    /// - Parameters:
    ///   - isSelected: Whether the shown account is the selected player.
    ///   - payloadPublicationId: Publication proven by the profile read, if any.
    ///   - sessionPublicationId: Publication the session currently observes.
    /// - Returns: The pause reason, or nil when selection is not paused (or the
    ///   player is already selected).
    static func notice(
        isSelected: Bool, payloadPublicationId: Int?, sessionPublicationId: Int?
    ) -> PlayerProfileIdentityNotice? {
        if isSelected { return nil }
        guard let payloadPublicationId else { return nil }
        return payloadPublicationId == sessionPublicationId ? nil : .publicationChanged
    }

    /// Readable explanation of the pause.
    var message: String {
        switch self {
        case .publicationChanged: "Published scores changed. Reload this page before selecting."
        }
    }

    /// UI-test identifier of the notice text.
    var accessibilityIdentifier: String {
        switch self {
        case .publicationChanged: "fst.player.preview-changed"
        }
    }
}

/// Shared body for the pushed `/player/:accountId` route (`PlayerProfileScreen`) and
/// the Statistics tab root for the selected player (`StatisticsScreen`) — the web
/// renders both from the same `PlayerPage` component (`App.tsx:95-105`).
///
/// Reads only pure, keyless GETs: the compact scores (`GET /api/player/{accountId}`),
/// then, in parallel for every played visible instrument, its rankings-board row and
/// 30-day rank history. Never the player-stats GET, which
/// `.agents/controls/profile-selection/spec.md` documents as **not** unconditionally
/// read-only; its stats are computed client-side.
///
/// Like the web `PlayerPage`, nothing but a spinner shows until those reads settle;
/// then the page fades in and its cards stagger (operator batch 6.41), so ranks and
/// charts never pop into a half-drawn page. Layout follows the web's flat item list:
/// every stat is its own card; per instrument the header, the Rank History card, the
/// stat cards and the Percentiles table card follow each other (batch 6.18/6.26).
struct PlayerProfileContent: View {
    let session: FestivalSession
    let accountId: String
    let routeDisplayName: String?
    /// True only for the Statistics tab root: it then ends its own `.toolbar` with
    /// `FestivalRootTrailingItems` (bell + avatar) after the Quick Links button,
    /// per `.agents/controls/app-navigation/ios.md`'s toolbar-order rule, and reports
    /// that to `festivalRootChrome` so it does not add a second copy. The pushed
    /// `/player/:accountId` route (`PlayerProfileScreen`) leaves this false: pushed
    /// pages never show that chrome.
    var showsRootTrailingItems: Bool = false

    @State private var phase = PlayerProfilePhase.loading
    @State private var retryRevision = 0
    @State private var loadGeneration = 0
    @State private var lastSyncToken: SyncRefreshToken?
    @State private var lastOfflineToken: SyncRefreshToken?
    @State private var lastNonOfflineToken: SyncRefreshToken?
    @State private var settledKey: LoadKey?
    /// `LoadKey` whose read finished (successfully or as a known "syncing" state); a
    /// reappearance with the same key skips reloading. `PlayerProfileContent` backs
    /// both the Statistics tab root and the pushed `/player/:accountId` route, both
    /// inside a `NavigationStack`: like Leaderboards (Lane W1), `.task(id:)` restarts
    /// on every reappearance (e.g. Back from Player Bands), not only when the id
    /// value actually changes, so an unguarded reload flashed `phase` back to
    /// `.loading` on every pop. A failed load leaves this nil so the next reappearance
    /// (or explicit Retry) tries again.
    @State private var loadedKey: LoadKey?
    @State private var switchPending = false
    /// Stat link waiting on the Switch confirmation (web `withProfileSwitch`).
    @State private var pendingLink: PlayerStatLink?
    @State private var deselectPending = false
    @State private var actionError: String?
    @State private var quickLinks = QuickLinksController()
    /// Each played instrument's ranking read, finished before the page appears.
    @State private var rankPreloads: [Instrument: InstrumentStatsCard.Phase] = [:]
    /// Each played instrument's rank-history read, finished before the page appears.
    @State private var historyPreloads: [Instrument: PlayerRankHistoryCard.Phase] = [:]
    @Environment(\.deviceLayout) private var layout
    @Environment(\.playerStatNavigator) private var navigator
    @AppStorage("fst.settings.showLead") private var showLead = true
    @AppStorage("fst.settings.showBass") private var showBass = true
    @AppStorage("fst.settings.showDrums") private var showDrums = true
    @AppStorage("fst.settings.showVocals") private var showVocals = true
    @AppStorage("fst.settings.showProLead") private var showProLead = true
    @AppStorage("fst.settings.showProBass") private var showProBass = true
    @AppStorage("fst.settings.showKaraoke") private var showKaraoke = true
    @AppStorage("fst.settings.showProCymbals") private var showProCymbals = true
    @AppStorage("fst.settings.showProDrums") private var showProDrums = true
    @AppStorage("fst.settings.filterInvalidScores") private var filterInvalidScores = false
    @AppStorage("fst.settings.leeway") private var leeway = 1.0
    /// Catalogue songs by ID, read with the profile: Filter Invalid Scores needs their
    /// CHOpt maximums and population tiers (pattern `invalid-scores` R9).
    @State private var songsById: [String: Song] = [:]
    @State private var summary: PlayerProfileSummary?
    @State private var summaryNotice: OfflineSyncAvailability?
    @State private var tier = OfflineProfileTier.unknown
    @State private var committedRankingScopes: Set<String> = []
    @State private var selectionPausedBySyncing = false
    @State private var lastSelfSyncedSelectedRevision: Int?

    private struct LoadKey: Hashable {
        let accountId: String
        let retry: Int

    }

    private var loadKey: LoadKey {
        LoadKey(accountId: accountId, retry: retryRevision)
    }

    /// Whether `phase` reflects a finished read worth remembering in `loadedKey`
    /// (a failure is deliberately excluded, so the next reappearance retries it).
    private var loadFinished: Bool {
        switch phase {
        case .available, .syncing: true
        case .loading, .failed: false
        }
    }

    /// Create the shared player-profile content.
    ///
    /// - Parameters:
    ///   - session: Shared app session (client, selected profile, publication).
    ///   - accountId: Public account being viewed (may or may not be selected).
    ///   - routeDisplayName: Name known before the response arrives, if any.
    ///   - showsRootTrailingItems: Pass `true` only from the Statistics tab root.
    init(
        session: FestivalSession, accountId: String, routeDisplayName: String?,
        showsRootTrailingItems: Bool = false
    ) {
        self.session = session
        self.accountId = accountId
        self.routeDisplayName = routeDisplayName
        self.showsRootTrailingItems = showsRootTrailingItems
    }

    /// Settings-visible solo charts, matching the Songs tab's own policy.
    private var visibleInstruments: [Instrument] {
        let preferences: [(Instrument, Bool)] = [
            (.lead, showLead), (.bass, showBass), (.drums, showDrums),
            (.vocals, showVocals), (.proLead, showProLead), (.proBass, showProBass),
            (.karaoke, showKaraoke), (.proCymbals, showProCymbals),
            (.proDrums, showProDrums),
        ]
        return preferences.compactMap { $0.1 ? $0.0 : nil }
    }

    private var isSelected: Bool { session.selectedPlayer?.accountId == accountId }

    /// The Settings leeway rounded to 0.1 while Filter Invalid Scores is on, else nil
    /// (pattern `invalid-scores` R1).
    private var invalidScoreLeeway: Double? {
        filterInvalidScores ? (leeway * 10).rounded() / 10 : nil
    }

    /// The read every score figure aggregates: the effective scores for any player,
    /// selected or not (web `PlayerContent` `effectiveScores`; `invalid-scores` R9).
    /// Recomputed from the raw read when the setting or the leeway changes, so the open
    /// page updates in place. Selection still uses the raw read (``select()``).
    ///
    /// - Parameter payload: The validated raw read.
    /// - Returns: The read with its effective scores.
    private func effective(_ payload: PlayerProfilePayload) -> PlayerProfilePayload {
        payload.filteringInvalidScores(songsById: songsById, leeway: invalidScoreLeeway)
    }

    private var isSelectedSessionSyncingPaused: Bool {
        isSelected && (
            session.playerLoadState == .syncing
            || session.selectedPlayerSyncingPaused
            || session.isSelectedPlayerPendingSyncing(accountId: accountId)
        )
    }

    private var isSyncingPaused: Bool {
        selectionPausedBySyncing || isSelectedSessionSyncingPaused
    }

    /// Select, Switch or Deselect for the shown account; nil while loading or paused.
    private var identity: ProfileIdentityAction? {
        guard case let .available(payload) = shownPhase else { return nil }
        if isSelected { return .deselect }
        guard !isSyncingPaused, payload.isSelectionEligible else { return nil }
        return PlayerProfileTiles.identity(
            isSelected: false, payloadPublicationId: payload.publicationId,
            sessionPublicationId: session.publicationId, hasSelectedPlayer: session.selectedPlayer != nil
        )
    }

    /// The identity action this page will offer, known from the session alone, so the
    /// toolbar has its final shape from the first frame of a push. Until the read
    /// proves it (``identity``), the button shows disabled: inserting it after the load
    /// re-laid out the navigation bar mid-push (Liquid Glass morphs every item).
    private var plannedIdentity: ProfileIdentityAction {
        PlayerProfileTiles.plannedIdentity(isSelected: isSelected, hasSelectedPlayer: session.selectedPlayer != nil)
    }

    /// `phase`, never showing another account's payload (see `PlayerProfilePhase.shown(for:)`).
    private var shownPhase: PlayerProfilePhase { phase.shown(for: accountId) }

    private var displayName: String {
        if case let .available(payload) = shownPhase, let name = payload.profile.displayName {
            return name
        }
        return summary?.displayName ?? routeDisplayName ?? accountId
    }

    var body: some View {
        content
            .festivalNavigationTitle(displayName)
            .festivalTitleDisplayMode(.large)
            .task(id: session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .songs, .offlineData])) {
                let token = session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .songs, .offlineData])
                let offline = session.syncToken(for: [.offlineData])
                let nonOffline = session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .songs])
                guard let previous = lastSyncToken else {
                    lastSyncToken = token
                    lastOfflineToken = offline
                    lastNonOfflineToken = nonOffline
                    return
                }
                guard previous != token else { return }
                let onlyOffline = lastOfflineToken != offline && lastNonOfflineToken == nonOffline
                let isSelfSync: Bool = {
                    guard let rev = lastSelfSyncedSelectedRevision,
                          rev == session.selectedPlayerScoresSyncRevision,
                          let prev = lastNonOfflineToken,
                          prev.values.count == nonOffline.values.count,
                          prev.values.count > 1,
                          prev.values[1] == rev - 1,
                          lastOfflineToken == offline else { return false }
                    var expected = prev.values
                    expected[1] = rev
                    return nonOffline.values == expected
                }()
                lastSyncToken = token
                lastOfflineToken = offline
                lastNonOfflineToken = nonOffline
                if isSelfSync { return }
                if onlyOffline, case .available = shownPhase, summary == nil, !isSyncingPaused {
                    committedRankingScopes = await session.dataRouter.committedPlayerRankingScopes(
                        instruments: visibleInstruments, metrics: RankingMetric.enabled(experimentalRanks: true).map(\.rawValue)
                    )
                    return
                }
                let key = loadKey
                var committed = false
                await InPlaceRefreshTask.run { committed = await load() }
                if committed, !Task.isCancelled, loadKey == key, loadFinished {
                    settledKey = key
                    loadedKey = key
                }
            }
            .onChange(of: session.playerLoadState) { _, newState in
                if isSelected && (newState == .syncing || session.selectedPlayerSyncingPaused) {
                    selectionPausedBySyncing = true
                }
            }
            .onChange(of: session.selectedPlayerSyncingPaused) { _, paused in
                if isSelected && paused {
                    selectionPausedBySyncing = true
                }
            }
            .task(id: loadKey) {
                guard loadedKey != loadKey else {
                    settledKey = loadKey
                    return
                }
                let key = loadKey
                let committed = await load()
                if committed, !Task.isCancelled, loadKey == key, loadFinished {
                    settledKey = key
                    loadedKey = key
                }
            }
            .confirmationDialog(
                "Switch selected profile?", isPresented: $switchPending,
                titleVisibility: .visible
            ) {
                Button("Switch Profile", role: .destructive) {
                    let link = pendingLink
                    pendingLink = nil
                    if select(expectedIdentity: .switchTo), let link { navigate(link) }
                }
                Button("Cancel", role: .cancel) { pendingLink = nil }
            } message: {
                Text("Scores and profile-dependent pages will update to \(displayName).")
            }
            .confirmationDialog(
                "Deselect profile?", isPresented: $deselectPending,
                titleVisibility: .visible
            ) {
                Button("Deselect Profile", role: .destructive) { session.deselectPlayer() }
            } message: {
                Text("Scores and profile-only content will be hidden; app Settings stay saved.")
            }
            .toolbar {
                // Deselect lives in the drawer, not on the player page (operator batch
                // 7.10); the page offers only Select / Switch.
                if let identity, identity != .deselect {
                    if layout.sectionChrome.isVerticalBar {
                        // iPhone Duo: in the rail, its own group after Back (Lane W1).
                        VerticalBarActionItem(
                            title: identity.title, systemImage: identity.systemImage,
                            identifier: identity.railAccessibilityIdentifier,
                            prominentFill: identity.prominentFill,
                            isEnabled: allowsIdentity,
                            action: { perform(identity) }
                        )
                    } else {
                        // Its own header button (operator: not part of a bottom bar).
                        ProfileIdentityToolbarItem(
                            action: identity, isEnabled: allowsIdentity, perform: perform
                        )
                    }
                } else if !layout.sectionChrome.isVerticalBar, showsIdentityPlaceholder, plannedIdentity != .deselect {
                    // Same button, disabled, while the read is in flight or paused.
                    ProfileIdentityToolbarItem(
                        action: plannedIdentity,
                        isEnabled: false, perform: perform
                    )
                } else if layout.sectionChrome.isVerticalBar,
                          session.dataRouter.connectivity == .offline || isSyncingPaused,
                          !isSelected, case .available = shownPhase, plannedIdentity != .deselect {
                    VerticalBarActionItem(
                        title: plannedIdentity.title, systemImage: plannedIdentity.systemImage,
                        identifier: plannedIdentity.railAccessibilityIdentifier,
                        prominentFill: plannedIdentity.prominentFill, isEnabled: false,
                        action: { perform(plannedIdentity) }
                    )
                }
                QuickLinksToolbarItem(quickLinks)
                if showsRootTrailingItems {
                    FestivalRootTrailingItems(session: session)
                }
            }
            .preference(key: FestivalRootTrailingProvidedKey.self, value: showsRootTrailingItems)
            // Mac and iPad menu bar: Profile › Select / Switch to This Profile mirrors the
            // header button, disabled while it is (issue #633).
            .macProfilePageCommands(macProfileCommands)
    }

    /// The header's Select / Switch for the Profile menu: enabled once the read proves
    /// it, its planned title (disabled) while the button holds its place; none on the
    /// selected player's own page.
    private var macProfileCommands: ProfilePageMenuCommands {
        if let identity, identity != .deselect {
            if session.dataRouter.connectivity == .offline { return ProfilePageMenuCommands(identity: identity) }
            return ProfilePageMenuCommands(identity: identity, performIdentity: { perform(identity) })
        }
        if showsIdentityPlaceholder, plannedIdentity != .deselect {
            return ProfilePageMenuCommands(identity: plannedIdentity)
        }
        return ProfilePageMenuCommands()
    }

    /// Whether to hold the identity button's place (disabled) instead of hiding it:
    /// while loading, and while selection is paused. A failed or syncing read offers no
    /// action at all.
    private var showsIdentityPlaceholder: Bool { PlayerProfileTiles.showsIdentityPlaceholder(shownPhase) }

    @ViewBuilder private var content: some View {
        switch shownPhase {
        case .loading:
            FestivalLoadingView(accessibilityLabel: "Loading Profile", placement: .fill)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("fst.player.loading")
        case .syncing:
            ServiceUnavailableView(
                title: "Scores Are Syncing",
                message: "\(displayName)'s public scores are still syncing. Try again shortly.",
                retry: { session.dataRouter.retry(); retryRevision += 1 }
            )
            .accessibilityIdentifier("fst.player.syncing")
        case let .failed(issue):
            ServiceStatusView(issue, title: "Profile Unavailable") { session.dataRouter.retry(); retryRevision += 1 }
            .accessibilityIdentifier("fst.player.error")
        case let .available(raw):
            if let summary { summaryContent(summary) } else {
            let payload = effective(raw)
            // iPhone Duo inner display, portrait: overview on top, graphs as swipeable
            // cards below (`PlayerProfileDualSource.swift`).
            DualSourceLayout {
                profileScroll(payload)
            } secondary: {
                PlayerChartsCarousel(
                    session: session, accountId: accountId, payload: payload, instruments: visibleInstruments
                )
            }
            }
        }
    }

    private func summaryContent(_ summary: PlayerProfileSummary) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let summaryNotice, retainedSyncingMessage == nil {
                    ServiceStatusInline(.offlineUnavailable(.sync(summaryNotice)), scope: "player-summary", fallbackTitle: summaryNotice.title, retry: {})
                }
                if let syncingMessage = retainedSyncingMessage {
                    retainedSyncingNoticeView(message: syncingMessage)
                }
                if filterInvalidScores {
                    Text("Only unfiltered global ranking statistics are available offline.")
                        .font(.footnote)
                        .foregroundStyle(FestivalText.deemphasized)
                        .accessibilityIdentifier("fst.player.offline-summary-note")
                }
                ForEach(visibleInstruments, id: \.self) { instrument in
                    if summary.ranks[instrument] != nil {
                        FestivalGlassSection {
                            VStack(alignment: .leading, spacing: 8) {
                                InstrumentSectionHeader(instrument, size: .medium)
                                PlayerStatGrid(tiles: PlayerProfileTiles.gate(PlayerProfileTiles.summary(summary, instrument: instrument, link: tileLink), using: linkState),
                                    scope: instrument.rawValue, onSelect: open)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .padding(16)
        }
        .accessibilityIdentifier("fst.player.available")
    }

    private func profileScroll(_ payload: PlayerProfilePayload) -> some View {
        let notice = identityNotice(payload)
        let freshness = retainedFreshnessDisclosure(payload)
        // The notices card, when shown, takes the first stagger slot; everything else
        // follows it, so the first visible item always fades in first.
        let hasNotice = (notice != nil || actionError != nil || retainedSyncingMessage != nil)
        let first = (hasNotice ? 1 : 0) + (freshness != nil ? 1 : 0)
        return ScrollView {
            // New content fades in as it loads: sections stagger like the web's
            // `PlayerPage` `useStagger` (`Common/FadeInOnLoad.swift`). No avatar/name
            // card: the large navigation title already names the player (issue #97).
            VStack(alignment: .leading, spacing: 20) {
                if hasNotice {
                    identityNotices(notice)
                        .festivalFadeIn(isLoaded: true, index: 0)
                }
                if let freshness {
                    FreshnessDisclosure(message: freshness.message, symbol: freshness.symbol)
                        .accessibilityIdentifier("fst.player.stale-disclosure")
                        .festivalFadeIn(isLoaded: true, index: hasNotice ? 1 : 0)
                }
                overallSection(payload)
                    .festivalFadeIn(isLoaded: true, index: first)
                FestivalSectionHeader(
                    "Instrument Statistics",
                    subtitle: "A quick look at \(displayName)'s overall Festival statistics per instrument."
                )
                .padding(.horizontal, 4)
                .festivalFadeIn(isLoaded: true, index: first + 1)
                if layout.widthClass == .regular {
                    // Two flexible columns on a regular-width window (Duo unfolded,
                    // iPad): each instrument's stats card and charts read as one
                    // dashboard tile instead of stretching full width
                    // (`.agents/design/apple/duo.md`).
                    HingeGrid(columns: instrumentGridColumns, alignment: .leading, spacing: 20) {
                        ForEach(Array(visibleInstruments.enumerated()), id: \.element) { index, instrument in
                            instrumentTile(payload, instrument: instrument)
                                .festivalFadeIn(isLoaded: true, index: first + 2 + index)
                        }
                    }
                } else {
                    ForEach(Array(visibleInstruments.enumerated()), id: \.element) { index, instrument in
                        instrumentTile(payload, instrument: instrument)
                            .festivalFadeIn(isLoaded: true, index: first + 2 + index)
                    }
                }
                // Web `PlayerContent` appends `buildPlayerBandsItems` after the instrument
                // sections: the bands show inline, not behind a link (issue #312).
                PlayerBandsPreviewSection(
                    session: session, accountId: accountId, displayName: displayName,
                    routeDisplayName: routeDisplayName
                )
                .festivalFadeIn(isLoaded: true, index: first + 2 + visibleInstruments.count)
            }
            .padding(16)
            .festivalFadeInScope()
        }
        // On the scroll view itself: after `.quickLinks` it would land on the
        // `ScrollViewReader` wrapper, which UI tests cannot find.
        .accessibilityIdentifier("fst.player.available")
        .debugPageScrollStress()
        .quickLinks(quickLinks, title: "Quick Links")
    }

    // MARK: Identity notices

    /// Why selection is paused for `payload`, if it is.
    ///
    /// - Parameter payload: Current validated read backing the action.
    /// - Returns: The pause reason, or nil.
    private func identityNotice(_ payload: PlayerProfilePayload) -> PlayerProfileIdentityNotice? {
        PlayerProfileIdentityNotice.notice(
            isSelected: isSelected, payloadPublicationId: payload.publicationId,
            sessionPublicationId: session.publicationId
        )
    }

    private func retainedFreshnessDisclosure(_ payload: PlayerProfilePayload) -> (message: String, symbol: String)? {
        guard retainedSyncingMessage == nil else { return nil }
        let offline = session.dataRouter.connectivity == .offline
        let unresolved = session.unresolvedPublicationId != nil
        let mismatch = session.publicationId.map { live in
            payload.observedPublicationId > 0 && payload.observedPublicationId != live
        } ?? false
        guard payload.isStale || (payload.isLocal && (unresolved || mismatch)) else { return nil }
        let message = OfflineDisclosure.label(.scores, publicationId: payload.publicationId)
        let symbol = offline ? "wifi.slash" : "arrow.triangle.2.circlepath"
        return (message, symbol)
    }

    private var retainedSyncingMessage: String? {
        guard isSyncingPaused, session.dataRouter.connectivity != .offline else { return nil }
        if isSelected {
            return "\(displayName)'s public scores are still syncing. Updated score filters are paused until syncing finishes."
        }
        return "\(displayName)'s public scores are still syncing. Profile selection is paused until updated scores arrive."
    }

    private func retainedSyncingNoticeView(message: String) -> some View {
        ServiceStatusInline(
            .other(message: message),
            scope: "player-syncing",
            showsRetryButton: true,
            fallbackTitle: "Scores Are Syncing",
            retry: { retryRetainedSyncing() },
            message: message,
            action: .custom(
                title: "Retry",
                identifier: "fst.player.syncing-notice.retry",
                handler: { retryRetainedSyncing() }
            ),
            systemImage: "arrow.triangle.2.circlepath",
            titleIdentifier: "fst.player.syncing-notice.title",
            messageIdentifier: "fst.player.syncing-notice.message"
        )
        .accessibilityIdentifier("fst.player.syncing-notice")
    }

    private func retryRetainedSyncing() {
        session.dataRouter.retry()
        Task { @MainActor in
            await InPlaceRefreshTask.run { _ = await load() }
        }
    }

    /// Selection-pause notice, retained-syncing notice, and Select/Switch error, in one card
    /// shown only while any applies. The page title already names the player, so there is no
    /// avatar or name here (issue #97). The action itself is a toolbar item
    /// (`ProfileIdentityToolbarItem` in `ProfileIdentityAction.swift`).
    ///
    /// - Parameter notice: Current pause reason, if any.
    private func identityNotices(_ notice: PlayerProfileIdentityNotice?) -> some View {
        FestivalGlassSection {
            if let syncingMessage = retainedSyncingMessage {
                retainedSyncingNoticeView(message: syncingMessage)
            }
            if let notice {
                Text(notice.message)
                    .font(.footnote)
                    .foregroundStyle(BrandTokens.gold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier(notice.accessibilityIdentifier)
            }
            if let actionError {
                Text(actionError)
                    .font(.footnote)
                    .foregroundStyle(BrandTokens.gold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("fst.player.action-error")
            }
        }
    }

    /// Carry out an identity action; Switch and Deselect confirm first.
    ///
    /// - Parameter action: Action chosen in the accessory or toolbar.
    private func perform(_ action: ProfileIdentityAction) {
        if session.dataRouter.connectivity == .offline, !isSelected { return }
        switch action {
        case .select: select()
        case .switchTo: switchPending = true
        case .deselect: deselectPending = true
        }
    }

    /// Promote the current viewed, response-proven read to the selected profile.
    ///
    /// - Returns: Whether the player is now selected.
    @discardableResult
    private func select(expectedIdentity: ProfileIdentityAction? = nil) -> Bool {
        guard session.dataRouter.connectivity != .offline || isSelected else { return false }
        guard let currentIdentity = identity,
              currentIdentity == .select || currentIdentity == .switchTo,
              expectedIdentity == nil || currentIdentity == expectedIdentity,
              case let .available(payload) = shownPhase,
              payload.isSelectionEligible,
              let payloadPublicationId = payload.publicationId,
              payloadPublicationId == session.publicationId else { return false }
        let result = PlayerSearchResult(accountId: payload.profile.accountId, displayName: displayName)
        do {
            try session.selectPlayer(result, from: payload, requireResponseProof: true)
            actionError = nil
            return true
        } catch {
            actionError = error.localizedDescription
            return false
        }
    }

    // MARK: Stat links

    /// A tile's link as drawn: nil (a plain tile) without the root navigator, or for a
    /// Songs filter while selection is paused (it would filter someone else's scores).
    ///
    /// - Parameter link: The web's target for the tile.
    /// - Returns: The link to attach, or nil.
    private func tileLink(_ link: PlayerStatLink?) -> PlayerStatLink? {
        if session.dataRouter.connectivity == .offline {
            return navigator == nil ? nil : link
        }
        if isSyncingPaused, let link, link.requiresSelection { return nil }
        return PlayerProfileTiles.tileLink(link, hasNavigator: navigator != nil, isSelected: isSelected, hasIdentity: identity != nil)
    }

    private func linkState(_ link: PlayerStatLink?) -> TileLinkState {
        ProfileLinkCapabilities.resolve(
            tier: tier,
            connectivity: session.dataRouter.connectivity,
            isRankingAvailable: { link in
                if case let .fullRankings(instrument, rankBy) = link {
                    return committedRankingScopes.contains("\(instrument.rawValue)|\(rankBy)")
                }
                return false
            },
            localPageLimit: OfflineSyncLimits.maxOfflinePage
        )(link)
    }

    private var allowsIdentity: Bool { session.dataRouter.connectivity != .offline }

    /// Follow a tapped tile, selecting a viewed player first (web `withProfileSwitch`):
    /// Select immediately, Switch after confirmation, and while selection is paused
    /// open only links that do not need it.
    ///
    /// - Parameter link: The tapped tile's link.
    private func open(_ link: PlayerStatLink) {
        if isSyncingPaused, link.requiresSelection { return }
        switch PlayerProfileTiles.decision(for: linkState(link), isSelected: isSelected, identity: identity,
                                           connectivity: session.dataRouter.connectivity) {
        case .navigate:
            navigate(link)
        case .selectThenNavigate:
            if select() { navigate(link) }
        case .confirmSwitch:
            pendingLink = link
            switchPending = true
        case .ignore:
            break
        }
    }

    /// Carry out a link through the root navigator.
    ///
    /// - Parameter link: Link to follow.
    private func navigate(_ link: PlayerStatLink) {
        navigator?.follow(link, session: session)
    }

    // MARK: Overview

    @ViewBuilder
    private func overallSection(_ payload: PlayerProfilePayload) -> some View {
        let visible = Set(visibleInstruments)
        let stats = payload.profile.overallStats(visibleInstruments: visible)
        // Web `buildOverallSummaryItems`: every stat its own card (no card around the
        // grid). Songs Played and Full Combos filter Songs, Best Rank opens its song;
        // Gold Stars and Avg Accuracy are plain.
        VStack(alignment: .leading, spacing: 8) {
            FestivalSectionHeader("Global Statistics")
                .padding(.horizontal, 4)
            PlayerStatGrid(tiles: PlayerProfileTiles.overall(stats, visible: visible, link: tileLink), scope: "overview", onSelect: open, linkState: linkState)
        }
        // `.contain` first, or the identifier replaces every tile's own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.player.overview")
        .quickLinkSection(id: "global", title: "Global Statistics", symbol: "chart.bar.fill")
    }

    // MARK: Per-instrument

    @ViewBuilder
    private func instrumentSection(_ payload: PlayerProfilePayload, instrument: Instrument) -> some View {
        let stats = payload.profile.instrumentStats(instrument)
        // Instrument header above its card, never inside it (web `InstrumentHeader` MD).
        // Web `buildInstrumentStatsItems` order: header, (empty state), Rank History
        // card, one card per stat, then the Percentiles table card.
        VStack(alignment: .leading, spacing: 12) {
            InstrumentSectionHeader(instrument, size: .medium)
            if stats.songsPlayed == 0 {
                FestivalGlassSection {
                    FestivalFootnote("No \(instrument.label) scores recorded yet.")
                        .accessibilityIdentifier("fst.player.instrument-empty.\(instrument.rawValue)")
                }
            } else {
                if !DualSourcePolicy.isActive(layout) {
                    PlayerRankHistoryCard(
                        session: session, accountId: accountId, instrument: instrument,
                        preloaded: historyPreloads[instrument]
                    )
                }
                InstrumentStatsCard(
                    session: session, accountId: accountId, instrument: instrument,
                    tiles: instrumentTiles(payload, stats: stats),
                    preloaded: rankPreloads[instrument],
                    expectedPublicationId: payload.observedPublicationId > 0 ? payload.observedPublicationId : payload.publicationId,
                    linkFilter: tileLink, onSelect: open, linkState: linkState
                )
                if !DualSourcePolicy.isActive(layout) {
                    PlayerPercentileTableCard(
                        buckets: payload.profile.percentileBuckets(instrument), instrument: instrument,
                        linkFilter: tileLink, onSelect: open, linkState: linkState
                    )
                }
            }
        }
        // `.contain` first, or the identifier replaces every tile's own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.player.instrument.\(instrument.rawValue)")
        .quickLinkSection(QuickLinkSection(
            id: "instrument:\(instrument.rawValue)", title: instrument.label, icon: .instrument(instrument)
        ))
    }

    /// The web `buildInstrumentStatsItems` tiles before its rank cards, in its order:
    /// Songs Played and FCs (filter Songs), star counts (non-zero only; Songs stars
    /// filter + Stars sort), Avg Accuracy, Avg Stars, Best Rank (song).
    ///
    /// - Parameters:
    ///   - payload: Current validated profile read.
    ///   - stats: That instrument's aggregate.
    /// - Returns: Tiles; the card appends its global-rank tiles.
    private func instrumentTiles(_ payload: PlayerProfilePayload, stats: PlayerInstrumentStats) -> [StatTile] {
        PlayerProfileTiles.instrument(payload.profile, stats: stats, link: tileLink)
    }

    // MARK: Regular-width grid

    private var instrumentGridColumns: [GridItem] {
        [GridItem(.flexible(), spacing: 20), GridItem(.flexible(), spacing: 20)]
    }

    /// One instrument's block: header, Rank History, stat cards and Percentiles (each
    /// its own card). Split around the Duo fold, the graphs live in the bottom region.
    ///
    /// - Parameters:
    ///   - payload: Current validated profile read.
    ///   - instrument: Settings-visible solo chart.
    @ViewBuilder
    private func instrumentTile(_ payload: PlayerProfilePayload, instrument: Instrument) -> some View {
        instrumentSection(payload, instrument: instrument)
    }

    // MARK: Load

    /// Read the public profile without selecting or persisting it, with the catalogue
    /// alongside (Filter Invalid Scores needs it; a failed catalogue read leaves the
    /// raw ranks of scores without `ml`), then (in parallel) every played visible
    /// instrument's ranking and rank history, and only then show the page (web
    /// `PlayerPage` `dataReady`). Rankings are preloaded from the raw scores, so turning
    /// the filter off later finds them ready.
    @discardableResult
    private func load() async -> Bool {
        let key = loadKey
        let isBackground = InPlaceRefreshTask.isBackground
        loadGeneration += 1
        let generation = loadGeneration
        let canRetain = isBackground && settledKey == key
        if !canRetain {
            selectionPausedBySyncing = false
            phase = .loading
        }
        do {
            let loaded = try await PlayerProfileLoader.load(
                session: session, accountId: accountId, instruments: visibleInstruments
            )
            guard !Task.isCancelled, loadKey == key, loadGeneration == generation else { return false }
            let isSuperseded = loaded.supersededSelectedRead
                || loaded.selectedReadStamp.map { session.isSelectedPlayerReadSuperseded($0) } == true
            if !isSuperseded, let rev = loaded.selfSyncedSelectedRevision {
                lastSelfSyncedSelectedRevision = rev
            }
            if isSuperseded {
                committedRankingScopes = loaded.committedRankingScopes
                if case .available = phase {
                    if isSelectedSessionSyncingPaused {
                        selectionPausedBySyncing = true
                    }
                    return false
                }
                if isSelectedSessionSyncingPaused {
                    songsById = loaded.songsById
                    summary = nil
                    summaryNotice = nil
                    selectionPausedBySyncing = false
                    phase = .syncing
                    settledKey = key
                    return true
                }
                if let stamp = loaded.selectedReadStamp,
                   stamp.isLocal,
                   session.isLocalReadSupersededOnlyByPendingAvailable(stamp),
                   let retained = loaded.payload {
                    songsById = loaded.songsById
                    summary = loaded.summary
                    summaryNotice = loaded.notice
                    tier = loaded.tier
                    rankPreloads = loaded.extras.ranks
                    historyPreloads = loaded.extras.histories
                    selectionPausedBySyncing = false
                    phase = .available(retained)
                    settledKey = key
                    return true
                }
                if let stamp = loaded.selectedReadStamp,
                   stamp.isLocal,
                   session.dataRouter.connectivity == .offline,
                   stamp == session.currentSelectedProfileReadStamp(accountId: stamp.accountId, isLocal: true) {
                    songsById = [:]
                    summary = nil
                    summaryNotice = nil
                    tier = .unknown
                    selectionPausedBySyncing = false
                    phase = .failed(.offline)
                    settledKey = key
                    return true
                }
                return await load()
            }
            songsById = loaded.songsById
            summary = loaded.summary
            summaryNotice = loaded.notice
            tier = loaded.tier
            committedRankingScopes = loaded.committedRankingScopes
            guard let payload = loaded.payload else {
                if canRetain, case .available = phase {
                    selectionPausedBySyncing = true
                    return false
                }
                selectionPausedBySyncing = false
                phase = .syncing
                settledKey = key
                return true
            }
            selectionPausedBySyncing = false
            rankPreloads = loaded.extras.ranks
            historyPreloads = loaded.extras.histories
            phase = .available(payload)
            settledKey = key
            return true
        } catch is CancellationError {
            return false
        } catch let error as URLError where error.code == .cancelled {
            return false
        } catch {
            guard !Task.isCancelled, loadKey == key, loadGeneration == generation else { return false }
            if canRetain, case .available = phase {
                if isSelectedSessionSyncingPaused {
                    selectionPausedBySyncing = true
                }
                return false
            }
            selectionPausedBySyncing = false
            phase = .failed(ServiceIssue(error))
            return true
        }
    }
}
