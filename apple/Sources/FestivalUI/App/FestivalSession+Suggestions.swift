import Foundation
import Observation
import FestivalCore

// MARK: - Suggestions view state

/// Incremental load state for `SuggestionsScreen`, independent of `SelectedPlayerLoadState`
/// (which tracks the profile's score index, not the generated categories).
enum SuggestionsLoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(ServiceIssue)
}

/// Render-independent continuation rules shared by Suggestions' native list consumers.
///
/// Generating a continuation is local work, not a service page read. The token keeps a
/// scheduled continuation attached to the mix, batch and filter that produced it, while
/// the claim ledger prevents scroll/prefetch callbacks from requesting the same boundary
/// more than once.
enum SuggestionsPaginationPolicy {
    static let idleRunwayFactor: CGFloat = 6
    static let minimumRunway: CGFloat = 1_200
    static let maximumRunwayFactor: CGFloat = 10
    static let trailingCardCount = 3
    static let lookaheadBatches = 2
    static let zeroYieldLimit = 10

    /// Projects the native deceleration tail from UIKit's points-per-millisecond velocity.
    ///
    /// - Parameters:
    ///   - velocityPerMillisecond: Forward release velocity in points per millisecond.
    ///   - decelerationRate: UIKit deceleration applied per millisecond.
    /// - Returns: Projected forward coast distance in points.
    static func projectedCoast(
        velocityPerMillisecond: CGFloat,
        decelerationRate: CGFloat
    ) -> CGFloat {
        guard velocityPerMillisecond > 0, decelerationRate > 0, decelerationRate < 1 else {
            return 0
        }
        return velocityPerMillisecond * decelerationRate / (1 - decelerationRate)
    }

    /// Resolves the generated-content runway needed below the visible viewport.
    ///
    /// - Parameters:
    ///   - viewportHeight: Height of the visible collection viewport.
    ///   - projectedCoast: Native coast distance expected after release.
    /// - Returns: Bounded runway in points.
    static func runway(viewportHeight: CGFloat, projectedCoast: CGFloat) -> CGFloat {
        guard viewportHeight.isFinite, viewportHeight > 0 else { return minimumRunway }
        let desired = max(
            max(idleRunwayFactor * viewportHeight, projectedCoast + viewportHeight),
            minimumRunway
        )
        return min(desired, maximumRunwayFactor * viewportHeight)
    }

    /// Whether the collection should generate its next local batch.
    ///
    /// - Parameters:
    ///   - remainingHeight: Content remaining below the visible viewport.
    ///   - viewportHeight: Height of the visible collection viewport.
    ///   - projectedCoast: Native coast distance expected after release.
    /// - Returns: True once the remaining content no longer fills the runway.
    static func shouldContinue(
        remainingHeight: CGFloat,
        viewportHeight: CGFloat,
        projectedCoast: CGFloat = 0
    ) -> Bool {
        remainingHeight <= runway(viewportHeight: viewportHeight, projectedCoast: projectedCoast)
    }

    /// Whether UICollectionView's speculative prefetch reached a continuation boundary.
    ///
    /// - Parameters:
    ///   - prefetchedIndex: Largest card index UIKit asked to prepare.
    ///   - itemCount: Number of currently rendered cards.
    /// - Returns: True when the prefetch intersects the trailing-card lead.
    static func shouldContinue(prefetchedIndex: Int, itemCount: Int) -> Bool {
        guard itemCount > 0 else { return false }
        return prefetchedIndex >= max(0, itemCount - trailingCardCount)
    }

    /// Identity of one scheduled local continuation request.
    struct Token: Equatable, Sendable {
        let mixGeneration: Int
        let batchGeneration: Int
        let filter: SuggestionFilterSettings
        let visibleInstruments: Set<Instrument>
    }

    /// Claims each generated boundary once; a new batch, filter, chart set or mix creates
    /// a new token, while repeated prefetch and scroll callbacks do not.
    struct Claims {
        private(set) var latest: Token?

        /// Claims a token if no identical request has already been scheduled.
        ///
        /// - Parameters:
        ///   - token: Latest model boundary.
        ///   - rendered: Boundary in the installed collection snapshot that requested more content.
        ///   - canContinue: Whether more categories are currently available.
        /// - Returns: True for the one request that should run.
        mutating func claim(_ token: Token, rendered: Token?, canContinue: Bool) -> Bool {
            guard canContinue, rendered == token, latest != token else { return false }
            latest = token
            return true
        }

