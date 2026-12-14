import Foundation
import Testing
@testable import FestivalCore
@testable import FestivalUI

/// Script publication seven then eight without touching a live service.
private actor PublicationTransitionTransport: HTTPTransport {
    private var publicationReads = 0
    private var songsReads: [Int] = []
    private var scoreQueries: [String] = []
    private let pinned: Bool
    private let advances: Bool
    private let holdFirstCatalogue: Bool
    private var held: CheckedContinuation<Void, Never>?
    private var pending: CheckedContinuation<Void, Never>?

    /// Control whether the fixture supplies bound headers and a new generation.
    ///
    /// - Parameters:
    ///   - pinned: Simulate a publication-bound service response.
    ///   - advances: Move publication seven to eight on the second status read.
    init(pinned: Bool = true, advances: Bool = true, holdFirstCatalogue: Bool = false) {
        self.pinned = pinned
        self.advances = advances
        self.holdFirstCatalogue = holdFirstCatalogue
    }

    /// Return a generation-tagged catalogue after each publication refresh.
    ///
    /// - Parameter request: Publication or public-catalogue fixture request.
    /// - Returns: One valid, pinned fixture response.
    /// - Throws: Invalid requests outside the scripted public endpoints.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            publicationReads += 1
            let id = publicationReads == 1 || !advances ? 7 : 8
            return HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":\(id),"publishedScrapeId":\(id),
             "readyForPinning":\(pinned),"pinningEnabled":\(pinned),"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            let id = publicationReads == 1 || !advances ? 7 : 8
            let requestedId = request.value(forHTTPHeaderField: "X-FST-Publication-Id")
            guard pinned ? requestedId == String(id) : requestedId == nil else {
                throw FestivalAPIError.invalidPublication
            }
            songsReads.append(id)
            if holdFirstCatalogue && songsReads.count == 1 {
                await withCheckedContinuation { continuation in
                    held = continuation
                    pending?.resume()
                    pending = nil
                }
            }
            return HTTPResult(
                status: 200, data: Data("""
                {"count":1,"songs":[{"songId":"fixture-\(id)",
                 "title":"Generation \(id)","artist":"Fixture",
                 "albumArt":"/__fixture__/art/pulse.png"}]}
                """.utf8),
                headers: pinned ? ["X-FST-Publication-Id": String(id)] : [:]
            )
        case "/api/shop":
            let id = publicationReads == 1 || !advances ? 7 : 8
            return HTTPResult(
                status: 200, data: Data(#"{"count":0,"songs":[]}"#.utf8),
                headers: pinned ? ["X-FST-Publication-Id": String(id)] : [:]
            )
        case "/api/leaderboard/fixture-8/Solo_Guitar":
            scoreQueries.append(request.url?.query ?? "")
            return HTTPResult(
                status: 200, data: Data("""
                {"songId":"fixture-8","instrument":"Solo_Guitar","count":0,
                 "totalEntries":0,"entries":[]}
                """.utf8),
                headers: ["X-FST-Publication-Id": "8"]
            )
        default:
            throw FestivalAPIError.invalidResource
        }
    }

    /// Return the generations actually requested for the visible catalogue.
    ///
    /// - Returns: Publication IDs pinned to each catalogue response.
    func pinnedCatalogues() -> [Int] { songsReads }

    /// Return the wire queries made after the Settings leeway is enabled.
    ///
    /// - Returns: Recorded solo chart query strings.
    func recordedScoreQueries() -> [String] { scoreQueries }

    func waitForCatalogue() async {
        if held == nil { await withCheckedContinuation { pending = $0 } }
    }

    func releaseCatalogue() {
        held?.resume()
        held = nil
    }
}

@MainActor
@Test func concurrentCatalogueConsumersShareTheReadButNotCancellation() async throws {
    let transport = PublicationTransitionTransport(advances: false, holdFirstCatalogue: true)
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    let departing = Task { try await session.catalog() }
    await transport.waitForCatalogue()
    // This task can run only after the second main-actor caller has joined and suspended.
    let release = Task { @MainActor in
        departing.cancel()
        await transport.releaseCatalogue()
    }
    let loaded = try await session.catalog()
    await release.value
    await #expect(throws: CancellationError.self) { try await departing.value }
    #expect(loaded.catalog.songs.first?.songId == "fixture-7")
    #expect(await transport.pinnedCatalogues() == [7])
    _ = try await session.catalog()
    #expect(await transport.pinnedCatalogues() == [7, 7], "A completed read is not a cache")
}

