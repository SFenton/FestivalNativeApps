import Foundation
import SwiftUI
import FestivalAppSupport
import FestivalCore
import FestivalDesign

struct SongScorePreview: View {
    let song: Song
    let instrument: Instrument
    let session: FestivalSession
    @AppStorage("fst.settings.filterInvalidScores") private var filterInvalidScores = false
    @AppStorage("fst.settings.leeway") private var leeway = 1.0
    @ScaledMetric(relativeTo: .title3) private var headerIconSize: CGFloat = 48
    @State private var state: LoadState
    @State private var loadedKey: RequestKey?
    @State private var adoptedPreload = false
    @State private var loadGeneration = 0
    @State private var lastSyncToken: SyncRefreshToken?
    /// Width of the rows column (the web card), for the season column (issue #32).
    @State private var cardWidth: CGFloat = 0
    private let usesLiveClient: Bool
    /// The page already read this chart (Song Detail waits for every card before it
    /// appears); the first `.task` adopts it instead of reading again.
    private let hasPreload: Bool

    private struct RequestKey: Equatable {

        let leeway: Double?
    }

    private var requestKey: RequestKey {
        RequestKey(
            leeway: filterInvalidScores ? (leeway * 10).rounded() / 10 : nil
        )
    }

    enum LoadState {
        case loading
        case loaded(LeaderboardPayload)
        case failed(String)
        case unavailable(ServiceIssue)
    }

