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
    case paused(OfflineUnavailability)
    case offlineUnavailable(OfflineSyncAvailability)
    case failed(ServiceIssue)

    static func failure(_ issue: ServiceIssue) -> Self {
        if case let .offlineUnavailable(unavailability) = issue {
            switch unavailability {
            case let .publicationMismatchPaused(domain, catalog, scores):
                return .paused(.publicationMismatchPaused(domain: domain, catalogPub: catalog, domainPub: scores))
            case let .sync(availability):
                return .offlineUnavailable(.make(surface: .suggestions, reason: availability.reason))
            default: break
            }
        }
        return .failed(issue)
    }
}

/// Publication provenance shared by cold offline launches, reconciliation and pagination.
enum SuggestionsPublicationAnchor {
    static func resolve(liveObserved: Int?, pending: Int?, connectivity: SyncConnectivityState,
                        committedCatalogue: Int?, catalogueIsStale: Bool, subjectMatchesCatalogue: Bool) -> Int? {
        guard pending == nil, subjectMatchesCatalogue else { return nil }
        if let liveObserved {
            guard !catalogueIsStale, committedCatalogue == liveObserved else { return nil }
            return liveObserved
        }
        guard connectivity == .offline, let committedCatalogue, committedCatalogue > 0 else { return nil }
        return committedCatalogue
    }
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

        /// Releases a claimed token when the request could not advance (e.g. unreconciled sync).
        mutating func release(_ token: Token) {
            if latest == token { latest = nil }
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
    private var rivalIndex: RivalDataIndex?
    private var latestSongs: [Song] = []
    private var latestScores: [String: [Instrument: PlayerScore]] = [:]
    private var latestSeason: Int
    private var hasSource = false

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
        latestSeason = season
    }

    /// Builds catalogue and rival indexes from the same immutable source snapshot.
    func prepare(
        songs: [Song], candidates: Set<String>?,
        scores: [String: [Instrument: PlayerScore]], rivals: RivalsAllResponse?
    ) {
        let scoped = candidates.map { ids in songs.filter { ids.contains($0.songId) } } ?? songs
        latestSongs = scoped
        latestScores = scores
        hasSource = true
        generator.setSource(songs: scoped, scoresIndex: scores)
        if let rivals {
            rivalIndex = RivalDataIndex.build(from: rivals)
        } else {
            rivalIndex = nil
        }
        generator.setRivalData(rivalIndex)
    }

    /// Starts a fresh band source; band scores are stored under the web's `.lead` tracker.
    func prepareBand(songs: [Song], candidates: Set<String>?, bandScores: [String: BandSongPerformanceEntry],
                     bandComboId: String?) {
        let scoped = candidates.map { ids in songs.filter { ids.contains($0.songId) } } ?? songs
        latestSongs = scoped
        latestScores = SuggestionBandAdapter.scoresIndex(from: bandScores, songs: scoped)
        rivalIndex = nil
        hasSource = true
        generator.setBandSource(songs: scoped, bandScores: bandScores, bandComboId: bandComboId)
    }

    /// Quietly reconciles a band publication without replacing the mix or lookahead.
    @discardableResult
    func reconcileBand(songs: [Song], candidates: Set<String>?, bandScores: [String: BandSongPerformanceEntry],
                       bandComboId: String?, currentSeason: Int) -> Int {
        let scoped = candidates.map { ids in songs.filter { ids.contains($0.songId) } } ?? songs
        let scores = SuggestionBandAdapter.scoresIndex(from: bandScores, songs: scoped)
        let season = SuggestionSeason.effective(currentSeason: currentSeason, scores: scores)
        latestSongs = scoped; latestScores = scores; latestSeason = season; rivalIndex = nil; hasSource = true
        generator.updateBandSourceInPlace(songs: scoped, bandScores: bandScores, bandComboId: bandComboId)
        generator.setCurrentSeason(season)
        buffer = buffer.map { $0.compactMap { Self.project($0, songs: scoped, scores: scores, currentSeason: season) } }
            .filter { !$0.isEmpty }
        return season
    }

    /// Updates the existing generator and lookahead without rebuilding its shuffled queue.
    @discardableResult
    func reconcile(
        songs: [Song], candidates: Set<String>?, scores: [String: [Instrument: PlayerScore]],
        rivals: RivalsAllResponse?, currentSeason: Int = 0
    ) -> Int {
        let scoped = candidates.map { ids in songs.filter { ids.contains($0.songId) } } ?? songs
        let effectiveSeason = SuggestionSeason.effective(currentSeason: currentSeason, scores: scores)
        latestSongs = scoped
        latestScores = scores
        latestSeason = effectiveSeason
        hasSource = true
        generator.setSource(songs: scoped, scoresIndex: scores)
        generator.setCurrentSeason(effectiveSeason)
        rivalIndex = rivals.map { RivalDataIndex.build(from: $0) }
        generator.updateRivalDataInPlace(rivalIndex)
        let effectiveRivals = rivalIndex ?? .empty
        buffer = buffer.map {
            $0.compactMap {
                Self.project($0, songs: scoped, scores: scores, rivals: effectiveRivals, currentSeason: effectiveSeason)
            }
        }.filter { !$0.isEmpty }
        return effectiveSeason
    }

