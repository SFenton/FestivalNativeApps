#if os(macOS)
import AppKit
import Foundation
import SwiftUI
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

@MainActor
private func cardHost(_ category: SuggestionCategory) -> NSHostingView<some View> {
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    return nativeHostedView(
        SuggestionCategoryCardView(category: category, session: session)
            .frame(width: 380)
            .preferredColorScheme(.dark),
        size: CGSize(width: 380, height: 500)
    )
}

// MARK: - SuggestionCategoryCardView / SuggestionSongRowView

@MainActor
@Test func suggestionCardRendersFullComboStarsAndPercent() throws {
    let song = try sampleSong(id: "fixture-pulse", title: "Fixture Pulse")
    let category = SuggestionCategory(
        key: "near_fc_lead", title: "Near Full Combo", description: "So close!",
        type: .nearFC, instrument: .lead,
        songs: [SuggestionSongItem(song: song, stars: 5, percent: 98.5, fullCombo: true)]
    )
    let host = cardHost(category)
    let window = nativeHostedWindow(host, size: CGSize(width: 380, height: 500))
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    let image = try nativeHostedImage(host)
    _ = try nativeHostedPNG(image, filename: "suggestion-card-fc.png", environment: "FST_SUGGESTIONS_RENDER_OUT")
    #expect(image.width > 0 && image.height > 0)
}

@MainActor
@Test func suggestionCardRendersRivalBadgeWithPositiveAndNegativeDelta() throws {
    let ahead = try sampleSong(id: "fixture-pulse", title: "Fixture Pulse")
    let behind = try sampleSong(id: "fixture-orbit", title: "Fixture Orbit")
    let category = SuggestionCategory(
        key: "song_rival_battleground", title: "Battleground Songs", description: "Rivals cluster here.",
        type: .songRivals, instrument: .lead,
        songs: [
            SuggestionSongItem(
                song: ahead, stars: 4, percent: 91, fullCombo: false,
                percentileDisplay: "Top 10%", rivalName: "Fixture Rival",
                rivalAccountId: "fixture-rival-1", rivalRankDelta: 3
            ),
            SuggestionSongItem(
                song: behind, stars: 2, percent: 70, fullCombo: false,
                rivalName: "A Very Long Rival Display Name", rivalAccountId: "fixture-rival-2",
                rivalRankDelta: -2
            ),
        ]
    )
    let host = cardHost(category)
    let window = nativeHostedWindow(host, size: CGSize(width: 380, height: 500))
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    let image = try nativeHostedImage(host)
    _ = try nativeHostedPNG(image, filename: "suggestion-card-rival.png", environment: "FST_SUGGESTIONS_RENDER_OUT")
    #expect(image.width > 0 && image.height > 0)
}

@MainActor
@Test func rivalSpotlightCardRendersRankDeltaWithoutRepeatingTheRivalName() throws {
    let ahead = try sampleSong(id: "fixture-pulse", title: "Fixture Pulse")
    let behind = try sampleSong(id: "fixture-orbit", title: "Fixture Orbit")
    let category = SuggestionCategory(
        key: "song_rival_spotlight_fixture-rival-1", title: "Rival Spotlight: Fixture Rival",
        description: "A curated mix of your rivalry with Fixture Rival.",
        type: .songRivals, instrument: nil,
        songs: [ahead, behind].enumerated().map { index, song in
            SuggestionSongItem(
                song: song, instrument: .lead, rivalName: "Fixture Rival",
                rivalAccountId: "fixture-rival-1", rivalRankDelta: index == 0 ? 3 : -1
            )
        }
    )
    #expect(!SuggestionRowLayout.showsRivalName(categoryKey: category.key))
    let host = cardHost(category)
    let window = nativeHostedWindow(host, size: CGSize(width: 380, height: 500))
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    let image = try nativeHostedImage(host)
    _ = try nativeHostedPNG(
        image, filename: "suggestion-card-rival-spotlight.png", environment: "FST_SUGGESTIONS_RENDER_OUT"
    )
    #expect(image.width > 0 && image.height > 0)
}