    /// Use the live client except when hosted tests provide a fixed visual state.
    ///
    /// - Parameters:
    ///   - song: Catalog item whose score preview is requested.
    ///   - instrument: Chart displayed in this card.
    ///   - session: Publication-aware, process-scoped public service client.
    ///   - initialState: Optional fixture state that does not start network work.
    ///   - preloaded: The page's finished read for this card; unlike `initialState`
    ///     the card still reloads on a new publication, leeway or Retry.
    init(
        song: Song, instrument: Instrument, session: FestivalSession,
        initialState: LoadState? = nil, preloaded: LoadState? = nil
    ) {
        self.song = song
        self.instrument = instrument
        self.session = session
        _state = State(initialValue: initialState ?? preloaded ?? .loading)
        usesLiveClient = initialState == nil
        if case .loading? = preloaded { hasPreload = false } else { hasPreload = preloaded != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            instrumentHeader
            VStack(alignment: .leading, spacing: 8) {
                switch state {
                case .loading:
                    FestivalLoadingView(accessibilityLabel: "Loading \(instrument.label) scores")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                case let .failed(message):
                    // The failure message is the card's one row; View Full Leaderboard
                    // still ends the card so the full chart stays reachable (#382).
                    FestivalGlassSection {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Scores unavailable: \(message)")
                                .font(.body)
                                .foregroundStyle(FestivalText.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Retry \(instrument.label) scores") {
                                Task { await load() }
                            }
                            .frame(minHeight: 44)
                            // The accent tint is a fill colour: as text on the card it is
                            // below 4.5:1 (as "Check Publication" measured 3.6:1).
                            .tint(AccentText.blue)
                        }
                        .padding(.vertical, 8)
                    } action: {
                        viewFullLink
                    }
                case let .unavailable(issue):
                    FestivalGlassSection {
                        ServiceStatusInline(issue, scope: "song-detail.\(instrument.rawValue)", retry: { Task { await load() } })
                    } action: { viewFullLink }
                case let .loaded(payload):
                    previewRows(payload)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width.rounded() }) { width in
                cardWidth = width
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // One container per card, like the band previews: the card grid otherwise
        // orders its cells' elements by position, so a row's top-aligned cards (#365)
        // read heading by heading, then row by row across both cards (#490).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("fst.song-detail.card.\(instrument.rawValue)")
        .task(id: session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .songs, .offlineData])) {
            let token = session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .songs, .offlineData])
            guard let previous = lastSyncToken else {
                lastSyncToken = token
                return
            }
            guard previous != token else { return }
            lastSyncToken = token
            guard usesLiveClient else { return }
            await InPlaceRefreshTask.run { await load() }
        }
        .task(id: requestKey) {
            guard usesLiveClient else { return }
            // `.task` re-runs every time the card reappears (e.g. popping back from the
            // full chart). Reloading then flashed a spinner and collapsed the card,
            // which read as jitter on Back; keep rows already loaded for this key.
            if case .loaded = state, loadedKey == requestKey { return }
            if hasPreload, loadedKey == nil, !adoptedPreload {
                adoptedPreload = true
                if case .loaded = state { loadedKey = requestKey }
                return
            }
            await load()
        }
    }

    // MARK: - Card chrome

    /// Total entries for the loaded chart, shown as the header subtitle when the
    /// service asks for totals (`showLeaderboardEntryTotals`).
    private var entriesSubtitle: String? {
        guard case let .loaded(payload) = state else { return nil }
        if payload.isLeewayTruncated {
            guard payload.leaderboard.showLeaderboardEntryTotals == true else { return nil }
            let total = payload.leaderboard.totalEntries
            return "\(total.formatted()) \(total == 1 ? "entry" : "entries")"
        }
        return SongDetailPlan.entriesSubtitle(payload)
    }

    /// Whether the card offers View full leaderboard: not while loading and not for a
    /// chart with no scores (web shows View All only with rows); kept on failure so the
    /// full chart stays reachable.
    private var showsViewFull: Bool {
        switch state {
        case .loading: false
        case .failed, .unavailable: true
        case let .loaded(payload):
            !payload.leaderboard.entries.isEmpty || payload.isLeewayTruncated || session.dataRouter.connectivity == .offline
        }
    }

    /// Large instrument icon, name and optional total-entries subtitle above the card,
    /// like the web `InstrumentHeader` (MD) with a subtitle.
    private var instrumentHeader: some View {
        HStack(spacing: 12) {
            InstrumentIcon(
                instrument,
                keyboard: song.usesKeyboardIcon
                    && (instrument == .lead || instrument == .proLead),
                size: headerIconSize
            )
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(instrument.label)
                    .font(.title3.bold())
                    .foregroundStyle(FestivalText.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let entriesSubtitle {
                    Text(entriesSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(FestivalText.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("fst.song-detail.card-header.\(instrument.rawValue)")
    }

    /// Card-bottom hand-off to the paginated Solo chart (web `ViewFullLeaderboardCta`),
    /// passed as the card's `action` so it ends the card inside it (view-all-cta R1, #382).
    ///
    /// Shown with rows and on a failed read so the full chart stays reachable; the
    /// spoken name adds the instrument after the visible label (view-all-cta R4)
    /// because nine otherwise identical actions share the page.
    private var viewFullLink: some View {
        let offline = session.dataRouter.connectivity == .offline
        let title = offline ? ViewAllCta.fullLeaderboardAvailableOnline : ViewAllCta.viewFullLeaderboard
        return Group {
            if offline {
                Button {} label: { PurpleActionLabel(title: title, iconSystemName: "wifi.slash", isEnabled: false) }
                    .disabled(true)
                    .accessibilityHint("Reconnect to view scores beyond the Top 10.")
            } else {
                ListDetailLink(value: AppRoute.songLeaderboard(song, instrument, 1)) {
                    PurpleActionLabel(title: title)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(PurpleActionName.spoken(title, card: instrument.label))
        .accessibilityIdentifier("fst.song-detail.leaderboard.\(instrument.rawValue)")
    }

    /// Keep every response's freshness separate from its visible score rows.
    ///
    /// - Parameter payload: Validated first ten scores and response provenance.
    /// - Returns: Empty, live or offline native row content.
    @ViewBuilder
    private func previewRows(_ payload: LeaderboardPayload) -> some View {
        let displayed = Array(payload.leaderboard.entries.prefix(10))
        // Web `filterPlayerScores`: with Filter Invalid Scores on, the selected player's
        // row shows their best valid score at the leeway, or nothing.
        let raw = session.hasCurrentPlayerScores(forCatalogue: payload.observedPublicationId)
            ? session.selectedPlayerScores[song.songId]?[instrument] : nil
        let spotlight = SongPreviewSpotlightPolicy.footerEntry(
            selected: session.selectedPlayer,
            score: requestKey.leeway.map { leeway in
                raw.flatMap { InvalidScorePolicy.filtered($0, song: song, leeway: leeway) }
            } ?? raw,
            displayed: displayed
        )
        if displayed.isEmpty && spotlight == nil {
            if payload.isLeewayTruncated {
                FestivalGlassSection(rows: .padded) {
                    Text("No valid \(instrument.label) scores match the current invalid-score filter.")
                        .foregroundStyle(FestivalText.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .accessibilityIdentifier("fst.song-detail.filtered-empty.\(instrument.rawValue)")
                    leewayNote(displayed.count)
                } action: {
                    viewFullLink
                }
                .festivalFadeInOnAppear()
            } else {
                // Web `InstrumentEmptyState` subtitle (`songDetail.noScoresSubtitle`); the
                // header subtitle already says "No scores recorded yet".
                let emptyCopy = Text(
                    "When scores are submitted for \(instrument.label), they will show up here "
                        + "on the next leaderboard update."
                )
                .foregroundStyle(FestivalText.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                if session.dataRouter.connectivity == .offline {
                    FestivalGlassSection(rows: .padded) {
                        emptyCopy
                    } action: {
                        viewFullLink
                    }
                    .festivalFadeInOnAppear()
                } else {
                    emptyCopy
                        .padding(14)
                        .festivalCard(cornerRadius: 12)
                        .festivalFadeInOnAppear()
                }
            }
        } else {
            // The top ten and the spotlight row are entries in one group card, like the
            // Rivals cards (issue #381), ending with View Full Leaderboard inside it (#382).
            FestivalGlassSection(rows: .flush(separatorInset: 12)) {
                ForEach(Array(displayed.enumerated()), id: \.offset) { index, entry in
                    previewRow(
                        entry,
                        highlighted: SongPreviewSpotlightPolicy.isSelected(
                            entry, selected: session.selectedPlayer
                        )
                    )
                    .accessibilityIdentifier(
                        "fst.song-detail.preview-row.\(instrument.rawValue).\(entry.accountId)"
                    )
                }
                // Web `InstrumentCard` spotlight footer: the selected player's own row
                // (rank 11+) sits after the top ten, before View Full Leaderboard.
                if let spotlight {
                    previewRow(spotlight, highlighted: true, isFooter: true)
                        .accessibilityIdentifier(
                            "fst.song-detail.spotlight.\(instrument.rawValue)"
                        )
                }
                if payload.isLeewayTruncated { leewayNote(displayed.count) }
            } action: {
                if showsViewFull {
                    viewFullLink
                }
            }
            // One rank/score width for the top ten and the spotlight row (web
            // `InstrumentCard`'s card-wide `computeRankWidth`), and the season column
            // from the card width (issue #37).
            .leaderboardSectionColumns(LeaderboardRowColumns.fit(
                .topScores, width: Double(cardWidth),
                ranks: (displayed + [spotlight].compactMap { $0 }).map(\.rank),
                scores: (displayed + [spotlight].compactMap { $0 }).map(\.score)
            ))
            .festivalFadeInOnAppear()
        }
    }

    /// One preview score row; the selected player's row gets the web's purple highlight.
    ///
    /// Rows with an account are one navigation button (web `InstrumentCardRowLink`),
    /// so VoiceOver reads rank, name, score and accuracy as a single button and the
    /// whole 48 pt row is the hit target.
    ///
    /// - Parameters:
    ///   - entry: Score row to draw.
    ///   - highlighted: Whether this row belongs to the selected player.
    ///   - isFooter: The selected player's own row appended after the top ten.
    /// - Returns: Row view.
    @ViewBuilder
    private func previewRow(
        _ entry: LeaderboardEntry, highlighted: Bool, isFooter: Bool = false
    ) -> some View {
        let route = isFooter && session.dataRouter.connectivity == .offline ? nil : SongPreviewSpotlightPolicy.route(
            for: entry, selected: session.selectedPlayer,
            song: song, instrument: instrument, isFooter: isFooter
        )
        // Web `InstrumentCard` `entryRow`: a 48 pt row, the player's purple (the one
        // leaderboard row design, operator batch 7.4), with the drill-down chevron inside
        // the row like the Solo chart; an entry of the preview's group card (#381).
        let content = HStack(spacing: 8) {
            SongLeaderboardEntryRow(
                entry: entry, isPlayer: highlighted,
                currentSeason: session.catalogCurrentSeason
            )
            // Anonymous rows keep the chevron's width so their score column lines up.
            Image(systemName: "chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(FestivalText.deemphasized)
                .opacity(route == nil ? 0 : 1)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: LeaderboardRowMetrics.minHeight)
        .modifier(RankingRowSurface(isSelected: highlighted))
        .contentShape(Rectangle())
        if let route {
            // The footer row's full board opens in the trailing pane where Song Detail
            // can split; a player's profile always pushes.
            ListDetailLink(value: route) { content }
                .festivalRowButtonStyle()
                .accessibilityHint(SongPreviewSpotlightPolicy.hint(for: route))
        } else {
            // Anonymous rows have no profile to open.
            content
        }
    }

    /// Refresh one chart only when visible or after an explicit retry.
    private func load() async {
        let requested = requestKey
        let isBackground = InPlaceRefreshTask.isBackground
        loadGeneration += 1
        let generation = loadGeneration
        if !isBackground { state = .loading }
        do {
            let payload = try await session.leaderboard(
                songId: song.songId, instrument: instrument,
                page: 1, top: 10, leeway: requested.leeway, purpose: .preview
            )
            try Task.checkCancellation()
            guard requested == requestKey, loadGeneration == generation else { return }
            state = .loaded(payload)
            loadedKey = requested
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled, requested == requestKey, loadGeneration == generation else { return }
            if isBackground, loadedKey == requested, case .loaded = state { return }
            if let error = error as? OfflineRoutingError { state = .unavailable(.offlineUnavailable(error.unavailability)) }
            else { state = .failed(error.localizedDescription) }
        }
    }

    private func leewayNote(_ count: Int) -> some View {
        Text("Showing \(count) valid scores from offline Top 10. Reconnect for more filtered scores.")
            .font(.footnote)
            .foregroundStyle(FestivalText.primary)
            .accessibilityIdentifier("fst.song-detail.leeway-note.\(instrument.rawValue)")
    }
}

// MARK: - Spotlight policy

/// Which preview rows belong to the selected player (web `InstrumentCard` spotlight).
enum SongPreviewSpotlightPolicy {
    /// Whether a top-ten row is the selected player's (case-insensitive account match).
    ///
    /// - Parameters:
    ///   - entry: Preview row.
    ///   - selected: Current selected player, if any.
    /// - Returns: True for the selected player's own row.
    static func isSelected(_ entry: LeaderboardEntry, selected: SelectedPlayerIdentity?) -> Bool {
        guard let selected else { return false }
        return entry.accountId.caseInsensitiveCompare(selected.accountId) == .orderedSame
    }

    /// Where tapping a preview row goes, mirroring the web `InstrumentCard` links:
    /// a top-ten row opens that player's profile (the selected player's own row opens
    /// Statistics, like `getPlayerRoute`); the selected player's footer row opens the
    /// full chart at the page that contains their rank with their row brought into
    /// view (web `navToPlayer`). The band previews follow the same rule
    /// (``SelectedRowAction``, issue #307).
    ///
    /// - Parameters:
    ///   - entry: Tapped preview row.
    ///   - selected: Current selected player, if any.
    ///   - song: Song whose chart is previewed.
    ///   - instrument: Previewed chart.
    ///   - isFooter: The row is the selected player's footer after the top ten.
    /// - Returns: The route to push, or nil for an anonymous row with no account.
    static func route(
        for entry: LeaderboardEntry, selected: SelectedPlayerIdentity?,
        song: Song, instrument: Instrument, isFooter: Bool
    ) -> AppRoute? {
        guard !entry.accountId.isEmpty else { return nil }
        if isFooter, case let .jump(page) = SelectedRowAction.preview(
            rank: entry.rank, isAppended: true, pageSize: 25
        ) {
            return .songLeaderboard(song, instrument, page, focusSelected: true)
        }
        if isFooter || isSelected(entry, selected: selected) { return .statistics }
        return .player(accountId: entry.accountId, displayName: entry.displayName)
    }

    /// Spoken hint naming where a preview row's button goes.
    ///
    /// - Parameter route: Route from ``route(for:selected:song:instrument:isFooter:)``.
    /// - Returns: A short VoiceOver hint.
    static func hint(for route: AppRoute) -> String {
        switch route {
        case .statistics: "Opens your statistics"
        case .songLeaderboard: "Jumps to your position in the full leaderboard"
        default: "Opens player profile"
        }
    }

    /// The selected player's own row to append after the top ten, when they have a
    /// ranked score on this chart that the top ten does not already show.
    ///
    /// - Parameters:
    ///   - selected: Current selected player, if any.
    ///   - score: Their score on this song/instrument from the loaded score index.
    ///   - displayed: Top-ten rows already shown.
    /// - Returns: A synthesized row, or nil.
    static func footerEntry(
        selected: SelectedPlayerIdentity?, score: PlayerScore?, displayed: [LeaderboardEntry]
    ) -> LeaderboardEntry? {
        guard let selected, let score, let rank = score.rank, rank > 10, score.score > 0,
              !displayed.contains(where: { isSelected($0, selected: selected) }) else {
            return nil
        }
        return LeaderboardEntry(
            accountId: selected.accountId, displayName: selected.displayName,
            score: score.score, rank: rank, localRank: nil,
            accuracy: score.accuracy, isFullCombo: score.isFullCombo,
            stars: score.stars, season: score.season, difficulty: score.difficulty
        )
    }
}
