#if os(macOS)
import AppKit
import Foundation
import QuartzCore
import Testing
import FestivalAppSupport
import FestivalCore
@testable import FestivalUI

// MARK: - Fixtures

/// Bounded loopback artwork requests; failures are counted independently of dwell time.
actor AKArtworkEquivalenceTransport: HTTPTransport {
    private let data: Data
    private let failed: Int
    private var paths: [String] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    init(data: Data, failed: Int = 0) {
        self.data = data
        self.failed = failed
    }

    func send(_ request: URLRequest) async throws -> HTTPResult {
        guard let url = request.url, url.host == "127.0.0.1",
              url.path.hasPrefix("/__fixture__/art/") else {
            throw FestivalAPIError.invalidResource
        }
        paths.append(url.path)
        let ready = waiters.filter { paths.count >= $0.count }
        waiters.removeAll { paths.count >= $0.count }
        ready.forEach { $0.continuation.resume() }
        if paths.count <= failed { return HTTPResult(status: 404, data: Data()) }
        return HTTPResult(status: 200, data: data, headers: ["Content-Type": "image/png"])
    }

    func requested() -> [String] { paths }

    func requests(atLeast count: Int) async {
        if paths.count >= count { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }
}

/// An original synthetic cover with separately coloured centre and edge bands.
@MainActor
private func akArtworkEquivalenceImage(portrait: Bool = false) throws -> CGImage {
    let width = portrait ? 100 : 200
    let height = portrait ? 200 : 100
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
    context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    context.fill(portrait ? CGRect(x: 0, y: 50, width: 100, height: 100)
        : CGRect(x: 50, y: 0, width: 100, height: 100))
    return try #require(context.makeImage())
}

/// Build an isolated, explicitly loopback-only session and transport.
@MainActor
func akArtworkEquivalenceSession(
    failed: Int = 0, image: CGImage? = nil
) throws -> (FestivalSession, AKArtworkEquivalenceTransport) {
    let source = try image ?? akArtworkEquivalenceImage()
    let png = try #require(NSBitmapImageRep(cgImage: source)
        .representation(using: .png, properties: [:]))
    let transport = AKArtworkEquivalenceTransport(data: png, failed: failed)
    let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:8765")),
                                 transport: transport)
    let artwork = ArtworkCache(transport: transport, networkGate: .open())
    return (FestivalSession(factory: { client }, artwork: artwork), transport)
}

/// Seed only the process cache, so an offscreen native host can consume local art.
@MainActor
func akArtworkEquivalenceSeed(_ session: FestivalSession, raw: String) async throws {
    let client = try session.client()
    let url = try #require(try client.artworkURL(raw))
    _ = try await session.artwork.load(url, raw: raw, allowNetwork: true)
}

/// Mount the real backdrop in a retained offscreen native window.
@MainActor
func akArtworkEquivalenceHost(
    _ session: FestivalSession, size: CGSize = CGSize(width: 100, height: 100),
    defaults: UserDefaults = .standard, clock: any Clock<Duration> = ContinuousClock(),
    activeFixture: Bool = false
) -> (AKBackgroundHost, NSWindow) {
    let controller = NSViewController()
    controller.view = NSView()
    let host = AKBackgroundHost(session: session, defaults: defaults, clock: clock) { view in
        if activeFixture {
            let gate = session.artwork.networkGate
            return .init(active: true, pathKnown: gate.snapshot.pathKnown,
                         pathSatisfied: gate.snapshot.pathSatisfied, constrained: gate.snapshot.isConstrained,
                         reduceMotion: false, lowPower: false, mayFetch: gate.allowsOnDemand)
        }
        return AKBackgroundHost.Playback.current(for: view)
    }
    AKLayout.pin(host, in: controller.view)
    let window = akJourneyWindow(controller, size: size)
    return (host, window)
}

/// The actual song cover or carousel slot, excluding container backing stores.
@MainActor
func akMountedArtwork(_ layer: CALayer) -> CALayer? {
    if layer.contentsGravity == .resizeAspectFill && layer.contents != nil { return layer }
    return layer.sublayers?.lazy.compactMap(akMountedArtwork).first
}

