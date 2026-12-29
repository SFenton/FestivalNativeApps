import XCTest

/// Song pages under the iPhone Duo vertical bar (issue #363, owner-approved exception to
/// pattern page-tools-and-nav-chrome R14): no title at the top while the song header is
/// on screen, the pinned song title (`song-header` R4) once it scrolls away, and none
/// again when it returns, as on iPhone. Covers Song Details, the Song Leaderboard, the
/// Band Song Leaderboard and Player History.
///
/// Run folded (vertical bar) against the long-titles fixture, whose boards scroll:
///
/// ```
/// python3 tools/mock_service.py --long-titles --port 18363 &
/// python3 tools/ios_sim.py uitest --device duo --pose folded --only DuoSongTitleJourneyTests
/// ```
///
/// Each test skips when the fixture isn't listening or the app isn't in the vertical
/// bar; `SongHeaderJourneyTests` cover the horizontal bar.
final class DuoSongTitleJourneyTests: XCTestCase {
    private static let origin = "http://127.0.0.1:18363"
    /// Every fixture title of `fixture-pulse` (plain and `--long-titles`) starts so.
    private static let titlePrefix = "Fixture Pulse"
    private static let splitAnimationTraceID = "fst.debug.split-animation-trace"

    private struct PresentedPaneFrames: Equatable {
        let leading: CGRect
        let trailing: CGRect
    }

    private struct PresentedPaneSample {
        let elapsedMilliseconds: Int
        let frames: PresentedPaneFrames
        let trailingOpacity: Float?
    }

    private struct SplitAnimationTrace {
        let generation: Int
        let state: String
        let target: PresentedPaneFrames?
        let targetTrailingOpacity: Float?
        let samples: [PresentedPaneSample]
        let raw: String
    }

    @MainActor
    func testSongDetailTitleWaitsForTheHeader() throws {
        let app = try launch([:])
        defer { app.terminate() }
        try assertTitleFollowsTheHeader(
            in: app, header: "fst.song-detail.hero-title", pinned: "fst.song-detail.pinned-title"
        )
    }

