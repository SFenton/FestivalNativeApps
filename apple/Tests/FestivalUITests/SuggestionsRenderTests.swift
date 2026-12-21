#if os(macOS)
import AppKit
import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI
import FestivalDesign

// MARK: - Synthetic fixtures
//
// `SuggestionCategoryCardView`/`SuggestionSongRowView` are pure presentation over
// already-generated `SuggestionCategory`/`SuggestionSongItem` values, so these are
// built directly rather than depending on `SuggestionGenerator` picking a specific
// pipeline out of the shared fixture's two-song catalogue (the two-song catalogue
// legitimately yields zero categories for most pipelines — see
// `SuggestionsJourneyTests.swift`'s own header comment on this).

private func sampleSong(id: String, title: String, artist: String = "Fixture Artist") throws -> Song {
    try JSONDecoder().decode(Song.self, from: Data("""
    {"songId":"\(id)","title":"\(title)","artist":"\(artist)","album":null,"year":null,
     "durationSeconds":null,"albumArt":null,"difficulty":null,
     "pathArtifactGenerationId":null,"sig":null,"maxScores":null}
    """.utf8))
}


// MARK: - SuggestionCategoryCardView / SuggestionSongRowView





// MARK: - SuggestionsFilterSheet





// MARK: - SuggestionsScreen states
//
// Reuses the shared real loopback fixture server (`RivalsMockService`) so
// `session.catalog()`/`session.viewPlayer`/`rivalsAll` all resolve consistently.

@MainActor
func suggestionsFixtureSession(
    identity accountId: String? = nil
) async throws -> (session: FestivalSession, storage: UserDefaults?, suite: String?) {
    let baseURL = try await RivalsMockService.shared.baseURL()
    let client = try FestivalAPI(baseURL: baseURL, transport: URLSessionHTTPTransport())
    guard let accountId else {
        return (FestivalSession(factory: { client }), nil, nil)
    }
    let suite = "fst.tests.suggestions.\(UUID().uuidString)"
    let storage = try #require(UserDefaults(suiteName: suite))
    let identity: [String: String] = ["accountId": accountId, "displayName": "Fixture Suggestions Player"]
    storage.set(try JSONSerialization.data(withJSONObject: identity), forKey: SelectedPlayerIdentity.storageKey)
    let session = FestivalSession(factory: { client }, selectionStorage: storage)
    return (session, storage, suite)
}

@MainActor
@Test func suggestionsScreenShowsSyncingState() async throws {
    let (session, storage, suite) = try await suggestionsFixtureSession(identity: "fixture-syncing")
    defer { if let suite { storage?.removePersistentDomain(forName: suite) } }
    let model = SuggestionsViewModel(filter: .defaults())
    await model.ensureLoaded(session: session)
    #expect(session.playerLoadState == .syncing)
    #expect(model.loadState == .idle)
}

@MainActor
@Test func suggestionsScreenShowsFailedStateForDeniedProfile() async throws {
    let (session, storage, suite) = try await suggestionsFixtureSession(identity: "fixture-denied")
    defer { if let suite { storage?.removePersistentDomain(forName: suite) } }
    let model = SuggestionsViewModel(filter: .defaults())
    await model.ensureLoaded(session: session)
    if case .failed = session.playerLoadState {} else { Issue.record("Expected denied selected-player scores") }
    #expect(model.loadState == .idle)
}

@MainActor
@Test func suggestionsScreenSettlesToListOrEmptyAfterSelection() async throws {
    let (session, storage, suite) = try await suggestionsFixtureSession(identity: "fixture-player-1")
    defer { if let suite { storage?.removePersistentDomain(forName: suite) } }
    let model = SuggestionsViewModel(filter: .defaults())
    await model.ensureLoaded(session: session)
    #expect(session.playerLoadState == .available)
    #expect(model.loadState == .loaded)
}




/// Syncing is a paused state, not a no-results one: the page and the iPhone Duo
/// picks region keep their syncing title and offer Retry (empty-error-states R1, R8).


/// The fixture catalogue may or may not produce a populated mix for this account;
/// either reachable outcome (`fst.suggestions.list` or `.no-results`) is a valid,
/// fully-loaded render — this proves `ensureLoaded`/the generator path actually ran
/// to completion, matching `SuggestionsJourneyTests`'s own tolerant assertion.

// MARK: - Initial mix loading

