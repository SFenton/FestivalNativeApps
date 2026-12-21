#if os(macOS)
import AppKit
import QuartzCore
import Testing
import XCTest
import FestivalAppSupport
@testable import FestivalCore
@testable import FestivalUI

@MainActor
private func guidesClosureSlide(_ page: FirstRunPageKey, _ id: String) throws -> FirstRunSlide {
    try #require(FirstRunCatalog.slides(for: page).first { $0.id == id })
}

@MainActor
private func guidesClosureHost(_ demo: AKFirstRunDemoView) -> NSWindow {
    let controller = NSViewController()
    controller.view = demo
    return akJourneyWindow(controller, size: CGSize(width: 390, height: 300))
}

@MainActor
private func guidesClosureView(_ id: String, in root: NSView) -> NSView? {
    if root.accessibilityIdentifier() == id { return root }
    return root.subviews.lazy.compactMap { guidesClosureView(id, in: $0) }.first
}

@MainActor
private func guidesClosureContext(_ session: FestivalSession) -> AKContext {
    AKContext(model: MacAppModel(session: session, storage: nil), navigator: nil, section: .settings)
}

/// Twelve distinct published songs give every row-based timer a real replacement to draw.
@MainActor
private func guidesClosureRotationSession() async throws -> FestivalSession {
    let songs = (1...12).map { index in
        ["songId": "rotation-\(index)", "title": "Rotation Song \(index)", "artist": "Synthetic Quartet",
         "year": 2026, "albumArt": "/__fixture__/art/rotation.png"] as [String: Any]
    }
    let catalogue = try JSONSerialization.data(withJSONObject: [
        "count": songs.count, "currentSeason": 9, "songs": songs,
    ])
    let transport = HostedShopTransport(scenario: .populated, offers: try shopFixtureBytes().offers, catalogue: catalogue)
    let client = try FestivalAPI(baseURL: #require(URL(string: "http://127.0.0.1")), transport: transport)
    let session = FestivalSession(factory: { client })
    let payload = try await session.catalog()
    #expect(FirstRunDemoSongs.sessionPool(from: payload.catalog.songs).count == 12)
    return session
}

@MainActor
private func guidesClosureRoot(_ section: FestivalSection, _ context: AKContext) -> NSViewController {
    let controller = NSViewController()
    controller.view = NSView()
    return controller
}

@MainActor
private func guidesClosureLauncher(_ environment: [String: String] = ["FST_DEBUG_WHATS_NEW": "force"])
    throws -> (String, UserDefaults, WhatsNewLauncher) {
    let suite = "fst.guides.root.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (suite, defaults, WhatsNewLauncher(
        store: ChangelogSeenStore(defaults: defaults), environment: environment, changelogHash: "guides-root"
    ))
}

@MainActor
private func guidesClosureStarPixels(_ image: CGImage, gold: Bool) -> Int {
    let pixels = NativeHostedPixels(image)
    return pixels.withBytes { bytes in
        var count = 0
        for y in 0..<pixels.height {
            for x in 0..<pixels.width {
                let index = (y * pixels.width + x) * 4
                let red = Int(bytes[index]), green = Int(bytes[index + 1]), blue = Int(bytes[index + 2])
                if Int(bytes[index + 3]) > 150 &&
                    (gold ? red > 160 && green > 110 && blue < 100 : red > 180 && green > 180 && blue > 180) {
                    count += 1
                }
            }
        }
        return count
    }
}

@MainActor
private func guidesClosureRows(_ demo: AKFirstRunDemoView) -> [AKCardView] {
    demo.subviews.compactMap { $0 as? AKCardView }
}

@MainActor
private func guidesClosureAnimations(_ root: NSView, key: String) -> [CAAnimation] {
    let own = root.layer?.animation(forKey: key).map { [$0] } ?? []
    return own + root.subviews.flatMap { guidesClosureAnimations($0, key: key) }
}

@MainActor
private final class AKGuidesTitleReference: NSView {
    private let title: String

    init(_ title: String, size: CGSize) {
        self.title = title
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (title as NSString).draw(in: bounds, withAttributes: [
            .font: NSFont.preferredFont(forTextStyle: .headline), .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ])
    }
}

@MainActor
private func guidesClosureTitlePixels(_ demo: AKFirstRunDemoView, _ row: AKCardView, grid: Bool) throws -> Int {
    let x = row.frame.minX + (grid ? 6 : 62)
    let y = row.frame.minY + (grid ? 2 : 8)
    let rect = CGRect(x: x, y: y, width: max(1, row.frame.maxX - x - 8), height: 19)
    return try nativeHostedSignature(nativeHostedImage(demo, in: rect))
}

@MainActor
private func guidesClosureTitleMatches(_ demo: AKFirstRunDemoView, _ row: AKCardView, _ title: String, grid: Bool) throws -> Double {
    let x = row.frame.minX + (grid ? 6 : 62)
    let y = row.frame.minY + (grid ? 2 : 8)
    let rect = CGRect(x: x, y: y, width: max(1, row.frame.maxX - x - 8), height: 19)
    let actual = NativeHostedPixels(try nativeHostedImage(demo, in: rect))
    let host = AKGuidesTitleReference(title, size: rect.size)
    let controller = NSViewController()
    controller.view = host
    let window = akJourneyWindow(controller, size: rect.size)
    defer { window.close() }
    let expected = NativeHostedPixels(try nativeHostedImage(host))
    let width = min(actual.width, expected.width), height = min(actual.height, expected.height)
    return expected.withBytes { reference in
        actual.withBytes { painted in
            var ink = 0, matched = 0
            for y in 0..<height {
                for x in 0..<width {
                    let index = (y * expected.width + x) * 4
                    guard Int(reference[index]) + Int(reference[index + 1]) + Int(reference[index + 2]) > 510 else { continue }
                    ink += 1
                    neighbors: for dy in -1...1 {
                        for dx in -1...1 {
                            let px = x + dx, py = y + dy
                            guard px >= 0, px < width, py >= 0, py < height else { continue }
                            let target = (py * actual.width + px) * 4
                            if Int(painted[target]) + Int(painted[target + 1]) + Int(painted[target + 2]) > 450 {
                                matched += 1
                                break neighbors
                            }
                        }
                    }
                }
            }
            return ink == 0 ? 0 : Double(matched) / Double(ink)
        }
    }
}

@MainActor
private func guidesClosureOffset(_ demo: AKFirstRunDemoView) throws -> Double {
    let sample = demo.renderedSample
    try #require(sample.hasPrefix("offset:"))
    return try #require(Double(sample.dropFirst("offset:".count)))
}

@MainActor
private func guidesClosureSuggestionsBand(_ demo: AKFirstRunDemoView, bottom: Bool) throws -> Int {
    let ramp = CGFloat(FirstRunAutoScroll.edgeFade)
    let rect = CGRect(x: 26, y: bottom ? 246 - ramp : 56, width: demo.bounds.width - 52, height: ramp)
    return try nativeHostedSignature(nativeHostedImage(demo, in: rect))
}

