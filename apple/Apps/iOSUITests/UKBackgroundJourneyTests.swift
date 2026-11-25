import XCTest

/// The shared artwork background of the UIKit port (`UIKit/Background`).
///
/// The UIKit app hosts one backdrop at the window root and, under
/// `FST_DEBUG_BACKGROUND_PROBE=1` (Debug builds), publishes its state through one
/// accessibility element, `fst.debug.backgroundProbe`: `mode`, the song `cover`, the active
/// `slot`, the carousel's current `raw` cover, whether it is `moving`, `plays` (how often the
/// carousel loader was started), `views` (how often the backdrop view was built) and
/// the carousel state at real scene transitions. The SwiftUI app has no probe, so every
/// test here skips there.
///
/// Run with `python3 tools/ios_sim.py uitest --app uikit --only UKBackgroundJourneyTests`
/// (and without `--app` to see the skips on the SwiftUI app).
final class UKBackgroundJourneyTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    @MainActor
    private func launch(_ env: [String: String] = [:]) -> XCUIApplication {
        var environment = [
            "FST_API_BASE_URL": "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_BACKGROUND_PROBE": "1",
        ]
        environment.merge(env) { $1 }
        return FestivalApp.launch(environment)
    }

    @MainActor
    private func probe(in app: XCUIApplication) throws -> XCUIElement {
        let element = app.descendants(matching: .any)["fst.debug.backgroundProbe"]
        try XCTSkipUnless(
            element.waitForExistence(timeout: 20),
            "This app has no background probe (the SwiftUI app draws one backdrop per page)."
        )
        return element
    }

    /// The probe's `key=value;…` value as a dictionary.
    @MainActor
    private func state(_ probe: XCUIElement) -> [String: String] {
        let value = (probe.value as? String) ?? ""
        return Dictionary(uniqueKeysWithValues: value.split(separator: ";").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        })
    }

    /// Waits until two reads half a second apart agree, so launch-time restarts (network path,
    /// catalogue arrival) are over before the test compares anything.
    @MainActor
    private func settled(_ probe: XCUIElement) -> [String: String] {
        var previous = state(probe)
        let deadline = Date().addingTimeInterval(FestivalApp.budget(15))
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 1)
            let next = state(probe)
            if next == previous, next["raw"] != nil, next["raw"] != "none" { return next }
            previous = next
        }
        return previous
    }

    // MARK: - Journeys

    /// The backdrop is decorative: no accessibility element covers the screen behind the pages.
    @MainActor
    func testBackgroundIsHiddenFromAccessibility() throws {
        let app = launch()
        let probe = try probe(in: app)
        _ = settled(probe)
        let screen = app.windows.firstMatch.frame
        let covering = try FestivalApp.snapshotNodes(in: app) { node in
            node.identifier != "fst.debug.backgroundProbe"
                && node.elementType == .image
                && node.frame.width >= screen.width * 0.9 && node.frame.height >= screen.height * 0.9
        }
        XCTAssertTrue(covering.isEmpty, "the artwork backdrop must not be an accessibility element")
        XCTAssertEqual(state(probe)["mode"], "carousel")
    }

    /// Switching tabs and back neither rebuilds the backdrop nor restarts the carousel.
    @MainActor
    func testBackgroundStaysPutAcrossTabSwitch() throws {
        let app = launch()
        let probe = try probe(in: app)
        let before = settled(probe)
        let settings = app.descendants(matching: .any).matching(identifier: "fst.nav.settings").firstMatch
        let songs = app.descendants(matching: .any).matching(identifier: "fst.nav.songs").firstMatch
        try XCTSkipUnless(settings.waitForExistence(timeout: 10) && songs.exists, "no tab bar in this layout")
        settings.tap()
        Thread.sleep(forTimeInterval: 1.5)
        let away = state(probe)
        songs.tap()
        Thread.sleep(forTimeInterval: 1.5)
        let back = state(probe)
        for key in ["plays", "views", "slot", "raw"] {
            XCTAssertEqual(away[key], before[key], "\(key) changed when leaving the tab")
            XCTAssertEqual(back[key], before[key], "\(key) changed when returning to the tab")
        }
        XCTAssertEqual(back["mode"], "carousel")
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// The resting rail darkens moving artwork without covering or replacing it.
    @MainActor
    func testPhysicalDuoRestingRailTintsAnimatedArtwork() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let angle = hinge.angle
        let orientation = device.orientation
        device.orientation = .portrait
        hinge.angle = .pi
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_FIXTURE_SCENARIO": "art-rail",
            "FST_DEBUG_BACKGROUND_PROBE": "1",
            "FST_DEBUG_STILL_BACKGROUND": "0",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_VISUALS": "1",
            "FST_DEBUG_TAB": "songs",
        ])
        app.launchArguments += ["-fst.accessibility.reduceMotion", "NO", "-fst.accessibility.lessTransparency", "NO"]
        app.launch()
        defer {
            app.terminate()
            device.orientation = orientation
            hinge.angle = angle
        }
        let probe = try probe(in: app)
        let window = app.windows.firstMatch
        let profile = app.buttons["fst.shell.profile"]
        let songs = app.buttons.matching(NSPredicate(format: "label == %@", "Songs")).firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            let artwork = self.state(probe)
            return window.frame.size == CGSize(width: 951, height: 669) && abs(hinge.angle - .pi) < 0.05
                && artwork["raw"].map { $0.hasSuffix("/white.png") || $0.hasSuffix("/ice.png") } == true
                && artwork["moving"] == "1"
                && profile.isHittable && songs.isHittable && abs(profile.frame.midX - songs.frame.midX) < 2
        }, "The flat physical rail must be painted over the moving light-cover fixture")
        XCTAssertFalse(app.descendants(matching: .any)["fst.shell.drawer"].exists)
        let railLeadingControl = min(songs.frame.minX, profile.frame.minX) - window.frame.minX
        let image = try SongsUITestSupport.uprightDuoBitmap(app.screenshot(), window: window.frame)
        let pixels = try XCTUnwrap(ButtonFillPixels(image: image, pointWidth: window.frame.width))
        let inside = CGRect(x: railLeadingControl - 8, y: window.frame.height / 2, width: 6, height: 60)
        let outside = inside.offsetBy(dx: -20, dy: 0)
        let art = try XCTUnwrap(pixels.meanLuminance(in: outside))
        let backed = try XCTUnwrap(pixels.meanLuminance(in: inside))
        XCTAssertGreaterThan(art, 35, "Page sample must contain artwork")
        XCTAssertLessThan(backed, art * 0.90, "The rail must tint the art relative to the adjacent content")
        XCTAssertGreaterThan(backed, art * 0.40, "The backing must remain translucent")
        SongsUITestSupport.record(app, name: "duo-resting-rail-over-art")
    }
    #endif

    /// The UIKit carousel stops when its scene goes to the background and resumes the same cover.
    @MainActor
    func testBackgroundKeepsItsCoverAcrossSceneDeactivation() async throws {
        let origin = ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
        try XCTSkipUnless(URL(string: origin)?.host == "127.0.0.1", "Requires the loopback artwork fixture")
        let app = launch([
            "FST_API_BASE_URL": origin,
            "FST_DEBUG_TAB": "songs",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_STILL_BACKGROUND": "0",
            "FST_UI_TEST_RESET_VISUALS": "1",
        ])
        defer { app.terminate() }
        let probe = try probe(in: app)
        var foreground: [String: String] = [:]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(15)) {
            foreground = self.state(probe)
            return foreground["moving"] == "1" && foreground["raw"].map { $0 != "none" } == true
        }, "The synthetic covers must animate before leaving the scene: \(foreground)")
        let plays = try XCTUnwrap(foreground["plays"].flatMap(Int.init))

        // Duo's Home press can leave the scene live in the app switcher.
        let systemSettings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        systemSettings.activate()
        XCTAssertTrue(systemSettings.wait(for: .runningForeground, timeout: FestivalApp.budget(5)),
                      "Another app must own the foreground before measuring the inactive dwell")
        try await Task.sleep(for: .seconds(7))
        app.activate()
        XCTAssertTrue(probe.waitForExistence(timeout: FestivalApp.budget(5)))

        let resumed = state(probe)
        let deactivated = try XCTUnwrap(resumed["deactivated"])
        XCTAssertNotEqual(deactivated, "none", "The scene must have deactivated with artwork: \(resumed)")
        XCTAssertEqual(resumed["activated"], deactivated, "The cover must not advance during the inactive dwell: \(resumed)")
        XCTAssertEqual(resumed["activatedMoving"], "0", "Animation is paused when the scene becomes active again: \(resumed)")
        XCTAssertEqual(resumed["views"], foreground["views"], "Do not replace the backdrop on activation")
        XCTAssertEqual(resumed["plays"].flatMap(Int.init), plays + 2, "Evaluate one pause and one resume")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            let current = self.state(probe)
            return current["moving"] == "1" && current["raw"] != resumed["raw"]
        }, "The resumed carousel must animate and advance again")
    }

    /// A song cover fades in over the carousel and back out, driven by the shared coordinator
    /// (`FST_DEBUG_BACKGROUND_CYCLE` alternates the two), with the carousel's loader untouched.
    @MainActor
    func testSongCoverTransitionLeavesTheCarouselRunning() throws {
        let app = launch(["FST_DEBUG_BACKGROUND_CYCLE": "3"])
        let probe = try probe(in: app)
        let deadline = Date().addingTimeInterval(FestivalApp.budget(20))
        var sawSong = false
        var playsAtSong = ""
        while Date() < deadline, !sawSong {
            let current = state(probe)
            if current["mode"] == "song" {
                sawSong = true
                playsAtSong = current["plays"] ?? ""
            } else {
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        XCTAssertTrue(sawSong, "the backdrop never took a song cover")
        var sawCarousel = false
        while Date() < deadline, !sawCarousel {
            if state(probe)["mode"] == "carousel" { sawCarousel = true } else {
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        XCTAssertTrue(sawCarousel, "the backdrop never returned to the carousel")
        // A cover pauses the carousel (its policy turns invisible), so plays may advance by
        // the pause and resume only; it must not run away.
        let finalPlays = Int(state(probe)["plays"] ?? "") ?? 0
        XCTAssertLessThanOrEqual(finalPlays - (Int(playsAtSong) ?? 0), 3)
    }
}
