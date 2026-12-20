import Foundation

// MARK: - Routing input

/// The committed offline boundary shared by routing and page controls.
public enum OfflineSyncLimits {
    public static let topN = 200
    public static let songTopN = 10
    public static let songOverflowCap = 30
    public static let leaderboardPageSize = 25
    public static let maxOfflinePage = 8
}

/// Full song boards require the service; previews can use a committed Top 10.
public enum SongBoardPurpose: Equatable, Sendable { case preview, full }

/// The settings and committed publication for one routable domain.
public struct OfflineRoutingDomainState: Equatable, Sendable {
    public let enabled: Bool
    public let committedPublicationId: Int?
    public let soloInstruments: Set<Instrument>?

    public init(enabled: Bool, committedPublicationId: Int? = nil, soloInstruments: Set<Instrument>? = nil) {
        self.enabled = enabled
        self.committedPublicationId = committedPublicationId
        self.soloInstruments = soloInstruments
    }
}

/// The selected subject that supplies a derived Suggestions read.
public enum OfflineSuggestionsSubject: Equatable, Hashable, Sendable {
    case player(accountId: String)
    case band(bandId: String)
}

/// All read requests that can cross the live/committed boundary.
public enum OfflineReadRequest: Equatable, Sendable {
    case catalog
    case selectedPlayerScores(accountId: String)
    case selectedBandScores(bandId: String)
    case songSoloBoard(songId: String, instrument: Instrument, page: Int, pageSize: Int, leeway: Double?, purpose: SongBoardPurpose = .full)
    case songBandBoard(songId: String, bandType: BandType, combo: String? = nil, page: Int, pageSize: Int, purpose: SongBoardPurpose = .full)
    case globalRankings(scope: RankingScope, rankBy: String, page: Int, pageSize: Int)
    case globalRankingsOverview
    case playerRankRow(scope: RankingScope, accountId: String, rankBy: String)
    case bandRankings(bandType: BandType, comboId: String?, rankBy: String, page: Int, pageSize: Int)
    case playerProfile(accountId: String)
    case selectedPlayerRanking(accountId: String)
    case playerRankHistory(accountId: String)
    case playerScoreHistory(accountId: String, songId: String?, instrument: Instrument?)
    case playerBands(accountId: String)
    case bandProfile(bandId: String, bandType: BandType?, teamKey: String?)
    case bandRankHistory(bandId: String)
    case bandSongExtremes(bandId: String)
    case bandSongRows(bandId: String, comboId: String?)
    case rivals(accountId: String)
    case rivalsLeaderboard(accountId: String)
    case rivalDetail(accountId: String, rivalId: String)
    case rivalry(accountId: String, rivalId: String)
    case suggestions(OfflineSuggestionsSubject)
    case notifications(accountId: String)
    case shop, playerSearch, bandSearch, pathImage, feedbackSubmit

    /// The owning settings domain; profile summaries instead derive their own availability.
    public func domain(isSelectedSubject: Bool) -> SyncDomainID? {
        switch self {
        case .catalog, .shop: .songs
        case .selectedPlayerScores, .selectedBandScores, .selectedPlayerRanking, .playerRankHistory, .playerScoreHistory,
             .playerBands, .bandRankHistory, .bandSongExtremes, .bandSongRows, .notifications: .selectedProfileScores
        case .playerProfile, .bandProfile: isSelectedSubject ? .selectedProfileScores : nil
        case let .songSoloBoard(_, _, _, _, _, purpose): purpose == .full ? nil : .topSongLeaderboards
        case let .songBandBoard(_, _, combo, _, _, purpose): purpose == .full || combo?.isEmpty == false ? nil : .topSongLeaderboards
        case .globalRankings, .globalRankingsOverview, .playerRankRow, .bandRankings: .topGlobalLeaderboards
        case .rivals, .rivalsLeaderboard, .rivalDetail, .rivalry: .selectedProfileRivals
        case .suggestions: .offlineSuggestions
        case .playerSearch, .bandSearch, .pathImage, .feedbackSubmit: nil
        }
    }