/// Sample fractional positions on the actual layer, even when AppKit enlarges a small window.
@MainActor
private func akArtworkEquivalencePixel(_ layer: CALayer, x: Int = 50, y: Int = 50) throws -> [UInt8] {
    let context = try #require(CGContext(
        data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    try #require(layer.bounds.width > 0 && layer.bounds.height > 0)
    context.scaleBy(x: 100 / layer.bounds.width, y: 100 / layer.bounds.height)
    layer.render(in: context)
    let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    let offset = (y * 100 + x) * 4
    return withExtendedLifetime(context) { (0..<4).map { pixels[offset + $0] } }
}

/// Real native suggestion data with a cached cover and ordered metadata.
@MainActor
private func akArtworkEquivalenceSuggestion(
    _ session: FestivalSession, cached: Bool
) throws -> (AKSuggestionsController, AKRivalsItem) {
    let title = "Fixture Pulse and the Unusually Long Suggestion Title"
    let song = try JSONDecoder().decode(Song.self, from: Data("""
    {"songId":"fixture-pulse","title":"\(title)","artist":"Fixture Artist","year":2024,
     "albumArt":"/__fixture__/art/pulse.png"}
    """.utf8))
    let item = AKRivalsItem("fst.suggestions.row.fixture-pulse|Solo_Guitar",
                            title: song.title, subtitle: "Fixture Artist · 2024", detail: "4 stars · Lead",
                            symbol: "music.note", action: {}, song: cached ? song : nil)
    let page = AKSuggestionsController(context: AKContext(
        model: MacAppModel(session: session, storage: nil), navigator: nil, section: .suggestions
    ))
    return (page, item)
}

// MARK: - Native backdrop

/// The native backdrop owns a stable fallback; its shared engine retries on the dwell and paints.
@MainActor
@Test(.timeLimit(.minutes(10)), arguments: [3, 5, 100])
func akArtworkEquivalenceRetryDwellAndFallback(failed: Int) async throws {
    let (session, transport) = try akArtworkEquivalenceSession(failed: failed)
    let paths = (0..<105).map { "/__fixture__/art/\($0).png" }
    session.reconcileArtworkPaths(paths)
    #expect(session.artworkPaths.count == 100)
    let clock = ManualTestClock()
    let dwell = ArtworkTransitionSchedule.dwell
    let suite = "fst.tests.backdrop-retry.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let (host, window) = akArtworkEquivalenceHost(session, defaults: defaults, clock: clock, activeFixture: true)
    defer { window.close() }
    let root = try #require(host.layer)
    let blank = try akArtworkEquivalencePixel(root)
    #expect(akMountedArtwork(root) == nil)
    #expect(blank[0...2].allSatisfy { $0 == 0 })
    #expect(!host.isAccessibilityElement())
    #expect(!window.isVisible && !window.occlusionState.contains(.visible))
    session.backgroundCoordinator.appear(UUID(), mode: .carousel, visible: true)
    let engine = session.backgroundCoordinator.carousel
    let pool = session.artworkPaths
    await clock.sleepers(atLeast: 1)
    #expect(await transport.requested().count == 3)
    #expect(!engine.state.hasImage)
    #expect(akMountedArtwork(root) == nil)
    #expect(try akArtworkEquivalencePixel(root) == blank)
    #expect(clock.pendingDeadlines == [clock.now.advanced(by: dwell)])
    clock.advance(by: dwell - .milliseconds(1))
    #expect(await transport.requested().count == 3)
    #expect(akMountedArtwork(root) == nil)
    #expect(try akArtworkEquivalencePixel(root) == blank)
    #expect(clock.pendingDeadlines == [clock.now.advanced(by: .milliseconds(1))])
    clock.advance(by: .milliseconds(1))
    if failed == 3 {
        await clock.sleepers(atLeast: 1)
        #expect(engine.state.hasImage)
        #expect(await transport.requested().count == 5)
        #expect(engine.state.stagedStandby != nil)
    } else {
        await transport.requests(atLeast: 5)
        await Task.yield()
        #expect(!engine.state.hasImage)
        #expect(await transport.requested().count == 5)
        #expect(clock.pendingDeadlines.isEmpty)
    }
    let requested = await transport.requested()
    #expect(Set(requested).count == requested.count)
    #expect(requested.allSatisfy { pool.contains($0) })

    if failed == 3 {
        try await akJourneyAwait {
            guard akMountedArtwork(root) != nil,
                  let pixel = try? akArtworkEquivalencePixel(root) else { return false }
            return pixel[1] > 0 && pixel[1] < 100
        }
        let artwork = try #require(akMountedArtwork(root))
        #expect(artwork.contentsGravity == .resizeAspectFill)
        let pixel = try akArtworkEquivalencePixel(root)
        #expect(pixel != blank)
        #expect(pixel[1] > 0 && pixel[1] < 100)
        #expect(pixel[0] < 10 && pixel[2] < 10, "Rendered retry: \(pixel)")
    } else {
        #expect(akMountedArtwork(root) == nil)
        #expect(try akArtworkEquivalencePixel(root) == blank)
        clock.advance(by: dwell)
        await Task.yield()
        #expect(await transport.requested().count == 5)
    }
    #expect(!host.isAccessibilityElement())
}

