#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import Testing
import FestivalCore
@testable import FestivalUI

@MainActor
private final class AKArtworkPlaybackBox {
    var value: AKBackgroundHost.Playback
    init(_ value: AKBackgroundHost.Playback) { self.value = value }
}

@MainActor
private func akArtworkStateHost(
    session: FestivalSession, defaults: UserDefaults, clock: ManualTestClock,
    size: CGSize = CGSize(width: 100, height: 100), box: AKArtworkPlaybackBox
) -> (AKBackgroundHost, NSWindow) {
    let controller = NSViewController()
    controller.view = NSView()
    let host = AKBackgroundHost(session: session, defaults: defaults, clock: clock) { _ in box.value }
    AKLayout.pin(host, in: controller.view)
    return (host, akJourneyWindow(controller, size: size))
}

@MainActor
private func akArtworkPlayback(active: Bool = true, reduceMotion: Bool = false,
                               lowPower: Bool = false, mayFetch: Bool = true) -> AKBackgroundHost.Playback {
    .init(active: active, pathKnown: true, pathSatisfied: true, constrained: false,
          reduceMotion: reduceMotion, lowPower: lowPower, mayFetch: mayFetch)
}

@MainActor
private func akArtworkStateSession(_ defaults: UserDefaults) throws
    -> (FestivalSession, AKArtworkEquivalenceTransport) {
    let context = try #require(CGContext(
        data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(red: 200.0 / 255, green: 120.0 / 255, blue: 40.0 / 255, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    let image = try #require(context.makeImage())
    let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    let transport = AKArtworkEquivalenceTransport(data: data)
    let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1:8765")), transport: transport)
    let cache = ArtworkCache(transport: transport, networkGate: .open())
    return (FestivalSession(factory: { client }, artwork: cache, artworkSettingsStorage: defaults), transport)
}

@MainActor
private func akArtworkStateSafety(_ host: AKBackgroundHost, _ window: NSWindow) {
    #expect(!NSApp.isActive)
    #expect(!window.isVisible)
    #expect(NSApp.windows.allSatisfy { window in
        !window.isVisible || NSScreen.screens.allSatisfy { !window.frame.intersects($0.frame) }
    })
    #expect(akJourneyReachableAX(host).isEmpty)
    #expect(host.hitTest(.zero) == nil)
    #expect(!akJourneyAX(host).contains { $0.id.hasPrefix("fst.shell.artwork-background") })
}

@MainActor
private func akArtworkStateImage(_ host: AKBackgroundHost) -> CALayer? {
    guard let root = host.layer else { return nil }
    return akMountedArtwork(root)
}

@MainActor
private func akArtworkHostPrerequisites() throws {
    _ = NSApplication.shared
    let workspace = NSWorkspace.shared
    print("artwork host increasedContrast=\(workspace.accessibilityDisplayShouldIncreaseContrast) "
          + "reduceTransparency=\(workspace.accessibilityDisplayShouldReduceTransparency)")
    try #require(!NSApp.isActive, "Host blocked: test runner is active")
    try #require(!workspace.accessibilityDisplayShouldReduceTransparency,
                 "Host blocked: system Reduce Transparency")
}

@MainActor
private func akArtworkSeedPair(_ session: FestivalSession) async throws {
    let paths = ["/__fixture__/art/animation-a.png", "/__fixture__/art/animation-b.png"]
    session.reconcileArtworkPaths(paths)
    for raw in paths { try await akArtworkEquivalenceSeed(session, raw: raw) }
}