    /// Projects a rendered category onto newer catalogue/score values without changing occurrence IDs,
    /// dropping rows whose song left the catalogue or no longer satisfies the category's criteria.
    static func project(
        _ category: SuggestionCategory, songs: [Song], scores: [String: [Instrument: PlayerScore]],
        rivals: RivalDataIndex? = nil, currentSeason: Int = 0
    ) -> SuggestionCategory? {
        let byId = Dictionary(songs.map { ($0.songId, $0) }, uniquingKeysWith: { first, _ in first })
        let effectiveSeason = SuggestionSeason.effective(currentSeason: currentSeason, scores: scores)
        let rows = category.songs.compactMap { item -> SuggestionSongItem? in
            guard let song = byId[item.song.songId] else { return nil }
            let songScores = scores[song.songId] ?? [:]
            let instrument = item.instrument ?? category.instrument
            let isBand = category.key.hasPrefix("band_")
            let score = isBand ? songScores[.lead] : instrument.flatMap { songScores[$0] }
            let closestRival = instrument.flatMap { rivals?.closestRivalBySong[RivalDataIndex.closestKey(song.songId, $0)] }
            let match: RivalSongMatch? = {
                guard let rivals else { return nil }
                if category.type == .songRivals {
                    let isNamedClosest = category.key == "song_rival_near_fc"
                        || category.key == "song_rival_star_gains"
                        || category.key == "song_rival_pct_push"
                    if isNamedClosest {
                        guard let expectedId = item.rivalAccountId,
                              let closestRival,
                              closestRival.rival.accountId == expectedId else { return nil }
                        return closestRival
                    }
                    if category.key == "song_rival_battleground" || category.key == "song_rival_stale" {
                        return closestRival
                    }
                }
                if let rivalId = item.rivalAccountId {
                    return rivals.byRival[rivalId]?.first(where: { $0.songId == song.songId && $0.instrument == instrument })
                }
                return closestRival
            }()
            if category.type == .songRivals, rivals != nil, match == nil { return nil }
            guard Self.stillMatches(
                category: category, song: song, instrument: instrument, score: score,
                songScores: songScores, rivals: rivals, rivalMatch: match, currentSeason: effectiveSeason
            ) else {
                return nil
            }
            let displayScore: PlayerScore? = {
                if let score { return score }
                if category.type == .varietyPack || category.type == .artistEssentials {
                    return songScores[.lead] ?? songScores[.drums]
                }
                return nil
            }()
            let percentile: String? = {
                if isBand { return score.flatMap(SuggestionGenerator.bandPercentileDisplay) }
                guard item.percentileDisplay != nil else { return nil }
                if let displayScore, let rank = displayScore.rank, let total = displayScore.totalEntries {
                    return ScoreFormatting.percentileBucket(rank: rank, totalEntries: total)
                }
                if category.type == .pctImprove, instrument == nil,
                   let uniform = Self.uniformPercentileBucket(in: songScores) {
                    return "Top \(uniform)%"
                }
                return nil
            }()
            return SuggestionSongItem(song: song, instrument: item.instrument, stars: displayScore?.stars,
                percent: displayScore?.accuracy.map { $0 / 10_000 }, fullCombo: displayScore?.isFullCombo,
                percentileDisplay: percentile,
                rivalName: match?.rival.displayName ?? (rivals == nil ? item.rivalName : nil),
                rivalAccountId: match?.rival.accountId ?? (rivals == nil ? item.rivalAccountId : nil),
                rivalRankDelta: match?.rankDelta ?? (rivals == nil ? item.rivalRankDelta : nil))
        }

        guard !rows.isEmpty else { return nil }
        return SuggestionCategory(key: category.key, title: category.title, description: category.description,
            type: category.type, instrument: category.instrument, songs: rows)
    }

    private static func rawPercentile(_ score: PlayerScore) -> Double? {
        guard let rank = score.rank, let total = score.totalEntries, rank > 0, total > 0 else { return nil }
        return Double(rank) / Double(total)
    }

