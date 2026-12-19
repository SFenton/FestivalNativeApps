import SwiftUI
import FestivalCore
import FestivalDesign

// MARK: - InstrumentStatsCard

/// One played instrument's stat cards: the profile's tiles plus three global-rank
/// tiles (Global Rank, Total Score, Percentile) from the pure rankings-board read
/// `GET /api/rankings/{instrument}/{accountId}` (never player-stats; see
/// `.agents/pages/player-profile/ios.md`). Each tile is its own card (web `StatBox`);
/// there is no card around the grid.
///
/// The page normally reads the ranking before it shows anything (`preloaded`, web
/// `PlayerPage` waits for its ranking queries), so the tiles open final. Without a
/// preload, or on Retry, the rank tiles are redacted placeholders while the read is in
/// flight, so its arrival changes values, not the grid's height.
struct InstrumentStatsCard: View {
    let session: FestivalSession
    let accountId: String
    let instrument: Instrument
    /// Profile tiles, before the rank tiles.
    let tiles: [StatTile]
    /// The page's rule for which links may be drawn (see `PlayerProfileContent.tileLink`).
    let linkFilter: (PlayerStatLink?) -> PlayerStatLink?
    let onSelect: (PlayerStatLink) -> Void
    var linkState: ((PlayerStatLink?) -> TileLinkState)?
    var expectedPublicationId: Int?

    /// Provenance carried alongside an available instrument ranking read so cards can
    /// surface stale or mismatched-publication ranks rather than presenting them as current.
    struct RankProvenance: Equatable, Sendable {
        let publicationId: Int?
        let observedPublicationId: Int
        let isStale: Bool
        let publicationMismatch: Bool

        static let current = RankProvenance(
            publicationId: nil, observedPublicationId: 0, isStale: false, publicationMismatch: false
        )

        /// True when the rank is stale or came from a different publication than the profile.
        var needsDisclosure: Bool { isStale || publicationMismatch }

        /// Canonical disclosure copy and SF Symbol when the rank is not current with the profile.
        var disclosure: (message: String, symbol: String)? {
            guard needsDisclosure else { return nil }
            if publicationMismatch {
                return ("Global rank is from a different publication and will update when synced.", "arrow.triangle.2.circlepath")
            }
            return (OfflineDisclosure.label(.scores, publicationId: publicationId), "wifi.slash")
        }

        /// Canonical disclosure for a Leaderboards / Full Rankings selected-player spotlight
        /// compared against the visible board's publication.
        static func spotlightDisclosure(
            for payload: PlayerInstrumentRankingPayload,
            boardPublicationId: Int?,
            isOffline: Bool
        ) -> (message: String, symbol: String, publicationMismatch: Bool)? {
            let mismatch: Bool
            if payload.state == .unranked {
                if case let .verified(id) = payload.negativeProvenance {
                    mismatch = boardPublicationId.map { $0 > 0 && id != $0 } ?? false
                } else { mismatch = true }
            } else {
                mismatch = boardPublicationId.map { $0 > 0 && payload.observedPublicationId > 0 && payload.observedPublicationId != $0 } ?? false
            }
            guard payload.isStale || mismatch else { return nil }
            if mismatch {
                let message = payload.state == .unranked
                    ? "Your rank status is paused because it came from a different publication than this board."
                    : "Your rank is from a different publication than this board and will update when synced."
                return (
                    message,
                    isOffline ? "wifi.slash" : "arrow.triangle.2.circlepath",
                    true
                )
            }
            return (OfflineDisclosure.label(.scores, publicationId: payload.publicationId), "wifi.slash", false)
        }
    }

    /// The ranking read's states (also the page's preload result).
    enum Phase {
        case loading
        case unranked(provenance: RankProvenance = .current)
        case available(PlayerInstrumentRanking, provenance: RankProvenance = .current)
        case failed(String)

        /// Whether the read finished (a failure retries on the next appearance).
        var isFinished: Bool {
            switch self {
            case .unranked, .available: true
            case .loading, .failed: false
            }
        }

        /// Provenance attached to a finished ranking read (available or unranked), if any.
        var provenance: RankProvenance? {
            switch self {
            case let .available(_, provenance), let .unranked(provenance): provenance
            case .loading, .failed: nil
            }
        }
    }

    private struct LoadKey: Hashable {
        let accountId: String
        let instrument: Instrument
        let retry: Int

    }

    @State private var phase: Phase
    @State private var retryRevision = 0
    /// `LoadKey` whose read finished; a reappearance with the same key (Back from a
    /// pushed page restarts `.task(id:)`) keeps the shown ranks instead of reloading.
    @State private var loadedKey: LoadKey?
    @State private var loadGeneration = 0
    @State private var lastSyncToken: SyncRefreshToken?
    /// The page already read this ranking: the first `.task` adopts it without a request.
    private let hasPreload: Bool

