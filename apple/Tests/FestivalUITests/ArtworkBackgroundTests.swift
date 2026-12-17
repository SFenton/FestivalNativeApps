import AppKit
import ImageIO
import SwiftUI
import Testing
@testable import FestivalCore
@testable import FestivalUI

/// Decode the original fixture asset without contacting an artwork CDN.
///
/// - Returns: Immutable, synthetic artwork pixels.
/// - Throws: Missing or invalid fixture image.
private func fixtureCover() throws -> CGImage {
    let url = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
}

@Test func artworkFailuresAlwaysUseTheCalmPlaceholderSymbol() {
    #expect(ArtworkTile.failureSymbol == "music.note")
}

/// Return original PNG bytes or deliberate HTTP failures for named covers.
private actor ArtworkResponseTransport: HTTPTransport {
    let data: Data
    let failures: Set<String>
    let failFirstRequests: Int
    private var paths: [String] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    /// Supply fully synthetic outcomes without any remote image requests.
    ///
    /// - Parameters:
    ///   - data: Original fixture PNG bytes.
    ///   - failures: Fixture route paths that respond with HTTP 404.
    ///   - failFirstRequests: Fail this many distinct requests regardless of shuffle order.
    init(data: Data, failures: Set<String>, failFirstRequests: Int = 0) {
        self.data = data
        self.failures = failures
        self.failFirstRequests = failFirstRequests
    }

    /// Record a bounded artwork request and reply with valid bytes or 404.
    ///
    /// - Parameter request: Loopback or synthetic CDN-shaped fixture art URL.
    /// - Returns: Image response or deliberate missing-cover error.
    /// - Throws: Unexpected artwork paths outside the two fixture namespaces.
    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let path = request.url?.path,
              (path.hasPrefix("/__fixture__/art/")
               && request.url?.host == "127.0.0.1")
                || (path.hasPrefix("/covers/cover-")
                    && request.url?.host == "cdn2.unrealengine.com") else {
            throw FestivalAPIError.invalidResource
        }
        paths.append(path)
        let ready = waiters.filter { $0.count <= paths.count }
        waiters.removeAll { $0.count <= paths.count }
        ready.forEach { $0.continuation.resume() }
        if failures.contains(path) || paths.count <= failFirstRequests {
            return HTTPResult(status: 404, data: Data())
        }
        return HTTPResult(
            status: 200, data: data, headers: ["Content-Type": "image/png"]
        )
    }

    /// Return request order for the failed-B-to-valid-C assertion.
    ///
    /// - Returns: Original synthetic artwork paths requested.
    func requestedPaths() -> [String] { paths }

    /// Wait, without any wall-clock deadline, until `count` requests have arrived.
    ///
    /// - Parameter count: Number of requests to wait for.
    /// - Returns: Original synthetic artwork paths requested so far.
    @discardableResult
    func requests(atLeast count: Int) async -> [String] {
        if paths.count < count {
            await withCheckedContinuation { waiters.append((count, $0)) }
        }
        return paths
    }
}

/// Compare clock durations without relying on floating-point-duration equality.
///
/// - Parameters:
///   - actual: Measured duration.
///   - expected: Expected duration.
///   - tolerance: Maximum permitted difference.
/// - Returns: Whether the durations differ by no more than `tolerance`.
private func durationIsWithin(
    _ actual: Duration, of expected: Duration,
    tolerance: Duration = .milliseconds(1)
) -> Bool {
    actual >= expected - tolerance && actual <= expected + tolerance
}

/// Build the production playback policy used by animation engine tests.
///
/// - Parameters:
///   - visiblePage: Whether the artwork is uncovered and visible.
///   - artCount: Number of covers in the current pool.
/// - Returns: An enabled or covered artwork policy.
private func artworkPlaybackPolicy(
    visiblePage: Bool = true, artCount: Int = 3
) -> ArtworkPlaybackPolicy {
    ArtworkPlaybackPolicy(
        activeScene: true, visiblePage: visiblePage, reduceMotion: false,
        disableAnimation: false, reduceTransparency: false, saveData: false,
        lowPower: false, artCount: artCount
    )
}