/// Holds only Suggestions' optional rivals annotation while the first generator builds.
private actor HeldSuggestionsRivalsTransport: HTTPTransport {
    private var heldRivals: CheckedContinuation<HTTPResult, Error>?
    private var waiting: CheckedContinuation<Void, Never>?

    /// Serve one coherent selected-player fixture and suspend `/rivals/all`.
    ///
    /// - Parameter request: One keyless public read from Suggestions.
    /// - Returns: A publication-pinned profile/catalogue or the held rivals response.
    /// - Throws: Unsafe or unrelated requests.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "X-API-Key") == nil,
              request.allHTTPHeaderFields?.keys.contains(where: {
                  $0.lowercased().hasPrefix("x-fst-selected-")
              }) != true else {
            throw FestivalAPIError.invalidResponse
        }
        switch request.url?.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/player/fixture-player-1":
            guard request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "7" else {
                throw FestivalAPIError.invalidPublication
            }
            return HTTPResult(
                status: 200,
                data: Data("""
                {"accountId":"fixture-player-1","displayName":"Fixture Suggestions Player",
                 "totalScores":1,"scores":[{"si":"fixture-pulse","ins":"01",
                 "sc":99900,"acc":979,"fc":false,"st":5,"sn":9,"pct":0.1,"rk":1,"te":10}]}
                """.utf8),
                headers: ["X-FST-Publication-Id": "7"]
            )
        case "/api/songs":
            guard request.value(forHTTPHeaderField: "X-FST-Publication-Id") == "7" else {
                throw FestivalAPIError.invalidPublication
            }
            return HTTPResult(
                status: 200,
                data: Data("""
                {"count":1,"currentSeason":9,"songs":[{"songId":"fixture-pulse",
                 "title":"Fixture Pulse","artist":"Fixture",
                 "difficulty":{"guitar":3},"maxScores":{"Solo_Guitar":100000}}]}
                """.utf8),
                headers: ["X-FST-Publication-Id": "7"]
            )
        case "/api/player/fixture-player-1/rivals/all":
            return try await withCheckedThrowingContinuation { continuation in
                heldRivals = continuation
                waiting?.resume()
                waiting = nil
            }
        default:
            throw FestivalAPIError.invalidResource
        }
    }

    /// Wait until the optional rivals request is actually suspended.
    func waitForHeldRivals() async {
        if heldRivals != nil { return }
        await withCheckedContinuation { waiting = $0 }
    }

    /// Complete the optional annotation read as an ordinary no-rivals result.
    func releaseRivals() {
        heldRivals?.resume(returning: HTTPResult(status: 404, data: Data()))
        heldRivals = nil
    }
}

/// A menu remix during the first optional annotation read must not orphan that build.
@MainActor
@Test func remixDuringInitialRivalsReadKeepsTheFirstSuggestionsMix() async throws {
    let transport = HeldSuggestionsRivalsTransport()
    let client = try FestivalAPI(transport: transport)
    let identity = try JSONDecoder().decode(
        SelectedPlayerIdentity.self,
        from: Data("""
        {"accountId":"fixture-player-1","displayName":"Fixture Suggestions Player"}
        """.utf8)
    )
    let session = FestivalSession(factory: { client }, debugSelectedPlayer: identity)
    let model = SuggestionsViewModel(filter: .defaults())

    let firstLoad = Task { await model.ensureLoaded(session: session) }
    await transport.waitForHeldRivals()
    let buildingGeneration = model.mixGeneration

    model.startNewMix()
    await model.ensureLoaded(session: session)
    #expect(model.mixGeneration == buildingGeneration)

    await transport.releaseRivals()
    await firstLoad.value
    #expect(model.loadState == .loaded)

    model.startNewMix()
    #expect(model.mixGeneration == buildingGeneration + 1)
}

// MARK: - Local pagination

@MainActor
@Test func playerDeselectionDuringSuggestionsPreparationDiscardsTheOldMix() async throws {
    let transport = HeldSuggestionsRivalsTransport()
    let client = try FestivalAPI(transport: transport)
    let player = try JSONDecoder().decode(SelectedPlayerIdentity.self, from: Data("""
    {"accountId":"fixture-player-1","displayName":"Fixture Suggestions Player"}
    """.utf8))
    let session = FestivalSession(factory: { client }, debugSelectedPlayer: player)
    let model = SuggestionsViewModel(filter: .defaults())
    let load = Task { await model.ensureLoaded(session: session) }
    await transport.waitForHeldRivals()
    session.deselectPlayer()
    await transport.releaseRivals()
    await load.value
    #expect(model.loadState == .idle)
    #expect(model.categories.isEmpty && !model.isLoadingMore)
}