@MainActor
@Test func suggestionCardRendersMultiInstrumentMixWithoutScoreAnnotations() throws {
    let song = try sampleSong(id: "fixture-orbit", title: "Fixture Orbit")
    let category = SuggestionCategory(
        key: "variety_pack", title: "Variety Pack", description: "A mix across charts.",
        type: .varietyPack, instrument: nil,
        songs: [SuggestionSongItem(song: song, instrument: .drums)]
    )
    let host = cardHost(category)
    let window = nativeHostedWindow(host, size: CGSize(width: 380, height: 300))
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    let image = try nativeHostedImage(host)
    _ = try nativeHostedPNG(image, filename: "suggestion-card-variety.png", environment: "FST_SUGGESTIONS_RENDER_OUT")
    #expect(image.width > 0 && image.height > 0)
}

// MARK: - SuggestionsFilterSheet

@MainActor
private func filterSheetHost(
    applied: SuggestionFilterSettings, visible: [Instrument] = [.lead, .bass, .drums]
) -> NSHostingView<some View> {
    nativeHostedView(
        SuggestionsFilterSheet(applied: applied, visibleInstruments: visible, onChange: { _ in })
            .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 900)
    )
}

@MainActor
@Test func suggestionsFilterSheetRendersDefaultDraft() throws {
    let host = filterSheetHost(applied: .defaults())
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 900))
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    let image = try nativeHostedImage(host)
    _ = try nativeHostedPNG(image, filename: "suggestions-filter-default.png", environment: "FST_SUGGESTIONS_RENDER_OUT")
    #expect(image.width > 0 && image.height > 0)
}

@MainActor
@Test func suggestionsFilterSheetRendersInstrumentDisabledAndPerInstrumentOverrides() throws {
    var settings = SuggestionFilterSettings.defaults()
    settings.setInstrumentEnabled(.bass, enabled: false)
    settings.setGlobalType(.nearFC, enabled: false, instruments: [.lead, .bass, .drums])
    settings.setPerInstrumentType(.starProgress, instrument: .lead, enabled: false, allInstruments: [.lead, .bass, .drums])
    #expect(settings.isActive())
    let host = filterSheetHost(applied: settings)
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 900))
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    let image = try nativeHostedImage(host)
    _ = try nativeHostedPNG(image, filename: "suggestions-filter-overrides.png", environment: "FST_SUGGESTIONS_RENDER_OUT")
    #expect(image.width > 0 && image.height > 0)
}

@MainActor
@Test func suggestionsFilterSheetRendersWithNoVisibleInstruments() throws {
    let host = filterSheetHost(applied: .defaults(), visible: [])
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 700))
    defer { window.orderOut(nil) }
    host.layoutSubtreeIfNeeded()
    let image = try nativeHostedImage(host)
    _ = try nativeHostedPNG(
        image, filename: "suggestions-filter-no-instruments.png", environment: "FST_SUGGESTIONS_RENDER_OUT"
    )
    #expect(image.width > 0 && image.height > 0)
}

// MARK: - SuggestionsScreen states
//
// Reuses the shared real loopback fixture server (`RivalsMockService`) so
// `session.catalog()`/`session.viewPlayer`/`rivalsAll` all resolve consistently.