/// Readable five-second instants must not grow to six after the fade finishes.
@Test func artworkDeadlinesIncludeFadeWithoutAddingItToTheDwell() {
    let clock = ContinuousClock()
    let start = clock.now
    let first = ArtworkTransitionSchedule.deadline(
        after: start, ready: start.advanced(by: .seconds(1))
    )
    let second = ArtworkTransitionSchedule.deadline(
        after: first, ready: first.advanced(by: .seconds(1))
    )
    let third = ArtworkTransitionSchedule.deadline(
        after: second, ready: second.advanced(by: .seconds(1))
    )
    #expect(first == start.advanced(by: .seconds(5)))
    #expect(second == start.advanced(by: .seconds(10)))
    #expect(third == start.advanced(by: .seconds(15)))
    let late = ArtworkTransitionSchedule.deadline(
        after: first, ready: first.advanced(by: .seconds(7))
    )
    #expect(late == first.advanced(by: .seconds(7)))
    #expect(ArtworkTransitionSchedule.fade == .seconds(1))
    #expect(ArtworkTransitionSchedule.motion == .seconds(6))
}

/// A resumed motion keeps its next crossfade aligned with the elapsed dwell.
@Test func resumeAnchorRealignsDeadlineWithResumedMotion() {
    let clock = ManualTestClock()
    let now = clock.now
    let anchor = ArtworkTransitionSchedule.resumeAnchor(
        now: now, resumedFraction: 0.8
    )
    #expect(durationIsWithin(
        anchor.duration(to: now), of: .milliseconds(4800)
    ))
    let deadline = ArtworkTransitionSchedule.deadline(after: anchor, ready: now)
    #expect(durationIsWithin(
        now.duration(to: deadline), of: .milliseconds(200)
    ))
    #expect(ArtworkTransitionSchedule.resumeAnchor(
        now: now, resumedFraction: -0.5
    ) == now)
    #expect(durationIsWithin(
        ArtworkTransitionSchedule.resumeAnchor(
            now: now, resumedFraction: 1.5
        ).duration(to: now),
        of: .seconds(6)
    ))
    #expect(ArtworkTransitionSchedule.deadline(
        after: ArtworkTransitionSchedule.resumeAnchor(
            now: now, resumedFraction: 0.9
        ),
        ready: now
    ) == now)
}

/// Resume reports the retained progress and preserves a moving layer's live fraction.
@Test func resumeMotionReportsResumedFraction() throws {
    let image = try fixtureCover()
    let started = Date(timeIntervalSince1970: 1_700_000_000)
    let preset = ArtworkMotionPreset.all[0]
    var state = ArtworkBackdropState()
    state.show(image, raw: "paused", now: started, fade: false)
    state.startMotion(preset, now: started)
    state.pauseMotion(now: started.addingTimeInterval(3))

    let resumedAt = started.addingTimeInterval(10)
    let resumed = state.resumeMotion(or: preset, now: resumedAt)
    #expect(abs(resumed - 0.5) < 0.000_001)
    #expect(state.layers[state.active].moving)
    #expect(abs(state.layers[state.active].fraction(at: resumedAt) - 0.5) < 0.000_001)
    #expect(abs(state.resumeMotion(
        or: preset, now: resumedAt.addingTimeInterval(1.5)
    ) - 0.75) < 0.000_001)

    var fresh = ArtworkBackdropState()
    fresh.show(image, raw: "fresh", now: started, fade: false)
    #expect(fresh.resumeMotion(or: preset, now: started) == 0)
    #expect(fresh.layers[fresh.active].moving)
}

/// A covered dwell keeps standby art, while a covered in-flight fade is settled.
@Test func pauseKeepsStagedStandbyButSettlesAnInFlightFade() throws {
    let image = try fixtureCover()
    let started = Date(timeIntervalSince1970: 1_700_000_000)
    let preset = ArtworkMotionPreset.all[0]

    var dwelling = ArtworkBackdropState()
    dwelling.show(image, raw: "first", now: started, fade: true)
    dwelling.stage(image, raw: "second", motion: preset)
    dwelling.pauseMotion(now: started.addingTimeInterval(0.5))
    #expect(dwelling.stagedStandby == "second")
    #expect(dwelling.layers[dwelling.active].fadeStart == nil)
    #expect(!dwelling.isCrossfading)

    var fading = ArtworkBackdropState()
    fading.show(image, raw: "first", now: started, fade: false)
    fading.stage(image, raw: "second", motion: preset)
    fading.crossfade(now: started.addingTimeInterval(5))
    #expect(fading.isCrossfading)
    fading.pauseMotion(now: started.addingTimeInterval(5.5))
    #expect(fading.currentRaw == "second")
    #expect(fading.layers[1 - fading.active].image == nil)
    #expect(fading.stagedStandby == nil)
    #expect(!fading.isCrossfading)
}

