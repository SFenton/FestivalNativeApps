import Foundation
import Observation
import FestivalCore

// MARK: - Model

/// State for one search surface: global search (the Search tab or the Mac search sheet)
/// or the Profiles sheet, which searches only players and bands (``targets``, issue #600,
/// pattern `search-scopes`).
///
/// Songs filter the local catalogue as soon as it is loaded; players and bands wait for
/// the web's 250 ms debounce, then call the allowlisted account and band searches in
/// parallel whatever the scope (web `useUnifiedSearch`; the scope only filters what
/// shows), each section settling on its own. Each new query cancels the previous run
/// (the view drives ``search(session:)`` from `.task(id: query)`); generation guards
/// also reject late responses from work that ignores cancellation.
@MainActor @Observable
final class GlobalSearchModel {
    /// Load state of one result section.
    enum SectionState: Equatable {
        case idle
        case loading
        case ready
        case failed(ServiceIssue)
    }

    /// What this surface searches; fixed for its lifetime.
    let targets: GlobalSearchTargets
    /// Text in the search field.
    var query = "" {
        didSet {
            if query != oldValue { invalidate() }
        }
    }
    /// Active scope; "All" by default (HIG: start broad).
    var scope: GlobalSearchScope = .all

    private(set) var songs: [Song] = []
    private(set) var songState = SectionState.idle
    private(set) var players: [PlayerSearchResult] = []
    private(set) var playerState = SectionState.idle
    private(set) var bands: [PlayerBandEntry] = []
    private(set) var bandState = SectionState.idle
    /// Bumped to rerun the same query (keyboard Search after a failure, or a
    /// service-status automatic retry).
    private(set) var retryRevision = 0 {
        didSet { invalidate() }
    }
    private var catalogue: [Song]?
    /// Publication the catalogue was read under; a new publication reloads it.
    private var catalogueRevision: Int?
    private var catalogueSyncRevision = -1
    private var allowsNetworkSearch = true
    private var searchGeneration = 0
    private var catalogueRefreshGeneration = 0

    /// Create the state for one surface.
    ///
    /// - Parameter targets: What the surface searches (`.global` by default).
    init(targets: GlobalSearchTargets = .global) {
        self.targets = targets
    }

    /// Identity of one search run for `.task(id:)`.
    struct RunKey: Hashable {
        let query: String
        let retry: Int
    }

    /// Current run identity.
    var runKey: RunKey { RunKey(query: query, retry: retryRevision) }

    /// True once the query is long enough to search.
    var hasQuery: Bool { GlobalSearch.effectiveQuery(query) != nil }

    /// Clear the query and results (the web resets on close).
    func reset() {
        query = ""
        scope = .all
        allowsNetworkSearch = true
        invalidate()
        clearResults()
    }

    #if FST_PERF_TOUCH_DRIVER
    /// Seeds a song-only, keyless catalogue search for the in-app perf driver.
    func ukPerfPopulateSongSearch() {
        allowsNetworkSearch = false
        scope = .songs
        query = UKPerfTouchPageDefaults.searchQuery
        retryRevision &+= 1
    }

    /// Whether the perf seed still admits player or band reads.
    var ukPerfUsesNetworkSearch: Bool { allowsNetworkSearch }
    #endif

    /// Run the search again after a failure.
    func retry() {
        retryRevision += 1
    }

    /// The field's Search key was pressed: rerun a failed or empty search (issue #299,
    /// no Retry button), leaving settled results and in-flight searches alone.
    func submit() {
        guard hasQuery, GlobalSearch.submitReruns(scope: scope, outcomes: outcomes, targets: targets) else { return }
        retry()
    }

    /// One centred spinner replaces the results while a shown section is pending.
    var isSearching: Bool {
        hasQuery && GlobalSearch.isSearching(scope: scope, outcomes: outcomes, targets: targets)
    }

    /// A finished network section for the current run.
    private enum NetworkResult: Sendable {
        case players(Result<[PlayerSearchResult], any Error>)
        case bands(Result<[PlayerBandEntry], any Error>)
    }

    /// Search the surface's targets (songs, players and bands, or players and bands) for
    /// the current query.
    ///
    /// - Parameters:
    ///   - session: Shared app session (catalogue and API client).
    ///   - loadCatalogue: An optional catalogue reader; otherwise use the session's
    ///     committed or live catalogue.
    func search(session: FestivalSession, loadCatalogue: (@MainActor () async throws -> [Song])? = nil) async {
        guard !Task.isCancelled else { return }
        searchGeneration &+= 1
        let generation = searchGeneration
        guard let query = GlobalSearch.effectiveQuery(query) else {
            clearResults()
            return
        }
        if targets.searchesSongs {
            await searchSongs(query, session: session, generation: generation, loadCatalogue: loadCatalogue)
            guard isCurrent(generation) else { return }
        }
        if !allowsNetworkSearch {
            players = []
            bands = []
            playerState = .ready
            bandState = .ready
            return
        }
        playerState = .loading
        bandState = .loading
        do {
            try await Task.sleep(for: GlobalSearch.debounce)
        } catch {
            return
        }
        guard isCurrent(generation) else { return }
        let client: FestivalAPI
        do {
            client = try session.client()
        } catch {
            apply(Result<[PlayerSearchResult], any Error>.failure(error), rows: &players, state: &playerState)
            apply(Result<[PlayerBandEntry], any Error>.failure(error), rows: &bands, state: &bandState)
            return
        }
        await withTaskGroup(of: NetworkResult.self) { group in
            group.addTask {
                await .players(Self.capture {
                    try await client.searchPlayers(query: query, limit: GlobalSearch.playerLimit).results
                })
            }
            group.addTask {
                await .bands(Self.capture {
                    try await client.searchBands(query: query, pageSize: GlobalSearch.bandLimit).results
                })
            }
            for await result in group {
                guard isCurrent(generation) else { return }
                switch result {
                case let .players(outcome):
                    apply(outcome, rows: &players, state: &playerState)
                case let .bands(outcome):
                    apply(outcome, rows: &bands, state: &bandState)
                }
            }
        }
    }