        /// Forgets the previous boundary for a rebuilt list.
        mutating func reset() {
            latest = nil
        }
    }

    /// Bounds rendered continuation episodes so sparse filters cannot spin generation.
    struct ChainBudget {
        static let maximumChains = 6
        static let sparseAppendLimit = 2
        static let sparseFraction: CGFloat = 0.25

        private var chains = 0
        private var consecutiveSparseAppends = 0

        /// Whether another bounded continuation may be claimed in this touch episode.
        var allowsChain: Bool {
            chains < Self.maximumChains && consecutiveSparseAppends < Self.sparseAppendLimit
        }

        /// Starts a new user-touch episode.
        mutating func noteTouchDown() {
            chains = 0
            consecutiveSparseAppends = 0
        }

        /// Records one rendered chain append and its visible-height contribution.
        ///
        /// - Parameters:
        ///   - addedVisibleHeight: Content height added by the installed snapshot.
        ///   - viewportHeight: Current visible collection height.
        mutating func noteAppend(addedVisibleHeight: CGFloat, viewportHeight: CGFloat) {
            chains += 1
            if addedVisibleHeight < Self.sparseFraction * viewportHeight {
                consecutiveSparseAppends += 1
            } else {
                consecutiveSparseAppends = 0
            }
        }
    }
}

/// Serializes a source's mutable RNG and pipeline queue away from the UI actor.
actor SuggestionPageSource {
    static let defaultLookahead = SuggestionsPaginationPolicy.lookaheadBatches

    private let generator: SuggestionGenerator
    private let lookahead: Int
    private var generation: Int
    private var buffer: [[SuggestionCategory]] = []
    private var bufferedCount = 0
    private var exhausted = false
    private var refillTask: Task<Void, Never>?

    /// Starts at the mix generation belonging to this player and catalogue.
    init(
        season: Int,
        generation: Int,
        fixedDisplayCount: Int? = nil,
        lookahead: Int = defaultLookahead
    ) {
        var options = SuggestionGenerator.Options(currentSeason: season)
        options.fixedDisplayCount = fixedDisplayCount
        generator = SuggestionGenerator(options: options)
        self.generation = generation
        self.lookahead = max(0, lookahead)
    }

    /// Builds catalogue and rival indexes from the same immutable source snapshot.
    func prepare(
        songs: [Song], candidates: Set<String>?,
        scores: [String: [Instrument: PlayerScore]], rivals: RivalsAllResponse?
    ) {
        generator.setSource(songs: candidates.map { ids in songs.filter { ids.contains($0.songId) } } ?? songs,
                            scoresIndex: scores)
        if let rivals { generator.setRivalData(RivalDataIndex.build(from: rivals)) }
    }

    /// Advances the seeded mix; a delayed request from a superseded mix consumes nothing.
    func next(_ count: Int, generation requested: Int) -> [SuggestionCategory]? {
        guard !Task.isCancelled, requested >= generation else { return nil }
        if requested > generation {
            buffer.removeAll()
            exhausted = false
            refillTask?.cancel()
            refillTask = nil
        }
        while generation < requested {
            generator.resetForEndless()
            generation += 1
        }
        if count != bufferedCount {
            buffer.removeAll()
            exhausted = false
            bufferedCount = count
        }
        let page: [SuggestionCategory]
        if !buffer.isEmpty {
            page = buffer.removeFirst()
        } else if exhausted {
            page = []
        } else {
            page = generator.getNext(count)
            if page.isEmpty { exhausted = true }
        }
        guard !Task.isCancelled else {
            if !page.isEmpty { buffer.insert(page, at: 0) }
            return nil
        }
        scheduleRefill()
        return page
    }

    private func scheduleRefill() {
        guard lookahead > 0, refillTask == nil, !exhausted, buffer.count < lookahead else { return }
        let expectedGeneration = generation
        refillTask = Task(priority: .utility) { [weak self] in
            await self?.refill(generation: expectedGeneration)
        }
    }

    /// Stop speculative generation without losing the already buffered, seeded order.
    func cancelLookahead() {
        refillTask?.cancel()
        refillTask = nil
    }

    private func refill(generation expectedGeneration: Int) {
        guard expectedGeneration == generation, !exhausted, buffer.count < lookahead,
              !Task.isCancelled else { return }
        refillTask = nil
        let page = generator.getNext(bufferedCount)
        if page.isEmpty {
            exhausted = true
        } else {
            buffer.append(page)
        }
        scheduleRefill()
    }

    /// Waits until the generated look-ahead is full or the source is exhausted.
    func settleLookahead() async {
        while let task = refillTask {
            await task.value
        }
    }
}