    /// The canonical copy surface, when this request can be explicitly synced.
    public func surface(isSelectedSubject: Bool) -> OfflineSyncSurface? {
        switch self {
        case .playerProfile, .bandProfile: isSelectedSubject ? .selectedProfileScores : .globalLeaderboards
        default: domain(isSelectedSubject: isSelectedSubject).flatMap { domain in
            OfflineSyncSurface.allCases.first { $0.domain == domain }
        }
        }
    }

    public var isProfile: Bool {
        if case .playerProfile = self { return true }
        if case .bandProfile = self { return true }
        return false
    }

    public var isProfileDetail: Bool {
        switch self {
        case .selectedPlayerRanking, .playerRankHistory, .playerScoreHistory, .playerBands, .notifications,
             .bandRankHistory, .bandSongExtremes, .bandSongRows: true
        default: false
        }
    }

    var detail: OfflineProfileDetailKind? {
        switch self {
        case .playerRankHistory: .rankHistory
        case .playerBands: .playerBands
        case .bandRankHistory: .bandRankHistory
        case .bandSongExtremes: .bandExtremes
        default: nil
        }
    }

    public var page: (page: Int, size: Int)? {
        switch self {
        case let .songSoloBoard(_, _, page, size, _, _), let .songBandBoard(_, _, _, page, size, _),
             let .globalRankings(_, _, page, size), let .bandRankings(_, _, _, page, size): (page, size)
        default: nil
        }
    }

    /// Required subject document keys. A profile needs its full selected pack.
    public var requiredArtifacts: Set<String> {
        switch self {
        case .selectedPlayerScores: ["p.scores"]
        case .selectedBandScores, .bandSongRows: ["b.song_rows"]
        case .playerProfile: ["p.scores", "p.rankings", "p.rank_history", "p.bands"]
        case .selectedPlayerRanking: ["p.rankings"]
        case .playerRankHistory: ["p.rank_history"]
        case .playerScoreHistory: ["p.score_history"]
        case .playerBands: ["p.bands"]
        case .notifications: ["p.notifications"]
        case .bandProfile: ["b.profile", "b.song_rows", "b.rank_history", "b.extremes"]
        case .bandRankHistory: ["b.rank_history"]
        case .bandSongExtremes: ["b.extremes"]
        case .rivals, .rivalDetail, .rivalry: ["p.rivals_all"]
        case .rivalsLeaderboard: ["p.rivals_lb"]
        case .suggestions(.player): ["p.scores"]
        case .suggestions(.band): ["b.song_rows"]
        default: []
        }
    }
}

/// Pure observations needed to choose local, summary or live data.
public struct OfflineRoutingInput: Equatable, Sendable {
    public let connectivity: SyncConnectivityState
    public let domains: [SyncDomainID: OfflineRoutingDomainState]
    public let liveObservedPublicationId: Int?
    public let pendingPublicationId: Int?
    public let activeCatalogPublicationId: Int?
    public let isSelectedSubject: Bool
    public let presence: OfflineEntityPresence
    public let boardCoverage: OfflineBoardCoverage?
    public let topN: Int
    public let pageSize: Int

    public init(connectivity: SyncConnectivityState, domains: [SyncDomainID: OfflineRoutingDomainState] = [:],
                liveObservedPublicationId: Int? = nil, pendingPublicationId: Int? = nil,
                activeCatalogPublicationId: Int? = nil, isSelectedSubject: Bool = false,
                presence: OfflineEntityPresence = .absent, boardCoverage: OfflineBoardCoverage? = nil,
                topN: Int = OfflineSyncLimits.topN, pageSize: Int = OfflineSyncLimits.leaderboardPageSize) {
        self.connectivity = connectivity
        self.domains = domains
        self.liveObservedPublicationId = liveObservedPublicationId
        self.pendingPublicationId = pendingPublicationId
        self.activeCatalogPublicationId = activeCatalogPublicationId
        self.isSelectedSubject = isSelectedSubject
        self.presence = presence
        self.boardCoverage = boardCoverage
        self.topN = topN
        self.pageSize = pageSize
    }
}