/// Resume starts the next fade from the retained motion fraction, not a new dwell.
@MainActor
@Test(.timeLimit(.minutes(10)))
func resumedCarouselCrossfadesOnScheduleWithoutFreezing() async throws {
    let clock = ManualTestClock()
    let image = try fixtureCover()
    let imageURL = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let paths = ["/__fixture__/art/a.png", "/__fixture__/art/b.png"]
    let transport = ArtworkResponseTransport(
        data: try Data(contentsOf: imageURL), failures: []
    )
    let session = FestivalSession(
        factory: { try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!) },
        artwork: ArtworkCache(transport: transport)
    )
    let pausedAt = Date(timeIntervalSince1970: 1_700_000_000)
    var state = ArtworkBackdropState()
    state.show(image, raw: paths[0], now: pausedAt, fade: false)
    state.startMotion(
        ArtworkMotionPreset.all[0], now: pausedAt.addingTimeInterval(-4.8)
    )
    state.pauseMotion(now: pausedAt)
    let engine = ArtworkCarouselEngine(session: session, state: state)

    let run = Task {
        await engine.play(
            paths, maxPixels: 64,
            policy: artworkPlaybackPolicy(artCount: paths.count), clock: clock
        )
    }
    let sleepers = await clock.sleepers(atLeast: 1)
    #expect(durationIsWithin(
        sleepers[0].offset, of: .milliseconds(200)
    ))
    run.cancel()
    await run.value
}

/// Coverage keeps a matching decoded standby for the next visible playback run.
@MainActor
@Test(.timeLimit(.minutes(10)))
func coveredPauseReusesStagedStandbyWithoutRefetch() async throws {
    let clock = ManualTestClock()
    let imageURL = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let paths = ["/__fixture__/art/a.png", "/__fixture__/art/b.png"]
    let transport = ArtworkResponseTransport(
        data: try Data(contentsOf: imageURL), failures: []
    )
    let session = FestivalSession(
        factory: { try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!) },
        artwork: ArtworkCache(transport: transport)
    )
    let engine = ArtworkCarouselEngine(session: session)

    let first = Task {
        await engine.play(
            paths, maxPixels: 64,
            policy: artworkPlaybackPolicy(artCount: paths.count), clock: clock
        )
    }
    await clock.sleepers(atLeast: 1)
    #expect(await transport.requests(atLeast: 2) == paths)
    first.cancel()
    await first.value

    await engine.play(
        paths, maxPixels: 64,
        policy: artworkPlaybackPolicy(visiblePage: false, artCount: paths.count),
        clock: clock
    )
    #expect(engine.state.stagedStandby == paths[1])

    let resumed = Task {
        await engine.play(
            paths, maxPixels: 64,
            policy: artworkPlaybackPolicy(artCount: paths.count), clock: clock
        )
    }
    let sleepers = await clock.sleepers(atLeast: 1)
    #expect(await transport.requestedPaths() == paths)
    #expect(engine.state.layers[1 - engine.state.active].raw == paths[1])
    #expect(sleepers[0].offset <= .seconds(5))
    resumed.cancel()
    await resumed.value
}