/// Owns one `SuggestionPageSource` for the current (selected player, catalogue publication)
/// pair, the incrementally-loaded category list, and the persisted filter draft.
///
/// A fresh `SuggestionsViewModel` belongs to one `SuggestionsScreen` instance (created as
/// `@State`); it is not shared across tabs. Regenerating categories (a new player, a new
/// catalogue publication, or "Start New Mix") replaces the generator and clears the list;
/// changing the filter only re-derives which already-generated categories are visible.
@MainActor
@Observable
final class SuggestionsViewModel {
    /// Categories generated so far, oldest first (before filtering).
    private(set) var categories: [SuggestionCategory] = []
    private(set) var loadState: SuggestionsLoadState = .idle
    private(set) var isLoadingMore = false
    /// Effective current season for the loaded source (row season pills highlight it).
    private(set) var currentSeason: Int?
    /// False once a `getNext` call returns nothing more for the current mix.
    private(set) var hasMore = true
    /// Counts generated pages; each new page fades in once (issue #30).
    private(set) var batchGeneration = 0
    /// Advances whenever the generator's emitted mix can be replaced.
    private(set) var mixGeneration = 0
    /// IDs of the newest generated page: the only categories that may fade in.
    @ObservationIgnored
    private(set) var latestBatchIds: Set<String> = []
    var filter: SuggestionFilterSettings

    /// One page of newly generated categories per `loadMore()` call.
    static let pageSize = 10
    #if DEBUG
    static var debugBatchDelay: Duration? {
        ProcessInfo.processInfo.environment["FST_DEBUG_SUGGESTIONS_BATCH_DELAY_MS"]
            .flatMap(Int.init)
            .flatMap { $0 > 0 ? .milliseconds($0) : nil }
    }
    #endif

    /// When set, the generator considers only these catalogue songs (the Item Shop
    /// suggestions region on iPhone Duo, `SuggestionsDualSource.swift`); nil = every song.
    @ObservationIgnored
    private(set) var candidateSongIds: Set<String>?
    /// Observed publication the candidate IDs were read from; the catalogue must match it.
    @ObservationIgnored
    private var candidatePublicationId: Int?
    /// True while the candidate feed and the catalogue come from different publications:
    /// nothing is generated until they match again (paused, never re-labelled).
    private(set) var candidatesPaused = false
    @ObservationIgnored
    private var generator: SuggestionPageSource?
    @ObservationIgnored
    private var sourceIdentity: String?
    @ObservationIgnored
    private weak var sourceSession: FestivalSession?
    @ObservationIgnored
    private let fixedDisplayCount: Int?

    /// Start with a previously saved (or default) filter draft.
    ///
    /// - Parameters:
    ///   - filter: Persisted `SuggestionFilterSettings`.
    ///   - fixedDisplayCount: Test-only category song count, or nil for production random 2–5.
    init(filter: SuggestionFilterSettings, fixedDisplayCount: Int? = nil) {
        self.filter = filter
        self.fixedDisplayCount = fixedDisplayCount
    }

    /// Restrict (or stop restricting) the generator's candidate songs, rebuilding it
    /// on the next `ensureLoaded` when the set actually changed.
    ///
    /// The caller proves the IDs come from a feed of the same observed publication as
    /// the catalogue (Shop invariant, `AGENTS.md`).
    ///
    /// - Parameters:
    ///   - songIds: Candidate song IDs, or nil for the whole catalogue.
    ///   - publicationId: Observed publication of the feed the IDs came from.
    func restrictCandidates(to songIds: Set<String>?, publicationId: Int?) {
        guard songIds != candidateSongIds || publicationId != candidatePublicationId else { return }
        candidateSongIds = songIds
        candidatePublicationId = songIds == nil ? nil : publicationId
        invalidate()
    }