/// Profile details that have an explicit calm offline explanation.
public enum OfflineProfileDetailKind: Equatable, Sendable {
    case rankHistory, playerBands, bandRankHistory, bandExtremes, soloSongLeaderboard, bandSongLeaderboard

    public var message: String {
        switch self {
        case .rankHistory, .bandRankHistory: "Rank history is available when online."
        case .playerBands: "Band memberships are available when online."
        case .bandExtremes: "Band song extremes are available when online."
        case .soloSongLeaderboard: "Song previews show the Top 10 offline. Reconnect to view the full leaderboard."
        case .bandSongLeaderboard: "Song previews show the Top 10 offline. Reconnect to view the full band leaderboard."
        }
    }
}

/// The single vocabulary used by the canonical service statuses.
public enum OfflineUnavailability: Equatable, Sendable {
    case sync(OfflineSyncAvailability)
    case beyondTopN(limit: Int, requestedPage: Int, leewayTruncated: Bool = false)
    case onlineOnly
    case publicationMismatchPaused(domain: SyncDomainID, catalogPub: Int, domainPub: Int)
    case profileDetailRequiresConnection(OfflineProfileDetailKind)

    public var title: String? {
        switch self {
        case let .sync(availability): availability.title
        case let .beyondTopN(limit, _, _): "Beyond Offline Top \(limit)"
        case .onlineOnly: ServiceIssue.offline.title
        case .publicationMismatchPaused: "Offline Data Updating"
        case .profileDetailRequiresConnection(.soloSongLeaderboard), .profileDetailRequiresConnection(.bandSongLeaderboard): "Full Leaderboard Available Online"
        case .profileDetailRequiresConnection: nil
        }

    }

    public var message: String {
        switch self {
        case let .sync(availability): availability.summarySentence
        case let .beyondTopN(limit, page, false): "Only the Top \(limit) entries are stored offline. Reconnect to view page \(page)."
        case let .beyondTopN(_, page, true): "Filtered offline scores only cover earlier pages. Reconnect to view page \(page)."
        case .onlineOnly: ServiceIssue.offline.message
        case .publicationMismatchPaused: "Synced data is from a different publication than the current Songs list and will resume once both match."
        case let .profileDetailRequiresConnection(kind): kind.message
        }
    }

    public var identifier: String? {
        switch self {
        case let .sync(availability): availability.showsOpenSettings ? OfflineSyncAccessibility.settings : nil
        case .beyondTopN: "fst.offline.boundary.view-top"
        case .profileDetailRequiresConnection(.rankHistory): "fst.player.rank-history.offline"
        case .profileDetailRequiresConnection(.playerBands): "fst.player.bands-preview.offline"
        case .profileDetailRequiresConnection(.bandRankHistory): "fst.band.rank-history.offline"
        case .profileDetailRequiresConnection(.bandExtremes): "fst.band.extremes.offline"
        case .profileDetailRequiresConnection(.soloSongLeaderboard): "fst.song-leaderboard.offline"
        case .profileDetailRequiresConnection(.bandSongLeaderboard): "fst.band-song-leaderboard.offline"
        default: nil
        }
    }

    public var symbolName: String {
        switch self {
        case let .sync(availability): availability.symbolName
        case .publicationMismatchPaused: "arrow.triangle.2.circlepath"
        default: "wifi.slash"
        }
    }
}

/// A router refusal surfaced through the same service-status vocabulary.
public enum OfflineRoutingError: Error, Equatable, Sendable {
    case unavailable(OfflineUnavailability)

    public var unavailability: OfflineUnavailability {
        switch self { case let .unavailable(value): return value }
    }
}

/// The result of a read decision; no data or HTTP behavior is performed here.
public enum OfflineRoute: Equatable, Sendable {
    public enum Fallback: Equatable, Sendable { case none, staleLocal, summary }
    case local(stale: Bool)
    case summary(inlineSyncNotice: OfflineSyncAvailability? = nil)
    case localClampedPage(Int, stale: Bool)
    case live(fallback: Fallback)
    case unavailable(OfflineUnavailability)
}

