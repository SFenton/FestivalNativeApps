import UIKit
import XCTest

/// Fixture-backed native journeys for Song Detail: CHOpt Paths, the Solo score preview/full chart hand-off and accessibility text-size evidence.
///
/// Migrated from the legacy `FestivalMobileUITests` monolith (Wave 3 UX-test triage). Shared
/// fixture-launch, Settings/Filter/Sort scrolling and pixel-accessibility helpers live in
/// ``SongsUITestSupport`` so this file, ``SongDetailJourneyTests`` and ``ShopJourneyTests`` can
/// each carry only their own journeys.
final class SongDetailJourneyTests: XCTestCase {
    /// The floating Paths and Quick Links symbols grow up to XXXL, then stop at AX5
    /// without losing their name, 44 pt target or action.
    @MainActor
    func testFloatingSongToolsCapTheirSymbolsAtXXXL() throws {
        continueAfterFailure = false
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "Requires the iPhone floating page tools")
        let categories = ["UICTContentSizeCategoryL", "UICTContentSizeCategoryXXXL",
                          "UICTContentSizeCategoryAccessibilityXXXL"]
        let tools = [("fst.song-detail.paths", "Paths"), ("fst.quick-links.open", "Quick Links")]
        var fractions: [String: [Double]] = [:]
        for category in categories {
            let app = SongsUITestSupport.fixtureApp()
            app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
            app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", category]
            app.launch()
            defer { app.terminate() }
            let window = app.windows.firstMatch.frame
            try XCTSkipIf(window.width == 466 || window.height == 466 || window.width > window.height,
                          "The Duo cover and inner landscape use native bar items")
            PathsUITestSupport.openSongDetail(in: app)
            for (id, label) in tools {
                let matches = app.buttons.matching(identifier: id)
                let tool = matches.firstMatch
                XCTAssertTrue(tool.waitForExistence(timeout: FestivalApp.budget(10)), id)
                XCTAssertEqual(matches.count, 1)
                XCTAssertEqual(tool.label, label)
                XCTAssertTrue(tool.isHittable)
                XCTAssertEqual(tool.frame.width, 44, accuracy: 0.34)
                XCTAssertEqual(tool.frame.height, 44, accuracy: 0.34)
                let screenshot = tool.screenshot()
                let attachment = XCTAttachment(screenshot: screenshot)
                attachment.name = "\(label)-\(category)"
                attachment.lifetime = .keepAlways
                add(attachment)
                let image = try XCTUnwrap(screenshot.image.cgImage)
                let pixels = try XCTUnwrap(ButtonFillPixels(image: image, pointWidth: tool.frame.width))
                let center = CGRect(origin: .zero, size: tool.frame.size).insetBy(dx: 6, dy: 6)
                let fraction = try XCTUnwrap(pixels.fraction(in: center) { r, g, b in
                    min(r, g, b) >= 215 && max(r, g, b) - min(r, g, b) <= 24
                })
                fractions[id, default: []].append(fraction)
            }
            if category == categories.last {
                app.buttons["fst.quick-links.open"].tap()
                XCTAssertTrue(app.buttons.matching(NSPredicate(
                    format: "identifier BEGINSWITH %@", "fst.quick-links.item."
                )).firstMatch.waitForExistence(timeout: FestivalApp.budget(5)))
                app.buttons["fst.page-tools.menu.close"].tap()
                PathsUITestSupport.openPathsFromSongDetail(in: app)
            }
        }
        for (id, _) in tools {
            let sizes = try XCTUnwrap(fractions[id])
            XCTAssertGreaterThan(sizes[1], sizes[0] * 1.15, "\(id) did not grow at XXXL: \(sizes)")
            XCTAssertEqual(sizes[2], sizes[1], accuracy: sizes[1] * 0.12,
                           "\(id) did not cap painted glyphs at XXXL: \(sizes)")
        }
    }

    /// Public CHOpt paths switch image/text and difficulty without stale content.
    ///
    /// - Throws: Missing selectors, unsafe zoom, stale path, hidden error or unreachable close.
    @MainActor
    func testSongPathsImageTextSwitchAndMissingDifficulty() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        SongsUITestSupport.collapseSidebarOnPad(app)
        let open = app.buttons["fst.song-detail.paths"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let warning = app.alerts["Some Instruments Unavailable"]
        if PathsUITestSupport.waitForKaraokeNotice(in: app) {
            XCTAssertTrue(warning.staticTexts[
                "Karaoke is not available for path visualization yet."
            ].exists)
            warning.buttons["OK"].tap()
        }

        let display = pathsMenu("fst.paths.display", in: app)
        XCTAssertTrue(display.waitForExistence(timeout: 10))
        choose("Image", in: display, app: app)
        let image = app.images["fst.paths.image"]
        XCTAssertTrue(image.waitForExistence(timeout: 15))
        if UIDevice.current.userInterfaceIdiom == .phone {
            try app.performAccessibilityAudit(for: .all)
        } else {
            try SongsUITestSupport.assertHeaderContrast(app.staticTexts["Paths"], in: app)
            try SongsUITestSupport.assertHeaderContrast(app.buttons["fst.paths.close"], in: app)
        }
        assertPathImageCentered(image, in: app, "at fit zoom")
        let fittedWidth = image.frame.width
        let zoom = app.buttons["fst.paths.zoom-in"]
        XCTAssertTrue(zoom.isHittable)
        zoom.tap()
        XCTAssertGreaterThan(image.frame.width, fittedWidth, "Zoom did not resize the path")
        SongsUITestSupport.record(app, name: "song-path-expert-image")
        zoom.tap()
        zoom.tap()
        XCTAssertFalse(zoom.isEnabled, "Zoom in did not stop at the supported scale")
        let zoomOut = app.buttons["fst.paths.zoom-out"]
        XCTAssertTrue(zoomOut.isEnabled)
        zoomOut.tap()
        XCTAssertTrue(zoom.isEnabled)
        // Zoomed wider than the sheet, the path still pans sideways; zooming back to
        // fit re-centres it rather than keeping the panned offset (issue #87).
        let zoomedMinX = image.frame.minX
        image.swipeLeft()
        XCTAssertLessThan(image.frame.minX, zoomedMinX, "Zoomed path did not scroll horizontally")
        while zoomOut.isEnabled { zoomOut.tap() }
        assertPathImageCentered(image, in: app, "after zooming back out")

        choose("Text", in: display, app: app)
        // Web mobile table: no path summary or max score above the activation cards.
        func pathText(_ difficulty: String, _ instrument: String = "Solo_Guitar") -> XCUIElement {
            app.descendants(matching: .any)
                .matching(identifier: "fst.paths.text.\(instrument).\(difficulty)").firstMatch
        }
        let summary = pathText("expert")
        XCTAssertTrue(summary.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["fst.paths.text-summary"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(
            identifier: "fst.paths.activation.1"
        ).firstMatch.exists)
        if UIDevice.current.userInterfaceIdiom == .phone {
            try app.performAccessibilityAudit(for: .all)
        } else {
            try SongsUITestSupport.assertHeaderContrast(app.staticTexts["Paths"], in: app)
        }
        SongsUITestSupport.record(app, name: "song-path-expert-text")

        let difficulty = pathsMenu("fst.paths.difficulty", in: app)
        XCTAssertTrue(menuShows("Expert", difficulty), "Difficulty: \(difficulty.label)")
        choose("Hard", in: difficulty, app: app)
        XCTAssertTrue(pathText("hard").waitForExistence(timeout: 15))
        choose("Medium", in: difficulty, app: app)
        XCTAssertTrue(app.staticTexts["Path unavailable"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Retry"].exists)
        choose("Expert", in: difficulty, app: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 15))
        // The instrument is a native menu picker like Difficulty and View (issue #88).
        let instrument = pathsMenu("fst.paths.instrument", in: app)
        XCTAssertTrue(instrument.exists)
        XCTAssertEqual(instrument.label, "Instrument")
        XCTAssertTrue(menuShows("Lead", instrument), "Instrument: \(String(describing: instrument.value))")
        XCTAssertGreaterThanOrEqual(instrument.frame.height, 44)
        choose("Bass", in: instrument, app: app)
        XCTAssertTrue(app.staticTexts["Path unavailable"].waitForExistence(timeout: 10))
        XCTAssertFalse(summary.exists, "Lead content remained visible for a missing Bass path")
        XCTAssertTrue(menuShows("Bass", instrument), "Instrument: \(String(describing: instrument.value))")
        choose("Lead", in: instrument, app: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 15))
        // Back to the image after instrument and view switches, then a difficulty switch.
        choose("Image", in: display, app: app)
        XCTAssertTrue(image.waitForExistence(timeout: 15))
        assertPathImageCentered(image, in: app, "after instrument and view switches")
        choose("Hard", in: difficulty, app: app)
        XCTAssertTrue(menuShows("Hard", difficulty), "Difficulty: \(difficulty.label)")
        let hardImage = app.images.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "fst.paths.image", "Hard"
        )).firstMatch
        XCTAssertTrue(hardImage.waitForExistence(timeout: 15))
        assertPathImageCentered(hardImage, in: app, "after a difficulty switch")
        app.buttons["fst.paths.close"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10))
    }

    /// Assert the fitted path image has equal left and right margins in its scroll area (issue #87).
    ///
    /// The viewport, not the window, is the reference: on iPhone it spans the sheet
    /// inside its 16 pt margins, while on iPhone Duo the sheet can leave a trailing
    /// column for the toolbar and status bar.
    ///
    /// - Parameters:
    ///   - image: The `fst.paths.image` element, at a zoom no wider than the sheet.
    ///   - app: The running app showing the Paths sheet.
    ///   - context: When the check ran, for the failure message.
    private func assertPathImageCentered(_ image: XCUIElement, in app: XCUIApplication, _ context: String) {
        let viewport = app.descendants(matching: .any)
            .matching(identifier: "fst.paths.image-viewport").firstMatch
        XCTAssertTrue(viewport.waitForExistence(timeout: 10), "No path image viewport \(context)")
        XCTAssertEqual(viewport.elementType, .scrollView, "Viewport ID must name the scroll view")
        XCTAssertEqual(
            image.frame.midX, viewport.frame.midX, accuracy: 1,
            "Path image off centre \(context): \(image.frame) in \(viewport.frame)"
        )
    }

    /// Swiping the Paths sheet down closes it in text and image modes (issue #96), while
    /// pinch zoom on the image still works (HIG sheets: "Support swiping vertically to
    /// dismiss").
    ///
    /// - Throws: A sheet that bounces back, or a pinch the sheet swallows.
    @MainActor
    func testSongPathsSwipeDownDismisses() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        let open = app.buttons["fst.song-detail.paths"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        let display = pathsMenu("fst.paths.display", in: app)

        /// Open the sheet on one view, past the optional Karaoke notice.
        func openPaths(_ view: String) {
            XCTAssertTrue(open.waitForExistence(timeout: 10))
            open.tap()
            PathsUITestSupport.dismissKaraokeNotice(in: app)
            XCTAssertTrue(display.waitForExistence(timeout: 10))
            if !menuShows(view, display) { choose(view, in: display, app: app) }
        }

        /// Drag from an element's upper area to the bottom of the window and expect the
        /// sheet to close.
        func swipeDismiss(from element: XCUIElement, _ context: String) {
            let window = app.windows.firstMatch
            let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertTrue(display.waitForNonExistence(timeout: 10), "Paths sheet bounced back \(context)")
            XCTAssertTrue(open.waitForExistence(timeout: 10))
        }

        openPaths("Text")
        let text = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.paths.text.")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 15))
        swipeDismiss(from: text, "in text mode")

        openPaths("Image")
        let image = app.images["fst.paths.image"]
        let viewport = app.descendants(matching: .any)
            .matching(identifier: "fst.paths.image-viewport").firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 15))
        let fittedWidth = image.frame.width
        // The viewport's centre lies on the fitted image, where the magnify gesture is.
        viewport.pinch(withScale: 2, velocity: 2)
        XCTAssertGreaterThan(image.frame.width, fittedWidth, "Pinch did not zoom the path")
        XCTAssertTrue(display.exists, "Pinching closed the Paths sheet")
        let title = app.navigationBars.staticTexts.matching(NSPredicate(
            format: "label == %@ OR label BEGINSWITH %@", "Paths", "Paths · "
        )).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        swipeDismiss(from: title, "from the title bar")

        openPaths("Image")
        XCTAssertTrue(image.waitForExistence(timeout: 15))
        swipeDismiss(from: viewport, "with the image at its top edge")
    }

    /// A saved Settings path default initializes the next modal without erasing it.
    ///
    /// - Throws: A disconnected setting, unavailable modal or lost original preference.
    @MainActor
    func testSongPathsDefaultViewFollowsSettings() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let setting = app.descendants(matching: .any).matching(
            identifier: "fst.settings.path-default-view"
        ).firstMatch
        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: setting, in: app)
        XCTAssertTrue(setting.waitForExistence(timeout: 10))
        SongsUITestSupport.reveal(setting, in: app, scrollingUp: false)
        // Inline accordion: the header speaks "<choice>, Collapsed|Expanded" and expands
        // in place; options stay on Settings and mark the current one Selected.
        let collapsedValue = try XCTUnwrap(setting.value as? String)
        let original = try XCTUnwrap(collapsedValue.components(separatedBy: ", ").first)
        XCTAssertTrue(
            ["Image", "Text"].contains(original) && collapsedValue.hasSuffix(", Collapsed"),
            "Unexpected path setting value \(collapsedValue); label: \(setting.label)"
        )
        let changed = original == "Image" ? "Text" : "Image"
        setting.tap()
        XCTAssertEqual(setting.value as? String, "\(original), Expanded")
        let current = app.buttons["fst.settings.path-default-view.\(original.lowercased())"]
        XCTAssertTrue(current.waitForExistence(timeout: 10))
        XCTAssertTrue(current.isSelected)
        let option = app.buttons["fst.settings.path-default-view.\(changed.lowercased())"]
        XCTAssertFalse(option.isSelected)
        option.tap()
        XCTAssertEqual(setting.value as? String, "\(changed), Expanded")
        XCTAssertTrue(option.isSelected)
        XCTAssertTrue(setting.exists, "Choosing must not navigate away")

        SongsUITestSupport.rootControl("Songs", app: app).tap()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        SongsUITestSupport.collapseSidebarOnPad(app)
        let open = app.buttons["fst.song-detail.paths"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        PathsUITestSupport.dismissKaraokeNotice(in: app)
        let display = pathsMenu("fst.paths.display", in: app)
        XCTAssertTrue(display.waitForExistence(timeout: 10))
        XCTAssertTrue(menuShows(changed, display), "View: \(display.label)")
        if changed == "Text" {
            XCTAssertTrue(app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.paths.text."))
                .firstMatch.waitForExistence(timeout: 15))
        } else {
            XCTAssertTrue(app.images["fst.paths.image"].waitForExistence(timeout: 15))
        }
        app.buttons["fst.paths.close"].tap()

        if UIDevice.current.userInterfaceIdiom == .pad {
            let sidebar = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] %@", "sidebar")
            ).firstMatch
            XCTAssertTrue(sidebar.waitForExistence(timeout: 10))
            sidebar.tap()
        }
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: setting, in: app)
        SongsUITestSupport.reveal(setting, in: app, scrollingUp: false)
        if (setting.value as? String)?.hasSuffix(", Collapsed") == true { setting.tap() }
        app.buttons["fst.settings.path-default-view.\(original.lowercased())"].tap()
        XCTAssertEqual(setting.value as? String, "\(original), Expanded")
    }

    /// Warn once per Paths opening, after the path loads, until the explicit persistent
    /// choice survives cold launch.
    ///
    /// - Throws: Missing or low-contrast warning, ignored choice or forgotten dismissal.
    @MainActor
    func testPathUnavailableWarningCanPersistAcrossColdLaunch() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_UI_TEST_RESET_PATH_WARNING"] = "1"
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        let open = app.buttons["fst.song-detail.paths"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let warning = app.alerts["Some Instruments Unavailable"]
        XCTAssertTrue(warning.waitForExistence(timeout: 10))
        PathsUITestSupport.assertKaraokeNoticeFollowsLoadedChart(in: app, "first opening")
        XCTAssertTrue(warning.staticTexts[
            "Karaoke is not available for path visualization yet."
        ].exists)
        XCTAssertTrue(warning.buttons["OK"].exists)
        XCTAssertTrue(warning.buttons["Don't show again"].exists)
        XCTAssertTrue(warning.buttons["OK"].isHittable)
        XCTAssertTrue(
            warning.buttons.matching(identifier: "fst.paths.warning.dismiss")
                .allElementsBoundByIndex.contains(where: \.isHittable)
        )
        SongsUITestSupport.record(app, name: "song-path-karaoke-warning-first")
        let title = warning.staticTexts["Some Instruments Unavailable"]
        try SongsUITestSupport.assertHeaderContrast(title, in: app)
        var acceptedSystemTitleContrast = false
        try app.performAccessibilityAudit(for: .contrast) { issue in
            let attachment = XCTAttachment(
                string: "\(issue.auditType): \(issue.element?.identifier ?? "unidentified"): "
                    + "\(issue.element?.label ?? "unidentified"): "
                    + "\(String(describing: issue.element?.frame))"
            )
            attachment.name = "paths-warning-audit-node"
            attachment.lifetime = .keepAlways
            self.add(attachment)
            // The rendered system alert title passes 4.5:1, but iOS 26.5 flags its UILabel.
            guard UIDevice.current.userInterfaceIdiom == .phone,
                  UIDevice.current.systemVersion == "26.5",
                  issue.auditType == .contrast,
                  issue.element?.identifier == "",
                  issue.element?.label == title.label,
                  !acceptedSystemTitleContrast else {
                return false
            }
            acceptedSystemTitleContrast = true
            return true
        }
        warning.buttons["OK"].tap()
        let display = pathsMenu("fst.paths.display", in: app)
        XCTAssertTrue(display.waitForExistence(timeout: 10))
        app.buttons["fst.paths.close"].tap()

        open.tap()
        XCTAssertTrue(warning.waitForExistence(timeout: 10))
        PathsUITestSupport.assertKaraokeNoticeFollowsLoadedChart(in: app, "next opening")
        SongsUITestSupport.record(app, name: "song-path-karaoke-warning-next-opening")
        let permanent = try XCTUnwrap(
            warning.buttons.matching(identifier: "fst.paths.warning.dismiss")
                .allElementsBoundByIndex.first(where: \.isHittable)
        )
        permanent.tap()
        XCTAssertTrue(display.waitForExistence(timeout: 10))
        app.buttons["fst.paths.close"].tap()

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_PATH_WARNING")
        app.launch()
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(display.waitForExistence(timeout: 10))
        XCTAssertFalse(warning.waitForExistence(timeout: 3))
        SongsUITestSupport.record(app, name: "song-path-karaoke-warning-suppressed-after-cold-launch")
        app.buttons["fst.paths.close"].tap()

        app.terminate()
        app.launchEnvironment["FST_UI_TEST_RESET_PATH_WARNING"] = "1"
        app.launch()
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        open.tap()
        XCTAssertTrue(warning.waitForExistence(timeout: 10))
        warning.buttons["OK"].tap()
        app.buttons["fst.paths.close"].tap()
        app.terminate()
    }

    /// Show ten real fixture score rows, then open the independent full Solo page.
    ///
    /// - Throws: Missing native top-score rows, incorrect top parameter or hidden action.
    @MainActor
    func testSongDetailShowsTopScorePreviewAndFullChart() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        SongsUITestSupport.collapseSidebarOnPad(app)
        let viewFull = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        XCTAssertTrue(viewFull.waitForExistence(timeout: 15))
        let first = previewText("fixture-player-1", "#1", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Fixture Player 1"].exists)
        let previewNonFC = previewText("fixture-player-1", "Accuracy 98%", in: app)
        let previewFC = previewText("fixture-player-2", "Full combo, accuracy 98%", in: app)
        XCTAssertTrue(previewNonFC.waitForExistence(timeout: 10))
        XCTAssertEqual(previewNonFC.label, "Accuracy 98%")
        XCTAssertTrue(previewFC.exists)
        XCTAssertEqual(previewFC.label, "Full combo, accuracy 98%")
        try SongsUITestSupport.assertScoreAccuracyAccent(previewNonFC, fullCombo: false)
        try SongsUITestSupport.assertScoreAccuracyAccent(previewFC, fullCombo: true)
        let previewScoreOne = previewText("fixture-player-1", "99,900", in: app)
        let previewScoreTwo = previewText("fixture-player-2", "99,800", in: app)
        SongsUITestSupport.assertAlignedScoreColumn(
            firstScore: previewScoreOne, secondScore: previewScoreTwo,
            firstBadge: previewNonFC, secondBadge: previewFC
        )
        let previewScoreThree = previewText("fixture-player-3", "99,700", in: app)
        let previewScoreFour = previewText("fixture-player-4", "99,600", in: app)
        SongsUITestSupport.assertAlignedScoreEnds(previewScoreOne, previewScoreThree)
        SongsUITestSupport.assertAlignedScoreEnds(previewScoreOne, previewScoreFour)
        XCTAssertFalse(previewRow("fixture-player-3", in: app)
            .descendants(matching: .staticText)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "accuracy")).firstMatch.exists)
        let previewFCWithoutAccuracy = previewText(
            "fixture-player-4", "Full combo; accuracy unavailable", in: app
        )
        XCTAssertTrue(previewFCWithoutAccuracy.exists)
        let previewQuery = try await SongsUITestSupport.latestFixtureScoreQuery()
        XCTAssertEqual(previewQuery.top, 10)
        XCTAssertEqual(previewQuery.offset, 0)
        XCTAssertNil(previewQuery.leeway)
        XCTAssertFalse(previewRow("fixture-player-11", in: app).exists)
        SongsUITestSupport.record(app, name: "song-detail-real-top-scores")
        try SongsUITestSupport.assertHeaderContrast(
            previewText("fixture-player-1", "Fixture Player 1", in: app), in: app,
            hitTarget: previewRow("fixture-player-1", in: app)
        )

        // Issue #33: a top-ten row is one button that opens that player's profile.
        let secondRow = previewRow("fixture-player-2", in: app)
        XCTAssertEqual(secondRow.elementType, .button)
        XCTAssertEqual(
            secondRow.label, "#2, Fixture Player 2, 99,800, Full combo, accuracy 98%"
        )
        secondRow.tap()
        XCTAssertTrue(
            SongsUITestSupport.playerPage(in: app).waitForExistence(timeout: 10),
            "Row did not open the profile"
        )
        SongsUITestSupport.assertPlayerTitle("Fixture Player 2", in: app)
        SongsUITestSupport.record(app, name: "song-detail-preview-row-opens-profile")
        app.buttons["BackButton"].tap()
        XCTAssertTrue(viewFull.waitForExistence(timeout: 10))

        SongsUITestSupport.reveal(viewFull, in: app, scrollingUp: true)
        viewFull.tap()
        XCTAssertTrue(app.buttons["fst.song-leaderboard.page-next"].waitForExistence(timeout: 10))
        let fullQuery = try await SongsUITestSupport.latestFixtureScoreQuery(fullOnly: true)
        XCTAssertEqual(fullQuery.top, 25)
        XCTAssertEqual(fullQuery.offset, 0)
        let fullNonFC = app.staticTexts["fst.score.accuracy.fixture-player-1"]
        let fullFC = app.staticTexts["fst.score.accuracy.fixture-player-2"]
        XCTAssertTrue(fullNonFC.waitForExistence(timeout: 10))
        XCTAssertEqual(fullNonFC.label, "Accuracy 98%")
        XCTAssertTrue(fullFC.exists)
        XCTAssertEqual(fullFC.label, "Full combo, accuracy 98%")
        try SongsUITestSupport.assertScoreAccuracyAccent(fullNonFC, fullCombo: false)
        try SongsUITestSupport.assertScoreAccuracyAccent(fullFC, fullCombo: true)
        let fullRowOne = app.descendants(matching: .any)
            .matching(identifier: "fst.song-leaderboard.row.fixture-player-1").firstMatch
        let fullRowTwo = app.descendants(matching: .any)
            .matching(identifier: "fst.song-leaderboard.row.fixture-player-2").firstMatch
        let fullScoreOne = fullRowOne.descendants(matching: .staticText)
            .matching(NSPredicate(format: "label == %@", "99,900")).firstMatch
        let fullScoreTwo = fullRowTwo.descendants(matching: .staticText)
            .matching(NSPredicate(format: "label == %@", "99,800")).firstMatch
        SongsUITestSupport.assertAlignedScoreColumn(
            firstScore: fullScoreOne, secondScore: fullScoreTwo,
            firstBadge: fullNonFC, secondBadge: fullFC
        )
        let fullRowThree = app.descendants(matching: .any)
            .matching(identifier: "fst.song-leaderboard.row.fixture-player-3").firstMatch
        let fullRowFour = app.descendants(matching: .any)
            .matching(identifier: "fst.song-leaderboard.row.fixture-player-4").firstMatch
        let fullScoreThree = fullRowThree.descendants(matching: .staticText)
            .matching(NSPredicate(format: "label == %@", "99,700")).firstMatch
        let fullScoreFour = fullRowFour.descendants(matching: .staticText)
            .matching(NSPredicate(format: "label == %@", "99,600")).firstMatch
        SongsUITestSupport.assertAlignedScoreEnds(fullScoreOne, fullScoreThree)
        SongsUITestSupport.assertAlignedScoreEnds(fullScoreOne, fullScoreFour)
        XCTAssertFalse(app.staticTexts["fst.score.accuracy.fixture-player-3"].exists)
        let fullFCWithoutAccuracy = app.staticTexts["fst.score.accuracy.fixture-player-4"]
        XCTAssertTrue(fullFCWithoutAccuracy.exists)
        XCTAssertEqual(fullFCWithoutAccuracy.label, "Full combo; accuracy unavailable")
        try SongsUITestSupport.assertScoreAccuracyAccent(fullFCWithoutAccuracy, fullCombo: true)
        XCTAssertLessThanOrEqual(
            abs(fullNonFC.frame.minX - fullFCWithoutAccuracy.frame.minX), 1,
            "FC without accuracy must retain the same badge column"
        )
        SongsUITestSupport.record(app, name: "solo-fc-versus-graded-accuracy")
    }

    /// PWA parity (gaps #6-#8): big instrument card header, the full-leaderboard action
    /// under the rows, the Item Shop action in the toolbar, and the song identity
    /// pinned in the navigation bar only once the hero title scrolls under it.
    ///
    /// - Throws: A missing header, a top-placed link, a duplicated or missing title.
    @MainActor
    func testSongDetailPinnedTitleAndCardLayout() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launch()
        defer { app.terminate() }
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        SongsUITestSupport.collapseSidebarOnPad(app)

        let header = app.descendants(matching: .any)
            .matching(identifier: "fst.song-detail.card-header.Solo_Guitar").firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        XCTAssertTrue(header.label.hasPrefix("Lead"), header.label)
        XCTAssertTrue(
            header.label.contains("26 entries"),
            "Total entries must be the header subtitle: \(header.label)"
        )
        XCTAssertTrue(header.isHittable)
        let shop = app.descendants(matching: .any)
            .matching(identifier: "fst.song-detail.shop").firstMatch
        XCTAssertTrue(shop.waitForExistence(timeout: 10), "Item Shop action missing")
        XCTAssertTrue(shop.isHittable)
        // The pulsing toolbar action carries the status; the hero chip is gone.
        XCTAssertTrue(shop.label.contains("New in the Item Shop"), shop.label)
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(identifier: "fst.song-detail.shop-badge").firstMatch.exists)

        let pinned = app.descendants(matching: .any)
            .matching(identifier: "fst.song-detail.pinned-title").firstMatch
        #if FST_UIKIT_PORT
        let pinnedName = "Fixture Pulse, Synthetic Quartet · 2026"
        #else
        let pinnedName = "Fixture Pulse"
        #endif
        let pinnedShown = NSPredicate(format: "exists == true AND label == %@", pinnedName)
        XCTAssertFalse(
            pinned.exists && pinned.isHittable,
            "Pinned title announced while the hero title is visible"
        )
        SongsUITestSupport.record(app, name: "song-detail-pinned-title-hidden")

        let tenth = previewText("fixture-player-10", "#10", in: app)
        XCTAssertTrue(tenth.waitForExistence(timeout: 15))
        app.swipeUp()
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [expectation(for: pinnedShown, evaluatedWith: pinned)], timeout: 10
            ),
            .completed, "Song title did not pin to the navigation bar"
        )
        XCTAssertLessThan(
            pinned.frame.minY, app.windows.firstMatch.frame.height * 0.2,
            "Pinned title is not in the navigation bar"
        )
        #if FST_UIKIT_PORT
        let caption = "Synthetic Quartet · 2026"
        let painted = RecognizedText.recognize(pinned, label: caption, frame: pinned.frame)
        XCTAssertTrue(RecognizedText.showsWhole(caption, in: painted.text),
                      "The pinned header must paint the whole artist and year: \(painted)")
        #endif
        SongsUITestSupport.record(app, name: "song-detail-pinned-title-shown")

        let viewFull = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        XCTAssertTrue(viewFull.waitForExistence(timeout: 10))
        XCTAssertEqual(viewFull.label, "View Full Leaderboard, Lead")
        XCTAssertGreaterThan(
            viewFull.frame.minY, tenth.frame.maxY,
            "View full leaderboard must sit under the ten preview rows"
        )

        app.swipeDown()
        app.swipeDown()
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [expectation(
                    for: NSPredicate(format: "hittable == false OR exists == false"),
                    evaluatedWith: pinned
                )], timeout: 10
            ),
            .completed, "Pinned title stayed after the hero returned"
        )
    }

    /// Probe system accessibility scrolling to the last score in a populated preview,
    /// then confirm the row is a button that opens another page (issue #33).
    ///
    /// - Throws: A stalled offscreen score target, missing preview row or profile.
    @MainActor
    func testOffscreenDetailScoreRemainsReachable() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8774"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        let first = previewText("fixture-player-1", "#1", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        let tenthRow = previewRow("fixture-player-10", in: app)
        XCTAssertTrue(tenthRow.waitForExistence(timeout: 10))
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertFalse(tenthRow.isHittable, "The last score did not start offscreen")
        }
        // Each row is one button (issue #33): VoiceOver hears it as a button, and
        // activating the offscreen row scrolls it into view and opens the profile.
        XCTAssertEqual(
            tenthRow.label, "#10, Fixture Player 10, 99,000, Full combo, accuracy 98%"
        )
        SongsUITestSupport.record(app, name: "song-detail-tenth-row-offscreen")
        // This listener closes after its first score read, so only the push itself
        // is asserted here; the profile content is covered on the 8765 service.
        tenthRow.tap()
        XCTAssertTrue(
            app.buttons["BackButton"].waitForExistence(timeout: 10) && !tenthRow.isHittable,
            "Activating the revealed preview row did not open another page"
        )
        app.buttons["BackButton"].tap()
        XCTAssertTrue(
            tenthRow.waitForExistence(timeout: 10) && tenthRow.isHittable,
            "Back did not return to the revealed preview row"
        )
        SongsUITestSupport.record(app, name: "song-detail-tenth-row-restored")
    }

    /// A chart with no scores says so in its header and offers no View full action
    /// (operator batch 3; web shows View All only with rows), without inventing a score.
    ///
    /// - Throws: A missing empty header, a leftover View full action or an unreachable card.
    @MainActor
    func testEmptyChartShowsNoScoresHeaderWithoutViewFull() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        let lead = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        XCTAssertTrue(lead.waitForExistence(timeout: 15), "Lead has rows and keeps View full")
        let bassHeader = app.descendants(matching: .any)
            .matching(identifier: "fst.song-detail.card-header.Solo_Bass").firstMatch
        XCTAssertTrue(bassHeader.waitForExistence(timeout: 15))
        for _ in 0..<6 where !bassHeader.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(bassHeader.isHittable)
        let emptyHeader = NSPredicate(format: "label CONTAINS %@", "No scores recorded yet")
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [expectation(for: emptyHeader, evaluatedWith: bassHeader)], timeout: 10
            ),
            .completed, "Empty Bass header: \(bassHeader.label)"
        )
        XCTAssertFalse(
            app.buttons["fst.song-detail.leaderboard.Solo_Bass"].exists,
            "An empty chart must not offer View full leaderboard"
        )
        SongsUITestSupport.record(app, name: "song-detail-empty-bass-header")
    }

    /// Band leaderboard previews (issue #34): Duos, Trios and Quads follow the solo
    /// cards; each band row is one drill-down button to Band Detail, the selected
    /// player's band outside the top rows is appended, an empty size explains itself
    /// and View full opens that size's song band leaderboard.
    ///
    /// Needs a fixture service started from this revision (the shared `:8765`
    /// listener may predate the `/bands/all` route):
    ///
    ///     python3 tools/mock_service.py --port 18934
    ///
    /// - Throws: A missing section, row, appended band or destination.
    @MainActor
    func testSongBandPreviewsLinkToBandsAndFullBandLeaderboard() throws {
        continueAfterFailure = false
        let origin = "http://127.0.0.1:18934"
        let probe = expectation(description: "band fixture probe")
        var reachable = false
        URLSession.shared.dataTask(with: URL(string: "\(origin)/api/leaderboard/fixture-pulse/bands/all")!) { _, response, _ in
            reachable = (response as? HTTPURLResponse)?.statusCode == 200
            probe.fulfill()
        }.resume()
        wait(for: [probe], timeout: 5)
        try XCTSkipUnless(reachable, "Start `mock_service.py --port 18934` from this revision")
        XCUIDevice.shared.orientation = .portrait
        let app = FestivalApp.makeApp([
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_API_BASE_URL": origin,
        ])
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        func any(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }
        XCTAssertTrue(any("fst.song-detail.intensity").waitForExistence(timeout: 20))
        let first = app.buttons["fst.song-detail.band-row.Band_Duets.0"]
        for _ in 0..<12 where !(first.exists && first.isHittable) { app.swipeUp() }
        XCTAssertTrue(first.isHittable, "No Duos band preview row")
        XCTAssertEqual(
            first.label,
            "Rank 1, Band 1 Member A + Band 1 Member B, score 94,500, 5 stars, full combo, accuracy 96.5%"
        )
        let selected = app.buttons["fst.song-detail.band-selected.Band_Duets"]
        XCTAssertTrue(selected.exists, "The selected player's rank-29 band was not appended")
        XCTAssertTrue(selected.label.hasPrefix("Your band, Rank 29, "), selected.label)
        let viewFull = app.buttons["fst.song-detail.band-leaderboard.Band_Duets"]
        for _ in 0..<4 where !viewFull.isHittable { app.swipeUp() }
        XCTAssertEqual(viewFull.label, "View Full Leaderboard, Duos")
        if UIDevice.current.userInterfaceIdiom == .phone {
            // Text scrolled under a bar's scroll-edge fade is intentionally dimmed. The
            // auditor also flags wrapped text on translucent glass cards that renders
            // well above 4.5:1, so measure the composited pixels instead for those.
            let barBottom = app.navigationBars.firstMatch.frame.maxY
            let tabTop = app.tabBars.firstMatch.exists
                ? app.tabBars.firstMatch.frame.minY : app.windows.firstMatch.frame.maxY
            try app.performAccessibilityAudit(for: .all) { issue in
                // The shared toolbar (profile avatar) and text under its scroll-edge
                // fade are outside this feature and covered by their own journeys.
                if let frame = issue.element?.frame, frame.minY < barBottom { return true }
                if issue.auditType == .contrast, let element = issue.element {
                    let frame = element.frame
                    if frame.maxY > tabTop { return true }
                    try SongsUITestSupport.assertHeaderContrast(element, in: app)
                    return true
                }
                XCTFail(
                    "Band preview audit: \(issue.compactDescription); "
                        + "element=\(issue.element?.identifier ?? "unidentified"), "
                        + "label=\(issue.element?.label ?? "unidentified"), "
                        + "frame=\(String(describing: issue.element?.frame))"
                )
                return false
            }
        }
        SongsUITestSupport.record(app, name: "song-detail-band-previews")

        viewFull.tap()
        XCTAssertTrue(
            any("fst.song-band-leaderboard.band-type-menu").waitForExistence(timeout: 15),
            "View full did not open the song band leaderboard"
        )
        app.buttons["BackButton"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        for _ in 0..<4 where !first.isHittable { app.swipeDown() }
        first.tap()
        XCTAssertTrue(
            app.buttons["BackButton"].waitForExistence(timeout: 10) && !first.isHittable,
            "A band preview row did not open Band Detail"
        )
        app.buttons["BackButton"].tap()

        let quads = any("fst.song-detail.band-empty.Band_Quad")
        for _ in 0..<8 where !(quads.exists && quads.isHittable) { app.swipeUp() }
        XCTAssertTrue(quads.exists, "Quads has no rows and must show its empty state")
        XCTAssertFalse(app.buttons["fst.song-detail.band-leaderboard.Band_Quad"].exists)
    }

    /// Selected-row rule (issue #307): the selected player's band appended after the
    /// Duos preview jumps to its page of the full band board (rank 29 → page 2) with
    /// the row highlighted and scrolled into view, like the solo spotlight row. The
    /// board's pinned band footer then follows the Solo footer: "Open band" while the
    /// row is on screen, "Jump to your band's position" from another page.
    ///
    /// Reaches the Duos section through Quick Links rather than swiping, so the
    /// journey never drags Song Detail (repeated drags there can trip the known
    /// main-thread render loop). Needs `python3 tools/mock_service.py --port 18934`.
    ///
    /// - Throws: A missing row, footer, label or destination.
    @MainActor
    func testSelectedBandRowAndFooterJumpOrOpenLikeTheSoloSpotlight() throws {
        continueAfterFailure = false
        let origin = "http://127.0.0.1:18934"
        let probe = expectation(description: "band fixture probe")
        var reachable = false
        let board = "\(origin)/api/leaderboard/fixture-pulse/bands/Band_Duets?top=25&offset=25&accountId=fixture-player-1"
        URLSession.shared.dataTask(with: URL(string: board)!) { data, response, _ in
            // A listener from an older revision has no rank-29 selected band.
            reachable = (response as? HTTPURLResponse)?.statusCode == 200
                && data.map { String(decoding: $0, as: UTF8.self).contains("\"selectedPlayerEntry\":{") } == true
            probe.fulfill()
        }.resume()
        wait(for: [probe], timeout: 5)
        try XCTSkipUnless(reachable, "Start `mock_service.py --port 18934` from this revision")
        XCUIDevice.shared.orientation = .portrait
        let app = FestivalApp.makeApp([
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_API_BASE_URL": origin,
        ])
        app.launch()
        func any(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }
        func waitHittable(_ element: XCUIElement, _ message: String) {
            expectation(for: NSPredicate(format: "exists == true AND isHittable == true"), evaluatedWith: element)
            waitForExpectations(timeout: 15) { error in
                if error != nil { XCTFail(message) }
            }
        }
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        XCTAssertTrue(any("fst.song-detail.intensity").waitForExistence(timeout: 20))
        let quickLinks = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(quickLinks.waitForExistence(timeout: 15))
        quickLinks.tap()
        let duos = FestivalApp.quickLinkRow("band-Band_Duets", label: "Duos", in: app)
        XCTAssertTrue(duos.waitForExistence(timeout: 10), "Quick Links has no Duos section")
        duos.tap()

        // Song Detail: the appended selected band names its destination.
        let selected = app.buttons["fst.song-detail.band-selected.Band_Duets"]
        waitHittable(selected, "Quick Links did not bring the appended Duos band into view")
        XCTAssertTrue(selected.label.hasPrefix("Your band, Rank 29, "), selected.label)
        selected.tap()

        // Full board, page 2: the band's row is revealed and highlighted ("Your band").
        let focused = app.buttons["fst.song-band-leaderboard.row.fixture-band-fixture-player-1:29"]
        waitHittable(focused, "The selected band row did not open the full board on its row")
        XCTAssertTrue(any("fst.song-band-leaderboard.band-type-menu").exists)
        XCTAssertTrue(focused.label.hasPrefix("Your band, Rank 29, "), focused.label)
        SongsUITestSupport.record(app, name: "song-band-leaderboard-focused")

        // The row is on screen, so the pinned footer opens the band.
        let open = app.buttons["fst.song-band-leaderboard.spotlight-open"]
        waitHittable(open, "The band footer does not offer Open band while its row is visible")
        XCTAssertEqual(open.label, "Your band's rank, 29th. Open band.")

        // From page 1 the same footer jumps back to the band's page and row.
        let firstPage = app.buttons["fst.song-band-leaderboard.page-first"]
        waitHittable(firstPage, "No first-page pager button")
        firstPage.tap()
        let jump = app.buttons["fst.song-band-leaderboard.spotlight-jump"]
        waitHittable(jump, "The band footer does not offer a jump from page 1")
        XCTAssertEqual(jump.label, "Your band's rank, 29th. Jump to your band's position.")
        XCTAssertFalse(focused.exists, "Page 1 must not list rank 29")
        SongsUITestSupport.record(app, name: "song-band-leaderboard-footer-jump")
        jump.tap()
        waitHittable(focused, "The band footer did not jump to its row")
        waitHittable(open, "After the jump the footer must open the band")

        // Open band leaves the board for Band Detail.
        open.tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: open)
        waitForExpectations(timeout: 15) { error in
            if error != nil { XCTFail("Open band did not leave the full band board") }
        }
        XCTAssertTrue(app.buttons["BackButton"].waitForExistence(timeout: 10))
    }

    /// Score history's preview lives on the song page (operator batch 6.39): with a
    /// selected player the Score History section appears after Intensity with the shared
    /// instrument selector, the chart and the best scores; there is no per-card history
    /// link, and two scores need no View All Scores (issue #324: only more than five do).
    ///
    /// - Throws: A missing section, selector, chart or row, or a navigation away.
    @MainActor
    func testScoreHistoryLivesOnTheSongPage() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = FestivalApp.makeApp([
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_API_BASE_URL": "http://127.0.0.1:8765",
        ])
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        func any(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }
        XCTAssertTrue(any("fst.song-detail.intensity").waitForExistence(timeout: 20))
        let chart = any("fst.song-detail.history.chart")
        for _ in 0..<6 where !chart.exists { app.swipeUp() }
        XCTAssertTrue(chart.waitForExistence(timeout: 10), "No Score History chart on the song page")
        let selector = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "fst.song-detail.history.instrument.")
        ).firstMatch
        XCTAssertTrue(selector.exists, "The Score History instrument selector is missing")
        XCTAssertTrue(any("fst.song-detail.history.row.0").exists, "No best-score row")
        XCTAssertFalse(app.buttons["fst.song-detail.history.Solo_Guitar"].exists, "The old per-card history link is back")
        XCTAssertTrue(any("fst.song-detail.intensity").exists, "Score history navigated away from the song page")
        XCTAssertFalse(any("fst.song-detail.history.view-all").exists, "Two scores offered View All Scores")
        SongsUITestSupport.record(app, name: "song-detail-score-history")
    }

    /// View All Scores (issue #324, web `ScoreHistoryChart` → `PlayerHistoryPage`): with
    /// more than five Lead scores the song page lists the best five and pushes a separate
    /// Score History page listing all eight, best first, with Sort (Date, Score, Accuracy,
    /// Season) in the page tools; choosing Date reorders the rows. Needs
    /// `tools/mock_service.py --port 18831` (its `fixture-history-multi` account).
    ///
    /// - Throws: A missing button, page, row or sort control.
    @MainActor
    func testViewAllScoresOpensTheSortableHistoryPage() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = FestivalApp.makeApp([
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_PROFILE": "fixture-history-multi:Multi History",
            "FST_API_BASE_URL": "http://127.0.0.1:18831",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        func any(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }
        XCTAssertTrue(any("fst.song-detail.intensity").waitForExistence(timeout: 20))
        let viewAll = any("fst.song-detail.history.view-all")
        for _ in 0..<8 where !viewAll.isHittable { app.swipeUp() }
        XCTAssertTrue(viewAll.waitForExistence(timeout: 10), "No View All Scores (is the 18831 fixture running?)")
        XCTAssertTrue(any("fst.song-detail.history.row.4").exists, "The song page lists five scores")
        XCTAssertFalse(any("fst.song-detail.history.row.5").exists, "The song page grew past five scores")
        viewAll.tap()

        let history = any("fst.history")
        XCTAssertTrue(history.waitForExistence(timeout: 10), "View All Scores did not open the page")
        let first = history.staticTexts["fst.history.row.0"]
        let second = history.staticTexts["fst.history.row.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 10), "The history page has no readable score rows")
        XCTAssertTrue(first.label.filter { !$0.isWhitespace }.contains("850,000"))
        XCTAssertTrue(first.label.contains("best score"), "Score descending puts the best first")
        XCTAssertTrue(second.exists)
        XCTAssertGreaterThanOrEqual(first.frame.height, 44)
        XCTAssertEqual(second.frame.minY - first.frame.minY, 54, accuracy: 1, "Score cards are visually separate")
        XCTAssertFalse(any("fst.song-detail.intensity").exists, "View All Scores expanded the song page")
        let lastRow = any("fst.history.row.7")
        for _ in 0..<4 where !lastRow.exists { app.swipeUp() }
        XCTAssertTrue(lastRow.exists, "The history page lists all eight Lead scores")
        SongsUITestSupport.record(app, name: "player-history-page")

        let sortID = "fst.history.sort.open"
        let sort = app.buttons[sortID]
        ShellUITestSupport.tapToolbarItem(sortID, overflowLabels: ["Sort", "Sort, Score, descending"], in: app)
        XCTAssertTrue(app.staticTexts["Sort Player Scores"].waitForExistence(timeout: 5))
        XCTAssertFalse(sort.isHittable, "The covered page tool cannot receive input")
        for mode in ["Date", "Score", "Accuracy", "Season"] {
            XCTAssertTrue(app.buttons[mode].exists || app.staticTexts[mode].exists, "\(mode) mode is missing")
        }
        (app.buttons["Date"].exists ? app.buttons["Date"] : app.staticTexts["Date"]).tap()
        let ascending = app.buttons["fst.history.sort.direction.ascending"]
        ascending.tap()
        XCTAssertEqual(ascending.label, "Ascending")
        XCTAssertTrue(ascending.isSelected)
        XCTAssertFalse(app.buttons["fst.history.sort.direction.descending"].isSelected)
        SongsUITestSupport.record(app, name: "player-history-sort")
        app.buttons["fst.history.sort.close"].tap()
        if sort.isHittable {
            if sort.label == "Sort" {
                XCTAssertEqual(sort.value as? String, "Date, ascending")
            } else {
                XCTAssertEqual(sort.label, "Sort, Date, ascending")
            }
        }
        // The fixture's oldest Lead score is its lowest; the best moves to the end.
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.filter { !$0.isWhitespace }.contains("610,000"), "Oldest first: \(first.label)")
        XCTAssertFalse(first.label.contains("best score"), "The highlight stayed on the first row")
        ShellUITestSupport.tapToolbarItem(sortID, overflowLabels: ["Sort", "Sort, Date, ascending"], in: app)
        XCTAssertTrue(ascending.waitForExistence(timeout: 5))
        XCTAssertTrue(ascending.isSelected, "The shared form reopened with the applied direction")
        XCTAssertTrue(app.buttons["Date"].isSelected, "The shared form reopened with the applied mode")
    }

    /// Switching the Score History instrument (issue #31) swaps the graph inside a card of
    /// one size: Lead pages and Bass fits one page, yet the best-scores list under the card
    /// does not move, and the space kept for the pager is not exposed to VoiceOver.
    /// Needs `tools/mock_service.py --port 18831` (its `fixture-history-multi` account).
    ///
    /// - Throws: A missing section, a swap that never lands or a card that resizes.
    @MainActor
    func testScoreHistoryInstrumentSwitchKeepsTheCardSize() throws {
        try assertScoreHistorySwitchKeepsTheCardSize(reduceMotion: false)
    }

    /// The same switch with the app's Reduce Motion setting on: the swap is instant and the
    /// card still keeps its size (issue #31).
    ///
    /// - Throws: A missing section, a swap that never lands or a card that resizes.
    @MainActor
    func testScoreHistoryInstrumentSwitchUnderReduceMotion() throws {
        try assertScoreHistorySwitchKeepsTheCardSize(reduceMotion: true)
    }

    /// Open `fixture-pulse` as `fixture-history-multi`, then switch Lead → Bass → Lead.
    ///
    /// - Parameter reduceMotion: Launch with the app's Reduce Motion setting on.
    /// - Throws: An XCTest failure for a missing element, swap or a moved list.
    @MainActor
    private func assertScoreHistorySwitchKeepsTheCardSize(reduceMotion: Bool) throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = FestivalApp.makeApp([
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_PROFILE": "fixture-history-multi:Multi History",
            "FST_DEBUG_TAB": "songs",
            "FST_DEBUG_SONG": "fixture-pulse",
            "FST_API_BASE_URL": "http://127.0.0.1:18831",
        ])
        app.launchArguments += [
            "-fst.accessibility.reduceMotion", reduceMotion ? "YES" : "NO",
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
        ]
        app.launch()
        func any(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        }
        XCTAssertTrue(any("fst.song-detail.intensity").waitForExistence(timeout: 20))
        let chart = any("fst.song-detail.history.chart")
        for _ in 0..<6 where !chart.exists { app.swipeUp() }
        XCTAssertTrue(chart.waitForExistence(timeout: 10), "No Score History chart (is the 18831 fixture running?)")
        let row = any("fst.song-detail.history.row.0")
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(chart.label.hasPrefix("Lead"), chart.label)
        XCTAssertTrue(app.buttons["Back one page"].exists, "Lead's eight scores should page")
        let listTop = row.frame.minY
        let scoreAxis = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Score scale,")).firstMatch
        let accuracyAxis = app.staticTexts["Accuracy scale, 0% to 100%"]

        func assertAxis(ticks: [String], scale: String) {
            let spokenScale = "Score scale, 0 to \(scale)"
            XCTAssertEqual(scoreAxis.label, spokenScale)
            XCTAssertTrue(accuracyAxis.exists)
            for tick in ticks {
                XCTAssertFalse(app.staticTexts[tick].exists, "The visual tick \(tick) is not a separate reading stop")
            }
            let frame = scoreAxis.frame
            let evidence = RecognizedText.recognize(scoreAxis, label: ticks[0], frame: frame).text ?? ""
            let words = evidence.lowercased().split(whereSeparator: \.isWhitespace)
            for tick in ticks {
                XCTAssertTrue(words.contains(Substring(tick)), "Expected drawn \(tick) in \(evidence)")
            }
        }

        func choose(_ instrument: String, label: String) {
            app.buttons["fst.song-detail.history.instrument.\(instrument)"].tap()
            let landed = expectation(for: NSPredicate(format: "label BEGINSWITH %@", label), evaluatedWith: chart)
            wait(for: [landed], timeout: 5)
            XCTAssertEqual(row.frame.minY, listTop, accuracy: 0.5, "The Score History card changed size")
        }
        choose("Solo_Bass", label: "Bass")
        XCTAssertFalse(app.buttons["Back one page"].exists, "The reserved pager space is exposed for Bass")
        assertAxis(ticks: ["200k", "400k", "600k"], scale: "673k")
        SongsUITestSupport.record(app, name: reduceMotion ? "song-detail-history-switch-reduced" : "song-detail-history-switch")
        choose("Solo_Guitar", label: "Lead")
        XCTAssertTrue(app.buttons["Back one page"].exists, "Lead lost its pager")
        assertAxis(ticks: ["250k", "500k", "750k"], scale: "935k")

        let back = app.buttons["Back one entry"]
        let forward = app.buttons["Forward one entry"]
        let dates = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Dates,")).firstMatch
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.81))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.57))
        for _ in 0..<4 where !back.isHittable { start.press(forDuration: 0, thenDragTo: end) }
        XCTAssertTrue(back.isHittable)
        XCTAssertTrue(dates.exists)
        XCTAssertGreaterThanOrEqual(back.frame.height, 43.5)
        let newest = dates.label
        let chartFrame = chart.frame
        XCTAssertTrue(scoreAxis.exists && accuracyAxis.exists)
        XCTAssertEqual(scoreAxis.frame.width, 31, accuracy: 1, "Match the Swift Charts score gutter")
        XCTAssertEqual(accuracyAxis.frame.width, 34, accuracy: 1, "Match the Swift Charts accuracy gutter")
        XCTAssertEqual(scoreAxis.frame.minY, chartFrame.minY, accuracy: 1, "No extra space above the plot")
        XCTAssertEqual(dates.frame.height, 18, accuracy: 1, "One line of dates, not a reserved 24 pt band")
        XCTAssertFalse(forward.isEnabled)
        let detail = any("fst.song-detail.history.detail")
        XCTAssertFalse(detail.exists)
        XCTAssertEqual(row.frame.minY - back.frame.maxY, 15, accuracy: 1,
                       "Only card padding and the separator follow the pager when nothing is selected")
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 0.4)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertEqual(detail.elementType, .staticText)
        XCTAssertGreaterThanOrEqual(detail.frame.height, 44)
        XCTAssertTrue(detail.label.contains("season 40"), detail.label)
        XCTAssertEqual(detail.frame.minY - back.frame.maxY, 10, accuracy: 1,
                       "A selected score inserts its detail after the pager")
        XCTAssertEqual(row.frame.minY - detail.frame.maxY, 15, accuracy: 1,
                       "The detail reads before the best scores and introduces no extra space")
        back.tap()
        XCTAssertNotEqual(dates.label, newest, "The spoken date window did not move")
        let collapsed = NSPredicate { _, _ in
            !detail.exists && abs(row.frame.minY - back.frame.maxY - 15) <= 1
        }
        let restored = XCTNSPredicateExpectation(predicate: collapsed, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: FestivalApp.budget(5)), .completed,
                       "Paging clears the selected score's detail and restores the unselected gap")
        XCTAssertEqual(chart.frame, chartFrame, "Paging moved the chart card")
        XCTAssertTrue(forward.isEnabled)
        forward.tap()
        XCTAssertEqual(dates.label, newest)
        XCTAssertFalse(forward.isEnabled)
    }

    /// Page a song leaderboard and verify the song header stays while only the rows
    /// reload (issue #316; web `SongInfoHeader` sits outside its LoadGate).
    ///
    /// - Throws: An XCTest failure when the header leaves with the rows.
    @MainActor
    func testSoloLeaderboardHeaderStaysWhilePaging() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launch()

        let row = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "Fixture song row did not load")
        row.tap()
        let lead = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        XCTAssertTrue(lead.waitForExistence(timeout: 10), "Lead leaderboard action is missing")
        lead.tap()

        let next = app.buttons["fst.song-leaderboard.page-next"]
        let previous = app.buttons["fst.song-leaderboard.page-previous"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "Pagination is not reachable")
        SongsUITestSupport.collapseSidebarOnPad(app)
        let header = app.descendants(matching: .any)
            .matching(identifier: "fst.song-leaderboard.header").firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 10), "The song header is missing on page 1")
        let firstRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.song-leaderboard.row."))
            .firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 10), "Page 1 rows did not load")
        let pageInfo = app.descendants(matching: .any)["fst.song-leaderboard.page-info"]

        next.tap()
        XCTAssertTrue(header.exists, "The song header left with the rows on the next page")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
            pageInfo.exists && pageInfo.value as? String == "2 of 2"
        }, "The pager did not announce page 2 of 2")
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(identifier: "fst.song-leaderboard.row.fixture-player-26")
                .firstMatch.waitForExistence(timeout: 10),
            "Page 2 rows did not load"
        )
        XCTAssertTrue(header.exists, "The song header is missing on page 2")

        previous.tap()
        XCTAssertTrue(header.exists, "The song header left with the rows on the previous page")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
            pageInfo.exists && pageInfo.value as? String == "1 of 2"
        }, "The pager did not announce page 1 of 2")
        XCTAssertTrue(firstRow.waitForExistence(timeout: 10), "Page 1 rows did not return")
        XCTAssertTrue(header.exists, "The song header is missing after paging back")
    }

    // MARK: - Song header while paging (issue #316)

    /// Two scores realized in the same compact block must keep separate actions and spoken values.
    @MainActor
    func testCompactSoloScoresOpenTheTappedPlayer() throws {
        continueAfterFailure = false
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL, "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_SONG": "fixture-pulse", "FST_DEBUG_SONG_INSTRUMENT": "Solo_Guitar",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
        app.launch()
        let first = element("fst.song-leaderboard.row.fixture-player-1", in: app)
        let second = element("fst.song-leaderboard.row.fixture-player-2", in: app)
        XCTAssertTrue(second.waitForExistence(timeout: 15))
        XCTAssertTrue(first.staticTexts["Fixture Player 1"].exists)
        XCTAssertTrue(second.staticTexts["Fixture Player 2"].exists)
        XCTAssertGreaterThanOrEqual(second.frame.height, 44)
        XCTAssertGreaterThanOrEqual(second.frame.minY, first.frame.maxY - 0.5)
        second.tap()
        XCTAssertTrue(SongsUITestSupport.playerPage(in: app).waitForExistence(timeout: 10))
        SongsUITestSupport.assertPlayerTitle("Fixture Player 2", in: app)
    }

    /// Origin of the `--song-leaderboard-paging` fixture: `fixture-pulse` Lead has four
    /// pages, pages after the first take 3 s and page 4 fails with 500.
    private static let pagingOrigin = "http://127.0.0.1:18937"

    /// Skip unless the paging fixture runs from this revision:
    ///
    ///     python3 tools/mock_service.py --port 18937 --song-leaderboard-paging
    ///
    /// - Throws: `XCTSkip` without that listener.
    @MainActor
    private func requirePagingFixture() throws {
        let probe = expectation(description: "paging fixture probe")
        var reachable = false
        let board = "\(Self.pagingOrigin)/api/leaderboard/fixture-pulse/Solo_Guitar?top=25"
        URLSession.shared.dataTask(with: URL(string: board)!) { data, response, _ in
            reachable = (response as? HTTPURLResponse)?.statusCode == 200
                && data.map { String(decoding: $0, as: UTF8.self).contains("\"totalEntries\":100") } == true
            probe.fulfill()
        }.resume()
        wait(for: [probe], timeout: 5)
        try XCTSkipUnless(
            reachable, "Start `mock_service.py --port 18937 --song-leaderboard-paging` from this revision"
        )
    }

    /// Open `fixture-pulse` Lead's full leaderboard on the paging fixture.
    ///
    /// - Returns: The launched app, showing page 1's rows.
    @MainActor
    private func openPagingLeaderboard() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = Self.pagingOrigin
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15), "Fixture song row did not load")
        song.tap()
        let lead = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        XCTAssertTrue(lead.waitForExistence(timeout: 10), "Lead leaderboard action is missing")
        lead.tap()
        XCTAssertTrue(
            element("fst.song-leaderboard.row.fixture-player-1", in: app).waitForExistence(timeout: 10),
            "Page 1 rows did not load"
        )
        let pager = element("fst.song-leaderboard.page-info", in: app)
        XCTAssertTrue(pager.waitForExistence(timeout: 5), "The page indicator is missing")
        XCTAssertEqual(pager.value as? String, "1 of 4", "Expected four fixture pages")
        SongsUITestSupport.collapseSidebarOnPad(app)
        return app
    }

    /// First element with an accessibility identifier, of any type.
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Whether the in-list song header is on screen below the bar rather than under it.
    @MainActor
    private func headerShows(in app: XCUIApplication) -> Bool {
        let header = element("fst.song-leaderboard.header", in: app)
        guard header.exists, !header.frame.isEmpty else { return false }
        let bar = app.navigationBars.firstMatch
        return header.frame.maxY > (bar.exists ? bar.frame.maxY : 0) + 1
    }

    /// A failed page keeps the song header and swaps only the rows for the error and
    /// Retry (load-transition R4, song-leaderboard-header R5).
    ///
    /// - Throws: An XCTest failure when the error replaces the header.
    @MainActor
    func testSoloLeaderboardFailedPageKeepsHeader() throws {
        continueAfterFailure = false
        try requirePagingFixture()
        let app = openPagingLeaderboard()
        let header = element("fst.song-leaderboard.header", in: app)
        let heading = header.label
        XCTAssertFalse(heading.isEmpty, "The retained header must have a spoken title")
        XCTAssertTrue(headerShows(in: app), "The song header is missing on page 1")

        app.buttons["fst.song-leaderboard.page-last"].tap()
        XCTAssertTrue(
            element("fst.song-leaderboard.loading", in: app).waitForExistence(timeout: 2),
            "The reload spinner did not show"
        )
        XCTAssertTrue(headerShows(in: app), "The song header left while page 4 loaded")
        XCTAssertEqual(header.label, heading, "The header's title changed during reload")
        let retry = app.buttons["fst.service-status.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15), "Page 4's error did not show")
        XCTAssertTrue(headerShows(in: app), "The error replaced the song header")
        XCTAssertEqual(header.label, heading, "The error must not replace the header's title")
        XCTAssertTrue(retry.isHittable, "Retry is not reachable under the header")
        XCTAssertFalse(
            element("fst.song-leaderboard.row.fixture-player-1", in: app).exists,
            "Page 1 rows stayed under the error"
        )
        SongsUITestSupport.record(app, name: "song-leaderboard-failed-page-header")

        retry.tap()
        XCTAssertTrue(headerShows(in: app), "Retry removed the song header")
        XCTAssertTrue(retry.waitForExistence(timeout: 15), "Retrying page 4 did not fail again")
        XCTAssertTrue(headerShows(in: app), "The song header is missing after Retry")
    }

    /// Paging while the header is under the bar keeps the bar title and never brings
    /// the in-list header back; the new page starts at its first row.
    ///
    /// - Throws: An XCTest failure when the header flashes or the bar title leaves.
    @MainActor
    func testSoloLeaderboardPagingUnderBarKeepsPinnedTitle() throws {
        continueAfterFailure = false
        try requirePagingFixture()
        let app = openPagingLeaderboard()
        let pinned = element("fst.song-leaderboard.pinned-title", in: app)
        let list = app.collectionViews.firstMatch
        for _ in 0..<4 where !pinned.exists {
            list.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(pinned.waitForExistence(timeout: 3), "The bar title did not take over")
        XCTAssertFalse(headerShows(in: app), "The header is still on screen")

        app.buttons["fst.song-leaderboard.page-next"].tap()
        XCTAssertTrue(
            element("fst.song-leaderboard.loading", in: app).waitForExistence(timeout: 2),
            "The reload spinner did not show"
        )
        // Page 2 takes 3 s: sample the bar and header while the spinner runs.
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            XCTAssertTrue(pinned.exists, "The bar title left while page 2 loaded")
            XCTAssertFalse(headerShows(in: app), "The in-list header came back while page 2 loaded")
        }
        let firstRow = element("fst.song-leaderboard.row.fixture-player-26", in: app)
        XCTAssertTrue(firstRow.waitForExistence(timeout: 10), "Page 2 rows did not load")
        XCTAssertEqual(element("fst.song-leaderboard.page-info", in: app).value as? String, "2 of 4")
        XCTAssertTrue(pinned.exists, "The bar title left when page 2 arrived")
        XCTAssertFalse(headerShows(in: app), "The in-list header came back when page 2 arrived")
        XCTAssertTrue(firstRow.isHittable, "Page 2 does not start at its first row")
        SongsUITestSupport.record(app, name: "song-leaderboard-paged-under-bar")
    }

    /// Traverse Songs, Detail and page two, then verify landscape layout survives.
    ///
    /// - Throws: An XCTest failure for missing accessible actions or screen state.
    @MainActor
    func testSongsDetailScoresInPortraitAndLandscape() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()

        let row = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "Fixture song row did not load")
        SongsUITestSupport.record(app, name: "songs-portrait")
        row.tap()

        XCTAssertTrue(app.staticTexts["Intensity"].waitForExistence(timeout: 10))
        let lead = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        XCTAssertTrue(lead.waitForExistence(timeout: 10), "Lead leaderboard action is missing")
        SongsUITestSupport.record(app, name: "song-detail-portrait")
        lead.tap()

        let next = app.buttons["fst.song-leaderboard.page-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "Pagination is not reachable")
        SongsUITestSupport.collapseSidebarOnPad(app)
        XCTAssertTrue(app.staticTexts["1 / 2"].exists)
        let first = app.buttons["fst.song-leaderboard.page-first"]
        XCTAssertFalse(first.isEnabled)
        XCTAssertTrue(next.isEnabled)
        try auditSoloPage(app, pagerTop: first.frame.minY)
        next.tap()
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 10))
        XCTAssertTrue(first.isEnabled)
        XCTAssertFalse(next.isEnabled)
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(identifier: "fst.song-leaderboard.row.fixture-player-26")
                .firstMatch.waitForExistence(timeout: 10)
        )
        try auditSoloPage(app, pagerTop: first.frame.minY)
        SongsUITestSupport.record(app, name: "song-leaderboard-page2-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 10))
        XCTAssertGreaterThan(
            app.windows.firstMatch.frame.width,
            app.windows.firstMatch.frame.height,
            "App window failed to reflow to landscape"
        )
        let leaderboardLists = [app.collectionViews.firstMatch, app.tables.firstMatch]
        let listWidth = leaderboardLists.filter(\.exists).map { $0.frame.width }.max() ?? 0
        XCTAssertGreaterThan(
            listWidth,
            app.windows.firstMatch.frame.width * 0.6,
            "The actual score list did not expand in landscape"
        )
        SongsUITestSupport.record(app, name: "song-leaderboard-page2-landscape")
        XCUIDevice.shared.orientation = .portrait
    }

    /// Keep solo scores and the names flagged by the ordinary audit legible at AX5.
    ///
    /// - Throws: Missing or illegible score text, or a page action outside the visible viewport.
    @MainActor
    func testSoloScoresAtLargestTextSize() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_DEBUG_ANONYMOUS": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
            "-fst.settings.showLead", "YES",
            "-fst.songs.sortMode", "title",
            "-fst.songs.sortAscending", "YES",
        ]
        app.launch()
        defer { app.terminate() }
        let list = app.descendants(matching: .any).matching(identifier: "fst.songs.list").firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        SongsUITestSupport.reveal(song, in: app, scrollingUp: true)
        song.tap()
        let lead = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        XCTAssertTrue(lead.waitForExistence(timeout: FestivalApp.budget(20)), "The Lead preview did not load")
        SongsUITestSupport.reveal(lead, in: app, scrollingUp: true)
        lead.tap()
        SongsUITestSupport.collapseSidebarOnPad(app)
        let next = app.buttons["fst.song-leaderboard.page-next"]
        let pageInfo = app.descendants(matching: .any).matching(identifier: "fst.song-leaderboard.page-info")
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        XCTAssertTrue(pageInfo.matching(NSPredicate(format: "value == %@", "1 of 2")).firstMatch
            .waitForExistence(timeout: 10))
        let accuracy = SongsUITestSupport.revealSoloAccuracy("fixture-player-1", app: app)
        SongsUITestSupport.assertWholeSoloScore("fixture-player-1", rank: 1, score: 99_900, app: app)
        try SongsUITestSupport.assertScoreAccuracyAccent(accuracy, fullCombo: false)
        SongsUITestSupport.record(app, name: "solo-largest-text-page1")
        XCTAssertTrue(accuracy.isHittable)
        XCTAssertTrue(next.isHittable)
        XCTAssertFalse(app.buttons["fst.song-leaderboard.page-first"].isEnabled)
        next.tap()
        XCTAssertTrue(pageInfo.matching(NSPredicate(format: "value == %@", "2 of 2")).firstMatch
            .waitForExistence(timeout: 10))
        func checkName(_ rank: Int, capture: String) {
            let expected = "Fixture Player \(rank)"
            let row = app.descendants(matching: .any)
                .matching(identifier: "fst.song-leaderboard.row.fixture-player-\(rank)").firstMatch
            let name = row.staticTexts.matching(NSPredicate(format: "label == %@", expected)).firstMatch
            for _ in 0..<6 where !name.exists { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(name.exists, "The chart did not expose \(expected)")
            SongsUITestSupport.revealSoloText(name, in: app)
            let drawn = RecognizedText.recognize(name, label: expected, frame: name.frame)
            XCTAssertTrue(RecognizedText.showsWhole(expected, in: drawn.text),
                          "\(expected) is clipped at AX5: \(drawn.text ?? "unreadable")")
            SongsUITestSupport.record(app, name: capture)
        }
        checkName(1, capture: "solo-largest-text-first-player-name")
        checkName(8, capture: "solo-largest-text-eighth-player-name")
        let lastAccuracy = SongsUITestSupport.revealSoloAccuracy(
            "fixture-player-26", fullCombo: true, app: app
        )
        SongsUITestSupport.record(app, name: "solo-largest-text-page2")
        SongsUITestSupport.assertWholeSoloScore("fixture-player-26", rank: 26, score: 97_400, app: app)
        try SongsUITestSupport.assertScoreAccuracyAccent(lastAccuracy, fullCombo: true)
        XCTAssertTrue(lastAccuracy.isHittable)
        XCTAssertTrue(app.buttons["fst.song-leaderboard.page-first"].isEnabled)
        XCTAssertFalse(next.isEnabled)
        let fullCombo = RecognizedText.recognize(lastAccuracy, label: "Full combo, accuracy 98%", frame: lastAccuracy.frame)
        XCTAssertTrue(RecognizedText.showsWhole("Full combo, accuracy 98%", in: fullCombo.text)
                      && fullCombo.text?.range(of: #"98\s*%"#, options: .regularExpression) != nil,
                      "The complete AX5 full-combo description must paint: \(fullCombo.text ?? "unreadable")")
        let leadingEdgeSpread = try XCTUnwrap(fullCombo.leftEdgeSpread, "The AX5 badge must wrap this description")
        XCTAssertLessThanOrEqual(leadingEdgeSpread, 12, "Wrapped accuracy text should align at the leading edge")

        checkName(26, capture: "solo-largest-text-final-player-name")
    }


    // MARK: - Solo page audit

    /// Run the full accessibility audit on the song leaderboard, accepting only the
    /// contrast of rows intentionally dimmed by the bottom scroll-edge fade (issue #93).
    ///
    /// Rows fade over ``ScrollEdgeFade``'s 36 pt above the floating pager/footer (web
    /// `useScrollFade`), so a row inside that band reads below 4.5:1 by design, as
    /// text under a bar's top scroll-edge effect does. Every other issue fails.
    ///
    /// - Parameters:
    ///   - app: Running app on the song leaderboard.
    ///   - pagerTop: Top of the floating pager's first control.
    /// - Throws: An audit failure outside the fade band.
    @MainActor
    private func auditSoloPage(_ app: XCUIApplication, pagerTop: CGFloat) throws {
        // Pager row: 4 pt top padding without a footer (issue #293); fade: up to
        // 36 pt above the chrome's top.
        let fadeTop = pagerTop - 4 - 36
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "fst.song-leaderboard.row.")
        ).allElementsBoundByIndex
        let rowInFade = rows.contains { $0.frame.maxY > fadeTop && $0.frame.minY < pagerTop }
        try app.performAccessibilityAudit(for: .all) { issue in
            let attachment = XCTAttachment(
                string: "\(issue.auditType): \(issue.detailedDescription); "
                    + "element=\(issue.element?.identifier ?? "unidentified"), "
                    + "label=\(issue.element?.label ?? "unidentified"), "
                    + "frame=\(String(describing: issue.element?.frame)), "
                    + "fadeTop=\(fadeTop), rowInFade=\(rowInFade)"
            )
            attachment.name = "solo-page-audit-node"
            attachment.lifetime = .keepAlways
            self.add(attachment)
            if issue.auditType == .contrast {
                if let frame = issue.element?.frame, !frame.isEmpty {
                    if frame.maxY > fadeTop { return true }
                } else if rowInFade {
                    return true
                }
            }
            XCTFail(
                "Solo page audit: \(issue.compactDescription); "
                    + "element=\(issue.element?.identifier ?? "unidentified"), "
                    + "label=\(issue.element?.label ?? "unidentified"), "
                    + "frame=\(String(describing: issue.element?.frame))"
            )
            return false
        }
    }

    // MARK: - Paths menu helpers

    /// One Lead top-ten preview row: a single navigation button (issue #33).
    ///
    /// - Parameters:
    ///   - player: Fixture account ID.
    ///   - app: Running app on Song Detail.
    /// - Returns: The row's button element.
    @MainActor
    private func previewRow(_ player: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["fst.song-detail.preview-row.Solo_Guitar.\(player)"]
    }

    /// One text inside a Lead preview row button.
    ///
    /// - Parameters:
    ///   - player: Fixture account ID.
    ///   - label: Exact text label (rank, score or accuracy).
    ///   - app: Running app on Song Detail.
    /// - Returns: The matching static text.
    @MainActor
    private func previewText(_ player: String, _ label: String, in app: XCUIApplication) -> XCUIElement {
        previewRow(player, in: app).descendants(matching: .staticText)
            .matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// The Paths sheet's bottom-row menu picker with this identifier.
    ///
    /// - Parameters:
    ///   - identifier: `fst.paths.instrument` / `.difficulty` / `.display`.
    ///   - app: Running app.
    /// - Returns: The picker element (a menu button).
    @MainActor
    private func pathsMenu(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Whether a menu picker currently shows this option.
    ///
    /// - Parameters:
    ///   - option: Option title.
    ///   - menu: Menu picker element.
    /// - Returns: True when its label or value names the option.
    @MainActor
    private func menuShows(_ option: String, _ menu: XCUIElement) -> Bool {
        menu.label.contains(option) || ((menu.value as? String)?.contains(option) ?? false)
    }

    /// Open a menu picker and pick an option.
    ///
    /// - Parameters:
    ///   - option: Option title to tap.
    ///   - menu: Menu picker element.
    ///   - app: Running app.
    @MainActor
    private func choose(_ option: String, in menu: XCUIElement, app: XCUIApplication) {
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let item = app.buttons.matching(
            NSPredicate(format: "label == %@ AND identifier != %@", option, menu.identifier)
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Menu option \(option) missing")
        item.tap()
    }
}