    /// Run one network read, capturing its error as a value.
    private nonisolated static func capture<Row: Sendable>(
        _ read: @Sendable () async throws -> [Row]
    ) async -> Result<[Row], any Error> {
        do {
            return .success(try await read())
        } catch {
            return .failure(error)
        }
    }

    /// Settle one network section, ignoring cancellation of a superseded run.
    private func apply<Row>(
        _ outcome: Result<[Row], any Error>, rows: inout [Row], state: inout SectionState
    ) {
        switch outcome {
        case let .success(values):
            rows = values
            state = .ready
        case let .failure(error):
            if error is CancellationError { return }
            if let error = error as? URLError, error.code == .cancelled { return }
            rows = []
            state = .failed(ServiceIssue(error))
        }
    }

    /// Filter the local catalogue, loading it once per surface and publication.
    private func searchSongs(
        _ query: String, session: FestivalSession, generation: Int,
        loadCatalogue: (@MainActor () async throws -> [Song])?
    ) async {
        guard isCurrent(generation) else { return }
        if catalogue == nil || catalogueRevision != session.publicationRevision
            || catalogueSyncRevision != session.catalogRevision {
            songState = .loading
            do {
                let loaded: [Song]
                if let loadCatalogue {
                    loaded = try await loadCatalogue()
                } else if let current = session.committedCatalogPayload,
                   !current.isStale,
                   current.observedPublicationId == session.publicationId {
                    loaded = current.catalog.songs
                } else {
                    loaded = try await session.catalog().catalog.songs
                }
                guard isCurrent(generation) else { return }
                catalogue = loaded
                // Read after the load: `catalog()` may itself observe a new publication.
                catalogueRevision = session.publicationRevision
                catalogueSyncRevision = session.catalogRevision
            } catch {
                guard isCurrent(generation) else { return }
                songs = []
                songState = .failed(ServiceIssue(error))
                return
            }
        }
        guard isCurrent(generation) else { return }
        songs = GlobalSearch.songs(in: catalogue ?? [], matching: query)
        songState = .ready
    }

    /// Reapply the current query to a same-publication catalogue delta without a
    /// player/band network read or a loading-state swap.
    func refreshSongsAfterCatalogueRevision(session: FestivalSession) async {
        guard targets.searchesSongs, GlobalSearch.effectiveQuery(query) != nil else {
            return
        }
        catalogueRefreshGeneration &+= 1
        let generation = catalogueRefreshGeneration
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, generation == catalogueRefreshGeneration,
              let payload = session.committedCatalogPayload,
              !payload.isStale,
              payload.observedPublicationId == session.publicationId else { return }
        catalogue = payload.catalog.songs
        catalogueRevision = session.publicationRevision
        catalogueSyncRevision = session.catalogRevision
        songs = GlobalSearch.songs(in: catalogue ?? [], matching: query)
        songState = .ready
    }

    /// VoiceOver's result-count summary once the current query's results settle, or nil.
    var resultAnnouncement: String? {
        guard hasQuery else { return nil }
        return GlobalSearch.resultAnnouncement(scope: scope, outcomes: outcomes, targets: targets)
    }

    /// Every shown section finished with no results (the centred empty state).
    var isEmpty: Bool {
        GlobalSearch.isEmpty(scope: scope, outcomes: outcomes, targets: targets)
    }

    /// Every section's outcome for the shared rules.
    var outcomes: GlobalSearch.Outcomes {
        GlobalSearch.Outcomes(
            songs: Self.outcome(songState, count: songs.count),
            players: Self.outcome(playerState, count: players.count),
            bands: Self.outcome(bandState, count: bands.count)
        )
    }

    /// Invalidates outstanding work as soon as the field or retry changes, even before a new task starts.
    private func invalidate() {
        searchGeneration &+= 1
        catalogueRefreshGeneration &+= 1
    }

    /// A later field edit or search also wins when an earlier read ignores cancellation.
    private func isCurrent(_ generation: Int) -> Bool {
        !Task.isCancelled && generation == searchGeneration
    }

    /// Map a section state to its outcome for the shared rules.
    private static func outcome(_ state: SectionState, count: Int) -> GlobalSearch.SectionOutcome {
        switch state {
        case .idle, .loading: .pending
        case .failed: .failed
        case .ready: .found(count)
        }
    }

    private func clearResults() {
        songs = []
        players = []
        bands = []
        songState = .idle
        playerState = .idle
        bandState = .idle
    }
}