    private static func uniformPercentileBucket(in songScores: [Instrument: PlayerScore]) -> Int? {
        let buckets = Instrument.allCases.compactMap { instrument -> Int? in
            guard let score = songScores[instrument], let raw = rawPercentile(score) else { return nil }
            return SuggestionGenerator.percentileBucket(raw)
        }
        guard buckets.count >= 2, let first = buckets.first, buckets.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    private static func parsedMinSeasonsAgo(for key: String) -> Int {
        guard let suffix = key.split(separator: "_").last else { return 1 }
        if suffix == "5plus" { return 5 }
        return Int(suffix) ?? 1
    }

    private static func parsedBucketSuffix(for key: String) -> Int? {
        guard let suffix = key.split(separator: "_").last else { return nil }
        return Int(suffix)
    }

    private static func stillMatches(
        category: SuggestionCategory, song: Song, instrument: Instrument?,
        score: PlayerScore?, songScores: [Instrument: PlayerScore],
        rivals: RivalDataIndex?, rivalMatch: RivalSongMatch?, currentSeason: Int
    ) -> Bool {
        let key = category.key
        if key.hasPrefix("band_unplayed") { return score == nil }
        if key == "band_near_fc" {
            guard let score else { return false }
            return score.isFullCombo != true && (score.stars ?? 0) >= 5 && (score.accuracy ?? 0) >= 920_000
        }
        if key == "band_star_progress" {
            guard let score else { return false }
            return (score.stars ?? 0) > 0 && (score.stars ?? 0) < 6
        }
        if key == "band_pct_push" {
            guard let score else { return false }
            return SuggestionGenerator.bandRawPercentile(score).map(SuggestionGenerator.isNearNextBracket) == true
        }
        if key == "band_rank_improve" {
            guard let score else { return false }
            return (score.totalEntries ?? 0) > 0 && (SuggestionGenerator.bandRawPercentile(score) ?? 0) * 100 > 10
        }
        if key == "band_stale" {
            guard currentSeason > 0, let score else { return false }
            return (score.season ?? 0) > 0 && currentSeason - (score.season ?? 0) >= 1
        }
        switch category.type {
        case .nearFC:
            guard let score, score.isFullCombo != true else { return false }
            let stars = score.stars ?? 0
            let accuracy = score.accuracy ?? 0
            if key.hasPrefix("near_fc_any") {
                return stars == 6 && accuracy >= 950_000
            }
            if key.hasPrefix("near_fc_relaxed") {
                return stars >= 5 && accuracy >= 920_000
            }
            if key.hasPrefix("samename_nearfc") {
                return stars == 6 && accuracy >= 900_000
            }
            return stars == 6
        case .starProgress:
            guard let score else { return false }
            let stars = score.stars ?? 0
            if key.hasPrefix("almost_six_star") {
                return stars == 5 && (score.accuracy ?? 0) >= 900_000
            }
            if key.hasPrefix("star_gains") {
                return stars >= 3 && stars < 6
            }
            return stars >= 1 && stars < 6
        case .unplayed, .artistDiscover:
            if let instrument {
                guard song.supports(instrument) else { return false }
                guard let score else { return true }
                return (score.stars ?? 0) == 0
            }
            return songScores.isEmpty
        case .almostElite:
            guard let score, let raw = rawPercentile(score),
                  let bucket = SuggestionGenerator.percentileBucket(raw) else { return false }
            return (2...5).contains(bucket)
        case .percentilePush:
            guard let score, let raw = rawPercentile(score) else { return false }
            return SuggestionGenerator.isNearNextBracket(raw)
        case .pctImprove:
            if key == "same_pct_improve" {
                guard let bucket = uniformPercentileBucket(in: songScores) else { return false }
                return bucket > 1
            }
            if key.hasPrefix("same_pct_"), let target = parsedBucketSuffix(for: key) {
                return uniformPercentileBucket(in: songScores) == target
            }
            if key.hasPrefix("pct_improve_"), let target = parsedBucketSuffix(for: key) {
                guard let score, let raw = rawPercentile(score) else { return false }
                return SuggestionGenerator.percentileBucket(raw) == target
            }
            guard let score, let raw = rawPercentile(score),
                  let bucket = SuggestionGenerator.percentileBucket(raw) else { return false }
            return bucket > 1
        case .stale:
            guard currentSeason > 0 else { return false }
            let minSeasons = parsedMinSeasonsAgo(for: key)
            let season: Int
            if instrument != nil {
                season = score?.season ?? 0
            } else {
                season = Instrument.allCases.compactMap { songScores[$0]?.season }.max() ?? 0
            }
            guard season > 0 else { return false }
            return currentSeason - season >= minSeasons
        case .nearMax:
            guard let score, score.score > 0, let instrument,
                  let maxScore = song.maxScore(for: instrument), maxScore > 0 else { return false }
            let gap = maxScore - score.score
            if key.hasPrefix("near_max_5k") { return gap > 0 && gap <= 5_000 }
            if key.hasPrefix("near_max_10k") { return gap > 5_000 && gap <= 10_000 }
            if key.hasPrefix("near_max_15k") { return gap > 10_000 && gap <= 15_000 }
            return gap > 0
        case .songRivals:
            if key.hasPrefix("song_rival_gap_") {
                if rivals != nil { guard let rivalMatch, rivalMatch.rankDelta < 0 else { return false } }
                return true
            }
            if key.hasPrefix("song_rival_protect_") {
                if rivals != nil { guard let rivalMatch, rivalMatch.rankDelta > 0 else { return false } }
                return true
            }
            if key.hasPrefix("song_rival_slipping_") {
                if rivals != nil { guard let rivalMatch, rivalMatch.rankDelta < -20 else { return false } }
                return true
            }
            if key.hasPrefix("song_rival_dominate_") {
                if rivals != nil { guard let rivalMatch, rivalMatch.rankDelta > 30 else { return false } }
                return true
            }
            if key == "song_rival_battleground" {
                guard let instrument else { return false }
                if let rivals {
                    let count = rivals.byRival.values.reduce(into: 0) { acc, matches in
                        if matches.contains(where: { $0.songId == song.songId && $0.instrument == instrument && abs($0.rankDelta) <= 10 }) {
                            acc += 1
                        }
                    }
                    guard count >= 2 else { return false }
                }
                return true
            }
            if key == "song_rival_near_fc" {
                guard let score, (score.stars ?? 0) >= 5, (score.accuracy ?? 0) >= 920_000,
                      score.isFullCombo != true else { return false }
                if rivals != nil { guard rivalMatch != nil else { return false } }
                return true
            }
            if key == "song_rival_stale" {
                guard currentSeason > 0, let score, let season = score.season, season > 0,
                      currentSeason - season >= 2 else { return false }
                if rivals != nil { guard let rivalMatch, rivalMatch.rankDelta < 0 else { return false } }
                return true
            }
            if key == "song_rival_star_gains" {
                guard let score, let stars = score.stars, (3...5).contains(stars) else { return false }
                if rivals != nil { guard let rivalMatch, rivalMatch.rankDelta < 0 else { return false } }
                return true
            }
            if key == "song_rival_pct_push" {
                guard let score, let raw = rawPercentile(score),
                      let bucket = SuggestionGenerator.percentileBucket(raw), bucket > 1 else { return false }
                if rivals != nil { guard let rivalMatch, rivalMatch.rankDelta < 0 else { return false } }
                return true
            }
            if key.hasPrefix("song_rival_spotlight_") {
                if rivals != nil { guard rivalMatch != nil else { return false } }
                return true
            }
            return true
        case .varietyPack, .artistEssentials, .sameName:
            return true
        }
    }

    /// Projects rendered categories with the same rival index as the retained lookahead.
    func project(
        _ categories: [SuggestionCategory], songs: [Song],
        scores: [String: [Instrument: PlayerScore]], currentSeason: Int = 0
    ) -> [SuggestionCategory] {
        let effectiveRivals = rivalIndex ?? .empty
        return categories.compactMap {
            Self.project($0, songs: songs, scores: scores, rivals: effectiveRivals, currentSeason: currentSeason)
        }
    }

    /// Restores an unconsumed page to the front of the lookahead buffer when a caller aborts before appending.
    /// Projects against the latest reconciled source so a concurrent publication rollover never leaves stale rows buffered.
    func prependUnconsumed(_ page: [SuggestionCategory], generation expectedGeneration: Int) {
        guard !page.isEmpty, expectedGeneration == generation else { return }
        let reconciled: [SuggestionCategory]
        if hasSource {
            let effectiveRivals = rivalIndex ?? .empty
            reconciled = page.compactMap {
                Self.project($0, songs: latestSongs, scores: latestScores, rivals: effectiveRivals, currentSeason: latestSeason)
            }
        } else {
            reconciled = page
        }
        guard !reconciled.isEmpty else { return }
        buffer.insert(reconciled, at: 0)
        exhausted = false
    }

    /// Advances the seeded mix; a delayed request from a superseded mix consumes nothing.
    func next(_ count: Int, generation requested: Int) -> [SuggestionCategory]? {
        guard requested >= generation else { return nil }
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
    enum ActiveSubject: Equatable {
        case player(SelectedPlayerIdentity)
        case band(SelectedBandIdentity)

        var subjectKey: String {
            switch self {
            case let .player(player): "p:\(player.accountId)"
            case let .band(band): "b:\(band.bandType.rawValue):\(band.teamKey)"
            }
        }
        var identityPrefix: String { "\(subjectKey)|" }
        func sourceIdentity(for publicationId: Int) -> String { "\(subjectKey)|\(publicationId)" }
    }

    private static let syncDomains: [SyncRefreshDomain] = [
        .publication, .songs, .selectedPlayerScores, .selectedBandScores, .offlineData,
    ]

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

    /// One page of newly generated categories per `loadMore()` call in solo mode.
    static let pageSize = 10
    /// Band mode defines at most six pipelines; paging three at a time enables real two-page pagination.
    static let bandPageSize = 3
    /// Active page size for the current mode.
    var effectivePageSize: Int {
        if case .band = activeMode { return Self.bandPageSize }
        return Self.pageSize
    }
    #if DEBUG
    static var debugBatchDelayOverride: Duration?
    @ObservationIgnored var debugLoadMoreGate: (@MainActor () async -> Void)?
    @ObservationIgnored var debugRefreshProjectGate: (@MainActor () async -> Void)?
    @ObservationIgnored var debugRefreshWaitGate: (@MainActor () async -> Void)?
    static var debugBatchDelay: Duration? {
        debugBatchDelayOverride ?? ProcessInfo.processInfo.environment["FST_DEBUG_SUGGESTIONS_BATCH_DELAY_MS"]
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
    @ObservationIgnored
    private var candidateChangePending = false
    /// True while the candidate feed and the catalogue come from different publications:
    /// nothing is generated until they match again (paused, never re-labelled).
    private(set) var candidatesPaused = false
    /// Publication-matched player score snapshot for the currently mounted `categories`.
    /// Prevents retained rows from projecting a newer publication's score index before reconciliation.
    private(set) var renderedScores: [String: [Instrument: PlayerScore]] = [:]
    /// Explicit paused notice disclosed while committed rows stay mounted across a publication mismatch.
    private(set) var retainedPause: OfflineUnavailability?
    @ObservationIgnored
    private var loadGeneration = 0
    @ObservationIgnored
    private var loadMoreToken = 0
    @ObservationIgnored
    private var activeLoadMoreToken: Int?
    @ObservationIgnored
    private var loadMoreWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored
    private var generator: SuggestionPageSource?
    @ObservationIgnored
    private var sourceIdentity: String?
    @ObservationIgnored
    private var renderedPublicationId: Int?
    @ObservationIgnored
    private var reconciledSyncToken: SyncRefreshToken?
    @ObservationIgnored
    private weak var sourceSession: FestivalSession?
    @ObservationIgnored
    private let fixedDisplayCount: Int?

    private func activeSubject(_ session: FestivalSession) -> ActiveSubject? {
        if let player = session.selectedPlayer { return .player(player) }
        if let band = session.selectedBand { return .band(band) }
        return nil
    }

    private(set) var activeMode: SuggestionMode = .solo

    private func subjectState(_ subject: ActiveSubject, session: FestivalSession) -> SelectedPlayerLoadState {
        switch subject {
        case .player: session.playerLoadState
        case .band: session.bandLoadState
        }
    }

    private func subjectMatches(_ subject: ActiveSubject, session: FestivalSession, publication: Int?) -> Bool {
        switch subject {
        case .player: session.hasCurrentPlayerScores(forCatalogue: publication)
        case .band: session.hasCurrentBandScores(forCatalogue: publication)
        }
    }

    private func subjectPublication(_ subject: ActiveSubject, session: FestivalSession) -> Int? {
        switch subject {
        case .player: session.selectedPlayerScoreObservation
        case .band: session.selectedBandScoreObservation
        }
    }

    private func offlineSuggestionsRoute(session: FestivalSession, subject: ActiveSubject) async -> OfflineRoute {
        let request: OfflineReadRequest
        switch subject {
        case let .player(player): request = .suggestions(.player(accountId: player.accountId))
        case let .band(band):
            let id = await session.resolvedBandId("", bandType: band.bandType, teamKey: band.teamKey)
            request = .suggestions(.band(bandId: id))
        }
        return await session.offlineRoute(request, selected: true).route
    }

    private func belongsToSubject(_ subject: ActiveSubject) -> Bool {
        sourceIdentity?.hasPrefix(subject.identityPrefix) == true
    }

    private func applyOfflineGate(_ route: OfflineRoute, subject: ActiveSubject) -> Bool {
        switch route {
        case let .unavailable(.sync(availability)):
            invalidate()
            loadState = .offlineUnavailable(.make(surface: .suggestions, reason: availability.reason))
            return true
        case let .unavailable(.publicationMismatchPaused(domain, catalog, scores)):
            let pause = OfflineUnavailability.publicationMismatchPaused(domain: domain, catalogPub: catalog, domainPub: scores)
            if !belongsToSubject(subject) || categories.isEmpty {
                invalidate()
                retainedPause = pause
                loadState = .paused(pause)
            } else {
                retainedPause = pause
            }
            return true
        default: return false
        }
    }

    private func anchor(_ session: FestivalSession, subject: ActiveSubject, catalogue: CatalogPayload) -> Int? {
        SuggestionsPublicationAnchor.resolve(liveObserved: session.publicationId, pending: session.unresolvedPublicationId,
            connectivity: session.dataRouter.connectivity, committedCatalogue: catalogue.observedPublicationId,
            catalogueIsStale: catalogue.isStale, subjectMatchesCatalogue: subjectMatches(subject, session: session, publication: catalogue.observedPublicationId))
    }

    private func pauseIfNeeded(_ session: FestivalSession, subject: ActiveSubject, catalogue: CatalogPayload) {
        let scores = subjectPublication(subject, session: session)
        let sameSubjectMounted = belongsToSubject(subject) && !categories.isEmpty
        if let pending = session.unresolvedPublicationId {
            let pause = OfflineUnavailability.publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: pending, domainPub: scores ?? catalogue.observedPublicationId)
            if !sameSubjectMounted { invalidate() }
            retainedPause = pause
            if !sameSubjectMounted { loadState = .paused(pause) }
        } else if let scores, scores != catalogue.observedPublicationId {
            let pause = OfflineUnavailability.publicationMismatchPaused(domain: .selectedProfileScores, catalogPub: catalogue.observedPublicationId, domainPub: scores)
            if !sameSubjectMounted { invalidate() }
            retainedPause = pause
            if !sameSubjectMounted { loadState = .paused(pause) }
        } else if !sameSubjectMounted {
            if !belongsToSubject(subject) { invalidate() }
            retainedPause = nil
            loadState = .loading
        }
    }

    private func scores(_ subject: ActiveSubject, session: FestivalSession, songs: [Song]) -> [String: [Instrument: PlayerScore]] {
        switch subject {
        case .player: session.selectedPlayerScores
        case .band: SuggestionBandAdapter.scoresIndex(from: session.selectedBandScores, songs: songs)
        }
    }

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
        if generator != nil { candidateChangePending = true } else { invalidate() }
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
    func ensureLoaded(session: FestivalSession, allowInPlace: Bool = true) async {
        guard let subject = activeSubject(session) else { return }
        if sourceIdentity != nil, !belongsToSubject(subject) {
            invalidate()
        }
        loadGeneration += 1
        let loadToken = loadGeneration
        // Deselecting mid-load starts no new load, so nothing else would leave `.loading`.
        defer {
            if loadToken == loadGeneration, activeSubject(session) != subject { invalidate() }
        }
        activeMode = if case .band = subject { .band() } else { .solo }
        if session.dataRouter.connectivity == .offline {
            let route = await offlineSuggestionsRoute(session: session, subject: subject)
            guard !Task.isCancelled, loadToken == loadGeneration, activeSubject(session) == subject else { return }
            if applyOfflineGate(route, subject: subject) { return }
        }
        if case .player = subject {
            switch session.playerLoadState {
            case .loading, .failed: await session.loadSelectedScores()
            case .none, .available, .syncing: break
            }
            if session.playerLoadState == .none, session.selectedPlayerScoreObservation == nil,
               session.dataRouter.connectivity == .offline { await session.refreshSelectedPlayer() }
        } else {
            switch session.bandLoadState {
            case .loading, .failed: await session.loadSelectedScores()
            case .none: await session.refreshSelectedBand()
            case .available, .syncing: break
            }
        }
        guard !Task.isCancelled, loadToken == loadGeneration, activeSubject(session) == subject else { return }
        if case let .failed(issue) = subjectState(subject, session: session) {
            if issue.isOfflineUnavailable { loadState = .failure(issue); return }
        }
        guard subjectState(subject, session: session) == .available else { return }
        if categories.isEmpty, loadState != .loading { loadState = .loading }
        do {
            let payload = try await session.catalog()
            guard !Task.isCancelled, loadToken == loadGeneration, activeSubject(session) == subject,
                  subjectState(subject, session: session) == .available else { return }
            let anchor = anchor(session, subject: subject, catalogue: payload)
            guard let anchor else { pauseIfNeeded(session, subject: subject, catalogue: payload); return }
            if candidateSongIds != nil, candidatePublicationId != anchor {
                if generator == nil { categories = []; latestBatchIds = []; renderedScores = [:]; mixGeneration += 1; finishActiveLoadMore() }
                candidatesPaused = true; loadState = .loaded; return
            }
            candidatesPaused = false
            if candidateChangePending, generator != nil {
                candidateChangePending = false
                await refreshInPlace(session: session); return
            }
            let identity = subject.sourceIdentity(for: anchor)
            if identity != sourceIdentity || generator == nil {
                if allowInPlace, generator != nil, sourceIdentity?.hasPrefix(subject.identityPrefix) == true {
                    await refreshInPlace(session: session); return
                }
                sourceIdentity = identity; mixGeneration += 1; finishActiveLoadMore()
                let requested = mixGeneration
                retainedPause = nil
                generator = nil; categories = []; latestBatchIds = []; renderedScores = [:]; hasMore = true; loadState = .loading
                #if DEBUG
                let lookahead = Self.debugBatchDelay == nil ? SuggestionsPaginationPolicy.lookaheadBatches : 0
                #else
                let lookahead = SuggestionsPaginationPolicy.lookaheadBatches
                #endif
                let candidates = candidateSongIds, candidatePub = candidatePublicationId
                let rivals: RivalsAllResponse?
                if case let .player(player) = subject { rivals = await rivalsAll(session: session, accountId: player.accountId, expectedPublication: anchor) }
                else { rivals = nil }
                guard !Task.isCancelled, loadToken == loadGeneration, mixGeneration == requested,
                      sourceIdentity == identity, activeSubject(session) == subject else { return }
                if candidateSongIds != candidates || candidatePublicationId != candidatePub {
                    if candidateSongIds != nil, candidatePublicationId != anchor { candidatesPaused = true; sourceIdentity = nil; loadState = .loaded }
                    else { invalidate() }
                    return
                }
                guard subjectState(subject, session: session) == .available,
                      self.anchor(session, subject: subject, catalogue: payload) == anchor else { invalidate(); return }
                var built: (SuggestionPageSource, [String: [Instrument: PlayerScore]], Int, SyncRefreshToken)?
                for _ in 0..<2 {
                    let scores = scores(subject, session: session, songs: payload.catalog.songs)
                    let token = session.syncToken(for: Self.syncDomains)
                    let season = SuggestionSeason.effective(currentSeason: payload.catalog.currentSeason, scores: scores)
                    let engine = SuggestionPageSource(season: season, generation: requested, fixedDisplayCount: fixedDisplayCount, lookahead: lookahead)
                    switch subject {
                    case .player: await engine.prepare(songs: payload.catalog.songs, candidates: candidates, scores: scores, rivals: rivals)
                    case .band:
                        await engine.prepareBand(songs: payload.catalog.songs, candidates: candidates,
                            bandScores: session.selectedBandScores, bandComboId: nil)
                    }
                    guard !Task.isCancelled, loadToken == loadGeneration, mixGeneration == requested,
                          sourceIdentity == identity, activeSubject(session) == subject else { return }
                    if candidateSongIds != candidates || candidatePublicationId != candidatePub {
                        if candidateSongIds != nil, candidatePublicationId != anchor { candidatesPaused = true; sourceIdentity = nil; loadState = .loaded }
                        else { invalidate() }
                        return
                    }
                    guard subjectState(subject, session: session) == .available,
                          self.anchor(session, subject: subject, catalogue: payload) == anchor else { invalidate(); return }
                    if token == session.syncToken(for: Self.syncDomains), self.scores(subject, session: session, songs: payload.catalog.songs) == scores {
                        built = (engine, scores, season, token); break
                    }
                }
                guard !Task.isCancelled, loadToken == loadGeneration, mixGeneration == requested,
                      sourceIdentity == identity, activeSubject(session) == subject else { return }
                guard let (engine, scores, season, token) = built else { invalidate(); return }
                retainedPause = nil
                currentSeason = season; sourceSession = session; renderedScores = scores; reconciledSyncToken = token
                renderedPublicationId = anchor; generator = engine
            } else {
                retainedPause = nil
            }
            if categories.isEmpty {
                if activeLoadMoreToken != nil {
                    await waitForActiveLoadMore()
                    guard !Task.isCancelled, loadToken == loadGeneration, activeSubject(session) == subject else { return }
                }
                if categories.isEmpty {
                    await loadMore(expectedMixGeneration: mixGeneration)
                    guard !Task.isCancelled, loadToken == loadGeneration, activeSubject(session) == subject else { return }
                    if categories.isEmpty, hasMore, retainedPause == nil, !candidatesPaused,
                       let gen = generator, let pub = renderedPublicationId,
                       sourceIdentity == subject.sourceIdentity(for: pub) {
                        while activeLoadMoreToken != nil {
                            await waitForActiveLoadMore()
                            guard !Task.isCancelled, loadToken == loadGeneration, activeSubject(session) == subject,
                                  self.generator === gen else { return }
                        }
                        if categories.isEmpty, hasMore, retainedPause == nil, !candidatesPaused {
                            if session.syncToken(for: Self.syncDomains) != reconciledSyncToken {
                                await refreshInPlace(session: session)
                            } else {
                                await loadMore(expectedMixGeneration: mixGeneration)
                            }
                        }
                    }
                } else {
                    loadState = .loaded
                }
            } else {
                loadState = .loaded
            }
        } catch {
            guard !Task.isCancelled, loadToken == loadGeneration, activeSubject(session) == subject, categories.isEmpty else { return }
            loadState = .failure(ServiceIssue(error))
        }
    }

    /// Reconciles a mounted mix and lookahead; only identity or explicit mix changes recreate it.
    func refreshInPlace(session: FestivalSession) async {
        guard let subject = activeSubject(session) else { return }
        if sourceIdentity != nil, !belongsToSubject(subject) {
            invalidate()
        }
        let capturedLoad = loadGeneration
        let capturedMix = mixGeneration
        let capturedIdentity = sourceIdentity
        let capturedGenerator = generator
        activeMode = if case .band = subject { .band() } else { .solo }
        if session.dataRouter.connectivity == .offline {
            let route = await offlineSuggestionsRoute(session: session, subject: subject)
            guard !Task.isCancelled, loadGeneration == capturedLoad, mixGeneration == capturedMix,
                  sourceIdentity == capturedIdentity, self.generator === capturedGenerator,
                  activeSubject(session) == subject else { return }
            if applyOfflineGate(route, subject: subject) { return }
        }
        guard let generator, let sourceIdentity,
              let catalogue = session.committedCatalogPayload,
              let anchor = anchor(session, subject: subject, catalogue: catalogue),
              sourceIdentity.hasPrefix(subject.identityPrefix) else {
            await ensureLoaded(session: session, allowInPlace: false)
            return
        }
        let candidates = candidateSongIds
        let candidatePub = candidatePublicationId
        if candidates != nil, candidatePub != catalogue.observedPublicationId {
            candidatesPaused = true
            return
        }
        candidatesPaused = false
        guard subjectState(subject, session: session) == .available,
              subjectMatches(subject, session: session, publication: anchor) else { return }
        let token = session.syncToken(for: Self.syncDomains)
        let rivals: RivalsAllResponse?
        if case let .player(player) = subject { rivals = await rivalsAll(session: session, accountId: player.accountId, expectedPublication: anchor) }
        else { rivals = nil }
        guard !Task.isCancelled,
              loadGeneration == capturedLoad,
              mixGeneration == capturedMix,
              token == session.syncToken(for: Self.syncDomains),
              self.generator === generator,
              activeSubject(session) == subject,
              self.anchor(session, subject: subject, catalogue: catalogue) == anchor,
              subjectState(subject, session: session) == .available,
              subjectMatches(subject, session: session, publication: anchor),
              candidateSongIds == candidates,
              candidatePublicationId == candidatePub else {
            if !Task.isCancelled, loadGeneration == capturedLoad, mixGeneration == capturedMix,
               self.generator === generator, activeSubject(session) == subject,
               candidateSongIds != nil, candidatePublicationId != catalogue.observedPublicationId {
                candidatesPaused = true
            }
            return
        }
        let scores = scores(subject, session: session, songs: catalogue.catalog.songs)
        let seasonInput = session.catalogCurrentSeason ?? 0
        let effectiveSeason: Int
        switch subject {
        case .player:
            effectiveSeason = await generator.reconcile(songs: catalogue.catalog.songs, candidates: candidates,
                scores: scores, rivals: rivals, currentSeason: seasonInput)
        case .band:
            effectiveSeason = await generator.reconcileBand(songs: catalogue.catalog.songs, candidates: candidates,
                bandScores: session.selectedBandScores, bandComboId: nil, currentSeason: seasonInput)
        }
        let songs = candidates.map { ids in catalogue.catalog.songs.filter { ids.contains($0.songId) } }
            ?? catalogue.catalog.songs
        let projected: [SuggestionCategory]
        while true {
            let snapshot = categories
            let capturedBatch = batchGeneration
            #if DEBUG
            if let gate = debugRefreshProjectGate {
                await gate()
            }
            #endif
            let candidateProjection = await generator.project(
                snapshot, songs: songs, scores: scores, currentSeason: effectiveSeason
            )
            guard !Task.isCancelled,
                  loadGeneration == capturedLoad,
                  mixGeneration == capturedMix,
                  token == session.syncToken(for: Self.syncDomains),
                  self.generator === generator,
                  activeSubject(session) == subject,
                  self.anchor(session, subject: subject, catalogue: catalogue) == anchor,
                  subjectState(subject, session: session) == .available,
                  subjectMatches(subject, session: session, publication: anchor),
                  self.scores(subject, session: session, songs: catalogue.catalog.songs) == scores,
                  candidateSongIds == candidates,
                  candidatePublicationId == candidatePub else {
                if !Task.isCancelled, loadGeneration == capturedLoad, mixGeneration == capturedMix,
                   self.generator === generator, activeSubject(session) == subject,
                   candidateSongIds != nil, candidatePublicationId != catalogue.observedPublicationId {
                    candidatesPaused = true
                }
                return
            }
            if batchGeneration == capturedBatch, categories == snapshot {
                projected = candidateProjection
                break
            }
        }
        retainedPause = nil
        currentSeason = effectiveSeason
        renderedScores = scores
        reconciledSyncToken = token
        renderedPublicationId = anchor
        if projected != categories { categories = projected }
        self.sourceIdentity = subject.sourceIdentity(for: anchor)
        if categories.isEmpty, activeLoadMoreToken != nil || (loadState == .loading && hasMore) {
            #if DEBUG
            if let gate = debugRefreshWaitGate {
                await gate()
                guard !Task.isCancelled, loadGeneration == capturedLoad, mixGeneration == capturedMix,
                      self.generator === generator, activeSubject(session) == subject else { return }
            }
            #endif
            while activeLoadMoreToken != nil {
                await waitForActiveLoadMore()
                guard !Task.isCancelled, loadGeneration == capturedLoad, mixGeneration == capturedMix,
                      self.generator === generator, activeSubject(session) == subject else { return }
            }
            if categories.isEmpty, hasMore, retainedPause == nil, !candidatesPaused {
                if session.syncToken(for: Self.syncDomains) != reconciledSyncToken {
                    await refreshInPlace(session: session)
                } else {
                    await loadMore(expectedMixGeneration: mixGeneration)
                }
            } else if !categories.isEmpty {
                loadState = .loaded
            }
        } else {
            loadState = .loaded
        }
    }

    private func finishActiveLoadMore(token: Int? = nil) {
        if let token, activeLoadMoreToken != token { return }
        activeLoadMoreToken = nil
        isLoadingMore = false
        let waiters = loadMoreWaiters
        loadMoreWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func waitForActiveLoadMore() async {
        guard activeLoadMoreToken != nil else { return }
        await withCheckedContinuation { continuation in
            if activeLoadMoreToken == nil {
                continuation.resume()
            } else {
                loadMoreWaiters.append(continuation)
            }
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
        guard expectedMixGeneration == mixGeneration,
              let generator, hasMore, !isLoadingMore, retainedPause == nil else { return }
        guard let session = sourceSession, let subject = activeSubject(session),
              let sourceIdentity, sourceIdentity.hasPrefix(subject.identityPrefix) else {
            return
        }
        if session.dataRouter.connectivity == .offline, !SyncDomainSettings.offlineSuggestions.value(in: session.syncSettingsStorage) { return }
        // Check publication and reconciled sync-token coherence before consuming a page from the generator
        // so neither a rollover nor an unreconciled same-publication score update can append stale rows.
        let syncDomains: [SyncRefreshDomain] = [
            .publication, .songs, .selectedPlayerScores, .selectedBandScores, .offlineData,
        ]
        guard let catalogue = session.committedCatalogPayload,
              let expectedPublication = anchor(session, subject: subject, catalogue: catalogue),
              renderedPublicationId == expectedPublication,
              sourceIdentity == subject.sourceIdentity(for: expectedPublication),
              let expectedSyncToken = reconciledSyncToken,
              session.syncToken(for: syncDomains) == expectedSyncToken,
              !candidatesPaused,
              retainedPause == nil else {
            return
        }
        let expectedSubject = subject
        let expectedIdentity = sourceIdentity
        let count = effectivePageSize
        loadMoreToken += 1
        let myToken = loadMoreToken
        activeLoadMoreToken = myToken
        isLoadingMore = true
        defer { finishActiveLoadMore(token: myToken) }
        #if DEBUG
        if let gate = debugLoadMoreGate {
            await gate()
            guard !Task.isCancelled, expectedMixGeneration == mixGeneration,
                  self.generator === generator, let currentSession = sourceSession,
                  activeSubject(currentSession) == expectedSubject else { return }
        }
        if !categories.isEmpty, let delay = Self.debugBatchDelay {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, expectedMixGeneration == mixGeneration,
                  self.generator === generator, let currentSession = sourceSession,
                  activeSubject(currentSession) == expectedSubject else { return }
        }
        #endif
        #if DEBUG && os(iOS)
        let measurement = UIKitLayoutCostProbe.begin(.suggestionGeneration)
        defer { UIKitLayoutCostProbe.end(measurement) }
        #endif
        guard let next = await generator.next(count, generation: expectedMixGeneration) else { return }
        guard mixGeneration == expectedMixGeneration, self.generator === generator else { return }
        guard !Task.isCancelled else {
            await generator.prependUnconsumed(next, generation: expectedMixGeneration)
            return
        }
        guard let currentSession = sourceSession, let currentSubject = activeSubject(currentSession),
              currentSubject == expectedSubject,
              let currentIdentity = self.sourceIdentity, currentIdentity.hasPrefix(currentSubject.identityPrefix) else {
            return
        }
        if currentSession.dataRouter.connectivity == .offline, !SyncDomainSettings.offlineSuggestions.value(in: currentSession.syncSettingsStorage) {
            await generator.prependUnconsumed(next, generation: expectedMixGeneration)
            return
        }
        guard let currentCatalogue = currentSession.committedCatalogPayload,
              let currentPub = anchor(currentSession, subject: currentSubject, catalogue: currentCatalogue),
              currentPub == expectedPublication,
              renderedPublicationId == currentPub,
              currentIdentity == expectedIdentity,
              reconciledSyncToken == expectedSyncToken,
              currentSession.syncToken(for: syncDomains) == expectedSyncToken,
              !candidatesPaused,
              retainedPause == nil else {
            await generator.prependUnconsumed(next, generation: expectedMixGeneration)
            return
        }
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
        finishActiveLoadMore()
        latestBatchIds = []
        guard generator != nil else { return }
        categories = []
        hasMore = true
    }

    /// Force a full reload on the next `ensureLoaded` (e.g. after a profile change).
    func invalidate() {
        loadGeneration += 1
        mixGeneration += 1
        finishActiveLoadMore()
        retainedPause = nil
        generator = nil
        sourceIdentity = nil
        reconciledSyncToken = nil
        renderedPublicationId = nil
        sourceSession = nil
        categories = []
        latestBatchIds = []
        renderedScores = [:]
        hasMore = true
        loadState = .idle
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
private func rivalsAll(session: FestivalSession, accountId: String, expectedPublication: Int?) async -> RivalsAllResponse? {
    guard let expectedPublication else { return nil }
    let request = OfflineReadRequest.rivals(accountId: accountId)
    let decision = await session.offlineRoute(request, selected: true)
    if case .local = decision.route {
        guard decision.publicationId == expectedPublication else { return nil }
        return try? await session.dataRouter.document(RivalsAllResponse.self, key: "p:\(accountId)", artifact: "p.rivals_all")
    }
    if case .unavailable = decision.route { return nil }
    guard session.dataRouter.connectivity != .offline else { return nil }
    return try? await session.routedLive(fallback: session.offlineFallback(decision), local: {
        guard decision.publicationId == expectedPublication else { return nil }
        return try await session.dataRouter.document(RivalsAllResponse.self, key: "p:\(accountId)", artifact: "p.rivals_all")
    }) { try await session.client().rivalsSuggestions(accountId: accountId) }
}