@MainActor
@Suite("AppKit Guides closure", .serialized)
struct AKGuidesClosureTests {
    @Test func nativeRootAutomaticallyPresentsTheInjectedLauncherAndReplaysWithoutChangingItsGate() async throws {
        let (suite, defaults, launcher) = try guidesClosureLauncher()
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = try await akJourneySession()
        let owner = AKMainWindowController(model: MacAppModel(session: session, storage: nil, initial: .songs),
                                           launcher: launcher, rootFactory: guidesClosureRoot)
        let window = try #require(owner.window)
        defer { owner.close() }
        #expect(!launcher.resolved && !launcher.pending)
        owner.show()
        #expect(window.isVisible)
        try await akJourneyAwait { window.attachedSheet?.contentViewController is AKWhatsNewSheetController }
        let sheet = try #require(window.attachedSheet)
        let controller = try #require(sheet.contentViewController as? AKWhatsNewSheetController)
        #expect(launcher.resolved && !launcher.pending)
        #expect(session.firstRunCenter.activeKey == WhatsNewGate.slotKey)
        #expect(!launcher.claim(in: session.firstRunCenter))
        #expect(akJourneyAX(controller.view).contains { $0.id == "fst.whats-new.dismiss" && $0.name == "Dismiss" })
        let dismiss = try #require(guidesClosureView("fst.whats-new.dismiss", in: controller.view) as? NSButton)
        try akJourneyPress(dismiss)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(session.firstRunCenter.activeKey == nil)
        #expect(ChangelogSeenStore(defaults: defaults).load()?.hash == "guides-root")
        window.close()
        let delegate = AKApplicationDelegate(main: owner)
        #expect(!delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false))
        #expect(window.isVisible && window.attachedSheet == nil)
        owner.fstWhatsNew(nil)
        try await akJourneyAwait { window.attachedSheet?.contentViewController is AKWhatsNewSheetController }
        let replay = try #require(window.attachedSheet)
        #expect(replay !== sheet)
        #expect(session.firstRunCenter.activeKey == WhatsNewGate.slotKey)
        let replayController = try #require(replay.contentViewController as? AKWhatsNewSheetController)
        let close = try #require(guidesClosureView("fst.whats-new.close", in: replayController.view) as? NSButton)
        try akJourneyPress(close)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(session.firstRunCenter.activeKey == nil && !launcher.pending)
        #expect(ChangelogSeenStore(defaults: defaults).load()?.hash == "guides-root")

        let settings = AKSettingsWindowController(model: owner.context.model, navigator: owner, preferences: defaults)
        defer { settings.close() }
        settings.show(.guides)
        let body = try #require(settings.window?.contentView)
        let songs = try #require(guidesClosureView("fst.settings.first-run.songs", in: body))
        #expect(songs.accessibilityPerformPress())
        try await akJourneyAwait { window.attachedSheet?.contentViewController is AKFirstRunSheetController }
        let guide = try #require(window.attachedSheet?.contentView)
        #expect(session.firstRunCenter.activeKey == FirstRunPageKey.songs.rawValue)
        let dismissGuide = try #require(guidesClosureView("fst.first-run.close", in: guide) as? NSButton)
        try akJourneyPress(dismissGuide)
        try await akJourneyAwait { window.attachedSheet == nil }
        #expect(session.firstRunCenter.activeKey == nil && !launcher.pending)
    }

    @Test func nativeRootDoesNotPresentTheDisabledSharedOrInjectedLauncher() async throws {
        #expect(WhatsNewDebugMode.resolve(environment: [:]) == .off)
        #expect(!WhatsNewLauncher.shared.pending)
        let (suite, defaults, disabled) = try guidesClosureLauncher([:])
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = try await akJourneySession()
        for launcher in [WhatsNewLauncher.shared, disabled] {
            let owner = AKMainWindowController(model: MacAppModel(session: session, storage: nil, initial: .songs),
                                               launcher: launcher, rootFactory: guidesClosureRoot)
            let window = try #require(owner.window)
            defer { owner.close() }
            owner.show()
            #expect(window.isVisible)
            #expect(!launcher.pending && window.attachedSheet == nil)
            #expect(session.firstRunCenter.activeKey == nil)
        }
        #expect(disabled.resolved)
        #expect(ChangelogSeenStore(defaults: defaults).load() == nil)
    }