/// A native catalogue cover reuses decoded pixels; a mounted static cover starts its own cold request.
@MainActor
@Test(arguments: [false, true])
func akArtworkEquivalenceNativeCatalogueAndStaticArt(carousel: Bool) async throws {
    let (session, transport) = try akArtworkEquivalenceSession()
    let paths = (0..<100).map { "/__fixture__/art/\($0).png" }
    session.reconcileArtworkPaths(paths)
    let raw = try #require(carousel ? session.artworkPaths.first : paths.first)
    let suite = "fst.tests.backdrop-catalogue.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let (host, window) = akArtworkEquivalenceHost(session, defaults: defaults, activeFixture: !carousel)
    defer { window.close() }
    let root = try #require(host.layer)
    #expect(akMountedArtwork(root) == nil)
    let initial = try akArtworkEquivalencePixel(root)
    #expect(initial[0...2].allSatisfy { $0 == 0 })
    #expect(!window.isVisible && !window.occlusionState.contains(.visible))
    let edge = ArtworkBackdropCanvas.maxPixels(for: host.bounds.size, displayScale: window.backingScaleFactor)
    #expect(session.cachedArtwork(raw: raw, maxPixels: edge) == nil)
    #expect(await transport.requested().isEmpty)
    if carousel {
        try await akArtworkEquivalenceSeed(session, raw: raw)
        #expect(await transport.requested() == [raw])
        _ = try await session.preparedArtwork(raw: raw, maxPixels: edge, allowNetwork: false)
        #expect(session.cachedArtwork(raw: raw, maxPixels: edge) != nil)
    }
    let token = UUID()
    session.backgroundCoordinator.appear(token, mode: carousel ? .carousel : .song(raw), visible: true)
    if !carousel {
        #expect(akMountedArtwork(root) == nil)
        #expect(try akArtworkEquivalencePixel(root) == initial)
        #expect(session.backgroundCoordinator.resolvedMode == .song(raw))
    }
    try await akJourneyAwait {
        host.layoutSubtreeIfNeeded()
        guard akMountedArtwork(root) != nil,
              let pixel = try? akArtworkEquivalencePixel(root) else { return false }
        return pixel[1] > 0 && pixel[1] < 100
    }
    #expect(await transport.requested() == [raw])
    let artwork = try #require(akMountedArtwork(root))
    let decoded = try #require(session.cachedArtwork(raw: raw, maxPixels: edge))
    #expect(decoded.width == min(200, edge))
    #expect(artwork.contentsGravity == .resizeAspectFill)
    #expect(host.subviews.first?.alphaValue ?? 1 < 1)
    let pixel = try akArtworkEquivalencePixel(root)
    #expect(pixel != initial)
    #expect(pixel[1] > 0 && pixel[1] < 100)
    #expect(pixel[0] < 10 && pixel[2] < 10, "Rendered centre: \(pixel)")
    #expect(!host.isAccessibilityElement())
    if carousel {
        #expect(session.artworkPaths.count == 100)
        #expect(await transport.requested() == [raw])
        let canvas = try #require(host.subviews.first)
        let slot = try #require(canvas.subviews.compactMap { $0 as? CarouselSlotView }.first)
        #expect(slot.frame == host.bounds && slot.hitTest(.zero) == nil)
        #expect(!slot.isAccessibilityElement() && !host.isAccessibilityElement())
        host.setVisible(false)
        #expect(artwork.animationKeys()?.isEmpty ?? true)
        host.setVisible(true)
        session.backgroundCoordinator.update(token, mode: .song(raw), visible: true)
        try await akJourneyAwait { session.backgroundCoordinator.overlay?.raw == raw }
        try await akJourneyAwait { !session.backgroundCoordinator.carouselVisible && slot.superview == nil }
        session.backgroundCoordinator.update(token, mode: .carousel, visible: true)
        try await akJourneyAwait { canvas.subviews.contains { $0 is CarouselSlotView } }
        #expect(await transport.requested() == [raw])
    } else {
        #expect(await transport.requested() == [raw])
    }
}