@Test func delayedSuggestionPageDoesNotConsumeTheNewSeededMix() async throws {
    let songs = try (1...40).map { i in
        try JSONDecoder().decode(Song.self, from: Data("""
        {"songId":"fixture-\(i)","title":"Fixture \(i)","artist":"Artist \(i % 4)","year":2001,"difficulty":{"guitar":3,"bass":2}}
        """.utf8))
    }
    let source = SuggestionPageSource(season: 9, generation: 1, lookahead: 0)
    await source.prepare(songs: songs, candidates: nil, scores: [:], rivals: nil)
    let reference = SuggestionGenerator(options: .init(currentSeason: 9))
    reference.setSource(songs: songs, scoresIndex: [:])
    let first = try #require(await source.next(2, generation: 1))
    #expect(!first.isEmpty && first == reference.getNext(2))
    reference.resetForEndless()
    #expect(await source.next(2, generation: 2) == reference.getNext(2))
    #expect(await source.next(2, generation: 1) == nil)
    let following = try #require(await source.next(2, generation: 2))
    #expect(!following.isEmpty && following == reference.getNext(2))
}

@Test func cancelledContinuationPreservesBufferedSuggestionsForReturn() async throws {
    let songs = try (1...40).map { try sampleSong(id: "return-\($0)", title: "Return \($0)") }
    let source = SuggestionPageSource(season: 9, generation: 1)
    await source.prepare(songs: songs, candidates: nil, scores: [:], rivals: nil)
    let reference = SuggestionGenerator(options: .init(currentSeason: 9))
    reference.setSource(songs: songs, scoresIndex: [:])
    #expect(await source.next(2, generation: 1) == reference.getNext(2))
    await source.settleLookahead()
    let gate = AsyncStream<Void>.makeStream()
    let continuation = Task {
        for await _ in gate.stream { break }
        return await source.next(2, generation: 1)
    }
    continuation.cancel()
    gate.continuation.finish()
    #expect(await continuation.value == nil)
    let expected = reference.getNext(2)
    try #require(!expected.isEmpty)
    #expect(await source.next(2, generation: 1) == expected)
}