@Suite(.serialized)
struct AKArtworkBackgroundStateTests {
    /// Two cached covers cycle with the native carousel fade, motion and dimming.
    @MainActor
    @Test(.timeLimit(.minutes(2)), arguments: [false, true])
    func animatedCarousel(moreContrast: Bool) async throws {
        try #require(!DebugAnimationOverride.stillBackground)
        try akArtworkHostPrerequisites()
        if !moreContrast {
            try #require(!NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
                         "Host blocked: system Increase Contrast")
        }
        let suite = "fst.tests.artwork.animated.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(moreContrast, forKey: "fst.accessibility.moreContrast")
        let (session, transport) = try akArtworkStateSession(defaults)
        try await akArtworkSeedPair(session)
        let requests = await transport.requested()
        let clock = ManualTestClock()
        let box = AKArtworkPlaybackBox(akArtworkPlayback())
        let (host, window) = akArtworkStateHost(session: session, defaults: defaults, clock: clock, box: box)
        defer { window.close() }
        session.backgroundCoordinator.appear(UUID(), mode: .carousel, visible: true)
        try await akJourneyAwait {
            akArtworkStateImage(host)?.animation(forKey: "motion") != nil && !clock.pendingDeadlines.isEmpty
        }
        let first = try #require(session.backgroundCoordinator.carousel.state.currentRaw)
        clock.advance(by: .seconds(5))
        try await akJourneyAwait {
            guard session.backgroundCoordinator.carousel.state.currentRaw != first,
                  let canvas = host.subviews.first,
                  let active = canvas.subviews.first(where: { $0.layer?.zPosition == 1 }),
                  let image = active.layer.flatMap(akMountedArtwork)
            else { return false }
            return image.animation(forKey: "fade") != nil && image.animation(forKey: "motion") != nil
        }
        let canvas = try #require(host.subviews.first)
        let active = try #require(canvas.subviews.first { $0.layer?.zPosition == 1 })
        let root = try #require(active.layer)
        let image = try #require(akMountedArtwork(root))
        let fade = try #require(image.animation(forKey: "fade") as? CAKeyframeAnimation)
        let motion = try #require(image.animation(forKey: "motion"))
        #expect(abs(fade.duration - 1) <= 0.02)
        #expect(abs(motion.duration - 6) <= 0.02)
        let values = try #require(fade.values as? [NSNumber]).map(\.doubleValue)
        let expected = CarouselSlotPlan.fadeKeyframes(duration: 1, style: .carousel)
        #expect(values.count == expected.count)
        #expect(zip(values, expected).allSatisfy { abs($0 - $1) < 0.00001 })
        let dim = BackdropPresentation.dimming(
            appMoreContrast: moreContrast, systemIncreased: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        )
        #expect(abs(canvas.alphaValue - (1 - dim)) < 0.001)
        #expect(await transport.requested() == requests)
        akArtworkStateSafety(host, window)
    }

    /// Static first reveal under each independent motion-reduction input.
    @MainActor
    @Test(.timeLimit(.minutes(2)), arguments: ["preference", "disabled", "playback", "power"])
    func reducedMotionReveal(variant: String) async throws {
        try #require(!DebugAnimationOverride.stillBackground)
        try akArtworkHostPrerequisites()
        let suite = "fst.tests.artwork.state.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        if variant == "preference" { defaults.set(true, forKey: "fst.accessibility.reduceMotion") }
        if variant == "disabled" { defaults.set(true, forKey: "fst.accessibility.disableAnimatedArtwork") }
        let (session, transport) = try akArtworkStateSession(defaults)
        try await akArtworkSeedPair(session)
        let initialRequests = await transport.requested()
        let clock = ManualTestClock()
        let box = AKArtworkPlaybackBox(akArtworkPlayback(reduceMotion: variant == "playback",
                                                         lowPower: variant == "power",
                                                         mayFetch: variant != "power"))
        let (host, window) = akArtworkStateHost(session: session, defaults: defaults, clock: clock, box: box)
        defer { window.close() }
        session.backgroundCoordinator.appear(UUID(), mode: .carousel, visible: true)
        try await akJourneyAwait { akArtworkStateImage(host)?.animation(forKey: "fade") != nil }
        let image = try #require(akArtworkStateImage(host))
        let fade = try #require(image.animation(forKey: "fade") as? CAKeyframeAnimation)
        #expect(abs(fade.duration - 0.3) <= 0.02)
        let values = try #require(fade.values as? [NSNumber]).map(\.doubleValue)
        let expected = CarouselSlotPlan.fadeKeyframes(duration: 0.3, style: .dissolve)
        #expect(values.count == expected.count)
        #expect(zip(values, expected).allSatisfy { abs($0 - $1) < 0.00001 })
        #expect(image.animation(forKey: "motion") == nil)
        let raw = try #require(session.backgroundCoordinator.carousel.state.currentRaw)
        clock.advance(by: .seconds(10))
        await Task.yield()
        #expect(session.backgroundCoordinator.carousel.state.currentRaw == raw)
        #expect(await transport.requested() == initialRequests)
        akArtworkStateSafety(host, window)
    }

    /// The song-cover reveal exposes the specified elapsed-time-aware ease.
    @MainActor
    @Test(.timeLimit(.minutes(2)))
    func songCoverRevealTiming() async throws {
        try #require(!DebugAnimationOverride.stillBackground)
        try akArtworkHostPrerequisites()
        let suite = "fst.tests.artwork.cover.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (session, transport) = try akArtworkStateSession(defaults)
        try await akArtworkSeedPair(session)
        let requests = await transport.requested()
        let raw = "/__fixture__/art/animation-a.png"
        let box = AKArtworkPlaybackBox(akArtworkPlayback())
        let (host, window) = akArtworkStateHost(session: session, defaults: defaults,
                                                clock: ManualTestClock(), box: box)
        defer { window.close() }
        session.backgroundCoordinator.appear(UUID(), mode: .song(raw), visible: true)
        try await akJourneyAwait { akArtworkStateImage(host)?.animation(forKey: "cover") != nil }
        let image = try #require(akArtworkStateImage(host))
        let cover = try #require(image.animation(forKey: "cover") as? CABasicAnimation)
        let from = try #require(cover.fromValue as? NSNumber).doubleValue
        let to = try #require(cover.toValue as? NSNumber).doubleValue
        #expect(from >= 0 && from < 0.25)
        #expect(to == 1)
        #expect(cover.duration > 0 && cover.duration <= 0.32)
        let easing = try #require(cover.timingFunction)
        var first: [Float] = [0, 0]
        var second: [Float] = [0, 0]
        first.withUnsafeMutableBufferPointer { easing.getControlPoint(at: 1, values: $0.baseAddress!) }
        second.withUnsafeMutableBufferPointer { easing.getControlPoint(at: 2, values: $0.baseAddress!) }
        #expect(abs(first[0] - 0.25) < 0.00001 && abs(first[1] - 0.1) < 0.00001)
        #expect(abs(second[0] - 0.25) < 0.00001 && abs(second[1] - 1) < 0.00001)
        #expect(await transport.requested() == requests)
        akArtworkStateSafety(host, window)
    }

    /// A locally nudged activity change pauses and resumes the same moving cover.
    @MainActor
    @Test(.timeLimit(.minutes(2)))
    func injectedActivityPausesAndResumes() async throws {
        try #require(!DebugAnimationOverride.stillBackground)
        try akArtworkHostPrerequisites()
        let suite = "fst.tests.artwork.activity.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (session, transport) = try akArtworkStateSession(defaults)
        try await akArtworkSeedPair(session)
        let requests = await transport.requested()
        let box = AKArtworkPlaybackBox(akArtworkPlayback())
        let clock = ManualTestClock()
        let (host, window) = akArtworkStateHost(session: session, defaults: defaults, clock: clock, box: box)
        defer { window.close() }
        session.backgroundCoordinator.appear(UUID(), mode: .carousel, visible: true)
        try await akJourneyAwait { akArtworkStateImage(host)?.animation(forKey: "motion") != nil }
        let raw = try #require(session.backgroundCoordinator.carousel.state.currentRaw)
        box.value = akArtworkPlayback(active: false)
        defaults.set(UUID().uuidString, forKey: "fst.tests.artwork.nudge")
        try await akJourneyAwait {
            guard let image = akArtworkStateImage(host) else { return false }
            return image.animation(forKey: "motion") == nil
        }
        #expect(session.backgroundCoordinator.carousel.state.currentRaw == raw)
        box.value = akArtworkPlayback()
        defaults.set(UUID().uuidString, forKey: "fst.tests.artwork.nudge")
        try await akJourneyAwait { akArtworkStateImage(host)?.animation(forKey: "motion") != nil }
        #expect(session.backgroundCoordinator.carousel.state.currentRaw == raw)
        #expect(await transport.requested() == requests)
        akArtworkStateSafety(host, window)
    }

    /// Explicit visibility loss pauses a moving host without changing its selected cover.
    @MainActor
    @Test(.timeLimit(.minutes(2)))
    func hiddenHostPausesWithoutNewRequests() async throws {
        try #require(!DebugAnimationOverride.stillBackground)
        try akArtworkHostPrerequisites()
        let suite = "fst.tests.artwork.visibility.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (session, transport) = try akArtworkStateSession(defaults)
        try await akArtworkSeedPair(session)
        let requests = await transport.requested()
        let clock = ManualTestClock()
        let box = AKArtworkPlaybackBox(akArtworkPlayback())
        let (host, window) = akArtworkStateHost(session: session, defaults: defaults, clock: clock, box: box)
        defer { window.close() }
        session.backgroundCoordinator.appear(UUID(), mode: .carousel, visible: true)
        try await akJourneyAwait { akArtworkStateImage(host)?.animation(forKey: "motion") != nil }
        let raw = try #require(session.backgroundCoordinator.carousel.state.currentRaw)
        host.setVisible(false)
        clock.advance(by: .seconds(6))
        await Task.yield()
        let canvas = try #require(host.subviews.first)
        let layers = canvas.subviews.compactMap(\.layer) + (canvas.layer?.sublayers ?? [])
        func isStill(_ layer: CALayer) -> Bool {
            (layer.animationKeys()?.isEmpty ?? true) && (layer.sublayers ?? []).allSatisfy(isStill)
        }
        #expect(layers.allSatisfy(isStill))
        #expect(await transport.requested() == requests)
        host.setVisible(true)
        #expect(session.backgroundCoordinator.carousel.state.currentRaw == raw)
        akArtworkStateSafety(host, window)
    }

    /// The isolated transparency preference removes the decorative artwork layers.
    @MainActor
    @Test(.timeLimit(.minutes(2)))
    func reducedTransparencyHidesArtwork() async throws {
        try akArtworkHostPrerequisites()
        let suite = "fst.tests.artwork.transparency.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (session, transport) = try akArtworkStateSession(defaults)
        try await akArtworkSeedPair(session)
        let requests = await transport.requested()
        let box = AKArtworkPlaybackBox(akArtworkPlayback())
        let (host, window) = akArtworkStateHost(session: session, defaults: defaults,
                                                clock: ManualTestClock(), box: box)
        defer { window.close() }
        session.backgroundCoordinator.appear(UUID(), mode: .carousel, visible: true)
        try await akJourneyAwait { akArtworkStateImage(host) != nil }
        let canvas = try #require(host.subviews.first)
        defaults.set(true, forKey: "fst.accessibility.lessTransparency")
        try await akJourneyAwait { canvas.isHidden && akArtworkStateImage(host) == nil }
        #expect(canvas.subviews.compactMap { $0 as? CarouselSlotView }.isEmpty)
        #expect(canvas.layer?.sublayers?.allSatisfy { $0.contents == nil } ?? true)
        #expect(await transport.requested() == requests)
        akArtworkStateSafety(host, window)
    }
}
#endif