@MainActor
@Test func laterPublicationGetsItsOwnPendingCatalogue() async throws {
    let transport = PublicationTransitionTransport(holdFirstCatalogue: true)
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    _ = try await session.refreshPublication()
    let previous = Task { try await session.catalog() }
    await transport.waitForCatalogue()
    _ = try await session.refreshPublication()
    let current = try await session.catalog()
    await transport.releaseCatalogue()
    #expect(try await previous.value.observedPublicationId == 8)
    #expect(current.catalog.songs.first?.songId == "fixture-8")
    #expect(session.publicationId == 8)
}

/// Generate 105 unique catalog covers without downloading any image bytes.
actor ArtworkPoolTransport: HTTPTransport {
    private let catalogue: Data

    /// Build deterministic paths to prove the 100-cover process cap.
    init() {
        let songs = (0..<105).map { index in
            """
            {"songId":"fixture-\(index)","title":"Cover \(index)",
             "artist":"Fixture","albumArt":"covers/cover-\(index).png"}
            """
        }.joined(separator: ",")
        catalogue = Data("{\"count\":105,\"songs\":[\(songs)]}".utf8)
    }

    /// Serve a pinned generation and original synthetic catalogue.
    ///
    /// - Parameter request: Publication or Songs endpoint request.
    /// - Returns: Valid public fixture bytes and generation metadata.
    /// - Throws: Unknown paths outside the read-only fixture.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        switch request.url?.path {
        case "/api/publication":
            HTTPResult(status: 200, data: Data("""
            {"contractVersion":1,"publicationId":7,"publishedScrapeId":42,
             "readyForPinning":true,"pinningEnabled":true,"unreadySurfaces":[]}
            """.utf8))
        case "/api/songs":
            HTTPResult(
                status: 200, data: catalogue,
                headers: ["X-FST-Publication-Id": "7"]
            )
        default:
            throw FestivalAPIError.invalidResource
        }
    }
}

/// Measure and delay fixture artwork work without making a production request.
private actor DelayedArtworkTransport: HTTPTransport {
    private struct State {
        var requests = 0
        var active = 0
        var peak = 0
        var cancellations = 0
    }

    private let data: Data
    private let delay: Duration
    private var state = State()

    init(data: Data, delay: Duration = .milliseconds(25)) {
        self.data = data
        self.delay = delay
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        state.requests += 1
        state.active += 1
        state.peak = max(state.peak, state.active)
        do {
            try await Task.sleep(for: delay)
        } catch {
            state.active -= 1
            state.cancellations += 1
            throw error
        }
        state.active -= 1
        return HTTPResult(
            status: 200, data: data, headers: ["Content-Type": "image/png"]
        )
    }

    func snapshot() -> (requests: Int, active: Int, peak: Int, cancellations: Int) {
        (state.requests, state.active, state.peak, state.cancellations)
    }
}

private func allowedArtworkPolicy(
    activeScene: Bool = true, saveData: Bool = false
) -> ArtworkPlaybackPolicy {
    ArtworkPlaybackPolicy(
        activeScene: activeScene, visiblePage: true, reduceMotion: false,
        disableAnimation: false, reduceTransparency: false, saveData: saveData,
        lowPower: false, artCount: 1
    )
}