    /// Create the card.
    ///
    /// - Parameters:
    ///   - session: Shared app session.
    ///   - accountId: Viewed account.
    ///   - instrument: Played, Settings-visible chart.
    ///   - tiles: Profile tiles before the rank tiles.
    ///   - preloaded: The page's finished ranking read, if any.
    ///   - linkFilter: The page's rule for drawable links.
    ///   - onSelect: Follows a tapped link.
    init(
        session: FestivalSession, accountId: String, instrument: Instrument, tiles: [StatTile],
        preloaded: Phase? = nil,
        expectedPublicationId: Int? = nil,
        linkFilter: @escaping (PlayerStatLink?) -> PlayerStatLink?,
        onSelect: @escaping (PlayerStatLink) -> Void,
        linkState: ((PlayerStatLink?) -> TileLinkState)? = nil
    ) {
        self.session = session
        self.accountId = accountId
        self.instrument = instrument
        self.tiles = tiles
        self.expectedPublicationId = expectedPublicationId
        self.linkFilter = linkFilter
        self.onSelect = onSelect
        self.linkState = linkState
        _phase = State(initialValue: preloaded ?? .loading)
        if case .loading? = preloaded { hasPreload = false } else { hasPreload = preloaded != nil }
    }

    private var loadKey: LoadKey {
        LoadKey(
            accountId: accountId, instrument: instrument, retry: retryRevision,
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PlayerStatGrid(tiles: tiles + rankTiles, scope: instrument.rawValue, onSelect: onSelect, linkState: linkState)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("fst.player.global-rank.\(instrument.rawValue).\(phaseIdentifier)")
            if let disclosure = phase.provenance?.disclosure {
                FreshnessDisclosure(message: disclosure.message, symbol: disclosure.symbol)
                    .accessibilityIdentifier("fst.player.global-rank.\(instrument.rawValue).stale")
            }
            if case let .failed(message) = phase {
                HStack(spacing: 8) {
                    Text("Global rank unavailable: \(message)")
                        .font(.caption)
                        .foregroundStyle(FestivalText.primary)
                    Button("Retry") { retryRevision += 1 }
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 4)
                // `.contain` first, or the identifier replaces the text's and Retry's (#463).
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("fst.player.global-rank.\(instrument.rawValue).error")
            }
        }
        .task(id: session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .songs, .offlineData])) {
            let token = session.syncToken(for: [.publication, .selectedPlayerScores, .selectedBandScores, .songs, .offlineData])
            guard let previous = lastSyncToken else {
                lastSyncToken = token
                return
            }
            guard previous != token else { return }
            lastSyncToken = token
            await InPlaceRefreshTask.run { await load(resetting: false) }
        }
        .task(id: loadKey) {
            guard loadedKey != loadKey else { return }
            let key = loadKey
            // The page's preload stands in for the first read (success or failure);
            // Retry and a new publication still read again.
            if hasPreload, loadedKey == nil, retryRevision == 0 {
                loadedKey = key
                return
            }
            await load(resetting: loadedKey?.accountId != key.accountId)
            if !Task.isCancelled, loadFinished { loadedKey = key }
        }
    }

    private var phaseIdentifier: String { PlayerProfileTiles.rankPhaseIdentifier(phase) }

    private var loadFinished: Bool { phase.isFinished }

    // MARK: Rank tiles

    /// Global Rank (links to the full Total Score rankings, like the web's rank card),
    /// Total Score and a rank-derived percentile; placeholders while loading and em
    /// dashes when unranked or failed, so the grid keeps its shape in every state.
    private var rankTiles: [StatTile] {
        PlayerProfileTiles.rank(phase, instrument: instrument, link: linkFilter)
    }

    // MARK: Load

    /// Read the pure per-instrument rankings-board row, never player-stats.
    ///
    /// - Parameter resetting: Show placeholders first (a different account); a reload
    ///   for the same account (retry, new publication) keeps the old values until the
    ///   new ones arrive.
    private func load(resetting: Bool) async {
        let key = loadKey
        let isBackground = InPlaceRefreshTask.isBackground
        loadGeneration += 1
        let generation = loadGeneration
        if (resetting || !loadFinished) && !isBackground { phase = .loading }
        do {
            let payload = try await session.playerInstrumentRanking(instrument: instrument, accountId: accountId)
            try Task.checkCancellation()
            guard loadGeneration == generation, loadKey == key else { return }
            phase = ProfileExtrasLoader.rankPhase(.success(payload), expectedPublicationId: expectedPublicationId) ?? .unranked()
            loadedKey = key
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            guard !Task.isCancelled, loadGeneration == generation, loadKey == key else { return }
            if isBackground, loadedKey == key, loadFinished { return }
            phase = .failed(error.localizedDescription)
        }
    }
}