/// A changed decode edge invalidates the paused standby and decodes a replacement.
@MainActor
@Test(.timeLimit(.minutes(10)))
func changedMaxPixelsDoesNotReuseStandby() async throws {
    let clock = ManualTestClock()
    let imageURL = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let paths = ["/__fixture__/art/a.png", "/__fixture__/art/b.png"]
    let transport = ArtworkResponseTransport(
        data: try Data(contentsOf: imageURL), failures: []
    )
    let session = FestivalSession(
        factory: { try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!) },
        artwork: ArtworkCache(transport: transport)
    )
    let engine = ArtworkCarouselEngine(session: session)
    let policy = artworkPlaybackPolicy(artCount: paths.count)

    let first = Task {
        await engine.play(paths, maxPixels: 64, policy: policy, clock: clock)
    }
    await clock.sleepers(atLeast: 1)
    #expect(await transport.requests(atLeast: 2) == paths)
    first.cancel()
    await first.value
    await engine.play(
        paths, maxPixels: 64,
        policy: artworkPlaybackPolicy(visiblePage: false, artCount: paths.count),
        clock: clock
    )
    let oldStandby = try #require(
        engine.state.layers[1 - engine.state.active].image
    )

    let resized = Task {
        await engine.play(paths, maxPixels: 128, policy: policy, clock: clock)
    }
    await clock.sleepers(atLeast: 1)
    let newStandby = try #require(
        engine.state.layers[1 - engine.state.active].image
    )
    #expect(newStandby !== oldStandby)
    #expect(await transport.requestedPaths() == paths)
    resized.cancel()
    await resized.value
}

/// A cancelled fade releases its outgoing slot before the next standby is staged.
@MainActor
@Test(.timeLimit(.minutes(10)))
func cancelMidFadeSettlesBeforeStaging() async throws {
    let clock = ManualTestClock()
    let imageURL = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let paths = [
        "/__fixture__/art/a.png",
        "/__fixture__/art/b.png",
        "/__fixture__/art/c.png",
    ]
    let transport = ArtworkResponseTransport(
        data: try Data(contentsOf: imageURL), failures: []
    )
    let session = FestivalSession(
        factory: { try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!) },
        artwork: ArtworkCache(transport: transport)
    )
    let engine = ArtworkCarouselEngine(session: session)
    let policy = artworkPlaybackPolicy(artCount: paths.count)

    let first = Task {
        await engine.play(paths, maxPixels: 64, policy: policy, clock: clock)
    }
    await clock.sleepers(atLeast: 1)
    clock.advance(by: .seconds(5))
    await clock.sleepers(atLeast: 1)
    #expect(engine.state.isCrossfading)
    first.cancel()
    await first.value

    let resumed = Task {
        await engine.play(paths, maxPixels: 64, policy: policy, clock: clock)
    }
    #expect(await transport.requests(atLeast: 3) == paths)
    await clock.sleepers(atLeast: 1)
    #expect(engine.state.layers.filter { $0.image != nil }.count <= 2)
    #expect(!engine.state.layers[1 - engine.state.active].moving)
    #expect(!engine.state.isCrossfading)
    resumed.cancel()
    await resumed.value
}

/// The second cover's 404 must not prevent a valid third cover from staging.
@MainActor
@Test func badStandbyIsSkippedForValidFollowingArtwork() async throws {
    let url = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let paths = [
        "/__fixture__/art/a.png",
        "/__fixture__/art/b.png",
        "/__fixture__/art/c.png",
    ]
    let transport = ArtworkResponseTransport(
        data: try Data(contentsOf: url), failures: [paths[1]]
    )
    let client = try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!)
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    let background = ArtworkBackground(
        mode: .carousel, session: session, saveDataOverride: false
    )
    let prepared = try await background.preloadNext(
        after: 0, paths: paths, maxPixels: 64, excluding: []
    )
    #expect(prepared.next?.index == 2)
    #expect(prepared.rejected == [paths[1]])
    #expect(await transport.requestedPaths() == [
        paths[1], paths[2],
    ])
}

/// A broken CDN receives at most five attempts per publication pool.
@MainActor
@Test func allBadStandbysStopAfterBoundedAttempts() async throws {
    let url = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let paths = (0..<7).map { "/__fixture__/art/\($0).png" }
    let transport = ArtworkResponseTransport(
        data: try Data(contentsOf: url), failures: Set(paths[1...5])
    )
    let client = try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!)
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    let background = ArtworkBackground(
        mode: .carousel, session: session, saveDataOverride: false
    )
    let first = try await background.preloadNext(
        after: 0, paths: paths, maxPixels: 64, excluding: []
    )
    #expect(first.next == nil && first.rejected.count == 3)
    let second = try await background.preloadNext(
        after: 0, paths: paths, maxPixels: 64, excluding: first.rejected
    )
    #expect(second.next == nil && second.rejected.count == 2)
    let rejected = first.rejected.union(second.rejected)
    let third = try await background.preloadNext(
        after: 0, paths: paths, maxPixels: 64, excluding: rejected
    )
    #expect(third.next == nil && third.rejected.isEmpty)
    #expect((await transport.requestedPaths()).count == 5)
}