@Test func lookaheadPreservesSeededOrderWithinAMix() async throws {
    let songs = try (1...40).map { index in try sampleSong(id: "lookahead-\(index)", title: "Lookahead \(index)") }
    let source = SuggestionPageSource(season: 9, generation: 1, lookahead: 2)
    await source.prepare(songs: songs, candidates: nil, scores: [:], rivals: nil)
    let reference = SuggestionGenerator(options: .init(currentSeason: 9))
    reference.setSource(songs: songs, scoresIndex: [:])

    let first = try #require(await source.next(2, generation: 1))
    await source.settleLookahead()
    let actual = [first]
        + [(try #require(await source.next(2, generation: 1))),
           (try #require(await source.next(2, generation: 1))),
           (try #require(await source.next(2, generation: 1)))]
    let expected = (0..<4).map { _ in reference.getNext(2) }
    #expect(actual == expected)
}

@Test func lookaheadIsDiscardedOnRemix() async throws {
    let songs = try (1...40).map { index in try sampleSong(id: "remix-\(index)", title: "Remix \(index)") }
    let source = SuggestionPageSource(season: 9, generation: 1, lookahead: 2)
    await source.prepare(songs: songs, candidates: nil, scores: [:], rivals: nil)
    _ = await source.next(2, generation: 1)
    await source.settleLookahead()

    let reference = SuggestionGenerator(options: .init(currentSeason: 9))
    reference.setSource(songs: songs, scoresIndex: [:])
    _ = reference.getNext(2)
    _ = reference.getNext(2)
    _ = reference.getNext(2)
    reference.resetForEndless()
    #expect(await source.next(2, generation: 2) == reference.getNext(2))
    #expect(await source.next(2, generation: 1) == nil)
}

@Test func lookaheadDrainsThenReportsExhaustion() async throws {
    let songs = try (1...40).map { index in try sampleSong(id: "exhaust-\(index)", title: "Exhaust \(index)") }
    let source = SuggestionPageSource(season: 9, generation: 1, lookahead: 2)
    await source.prepare(songs: songs, candidates: nil, scores: [:], rivals: nil)
    var pages = 0
    while pages < 500, let page = await source.next(1, generation: 1), !page.isEmpty {
        pages += 1
        await source.settleLookahead()
    }
    #expect(pages > 2)
    #expect(await source.next(1, generation: 1)?.isEmpty == true)
}

@Test func lookaheadDoesNotDelayTheFirstPage() async throws {
    let songs = try (1...20).map { index in try sampleSong(id: "first-\(index)", title: "First \(index)") }
    let source = SuggestionPageSource(season: 9, generation: 1, lookahead: 2)
    await source.prepare(songs: songs, candidates: nil, scores: [:], rivals: nil)
    let reference = SuggestionGenerator(options: .init(currentSeason: 9))
    reference.setSource(songs: songs, scoresIndex: [:])
    #expect(await source.next(2, generation: 1) == reference.getNext(2))
}

@MainActor
@Suite(.serialized)
struct SuggestionsPaginationPolicyTests {
    /// Native velocity is projected early enough for a strong phone or unfolded-Duo fling.
    @Test func continuationRunwayProjectsNativeReleaseVelocity() {
        let coast = SuggestionsPaginationPolicy.projectedCoast(
            velocityPerMillisecond: 4.5,
            decelerationRate: 0.998
        )
        #expect(abs(coast - 2_245.5) <= 1)
        #expect(SuggestionsPaginationPolicy.projectedCoast(
            velocityPerMillisecond: 0, decelerationRate: 0.998
        ) == 0)
        #expect(SuggestionsPaginationPolicy.projectedCoast(
            velocityPerMillisecond: -4, decelerationRate: 0.998
        ) == 0)
        #expect(SuggestionsPaginationPolicy.runway(viewportHeight: 600, projectedCoast: 0) == 3_600)
        #expect(abs(SuggestionsPaginationPolicy.runway(
            viewportHeight: 600, projectedCoast: 4_491
        ) - 5_091) <= 1)
        #expect(SuggestionsPaginationPolicy.shouldContinue(
            remainingHeight: 4_000, viewportHeight: 600, projectedCoast: 4_491
        ))
        #expect(!SuggestionsPaginationPolicy.shouldContinue(
            remainingHeight: 4_000, viewportHeight: 600, projectedCoast: 0
        ))
        #expect(SuggestionsPaginationPolicy.runway(
            viewportHeight: 750, projectedCoast: 10_000
        ) == 7_500)
        #expect(SuggestionsPaginationPolicy.runway(
            viewportHeight: 1_024, projectedCoast: 0
        ) == 6_144)
    }

    /// A continuation episode is bounded, including repeated sparse filtered appends.
    @Test func continuationChainBudgetIsBoundedAndResettable() {
        var budget = SuggestionsPaginationPolicy.ChainBudget()
        #expect(budget.allowsChain)
        for _ in 0..<5 {
            budget.noteAppend(addedVisibleHeight: 400, viewportHeight: 600)
            #expect(budget.allowsChain)
        }
        budget.noteAppend(addedVisibleHeight: 400, viewportHeight: 600)
        #expect(!budget.allowsChain)
        budget.noteTouchDown()
        #expect(budget.allowsChain)

        budget.noteAppend(addedVisibleHeight: 100, viewportHeight: 600)
        #expect(budget.allowsChain)
        budget.noteAppend(addedVisibleHeight: 100, viewportHeight: 600)
        #expect(!budget.allowsChain)
        budget.noteAppend(addedVisibleHeight: 200, viewportHeight: 600)
        #expect(budget.allowsChain, "a non-sparse append clears the sparse stop")
        budget.noteTouchDown()
        budget.noteAppend(addedVisibleHeight: 149, viewportHeight: 600)
        budget.noteAppend(addedVisibleHeight: 150, viewportHeight: 600)
        #expect(budget.allowsChain)
    }

    /// Native prefetch reaches the same three-card boundary as the old `willDisplay` rule.
    @Test func prefetchHonoursBatchBoundary() {
        #expect(!SuggestionsPaginationPolicy.shouldContinue(prefetchedIndex: 6, itemCount: 10))
        #expect(SuggestionsPaginationPolicy.shouldContinue(prefetchedIndex: 7, itemCount: 10))
        #expect(SuggestionsPaginationPolicy.shouldContinue(prefetchedIndex: 0, itemCount: 1))
        #expect(!SuggestionsPaginationPolicy.shouldContinue(prefetchedIndex: 0, itemCount: 0))
    }

    /// Repeated scroll/prefetch callbacks do not duplicate a batch. A new batch, filter or
    /// mix gets a fresh request; no provider observation alone changes the token.
    @Test func continuationClaimsRejectDuplicatesAndStaleGenerations() {
        let filter = SuggestionFilterSettings.defaults()
        let first = SuggestionsPaginationPolicy.Token(
            mixGeneration: 1, batchGeneration: 1, filter: filter, visibleInstruments: [.lead]
        )
        var claims = SuggestionsPaginationPolicy.Claims()
        let notPresented = claims.claim(first, rendered: nil, canContinue: true)
        #expect(!notPresented)
        let firstClaim = claims.claim(first, rendered: first, canContinue: true)
        #expect(firstClaim)
        let duplicate = claims.claim(first, rendered: first, canContinue: true)
        #expect(!duplicate)
        let unavailable = claims.claim(first, rendered: first, canContinue: false)
        #expect(!unavailable)

        let nextBatch = SuggestionsPaginationPolicy.Token(
            mixGeneration: 1, batchGeneration: 2, filter: filter, visibleInstruments: [.lead]
        )
        let stillShowingFirst = claims.claim(nextBatch, rendered: first, canContinue: true)
        #expect(!stillShowingFirst,
                "Another scroll callback for the old snapshot must not consume the next model batch")
        let batchClaim = claims.claim(nextBatch, rendered: nextBatch, canContinue: true)
        #expect(batchClaim)

        var changedFilter = filter
        changedFilter.setInstrumentEnabled(.bass, enabled: false)
        let filtered = SuggestionsPaginationPolicy.Token(
            mixGeneration: 1, batchGeneration: 2, filter: changedFilter, visibleInstruments: [.lead]
        )
        let staleFilter = claims.claim(filtered, rendered: nextBatch, canContinue: true)
        #expect(!staleFilter)
        let filterClaim = claims.claim(filtered, rendered: filtered, canContinue: true)
        #expect(filterClaim)

        let refreshed = SuggestionsPaginationPolicy.Token(
            mixGeneration: 2, batchGeneration: 2, filter: changedFilter, visibleInstruments: [.lead]
        )
        let refreshClaim = claims.claim(refreshed, rendered: refreshed, canContinue: true)
        #expect(refreshClaim)
        claims.reset()
        let resetClaim = claims.claim(first, rendered: first, canContinue: true)
        #expect(resetClaim)
    }

    /// Refresh and account invalidation cannot let an older scheduled continuation into
    /// the replacement mix.
    @Test func suggestionViewModelAdvancesMixGeneration() {
        let model = SuggestionsViewModel(filter: .defaults())
        let initial = model.mixGeneration
        model.invalidate()
        let invalidated = model.mixGeneration
        #expect(invalidated > initial)
        model.startNewMix()
        #expect(model.mixGeneration > invalidated)
    }

    @Test func cardWarmupIsLimitedToTheNewBatch() throws {
        let category = { (number: Int) in
            SuggestionCategory(
                key: "warm-\(number)", title: "Warm \(number)", description: "",
                type: .nearFC, instrument: .lead, songs: []
            )
        }
        let categories = (0..<12).map(category)
        let pending = SuggestionCardWarmupPolicy.appended(
            categories: categories,
            latestBatchIDs: Set(categories.dropFirst(2).map(\.id)),
            previousIDs: Set([categories[0].id, categories[2].id]),
            builtIDs: Set([categories[3].id]),
            maximum: 10
        )
        #expect(pending.map(\.id) == categories.dropFirst(4).map(\.id))
        #expect(pending.count == 8)
    }

    @Test func cardWarmupRejectsEveryStalePresentationInput() {
        let token = SuggestionCardWarmupPolicy.Token(
            presentation: 4, mix: 7, batch: 11, forward: true
        )
        #expect(SuggestionCardWarmupPolicy.isLive(
            token, presentation: 4, mix: 7, batch: 11, forward: true, active: true
        ))
        #expect(!SuggestionCardWarmupPolicy.isLive(
            token, presentation: 5, mix: 7, batch: 11, forward: true, active: true
        ))
        #expect(!SuggestionCardWarmupPolicy.isLive(
            token, presentation: 4, mix: 8, batch: 11, forward: true, active: true
        ))
        #expect(!SuggestionCardWarmupPolicy.isLive(
            token, presentation: 4, mix: 7, batch: 12, forward: true, active: true
        ))
        #expect(!SuggestionCardWarmupPolicy.isLive(
            token, presentation: 4, mix: 7, batch: 11, forward: false, active: true
        ))
        #expect(!SuggestionCardWarmupPolicy.isLive(
            token, presentation: 4, mix: 7, batch: 11, forward: true, active: false
        ))
    }
}
#endif