@MainActor
private func waitForArtwork(_ condition: @MainActor () async -> Bool) async {
    for _ in 0..<200 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

/// An explicit Settings refresh invalidates the old page and updates observation.
@MainActor
@Test func sessionPublishesRolloverAndNeverReturnsOldSongs() async throws {
    let transport = PublicationTransitionTransport()
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    let first = try await session.catalog()
    #expect(first.catalog.songs.first?.title == "Generation 7")
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    #expect(session.publicationId == 7)
    #expect(session.publicationRevision == 0)

    _ = try await session.refreshPublication()
    #expect(session.publicationId == 8)
    #expect(session.publicationRevision == 1)
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    let current = try await session.catalog()
    #expect(current.catalog.songs.first?.title == "Generation 8")
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    #expect(session.publicationRevision == 1)
    #expect(await transport.pinnedCatalogues() == [7, 8])

    let scores = try await session.leaderboard(
        songId: "fixture-8", instrument: .lead, page: 1, leeway: 1
    )
    #expect(scores.publicationId == 8)
    #expect(session.publicationRevision == 1)
    #expect(await transport.recordedScoreQueries() == ["top=25&offset=0&leeway=1.0"])
}

/// A headerless catalog has no response provenance, but still observes its bootstrap.
@MainActor
@Test(arguments: [false, true])
func sessionTracksHeaderlessPublicationWithoutInventingProvenance(advances: Bool) async throws {
    let transport = PublicationTransitionTransport(pinned: false, advances: advances)
    let session = FestivalSession(factory: { try FestivalAPI(transport: transport) })
    let initial = try await session.catalog()
    #expect(initial.publicationId == nil)
    #expect(initial.observedPublicationId == 7)
    #expect(session.publicationId == 7)
    #expect(session.publicationRevision == 0)

    let checked = try await session.refreshPublication()
    let expected = advances ? 8 : 7
    #expect(checked.publicationId == expected)
    #expect(session.publicationId == expected)
    #expect(session.publicationRevision == (advances ? 1 : 0))
    let next = try await session.catalog()
    #expect(next.publicationId == nil)
    #expect(next.observedPublicationId == expected)
    #expect(next.catalog.songs.first?.title == "Generation \(expected)")
    #expect(await transport.pinnedCatalogues() == [7, expected])
}

/// Decoded and raw art are process-scoped and reset on a verified rollover.
@MainActor
@Test func sessionReusesDecodedArtAndClearsItOnPublicationChange() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = ArtworkFixtureTransport(data: try Data(contentsOf: png))
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    _ = try await session.catalog()
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    #expect(session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 56) == nil)
    let first = try await session.preparedArtwork(
        raw: "/__fixture__/art/pulse.png", maxPixels: 56
    )
    let cached = try await session.preparedArtwork(
        raw: "/__fixture__/art/pulse.png", maxPixels: 56
    )
    #expect(first.image.width == 56)
    #expect(!first.fromMemory && cached.fromMemory)
    #expect(await transport.requestCount() == 1)
    // A rebuilt row reads the decoded cover synchronously, only at the decoded size.
    let hit = session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 56)
    #expect(hit?.width == 56)
    #expect(session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 132) == nil)
    #expect(session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 0) == nil)
    #expect(await transport.requestCount() == 1)

    _ = try await session.refreshPublication()
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    #expect(session.cachedArtwork(raw: "/__fixture__/art/pulse.png", maxPixels: 56) == nil)
    let current = try await session.preparedArtwork(
        raw: "/__fixture__/art/pulse.png", maxPixels: 56
    )
    #expect(!current.fromMemory)
    #expect(await transport.requestCount() == 2)
    await #expect(throws: FestivalAPIError.invalidArtwork) {
        try await session.preparedArtwork(
            raw: "/__fixture__/art/pulse.png", maxPixels: 2049
        )
    }
}

/// Prefetch fills the synchronous tile key and joins a tile's visible prepare.
@MainActor
@Test func sessionPrefetchFillsCacheAndCoalescesWithVisibleArtwork() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let data = try Data(contentsOf: png)
    let transport = DelayedArtworkTransport(data: data, delay: .milliseconds(80))
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    let raw = "/__fixture__/art/prefetched.png"
    let owner = UUID()
    let handle = try #require(session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: owner
    ))

    let visible = Task {
        try await session.preparedArtwork(raw: raw, maxPixels: 132)
    }
    try await Task.sleep(for: .milliseconds(5))
    session.cancelArtworkPrefetch(handle)
    let result = try await visible.value
    await waitForArtwork {
        session.cachedArtwork(raw: raw, maxPixels: 132) != nil
    }
    #expect((1...132).contains(result.image.width))
    #expect((1...132).contains(session.cachedArtwork(raw: raw, maxPixels: 132)?.width ?? 0))
    #expect(session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: owner
    ) == nil, "A decoded cover never creates another request")
    let counts = await transport.snapshot()
    #expect(counts.requests == 1, "The prefetch and visible tile share one load")
}