/// The retained policy permits existing local art in Low Data Mode and resolves contrast/opacity.
@MainActor
@Test func akArtworkEquivalenceNativeDimmingAndConstrainedPolicy() async throws {
    #expect(BackdropPresentation.dimming(appMoreContrast: false, systemIncreased: false) == 0.7)
    #expect(BackdropPresentation.dimming(appMoreContrast: true, systemIncreased: false) == 0.82)
    #expect(BackdropPresentation.dimming(appMoreContrast: false, systemIncreased: true) == 0.82)
    #expect(!BackdropPresentation.showsArt(appLessTransparency: false, systemReduceTransparency: false,
                                          constrained: true, hasLocalArt: false))
    #expect(BackdropPresentation.showsArt(appLessTransparency: false, systemReduceTransparency: false,
                                         constrained: true, hasLocalArt: true))
    #expect(!BackdropPresentation.showsArt(appLessTransparency: true, systemReduceTransparency: false,
                                          constrained: false, hasLocalArt: true))
    #expect(!BackdropPresentation.showsArt(appLessTransparency: false, systemReduceTransparency: true,
                                          constrained: false, hasLocalArt: true))
    let policy = ArtworkPlaybackPolicy.resolve(
        sceneActive: true, visible: true, pathKnown: true, pathSatisfied: true,
        reduceMotion: false, disableAnimation: false, reduceTransparency: false,
        saveData: true, lowPower: false, artCount: 2
    )
    #expect(policy.mayDisplay && !policy.mayFetchNetwork)
    let (session, _) = try akArtworkEquivalenceSession()
    let raw = "/__fixture__/art/contrast.png"
    try await akArtworkEquivalenceSeed(session, raw: raw)
    session.backgroundCoordinator.appear(UUID(), mode: .song(raw), visible: true)
    let suite = "fst.tests.backdrop.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let (host, window) = akArtworkEquivalenceHost(session, defaults: defaults)
    defer { window.close() }
    let root = try #require(host.layer)
    let art = try #require(host.subviews.first)
    let expected = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.18 : 0.3
    #expect(abs(art.alphaValue - expected) < 0.001)
    try await akJourneyAwait { akMountedArtwork(root) != nil }
    let normal = try akArtworkEquivalencePixel(root)
    defaults.set(true, forKey: "fst.accessibility.moreContrast")
    try await akJourneyAwait { abs(art.alphaValue - 0.18) < 0.001 }
    let increased = try akArtworkEquivalencePixel(root)
    #expect(increased[1] > 0 && increased[1] <= normal[1])
    if !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast { #expect(increased[1] < normal[1]) }
    defaults.set(true, forKey: "fst.accessibility.lessTransparency")
    try await akJourneyAwait { art.isHidden && akMountedArtwork(root) == nil }
    #expect(try akArtworkEquivalencePixel(root)[0...2].allSatisfy { $0 == 0 })
    defaults.set(false, forKey: "fst.accessibility.lessTransparency")
    try await akJourneyAwait { !art.isHidden && akMountedArtwork(root) != nil }
    #expect(try akArtworkEquivalencePixel(root) == increased)
}

/// A global-queue power notification leaves the native backdrop mounted and readable.
@MainActor
@Test func akArtworkEquivalencePowerNotificationKeepsNativeBackdrop() async throws {
    let (session, _) = try akArtworkEquivalenceSession()
    let raw = "/__fixture__/art/power.png"
    try await akArtworkEquivalenceSeed(session, raw: raw)
    _ = try await session.preparedArtwork(raw: raw, maxPixels: 200, allowNetwork: false)
    session.backgroundCoordinator.appear(UUID(), mode: .song(raw), visible: true)
    let (host, window) = akArtworkEquivalenceHost(session)
    defer { window.close() }
    let layer = try #require(host.layer)
    try await akJourneyAwait { akMountedArtwork(layer) != nil }
    let artwork = try #require(akMountedArtwork(layer))
    let before = try akArtworkEquivalencePixel(layer)
    await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
            NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
            continuation.resume()
        }
    }
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
    #expect(artwork.contents != nil)
    #expect(try akArtworkEquivalencePixel(layer) == before)
    #expect(!host.isAccessibilityElement())
}