/// A 100-cover failure may retry after the dwell but never exhaust 100 URLs.
///
/// Paced by a `ManualTestClock`, like
/// `initialArtworkFailuresRetryAfterDwellAndStopAtPoolLimit` (see its doc comment).
@MainActor
@Test(.timeLimit(.minutes(10)))
func firstArtworkFailureCapsRequestsBeforeShowingBrandSurface() async throws {
    let clock = ManualTestClock()
    let url = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let failures = Set((0..<105).map { "/covers/cover-\($0).png" })
    let transport = ArtworkResponseTransport(
        data: try Data(contentsOf: url), failures: failures
    )
    let client = try FestivalAPI(transport: ArtworkPoolTransport())
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    _ = try await session.catalog()
    #expect(session.artworkPaths.count == 100)
    let renderer = ImageRenderer(content: ArtworkBackground(
        mode: .carousel, session: session, saveDataOverride: false, clock: clock
    ).environment(\.scenePhase, .active).frame(width: 320, height: 568))
    renderer.scale = 1
    _ = try #require(renderer.cgImage)

    // Three initial failures, then a sleep until one dwell after the first attempt.
    let dwell = ArtworkTransitionSchedule.dwell
    #expect(await clock.sleepers(atLeast: 1) == [.init(offset: dwell)])
    #expect((await transport.requestedPaths()).count == 3)

    // One more dwell spends the rest of the five-failure pool budget and stops.
    clock.advance(by: dwell)
    let paths = await transport.requests(atLeast: 5)
    #expect(paths.count == 5)
    #expect(Set(paths).count == paths.count)
}

/// Retry timing starts with the view's first attempt, before its first artwork GET.
///
/// Three failed covers cannot hide a valid fourth; five failed covers exhaust the pool.
///
/// The dwell runs on a `ManualTestClock` passed as `ArtworkBackground.init(clock:)`.
/// Real sleeps flaked here: hosted snapshot tests share the one main actor, and a busy
/// suite delayed a short dwell past any fixed wall-clock ceiling. The test now waits for
/// events (engine asleep, requests arrived) and checks pacing in clock time, so a slow
/// host only makes it take longer. `.timeLimit` is a hang guard, not a pacing bound.
@MainActor
@Test(.timeLimit(.minutes(10)), arguments: [3, 5])
func initialArtworkFailuresRetryAfterDwellAndStopAtPoolLimit(
    failedRequests: Int
) async throws {
    let clock = ManualTestClock()
    let dwell = ArtworkTransitionSchedule.dwell
    let url = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = ArtworkResponseTransport(
        data: try Data(contentsOf: url), failures: [],
        failFirstRequests: failedRequests
    )
    let client = try FestivalAPI(transport: ArtworkPoolTransport())
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    _ = try await session.catalog()
    let renderer = ImageRenderer(content: ArtworkBackground(
        mode: .carousel, session: session, saveDataOverride: false, clock: clock
    ).environment(\.scenePhase, .active).frame(width: 320, height: 568))
    renderer.scale = 1
    func snapshot() throws -> Data {
        let image = try #require(renderer.cgImage)
        return try #require(
            NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        )
    }
    let blank = try snapshot()

    // Three failed attempts, then the engine sleeps until exactly one dwell after the
    // view's first attempt; no fourth request can fire before the clock gets there.
    #expect(await clock.sleepers(atLeast: 1) == [.init(offset: dwell)])
    #expect((await transport.requestedPaths()).count == 3)
    #expect(try snapshot() == blank)

    clock.advance(by: dwell)
    if failedRequests == 3 {
        // The valid fourth cover shows, the fifth is staged as standby, and the
        // crossfade waits one more dwell from the retry.
        #expect(await clock.sleepers(atLeast: 1) == [.init(offset: dwell * 2)])
        let paths = await transport.requestedPaths()
        #expect(paths.count == 5)
        #expect(Set(paths).count == paths.count)
        // The first cover's one-second fade-in runs on real time; wait it out.
        var visible = try snapshot()
        while visible == blank {
            try await Task.sleep(for: .milliseconds(50))
            visible = try snapshot()
        }
    } else {
        // Two more failures spend the five-failure pool; the engine stops for good.
        let paths = await transport.requests(atLeast: 5)
        #expect(paths.count == 5)
        #expect(Set(paths).count == paths.count)
        #expect(try snapshot() == blank)
    }
}