/// Cancelling an active prefetch releases its waiter without discarding finished bytes.
@MainActor
@Test func sessionArtworkPrefetchHonorsCancellation() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(
        data: try Data(contentsOf: png), delay: .milliseconds(80)
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    let raw = "/__fixture__/art/cancelled.png"
    let handle = try #require(session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: UUID()
    ))
    await waitForArtwork { await transport.snapshot().active == 1 }
    session.cancelArtworkPrefetch(handle)
    await waitForArtwork { await transport.snapshot().active == 0 }
    let counts = await transport.snapshot()
    #expect(counts.requests == 1)
    #expect(counts.cancellations == 0, "A useful in-flight request was allowed to finish")
    await waitForArtwork {
        session.cachedArtwork(raw: raw, maxPixels: 132) != nil
    }
    _ = try await session.preparedArtwork(raw: raw, maxPixels: 132)
    #expect(await transport.snapshot().requests == 1, "A later tile reused completed bytes")
    #expect(session.cachedArtwork(raw: raw, maxPixels: 132) != nil)
}

/// Cancelling queued speculation prevents that obsolete request from becoming active.
@MainActor
@Test func sessionArtworkPrefetchCancellationStopsQueuedWork() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(
        data: try Data(contentsOf: png), delay: .milliseconds(80)
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport),
        artworkPrefetchConcurrency: 1, artworkPrefetchQueueLimit: 4
    )
    let owner = UUID()
    let first = try #require(session.prefetchArtwork(
        raw: "/__fixture__/art/queued-first.png", maxPixels: 132,
        policy: allowedArtworkPolicy(), owner: owner
    ))
    let obsolete = try #require(session.prefetchArtwork(
        raw: "/__fixture__/art/queued-obsolete.png", maxPixels: 132,
        policy: allowedArtworkPolicy(), owner: owner
    ))
    let retained = try #require(session.prefetchArtwork(
        raw: "/__fixture__/art/queued-retained.png", maxPixels: 132,
        policy: allowedArtworkPolicy(), owner: owner
    ))
    _ = first
    _ = retained
    session.cancelArtworkPrefetch(obsolete)
    await waitForArtwork {
        session.cachedArtwork(
            raw: "/__fixture__/art/queued-retained.png", maxPixels: 132
        ) != nil
    }
    #expect(await transport.snapshot().requests == 2)
}

/// The session never runs prefetches above its configured worker bound.
@MainActor
@Test func sessionArtworkPrefetchHonorsConcurrencyCap() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(
        data: try Data(contentsOf: png), delay: .milliseconds(40)
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport),
        artworkPrefetchConcurrency: 2, artworkPrefetchQueueLimit: 8
    )
    let owner = UUID()
    let paths = (0..<6).map { "/__fixture__/art/cap-\($0).png" }
    for raw in paths {
        #expect(session.prefetchArtwork(
            raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: owner
        ) != nil)
    }
    await waitForArtwork {
        paths.allSatisfy { session.cachedArtwork(raw: $0, maxPixels: 132) != nil }
    }
    let counts = await transport.snapshot()
    #expect(counts.requests == paths.count)
    #expect(counts.peak <= 2, "Only \(counts.peak) artwork requests ran together")
}

/// A full queue keeps the nearest rows it already holds and refuses the farther ones.
@MainActor
@Test func sessionArtworkPrefetchQueueKeepsTheNearestItems() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(
        data: try Data(contentsOf: png), delay: .milliseconds(40)
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport),
        artworkPrefetchConcurrency: 1, artworkPrefetchQueueLimit: 2
    )
    let owner = UUID()
    let paths = (0..<6).map { "/__fixture__/art/queue-\($0).png" }
    let handles = paths.map { raw in
        session.prefetchArtwork(
            raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: owner
        )
    }
    #expect(handles.map { $0 != nil } == [true, true, true, false, false, false])
    await waitForArtwork {
        [paths[0], paths[1], paths[2]].allSatisfy {
            session.cachedArtwork(raw: $0, maxPixels: 132) != nil
        }
    }
    let counts = await transport.snapshot()
    #expect(counts.requests == 3)
    #expect(session.cachedArtwork(raw: paths[0], maxPixels: 132) != nil)
    #expect(session.cachedArtwork(raw: paths[1], maxPixels: 132) != nil)
    #expect(session.cachedArtwork(raw: paths[2], maxPixels: 132) != nil)
    #expect(session.cachedArtwork(raw: paths[5], maxPixels: 132) == nil)
}