/// The real backdrop's aspect fill keeps both a wide and a portrait cover centred.
@MainActor
@Test(arguments: [false, true])
func akArtworkEquivalenceNativeAspectFill(portrait: Bool) async throws {
    let (session, _) = try akArtworkEquivalenceSession(image: akArtworkEquivalenceImage(portrait: portrait))
    let raw = "/__fixture__/art/aspect.png"
    try await akArtworkEquivalenceSeed(session, raw: raw)
    session.backgroundCoordinator.appear(UUID(), mode: .song(raw), visible: true)
    let (host, window) = akArtworkEquivalenceHost(session)
    defer { window.close() }
    let root = try #require(host.layer)
    try await akJourneyAwait { akMountedArtwork(root) != nil }
    let layer = try #require(akMountedArtwork(root))
    #expect(layer.contentsGravity == .resizeAspectFill)
    #expect(layer.frame == host.bounds)
    for position in [10, 50, 90] {
        let pixel = try akArtworkEquivalencePixel(layer, x: portrait ? 50 : position,
                                                  y: portrait ? position : 50)
        #expect(pixel[0] < 10 && pixel[1] > 240 && pixel[2] < 10)
    }
    #expect(layer.frame == host.bounds)
}

/// A square source is cropped around the portrait host centre; an empty source keeps the host bounds.
@MainActor
@Test func akArtworkEquivalenceSquareFillsPortraitAndEmptySourceKeepsBounds() async throws {
    let context = try #require(CGContext(
        data: nil, width: 100, height: 100, bitsPerComponent: 8, bytesPerRow: 400,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 25, height: 100))
    context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    context.fill(CGRect(x: 25, y: 0, width: 50, height: 100))
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 75, y: 0, width: 25, height: 100))
    let (session, _) = try akArtworkEquivalenceSession(image: #require(context.makeImage()))
    let raw = "/__fixture__/art/square.png"
    try await akArtworkEquivalenceSeed(session, raw: raw)
    session.backgroundCoordinator.appear(UUID(), mode: .song(raw), visible: true)
    let (host, window) = akArtworkEquivalenceHost(session, size: CGSize(width: 100, height: 200))
    defer { window.close() }
    let root = try #require(host.layer)
    try await akJourneyAwait { akMountedArtwork(root) != nil }
    let layer = try #require(akMountedArtwork(root))
    #expect(layer.frame == CGRect(x: 0, y: 0, width: 100, height: 200))
    for x in [10, 50, 90] {
        let pixel = try akArtworkEquivalencePixel(layer, x: x)
        #expect(pixel[0] < 10 && pixel[1] > 240 && pixel[2] < 10)
    }
    let (emptySession, _) = try akArtworkEquivalenceSession()
    let (empty, emptyWindow) = akArtworkEquivalenceHost(emptySession, size: CGSize(width: 10, height: 20))
    defer { emptyWindow.close() }
    let emptyLayer = try #require(empty.layer)
    #expect(akMountedArtwork(emptyLayer) == nil)
    #expect(emptyLayer.frame == CGRect(x: 0, y: 0, width: 10, height: 20))
}

// MARK: - Artwork accessibility and native text

/// The actual Suggestions row names the song once and keeps title, artist/year and metadata in order.
@MainActor
@Test func akArtworkEquivalenceSuggestionRowReadsCachedCoverInOrder() async throws {
    let (session, transport) = try akArtworkEquivalenceSession()
    let raw = "/__fixture__/art/pulse.png"
    try await akArtworkEquivalenceSeed(session, raw: raw)
    _ = try await session.preparedArtwork(raw: raw, maxPixels: ArtworkTile.decodedEdge(for: 44),
                                         allowNetwork: false)
    let (page, item) = try akArtworkEquivalenceSuggestion(session, cached: true)
    let window = akJourneyWindow(page, size: CGSize(width: 320, height: 640))
    defer { window.close() }
    page.setGroups([AKRivalsGroup("star_gains_lead", title: "Star Gains", items: [item])])
    page.view.layoutSubtreeIfNeeded()
    let cell = try #require(page.table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? AKRivalsCell)
    let id = "fst.suggestions.row.fixture-pulse|Solo_Guitar"
    #expect(cell.accessibilityIdentifier() == id)
    #expect(cell.accessibilityRole() == .button)
    let name = try #require(cell.accessibilityLabel())
    let title = try #require(name.range(of: "Fixture Pulse and the Unusually Long Suggestion Title"))
    let artist = try #require(name.range(of: "Fixture Artist · 2024"))
    let stars = try #require(name.range(of: "4 stars"))
    let lead = try #require(name.range(of: "Lead"))
    #expect(title.upperBound <= artist.lowerBound && artist.upperBound <= stars.lowerBound
            && stars.upperBound <= lead.lowerBound)
    #expect(page.tableView(page.table, heightOfRow: 1) >= 44)
    #expect(cell.bounds.width > 0 && cell.bounds.width <= 320)
    #expect(akJourneyAX(page.view).filter { $0.role == "AXButton" && $0.id == id }.count == 1)
    #expect(!akJourneyAX(page.view).contains { $0.name.contains("Cached album artwork") || $0.name == "music.note" })
    #expect(await transport.requested() == [raw])
}