/// Ordered routing precedence, independent of platform and transport.
public enum OfflineRoutingPolicy {
    /// Resolve a read against committed data and observed publications.
    public static func route(_ request: OfflineReadRequest, _ input: OfflineRoutingInput) -> OfflineRoute {
        let domain = request.domain(isSelectedSubject: input.isSelectedSubject)
        let offline = input.connectivity == .offline
        if case .songSoloBoard(_, _, _, _, _, .full) = request { return offline ? .unavailable(.profileDetailRequiresConnection(.soloSongLeaderboard)) : .live(fallback: .none) }
        if case .songBandBoard(_, _, _, _, _, .full) = request { return offline ? .unavailable(.profileDetailRequiresConnection(.bandSongLeaderboard)) : .live(fallback: .none) }
        let surface = request.surface(isSelectedSubject: input.isSelectedSubject)
        let coverage = domain.flatMap { input.domains[$0] }
        func unavailable(_ state: OfflineUnavailability) -> OfflineRoute { offline ? .unavailable(state) : .live(fallback: .none) }
        func sync(_ domain: SyncDomainID, _ reason: OfflineSyncReason) -> OfflineRoute {
            guard let surface else { return unavailable(.onlineOnly) }
            return unavailable(.sync(.make(surface: surface, reason: reason)))
        }
        func selectedFailure(_ reason: OfflineSyncReason) -> OfflineRoute {
            if offline, request.isProfile, input.presence == .summary {
                return .summary(inlineSyncNotice: .make(surface: .selectedProfileScores, reason: reason))
            }
            return sync(.selectedProfileScores, reason)
        }
        if case .suggestions = request {
            if input.domains[.offlineSuggestions]?.enabled == false {
                return unavailable(.sync(.make(surface: .suggestions, reason: .syncDisabled(.offlineSuggestions))))
            }
            guard input.activeCatalogPublicationId != nil else {
                return unavailable(.sync(.make(surface: .suggestions, reason: .notYetSynced(.songs))))
            }
            if input.domains[.selectedProfileScores]?.enabled == false {
                return unavailable(.sync(.make(surface: .suggestions, reason: .syncDisabled(.selectedProfileScores))))
            }
            let scores = input.domains[.selectedProfileScores]?.committedPublicationId
            guard scores != nil, artifactsAvailable(request, input.presence) else {
                return unavailable(.sync(.make(surface: .suggestions, reason: .notYetSynced(.selectedProfileScores))))
            }
            let provenance = scoreProvenance(request, input, scores, offline)
            if case .unavailable = provenance { return provenance }
            if case .live = provenance { return provenance }
            return fresh(isStale(request, input, scores), offline)
        }
        if domain == nil, !request.isProfile {
            return offline ? .unavailable(.onlineOnly) : .live(fallback: .none)
        }
        if input.isSelectedSubject, domain == .selectedProfileScores {
            if coverage?.enabled == false { return selectedFailure(.syncDisabled(.selectedProfileScores)) }
            if coverage?.committedPublicationId == nil || !artifactsAvailable(request, input.presence) {
                return selectedFailure(.notYetSynced(.selectedProfileScores))
            }
        }
        if !input.isSelectedSubject && (request.isProfile || request.isProfileDetail) {
            if input.presence == .absent { return unavailable(.onlineOnly) }
            if input.presence == .summary {
                if request.isProfile { return offline ? .summary() : .live(fallback: .summary) }
                if let detail = request.detail { return unavailable(.profileDetailRequiresConnection(detail)) }
                return unavailable(.onlineOnly)
            }
        }
        if let (page, size) = request.page {
            let limit = domain == .topSongLeaderboards ? OfflineSyncLimits.songTopN : input.topN
            if page * size > limit { return unavailable(.beyondTopN(limit: limit, requestedPage: page)) }
        }
        if request.isProfile, !input.isSelectedSubject {
            let enabled = input.domains[.topGlobalLeaderboards]?.enabled == true
                || input.domains[.topSongLeaderboards]?.enabled == true
            if !enabled { return unavailable(.onlineOnly) }
        }
        if let domain, let coverage {
            if !coverage.enabled { return sync(domain, .syncDisabled(domain)) }
            if case let .songSoloBoard(_, instrument, _, _, _, _) = request,
               let charts = coverage.soloInstruments, !charts.contains(instrument) {
                return sync(domain, .instrumentExcluded(instrument))
            }
            if coverage.committedPublicationId == nil || input.boardCoverage?.hasCommittedRow == false
                || ((domain == .selectedProfileScores || domain == .selectedProfileRivals) && !artifactsAvailable(request, input.presence)) {
                return sync(domain, .notYetSynced(domain))
            }
        } else if let domain {
            return sync(domain, .notYetSynced(domain))
        }
        let committed = coverage?.committedPublicationId
        if case .selectedPlayerScores = request { return scoreProvenance(request, input, committed, offline) }
        if case .selectedBandScores = request { return scoreProvenance(request, input, committed, offline) }
        let stale = isStale(request, input, committed)
        if stale && !offline { return .live(fallback: .staleLocal) }
        if let board = input.boardCoverage, let (page, size) = request.page {
            if board.isExhausted, page > 1, (page - 1) * size >= board.validRowCount {
                return .localClampedPage(max(1, (board.validRowCount + size - 1) / size), stale: stale)
            }
            if !(page == 1 && board.isExhausted)
                && !(board.isExhausted && (page - 1) * size < board.validRowCount)
                && !(!board.isExhausted && board.validRowCount >= page * size) {
                if offline, page == 1, case .songSoloBoard(_, _, _, _, _, .preview) = request, board.hasCommittedRow {
                    return .local(stale: stale)
                }
                let limit = domain == .topSongLeaderboards ? OfflineSyncLimits.songTopN : input.topN
                return unavailable(.beyondTopN(limit: limit, requestedPage: page, leewayTruncated: true))
            }
        }
        return fresh(stale, offline)
    }