/// The carousel engine returns, rather than sleeping again, once five covers fail.
@MainActor
@Test(.timeLimit(.minutes(10)))
func artworkEngineStopsAfterPoolFailureBudget() async throws {
    let clock = ManualTestClock()
    let url = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = ArtworkResponseTransport(
        data: try Data(contentsOf: url), failures: [], failFirstRequests: 100
    )
    let client = try FestivalAPI(transport: ArtworkPoolTransport())
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    _ = try await session.catalog()
    let engine = ArtworkCarouselEngine(session: session)
    let policy = ArtworkPlaybackPolicy(
        activeScene: true, visiblePage: true, reduceMotion: false,
        disableAnimation: false, reduceTransparency: false, saveData: false,
        lowPower: false, artCount: session.artworkPaths.count
    )
    let run = Task {
        await engine.play(session.artworkPaths, maxPixels: 64, policy: policy, clock: clock)
    }
    await clock.sleepers(atLeast: 1)
    clock.advance(by: ArtworkTransitionSchedule.dwell)
    await run.value
    #expect((await transport.requestedPaths()).count == 5)
    #expect(clock.pendingDeadlines.isEmpty)
    #expect(!engine.state.hasImage)
}

/// The original PWA uses ten bounded six-second zoom/pan presets.
@Test func artworkMotionPresetsStayWithinSourceGeometry() {
    #expect(ArtworkMotionPreset.all.count == 10)
    for preset in ArtworkMotionPreset.all {
        #expect((1...1.18).contains(preset.startScale))
        #expect((1...1.18).contains(preset.endScale))
        for offset in [
            preset.startX, preset.endX, preset.startY, preset.endY,
        ] {
            #expect((-18...18).contains(offset))
        }
    }
}

/// Crossfading never needs more than two decoded images or replaces an active slot.
@Test func backdropKeepsStableLayersAndReleasesHiddenArtwork() throws {
    let image = try fixtureCover()
    var state = ArtworkBackdropState()
    #expect(!state.hasImage)
    state.crossfade()
    #expect(state.active == 0 && !state.hasImage)
    state.show(image, raw: "first")
    #expect(state.currentRaw == "first")
    #expect(state.layers[0].visible)
    state.startMotion(ArtworkMotionPreset.all[0])
    #expect(state.layers[0].moving)
    state.startMotion(ArtworkMotionPreset.all[2])
    #expect(state.layers[0].motion == ArtworkMotionPreset.all[0])
    state.stage(image, raw: "second", motion: ArtworkMotionPreset.all[2])
    #expect(state.layers.filter { $0.image != nil }.count == 2)
    #expect(!state.layers[1].visible)
    state.crossfade()
    #expect(state.active == 1 && state.currentRaw == "second")
    #expect(!state.layers[0].visible && state.layers[1].moving)
    state.releaseHidden()
    #expect(state.layers[0].image == nil)
    #expect(state.layers[1].image != nil)
    state.stage(image, raw: "third", motion: ArtworkMotionPreset.all[1])
    state.pauseMotion()
    #expect(!state.layers[1].moving)
    #expect(state.stagedStandby == "third")
    state.clear()
    #expect(!state.hasImage && state.layers.allSatisfy { $0.image == nil })
}

/// A motion resumed at its endpoint keeps the exact preset and settled transform.
@Test func resumeMotionAtEndpointDoesNotTeleportToANewPreset() throws {
    let image = try fixtureCover()
    let original = ArtworkMotionPreset.all[3]
    let fallback = ArtworkMotionPreset.all[8]
    let start = Date(timeIntervalSinceReferenceDate: 1_000)
    var state = ArtworkBackdropState()
    state.show(image, raw: "first", fade: false)
    state.startMotion(original, now: start)
    state.pauseMotion(now: start.addingTimeInterval(6))
    state.resumeMotion(or: fallback, now: start.addingTimeInterval(10))

    #expect(state.layers[state.active].motion == original)
    #expect(state.layers[state.active].motionFraction == 1)
    #expect(!state.layers[state.active].moving)
    #expect(state.layers[state.active].fadeStart == nil)
}

