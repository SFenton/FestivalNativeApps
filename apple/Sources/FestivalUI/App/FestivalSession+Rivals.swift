import Foundation
import FestivalCore

/// Rivals/Compete reads for the selected player.
///
/// Rivals share the client's publication observation and retained-response policy. The
/// session continues to own score/profile selection revision, not raw request headers.
extension FestivalSession {
    /// The currently selected player's account ID, if any.
    ///
    /// - Throws: `FestivalAPIError.invalidSelectedProfile` when no player is selected,
    ///   so call sites can surface the same "choose a profile" messaging as other
    ///   player-only reads instead of a generic nil-unwrap crash.
    private func requireSelectedAccountId() throws -> String {
        guard let selectedPlayer else {
            throw FestivalAPIError.invalidSelectedProfile
        }
        return selectedPlayer.accountId
    }

    /// Rivals sharing songs with the selected player on one instrument.
    ///
    /// - Parameter instrument: Solo chart scope.
    /// - Returns: Rivals ahead of and behind the player.
    /// - Throws: No selected player, or a `RivalsAPIError`/transport failure.
    func rivalsList(instrument: Instrument) async throws -> RivalsListResponse {
        let account = try requireSelectedAccountId()
        let request = OfflineReadRequest.rivals(accountId: account)
        let decision = await offlineRoute(request, selected: true)
        if case .local = decision.route, let all = try await dataRouter.document(RivalsAllResponse.self, key: "p:\(account)", artifact: "p.rivals_all"),
           let list = RivalDetailFallback.list(from: all, scope: instrument.rawValue) { return list }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request, selected: true)
        return try await routedLive(fallback: offlineFallback(decision), local: {
            guard let all = try await self.dataRouter.document(RivalsAllResponse.self, key: "p:\(account)", artifact: "p.rivals_all") else { return nil }
            return RivalDetailFallback.list(from: all, scope: instrument.rawValue)
        }) { try await self.client().rivalsList(accountId: account, instrument: instrument) }
    }

    /// A cross-instrument "combo" or Pro Drums family scope's rivals for the
    /// selected player (`RivalCombo.deriveScope`).
    ///
    /// - Parameter token: `RivalComboScope.token`.
    /// - Returns: Rivals ahead of and behind the player under this scope.
    /// - Throws: No selected player, or a `RivalsAPIError`/transport failure.
    func rivalsComboList(token: String) async throws -> RivalsListResponse {
        let account = try requireSelectedAccountId()
        let request = OfflineReadRequest.rivals(accountId: account)
        let decision = await offlineRoute(request, selected: true)
        if case .local = decision.route, let all = try await dataRouter.document(RivalsAllResponse.self, key: "p:\(account)", artifact: "p.rivals_all"),
           let list = RivalDetailFallback.list(from: all, scope: token) { return list }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request, selected: true)
        return try await routedLive(fallback: offlineFallback(decision), local: {
            guard let all = try await self.dataRouter.document(RivalsAllResponse.self, key: "p:\(account)", artifact: "p.rivals_all") else { return nil }
            return RivalDetailFallback.list(from: all, scope: token)
        }) { try await self.client().rivalsComboList(accountId: account, token: token) }
    }

    /// One scope's shared-song comparison against a rival, sent in the web's
    /// `getRivalDetail` shape (`limit=0&sort=closest[&allowLiveFallback=true]`).
    ///
    /// - Parameters:
    ///   - token: A solo instrument raw value, hex combo ID or `pro_drums`.
    ///   - rivalId: Target rival's account ID.
    ///   - allowLiveFallback: Whether the service may compute samples for an
    ///     untracked rival (read-only; web Find Rival).
    /// - Returns: Compared songs for this scope.
    /// - Throws: No selected player, or a `RivalsAPIError`/transport failure.
    func rivalScopeDetail(
        token: String, rivalId: String, allowLiveFallback: Bool = false
    ) async throws -> RivalDetailResponse {
        let accountId = try requireSelectedAccountId()
        let request = OfflineReadRequest.rivalDetail(accountId: accountId, rivalId: rivalId)
        let decision = await offlineRoute(request, selected: true)
        if case .local = decision.route, let all = try await dataRouter.document(RivalsAllResponse.self, key: "p:\(accountId)", artifact: "p.rivals_all") {
            let songInfo = await rivalSongInfoLookup()
            if let detail = RivalDetailFallback.detail(from: all, rivalId: rivalId, scopes: [token], songInfo: songInfo) { return detail }
        }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request, selected: true)
        let local = { [self] () async throws -> RivalDetailResponse? in
            guard let all = try await dataRouter.document(RivalsAllResponse.self, key: "p:\(accountId)", artifact: "p.rivals_all") else { return nil }
            let songInfo = await self.rivalSongInfoLookup()
            return RivalDetailFallback.detail(from: all, rivalId: rivalId, scopes: [token], songInfo: songInfo)
        }
        if let instrument = RivalDetailScopes.soloInstrument(forToken: token) {
            return try await routedLive(fallback: offlineFallback(decision), local: local) { try await self.client().rivalDetail(
                accountId: accountId, instrument: instrument, rivalId: rivalId,
                allowLiveFallback: allowLiveFallback
            ) }
        }
        return try await routedLive(fallback: offlineFallback(decision), local: local) { try await self.client().rivalComboDetail(
            accountId: accountId, token: token, rivalId: rivalId, allowLiveFallback: allowLiveFallback
        ) }
    }

    /// A rival's comparison merged across one or more scopes, ported from the
    /// web's `fetchCombinedRivalDetail`: a failed scope is dropped, and the read
    /// throws only when every scope failed.
    ///
    /// - Parameters:
    ///   - scopes: Scope tokens from `RivalDetailScopes.tokens(for:visible:)`.
    ///   - rivalId: Target rival's account ID.
    ///   - allowLiveFallback: Passed to every scope read.
    /// - Returns: The union of compared songs across the scopes.
    /// - Throws: No selected player, or the first scope's failure when all failed.
    func combinedRivalDetail(
        scopes: [String], rivalId: String, allowLiveFallback: Bool = false
    ) async throws -> RivalDetailResponse {
        var unique: [String] = []
        for scope in scopes where !unique.contains(scope) { unique.append(scope) }
        guard !unique.isEmpty else { throw FestivalAPIError.invalidResource }
        // Sequential rather than concurrent: at most three scopes, and this keeps
        // every call on the session's MainActor isolation.
        var succeeded: [RivalDetailResponse] = []
        var firstError: Error?
        for scope in unique {
            do {
                succeeded.append(try await rivalScopeDetail(
                    token: scope, rivalId: rivalId, allowLiveFallback: allowLiveFallback
                ))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        guard let merged = RivalDetailResponse.combined(succeeded, scopes: unique) else {
            throw firstError ?? FestivalAPIError.invalidResponse
        }
        if merged.songs.isEmpty, let firstError {
            throw firstError
        }
        return merged
    }

    /// Resolve a rival detail read for a typed `RivalScope`, with the same scope
    /// and query as the web (`RivalDetailScopes`), so the app reuses
    /// the responses the service keeps for the web during a publish.
    ///
    /// Shared by `RivalDetailScreen`, `RivalryScreen` and the dual-screen
    /// rivalry pane, so a pushed `AppRoute.rivalDetail`/`.rivalry` resolves its
    /// optional scope identically. If the detail endpoint answers 503 while the
    /// service publishes, the comparison is rebuilt from the precomputed
    /// `/rivals/all` samples (`RivalDetailFallback`). When that response has
    /// nothing for this rival, the original error is rethrown for the retry state.
    ///
    /// - Parameters:
    ///   - scope: The route's carried scope, or `nil` (Find Rival, deep link).
    ///   - rivalId: Target rival's account ID.
    ///   - visibleInstruments: Settings-visible instruments, used to derive the
    ///     Settings scope(s) for Common Rivals and `nil` scopes.
    /// - Returns: Compared songs for the resolved scope.
    /// - Throws: No selected player, or a `RivalsAPIError`/transport failure.
    func rivalDetail(
        forScope scope: RivalScope?, rivalId: String, visibleInstruments: [Instrument]
    ) async throws -> RivalDetailResponse {
        if case let .leaderboard(instrumentRaw, rankBy) = scope,
           let instrument = Instrument(rawValue: instrumentRaw) {
            do {
                return try await leaderboardRivalDetail(instrument: instrument, rivalId: rivalId, rankBy: rankBy)
            } catch let error as FestivalAPIError {
                switch error {
                case .publicReadFrozen, .unavailable:
                    if let fallback = await leaderboardFallbackDetail(
                        instrument: instrument, rivalId: rivalId, allowLiveSongDetail: false
                    ) {
                        return fallback
                    }
                default:
                    break
                }
                throw error
            } catch let error as URLError where error.code == .timedOut {
                if let fallback = await leaderboardFallbackDetail(
                    instrument: instrument, rivalId: rivalId, allowLiveSongDetail: true
                ) {
                    return fallback
                }
                throw error
            }
        }
        let scopes = RivalDetailScopes.tokens(for: scope, visible: visibleInstruments)
        do {
            return try await combinedRivalDetail(
                scopes: scopes, rivalId: rivalId,
                allowLiveFallback: RivalDetailScopes.allowsLiveFallback(for: scope)
            )
        } catch let error as FestivalAPIError {
            switch error {
            case .publicReadFrozen, .unavailable:
                if let fallback = await publishFallbackDetail(rivalId: rivalId, scopes: scopes) {
                    return fallback
                }
            default:
                break
            }
            throw error
        }
    }

    /// Fallback for a frozen or timed-out leaderboard-rival detail read.
    ///
    /// Uses `/rivals/all` samples for the same instrument when present, and on a
    /// non-frozen timeout falls back to the faster per-instrument song-rival
    /// detail read. Never returns an empty response, so a rival who is only a
    /// leaderboard neighbor keeps the honest retry state instead of showing
    /// "No Shared Songs".
    ///
    /// - Parameters:
    ///   - instrument: Solo chart scope.
    ///   - rivalId: Target rival's account ID.
    ///   - allowLiveSongDetail: Whether to try the live song-rival detail read
    ///     when `/rivals/all` has no samples for this instrument.
    /// - Returns: A non-empty comparison, or `nil` when no fallback has songs.
    private func leaderboardFallbackDetail(
        instrument: Instrument, rivalId: String, allowLiveSongDetail: Bool
    ) async -> RivalDetailResponse? {
        if let fallback = await publishFallbackDetail(rivalId: rivalId, scopes: [instrument.rawValue]),
           !fallback.songs.isEmpty {
            return fallback
        }
        if allowLiveSongDetail,
           let detail = try? await rivalScopeDetail(
               token: instrument.rawValue, rivalId: rivalId, allowLiveFallback: true
           ),
           !detail.songs.isEmpty {
            return detail
        }
        return nil
    }

    /// Rebuild a detail from `/rivals/all` while the detail endpoint is frozen.
    ///
    /// Resolves song title and artist from the committed or live catalogue so
    /// offline and fallback rival song cards never fall back to raw song GUIDs.
    private func rivalSongInfoLookup() async -> (String) -> (title: String, artist: String)? {
        let songs: [Song]
        if let committed = committedCatalogPayload?.catalog.songs, !committed.isEmpty {
            songs = committed
        } else {
            songs = (try? await catalog())?.catalog.songs ?? []
        }
        let info = Dictionary(
            songs.map { ($0.songId.lowercased(), (title: $0.title, artist: $0.artist)) },
            uniquingKeysWith: { first, _ in first }
        )
        return { songId in info[songId.lowercased()] }
    }

    /// Rebuild a rival detail from `rivalsAll` when live detail falls behind a publication.
    ///
    /// - Parameters:
    ///   - rivalId: Target rival's account ID.
    ///   - scopes: Scope tokens the detail read asked for.
    /// - Returns: The rebuilt detail, or `nil` when unavailable.
    private func publishFallbackDetail(rivalId: String, scopes: [String]) async -> RivalDetailResponse? {
        guard let accountId = try? requireSelectedAccountId(),
              let all = try? await client().rivalsAll(accountId: accountId) else {
            return nil
        }
        let songInfo = await rivalSongInfoLookup()
        return RivalDetailFallback.detail(from: all, rivalId: rivalId, scopes: scopes, songInfo: songInfo)
    }

    /// One instrument's global-leaderboard rivals for the selected player.
    ///
    /// - Parameters:
    ///   - instrument: Solo chart scope.
    ///   - rankBy: Ranking metric.
    /// - Returns: Neighbors on the instrument's global leaderboard.
    /// - Throws: No selected player, or a `RivalsAPIError`/transport failure.
    func leaderboardRivals(
        instrument: Instrument, rankBy: RivalRankMetric = .totalscore
    ) async throws -> LeaderboardRivalsListResponse {
        let account = try requireSelectedAccountId()
        let request = OfflineReadRequest.rivalsLeaderboard(accountId: account)
        let decision = await offlineRoute(request, selected: true)
        if case .local = decision.route, let list = try await dataRouter.selectedLeaderboardRivals(account, instrument: instrument, metric: rankBy) { return list }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request, selected: true)
        return try await routedLive(fallback: offlineFallback(decision), local: {
            try await self.dataRouter.selectedLeaderboardRivals(account, instrument: instrument, metric: rankBy)
        }) { try await self.client().leaderboardRivals(accountId: account, instrument: instrument, rankBy: rankBy) }
    }

    /// One leaderboard rival's head-to-head comparison on one instrument.
    ///
    /// - Parameters:
    ///   - instrument: Solo chart scope.
    ///   - rivalId: Target rival's account ID.
    ///   - rankBy: Ranking metric.
    ///   - sort: `closest`, `they_lead` or `you_lead`.
    /// - Returns: Compared songs for this instrument.
    /// - Throws: No selected player, or a `RivalsAPIError`/transport failure.
    func leaderboardRivalDetail(
        instrument: Instrument, rivalId: String,
        rankBy: RivalRankMetric = .totalscore, sort: String = "closest"
    ) async throws -> RivalDetailResponse {
        let account = try requireSelectedAccountId()
        let request = OfflineReadRequest.rivalDetail(accountId: account, rivalId: rivalId)
        let decision = await offlineRoute(request, selected: true)
        if case .local = decision.route, let all = try await dataRouter.document(RivalsAllResponse.self, key: "p:\(account)", artifact: "p.rivals_all") {
            let songInfo = await rivalSongInfoLookup()
            if let detail = RivalDetailFallback.detail(from: all, rivalId: rivalId, scopes: [instrument.rawValue], songInfo: songInfo) { return detail }
        }
        if case let .unavailable(issue) = decision.route { throw OfflineRoutingError.unavailable(issue) }
        try guardOfflineMiss(request, selected: true)
        return try await routedLive(fallback: offlineFallback(decision), local: {
            guard let all = try await self.dataRouter.document(RivalsAllResponse.self, key: "p:\(account)", artifact: "p.rivals_all") else { return nil }
            let songInfo = await self.rivalSongInfoLookup()
            return RivalDetailFallback.detail(from: all, rivalId: rivalId, scopes: [instrument.rawValue], songInfo: songInfo)
        }) { try await self.client().leaderboardRivalDetail(
            accountId: account, instrument: instrument, rivalId: rivalId,
            rankBy: rankBy, sort: sort
        ) }
    }
}