    @Test func nativeGuideStarsPaintSixThreeAndZeroWithTheBundledWebArtwork() async throws {
        for (count, expected, gold) in [(6, 5, true), (3, 3, false), (0, 1, false)] {
            let row = AKFirstRunStarRow(count: count)
            let controller = NSViewController()
            controller.view = NSView(frame: CGRect(x: 0, y: 0, width: 120, height: 60))
            controller.view.addSubview(row)
            row.frame = CGRect(x: 12, y: 12, width: row.width, height: 13)
            let window = akJourneyWindow(controller, size: CGSize(width: 120, height: 60))
            defer { window.close() }
            let artwork = row.subviews.compactMap { $0 as? NSImageView }
            #expect(artwork.count == expected)
            #expect(row.width == CGFloat(expected) * 16 - 3)
            for (index, image) in artwork.enumerated() {
                let rendered = try #require(image.image)
                let asset = try #require(StarRating.image(gold: gold))
                #expect(try #require(rendered.tiffRepresentation) == asset.tiffRepresentation)
                #expect(image.frame == CGRect(x: CGFloat(index) * 16, y: 0, width: 13, height: 13))
                #expect(guidesClosureStarPixels(try nativeHostedImage(image), gold: gold) > 10)
            }
            #expect(akJourneyAX(row).isEmpty)
        }

        let session = try await akJourneySession()
        let demo = AKFirstRunDemoView(page: .songs, slide: try guidesClosureSlide(.songs, "songs-metadata"), session: session)
        let window = guidesClosureHost(demo)
        defer { window.close() }
        #expect(demo.renderedSample.contains("placeholder:"))
        #expect(akJourneyAX(demo).isEmpty)
        _ = try await session.catalog()
        try await akJourneyAwait { !demo.renderedSample.contains("placeholder:") }
        let song = try #require(session.firstRunSongPool.first { demo.renderedSample.contains($0.songId) })
        let stars = try #require(demo.subviews.lazy.compactMap { $0.subviews.first { $0 is AKFirstRunStarRow } as? AKFirstRunStarRow }.first)
        let count = StarRating.display(stars: FirstRunSongMetadataExample.meta(for: song).stars, gold: false)
        let artwork = stars.subviews.compactMap { $0 as? NSImageView }
        #expect(artwork.count == count.count)
        for image in artwork {
            let rendered = try #require(image.image)
            let asset = try #require(StarRating.image(gold: count.gold))
            #expect(try #require(rendered.tiffRepresentation) == asset.tiffRepresentation)
            #expect(guidesClosureStarPixels(try nativeHostedImage(image), gold: count.gold) > 10)
        }
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test(.timeLimit(.minutes(2)))
    func rotatingNativeDemosStayDecorativeAndStillUnderBothMotionSources() async throws {
        let ids: [(FirstRunPageKey, String)] = [
            (.songInfo, "songinfo-bar-select"),
            (.songs, "songs-song-list"), (.songs, "songs-icons"), (.songs, "songs-metadata"), (.songs, "songs-shop-highlight"),
            (.songs, "songs-new-in-shop"), (.songs, "songs-leaving-tomorrow"),
            (.statistics, "statistics-top-songs"), (.statistics, "statistics-instrument-breakdown"),
            (.rivals, "rivals-instruments"), (.rivals, "rivals-overview"), (.rivals, "rivals-detail"),
            (.suggestions, "suggestions-infinite-scroll"), (.suggestions, "suggestions-category-card"),
            (.shop, "shop-highlighting"), (.shop, "shop-new-items"), (.shop, "shop-leaving-tomorrow"),
            (.leaderboards, "leaderboards-overview"), (.leaderboards, "leaderboards-experimental-metrics"),
            (.compete, "compete-leaderboards"), (.compete, "compete-hub"), (.compete, "compete-rivals"),
        ]
        let pulses: Set<String> = ["songs-shop-highlight", "songs-new-in-shop", "songs-leaving-tomorrow",
                                   "shop-highlighting", "shop-new-items", "shop-leaving-tomorrow"]
        let nativeStatic: Set<String> = []
        let pixelOnly: Set<String> = ["statistics-instrument-breakdown"]
        let session = try await guidesClosureRotationSession()
        var system = false
        var app = false
        var foreground = true
        var mounted: [(id: String, demo: AKFirstRunDemoView, window: NSWindow)] = []
        func mount() throws {
            for (page, id) in ids {
                let demo = AKFirstRunDemoView(page: page, slide: try guidesClosureSlide(page, id),
                                              session: session, reduceMotion: { system || app }, foreground: { foreground })
                let window = guidesClosureHost(demo)
                mounted.append((id, demo, window))
                demo.refreshPlayback()
                #expect(demo.plays == (!nativeStatic.contains(id) && !system && !app), "\(id)")
                #expect((demo.nextTick != nil) == demo.plays, "\(id)")
                #expect(!demo.renderedSample.contains("placeholder:"), "\(id)")
                #expect(akJourneyAX(demo).isEmpty, "\(id)")
            }
        }
        func unmount() {
            mounted.forEach { $0.window.close() }
            mounted.removeAll()
        }
        defer { unmount() }
        func pulse(_ demo: AKFirstRunDemoView) throws -> CALayer {
            let view = try #require(demo.subviews.compactMap { $0 as? ShopPulseView }.first)
            return try #require(view.layer?.sublayers?.first)
        }
        try mount()
        foreground = false
        for entry in mounted { entry.demo.refreshPlayback() }
        let initial = Dictionary(uniqueKeysWithValues: mounted.map { ($0.id, $0.demo.renderedSample) })
        let pixels = try Dictionary(uniqueKeysWithValues: mounted.map { ($0.id, try nativeHostedSignature(nativeHostedImage($0.demo))) })
        foreground = true
        for entry in mounted {
            entry.demo.refreshPlayback()
            entry.demo.tick()
        }
        for entry in mounted {
            #expect(akJourneyAX(entry.demo).isEmpty, "\(entry.id)")
            if pulses.contains(entry.id) {
                #expect(entry.demo.renderedSample == initial[entry.id], "\(entry.id)")
                #expect(try pulse(entry.demo).animation(forKey: "pulse") is CAKeyframeAnimation, "\(entry.id)")
            } else if nativeStatic.contains(entry.id) {
                #expect(entry.demo.renderedSample == initial[entry.id], "\(entry.id)")
            } else {
                #expect(try nativeHostedSignature(nativeHostedImage(entry.demo)) != pixels[entry.id], "\(entry.id)")
                if pixelOnly.contains(entry.id) {
                    #expect(entry.demo.renderedSample == initial[entry.id], "\(entry.id)")
                } else {
                    #expect(entry.demo.renderedSample != initial[entry.id], "\(entry.id)")
                }
            }
        }
        unmount()

        for source in ["system", "app"] {
            if source == "system" { system = true } else { app = true }
            try mount()
            for entry in mounted { entry.demo.layoutSubtreeIfNeeded(); entry.demo.displayIfNeeded() }
            let catalogue = try #require(mounted.first { $0.id == "songs-song-list" })
            try await nativeHostedSettle(catalogue.demo)
            let committed = Dictionary(uniqueKeysWithValues: mounted.map { ($0.id, $0.demo.renderedSample) })
            let still = try Dictionary(uniqueKeysWithValues: mounted.map { ($0.id, NativeHostedPixels(try nativeHostedImage($0.demo))) })
            for entry in mounted {
                entry.demo.tick()
                #expect(!entry.demo.plays, "\(entry.id), \(source)")
                #expect(entry.demo.nextTick == nil, "\(entry.id), \(source)")
                #expect(entry.demo.renderedSample == committed[entry.id], "\(entry.id), \(source)")
                #expect(akJourneyAX(entry.demo).isEmpty, "\(entry.id), \(source)")
            }
            try await Task.sleep(for: .seconds(5.1))
            for entry in mounted {
                #expect(entry.demo.renderedSample == committed[entry.id], "\(entry.id), \(source)")
                let before = try #require(still[entry.id])
                let after = NativeHostedPixels(try nativeHostedImage(entry.demo))
                let unchanged = before.withBytes { left in after.withBytes { right in left.elementsEqual(right) } }
                #expect(unchanged, "\(entry.id), \(source)")
                #expect(akJourneyAX(entry.demo).isEmpty, "\(entry.id), \(source)")
                if pulses.contains(entry.id) {
                    #expect(try pulse(entry.demo).animation(forKey: "pulse") == nil, "\(entry.id), \(source)")
                }
            }
            unmount()
            system = false
            app = false
        }
    }

    @Test func barSelectionAdvancesOnlyWhileForegroundAndSlideAreActive() throws {
        var foreground = true
        let demo = AKFirstRunDemoView(
            page: .songInfo, slide: try guidesClosureSlide(.songInfo, "songinfo-bar-select"),
            reduceMotion: { false }, foreground: { foreground }
        )
        let window = guidesClosureHost(demo)
        defer { window.close() }
        let initial = demo.renderedSample
        demo.tick()
        #expect(demo.renderedSample != initial)
        let committed = demo.renderedSample
        foreground = false
        demo.refreshPlayback()
        demo.tick()
        #expect(demo.renderedSample == committed)
        foreground = true
        demo.setActive(false)
        demo.tick()
        #expect(demo.renderedSample == committed)
        demo.setActive(true)
        demo.tick()
        #expect(demo.renderedSample != committed)
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func mountedNativeDemosKeepAXDecorativeAcrossScheduledPlayback() async throws {
        let session = try await guidesClosureRotationSession()
        let fades: Set<String> = [
            "songinfo-bar-select", "songs-song-list", "songs-icons", "songs-metadata", "statistics-top-songs",
            "statistics-instrument-breakdown", "rivals-instruments", "rivals-overview", "rivals-detail",
            "suggestions-category-card", "leaderboards-overview", "compete-leaderboards", "compete-hub", "compete-rivals",
        ]
        let pulses: Set<String> = [
            "songs-shop-highlight", "songs-new-in-shop", "songs-leaving-tomorrow",
            "songinfo-view-all", "songinfo-top-scores", "songinfo-shop-button", "songinfo-new-in-shop",
            "songinfo-leaving-tomorrow", "shop-highlighting", "shop-new-items", "shop-leaving-tomorrow",
        ]
        let immediate: Set<String> = ["leaderboards-experimental-metrics", "suggestions-infinite-scroll"]
        var mounted: [(id: String, demo: AKFirstRunDemoView, window: NSWindow)] = []
        var passivePulse: (demo: AKFirstRunDemoView, window: NSWindow)?
        var completions: [XCTestExpectation] = []
        var firstDeadlines: [String: Date] = [:]
        defer {
            mounted.forEach { $0.window.close() }
            passivePulse?.window.close()
        }
        for page in FirstRunPageKey.allCases {
            for slide in FirstRunCatalog.slides(for: page) {
                let id = slide.id
                let demo = AKFirstRunDemoView(page: page, slide: slide, session: session,
                                              reduceMotion: { false }, foreground: { true }, hardEdges: { false })
                let window = guidesClosureHost(demo)
                guard demo.plays else {
                    if id == "statistics-drill-down" {
                        passivePulse = (demo, window)
                        #expect(akJourneyAX(demo).isEmpty)
                        let pulse = demo.subviews.compactMap { $0 as? ShopPulseView }.first
                        #expect(pulse?.layer?.sublayers?.first?.animation(forKey: "pulse") is CAKeyframeAnimation)
                    } else {
                        window.close()
                    }
                    continue
                }
                mounted.append((id, demo, window))
                let initial = demo.sampleState
                let initialDetail = demo.selectedDetail
                firstDeadlines[id] = try #require(demo.nextTick)
                let completed = XCTestExpectation(description: id)
                completions.append(completed)
                var sawFadeOut = false
                var finished = false
                #expect(akJourneyAX(demo).isEmpty, "\(id)")
                demo.playbackBoundary = { [weak demo] boundary in
                    guard let demo, !finished else { return }
                    #expect(akJourneyAX(demo).isEmpty, "\(id)")
                    switch boundary {
                    case .fadeOut, .fadeIn:
                        #expect(fades.contains(id), "\(id)")
                        let out: Bool
                        switch boundary {
                        case .fadeOut: out = true
                        case .fadeIn: out = false
                        case .tick: return
                        }
                        #expect(demo.isSwapping == out, "\(id)")
                        #expect((demo.sampleState == initial) == out, "\(id)")
                        let animations = guidesClosureAnimations(demo, key: "guideSwap")
                        #expect(!animations.isEmpty, "\(id)")
                        for animation in animations {
                            let fade = animation as? CABasicAnimation
                            #expect(fade?.fromValue as? Int == (out ? 1 : 0), "\(id)")
                            #expect(fade?.toValue as? Int == (out ? 0 : 1), "\(id)")
                            let duration = id == "songinfo-bar-select"
                                ? FirstRunDemoTiming.barSelectFadeSeconds : FirstRunDemoTiming.fadeSeconds
                            #expect(fade?.duration == duration, "\(id)")
                        }
                        if out {
                            sawFadeOut = true
                        } else {
                            #expect(sawFadeOut, "\(id)")
                            if id == "songinfo-bar-select" {
                                #expect(initialDetail != nil && demo.selectedDetail !== initialDetail)
                            }
                            finished = true
                            completed.fulfill()
                        }
                    case .tick:
                        #expect(!fades.contains(id), "\(id)")
                        if immediate.contains(id) {
                            #expect(demo.sampleState != initial, "\(id)")
                        } else {
                            #expect(pulses.contains(id), "\(id)")
                            let pulse = demo.subviews.compactMap { $0 as? ShopPulseView }.first
                            #expect(pulse?.layer?.sublayers?.first?.animation(forKey: "pulse") is CAKeyframeAnimation, "\(id)")
                        }
                        finished = true
                        completed.fulfill()
                    }
                }
            }
        }
        #expect(Set(mounted.map(\.id)) == fades.union(pulses).union(immediate))
        let result = await XCTWaiter.fulfillment(of: completions, timeout: 20)
        #expect(result == .completed)
        // Compare fire dates on the timer's own schedule, not to the wall clock inside its callback.
        for (id, demo, _) in mounted {
            let first = try #require(firstDeadlines[id])
            let next = try #require(demo.nextTick)
            #expect(next > first, "\(id)")
        }
        let passive = try #require(passivePulse?.demo)
        #expect(akJourneyAX(passive).isEmpty)
        let pulse = passive.subviews.compactMap { $0 as? ShopPulseView }.first
        #expect(pulse?.layer?.sublayers?.first?.animation(forKey: "pulse") is CAKeyframeAnimation)
    }

    @Test(.timeLimit(.minutes(1)))
    func mountedBarDetailFadesWithoutExposingTheChartOrDetail() async throws {
        let demo = AKFirstRunDemoView(page: .songInfo, slide: try guidesClosureSlide(.songInfo, "songinfo-bar-select"),
                                      reduceMotion: { false }, foreground: { true })
        let window = guidesClosureHost(demo)
        defer { window.close() }
        demo.setActive(true)
        let initial = try #require(demo.selectedDetail)
        let value = demo.sampleParts
        var faded = false
        var revealed = false
        demo.playbackBoundary = { [weak demo] boundary in
            guard let demo, !revealed else { return }
            let detail = demo.selectedDetail
            let animation = detail?.layer?.animation(forKey: "guideSwap") as? CABasicAnimation
            #expect(akJourneyAX(demo).isEmpty)
            switch boundary {
            case .fadeOut:
                #expect(detail === initial && demo.sampleParts == value)
                #expect(animation?.fromValue as? Int == 1 && animation?.toValue as? Int == 0)
                faded = true
            case .fadeIn:
                #expect(faded && detail !== initial && demo.sampleParts != value)
                #expect(animation?.fromValue as? Int == 0 && animation?.toValue as? Int == 1)
                revealed = true
            case .tick: Issue.record("The selected detail changed without a fade")
            }
        }
        try await akJourneyAwait { revealed }
    }

    @Test(.timeLimit(.minutes(1)))
    func mountedBarSelectionAdvancesOnItsOwnTimerAndHoldsWhileInactive() async throws {
        var foreground = true
        let demo = AKFirstRunDemoView(
            page: .songInfo, slide: try guidesClosureSlide(.songInfo, "songinfo-bar-select"),
            reduceMotion: { false }, foreground: { foreground }
        )
        let window = guidesClosureHost(demo)
        defer { window.close() }
        let initial = demo.renderedSample
        let image = try nativeHostedImage(demo)
        #expect(demo.plays)
        let deadline = try #require(demo.nextTick)
        demo.refreshPlayback()
        #expect(demo.nextTick == deadline)
        try await akJourneyAwait { demo.renderedSample != initial }
        foreground = false
        demo.refreshPlayback()
        let advanced = try nativeHostedImage(demo)
        #expect(nativeHostedSignature(advanced) != nativeHostedSignature(image))
        #expect(akJourneyAX(demo).isEmpty)
        let committed = demo.renderedSample
        let sentinel = AKFirstRunDemoView(
            page: .songInfo, slide: try guidesClosureSlide(.songInfo, "songinfo-bar-select"),
            reduceMotion: { false }, foreground: { true }
        )
        let sentinelWindow = guidesClosureHost(sentinel)
        defer { sentinelWindow.close() }
        let sentinelInitial = sentinel.renderedSample
        #expect(!demo.plays)
        #expect(demo.nextTick == nil)
        try await akJourneyAwait { sentinel.renderedSample != sentinelInitial }
        #expect(demo.renderedSample == committed)
        let sentinelNext = sentinel.renderedSample
        foreground = true
        demo.setActive(false)
        #expect(!demo.plays)
        #expect(demo.nextTick == nil)
        try await akJourneyAwait { sentinel.renderedSample != sentinelNext }
        #expect(demo.renderedSample == committed)
        demo.setActive(true)
        #expect(demo.plays)
        try await akJourneyAwait { demo.renderedSample != committed }
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test(arguments: [
        (Instrument.lead, "StageKnight", "FretBlaze"),
        (.drums, "BeatLegend", "RhythmEdge"),
        (.bass, "LowTide", "RootNote"),
        (.proDrums, "ProPulse", "PedalPilot"),
    ])
    func rivalInstrumentAndDirectionRenderCanonicalNames(_ instrument: Instrument, _ above: String, _ below: String) throws {
        let demo = AKFirstRunDemoView(
            page: .rivals, slide: try guidesClosureSlide(.rivals, "rivals-instruments"),
            instruments: [instrument], reduceMotion: { false }, foreground: { true }
        )
        let window = guidesClosureHost(demo)
        defer { window.close() }
        #expect(demo.renderedRivals == [above, below])
        #expect(nativeHostedContent(try nativeHostedImage(demo)).nonBackgroundFraction > 0.01)
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test func catalogueReplacesRedactedRowsInEveryNativeSongDemo() async throws {
        let session = try await akJourneySession()
        let ids: [(FirstRunPageKey, String)] = [
            (.songs, "songs-song-list"), (.songs, "songs-icons"), (.songs, "songs-metadata"),
            (.songs, "songs-shop-highlight"), (.songs, "songs-new-in-shop"), (.songs, "songs-leaving-tomorrow"),
            (.statistics, "statistics-top-songs"), (.rivals, "rivals-detail"),
            (.suggestions, "suggestions-category-card"), (.shop, "shop-overview"),
            (.shop, "shop-highlighting"), (.shop, "shop-new-items"), (.shop, "shop-leaving-tomorrow"),
        ]
        var windows: [NSWindow] = []
        var demos: [AKFirstRunDemoView] = []
        var placeholders: [Int] = []
        var titlePixels: [[Int]] = []
        defer { windows.forEach { $0.close() } }
        for (page, id) in ids {
            let demo = AKFirstRunDemoView(
                page: page, slide: try guidesClosureSlide(page, id), session: session,
                reduceMotion: { false }, foreground: { true }
            )
            windows.append(guidesClosureHost(demo))
            demos.append(demo)
            #expect(demo.renderedSample.contains("placeholder:"), "\(id)")
            let rows = guidesClosureRows(demo)
            #expect(!rows.isEmpty, "\(id)")
            let image = try nativeHostedImage(demo)
            let content = nativeHostedContent(image)
            #expect(content.inkFraction > 0.0005 || content.nonBackgroundFraction > 0.05, "\(id): \(content)")
            placeholders.append(nativeHostedSignature(image))
            titlePixels.append(try rows.map { try guidesClosureTitlePixels(demo, $0, grid: id == "shop-overview") })
            #expect(akJourneyAX(demo).isEmpty, "\(id)")
        }
        let payload = try await session.catalog()
        let eligible = FirstRunDemoSongs.sessionPool(from: payload.catalog.songs)
        #expect(!eligible.isEmpty)
        try await akJourneyAwait { demos.allSatisfy { !$0.renderedSample.contains("placeholder:") } }
        for (index, demo) in demos.enumerated() {
            #expect(!demo.renderedSample.contains("placeholder:"), "\(ids[index].1)")
            #expect(eligible.contains { demo.renderedSample.contains($0.songId) }, "\(ids[index].1)")
            let rows = guidesClosureRows(demo)
            #expect(!rows.isEmpty && rows.count == min(titlePixels[index].count, eligible.count), "\(ids[index].1)")
            let image = try nativeHostedImage(demo)
            #expect(nativeHostedSignature(image) != placeholders[index], "\(ids[index].1)")
            #expect(nativeHostedContent(image).nonBackgroundFraction > 0.01, "\(ids[index].1)")
            let samples = demo.renderedSample.split(separator: "|")
            for (position, row) in rows.enumerated() {
                let sample = try #require(samples.indices.contains(position) ? samples[position] : nil)
                let title = try #require(eligible.first { sample.hasSuffix("\($0.songId):\($0.title)") })
                #expect(sample.hasSuffix("\(title.songId):\(title.title)"), "\(ids[index].1)")
                let painted = try guidesClosureTitlePixels(demo, row, grid: ids[index].1 == "shop-overview")
                #expect(painted != titlePixels[index][position], "\(ids[index].1), row \(position)")
            }
            let expected = eligible.filter { demo.renderedSample.contains("\($0.songId):\($0.title)") }
            #expect(!expected.isEmpty, "\(ids[index].1)")
            let probe = try nativeHostedTextRecognitionProbe()
            for (position, row) in rows.enumerated() {
                let sample = try #require(samples.indices.contains(position) ? samples[position] : nil)
                let title = try #require(expected.first { sample.hasSuffix("\($0.songId):\($0.title)") })
                #expect(try guidesClosureTitleMatches(demo, row, title.title, grid: ids[index].1 == "shop-overview") > 0.65,
                        "\(ids[index].1), row \(position): \(title.title)")
                guard probe.available else { continue }
                let rect = ids[index].1 == "shop-overview"
                    ? CGRect(x: row.frame.minX + 6, y: row.frame.minY + 2, width: row.bounds.width - 14, height: 19)
                    : CGRect(x: row.frame.minX + 62, y: row.frame.minY + 8, width: row.bounds.width - 70, height: 19)
                let titleImage = try nativeHostedImage(demo, in: rect)
                let titles = nativeHostedRecognizedLines(titleImage)
                let normalize: (String) -> String = { $0.filter(\.isLetter).lowercased() }
                #expect(titles.contains { normalize($0) == normalize(title.title) },
                        "\(ids[index].1), row \(position): \(titles), expected \(title.title)")
            }
            #expect(akJourneyAX(demo).isEmpty, "\(ids[index].1)")
        }
        let metadata = try #require(demos.first { $0.accessibilityIdentifier() == "fst.first-run.demo.songs-metadata" })
        let before = metadata.renderedSample
        metadata.tick()
        #expect(metadata.renderedSample != before)
        #expect(akJourneyAX(metadata).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [1.0, 2.0])
    func loadedStatisticsCarouselKeepsNarrationDotsAndActionsInOrder(_ scale: CGFloat) async throws {
        let session = try await akJourneySession()
        let payload = try await session.catalog()
        let extra = try JSONDecoder().decode([Song].self, from: Data("""
        [{"songId":"fixture-third","title":"Fixture Third","artist":"Synthetic Quartet","albumArt":"/__fixture__/art/pulse.png"},
         {"songId":"fixture-fourth","title":"Fixture Fourth","artist":"Synthetic Quartet","albumArt":"/__fixture__/art/orbit.png"}]
        """.utf8))
        session.applyCatalogPresentation(.init(
            catalog: SongsResponse(count: payload.catalog.songs.count + extra.count, currentSeason: payload.catalog.currentSeason,
                                   songs: payload.catalog.songs + extra),
            publicationId: payload.publicationId, observedPublicationId: payload.observedPublicationId, isStale: payload.isStale
        ))
        let slide = try guidesClosureSlide(.statistics, "statistics-top-songs")
        let other = try guidesClosureSlide(.statistics, "statistics-select-profile")
        let sheet = AKFirstRunSheetController(
            page: .statistics, slides: [slide, other], context: guidesClosureContext(session),
            textScale: scale, reduceMotion: { false }, foreground: { true }
        )
        let window = akJourneyWindow(sheet, size: CGSize(width: 520, height: 680))
        defer { sheet.onSheetClose = nil; window.close() }
        let demo = try #require(sheet.demo)
        try await akJourneyAwait { !demo.renderedSample.contains("placeholder:") }
        let title = try #require(guidesClosureView("fst.first-run.slide.title", in: sheet.view) as? NSTextField)
        let detail = try #require(guidesClosureView("fst.first-run.slide.description", in: sheet.view) as? NSTextField)
        let dots = try #require(guidesClosureView("fst.first-run.dots", in: sheet.view))
        let next = try #require(guidesClosureView("fst.first-run.next", in: sheet.view) as? NSButton)
        let close = try #require(guidesClosureView("fst.first-run.close", in: sheet.view) as? NSButton)
        let nodes = akJourneyAX(sheet.view, includeSubviews: false).filter(\.isElement)
        let narration = nodes.filter { ["fst.first-run.slide.title", "fst.first-run.slide.description",
                                         "fst.first-run.dots", "fst.first-run.next", "fst.first-run.close"].contains($0.id) }
        let indexes = [title, detail, dots, next, close].compactMap { view in
            nodes.firstIndex { $0.id == view.accessibilityIdentifier() }
        }
        #expect(indexes.count == 5 && indexes == indexes.sorted())
        #expect(narration.filter { $0.id == "fst.first-run.slide.title" }.map(\.name) == [slide.title])
        #expect(narration.filter { $0.id == "fst.first-run.slide.description" }.map(\.name) == [FirstRunCopy.mac(slide.description)])
        #expect(dots.accessibilityValue() as? String == "1 of 2")
        #expect(next.accessibilityLabel() == "Next" && close.accessibilityLabel() == "Close")
        #expect(akJourneyAX(demo).isEmpty)
        let forbidden = ["Placeholder", "Synthetic Quartet"] + payload.catalog.songs.map(\.title) + extra.map(\.title)
        #expect(!nodes.contains { node in forbidden.contains { node.name.contains($0) || node.value.contains($0) } })
        let before = title.frame
        let songs = demo.renderedSample
        var faded = false
        var revealed = false
        demo.playbackBoundary = { [weak demo, weak sheet] boundary in
            guard let demo, let sheet, !revealed else { return }
            #expect(akJourneyAX(demo).isEmpty)
            #expect(akJourneyReachableAX(sheet.view).filter { ["fst.first-run.slide.title", "fst.first-run.slide.description",
                "fst.first-run.dots", "fst.first-run.next", "fst.first-run.close"].contains($0.id) } == narration)
            switch boundary {
            case .fadeOut:
                #expect(demo.renderedSample == songs)
                faded = true
            case .fadeIn:
                #expect(faded && demo.renderedSample != songs)
                revealed = true
            case .tick: Issue.record("The song sample changed without a fade")
            }
        }
        try await akJourneyAwait { revealed }
        #expect(akJourneyAX(demo).isEmpty)
        #expect(akJourneyAX(sheet.view, includeSubviews: false).filter(\.isElement)
            .filter { ["fst.first-run.slide.title", "fst.first-run.slide.description",
                        "fst.first-run.dots", "fst.first-run.next", "fst.first-run.close"].contains($0.id) } == narration)
        #expect(title.frame == before)
        let after = akJourneyAX(sheet.view, includeSubviews: false).filter(\.isElement)
        #expect(after.filter { ["fst.first-run.slide.title", "fst.first-run.slide.description",
                                "fst.first-run.dots", "fst.first-run.next", "fst.first-run.close"].contains($0.id) } == narration)
        #expect(!after.contains { node in forbidden.contains { node.name.contains($0) || node.value.contains($0) } })
        #expect(akJourneyAX(demo).isEmpty)
        #expect(next.frame.height >= 28 && next.frame.width >= 120)
        #expect(sheet.view.bounds.contains(next.convert(next.bounds, to: sheet.view)))
        #expect(sheet.view.bounds.contains(close.convert(close.bounds, to: sheet.view)))
        if scale > 1 {
            let scroll = try #require(sheet.view.subviews.flatMap(\.subviews).first { $0 is NSScrollView } as? NSScrollView)
            let document = try #require(scroll.documentView)
            #expect(document.bounds.height > scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.bounds.height - scroll.contentView.bounds.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
            #expect(scroll.contentView.bounds.minY > 0)
            #expect(akJourneyAX(demo).isEmpty)
            let scrolled = akJourneyAX(sheet.view, includeSubviews: false).filter(\.isElement)
            #expect(scrolled.contains { $0.id == "fst.first-run.slide.title" && $0.name == slide.title })
            #expect(scrolled.contains { $0.id == "fst.first-run.slide.description" && $0.name == FirstRunCopy.mac(slide.description) })
            #expect(!scrolled.contains { node in forbidden.contains { node.name.contains($0) || node.value.contains($0) } })
            #expect(sheet.view.bounds.contains(next.convert(next.bounds, to: sheet.view)))
        }
        try akJourneyPress(next)
        #expect(sheet.index == 1)
        #expect(guidesClosureView("fst.first-run.done", in: sheet.view) != nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func mountedSuggestionsGlideOnTheirOwnTimerAndStayDecorative() async throws {
        var foreground = true
        let demo = AKFirstRunDemoView(
            page: .suggestions, slide: try guidesClosureSlide(.suggestions, "suggestions-infinite-scroll"),
            reduceMotion: { false }, foreground: { foreground }, hardEdges: { false }
        )
        let window = guidesClosureHost(demo)
        defer { window.close() }
        let initial = demo.renderedSample
        let image = try nativeHostedImage(demo)
        #expect(demo.plays)
        try await akJourneyAwait { (try? guidesClosureOffset(demo)) ?? -1 >= 30 }
        foreground = false
        demo.refreshPlayback()
        #expect(demo.renderedSample != initial)
        let advanced = try nativeHostedImage(demo)
        #expect(nativeHostedSignature(advanced) != nativeHostedSignature(image))
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test(arguments: ["system transparency", "app transparency", "system contrast", "app contrast"])
    func suggestionsGlideAndHardEdgesAreNativeAndDecorative(_ source: String) throws {
        var systemTransparency = false
        var appTransparency = false
        var systemContrast = false
        var appContrast = false
        let demo = AKFirstRunDemoView(
            page: .suggestions, slide: try guidesClosureSlide(.suggestions, "suggestions-infinite-scroll"),
            reduceMotion: { false }, foreground: { true },
            hardEdges: { systemTransparency || appTransparency || systemContrast || appContrast }
        )
        let window = guidesClosureHost(demo)
        defer { window.close() }
        let initial = demo.renderedSample
        for _ in 0..<3 { demo.tick() }
        #expect(demo.renderedSample != initial)
        let soft = try nativeHostedImage(demo)
        switch source {
        case "system transparency": systemTransparency = true
        case "app transparency": appTransparency = true
        case "system contrast": systemContrast = true
        default: appContrast = true
        }
        demo.refreshPlayback()
        let held = demo.renderedSample
        let hardImage = try nativeHostedImage(demo)
        #expect(nativeHostedSignature(hardImage) != nativeHostedSignature(soft), "\(source)")
        demo.tick()
        #expect(demo.renderedSample == held)
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)), arguments: ["system transparency", "app transparency", "system contrast", "app contrast"])
    func mountedSuggestionsHardEdgesRemoveOnlyTheBottomFade(_ source: String) async throws {
        var foreground = false
        var systemTransparency = false
        var appTransparency = false
        var systemContrast = false
        var appContrast = false
        func hard(_ enabled: Bool) {
            switch source {
            case "system transparency": systemTransparency = enabled
            case "app transparency": appTransparency = enabled
            case "system contrast": systemContrast = enabled
            default: appContrast = enabled
            }
        }
        let demo = AKFirstRunDemoView(
            page: .suggestions, slide: try guidesClosureSlide(.suggestions, "suggestions-infinite-scroll"),
            reduceMotion: { false }, foreground: { foreground },
            hardEdges: { systemTransparency || appTransparency || systemContrast || appContrast }
        )
        let window = guidesClosureHost(demo)
        defer { window.close() }
        let top = try guidesClosureSuggestionsBand(demo, bottom: false)
        let resting = try guidesClosureOffset(demo)
        #expect(resting == 0, "\(source)")
        hard(true)
        demo.refreshPlayback()
        let hardTop = try guidesClosureSuggestionsBand(demo, bottom: false)
        let heldAtRest = try guidesClosureOffset(demo)
        #expect(hardTop == top, "\(source)")
        #expect(heldAtRest == resting, "\(source)")
        hard(false)
        foreground = true
        demo.refreshPlayback()
        // Each 36 pt card has a 12 pt gap. Only compare pixels while a card straddles the edge.
        func crossesBottom(_ offset: Double) -> Bool {
            (8...32).contains(offset) || (56...80).contains(offset)
        }
        try await akJourneyAwait {
            crossesBottom((try? guidesClosureOffset(demo)) ?? -1)
        }
        foreground = false
        demo.refreshPlayback()
        let held = try guidesClosureOffset(demo)
        #expect(crossesBottom(held), "\(source): \(held)")
        let bottom = try guidesClosureSuggestionsBand(demo, bottom: true)
        hard(true)
        demo.refreshPlayback()
        let hardOffset = try guidesClosureOffset(demo)
        let hardBottom = try guidesClosureSuggestionsBand(demo, bottom: true)
        #expect(hardOffset == held, "\(source)")
        #expect(hardBottom != bottom, "\(source)")
        #expect(akJourneyAX(demo).isEmpty, "\(source)")
    }

    @Test(arguments: ["songs-sort", "songs-navigation", "songs-filter"])
    func songsControlIllustrationsPaintNativeSymbolsWithoutActions(_ id: String) throws {
        let demo = AKFirstRunDemoView(page: .songs, slide: try guidesClosureSlide(.songs, id))
        let window = guidesClosureHost(demo)
        defer { window.close() }
        #expect(nativeHostedContent(try nativeHostedImage(demo)).inkFraction > 0)
        #expect(demo.renderedSample == (id == "songs-sort" ? "native-sort" : id == "songs-navigation" ? "native-sidebar" : "native-filter"))
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test(arguments: ["songs-shop-highlight", "songs-new-in-shop", "songs-leaving-tomorrow"])
    func nativeShopPulseRunsOnlyOnActiveSlidesWithoutAnAccessibilityElement(_ id: String) throws {
        var motion = false
        let demo = AKFirstRunDemoView(
            page: .songs, slide: try guidesClosureSlide(.songs, id),
            reduceMotion: { motion }, foreground: { true }
        )
        let window = guidesClosureHost(demo)
        defer { window.close() }
        let pulse = try #require(demo.subviews.compactMap { $0 as? ShopPulseView }.first)
        let shape = try #require(pulse.layer?.sublayers?.first)
        #expect(shape.borderWidth == FirstRunPulse.lineWidth && shape.borderColor != nil)
        #expect(shape.animation(forKey: "pulse") is CAKeyframeAnimation)
        #expect(akJourneyAX(demo).isEmpty)
        demo.setActive(false)
        #expect(shape.animation(forKey: "pulse") == nil && shape.opacity == 0.6)
        demo.setActive(true)
        #expect(shape.animation(forKey: "pulse") is CAKeyframeAnimation)
        motion = true
        demo.refreshPlayback()
        #expect(shape.animation(forKey: "pulse") == nil && shape.opacity == 0.6)
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test func nativeGuideWorkspaceNotificationRechecksPlaybackWithoutMovingAnEligibleDeadline() throws {
        var motion = false
        let demo = AKFirstRunDemoView(
            page: .songInfo, slide: try guidesClosureSlide(.songInfo, "songinfo-bar-select"),
            reduceMotion: { motion }, foreground: { true }
        )
        let window = guidesClosureHost(demo)
        defer { window.close() }
        demo.setActive(true)
        let deadline = try #require(demo.nextTick)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        #expect(demo.nextTick == deadline)
        motion = true
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        #expect(!demo.plays && demo.nextTick == nil)
        motion = false
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        #expect(demo.plays && demo.nextTick != nil)
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test func nativeGuideRivalGroupsSwapTheirOwnDirectionAndCompeteHubKeepsItsPhases() throws {
        for (page, id, count) in [(FirstRunPageKey.rivals, "rivals-overview", 3), (.compete, "compete-rivals", 2)] {
            let demo = AKFirstRunDemoView(page: page, slide: try guidesClosureSlide(page, id),
                                          reduceMotion: { false }, foreground: { true })
            let window = guidesClosureHost(demo)
            defer { window.close() }
            let initial = demo.renderedSample
            #expect(demo.sampleParts.filter { $0 == "Above You" }.count == 1)
            #expect(demo.sampleParts.filter { $0 == "Below You" }.count == 1)
            #expect(demo.sampleParts.count == 2 + 2 * count)
            let before = try nativeHostedSignature(nativeHostedImage(demo))
            demo.tick()
            #expect(demo.renderedSample != initial)
            #expect(demo.sampleState.contains("group:1"))
            #expect(demo.sampleParts.filter { $0 == "Below You" }.count == 1)
            #expect(try nativeHostedSignature(nativeHostedImage(demo)) != before)
            demo.tick()
            #expect(demo.sampleState.contains("group:0"))
            #expect(akJourneyAX(demo).isEmpty)
        }
        let demo = AKFirstRunDemoView(page: .compete, slide: try guidesClosureSlide(.compete, "compete-hub"),
                                      reduceMotion: { false }, foreground: { true })
        let window = guidesClosureHost(demo)
        defer { window.close() }
        #expect(demo.renderedSample.hasPrefix("leaderboard:"))
        #expect(demo.sampleParts.contains("You"))
        demo.tick()
        #expect(demo.renderedSample.hasPrefix("rivals:Above You:"))
        #expect(demo.sampleParts.contains("Below You"))
        demo.tick()
        #expect(demo.renderedSample.hasPrefix("leaderboard:"))
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test func nativeGuideMetricOrderAndShopRowPhasesAreDecorativeAndDistinct() throws {
        let metric = AKFirstRunDemoView(page: .leaderboards, slide: try guidesClosureSlide(.leaderboards, "leaderboards-experimental-metrics"),
                                        reduceMotion: { false }, foreground: { true })
        let metricWindow = guidesClosureHost(metric)
        defer { metricWindow.close() }
        #expect(metric.sampleParts == ["Rank By", "adjusted", "weighted", "fcrate", "maxscore", "Choose how players are ranked."])
        #expect(metric.sampleState == "adjusted")
        let before = try nativeHostedSignature(nativeHostedImage(metric))
        metric.tick()
        #expect(metric.sampleState == "weighted")
        #expect(try nativeHostedSignature(nativeHostedImage(metric)) != before)
        #expect(metric.sampleControls.compactMap { $0 as? NSButton }.filter { $0.state == .on }.count == 1)
        #expect(akJourneyAX(metric).isEmpty)

        for (page, id, phases) in [
            (FirstRunPageKey.songs, "songs-shop-highlight", ["inShop", "plain", "inShop"]),
            (.songs, "songs-new-in-shop", ["new", "inShop", "plain"]),
            (.songs, "songs-leaving-tomorrow", ["leavingTomorrow", "inShop", "plain"]),
            (.shop, "shop-highlighting", ["inShop", "plain", "inShop", "plain"]),
            (.shop, "shop-new-items", ["new", "inShop", "plain", "new"]),
            (.shop, "shop-leaving-tomorrow", ["leavingTomorrow", "inShop", "plain", "leavingTomorrow"]),
        ] {
            let demo = AKFirstRunDemoView(page: page, slide: try guidesClosureSlide(page, id),
                                          reduceMotion: { true }, foreground: { true })
            let window = guidesClosureHost(demo)
            defer { window.close() }
            let samples = demo.sampleState.split(separator: "|").map(String.init)
            #expect(samples.count == phases.count)
            for (index, phase) in phases.enumerated() {
                #expect(samples[index].contains(":\(phase)"), "\(id): \(samples)")
            }
            #expect(akJourneyAX(demo).isEmpty)
        }
    }

    @Test func nativeGuideSwapAndEntranceUseTheWebFadeDurationsAndSettleForMotion() throws {
        var motion = false
        let demo = AKFirstRunDemoView(page: .rivals, slide: try guidesClosureSlide(.rivals, "rivals-overview"),
                                      reduceMotion: { motion }, foreground: { true })
        let window = guidesClosureHost(demo)
        defer { window.close() }
        demo.setActive(true)
        let specimen = try #require(demo.subviews.first { $0.subviews.contains(where: { $0.accessibilityIdentifier() == "above" }) })
        let heading = try #require(specimen.subviews.first { $0.accessibilityIdentifier() == "above" })
        let entrance = try #require(heading.layer?.animation(forKey: "guideEntrance") as? CABasicAnimation)
        #expect(entrance.duration == FirstRunMotion.entranceSeconds)
        #expect(entrance.beginTime > 0)
        let below = try #require(specimen.subviews.first { $0.accessibilityIdentifier() == "below" })
        let later = try #require(below.layer?.animation(forKey: "guideEntrance") as? CABasicAnimation)
        #expect(abs(later.beginTime - entrance.beginTime - 4 * FirstRunMotion.staggerSeconds) < 0.01)
        demo.tick()
        let row = try #require(specimen.subviews.first { $0.accessibilityIdentifier().hasPrefix("rival.") })
        let swap = try #require(row.layer?.animation(forKey: "guideSwap") as? CABasicAnimation)
        #expect(swap.duration == FirstRunDemoTiming.fadeSeconds)
        #expect(swap.fromValue as? Int == 0 && swap.toValue as? Int == 1)
        motion = true
        demo.refreshPlayback()
        #expect(row.layer?.animation(forKey: "guideSwap") == nil)
        #expect(akJourneyAX(demo).isEmpty)
    }

    @Test func yourRankEntranceIsAtRestUnderReduceMotionAndFadesOtherwise() async throws {
        let slide = try guidesClosureSlide(.leaderboards, "leaderboards-your-rank")
        let session = try await akJourneySession()
        for motion in [true, false] {
            let sheet = AKFirstRunSheetController(
                page: .leaderboards, slides: [slide], context: guidesClosureContext(session),
                reduceMotion: { motion }
            )
            sheet.loadView()
            let title = try #require(guidesClosureView("fst.first-run.slide.title", in: sheet.view) as? NSTextField)
            let detail = try #require(guidesClosureView("fst.first-run.slide.description", in: sheet.view) as? NSTextField)
            for view in [title, detail] {
                let fade = view.layer?.animation(forKey: "guideEntrance") as? CABasicAnimation
                if motion {
                    #expect(fade == nil)
                    #expect(view.alphaValue == 1)
                } else {
                    #expect(fade?.duration == FirstRunMotion.entranceSeconds)
                    #expect(fade?.fromValue as? Int == 0 && fade?.toValue as? Int == 1)
                }
            }
            #expect(title.stringValue == slide.title)
            #expect(detail.stringValue == FirstRunCopy.mac(slide.description))
            let window = akJourneyWindow(sheet, size: CGSize(width: 520, height: 680))
            defer { sheet.onSheetClose = nil; window.close() }
            #expect(akJourneyAX(sheet.view).contains { $0.id == "fst.first-run.slide.title" && $0.name == slide.title })
        }
    }

    @Test func yourRankIllustrationUsesAFlushSelectedBand() throws {
        let demo = AKFirstRunDemoView(page: .leaderboards, slide: try guidesClosureSlide(.leaderboards, "leaderboards-your-rank"))
        let window = guidesClosureHost(demo)
        defer { window.close() }
        let selected = try nativeHostedImage(demo, in: CGRect(x: 28, y: 135, width: 4, height: 8))
        let unselected = try nativeHostedImage(demo, in: CGRect(x: 28, y: 97, width: 4, height: 8))
        func average(_ image: CGImage) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
            var count = 0
            var sum = (r: 0.0, g: 0.0, b: 0.0)
            nativeHostedForEachSample(image) { r, g, b in
                sum.r += r; sum.g += g; sum.b += b; count += 1
            }
            return (sum.r / CGFloat(max(1, count)), sum.g / CGFloat(max(1, count)), sum.b / CGFloat(max(1, count)))
        }
        let band = average(selected)
        let plain = average(unselected)
        #expect(band.r > band.g + 0.08 && band.b > band.g + 0.08)
        #expect(abs(plain.r - plain.g) < 0.05 && abs(plain.b - plain.g) < 0.05)
        let image = try nativeHostedImage(demo)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let scale = CGFloat(image.height) / demo.bounds.height
        func bandAt(_ x: CGFloat, _ y: Int) -> Bool {
            guard let color = bitmap.colorAt(x: Int(x * scale), y: Int((CGFloat(y) + 0.5) * scale)) else { return false }
            return color.redComponent - color.greenComponent > 0.08
                && color.blueComponent - color.greenComponent > 0.08
                && max(color.redComponent, color.greenComponent, color.blueComponent) < 0.5
        }
        func run(_ x: CGFloat, through y: Int) -> ClosedRange<Int>? {
            guard bandAt(x, y) else { return nil }
            var top = y, bottom = y
            while top > 0 && bandAt(x, top - 1) { top -= 1 }
            while bottom < Int(demo.bounds.height) - 1 && bandAt(x, bottom + 1) { bottom += 1 }
            return top...bottom
        }
        let centerX = demo.bounds.midX
        let centerY = try #require((100..<180).first { bandAt(centerX, $0) })
        let center = try #require(run(centerX, through: centerY))
        #expect(center.count >= 28)
        for x in [CGFloat(27), demo.bounds.width - 27] {
            let edge = try #require(run(x, through: (center.lowerBound + center.upperBound) / 2))
            #expect(abs(edge.lowerBound - center.lowerBound) <= 1, "x \(x): \(edge) vs \(center)")
            #expect(abs(edge.upperBound - center.upperBound) <= 1, "x \(x): \(edge) vs \(center)")
        }
        #expect(akJourneyAX(demo).isEmpty)
    }
}
#endif