/// Foreground deactivation freezes reveals; normal motion pausing does not.
@Test func revealAndMotionPauseOnDifferentLifecycleBoundaries() throws {
    let image = try fixtureCover()
    let start = Date(timeIntervalSinceReferenceDate: 2_000)
    var state = ArtworkBackdropState()
    state.show(
        image, raw: "first", now: start, fade: true, fadeStyle: .dissolve
    )
    state.startMotion(ArtworkMotionPreset.all[0], now: start)
    state.pauseMotion(now: start.addingTimeInterval(0.1))
    #expect(state.layers[state.active].fadeStart == start)
    #expect(!state.layers[state.active].moving)

    state.pauseForDeactivation(now: start.addingTimeInterval(0.15))
    let held = state.layers[state.active]
    #expect(held.fadeStart == nil)
    #expect(held.fadeOpacity(at: start.addingTimeInterval(1)) > 0.6)
    state.resumeFades(now: start.addingTimeInterval(2))
    #expect(state.layers[state.active].fadeStart != nil)
}

/// Both reveal styles cut immediately for deterministic background snapshots.
@Test func stillBackgroundUsesImmediateArtworkCuts() throws {
    #expect(ArtworkFadeStyle.carousel.duration(stillBackground: true) == 0)
    #expect(ArtworkFadeStyle.dissolve.duration(stillBackground: true) == 0)
    let overlay = SongOverlay(raw: "fixture", image: try fixtureCover(), start: .distantPast)
    #expect(overlay.opacity(at: .distantPast, stillBackground: true) == 1)
}

/// Data Saver must remove both the cover and dim layer rather than downloading.
@MainActor
@Test func artworkBackdropDimsRealPixelsButDataSavingUsesTheBaseSurface() throws {
    let image = try fixtureCover()
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    func snapshot(preview: CGImage?, constrained: Bool) throws -> Data {
        let renderer = ImageRenderer(content: ArtworkBackground(
            mode: .song("/__fixture__/art/pulse.png"), session: session,
            previewImage: preview, saveDataOverride: constrained
        ).frame(width: 320, height: 568))
        renderer.scale = 1
        let rendered = try #require(renderer.cgImage)
        return try #require(
            NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])
        )
    }
    let shown = try snapshot(preview: image, constrained: false)
    let saved = try snapshot(preview: image, constrained: true)
    let noArt = try snapshot(preview: nil, constrained: true)
    #expect(shown != saved)
    #expect(saved == noArt)

    let blankRenderer = ImageRenderer(content: ArtworkBackground(
        mode: .song(nil), session: session, saveDataOverride: false
    ).frame(width: 320, height: 568))
    blankRenderer.scale = 1
    let blankImage = try #require(blankRenderer.cgImage)
    let blank = try #require(
        NSBitmapImageRep(cgImage: blankImage).representation(using: .png, properties: [:])
    )
    #expect(blank == saved)
}

/// In-app contrast and transparency toggles must alter composited artwork.
@MainActor
@Test func artworkOverridesAlterHostedPagePixels() throws {
    let suiteName = "fst.artwork-visual.\(UUID().uuidString)"
    let preferences = try #require(UserDefaults(suiteName: suiteName))
    defer { preferences.removePersistentDomain(forName: suiteName) }
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let image = try fixtureCover()
    func snapshot(preview: CGImage?) throws -> Data {
        let content = ArtworkBackground(
            mode: .song("/__fixture__/art/pulse.png"), session: session,
            previewImage: preview, saveDataOverride: false
        )
        let renderer = ImageRenderer(content: content.defaultAppStorage(preferences)
            .frame(width: 320, height: 568))
        renderer.scale = 1
        let rendered = try #require(renderer.cgImage)
        return try #require(
            NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])
        )
    }
    let normal = try snapshot(preview: image)
    preferences.set(true, forKey: "fst.accessibility.moreContrast")
    let contrasted = try snapshot(preview: image)
    #expect(normal != contrasted)

    preferences.set(true, forKey: "fst.accessibility.lessTransparency")
    let opaque = try snapshot(preview: image)
    let blank = try snapshot(preview: nil)
    #expect(contrasted != opaque)
    #expect(opaque == blank)
}

