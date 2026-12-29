import XCTest

/// Song Detail in the UIKit port (`UIKit/Features/SongDetail`), reached through the
/// Debug-only `FST_UIKIT_DEBUG_SONGDETAIL` hook (so it does not depend on the Songs list; on the
/// SwiftUI app, which has no hook, every test skips). The backdrop test needs the UIKit app's
/// background probe (`FST_DEBUG_BACKGROUND_PROBE`, see ``UKBackgroundJourneyTests``) and skips
/// on the SwiftUI app; the page tests run on both apps, so a port difference shows up as a
/// failure on one of them only.
///
/// Run with `python3 tools/ios_sim.py uitest --app uikit --only UKSongDetailJourneyTests`.
final class UKSongDetailJourneyTests: XCTestCase {
    private static let safeAreaProbeID = "fst.song-detail.debug.safe-area"

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    @MainActor
    private func openSongDetail(
        _ env: [String: String] = [:], contentSize: String? = nil
    ) throws -> XCUIApplication {
        var environment = [
            "FST_API_BASE_URL": "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_BACKGROUND_PROBE": "1",
            "FST_UIKIT_DEBUG_SONGDETAIL": "fixture-pulse",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
        ]
        environment.merge(env) { $1 }
        let app = FestivalApp.makeApp(environment)
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
        }
        app.launch()
        let hero = app.descendants(matching: .any)["fst.song-detail.hero-title"]
        try XCTSkipUnless(
            hero.waitForExistence(timeout: FestivalApp.budget(25)), "Song Detail did not open (no debug hook in this app?)"
        )
        return app
    }

    @MainActor
    private func probeState(_ app: XCUIApplication) throws -> [String: String] {
        let probe = app.descendants(matching: .any)["fst.debug.backgroundProbe"]
        try XCTSkipUnless(probe.waitForExistence(timeout: 10), "This app has no background probe.")
        let value = (probe.value as? String) ?? ""
        return Dictionary(uniqueKeysWithValues: value.split(separator: ";").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        })
    }

    /// Arms or releases the plain Shop fixture used by the Song Detail first-load journey.
    ///
    /// - Parameter phase: `hold` before launch or `release` once the loading geometry is recorded.
    private static func setShopHold(_ phase: String) async throws {
        var url = try XCTUnwrap(URLComponents(string: SongsUITestSupport.fixtureURL))
        guard url.scheme == "http", url.host == "127.0.0.1" || url.host == "localhost" else {
            throw XCTSkip("The Shop hold requires a loopback fixture")
        }
        url.path = "/__fixture__/hold-shop"
        url.queryItems = [URLQueryItem(name: "phase", value: phase)]
        let request = URLRequest(url: try XCTUnwrap(url.url), timeoutInterval: 5)
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: data)["phase"], phase)
    }

    // MARK: - Journeys

    /// Shop, Paths and Quick Links share one slab-iPhone header cluster, with Profile
    /// separated by the account spacer.
    @MainActor
    func testSlabPhoneSongToolsShareHeaderCluster() throws {
        let deviceName = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.name
        try XCTSkipIf(
            UIDevice.current.userInterfaceIdiom != .phone || deviceName.contains("Duo"),
            "Slab iPhone only"
        )
        let app = try openSongDetail()
        defer { app.terminate() }
        let bar = app.navigationBars.firstMatch
        let ids = ["fst.song-detail.shop", "fst.song-detail.paths", "fst.quick-links.open"]
        let tools = ids.map { bar.descendants(matching: .any)[$0] }
        for (id, tool) in zip(ids, tools) {
            XCTAssertTrue(tool.waitForExistence(timeout: FestivalApp.budget(10)), "\(id) missing from header")
            XCTAssertTrue(tool.isHittable)
            XCTAssertGreaterThanOrEqual(tool.frame.width, 36)
            XCTAssertGreaterThanOrEqual(tool.frame.height, 36)
        }
        for (left, right) in zip(tools, tools.dropFirst()) {
            XCTAssertLessThanOrEqual(right.frame.minX - left.frame.maxX, 16)
        }
        let profile = bar.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        let innerGap = zip(tools, tools.dropFirst()).map { $1.frame.minX - $0.frame.maxX }.max() ?? 0
        let accountGap = profile.frame.minX - tools[2].frame.maxX
        XCTAssertGreaterThan(accountGap, innerGap)

        tools[2].tap()
        let row = FestivalApp.quickLinkRow("intensity", label: "Intensity", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
    }

    #if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
    @MainActor
    private func debugRectValue(_ value: String?) throws -> CGRect {
        let pairs = try XCTUnwrap(value).split(separator: ";").compactMap { pair -> (String, String)? in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }
        let values = Dictionary(uniqueKeysWithValues: pairs)
        return CGRect(
            x: try XCTUnwrap(Double(values["x"] ?? "")),
            y: try XCTUnwrap(Double(values["y"] ?? "")),
            width: try XCTUnwrap(Double(values["width"] ?? "")),
            height: try XCTUnwrap(Double(values["height"] ?? ""))
        )
    }

    /// The unfolded Duo keeps its held first load inside the physical inner page region.
    @MainActor
    func testFirstLoadSpinnerUsesPhysicalUnfoldedDuoPageRegion() async throws {
        try await assertFirstLoadSpinnerUsesPhysicalDuoPageRegion(
            angle: .pi, size: CGSize(width: 951, height: 669), phase: "inner-landscape",
            requiresAsymmetricVerticalInsets: true
        )
    }

    /// The folded Duo keeps its held first load inside the physical cover page region.
    @MainActor
    func testFirstLoadSpinnerUsesPhysicalFoldedDuoPageRegion() async throws {
        try await assertFirstLoadSpinnerUsesPhysicalDuoPageRegion(
            angle: 0, size: CGSize(width: 466, height: 678), phase: "cover",
            requiresAsymmetricVerticalInsets: false
        )
    }

    /// Rotating a loaded Song Detail page must use the same card and score-row widths as
    /// starting in portrait, without leaving the page or losing the named score row.
    @MainActor
    func testPhysicalDuoSongDetailRowsRefitAfterRotation() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the loopback fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        let fixture = ["FST_API_BASE_URL": SongsUITestSupport.fixtureURL, "FST_DEBUG_STILL_BACKGROUND": "1"]
        let contentSize = UIContentSizeCategory.large.rawValue

        func measure(_ app: XCUIApplication, size: CGSize, phase: String) throws -> [CGRect] {
            let window = app.windows.firstMatch
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                abs(window.frame.width - size.width) < 1 && abs(window.frame.height - size.height) < 1
                    && abs(hinge.angle - .pi) < 0.05
            }, "\(phase): expected the physical \(size) inner display, got \(window.frame) at \(hinge.angle)")

            let elements = app.descendants(matching: .any)
            let lead = elements["fst.song-detail.card-header.Solo_Guitar"]
            let bass = elements["fst.song-detail.card-header.Solo_Bass"]
            let row = app.buttons["fst.song-detail.preview-row.Solo_Guitar.fixture-player-1"]
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            let scroll = app.scrollViews["fst.song-detail.scroll"]
            for _ in 0..<2 where !row.isHittable { scroll.swipeUp(velocity: .slow) }
            SongsUITestSupport.waitUntilFrameSettles(row)
            XCTAssertTrue(row.isHittable)
            XCTAssertTrue(lead.exists && bass.exists)
            XCTAssertTrue(lead.label.contains("Lead") && bass.label.contains("Bass"))
            XCTAssertTrue(row.label.contains("Fixture Player 1"))
            let expectedOrder = [lead.identifier, row.identifier, bass.identifier]
            var order: [String] = []
            func walk(_ node: XCUIElementSnapshot) {
                if expectedOrder.contains(node.identifier) { order.append(node.identifier) }
                node.children.forEach(walk)
            }
            walk(try app.snapshot())
            XCTAssertEqual(order, expectedOrder)
            let frames = [lead.frame, bass.frame, row.frame]
            let evidence = XCTAttachment(string: "\(phase): window=\(window.frame); lead/bass/score=\(frames)")
            evidence.name = "song-detail-duo-\(phase)-geometry"
            evidence.lifetime = .keepAlways
            add(evidence)
            SongsUITestSupport.record(app, name: "song-detail-duo-\(phase)")
            return frames
        }

        device.orientation = .portrait
        hinge.angle = .pi
        let rotating = try openSongDetail(fixture, contentSize: contentSize)
        defer { rotating.terminate() }
        let landscape = try measure(rotating, size: CGSize(width: 951, height: 669), phase: "landscape")
        XCTAssertEqual(landscape[0].minY, landscape[1].minY, accuracy: 1)
        XCTAssertLessThanOrEqual(landscape[0].maxX, landscape[1].minX)
        device.orientation = .landscapeLeft
        let portraitSize = CGSize(width: 669, height: 951)
        let rotated = try measure(rotating, size: portraitSize, phase: "rotated-portrait")
        rotating.terminate()

        let fresh = try openSongDetail(fixture, contentSize: contentSize)
        defer { fresh.terminate() }
        let portrait = try measure(fresh, size: portraitSize, phase: "fresh-portrait")
        // Portrait is wide enough for the same two columns (`WideColumns`), in narrower cards.
        XCTAssertEqual(portrait[0].minY, portrait[1].minY, accuracy: 1, "Portrait must keep two columns")
        XCTAssertLessThanOrEqual(portrait[0].maxX, portrait[1].minX)
        XCTAssertLessThan(portrait[2].width, landscape[2].width)
        for (rotatedFrame, freshFrame) in zip(rotated, portrait) {
            XCTAssertEqual(rotatedFrame.minX, freshFrame.minX, accuracy: 1)
            XCTAssertEqual(rotatedFrame.width, freshFrame.width, accuracy: 1)
            XCTAssertEqual(rotatedFrame.height, freshFrame.height, accuracy: 1)
        }
        XCTAssertEqual(rotated[0].minY, rotated[1].minY, accuracy: 1, "Rotation must keep the cards side by side")
    }

    /// Checks one held first load against the named page chrome on a physical Duo display.
    ///
    /// - Parameters:
    ///   - angle: Physical hinge angle in radians.
    ///   - size: Expected live window in points.
    ///   - phase: Result-bundle attachment label.
    ///   - requiresAsymmetricVerticalInsets: Whether this physical window must prove
    ///     that top and bottom safe-area treatment differ.
    @MainActor
    private func assertFirstLoadSpinnerUsesPhysicalDuoPageRegion(
        angle: CGFloat, size: CGSize, phase: String, requiresAsymmetricVerticalInsets: Bool
    ) async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the loopback fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        try await Self.setShopHold("hold")
        addTeardownBlock { try await Self.setShopHold("release") }

        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge, "The Duo simulator has no XCUIHinge")
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_UIKIT_DEBUG_SONGDETAIL": "fixture-pulse",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_SONG_DETAIL_SAFE_AREA": "1",
        ])
        defer {
            app.terminate()
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }

        device.orientation = .portrait
        hinge.angle = angle
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            abs(hinge.angle - angle) < 0.05
                && abs(window.frame.width - size.width) < 1
                && abs(window.frame.height - size.height) < 1
        }, "Expected the physical \(size.width)x\(size.height) window, got \(window.frame) at \(hinge.angle) rad")

        let loading = app.activityIndicators.matching(identifier: "fst.song-detail.loading")
        let spinner = loading.firstMatch
        XCTAssertTrue(spinner.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertEqual(loading.count, 1, "Song Detail exposes one busy indicator")
        let snapshot = try spinner.snapshot()
        XCTAssertEqual(snapshot.elementType, .activityIndicator)
        XCTAssertEqual(snapshot.label, "Loading Fixture Pulse")
        XCTAssertEqual(snapshot.frame.width, 48, accuracy: 1)
        XCTAssertEqual(snapshot.frame.height, 48, accuracy: 1)

        let heldSpinnerFrame = snapshot.frame
        let probes = app.descendants(matching: .any)
            .matching(identifier: Self.safeAreaProbeID)
        XCTAssertEqual(probes.count, 1, "Song Detail exposes one held-load safe-area probe")
        let probe = probes.firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 5), "The page safe-area probe is missing")
        let safeRegion = probe.frame
        let reportedRegion = try debugRectValue(probe.value as? String)
        XCTAssertEqual(safeRegion.minX, reportedRegion.minX, accuracy: 0.001)
        XCTAssertEqual(safeRegion.minY, reportedRegion.minY, accuracy: 0.001)
        XCTAssertEqual(safeRegion.width, reportedRegion.width, accuracy: 0.001)
        XCTAssertEqual(safeRegion.height, reportedRegion.height, accuracy: 0.001)
        XCTAssertFalse(safeRegion.isEmpty, "The page controller did not yield a safe area")
        XCTAssertLessThan(safeRegion.width, window.frame.width, "The page safe area includes the native rail")
        let topInset = safeRegion.minY - window.frame.minY
        let bottomInset = window.frame.maxY - safeRegion.maxY
        if requiresAsymmetricVerticalInsets {
            XCTAssertGreaterThan(
                abs(topInset - bottomInset), 1,
                "The physical inner window must exercise asymmetric vertical safe-area insets"
            )
        }
        for identifier in ["fst.shell.notifications", "fst.shell.profile"] {
            let railControl = app.buttons.matching(identifier: identifier).firstMatch
            XCTAssertTrue(railControl.waitForExistence(timeout: 5), "\(identifier) is missing from the rail")
            XCTAssertFalse(
                safeRegion.intersects(railControl.frame),
                "The measured page region intersects \(identifier): \(safeRegion) / \(railControl.frame)"
            )
        }
        XCTAssertEqual(heldSpinnerFrame.midX, safeRegion.midX, accuracy: 0.01)
        XCTAssertEqual(heldSpinnerFrame.midY, safeRegion.midY, accuracy: 0.01)
        let held = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        held.name = "song-detail-first-load-\(phase)-held"
        held.lifetime = .keepAlways
        add(held)

        try await Self.setShopHold("release")
        let hero = app.descendants(matching: .any)["fst.song-detail.hero-title"]
        XCTAssertTrue(hero.waitForExistence(timeout: FestivalApp.budget(20)), "Song Detail did not load after release")
        XCTAssertTrue(spinner.waitForNonExistence(timeout: 10), "The held first-load indicator remained after release")
        try assertHeroStartsAtPageTop(hero, in: app)
        let geometry = XCTAttachment(string:
            "\(phase): angle \(hinge.angle); window \(window.frame); safe-area \(safeRegion); "
                + "reported \(reportedRegion); held-spinner \(heldSpinnerFrame)"
        )
        geometry.name = "song-detail-first-load-\(phase)-geometry"
        geometry.lifetime = .keepAlways
        add(geometry)
        let released = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        released.name = "song-detail-first-load-\(phase)-released"
        released.lifetime = .keepAlways
        add(released)
    }
    #endif

    /// Pushing a song takes its cover as the backdrop; popping returns to the carousel, which
    /// resumes without the loader or the backdrop view being rebuilt.
    @MainActor
    func testBackdropFollowsTheCoverAndTheCarouselResumes() throws {
        let app = try openSongDetail()
        let beforePush = try probeState(app)
        Thread.sleep(forTimeInterval: 1.5)
        let onSong = try probeState(app)
        XCTAssertEqual(onSong["mode"], "song", "the backdrop did not take the song's cover")
        XCTAssertNotEqual(onSong["cover"], "none")
        app.buttons["BackButton"].tap()
        XCTAssertFalse(app.descendants(matching: .any)["fst.song-detail.hero-title"].waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 1.5)
        let back = try probeState(app)
        // The carousel returns only if the page underneath claims it: the Songs root does
        // (its list is on screen); the placeholder shown before the Songs lane merges does not.
        try XCTSkipUnless(
            app.buttons["fst.songs.row.fixture-pulse"].exists || back["mode"] == "carousel",
            "the page under Song Detail does not register the carousel backdrop in this build"
        )
        XCTAssertEqual(back["mode"], "carousel")
        XCTAssertEqual(back["views"], beforePush["views"], "the backdrop view was rebuilt")
        let plays = (Int(back["plays"] ?? "") ?? 0) - (Int(beforePush["plays"] ?? "") ?? 0)
        XCTAssertLessThanOrEqual(plays, 2, "the carousel restarted instead of resuming")
    }

    /// Identifiers, labels and traits of the page's landmarks, and 44 pt targets.
    @MainActor
    func testPageLandmarksAndTargets() throws {
        let app = try openSongDetail()
        let hero = app.descendants(matching: .any)["fst.song-detail.hero-title"]
        XCTAssertTrue(hero.label.hasPrefix("Fixture Pulse"))
        for id in ["fst.song-detail.intensity", "fst.song-detail.card.Solo_Guitar", "fst.song-detail.card-header.Solo_Guitar"] {
            XCTAssertTrue(app.descendants(matching: .any)[id].waitForExistence(timeout: 5), "missing \(id)")
        }
        let row = app.buttons["fst.song-detail.preview-row.Solo_Guitar.fixture-player-1"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.label, "Your rank, 1st, Fixture Player 1, 99,900, Accuracy 98%")
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        let paths = app.buttons["fst.song-detail.paths"]
        let window = app.windows.firstMatch.frame.size
        if #available(iOS 27.0, *), window == CGSize(width: 466, height: 678) {
            ShellUITestSupport.tapToolbarItem("fst.song-detail.paths", overflowLabels: ["Paths"], in: app)
        } else {
            XCTAssertTrue(paths.waitForExistence(timeout: 5))
            XCTAssertEqual(paths.label, "Paths")
            XCTAssertTrue(paths.isHittable)
            XCTAssertGreaterThanOrEqual(paths.frame.width, 36)
            XCTAssertGreaterThanOrEqual(paths.frame.height, 36)
            paths.tap()
        }
        XCTAssertTrue(PathsUITestSupport.element("fst.paths.display", in: app).waitForExistence(timeout: 10))
    }

    /// The meters speak their levels in row order and use the reference column pitch.
    @MainActor
    func testIntensityGridOrderAndSpacing() throws {
        let app = try openSongDetail()
        let intensity = app.descendants(matching: .any)["fst.song-detail.intensity"]
        XCTAssertTrue(intensity.waitForExistence(timeout: 5))
        let meters = intensity.descendants(matching: .any).matching(identifier: "fst.songs.difficulty-meter").allElementsBoundByIndex
        XCTAssertEqual(meters.count, 4)
        let first = try XCTUnwrap(meters.first)
        let second = try XCTUnwrap(meters.dropFirst().first)
        let last = try XCTUnwrap(meters.last)
        XCTAssertTrue(meters.allSatisfy { $0.label.hasPrefix("Difficulty ") })
        XCTAssertLessThan(first.frame.minX, second.frame.minX, "the first two meters read across the top row")
        XCTAssertEqual(first.frame.midY, second.frame.midY, accuracy: 1)
        let window = app.windows.firstMatch.frame.size
        if #available(iOS 27.0, *), window == CGSize(width: 402, height: 874) {
            XCTAssertEqual(second.frame.minX - first.frame.minX, 175, accuracy: 0.34,
                           "the horizontal column gap matches the SwiftUI Intensity grid")
        } else if #available(iOS 27.0, *), window == CGSize(width: 466, height: 678) {
            XCTAssertEqual(second.frame.minX - first.frame.minX, 165, accuracy: 0.34,
                           "the Intensity columns match the folded SwiftUI rail layout")
        }
        XCTAssertEqual(last.frame.midY - first.frame.midY - first.frame.height, 12, accuracy: 1,
                       "the grid leaves the same space between meters as the SwiftUI card")
    }

    /// Compact Paths hugs its outer icons, fills the middle and keeps the modal confirmation visible.
    @MainActor
    func testCompactPathsKeepsSelectorsAndCloseReachable() throws {
        holdDuoHinge(at: 0) // A half-open Duo is always Side by Side, so it has no View menu.
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL, "FST_DEBUG_ANONYMOUS": "1",
            "FST_DEBUG_STILL_BACKGROUND": "1", "FST_UI_TEST_RESET_VISUALS": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
        ])
        app.launchArguments += ["-fst.settings.pathDefaultView", "image"]
        app.launch()
        PathsUITestSupport.openPaths(in: app)
        let buttons = app.descendants(matching: .any)
        let instrument = buttons.matching(identifier: "fst.paths.instrument").firstMatch
        let difficulty = buttons.matching(identifier: "fst.paths.difficulty").firstMatch
        let view = buttons.matching(identifier: "fst.paths.display").firstMatch
        let close = buttons.matching(identifier: "fst.paths.close").firstMatch
        XCTAssertTrue(instrument.waitForExistence(timeout: 10))
        XCTAssertTrue(close.exists && close.isHittable)
        XCTAssertEqual(close.label, "Close")
        for (selector, label) in [(instrument, "Instrument"), (difficulty, "Difficulty"), (view, "View")] {
            XCTAssertTrue(selector.isHittable)
            XCTAssertEqual(selector.label, label)
            XCTAssertGreaterThanOrEqual(selector.frame.width, 44)
            XCTAssertGreaterThanOrEqual(selector.frame.height, 44)
        }
        XCTAssertEqual(instrument.value as? String, "Lead")
        XCTAssertEqual(difficulty.value as? String, "Expert")
        XCTAssertGreaterThan(view.frame.width, 48, "the symbol and chevron both have room")
        XCTAssertLessThan(instrument.frame.maxX, difficulty.frame.minX)
        XCTAssertLessThan(difficulty.frame.maxX, view.frame.minX)
        if app.windows.firstMatch.frame.width >= 600 {
            // Room for all three names: the menus share the width equally (chopt-paths).
            XCTAssertEqual(instrument.frame.width, difficulty.frame.width, accuracy: 1)
            XCTAssertEqual(view.frame.width, difficulty.frame.width, accuracy: 1)
        } else {
            XCTAssertGreaterThan(difficulty.frame.width, instrument.frame.width + view.frame.width)
        }
        let image = try XCTUnwrap(close.screenshot().image.cgImage)
        let pixels = try XCTUnwrap(ButtonFillPixels(image: image, pointWidth: close.frame.width))
        let blue = try XCTUnwrap(pixels.fraction(in: CGRect(origin: .zero, size: close.frame.size),
                                                  matching: ButtonFillPixels.accentBlue))
        XCTAssertGreaterThan(blue, 0.2, "the system Close button uses the modal's confirmation accent")
        XCTAssertEqual(view.value as? String, "Image")
        close.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 10), .completed)
        XCTAssertTrue(app.buttons["fst.song-detail.paths"].isHittable)
    }

    /// At the largest accessibility text size the page lays out in one column and its rows
    /// grow instead of clipping; the scoped audit finds no hit-area or clipping problems.
    @MainActor
    func testAccessibilityTextSizeGrowthAndAudit() throws {
        let app = try openSongDetail(
            ["FST_DEBUG_SONG_DETAIL_SAFE_AREA": "1"],
            contentSize: "UICTContentSizeCategoryAccessibilityXXXL"
        )
        let scroll = app.scrollViews["fst.song-detail.scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 5), "Song Detail did not register its page scroller")
        let hero = app.descendants(matching: .any)["fst.song-detail.hero-title"]
        XCTAssertFalse(app.descendants(matching: .any)["fst.song-detail.pinned-title"].exists)
        let row = app.buttons["fst.song-detail.preview-row.Solo_Guitar.fixture-player-1"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let quad = app.descendants(matching: .any)["fst.song-detail.band-header.Band_Quad"]
        XCTAssertTrue(quad.exists, "The last preview stays reachable to accessibility before scrolling it into view")
        XCTAssertGreaterThan(row.frame.height, 80, "the row did not grow at AX5")
        XCTAssertLessThanOrEqual(row.frame.maxX, app.windows.firstMatch.frame.maxX + 1)
        try assertHeroStartsAtPageTop(hero, in: app)
        try app.performAccessibilityAudit(for: [.hitRegion, .textClipped, .sufficientElementDescription]) { issue in
            issue.element?.identifier == Self.safeAreaProbeID
        }

        for _ in 0..<5 where !app.descendants(matching: .any)["fst.song-detail.pinned-title"].exists {
            scroll.swipeUp(velocity: .slow)
        }
        let pinned = app.descendants(matching: .any)["fst.song-detail.pinned-title"]
        XCTAssertTrue(pinned.waitForExistence(timeout: 5), "The song identity did not pin after the hero")
        XCTAssertEqual(pinned.label, "Fixture Pulse, Synthetic Quartet · 2026")
        XCTAssertTrue(app.windows.firstMatch.frame.contains(pinned.frame))
        try app.performAccessibilityAudit(for: [.hitRegion, .textClipped, .sufficientElementDescription]) { issue in
            issue.element?.identifier == Self.safeAreaProbeID
        }
    }

    /// The hero starts one stack margin below the page's own safe area in any pose.
    ///
    /// - Parameters:
    ///   - hero: The loaded hero containing the artwork and title.
    ///   - app: The app with the opt-in page safe-area probe.
    @MainActor
    private func assertHeroStartsAtPageTop(_ hero: XCUIElement, in app: XCUIApplication) throws {
        let probe = app.descendants(matching: .any)
            .matching(identifier: Self.safeAreaProbeID).firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 5), "The Song Detail safe-area probe is missing")
        let safeArea = try probe.snapshot().frame
        let heroFrame = try hero.snapshot().frame
        let windowFrame = app.windows.firstMatch.frame
        func section(_ label: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        let songs = section("Songs")
        let settings = section("Settings")
        let usesVerticalBar = songs.exists && settings.exists
            && abs(songs.frame.midX - settings.frame.midX) < 4
            && abs(songs.frame.midY - settings.frame.midY) > 20
        let referenceTop = usesVerticalBar ? windowFrame.minY : safeArea.minY
        XCTAssertFalse(safeArea.isEmpty || heroFrame.isEmpty, "Measure the loaded hero and current safe area")
        XCTAssertEqual(
            heroFrame.minY - referenceTop, 16, accuracy: 2,
            "The hero must follow the page safe area by one margin: \(heroFrame) vs \(safeArea)"
        )
    }
}