    /// Identity of the (player, catalogue) pair the current generator was built from.
    ///
    /// - Parameters:
    ///   - accountId: Selected player's account ID.
    ///   - observedPublicationId: Catalogue generation the scores must match.
    private static func identity(accountId: String, observedPublicationId: Int) -> String {
        "\(accountId)|\(observedPublicationId)"
    }

    /// Load the catalogue and (re)build the generator only when the player or the
    /// catalogue's observed publication has actually changed; otherwise a no-op.
    ///
    /// Also kicks off the selected player's own score fetch when nothing else has yet
    /// (e.g. arriving on this tab directly, without ever visiting Songs first — Songs
    /// opportunistically calls `refreshSelectedPlayer()` on `.loading`/`.failed`, but that
    /// is per-screen, not automatic; `PlayerProfileContent` similarly does its own fetch
    /// rather than depending on another screen to have populated the session first).
    ///
    /// Alongside the catalogue, also reads the player's combined `/rivals/all` (the source
    /// for `song_rival_*`) whenever the generator itself is being (re)built — not on every
    /// call, so an unchanged (player, publication) pair never refetches it. That read is
    /// best-effort (`rivalsAll(session:accountId:)`): a failure only skips the rival
    /// families, it never fails this whole page, matching every other optional annotation
    /// this app layers onto an otherwise-successful load.
    ///
    /// - Parameter session: Shared app session (selected player, score index, catalogue).
    func ensureLoaded(session: FestivalSession) async {
        guard let player = session.selectedPlayer else { return }
        switch session.playerLoadState {
        case .loading, .failed:
            await session.refreshSelectedPlayer()
        case .none, .available, .syncing:
            break
        }
        guard !Task.isCancelled, session.playerLoadState == .available else { return }
        if categories.isEmpty, loadState != .loading { loadState = .loading }
        do {
            let payload = try await session.catalog()
            guard !Task.isCancelled, session.selectedPlayer?.accountId == player.accountId,
                  session.playerLoadState == .available else { return }
            if let required = candidatePublicationId, required != payload.observedPublicationId {
                generator = nil
                sourceIdentity = nil
                categories = []
                latestBatchIds = []
                mixGeneration += 1
                isLoadingMore = false
                candidatesPaused = true
                loadState = .loaded
                return
            }
            candidatesPaused = false
            let identity = Self.identity(
                accountId: player.accountId, observedPublicationId: payload.observedPublicationId
            )
            if identity != sourceIdentity {
                sourceIdentity = identity
                mixGeneration += 1
                isLoadingMore = false
                let requestedMixGeneration = mixGeneration
                defer {
                    if Task.isCancelled, mixGeneration == requestedMixGeneration, generator == nil {
                        invalidate()
                    }
                }
                generator = nil
                categories = []
                latestBatchIds = []
                hasMore = true
                loadState = .loading
                let season = SuggestionSeason.effective(
                    currentSeason: payload.catalog.currentSeason, scores: session.selectedPlayerScores
                )
                currentSeason = season
                #if DEBUG
                let lookahead = Self.debugBatchDelay == nil
                    ? SuggestionsPaginationPolicy.lookaheadBatches
                    : 0
                #else
                let lookahead = SuggestionsPaginationPolicy.lookaheadBatches
                #endif
                let engine = SuggestionPageSource(
                    season: season,
                    generation: requestedMixGeneration,
                    fixedDisplayCount: fixedDisplayCount,
                    lookahead: lookahead
                )
                let scores = session.selectedPlayerScores, candidates = candidateSongIds
                let rivals = await rivalsAll(session: session, accountId: player.accountId)
                guard !Task.isCancelled, mixGeneration == requestedMixGeneration, sourceIdentity == identity else { return }
                await engine.prepare(songs: payload.catalog.songs, candidates: candidates, scores: scores, rivals: rivals)
                guard !Task.isCancelled, mixGeneration == requestedMixGeneration, sourceIdentity == identity else { return }
                guard session.selectedPlayer?.accountId == player.accountId,
                      session.publicationId == payload.observedPublicationId else { invalidate(); return }
                sourceSession = session
                generator = engine
            }
            if categories.isEmpty {
                await loadMore()
            } else {
                loadState = .loaded
            }
        } catch {
            guard !Task.isCancelled, categories.isEmpty else { return }
            loadState = .failed(ServiceIssue(error))
        }
    }