    #if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
    /// Unfolded, the window can split but the song fills it: the header still starts at the
    /// top, flat and half open, as it does on the cover.
    @MainActor
    func testSongDetailHeaderFillsTheTopOnTheUnfoldedDuo() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the loopback fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge, "The Duo simulator has no XCUIHinge")
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        for angle in [CGFloat.pi, .pi / 2] {
            holdDuoHinge(at: angle)
            let app = try launch([:])
            defer { app.terminate() }
            let window = app.windows.firstMatch
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                abs(hinge.angle - angle) < 0.05 && abs(window.frame.width - 951) < 1
            }, "Expected the inner landscape window; angle \(hinge.angle), window \(window.frame)")
            try assertTitleFollowsTheHeader(
                in: app, header: "fst.song-detail.hero-title", pinned: "fst.song-detail.pinned-title"
            )
        }
    }

    /// The resting header moves with the reserve: 16 pt at full width, below the shared title
    /// line beside a board, below the bar in portrait, and back to 16 pt each time.
    @MainActor
    func testRestingSongHeaderFollowsSplitAndRotationOnTheUnfoldedDuo() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the loopback fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge, "The Duo simulator has no XCUIHinge")
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = .pi
        let app = try launch(["FST_DEBUG_SONG": "", "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1"])
        defer { app.terminate() }
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: FestivalApp.budget(25)))
        song.tap()
        let hero = element("fst.song-detail.hero-title", in: app)
        XCTAssertTrue(hero.waitForExistence(timeout: 20))
        let window = app.windows.firstMatch

        func assertRests(at top: CGFloat, _ phase: String) {
            let settled = FeedbackJourney.waitUntil(timeout: 8) {
                hero.exists && abs(hero.frame.minY - window.frame.minY - top) <= 3
            }
            SongsUITestSupport.record(app, name: "song-header-rest-\(phase)")
            XCTAssertTrue(settled, "\(phase): expected \(top), got \(hero.frame) in \(window.frame)")
        }
        assertRests(at: 16, "landscape")

        device.orientation = .landscapeLeft
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) { window.frame.height > window.frame.width })
        let bar = app.navigationBars.firstMatch
        let portraitSettled = FeedbackJourney.waitUntil(timeout: 8) { hero.frame.minY >= bar.frame.maxY }
        SongsUITestSupport.record(app, name: "song-header-rest-portrait")
        XCTAssertTrue(portraitSettled, "The header is under the bar: \(hero.frame), bar \(bar.frame)")
        device.orientation = .portrait
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) { window.frame.width > window.frame.height })
        assertRests(at: 16, "landscape-return")

        let lower = window.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.74))
        let upper = window.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.33))
        let open = app.buttons["fst.song-detail.band-leaderboard.Band_Duets"]
        for _ in 0..<12 where !(open.exists && open.isHittable) {
            lower.press(forDuration: 0.05, thenDragTo: upper)
        }
        XCTAssertTrue(open.isHittable, "No Duos leaderboard action")
        SongsUITestSupport.waitUntilFrameSettles(open)
        // Untouched beside the board, the page returns to exactly where it was.
        let original = open.frame
        func closeBoard() {
            app.buttons.matching(identifier: SplitBandUITestSupport.rootBackID).firstMatch.tap()
            XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: false))
        }
        open.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
        SongsUITestSupport.waitUntilFrameSettles(open)
        closeBoard()
        let returned = FeedbackJourney.waitUntil(timeout: 8) { abs(open.frame.minY - original.minY) <= 2 }
        SongsUITestSupport.record(app, name: "song-place-unmoved")
        XCTAssertTrue(returned, "Expected \(original), got \(open.frame)")
        XCTAssertTrue(open.isHittable)

        // Moved beside the board, it keeps what is being read, or the top.
        open.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
        SongsUITestSupport.waitUntilFrameSettles(open)
        upper.press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.5)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        SongsUITestSupport.waitUntilFrameSettles(open)
        let bandRow = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "fst.song-detail.band-row.")).allElementsBoundByIndex.first {
            $0.isHittable && $0.frame.minY > window.frame.minY + 100
        }
        let read = try XCTUnwrap(bandRow ?? (open.isHittable ? open : nil), "Nothing readable beside the board")
        let readID = read.identifier, readY = read.frame.minY
        closeBoard()
        let kept = FeedbackJourney.waitUntil(timeout: 8) { abs(app.buttons[readID].frame.minY - readY) <= 24 }
        SongsUITestSupport.record(app, name: "song-place-moved")
        XCTAssertTrue(kept, "\(readID) moved from \(readY) to \(app.buttons[readID].frame)")

        for _ in 0..<12 where !open.isHittable { lower.press(forDuration: 0.05, thenDragTo: upper) }
        SongsUITestSupport.waitUntilFrameSettles(open)
        open.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
        func scrollToTop(_ top: CGFloat) {
            for _ in 0..<20 where !(hero.exists && hero.frame.minY > window.frame.minY + top - 3) {
                upper.press(forDuration: 0.05, thenDragTo: lower)
            }
        }
        scrollToTop(98)
        assertRests(at: 98, "beside-board")
        closeBoard()
        assertRests(at: 16, "board-closed")
    }
    #endif

    @MainActor
    func testSongLeaderboardTitleWaitsForTheHeader() throws {
        let app = try launch(
            ["FST_DEBUG_SONG_INSTRUMENT": "Solo_Guitar"],
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        )
        try assertTitleFollowsTheHeader(
            in: app, header: "fst.song-leaderboard.header", pinned: "fst.song-leaderboard.pinned-title"
        )
    }

    @MainActor
    func testBandSongLeaderboardTitleWaitsForTheHeader() throws {
        let app = try launch(["FST_DEBUG_SONG_BAND": "Band_Duets"])
        try assertTitleFollowsTheHeader(
            in: app, header: "fst.song-band-leaderboard.header", pinned: "fst.song-band-leaderboard.pinned-title"
        )
    }

    /// A pushed board keeps Band Size in the page group while Notifications and Profile
    /// stay independently visible in the account group.
    @MainActor
    func testSelectedBandBoardKeepsBandSizeAndAccountOnTheFoldedRail() throws {
        try XCTSkipUnless((ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
                          "Needs a folded iPhone Duo")
        let origin = try loopbackOrigin()
        continueAfterFailure = false
        holdDuoHinge(at: 0)
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            let app = FestivalApp.makeApp([
                "FST_API_BASE_URL": origin,
                "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
                "FST_DEBUG_SONG": "fixture-pulse",
                "FST_DEBUG_SONG_BAND": "Band_Duets",
            ])
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
            app.launch()
            defer { app.terminate() }
            let window = app.windows.firstMatch
            try XCTSkipUnless(abs(window.frame.width - 466) < 1 && abs(window.frame.height - 678) < 1,
                              "Needs the portrait cover window")
            let bandSize = app.buttons["fst.song-band-leaderboard.band-type-menu"]
            let notifications = app.buttons["fst.shell.notifications"]
            let profile = app.buttons["fst.shell.profile"]
            let more = app.buttons["BottomOverflowBarButtonItem"]
            let row = app.buttons["fst.song-band-leaderboard.row.fixture-band-1:1"]
            XCTAssertTrue(row.waitForExistence(timeout: 15), "Expected the selected session's Duos board")
            SongsUITestSupport.record(app, name: "band-selected-rail-\(size)")
            XCTAssertTrue(bandSize.exists && bandSize.isHittable, "Band Size is hidden in More")
            XCTAssertEqual(bandSize.label, "Band size: Duos")
            XCTAssertTrue(notifications.exists && notifications.isHittable, "Notifications left the rail")
            XCTAssertTrue(profile.exists && profile.isHittable, "Profile left the rail")
            XCTAssertFalse(more.exists, "A single Band Size tool must render directly, not in More")
            XCTAssertLessThan(notifications.frame.midY, profile.frame.midY)
            XCTAssertLessThan(profile.frame.midY, bandSize.frame.midY)

            // The system may report the artwork's bounds instead of the full rail hit region.
            bandSize.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: 20, dy: 0)).tap()
            let trios = app.buttons["Trios"].firstMatch
            XCTAssertTrue(trios.waitForExistence(timeout: 10))
            trios.tap()
            XCTAssertTrue(FeedbackJourney.waitUntil { bandSize.exists && bandSize.label == "Band size: Trios" })

            notifications.tap()
            SongsUITestSupport.record(app, name: "band-selected-account-\(size)")
            let close = app.buttons["fst.notifications.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 10))
            XCTAssertTrue(FeedbackJourney.waitUntil { bandSize.exists && bandSize.label == "Band size: Trios" })

            profile.tap()
            XCTAssertTrue(SongsUITestSupport.playerPage(in: app).waitForExistence(timeout: 15))
            SongsUITestSupport.assertPlayerTitle("Fixture Player 1", in: app)
        }
    }

    /// The folded Band Size action is a neutral bottom-row tool, white with or without Increase
    /// Contrast (page-tools-and-nav-chrome R33, R35), and speaks a new size.
    @MainActor
    func testFoldedBandSizeToolIsNeutralAndSpeaksItsSelection() throws {
        try XCTSkipUnless((ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
                          "Needs a folded iPhone Duo")
        let origin = try loopbackOrigin()
        continueAfterFailure = false
        holdDuoHinge(at: 0)
        for contrast in [false, true] {
            let app = FestivalApp.makeApp([
                "FST_API_BASE_URL": origin,
                "FST_DEBUG_ANONYMOUS": "1",
                "FST_DEBUG_SONG": "fixture-pulse",
                "FST_DEBUG_SONG_BAND": "Band_Duets",
            ])
            app.launchArguments += ["-fst.accessibility.moreContrast", contrast ? "YES" : "NO"]
            app.launch()
            defer { app.terminate() }
            let window = app.windows.firstMatch.frame
            try XCTSkipUnless(abs(window.width - 466) < 1 && abs(window.height - 678) < 1,
                              "Needs the portrait cover window")
            let menu = app.buttons["fst.song-band-leaderboard.band-type-menu"]
            XCTAssertTrue(menu.waitForExistence(timeout: 15))
            XCTAssertTrue(menu.isHittable, "Band Size must be reachable on the rail")
            XCTAssertEqual(menu.label, "Band size: Duos")

            let screenshot = menu.screenshot()
            let image = try XCTUnwrap(screenshot.image.cgImage)
            let frame = CGRect(origin: .zero, size: menu.frame.size).insetBy(dx: 5, dy: 5)
            let pixels = try XCTUnwrap(ButtonFillPixels(image: image, pointWidth: menu.frame.width))
            let blue = try XCTUnwrap(pixels.fraction(in: frame, matching: ButtonFillPixels.accentBlue))
            let white = try XCTUnwrap(pixels.fraction(in: frame) { red, green, blue in
                min(red, green, blue) >= 185 && max(red, green, blue) - min(red, green, blue) <= 18
            })
            let capture = XCTAttachment(screenshot: screenshot)
            capture.name = contrast ? "band-size-rail-contrast" : "band-size-rail"
            capture.lifetime = .keepAlways
            add(capture)
            XCTAssertGreaterThan(white, 0.10, "Band Size glyph: blue \(blue), white \(white)")
            XCTAssertLessThan(blue, 0.05, "Only a modified tool is blue")

            menu.tap()
            let trios = app.buttons["Trios"].firstMatch
            XCTAssertTrue(trios.waitForExistence(timeout: 10), "Band Size did not offer Trios")
            trios.tap()
            XCTAssertTrue(FeedbackJourney.waitUntil { menu.exists && menu.label == "Band size: Trios" },
                          "Band Size did not speak the new size")
        }
    }

    // The Xcode 27.1 CI SDK doesn't declare XCUIHinge.
    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// The same Song Detail action opens one named board beside the song on both renderers.
    @MainActor
    func testDuosBoardOpensBesideSongAndClosesOnInnerLandscape() throws {
        try exerciseDuosSplit(book: false)
    }

    /// The physical book transition preserves the highlighted board page; Close remains
    /// reachable at the edges of its hit target.
    @MainActor
    func testDuosBoardSurvivesPhysicalBookPoseAndCloseEdgeTaps() throws {
        try exerciseDuosSplit(book: true)
    }

    /// Keep the Solo board's named, painted accuracy badges aligned through a real pane resize.
    @MainActor
    func testSoloAccuracyStaysInsidePhysicalDuoSplit() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the loopback fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": try loopbackOrigin(),
            "FST_DEBUG_ANONYMOUS": "1",
            "FST_DEBUG_TAB": "songs",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
        ])
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            app.terminate()
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = .pi
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            abs(hinge.angle - .pi) < 0.05 && abs(window.frame.width - 951) < 1 && abs(window.frame.height - 669) < 1
        }, "Expected the live inner landscape window")

        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: FestivalApp.budget(25)))
        song.tap()
        let action = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        XCTAssertTrue(action.waitForExistence(timeout: 15))
        SongsUITestSupport.reveal(action, in: app, scrollingUp: true)
        action.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
        let flat = try XCTUnwrap(SplitBandUITestSupport.trailingPane(app))

        for (pose, angle) in [("flat", CGFloat.pi), ("book", CGFloat.pi / 2), ("flat-restored", CGFloat.pi)] {
            hinge.angle = angle
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                guard abs(hinge.angle - angle) < 0.05,
                      let pane = SplitBandUITestSupport.trailingPane(app) else { return false }
                return pose == "book"
                    ? pane.minX > flat.minX + 30 && abs(pane.minX - window.frame.midX) < 30
                    : abs(pane.minX - flat.minX) < 1
            }, "The Solo pane did not settle in \(pose)")
            let pane = try XCTUnwrap(SplitBandUITestSupport.trailingPane(app))
            let rows = app.descendants(matching: .any)
            let graded = rows["fst.song-leaderboard.row.fixture-player-1"].firstMatch
                .staticTexts["fst.score.accuracy.fixture-player-1"].firstMatch
            let fullCombo = rows["fst.song-leaderboard.row.fixture-player-2"].firstMatch
                .staticTexts["fst.score.accuracy.fixture-player-2"].firstMatch
            XCTAssertTrue(graded.waitForExistence(timeout: 15))
            XCTAssertTrue(fullCombo.waitForExistence(timeout: 15))
            XCTAssertEqual(graded.label, "Accuracy 98%")
            XCTAssertEqual(fullCombo.label, "Full combo, accuracy 98%")
            SongsUITestSupport.record(app, name: "solo-accuracy-split-\(pose)")
            let geometry = XCTAttachment(string:
                "\(pose): \(hinge.angle) rad, window \(window.frame), pane \(pane), graded \(graded.frame), FC \(fullCombo.frame)"
            )
            geometry.name = "solo-accuracy-split-\(pose)-geometry"
            geometry.lifetime = .keepAlways
            add(geometry)
            XCTAssertTrue(
                pane.contains(graded.frame) && pane.contains(fullCombo.frame),
                "\(pose): graded \(graded.frame) or FC \(fullCombo.frame) outside \(pane)"
            )
            XCTAssertEqual(graded.frame.midX, fullCombo.frame.midX, accuracy: 1, "\(pose): badge column shifted")
            for badge in [graded, fullCombo] {
                let reading = RecognizedText.recognize(badge, label: "98%", frame: badge.frame)
                XCTAssertNotNil(reading.text?.range(of: #"98\s*%"#, options: .regularExpression), "\(pose): must paint 98%")
            }
            try SongsUITestSupport.assertScoreAccuracyAccent(graded, fullCombo: false)
            try SongsUITestSupport.assertScoreAccuracyAccent(fullCombo, fullCombo: true)
        }
    }

    #if FST_UIKIT_PORT
    /// The selected band's rank and score stay on one line at the largest standard text size.
    @MainActor
    func testDuosBoardKeepsPaintedScoreThroughPhysicalBookPoseAtXXXL() throws {
        try exerciseDuosSplit(book: true, largestStandardText: true)
    }
    #endif

    /// Open the same fixture board at the flat Duo width before testing Close.
    ///
    /// - Parameters:
    ///   - book: Reposition the hinge without relaunching before testing Close.
    ///   - largestStandardText: Launch at XXXL and verify the selected card's painted footer.
    @MainActor
    private func exerciseDuosSplit(book: Bool, largestStandardText: Bool = false) throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the loopback fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let origin = try loopbackOrigin()
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge, "The Duo simulator has no XCUIHinge")
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        var launchEnvironment = [
            "FST_API_BASE_URL": origin,
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
        ]
        #if FST_UIKIT_PORT
        launchEnvironment["FST_DEBUG_SPLIT_ANIMATION_TRACE"] = "1"
        #endif
        let app = FestivalApp.makeApp(launchEnvironment)
        if largestStandardText {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.extraExtraExtraLarge.rawValue,
            ]
        }
        defer {
            app.terminate()
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }

        // The Duo's physical portrait direction opens its inner panel in interface landscape.
        device.orientation = .portrait
        hinge.angle = .pi
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            abs(hinge.angle - .pi) < 0.05 && abs(window.frame.width - 951) < 1 && abs(window.frame.height - 669) < 1
        }, "Expected the actual flat inner landscape window; angle \(hinge.angle), window \(window.frame)")

        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: FestivalApp.budget(25)))
        song.tap()
        let hero = element("fst.song-detail.hero-title", in: app)
        XCTAssertTrue(hero.waitForExistence(timeout: 15))
        SongsUITestSupport.waitUntilFrameSettles(hero)
        XCTAssertEqual(hero.frame.minY - window.frame.minY, 16, accuracy: 3,
                       "The full-width song did not reclaim the empty bar: \(hero.frame)")
        let fullWidth = hero.frame.width
        XCTAssertNil(SplitBandUITestSupport.trailingPane(app))
        let openID = "fst.song-detail.band-leaderboard.Band_Duets"
        let open = app.buttons[openID]
        let lower = window.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.74))
        let upper = window.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.33))
        // A drag through the middle can scrub Score History instead of scrolling the page.
        for _ in 0..<10 where !(open.exists && open.isHittable) {
            lower.press(forDuration: 0.05, thenDragTo: upper)
        }
        XCTAssertTrue(open.exists && open.isHittable, "No hittable Duos leaderboard action")
        XCTAssertTrue(open.label.localizedCaseInsensitiveContains("Duos"), open.label)
        XCTAssertGreaterThanOrEqual(open.frame.height, 43.5)
        #if FST_UIKIT_PORT
        let openingTraceGeneration = try splitTraceGeneration(in: app)
        #endif
        open.tap()

        let titleID = "fst.song-band-leaderboard.board-title"
        // The bar's own wrapper repeats its title view's identifier and label for the same
        // element, so count the headings (static text), not every node carrying the ID.
        let titles = app.staticTexts.matching(identifier: titleID)
        let title = titles.firstMatch
        let row = app.buttons["fst.song-band-leaderboard.row.fixture-band-1:1"]
        let opened = SplitBandUITestSupport.waitForPane(app, open: true)
        let loaded = opened && row.waitForExistence(timeout: 15)
        recordDuosSplit(in: app, hinge: hinge, phase: "open")
        XCTAssertTrue(opened, "Duos must open in a trailing pane, not push a full page")
        XCTAssertTrue(loaded, "The fixture's first Duos row did not load")
        let pane = try XCTUnwrap(SplitBandUITestSupport.trailingPane(app))
        #if FST_UIKIT_PORT
        let openingTrace = try waitForSplitTrace(in: app, after: openingTraceGeneration, phase: "open")
        assertSplitAnimation(openingTrace, settledPane: pane, phase: "open")
        #endif
        XCTAssertEqual(titles.count, 1)
        XCTAssertTrue(title.label.hasPrefix("Duos"), title.label)
        XCTAssertTrue(pane.contains(title.frame), "The title is outside the trailing pane")
        XCTAssertFalse(element("fst.song-band-leaderboard.header", in: app).exists)
        XCTAssertTrue(open.isSelected, "Song Detail must keep the open Duos board selected")
        let rootBack = app.buttons.matching(identifier: SplitBandUITestSupport.rootBackID)
        XCTAssertEqual(rootBack.count, 1)
        XCTAssertTrue(rootBack.firstMatch.isHittable)
        XCTAssertEqual(rootBack.firstMatch.label, "Back")
        XCTAssertTrue(pane.contains(CGPoint(x: rootBack.firstMatch.frame.midX, y: rootBack.firstMatch.frame.midY)))
        #if FST_UIKIT_PORT
        let bandSize = app.buttons.matching(identifier: "fst.song-band-leaderboard.band-type-menu")
        func assertBandSizeRail(in pane: CGRect) {
            XCTAssertEqual(bandSize.count, 1)
            let action = bandSize.firstMatch
            XCTAssertTrue(action.isHittable)
            XCTAssertEqual(action.label, "Band size: Duos")
            XCTAssertTrue(pane.contains(CGPoint(x: action.frame.midX, y: action.frame.midY)))
            XCTAssertLessThan(rootBack.firstMatch.frame.midY, action.frame.midY, "Back leads the Duo rail")
            let notifications = app.buttons["fst.shell.notifications"]
            let profile = app.buttons["fst.shell.profile"]
            XCTAssertTrue(notifications.isHittable && profile.isHittable,
                          "The split detail lost its account group")
            XCTAssertLessThan(rootBack.firstMatch.frame.midY, min(notifications.frame.minY, profile.frame.minY),
                              "Back must lead the split detail's account group")
            XCTAssertLessThan(max(notifications.frame.maxY, profile.frame.maxY), action.frame.minY,
                              "The detail's contextual group must follow the account group")
            XCTAssertFalse(app.buttons["fst.shell.drawer.open"].isHittable,
                           "The pushed detail paired the shell drawer with its tool group")
        }
        assertBandSizeRail(in: pane)
        #endif
        let jump = app.buttons.matching(identifier: "fst.song-band-leaderboard.spotlight-jump")
        XCTAssertEqual(jump.count, 1)
        let footer = jump.firstMatch
        XCTAssertTrue(footer.isHittable)
        XCTAssertEqual(footer.label, "Your band's rank, 29th. Jump to your band's position.")
        XCTAssertGreaterThan(footer.frame.height, 68, "The narrow footer leaves a full line for the band's names")
        XCTAssertTrue(pane.contains(footer.frame))
        footer.tap()
        let band = app.buttons["fst.song-band-leaderboard.row.fixture-band-fixture-player-1:29"]
        XCTAssertTrue(band.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertTrue(band.isHittable)
        XCTAssertTrue(band.label.hasPrefix("Your band, Rank 29"), band.label)
        XCTAssertTrue(open.isSelected, "Paging within the board must not clear the Song Detail selection")
        func assertPagerStaysCenteredInPane() {
            let board = "fst.song-band-leaderboard."
            let badge = element(board + "page-info", in: app)
            let footer = app.buttons[board + "spotlight-open"]
            XCTAssertEqual(badge.value as? String, "2 of 2")
            XCTAssertEqual(footer.label, "Your band's rank, 29th. Open band.")
            XCTAssertEqual(badge.frame.midX, footer.frame.midX, accuracy: 1, "A single pane must not shift its pager")
        }
        func assertLastRowClearsFooter() {
            let footer = app.buttons["fst.song-band-leaderboard.spotlight-open"]
            let clearsFooter = FeedbackJourney.waitUntil(timeout: 5) {
                footer.isHittable && band.isHittable && band.frame.maxY <= footer.frame.minY - 5
            }
            if !clearsFooter { recordDuosSplit(in: app, hinge: hinge, phase: "selected-row-obscured") }
            XCTAssertTrue(clearsFooter, "The last card must finish above the footer fade: row \(band.frame), footer \(footer.frame)")
        }
        assertPagerStaysCenteredInPane()
        if book {
            assertLastRowClearsFooter()
            let selectedFooter = app.buttons["fst.song-band-leaderboard.spotlight-open"]
            let flatFooterHeight = selectedFooter.frame.height
            recordDuosSplit(in: app, hinge: hinge, phase: "flat-focused")
            func moveHinge(
                to angle: CGFloat, phase: String, paneMatches: @escaping (CGRect, CGRect) -> Bool
            ) throws -> XCUIScreenshot {
                let before = try XCTUnwrap(SplitBandUITestSupport.trailingPane(app))
                #if FST_UIKIT_PORT
                let traceGeneration = try splitTraceGeneration(in: app)
                #endif
                hinge.angle = angle
                let settled = FeedbackJourney.waitUntil(timeout: 15) {
                    guard abs(hinge.angle - angle) < 0.05 else { return false }
                    let bounds = window.frame
                    guard abs(bounds.width - 951) < 1, abs(bounds.height - 669) < 1,
                          let moved = SplitBandUITestSupport.trailingPane(app) else { return false }
                    return paneMatches(moved, bounds)
                }
                let screenshot = recordDuosSplit(in: app, hinge: hinge, phase: phase)
                XCTAssertTrue(settled, "\(phase): unexpected split at angle \(hinge.angle), window \(window.frame)")
                let after = try XCTUnwrap(SplitBandUITestSupport.trailingPane(app))
                #if FST_UIKIT_PORT
                let trace = try waitForSplitTrace(in: app, after: traceGeneration, phase: phase)
                assertSplitAnimation(trace, from: before, settledPane: after, phase: phase)
                #endif
                return screenshot
            }

            func checkHighlightedRow(phase: String) throws {
                let currentPane = try XCTUnwrap(SplitBandUITestSupport.trailingPane(app))
                XCTAssertTrue(open.isSelected, "Reflow must preserve the selected Song Detail action")
                XCTAssertTrue(band.isHittable, "Reflow must preserve the rank-29 row's position on page 2")
                XCTAssertTrue(currentPane.contains(band.frame), "The selected row must clear the hinge and rail")
                assertPagerStaysCenteredInPane()
                assertLastRowClearsFooter()
                recordDuosSplit(in: app, hinge: hinge, phase: "\(phase)-clear")
            }

            if largestStandardText { try assertPaintedBandScore(in: band, phase: "flat") }
            func isBookPane(_ frame: CGRect, _ window: CGRect) -> Bool {
                abs(frame.minX - window.midX) < 30 && frame.minX > pane.minX + 30
            }

            _ = try moveHinge(to: .pi / 2, phase: "book", paneMatches: isBookPane)
            try checkHighlightedRow(phase: "book")
            if largestStandardText {
                try assertPaintedBandScore(in: band, phase: "book")
            } else {
                XCTAssertEqual(selectedFooter.frame.height, flatFooterHeight, accuracy: 1,
                               "This roster fits on one line in both panes; the rank and score keep their own line")
            }
            XCTAssertEqual(rootBack.count, 1)
            #if FST_UIKIT_PORT
            assertBandSizeRail(in: try XCTUnwrap(SplitBandUITestSupport.trailingPane(app)))
            #endif
            let nodes = try FestivalApp.snapshotNodes(in: app) { _ in true }
            SplitBandUITestSupport.assertBandIsSilent(nodes, "physical book pose")
            let selectionIndex = try XCTUnwrap(nodes.firstIndex { $0.identifier == openID })
            let paneIndex = try XCTUnwrap(nodes.firstIndex { $0.identifier == SplitBandUITestSupport.paneID })
            XCTAssertLessThan(selectionIndex, paneIndex, "The selected Song Detail action reads before its board")

            let flatReturn = try moveHinge(to: .pi, phase: "flat-return") {
                frame, _ in abs(frame.minX - pane.minX) < 1
            }
            if !largestStandardText {
                let bitmap = try XCTUnwrap(flatReturn.image.cgImage)
                let lines = RecognizedText.lines(in: flatReturn, orientation: bitmap.width < bitmap.height ? .right : .up)
                    .map(\.text)
                for name in ["Band 26 Member A", "Band 26 Member B"] {
                    XCTAssertTrue(
                        lines.contains(name),
                        "Flat layout clips '\(name)' after accessibility has settled: \(lines)"
                    )
                }
                let combined = "Fixture Player 1 + Band 29 Member B"
                let roster = RecognizedText.recognize(
                    selectedFooter, label: combined, frame: selectedFooter.frame
                ).text
                XCTAssertTrue(
                    RecognizedText.showsWhole(combined, in: roster),
                    "The selected band's footer clips '\(combined)' after accessibility has settled: \(roster ?? "nil")"
                )
            }
            try checkHighlightedRow(phase: "flat-return")
            func titleClearsChrome() -> Bool {
                title.exists && title.isHittable && title.frame.minY >= 0
                    && title.frame.maxY < selectedFooter.frame.minY
            }
            if largestStandardText {
                try assertPaintedBandScore(in: band, phase: "flat-return")
                let top = window.coordinate(withNormalizedOffset: CGVector(dx: pane.midX / window.frame.width, dy: 0.18))
                let lower = top.withOffset(CGVector(dx: 0, dy: 280))
                for _ in 0..<4 where !titleClearsChrome() {
                    top.press(forDuration: 0.05, thenDragTo: lower)
                }
                XCTAssertTrue(titleClearsChrome(), "The user must be able to scroll away from the last row")
            }
            _ = try moveHinge(to: .pi / 2, phase: "book-before-close", paneMatches: isBookPane)
            if largestStandardText {
                XCTAssertTrue(titleClearsChrome(), "Book reflow must not jump back to the last row")
                assertPagerStaysCenteredInPane()
            }
            SplitBandUITestSupport.assertRootBackHitRegion(app, "Duos, physical book pose") {
                for _ in 0..<6 where !(open.exists && open.isHittable) {
                    lower.press(forDuration: 0.05, thenDragTo: upper)
                }
                return SplitBandUITestSupport.reopen(app, row: openID)
            }
        } else {
            #if FST_UIKIT_PORT
            let closeTraceGeneration = try splitTraceGeneration(in: app)
            #endif
            rootBack.firstMatch.tap()
            #if FST_UIKIT_PORT
            let closeTrace = try waitForSplitTrace(
                in: app, after: closeTraceGeneration, phase: "close"
            )
            assertSplitCloseAnimation(closeTrace, phase: "close")
            #endif
        }

        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: false))
        XCTAssertFalse(title.exists)
        XCTAssertFalse(rootBack.firstMatch.exists)
        XCTAssertTrue(open.exists && !open.isSelected, "Closing must clear the selection, not leave Song Detail")
        recordDuosSplit(in: app, hinge: hinge, phase: "closed")
        for _ in 0..<10 where !(hero.exists && hero.isHittable) {
            upper.press(forDuration: 0.05, thenDragTo: lower)
        }
        XCTAssertTrue(hero.exists && hero.isHittable, "Close didn't return to Song Detail")
        XCTAssertTrue(hero.label.hasPrefix(Self.titlePrefix))
        XCTAssertEqual(hero.frame.width, fullWidth, accuracy: 1)
        for _ in 0..<4 where abs(hero.frame.minY - window.frame.minY - 16) > 3 {
            upper.press(forDuration: 0.05, thenDragTo: lower)
            SongsUITestSupport.waitUntilFrameSettles(hero)
        }
        XCTAssertEqual(hero.frame.minY - window.frame.minY, 16, accuracy: 3,
                       "Closing the board did not reclaim the empty bar again: \(hero.frame)")
    }

    /// Verify pixels as well as the selected row's spoken values; its AX label alone cannot reveal clipping.
    @MainActor
    private func assertPaintedBandScore(in row: XCUIElement, phase: String) throws {
        XCTAssertTrue(row.label.contains("score 80,500"))
        XCTAssertTrue(row.label.contains("5 stars"))
        XCTAssertTrue(row.label.contains("accuracy 96.5%"))
        let screenshot = row.screenshot()
        let capture = XCTAttachment(screenshot: screenshot)
        capture.name = "duo-duos-xxxl-\(phase)-selected-score"
        capture.lifetime = .keepAlways
        add(capture)
        let bitmap = try XCTUnwrap(screenshot.image.cgImage)
        let lines = RecognizedText.lines(in: screenshot, orientation: bitmap.width < bitmap.height ? .right : .up)
        func line(_ pattern: String) throws -> CGRect {
            try XCTUnwrap(
                lines.first { $0.text.range(of: pattern, options: .regularExpression) != nil }?.frame,
                "\(phase) is missing \(pattern): \(lines.map(\.text))"
            )
        }
        let rank = try line(#"#\s*29(?!\d)"#)
        let score = try line(#"(?<!\d)80[ ,]?500(?!\d)"#)
        _ = try line(#"(?<!\d)96[. ]5\s*%"#)
        XCTAssertLessThan(abs(rank.midY - score.midY), min(rank.height, score.height) / 2,
                          "\(phase): rank and score are not on the same line")
    }

    /// Attach the lit inner display and fresh accessibility hierarchy at a settled state.
    @MainActor
    @discardableResult
    private func recordDuosSplit(in app: XCUIApplication, hinge: XCUIHinge, phase: String) -> XCUIScreenshot {
        let screenshot = XCUIScreen.main.screenshot()
        let size = screenshot.image.size
        XCTAssertEqual(min(size.width, size.height) / max(size.width, size.height), 669.0 / 951.0,
                       accuracy: 0.002, "The active panel must be the inner display")
        let capture = XCTAttachment(screenshot: screenshot)
        capture.name = "duo-duos-split-\(phase)-inner-framebuffer"
        capture.lifetime = .keepAlways
        add(capture)
        let hierarchy = XCTAttachment(string: "angle=\(hinge.angle); window=\(app.windows.firstMatch.frame)\n"
            + app.debugDescription)
        hierarchy.name = "duo-duos-split-\(phase)-accessibility"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        return screenshot
    }

    /// The trace probe must exist before a pane action. A missing Debug hook is a test
    /// failure, not an opportunity to fall back to accessibility-model frames.
    @MainActor
    private func splitTraceProbe(in app: XCUIApplication) throws -> XCUIElement {
        let probe = app.descendants(matching: .any)[Self.splitAnimationTraceID].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 10), "The opt-in pane presentation probe is absent")
        return try XCTUnwrap(probe.exists ? probe : nil)
    }

    /// Reads the latest trace generation before an action so a stale settled trace cannot
    /// satisfy the action that follows.
    @MainActor
    private func splitTraceGeneration(in app: XCUIApplication) throws -> Int {
        let probe = try splitTraceProbe(in: app)
        let trace = try XCTUnwrap(Self.parseSplitTrace(probe.value as? String))
        return trace.generation
    }

    /// Waits for the canonical animated reshape to publish a new, terminal presentation trace.
    @MainActor
    private func waitForSplitTrace(
        in app: XCUIApplication, after generation: Int, phase: String
    ) throws -> SplitAnimationTrace {
        let probe = try splitTraceProbe(in: app)
        var result: SplitAnimationTrace?
        let settled = FeedbackJourney.waitUntil(timeout: 15) {
            guard let trace = Self.parseSplitTrace(probe.value as? String),
                  trace.generation > generation, trace.state != "running" else { return false }
            result = trace
            return true
        }
        let raw = probe.value as? String ?? "missing"
        let attachment = XCTAttachment(string: raw)
        attachment.name = "split-presentation-\(phase)"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(settled, "\(phase): no terminal presentation trace after generation \(generation): \(raw)")
        return try XCTUnwrap(result, "\(phase): split presentation trace did not parse: \(raw)")
    }

    /// Requires real in-between compositor frames and the exact settled model target.
    @MainActor
    private func assertSplitAnimation(
        _ trace: SplitAnimationTrace,
        from previousPane: CGRect? = nil,
        settledPane: CGRect,
        phase: String
    ) {
        XCTAssertEqual(trace.state, "settled", "\(phase): terminal trace failed: \(trace.raw)")
        guard let target = trace.target,
              let first = trace.samples.first,
              let last = trace.samples.last else {
            XCTFail("\(phase): trace has no complete target or presented frames: \(trace.raw)")
            return
        }
        XCTAssertEqual(last.frames, target, "\(phase): the final presentation did not settle exactly")
        assertFrame(target.trailing, equals: settledPane,
                    "\(phase): compositor target differs from the settled pane")
        XCTAssertNotEqual(first.frames, target, "\(phase): pane movement had no presented start")
        if let previousPane {
            assertFrame(first.frames.trailing, equals: previousPane,
                        "\(phase): presentation did not start at the previous settled pane")
        }

        let middle = trace.samples.dropFirst().dropLast().map(\.frames)
        let leadingIntermediate = middle.filter {
            $0.leading != first.frames.leading && $0.leading != target.leading
        }
        let trailingIntermediate = middle.filter {
            $0.trailing != first.frames.trailing && $0.trailing != target.trailing
        }
        XCTAssertGreaterThanOrEqual(
            leadingIntermediate.count, 2,
            "\(phase): leading layer has no distinct in-between presented frames: \(trace.raw)"
        )
        XCTAssertGreaterThanOrEqual(
            trailingIntermediate.count, 2,
            "\(phase): trailing layer has no distinct in-between presented frames: \(trace.raw)"
        )
    }

    /// Back fades and moves the retained navigation owner to its full-width target
    /// before UIKit hands the rail back to the leading pane.
    @MainActor
    private func assertSplitCloseAnimation(_ trace: SplitAnimationTrace, phase: String) {
        XCTAssertEqual(trace.state, "settled", "\(phase): terminal trace failed: \(trace.raw)")
        guard let target = trace.target, target.trailing.width > 0, target.trailing.height > 0,
              trace.targetTrailingOpacity == 0,
              let first = trace.samples.first,
              let last = trace.samples.last else {
            XCTFail("\(phase): close did not keep the outgoing pane's valid geometry at zero opacity: \(trace.raw)")
            return
        }
        XCTAssertEqual(last.frames, target)
        XCTAssertNotEqual(first.frames, target, "\(phase): close had no pane movement: \(trace.raw)")
        let fading = trace.samples.compactMap(\.trailingOpacity).filter { $0 > 0 && $0 < 1 }
        XCTAssertGreaterThanOrEqual(
            fading.count, 2,
            "\(phase): the outgoing navigation/rail opacity had no intermediate compositor frames: \(trace.raw)"
        )
    }

    /// Assert each coordinate exactly within the probe's six-decimal encoding precision.
    @MainActor
    private func assertFrame(
        _ actual: CGRect, equals expected: CGRect, _ message: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.001, message, file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.001, message, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: 0.001, message, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: 0.001, message, file: file, line: line)
    }

    /// Parse the probe's bounded, line-free value without relying on localized XCTest frames.
    private static func parseSplitTrace(_ raw: String?) -> SplitAnimationTrace? {
        guard let raw else { return nil }
        let fields = Dictionary(uniqueKeysWithValues: raw.split(
            separator: ";", omittingEmptySubsequences: true
        ).compactMap { field -> (String, String)? in
            let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { return nil }
            return (String(pair[0]), String(pair[1]))
        })
        guard ["split-presentation-v1", "split-presentation-v2"].contains(fields["format"] ?? ""),
              let generation = Int(fields["generation"] ?? ""),
              let state = fields["state"] else { return nil }
        let target = parsePresentedFrames(fields["target"])
        let targetTrailingOpacity = fields["target-trailing-opacity"].flatMap(Float.init)
        var opacities: [Int: Float] = [:]
        for value in (fields["trailing-opacity-samples"] ?? "").split(separator: "|") {
            let sample = value.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
            guard sample.count == 2, let elapsed = Int(sample[0]), let opacity = Float(sample[1]) else { continue }
            opacities[elapsed] = opacity
        }
        let samples = (fields["samples"] ?? "").split(separator: "|").compactMap { value -> PresentedPaneSample? in
            let sample = value.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
            guard sample.count == 2, let elapsed = Int(sample[0]),
                  let frames = parsePresentedFrames(String(sample[1])) else { return nil }
            return PresentedPaneSample(
                elapsedMilliseconds: elapsed, frames: frames, trailingOpacity: opacities[elapsed]
            )
        }
        return SplitAnimationTrace(
            generation: generation, state: state, target: target,
            targetTrailingOpacity: targetTrailingOpacity, samples: samples, raw: raw
        )
    }

    /// Parse one leading/trailing pair of compositor frames.
    private static func parsePresentedFrames(_ raw: String?) -> PresentedPaneFrames? {
        guard let raw, raw != "none" else { return nil }
        let frames = raw.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard frames.count == 2,
              let leading = parsePresentedFrame(String(frames[0])),
              let trailing = parsePresentedFrame(String(frames[1])) else { return nil }
        return PresentedPaneFrames(leading: leading, trailing: trailing)
    }

    /// Parse `minX,minY,width,height` from one trace frame.
    private static func parsePresentedFrame(_ raw: String) -> CGRect? {
        let values = raw.split(separator: ",", omittingEmptySubsequences: false).compactMap(Double.init)
        guard values.count == 4 else { return nil }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
    #endif

    /// Player History opens from Song Details' View All Scores for the fixture's
    /// eight-score player. The song opens from its row, as in `SongDetailJourneyTests`:
    /// with a debug player the `FST_DEBUG_SONG` route is re-applied and pops the page.
    /// Eight rows fit the folded Duo at the default size, so the page runs at an
    /// accessibility text size, where they overflow and the header can scroll away.
    @MainActor
    func testPlayerHistoryTitleWaitsForTheHeader() throws {
        // Unfolded, history opens in a pane beside the song instead of as its own page.
        #if compiler(>=6.4.4) && targetEnvironment(simulator)
        if #available(iOS 27.3, *), let hinge = XCUIDevice.shared.hinge {
            let angle = hinge.angle
            addTeardownBlock { @MainActor in
                if #available(iOS 27.3, *) { XCUIDevice.shared.hinge?.angle = angle }
            }
            hinge.angle = 0
        }
        #endif
        let app = try launch(
            ["FST_DEBUG_PROFILE": "fixture-history-multi:Multi History", "FST_DEBUG_SONG": ""],
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityM"]
        )
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15), "No fixture-pulse row")
        song.tap()
        let viewAll = element("fst.song-detail.history.view-all", in: app)
        XCTAssertTrue(element("fst.song-detail.hero-title", in: app).waitForExistence(timeout: 20))
        for _ in 0..<8 where !(viewAll.exists && viewAll.isHittable) { app.swipeUp() }
        XCTAssertTrue(viewAll.waitForExistence(timeout: 10), "No View All Scores")
        viewAll.tap()
        XCTAssertTrue(element("fst.history.row.0", in: app).waitForExistence(timeout: 15), "No history page")
        try assertTitleFollowsTheHeader(in: app, header: "fst.history.header", pinned: "fst.history.pinned-title")
    }

    // MARK: - Helpers

    /// Return the configured fixture origin, not a public endpoint.
    private func loopbackOrigin() throws -> String {
        let origin = SongsUITestSupport.fixtureURL
        let url = try XCTUnwrap(URLComponents(string: origin))
        try XCTSkipUnless(url.scheme == "http" && url.host == "127.0.0.1" && url.port != nil,
                          "The comparison requires a loopback fixture")
        return origin
    }

    /// Launch `fixture-pulse` with extra route keys; skip off the fixture or the vertical bar.
    ///
    /// - Parameters:
    ///   - route: Extra launch environment that picks the page; an empty value removes a
    ///     default key.
    ///   - arguments: Extra launch arguments.
    /// - Returns: The launched app.
    @MainActor
    private func launch(_ route: [String: String], arguments: [String] = []) throws -> XCUIApplication {
        continueAfterFailure = false
        try requireFixture()
        var environment = [
            "FST_API_BASE_URL": Self.origin,
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_SONG": "fixture-pulse",
        ]
        if route["FST_DEBUG_PROFILE"] == nil { environment["FST_DEBUG_ANONYMOUS"] = "1" }
        let app = FestivalApp.makeApp(environment.merging(route) { $1 }.filter { !$0.value.isEmpty })
        app.launchArguments += arguments
        app.launch()
        try XCTSkipUnless(isVerticalBar(app), "Needs the iPhone Duo vertical bar (fold the Duo)")
        return app
    }

    /// Skip unless the fixture answers its publication read.
    private func requireFixture() throws {
        let url = try XCTUnwrap(URL(string: "\(Self.origin)/api/publication"))
        let done = expectation(description: "fixture probe")
        var reachable = false
        URLSession.shared.dataTask(with: url) { _, response, _ in
            reachable = (response as? HTTPURLResponse)?.statusCode == 200
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)
        try XCTSkipUnless(reachable, "Start `mock_service.py --long-titles --port 18363`")
    }

    /// The rail stacks the section buttons vertically (as `PlayerIdentityRailJourneyTests`).
    @MainActor
    private func isVerticalBar(_ app: XCUIApplication) -> Bool {
        func section(_ label: String) -> XCUIElement? {
            let matches = app.buttons.matching(NSPredicate(format: "label == %@", label))
            _ = matches.firstMatch.waitForExistence(timeout: 15)
            return matches.allElementsBoundByIndex.first { $0.frame.width > 0 && $0.frame.height > 0 }
        }
        guard let songs = section("Songs"), let settings = section("Settings") else { return false }
        return abs(songs.frame.midX - settings.frame.midX) < 4
            && abs(songs.frame.midY - settings.frame.midY) > 20
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Any song title drawn in a navigation bar (wider than the 1 pt placeholder).
    @MainActor
    private func visibleBarTitles(in app: XCUIApplication) -> [CGRect] {
        app.navigationBars.staticTexts
            .matching(NSPredicate(format: "label BEGINSWITH %@", Self.titlePrefix))
            .allElementsBoundByIndex
            .map(\.frame)
            .filter { $0.width > 2 && $0.height > 2 }
    }

    /// At rest: header on screen, no title in the bar. Scrolled: the pinned title at the
    /// top. Back at the top: no title again.
    ///
    /// - Parameters:
    ///   - app: The app on the song page, scrolled to the top.
    ///   - header: Identifier of an element in the page's song header.
    ///   - pinned: The page's pinned-title identifier.
    @MainActor
    private func assertTitleFollowsTheHeader(in app: XCUIApplication, header: String, pinned: String) throws {
        let headerElement = element(header, in: app)
        XCTAssertTrue(headerElement.waitForExistence(timeout: 20), "No song header \(header)")
        sleep(1)
        XCTAssertTrue(visibleBarTitles(in: app).isEmpty,
                      "A title shows above the song header: \(visibleBarTitles(in: app))")
        XCTAssertFalse(element(pinned, in: app).exists, "The pinned title shows with the header")
        let window = app.windows.firstMatch.frame
        let expectedTop = pinned == "fst.song-detail.pinned-title" ? 16.0 : 20.0
        XCTAssertEqual(
            headerElement.frame.minY - window.minY, expectedTop, accuracy: 3,
            "The resting header did not reclaim the empty bar: \(headerElement.frame) in \(window)"
        )
        SongsUITestSupport.record(app, name: "\(pinned)-rest")
        try app.performAccessibilityAudit(
            for: [.hitRegion, .textClipped, .sufficientElementDescription]
        ) { $0.element == nil }

        let title = element(pinned, in: app)
        var attempts = 0
        repeat {
            app.swipeUp()
            attempts += 1
        } while !(title.exists && title.isHittable) && attempts < 5
        XCTAssertTrue(title.waitForExistence(timeout: 10), "The title never appeared once \(header) scrolled away")
        XCTAssertTrue(title.label.hasPrefix(Self.titlePrefix), title.label)
        #if FST_UIKIT_PORT
        if pinned == "fst.song-detail.pinned-title" {
            XCTAssertTrue(title.label.hasSuffix(", Synthetic Quartet · 2026"), title.label)
        }
        #endif
        XCTAssertLessThan(title.frame.minY, window.minY + window.height / 4, "The title is not at the top: \(title.frame)")
        XCTAssertTrue(window.contains(title.frame), "The title leaves the window: \(title.frame)")
        SongsUITestSupport.record(app, name: "\(pinned)-scrolled")
        try app.performAccessibilityAudit(
            for: [.hitRegion, .textClipped, .sufficientElementDescription]
        ) { $0.element == nil }

        for _ in 0..<16 {
            if headerElement.exists,
               abs(headerElement.frame.minY - window.minY - expectedTop) <= 3 {
                break
            }
            app.swipeDown()
        }
        XCTAssertTrue(headerElement.waitForExistence(timeout: 5), "The resting header did not return")
        let gone = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: gone, evaluatedWith: title)], timeout: 5),
                       .completed, "The title stayed with the header back on screen")
        XCTAssertTrue(visibleBarTitles(in: app).isEmpty, "A bar title stayed: \(visibleBarTitles(in: app))")
        XCTAssertEqual(
            headerElement.frame.minY - window.minY, expectedTop, accuracy: 3,
            "The header did not return to the reclaimed resting line"
        )
    }
}