    /// Re-evaluate a transport-failure fallback offline; truncated boards must propagate the error.
    public static func offlineFallbackPage(for request: OfflineReadRequest, from input: OfflineRoutingInput) -> Int? {
        let offline = OfflineRoutingInput(connectivity: .offline, domains: input.domains,
            liveObservedPublicationId: input.liveObservedPublicationId, pendingPublicationId: input.pendingPublicationId,
            activeCatalogPublicationId: input.activeCatalogPublicationId, isSelectedSubject: input.isSelectedSubject,
            presence: input.presence, boardCoverage: input.boardCoverage, topN: input.topN, pageSize: input.pageSize)
        switch route(request, offline) {
        case .local: return request.page?.page
        case let .localClampedPage(destination, _): return destination
        case .live, .summary, .unavailable: return nil
        }
    }

    private static func artifactsAvailable(_ request: OfflineReadRequest, _ presence: OfflineEntityPresence) -> Bool {
        guard !request.requiredArtifacts.isEmpty else { return true }
        if case let .selectedPack(artifacts) = presence {
            return request.requiredArtifacts.isSubset(of: artifacts)
        }
        return false
    }

    private static func isStale(_ request: OfflineReadRequest, _ input: OfflineRoutingInput, _ committed: Int?) -> Bool {
        let target = max(input.liveObservedPublicationId ?? 0, input.pendingPublicationId ?? 0)
        if target != 0 {
            return committed != target
        }
        if case .catalog = request { return false }
        return !SongRelatedPublicationPolicy.matchesLocalCommitted(
            catalogue: input.activeCatalogPublicationId, related: committed
        )
    }

    private static func fresh(_ stale: Bool, _ offline: Bool) -> OfflineRoute {
        stale && !offline ? .live(fallback: .staleLocal) : .local(stale: stale)
    }

    private static func scoreProvenance(_ request: OfflineReadRequest, _ input: OfflineRoutingInput, _ committed: Int?, _ offline: Bool) -> OfflineRoute {
        guard let catalog = input.activeCatalogPublicationId else {
            return offline ? .unavailable(.sync(.make(surface: .songs, reason: .notYetSynced(.songs)))) : .live(fallback: .none)
        }
        if let committed, catalog != committed {
            return offline ? .unavailable(.publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: catalog, domainPub: committed)) : .live(fallback: .none)
        }
        return fresh(isStale(request, input, committed), offline)
    }
}