    /// Generate and append one more page of categories.
    func loadMore() async {
        await loadMore(expectedMixGeneration: mixGeneration)
    }

    /// Generate one more page only if the mix that requested it is still current.
    ///
    /// - Parameter expectedMixGeneration: Mix generation captured by the native
    ///   prefetch or viewport callback.
    func loadMore(expectedMixGeneration: Int) async {
        guard expectedMixGeneration == mixGeneration, let generator, hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { if expectedMixGeneration == mixGeneration { isLoadingMore = false } }
        #if DEBUG
        if !categories.isEmpty, let delay = Self.debugBatchDelay {
            try? await Task.sleep(for: delay)
            guard expectedMixGeneration == mixGeneration, self.generator === generator else { return }
        }
        #endif
        #if DEBUG && os(iOS)
        let measurement = UIKitLayoutCostProbe.begin(.suggestionGeneration)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        guard let next = await generator.next(Self.pageSize, generation: expectedMixGeneration),
              mixGeneration == expectedMixGeneration, self.generator === generator else { return }
        guard let session = sourceSession, let player = session.selectedPlayer, let publication = session.publicationId,
              sourceIdentity == Self.identity(accountId: player.accountId, observedPublicationId: publication)
        else { invalidate(); return }
        if next.isEmpty {
            hasMore = false
        } else {
            latestBatchIds = Set(next.map(\.id))
            batchGeneration += 1
            categories.append(contentsOf: next)
        }
        loadState = .loaded
    }

    /// Discard emitted-category history and start over with the same source ("Start New Mix").
    func startNewMix() {
        let isBuildingInitialGenerator = generator == nil
            && categories.isEmpty
            && sourceIdentity != nil
            && loadState == .loading
        guard !isBuildingInitialGenerator else { return }
        mixGeneration += 1
        isLoadingMore = false
        latestBatchIds = []
        guard generator != nil else { return }
        categories = []
        hasMore = true
    }

    /// Force a full reload on the next `ensureLoaded` (e.g. after a profile change).
    func invalidate() {
        mixGeneration += 1
        isLoadingMore = false
        generator = nil
        sourceIdentity = nil
        sourceSession = nil
        categories = []
        latestBatchIds = []
        hasMore = true
        loadState = .idle
    }

    /// Stop work for a covered list while preserving its completed mix and scroll anchor.
    func cancelLookahead() {
        guard let generator else { return }
        Task { await generator.cancelLookahead() }
    }

    /// Categories currently eligible to display, in generated order.
    ///
    /// - Parameter appVisibleInstruments: Settings-visible charts.
    /// - Returns: Filtered (and possibly trimmed) categories; empty categories are dropped.
    func visibleCategories(appVisibleInstruments: Set<Instrument>) -> [SuggestionCategory] {
        let effective = filter.effectiveInstruments(appVisible: appVisibleInstruments)
        return categories.compactMap {
            SuggestionCategoryFilter.visible($0, effectiveInstruments: effective, filter: filter)
        }
    }
}

// MARK: - Rival data

/// Best-effort combined rivals read (`GET /api/player/{accountId}/rivals/all`) for the
/// `song_rival_*` pipelines (`RivalDataIndex.build(from:)`).
///
/// A pure, keyless, already-allowlisted read (`FestivalAPI.rivalsAll(accountId:)`), but never
/// load-bearing for the page: no rivals yet, a transient network failure, or a decode issue
/// all fall through to `nil` here, and `ensureLoaded` simply skips `setRivalData` in that
/// case — the score-only categories still load normally.
///
/// - Parameters:
///   - session: Shared app session (for its `FestivalAPI` client).
///   - accountId: Selected player's account ID.
/// - Returns: The decoded response, or nil if the read failed for any reason.
@MainActor
private func rivalsAll(session: FestivalSession, accountId: String) async -> RivalsAllResponse? {
    guard let client = try? session.client() else { return nil }
    return try? await client.rivalsSuggestions(accountId: accountId)
}