/// The 100-cover catalogue feeds the same original art compositor as Detail.
@MainActor
@Test func carouselBackdropRendersCatalogArtWithoutPrefetchingOtherCovers() async throws {
    let client = try FestivalAPI(transport: ArtworkPoolTransport())
    let session = FestivalSession(factory: { client })
    _ = try await session.catalog()
    let image = try fixtureCover()
    func snapshot(constrained: Bool) throws -> Data {
        let renderer = ImageRenderer(content: ArtworkBackground(
            mode: .carousel, session: session, previewImage: image,
            saveDataOverride: constrained
        ).frame(width: 320, height: 568))
        renderer.scale = 1
        let rendered = try #require(renderer.cgImage)
        return try #require(
            NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])
        )
    }
    let art = try snapshot(constrained: false)
    let saved = try snapshot(constrained: true)
    #expect(art != saved)
    #expect(session.artworkPaths.count == 100)
}

/// A hosted macOS static backdrop should load, decode and visibly dim fixture art.
@MainActor
@Test func liveStaticBackdropChangesRealRenderedPixels() async throws {
    let url = try #require(Bundle.module.url(forResource: "pulse", withExtension: "png"))
    let transport = ArtworkFixtureTransport(data: try Data(contentsOf: url))
    let client = try FestivalAPI(baseURL: URL(string: "http://127.0.0.1:8765")!)
    let session = FestivalSession(
        factory: { client }, artwork: ArtworkCache(transport: transport)
    )
    let renderer = ImageRenderer(content: ArtworkBackground(
        mode: .song("/__fixture__/art/pulse.png"), session: session,
        saveDataOverride: false
    ).environment(\.scenePhase, .active).frame(width: 320, height: 568))
    renderer.scale = 1
    func snapshot() throws -> Data {
        let image = try #require(renderer.cgImage)
        return try #require(
            NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        )
    }
    let initial = try snapshot()
    var updated = initial
    for _ in 0..<20 where updated == initial {
        try await Task.sleep(for: .milliseconds(50))
        updated = try snapshot()
    }
    #expect(updated != initial)
    #expect(await transport.requestCount() == 1)
}

/// Global-queue Low Power notifications must not break the live hosted view.
@MainActor
@Test func backdropReceivesBackgroundPowerNotificationOnTheMainQueue() async throws {
    let image = try fixtureCover()
    let session = FestivalSession(factory: { throw FestivalAPIError.invalidResource })
    let renderer = ImageRenderer(content: ArtworkBackground(
        mode: .song("/__fixture__/art/pulse.png"), session: session,
        previewImage: image, saveDataOverride: false
    ).environment(\.scenePhase, .active).frame(width: 320, height: 568))
    renderer.scale = 1
    _ = try #require(renderer.cgImage)
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            NotificationCenter.default.post(
                name: .NSProcessInfoPowerStateDidChange, object: nil
            )
            continuation.resume()
        }
    }
    try await Task.sleep(for: .milliseconds(50))
    let after = try #require(renderer.cgImage)
    #expect(after.width == 320 && after.height == 568)
}

/// The song cover's Canvas draws like `scaledToFill`: a square cover on a portrait iPad
/// window is screen-height square and centred (the {-188, 0, 1210, 1210} frame the old
/// `Image` view reported; Lane A11Y4).
@Test func coverAspectFillCoversAndCentres() {
    let rect = CoverLayerView.aspectFill(CGSize(width: 1024, height: 1024), in: CGSize(width: 834, height: 1210))
    #expect(rect == CGRect(x: -188, y: 0, width: 1210, height: 1210))
    let wide = CoverLayerView.aspectFill(CGSize(width: 200, height: 100), in: CGSize(width: 100, height: 100))
    #expect(wide == CGRect(x: -50, y: 0, width: 200, height: 100))
    #expect(CoverLayerView.aspectFill(.zero, in: CGSize(width: 10, height: 20)) == CGRect(x: 0, y: 0, width: 10, height: 20))
}