/// A closed gate permits local lookup only; reopening it recovers a mounted cover exactly once.
@MainActor
@Test func akArtworkBindingRecoversAfterNetworkGateOpensAndCancelsOnReuse() async throws {
    let (session, transport) = try akArtworkEquivalenceSession()
    let gate = session.artwork.networkGate
    gate.updatePath(known: true, satisfied: false, constrained: false, expensive: false, lowPower: false)
    let view = NSView()
    let window = nativeHostedWindow(view, size: CGSize(width: 44, height: 44))
    defer { window.close() }
    var reads = 0
    let binding = AKArtworkBinding { host in
        reads += 1
        return host?.window === window && gate.allowsOnDemand
    }
    let raw = "/__fixture__/art/recover.png"
    var displayed: CGImage?
    binding.bind(raw, in: view, session: session, pixels: 88, allowNetwork: true) { displayed = $0 }
    try await akJourneyAwait { reads >= 2 }
    #expect(displayed == nil)
    #expect(await transport.requested().isEmpty)
    gate.updatePath(known: true, satisfied: true, constrained: false, expensive: false, lowPower: false)
    try await akJourneyAwait { displayed != nil }
    let original = try #require(displayed)
    gate.postGenerationChange()
    #expect(displayed === original)
    #expect(await transport.requested() == [raw])

    gate.updatePath(known: true, satisfied: false, constrained: false, expensive: false, lowPower: false)
    let before = reads
    binding.bind("/__fixture__/art/obsolete.png", in: view, session: session, pixels: 88, allowNetwork: true) { displayed = $0 }
    try await akJourneyAwait { reads >= before + 2 }
    binding.cancel()
    gate.updatePath(known: true, satisfied: true, constrained: false, expensive: false, lowPower: false)
    binding.bind(raw, in: view, session: session, pixels: 88, allowNetwork: false) { displayed = $0 }
    #expect(displayed === original)
    #expect(await transport.requested() == [raw])
}

/// The native tile's cached, missing and invalid states never add an accessible artwork element.
@MainActor
@Test func akArtworkEquivalenceTileIsDecorativeInEveryState() async throws {
    let (session, _) = try akArtworkEquivalenceSession()
    let raw = "/__fixture__/art/pulse.png"
    try await akArtworkEquivalenceSeed(session, raw: raw)
    _ = try await session.preparedArtwork(raw: raw, maxPixels: ArtworkTile.decodedEdge(for: 44),
                                         allowNetwork: false)
    let controller = NSViewController()
    controller.view = NSView()
    let tile = AKArtworkTileView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
    controller.view.addSubview(tile)
    let window = akJourneyWindow(controller, size: CGSize(width: 100, height: 100))
    defer { window.close() }
    for candidate in [raw, nil, "../outside.png"] {
        tile.bind(candidate, session: session, allowNetwork: false, maxPixels: ArtworkTile.decodedEdge(for: 44))
        if candidate == raw {
            #expect(tile.layer?.sublayers?.first?.contents != nil)
        } else {
            #expect(tile.layer?.sublayers?.first?.contents == nil)
        }
        #expect(!tile.isAccessibilityElement())
        #expect((tile.accessibilityChildren() ?? []).isEmpty)
        #expect(tile.subviews.allSatisfy { !$0.isAccessibilityElement() })
        #expect(!akJourneyAX(tile).contains { $0.role == "AXImage" || $0.role == "AXBusyIndicator"
            || $0.name.contains("artwork") || $0.name == "music.note" })
    }
}