@MainActor
private func suggestionsFixtureSession(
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
private func suggestionsScreenImage(
    session: FestivalSession, storage: UserDefaults, iterations: Int = 20
) async throws -> CGImage {
    let host = nativeHostedView(
        NavigationStack { SuggestionsScreen(session: session, visibleInstruments: Set(Instrument.allCases)) }
            .defaultAppStorage(storage)
            .preferredColorScheme(.dark),
        size: CGSize(width: 402, height: 1200)
    )
    let window = nativeHostedWindow(host, size: CGSize(width: 402, height: 1200))
    defer { window.orderOut(nil) }
    for _ in 0..<iterations {
        try await Task.sleep(for: .milliseconds(200))
        host.layoutSubtreeIfNeeded()
    }
    return try nativeHostedImage(host)
}

@MainActor
@Test func suggestionsScreenShowsNoProfileGuard() async throws {
    let (session, _, _) = try await suggestionsFixtureSession()
    let storage = UserDefaults(suiteName: "fst.tests.suggestions.anon.\(UUID().uuidString)")!
    let image = try await suggestionsScreenImage(session: session, storage: storage, iterations: 2)
    _ = try nativeHostedPNG(image, filename: "suggestions-no-profile.png", environment: "FST_SUGGESTIONS_RENDER_OUT")
    #expect(image.width > 0 && image.height > 0)
}

@MainActor
@Test func suggestionsScreenShowsSyncingState() async throws {
    let (session, storage, suite) = try await suggestionsFixtureSession(identity: "fixture-syncing")
    defer { if let suite { storage?.removePersistentDomain(forName: suite) } }
    let appStorage = UserDefaults(suiteName: "fst.tests.suggestions.syncing.\(UUID().uuidString)")!
    let image = try await suggestionsScreenImage(session: session, storage: appStorage)
    #expect(session.playerLoadState == .syncing)
    _ = try nativeHostedPNG(image, filename: "suggestions-syncing.png", environment: "FST_SUGGESTIONS_RENDER_OUT")
    #expect(image.width > 0 && image.height > 0)
}

/// Syncing is a paused state, not a no-results one: the page and the iPhone Duo
/// picks region keep their syncing title and offer Retry (empty-error-states R1, R8).
@MainActor
@Test func suggestionsSyncingStatesOfferRetry() async throws {
    let (session, storage, suite) = try await suggestionsFixtureSession(identity: "fixture-syncing")
    defer { if let suite { storage?.removePersistentDomain(forName: suite) } }
    let appStorage = UserDefaults(suiteName: "fst.tests.suggestions.syncing-retry.\(UUID().uuidString)")!
    let size = CGSize(width: 402, height: 900)
    let page = nativeHostedView(
        NavigationStack { SuggestionsScreen(session: session, visibleInstruments: Set(Instrument.allCases)) }
            .defaultAppStorage(appStorage)
            .preferredColorScheme(.dark),
        size: size
    )
    let pageWindow = nativeHostedWindow(page, size: size)
    defer { pageWindow.orderOut(nil) }
    let pageImage = try await nativeHostedSettle(page, untilText: ["Scores Syncing", "Retry"])
    assertRendersContent(page, image: pageImage, containing: ["still being published"])
    #expect(session.playerLoadState == .syncing)

    let pane = nativeHostedView(
        NavigationStack { SuggestionsCarouselPane(session: session, source: .all) }
            .defaultAppStorage(appStorage)
            .frame(width: size.width, height: 420)
            .preferredColorScheme(.dark),
        size: CGSize(width: size.width, height: 420)
    )
    let paneWindow = nativeHostedWindow(pane, size: CGSize(width: size.width, height: 420))
    defer { paneWindow.orderOut(nil) }
    try await nativeHostedSettle(pane, untilText: ["Scores Syncing", "Retry"])
    #expect(nativeHostedAccessibility(pane).identifiers.contains("fst.service-status.retry"))
}

@MainActor
@Test func suggestionsScreenShowsFailedStateForDeniedProfile() async throws {
    let (session, storage, suite) = try await suggestionsFixtureSession(identity: "fixture-denied")
    defer { if let suite { storage?.removePersistentDomain(forName: suite) } }
    let appStorage = UserDefaults(suiteName: "fst.tests.suggestions.denied.\(UUID().uuidString)")!
    let image = try await suggestionsScreenImage(session: session, storage: appStorage)
    guard case .failed = session.playerLoadState else {
        Issue.record("Expected a failed player load state for a denied profile")
        return
    }
    _ = try nativeHostedPNG(image, filename: "suggestions-failed.png", environment: "FST_SUGGESTIONS_RENDER_OUT")
    #expect(image.width > 0 && image.height > 0)
}

/// Counts the selected player's score reads and denies every one.
private actor DeniedProfileTransport: HTTPTransport {
    private(set) var profileReads = 0

    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/player/fixture-denied":
            profileReads += 1
            return HTTPResult(status: 403, data: Data(#"{"status":"player_profile_denied"}"#.utf8))
        default:
            throw FestivalAPIError.invalidResource
        }
    }
}

/// A denied profile settles on its failure. The page reloads when the player's scores change, so
/// a repeated failure reported as a change made it read the same denied profile without end.
@MainActor
@Test func suggestionsScreenStopsReadingADeniedProfile() async throws {
    let transport = DeniedProfileTransport()
    let client = try FestivalAPI(transport: transport)
    let player = try JSONDecoder().decode(SelectedPlayerIdentity.self, from: Data("""
    {"accountId":"fixture-denied","displayName":"Denied Player"}
    """.utf8))
    let session = FestivalSession(factory: { client }, debugSelectedPlayer: player)
    let storage = try #require(UserDefaults(suiteName: "fst.tests.suggestions.denied-reads.\(UUID().uuidString)"))
    _ = try await suggestionsScreenImage(session: session, storage: storage)
    guard case .failed = session.playerLoadState else {
        Issue.record("still \(session.playerLoadState)")
        return
    }
    let settled = await transport.profileReads
    #expect((1...4).contains(settled), "\(settled) reads")
    try await Task.sleep(for: .seconds(1))
    #expect(await transport.profileReads == settled, "the page keeps asking")
}

/// The fixture catalogue may or may not produce a populated mix for this account;
/// either reachable outcome (`fst.suggestions.list` or `.no-results`) is a valid,
/// fully-loaded render — this proves `ensureLoaded`/the generator path actually ran
/// to completion, matching `SuggestionsJourneyTests`'s own tolerant assertion.
@MainActor
@Test func suggestionsScreenSettlesToListOrEmptyAfterSelection() async throws {
    let (session, storage, suite) = try await suggestionsFixtureSession(identity: "fixture-player-1")
    defer { if let suite { storage?.removePersistentDomain(forName: suite) } }
    let appStorage = UserDefaults(suiteName: "fst.tests.suggestions.loaded.\(UUID().uuidString)")!
    let image = try await suggestionsScreenImage(session: session, storage: appStorage)
    #expect(session.playerLoadState == .available)
    _ = try nativeHostedPNG(image, filename: "suggestions-settled.png", environment: "FST_SUGGESTIONS_RENDER_OUT")
    #expect(image.width > 0 && image.height > 0)
}

// MARK: - Initial mix loading

/// Holds only Suggestions' optional rivals annotation while the first generator builds.
private actor HeldSuggestionsRivalsTransport: HTTPTransport {
    private var heldRivals: [CheckedContinuation<HTTPResult, Error>] = []
    private var waiting: (count: Int, continuation: CheckedContinuation<Void, Never>)?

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
                heldRivals.append(continuation)
                guard let waiting, heldRivals.count >= waiting.count else { return }
                waiting.continuation.resume()
                self.waiting = nil
            }
        default:
            throw FestivalAPIError.invalidResource
        }
    }

    /// Wait until `count` optional rivals requests are actually suspended.
    func waitForHeldRivals(_ count: Int = 1) async {
        if heldRivals.count >= count { return }
        await withCheckedContinuation { waiting = (count, $0) }
    }

    /// Complete every held annotation read as an ordinary no-rivals result.
    func releaseRivals() {
        heldRivals.forEach { $0.resume(returning: HTTPResult(status: 404, data: Data())) }
        heldRivals = []
    }
}

/// A menu remix during the first optional annotation read must not orphan the page: the repeated
/// load replaces the first one (the newest load wins), and one mix comes out of it.
@MainActor
@Test func remixDuringInitialRivalsReadStillSettlesOnOneMix() async throws {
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
    #expect(model.mixGeneration == buildingGeneration, "nothing to remix yet")
    let secondLoad = Task { await model.ensureLoaded(session: session) }
    await transport.waitForHeldRivals(2)

    await transport.releaseRivals()
    await firstLoad.value
    await secondLoad.value
    #expect(model.loadState == .loaded)
    #expect(!model.categories.isEmpty)

    let settledGeneration = model.mixGeneration
    model.startNewMix()
    #expect(model.mixGeneration == settledGeneration + 1)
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