/// Low Data Mode and an inactive scene both use the existing no-load policy.
@MainActor
@Test func sessionArtworkPrefetchHonorsSharedPolicy() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(data: try Data(contentsOf: png))
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    let owner = UUID()
    let blocked = [
        allowedArtworkPolicy(saveData: true),
        allowedArtworkPolicy(activeScene: false),
        ArtworkPlaybackPolicy(
            activeScene: true, visiblePage: false, reduceMotion: false,
            disableAnimation: false, reduceTransparency: false, saveData: false,
            lowPower: false, artCount: 1
        ),
    ]
    for (index, policy) in blocked.enumerated() {
        let raw = "/__fixture__/art/blocked-\(index).png"
        #expect(session.prefetchArtwork(
            raw: raw, maxPixels: 132, policy: policy, owner: owner
        ) == nil)
        #expect(session.cachedArtwork(raw: raw, maxPixels: 132) == nil)
    }
    #expect(await transport.snapshot().requests == 0)
}

/// A publication rollover cancels prefetch work and clears the matching decoded key.
@MainActor
@Test func sessionArtworkPrefetchClearsOnPublicationChange() async throws {
    let png = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = DelayedArtworkTransport(
        data: try Data(contentsOf: png), delay: .seconds(2)
    )
    let client = try FestivalAPI(
        baseURL: URL(string: "http://127.0.0.1:8765")!,
        transport: PublicationTransitionTransport()
    )
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    try await session.observe(publicationId: 7)
    let raw = "/__fixture__/art/publication.png"
    _ = session.prefetchArtwork(
        raw: raw, maxPixels: 132, policy: allowedArtworkPolicy(), owner: UUID()
    )
    await waitForArtwork { await transport.snapshot().active == 1 }
    try await session.observe(publicationId: 8)
    await waitForArtwork { await transport.snapshot().cancellations == 1 }
    #expect(session.cachedArtwork(raw: raw, maxPixels: 132) == nil)
}

/// The fixture-only publication check must refill art before reporting publication eight.
@MainActor
@Test func settingsPublicationCheckRestoresCurrentArtworkPaths() async throws {
    let transport = PublicationTransitionTransport()
    let client = try FestivalAPI(transport: transport)
    let session = FestivalSession(factory: { client })
    _ = try await session.catalog()
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    _ = await SettingsPublicationCheck.run(session: session)
    #expect(session.publicationId == 8)
    #expect(session.artworkPaths == ["/__fixture__/art/pulse.png"])
    #expect(await transport.pinnedCatalogues() == [7, 8])
}

/// A successful publication check cannot claim fresh or verified offline Songs.
@Test func settingsPublicationSummaryKeepsSongFreshnessAndProvenanceSeparate() throws {
    let catalog = SongsResponse(count: 0, currentSeason: nil, songs: [])
    func payload(publicationId: Int?, stale: Bool) -> CatalogPayload {
        CatalogPayload(
            catalog: catalog, publicationId: publicationId,
            observedPublicationId: 7, isStale: stale
        )
    }
    #expect(SettingsServiceSummary.message(for: payload(publicationId: 7, stale: false))
            == "Publication 7")
    #expect(SettingsServiceSummary.message(for: payload(publicationId: nil, stale: false))
            == "Publication 7; songs live (publication unverified)")
    #expect(SettingsServiceSummary.message(for: payload(publicationId: 7, stale: true))
            == "Publication 7; songs offline - showing verified cached data")
    #expect(SettingsServiceSummary.message(for: payload(publicationId: nil, stale: true))
            == "Publication 7; songs offline - last seen (publication unverified)")
}

/// A catalogue update only reshuffles when its art paths actually change.
@MainActor
@Test func carouselPoolCapsAtHundredAndPreservesUnchangedOrder() async throws {
    let client = try FestivalAPI(transport: ArtworkPoolTransport())
    let session = FestivalSession(factory: { client })
    _ = try await session.catalog()
    let first = session.artworkPaths
    #expect(first.count == 100)
    #expect(Set(first).count == 100)
    _ = try await session.catalog()
    #expect(session.artworkPaths == first)
}