/// The native Core Animation slot runs only when permitted and never receives AX or hit input.
@MainActor
@Test func akArtworkEquivalenceNativeSlotIsDecorativeAndStillWithoutMotion() throws {
    let controller = NSViewController()
    controller.view = NSView()
    let slot = CarouselSlotView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    controller.view.addSubview(slot)
    let window = akJourneyWindow(controller, size: CGSize(width: 100, height: 100))
    defer { window.close() }
    let image = try akArtworkEquivalenceImage()
    let now = Date()
    let timing = ArtworkBackdropState.Layer(
        id: 0, visible: true, moving: true, motion: ArtworkMotionPreset.all[2],
        fadeStart: now, motionStart: now
    )
    func keys() -> [String] {
        var keys: [String] = []
        func walk(_ layer: CALayer) {
            keys += layer.animationKeys() ?? []
            layer.sublayers?.forEach(walk)
        }
        slot.layer.map(walk)
        return keys
    }
    slot.apply(image: image, layer: timing, isActive: true, lightness: 0.3, animate: true)
    #expect(keys().contains("motion") && keys().contains("fade"))
    slot.apply(image: image, layer: timing, isActive: true, lightness: 0.3, animate: false)
    #expect(keys().isEmpty)
    #expect(!slot.isAccessibilityElement())
    #expect((slot.accessibilityChildren() ?? []).isEmpty)
    #expect(slot.hitTest(NSPoint(x: 50, y: 50)) == nil)
}

/// A real native guide demo stays decorative when its row highlight is active or inactive.
@MainActor
@Test(arguments: [true, false])
func akArtworkEquivalenceNativeFirstRunDemoAddsNoAccessibility(active: Bool) async throws {
    let session = try await akJourneySession()
    let context = AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, surface: .sheet)
    let slide = try #require(FirstRunCatalog.slides(for: .songs).first {
        $0.id == (active ? "songs-icons" : "songs-sort")
    })
    let sheet = AKFirstRunSheetController(page: .songs, slides: [slide], context: context)
    let window = akJourneyWindow(sheet, size: CGSize(width: 520, height: 680))
    defer { window.close() }
    func find(_ root: NSView) -> AKFirstRunDemoView? {
        if let demo = root as? AKFirstRunDemoView { return demo }
        return root.subviews.lazy.compactMap(find).first
    }
    let demo = try #require(find(sheet.view))
    #expect(!demo.isAccessibilityElement())
    #expect((demo.accessibilityChildren() ?? []).isEmpty)
    #expect(akJourneyAX(demo).isEmpty)
    let nodes = akJourneyAX(sheet.view)
    #expect(nodes.filter { $0.id == "fst.first-run.slide.title" && $0.name == slide.title }.count == 1)
    #expect(!nodes.contains { $0.role == "AXImage" || $0.name.contains("pulse") })
}

/// AppKit's real long-title field is painted at 2x; it is not a scrolling marquee.
@MainActor
@Test func akArtworkEquivalenceNativeLongTitleRendersAtDisplayScale() throws {
    let (session, _) = try akArtworkEquivalenceSession()
    let (page, item) = try akArtworkEquivalenceSuggestion(session, cached: false)
    let window = akJourneyWindow(page, size: CGSize(width: 320, height: 640))
    defer { window.close() }
    page.setGroups([AKRivalsGroup("star_gains_lead", title: "Star Gains", items: [item])])
    page.view.layoutSubtreeIfNeeded()
    let cell = try #require(page.table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? AKRivalsCell)
    cell.frame = CGRect(x: 0, y: 0, width: 320, height: 64)
    cell.layoutSubtreeIfNeeded()
    func field(_ view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.stringValue == item.title { return field }
        return view.subviews.lazy.compactMap(field).first
    }
    let title = try #require(field(cell))
    #expect(title.stringValue == item.title)
    #expect(title.lineBreakMode == .byTruncatingTail)
    #expect(title.accessibilityLabel() == nil || title.accessibilityLabel() == item.title)
    let image = try nativeHostedImage(cell)
    #expect(image.width >= Int(cell.bounds.width * 2))
    #expect(image.height >= Int(cell.bounds.height * 2))
    #expect(nativeHostedContent(image).inkFraction > 0)
}
#endif
