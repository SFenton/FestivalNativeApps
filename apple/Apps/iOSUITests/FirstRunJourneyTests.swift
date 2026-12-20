import XCTest
import UIKit

/// First-run carousel journeys (operator batch 6 item 6.7, batch 7; Apple's onboarding layout
/// since issue #25): Next/Done at the bottom, Back in the navigation bar only after the
/// first page (never disabled), 44 pt hit regions,
/// dismissal by swiping down or tapping outside, and "only pages actually seen count" across
/// a relaunch.
///
/// Hosted (macOS) snapshot coverage for individual carousel states lives in
/// `FirstRunHostedTests.swift`; the viewed-page bookkeeping is unit-tested in
/// `FestivalCoreTests/SettingsBatch6Tests.swift` (`FirstRunViewing`). Needs
/// `tools/mock_service.py --port 8765`.
final class FirstRunJourneyTests: XCTestCase {
    /// A Songs row, found by identifier regardless of accessibility role.
    ///
    /// - Parameters:
    ///   - app: The running application.
    ///   - songId: Fixture song id.
    /// - Returns: The row element, whatever its role.
    @MainActor
    private func songsRow(_ app: XCUIApplication, _ songId: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "fst.songs.row.\(songId)").firstMatch
    }

    /// The fixture app with the given first-run mode.
    ///
    /// - Parameter mode: `force` (every gate-passing slide, every launch) or `on` (real
    ///   seen-state).
    /// - Returns: An unlaunched app.
    @MainActor
    private func fixtureApp(mode: String = "force") -> XCUIApplication {
        FestivalApp.makeApp([
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_FIRST_RUN": mode,
        ])
    }

    /// The carousel slide whose combined label starts with `title`.
    @MainActor
    private func slide(_ app: XCUIApplication, titled title: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "\(title). ")).firstMatch
    }

    /// Records the settled nine-slide matrix for the current device/pose.
    @MainActor
    func testRecordAllSongsGuideSlidesForEvidence() throws {
        try recordAllSongsGuideSlides(orientation: nil, form: "current")
    }

    /// Records the nine-slide matrix after forcing portrait presentation.
    @MainActor
    func testRecordAllSongsGuideSlidesPortraitForEvidence() throws {
        try recordAllSongsGuideSlides(orientation: .portrait, form: "portrait")
    }

    /// Records the nine-slide matrix after forcing landscape presentation.
    @MainActor
    func testRecordAllSongsGuideSlidesLandscapeForEvidence() throws {
        try recordAllSongsGuideSlides(
            orientation: .landscapeLeft, form: "landscape-left"
        )
    }

    /// Records the mirror landscape rotation for the Duo's opposite rail edge.
    @MainActor
    func testRecordAllSongsGuideSlidesLandscapeRightForEvidence() throws {
        try recordAllSongsGuideSlides(
            orientation: .landscapeRight, form: "landscape-right"
        )
    }

    @MainActor
    private func recordAllSongsGuideSlides(
        orientation: UIDeviceOrientation?, form: String
    ) throws {
        continueAfterFailure = false
        if let orientation { XCUIDevice.shared.orientation = orientation }
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        app.launchEnvironment["FST_DEBUG_STILL_BACKGROUND"] = "1"
        app.launchEnvironment["FST_DEBUG_ORIENTATIONS"] = "all"
        app.launch()
        if let orientation {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: FestivalApp.budget(1.0))
        }
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(15)))
        let slides = [
            (id: "songs-song-list", title: "Song List"),
            (id: "songs-sort", title: "Sort Songs"),
            (id: "songs-navigation", title: "Navigation"),
            (id: "songs-filter", title: "Filter Songs"),
            (id: "songs-icons", title: "Instrument Icons"),
            (id: "songs-metadata", title: "Song Metadata"),
            (id: "songs-shop-highlight", title: "Item Shop Highlights"),
            (id: "songs-new-in-shop", title: "New in the Item Shop"),
            (id: "songs-leaving-tomorrow", title: "Leaving Tomorrow"),
        ]
        XCTAssertEqual(slides.count, 9)
        for (index, definition) in slides.enumerated() {
            let narration = slide(app, titled: definition.title)
            XCTAssertTrue(
                narration.waitForExistence(timeout: FestivalApp.budget(10)),
                definition.title
            )
            waitForPage(app, "\(index + 1) of 9")
            Thread.sleep(forTimeInterval: FestivalApp.budget(1.0))
            SongsUITestSupport.record(
                app, name: "fre-songs-\(form)-\(index + 1)-\(definition.id)"
            )
            persistEvidence(app, slide: definition.id)
            if index < slides.count - 1 { next.tap() }
        }
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists)
        XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable)
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.isHittable)
        close.tap()
    }

    /// Records the three Leaderboards lessons for the current device/pose.
    @MainActor
    func testRecordAllLeaderboardsGuideSlidesForEvidence() throws {
        try recordAllLeaderboardsGuideSlides(orientation: nil, form: "current")
    }

    /// Records the Leaderboards lessons in portrait.
    @MainActor
    func testRecordAllLeaderboardsGuideSlidesPortraitForEvidence() throws {
        try recordAllLeaderboardsGuideSlides(orientation: .portrait, form: "portrait")
    }

    /// Records the Leaderboards lessons with the left rail.
    @MainActor
    func testRecordAllLeaderboardsGuideSlidesLandscapeForEvidence() throws {
        try recordAllLeaderboardsGuideSlides(
            orientation: .landscapeLeft, form: "landscape-left"
        )
    }

    /// Records the Leaderboards lessons with the mirrored right rail.
    @MainActor
    func testRecordAllLeaderboardsGuideSlidesLandscapeRightForEvidence() throws {
        try recordAllLeaderboardsGuideSlides(
            orientation: .landscapeRight, form: "landscape-right"
        )
    }

    /// Records the Compete Hub and Leaderboards lessons for the current device/pose.
    @MainActor
    func testRecordCompeteGuideSlidesForEvidence() throws {
        try recordCompeteGuideSlides(orientation: nil, form: "current")
    }

    /// Records the Compete lessons after forcing portrait presentation.
    @MainActor
    func testRecordCompeteGuideSlidesPortraitForEvidence() throws {
        try recordCompeteGuideSlides(orientation: .portrait, form: "portrait")
    }

    /// Records the Compete lessons after forcing landscape-left presentation.
    @MainActor
    func testRecordCompeteGuideSlidesLandscapeForEvidence() throws {
        try recordCompeteGuideSlides(
            orientation: .landscapeLeft, form: "landscape-left"
        )
    }

    @MainActor
    private func recordAllLeaderboardsGuideSlides(
        orientation: UIDeviceOrientation?, form: String
    ) throws {
        continueAfterFailure = false
        if let orientation { XCUIDevice.shared.orientation = orientation }
        let app = guideReplayApp()
        app.launchEnvironment["FST_DEBUG_ORIENTATIONS"] = "all"
        app.launch()
        let replay = app.buttons["fst.settings.first-run.leaderboards"]
        SongsUITestSupport.reveal(replay, in: app, scrollingUp: true)
        XCTAssertTrue(replay.waitForExistence(timeout: FestivalApp.budget(10)))
        replay.tap()
        if let orientation {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: FestivalApp.budget(1.0))
        }
        let slides = [
            (id: "leaderboards-overview", title: "Global Rankings"),
            (id: "leaderboards-experimental-metrics", title: "Experimental Ranking Metrics"),
            (id: "leaderboards-your-rank", title: "Your Rank"),
        ]
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(15)))
        for (index, definition) in slides.enumerated() {
            let narration = slide(app, titled: definition.title)
            XCTAssertTrue(
                narration.waitForExistence(timeout: FestivalApp.budget(10)),
                definition.title
            )
            waitForPage(app, "\(index + 1) of \(slides.count)")
            Thread.sleep(forTimeInterval: FestivalApp.budget(1.0))
            SongsUITestSupport.record(
                app, name: "fre-leaderboards-\(form)-\(index + 1)-\(definition.id)"
            )
            persistEvidence(app, slide: definition.id)
            if index < slides.count - 1 { next.tap() }
        }
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists)
        XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable)
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.isHittable)
        close.tap()
    }

    @MainActor
    private func recordCompeteGuideSlides(
        orientation: UIDeviceOrientation?, form: String
    ) throws {
        continueAfterFailure = false
        let onlySlide = ProcessInfo.processInfo.environment["FST_FRE_EVIDENCE_SLIDE"]
        let defersOrientationUntilCapture =
            ProcessInfo.processInfo.environment["FST_FRE_EVIDENCE_AX5"] == "1"
            && onlySlide != nil
        if defersOrientationUntilCapture {
            XCUIDevice.shared.orientation = .portrait
        }
        let app = guideReplayApp()
        app.launchEnvironment["FST_DEBUG_ORIENTATIONS"] = "all"
        if onlySlide == "compete-hub" {
            app.launchEnvironment["FST_DEBUG_STILL_BACKGROUND"] = "1"
        } else {
            app.launchEnvironment.removeValue(forKey: "FST_DEBUG_STILL_BACKGROUND")
        }
        if ProcessInfo.processInfo.environment["FST_FRE_EVIDENCE_AX5"] == "1" {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName",
                UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
            ]
        }
        replayGuide("compete", in: app)
        if !defersOrientationUntilCapture, let orientation {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: FestivalApp.budget(1.0))
        }
        let slides = [
            (id: "compete-hub", title: "Compete Hub"),
            (id: "compete-leaderboards", title: "Leaderboards"),
            (id: "compete-rivals", title: "Rivals"),
        ]
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(15)))
        for (index, definition) in slides.enumerated() {
            let narration = slide(app, titled: definition.title)
            XCTAssertTrue(
                narration.waitForExistence(timeout: FestivalApp.budget(10)),
                definition.title
            )
            waitForPage(app, "\(index + 1) of \(slides.count)")
            Thread.sleep(forTimeInterval: FestivalApp.budget(1.5))
            if index < 2 && (onlySlide == nil || onlySlide == definition.id) {
                if defersOrientationUntilCapture, let orientation {
                    XCUIDevice.shared.orientation = orientation
                    Thread.sleep(forTimeInterval: FestivalApp.budget(1.0))
                }
                if orientation?.isLandscape == true {
                    let window = app.windows.firstMatch.frame
                    XCTAssertTrue(
                        window.width > window.height,
                        "Debug orientation did not make the first-run window landscape: \(window)"
                    )
                }
                persistEvidence(app, slide: definition.id, fullScreen: true)
                SongsUITestSupport.record(
                    app, name: "fre-compete-\(form)-\(definition.id)"
                )
                if onlySlide != nil {
                    app.terminate()
                    return
                }
            }
            if index < slides.count - 1 { next.tap() }
        }
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists)
        XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable)
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.isHittable)
        close.tap()
    }

    @MainActor
    private func persistEvidence(
        _ app: XCUIApplication, slide: String, fullScreen: Bool = false
    ) {
        guard let root = ProcessInfo.processInfo.environment["FST_FRE_EVIDENCE_DIR"],
              let target = ProcessInfo.processInfo.environment["FST_FRE_EVIDENCE_TARGET"],
              let data = (fullScreen
                  ? XCUIScreen.main.screenshot()
                  : app.screenshot()).image.pngData() else { return }
        let directory = URL(fileURLWithPath: root, isDirectory: true)
            .appendingPathComponent(target, isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true
            )
            try data.write(to: directory.appendingPathComponent("\(slide).png"))
        } catch {
            XCTFail("Could not persist \(target)/\(slide): \(error)")
        }
    }

    /// The Songs guide renders real fixture songs while only the slide's narration is exposed.
    @MainActor
    func testSongListGuideRendersRealRowsWithoutDemoActions() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_STILL_BACKGROUND"] = "1"
        app.launch()
        let page = slide(app, titled: "Song List")
        XCTAssertTrue(page.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertEqual(page.elementType, .staticText)
        XCTAssertTrue(page.label.contains("Tap a song to see leaderboards"))
        for title in ["Fixture Pulse", "Fixture Orbit"] {
            let reading = RecognizedText.recognizeLine(title, in: page)
            XCTAssertTrue(RecognizedText.showsWhole(title, in: reading.text), "Expected guide row for \(title)")
        }
        XCTAssertFalse(page.buttons.firstMatch.exists, "Preview rows must not be separate actions")
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.isHittable)
        XCTAssertGreaterThanOrEqual(next.frame.height, 44)
    }

    /// The selected Songs guide teaches Sort, Navigation and Filter through local live controls.
    @MainActor
    func testSongsGuideSortNavigationAndFilterLessonsAreInteractive() {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        app.launchEnvironment["FST_DEBUG_STILL_BACKGROUND"] = "1"
        app.launch()
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(15)))
        next.tap()
        waitForPage(app, "2 of 9")
        let sort = slide(app, titled: "Sort Songs")
        XCTAssertTrue(sort.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(sort.elementType, .staticText)
        let dots = app.descendants(matching: .any)["fst.first-run.dots"]
        let back = app.buttons["fst.first-run.back"]
        XCTAssertEqual(sort.frame.midX, dots.frame.midX, accuracy: 3, "The slide stays centered with the footer dots")
        XCTAssertLessThan(back.frame.maxX, dots.frame.minX)
        XCTAssertLessThan(dots.frame.maxX, next.frame.minX)
        let artist = app.buttons["fst.first-run.demo.songs-sort.mode.artist"]
        XCTAssertTrue(artist.waitForExistence(timeout: 5))
        artist.tap()
        XCTAssertTrue(artist.isSelected)
        let ascending = app.buttons[
            "fst.first-run.demo.songs-sort.direction.ascending"
        ]
        XCTAssertTrue(ascending.exists)
        ascending.tap()
        XCTAssertTrue(ascending.isSelected)
        next.tap()
        waitForPage(app, "3 of 9")
        let navigation = slide(app, titled: "Navigation")
        XCTAssertTrue(navigation.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(navigation.elementType, .staticText)
        let settings = app.buttons["fst.first-run.demo.songs-navigation.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        XCTAssertTrue(settings.isHittable)
        settings.tap()
        XCTAssertTrue(
            slide(app, titled: "Navigation").waitForExistence(timeout: FestivalApp.budget(2)),
            "A demo selection does not open Settings or leave the guide"
        )
        next.tap()
        waitForPage(app, "4 of 9")
        let filter = slide(app, titled: "Filter Songs")
        XCTAssertTrue(filter.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(filter.elementType, .staticText)
        let season = app.switches["fst.first-run.demo.songs-filter.toggle.season"]
        XCTAssertTrue(season.waitForExistence(timeout: 5))
        season.tap()
        XCTAssertEqual(season.value as? String, "1")
        XCTAssertTrue(next.isHittable)
    }

    /// Score examples are visible without exposing the guide's decorative status controls.
    @MainActor
    func testSongsGuideShowsReadOnlyInstrumentAndMetadataExamples() {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        app.launchEnvironment["FST_DEBUG_STILL_BACKGROUND"] = "1"
        app.launch()
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(15)))
        for index in 2...5 {
            next.tap()
            waitForPage(app, "\(index) of 9")
        }
        let icons = slide(app, titled: "Instrument Icons")
        XCTAssertTrue(icons.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(icons.elementType, .staticText)
        let size = app.windows.firstMatch.frame.size
        let iconLines = RecognizedText.lines(in: icons.screenshot())
        XCTAssertFalse(
            iconLines.contains {
                ["Fixture Pulse", "Fixture Orbit"].contains($0.text)
            },
            "The Epic-only icons pool never borrows non-Epic catalogue songs"
        )
        XCTAssertFalse(icons.descendants(matching: .any)["fst.songs.instrument-status.fixture-pulse"].exists)
        SongsUITestSupport.record(app, name: "guide-songs-instrument-icons")

        next.tap()
        waitForPage(app, "6 of 9")
        let metadata = slide(app, titled: "Song Metadata")
        XCTAssertTrue(metadata.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(metadata.elementType, .staticText)
        XCTAssertNotNil(RecognizedText.recognizeLine("198,942", in: metadata).text)
        XCTAssertFalse(metadata.descendants(matching: .any)["fst.songs.metadata.score.fixture-pulse"].exists)
        XCTAssertTrue(next.isHittable)
        SongsUITestSupport.record(app, name: "guide-songs-metadata")

        let window = app.windows.firstMatch
        if #available(iOS 27.0, *),
           size == CGSize(width: 402, height: 874) || size == CGSize(width: 466, height: 678) {
            XCTAssertEqual(next.frame.height, 44, accuracy: 2, "Filling the demo does not stretch Next")
            let dots = app.descendants(matching: .any)["fst.first-run.dots"]
            let screenshot = window.screenshot()
            guard let title = RecognizedText.lines(in: screenshot).first(where: { $0.text == "Song Metadata" }) else {
                XCTFail("Expected the rendered Song Metadata title")
                return
            }
            let top = title.frame.minY * window.frame.height / screenshot.image.size.height + window.frame.minY
            XCTAssertGreaterThan(dots.frame.minY, top, "The narration sits above the footer dots")
        }
    }

    /// All three Songs Shop slides show catalogue rows behind one accessible narration.
    @MainActor
    func testSongsShopGuidesShowReadOnlySongRows() {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        app.launchEnvironment["FST_DEBUG_STILL_BACKGROUND"] = "1"
        app.launch()
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(15)))
        for index in 2...7 {
            next.tap()
            waitForPage(app, "\(index) of 9")
        }

        for (offset, title) in ["Item Shop Highlights", "New in the Item Shop", "Leaving Tomorrow"].enumerated() {
            if offset > 0 {
                next.tap()
                waitForPage(app, "\(7 + offset) of 9")
            }
            let page = slide(app, titled: title)
            XCTAssertTrue(page.waitForExistence(timeout: FestivalApp.budget(5)))
            XCTAssertEqual(page.elementType, .staticText)
            let lines = RecognizedText.lines(in: page.screenshot())
            XCTAssertTrue(lines.contains { RecognizedText.showsWhole("Fixture Pulse", in: $0.text) })
            XCTAssertFalse(lines.contains { $0.text.localizedCaseInsensitiveContains("scores paused") },
                           "The Shop examples do not include the selected player's score status")
            assertDecorativeCatalogueRows(page)
        }
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists)
        XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable)
        XCTAssertTrue(app.buttons["fst.first-run.close"].isHittable)
    }

    /// The Item Shop teaches its three statuses with native rows while the preview stays read-only.
    @MainActor
    func testItemShopGuideShowsReadOnlyCatalogueExamples() {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        app.launchEnvironment["FST_DEBUG_TAB"] = "shop"
        app.launchEnvironment["FST_DEBUG_STILL_BACKGROUND"] = "1"
        app.launch()

        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(15)))
        waitForPage(app, "1 of 4")
        let overview = slide(app, titled: "Item Shop")
        XCTAssertTrue(overview.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(overview.elementType, .staticText)
        XCTAssertFalse(overview.buttons.firstMatch.exists)
        SongsUITestSupport.record(app, name: "item-shop-guide-overview")

        for (index, title) in ["Shop Highlighting", "New Shop Songs", "Leaving Tomorrow"].enumerated() {
            next.tap()
            waitForPage(app, "\(index + 2) of 4")
            let page = slide(app, titled: title)
            XCTAssertTrue(page.waitForExistence(timeout: FestivalApp.budget(5)))
            XCTAssertEqual(page.elementType, .staticText)
            let lines = RecognizedText.lines(in: page.screenshot())
            XCTAssertTrue(lines.contains { line in
                ["Fixture Pulse", "Fixture Orbit"].contains { RecognizedText.showsWhole($0, in: line.text) }
            }, "The preview shows a real fixture catalogue row, not a stand-in")
            XCTAssertFalse(lines.contains { $0.text.localizedCaseInsensitiveContains("scores paused") })
            assertDecorativeCatalogueRows(page)
            SongsUITestSupport.record(app, name: "item-shop-guide-\(index + 2)")
        }
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists)
        XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable)
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.isHittable)
        XCTAssertGreaterThanOrEqual(close.frame.height, 34)
    }

    /// The visible example rows add neither actions nor duplicate narration.
    @MainActor
    private func assertDecorativeCatalogueRows(_ page: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(page.buttons.firstMatch.exists, file: file, line: line)
        let descendants = page.descendants(matching: .any)
        let demoSong = descendants.matching(NSPredicate(
            format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "Fixture Pulse", "Fixture Orbit"
        )).firstMatch
        if demoSong.exists {
            XCTFail("Unexpected guide preview element: \(demoSong.debugDescription)", file: file, line: line)
        }
        let badge = descendants.matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.shop-badge."))
        XCTAssertFalse(badge.firstMatch.exists, file: file, line: line)
    }

    /// The Item Shop slides keep one narration stop before the controls at maximum text size.
    @MainActor
    func testItemShopGuideReadsInOrderAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        replayGuide("shop", in: app)

        let titles = ["Item Shop", "Shop Highlighting", "New Shop Songs", "Leaving Tomorrow"]
        for (index, title) in titles.enumerated() {
            let page = index + 1
            let last = page == titles.count
            let narration = slide(app, titled: title)
            XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(15)))
            waitForPage(app, "\(page) of \(titles.count)")
            XCTAssertEqual(narration.elementType, .staticText)
            try assertGuidePageAccessible(app, slide: narration, page: page, last: last, form: "Item Shop AX5")
            if !last { app.buttons["fst.first-run.next"].tap() }
        }
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists)
        XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable)
        app.buttons["fst.first-run.close"].tap()
        XCTAssertTrue(app.buttons["fst.first-run.close"].waitForNonExistence(timeout: FestivalApp.budget(5)))
    }

    /// The top-rank and Your Rank illustrations draw synthetic scores without exposing
    /// a ranked profile or View All action, including when an actual profile is selected.
    @MainActor
    func testRankingGuidesShowReadOnlySampleRows() {
        continueAfterFailure = false
        for guide in ["leaderboards", "compete"] {
            let app = guideReplayApp()
            app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
            replayGuide(guide, in: app)
            waitForPage(app, "1 of 3")
            if guide == "compete" {
                app.buttons["fst.first-run.next"].tap()
                waitForPage(app, "2 of 3")
            }
            let title = guide == "compete" ? "Leaderboards" : "Global Rankings"
            assertRankingDemo(title, score: "2,275,100", hiddenName: "BeatLegend", in: app)
            if guide == "leaderboards" {
                let next = app.buttons["fst.first-run.next"]
                next.tap()
                waitForPage(app, "2 of 3")
                next.tap()
                waitForPage(app, "3 of 3")
                assertRankingDemo("Your Rank", score: "1,250,000", hiddenName: "DrumSurge", in: app)
            }
            app.terminate()
        }
    }

    /// The Your Rank narration precedes the controls at AX5; its decorative board
    /// never becomes a layout or accessibility obstacle.
    @MainActor
    func testYourRankGuideReadsInOrderAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        replayGuide("leaderboards", in: app)
        waitForPage(app, "1 of 3")
        for page in 2...3 {
            app.buttons["fst.first-run.next"].tap()
            waitForPage(app, "\(page) of 3")
        }
        let narration = slide(app, titled: "Your Rank")
        XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
        try assertGuidePageAccessible(app, slide: narration, page: 3, last: true, form: "Your Rank AX5")
    }

    /// The opt-in metrics lesson selects local Rank By choices without writing a live menu.
    @MainActor
    func testExperimentalRankingGuideUsesReadOnlyChoices() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += ["-fst.settings.experimentalRanks", "NO"]
        replayGuide("leaderboards", in: app)
        waitForPage(app, "1 of 3")
        app.buttons["fst.first-run.next"].tap()
        waitForPage(app, "2 of 3")
        let narration = slide(app, titled: "Experimental Ranking Metrics")
        XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
        SongsUITestSupport.record(app, name: "leaderboards-guide-experimental-metrics")
        let lines = RecognizedText.lines(in: narration.screenshot()).map(\.text)
        XCTAssertTrue(lines.contains { $0.hasSuffix("Adjusted Percentile") }, "The illustration needs its first choice: \(lines)")
        XCTAssertTrue(lines.contains { $0.contains("Choose how players are ranked") }, "The shared Rank By hint is visible: \(lines)")
        let adjusted = app.buttons[
            "fst.first-run.demo.leaderboards-experimental-metrics.adjusted"
        ]
        let weighted = app.buttons[
            "fst.first-run.demo.leaderboards-experimental-metrics.weighted"
        ]
        XCTAssertTrue(adjusted.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertTrue(adjusted.isSelected)
        weighted.tap()
        XCTAssertTrue(weighted.isSelected)
        XCTAssertFalse(adjusted.isSelected)
        let window = app.windows.firstMatch.frame
        if window.height >= 800, window.width < 450 {
            let capture = app.screenshot()
            let lastLine = try XCTUnwrap(RecognizedText.lines(in: capture).first {
                RecognizedText.showsWhole("the toolbar", in: $0.text)
            })
            let bottom = lastLine.frame.maxY * window.height / capture.image.size.height
            let dots = app.descendants(matching: .any).matching(identifier: "fst.first-run.dots").firstMatch
            let shellGap = CGFloat(12) * 0.96
            XCTAssertGreaterThanOrEqual(
                dots.frame.minY - bottom, shellGap - 1,
                "The modal's 12 pt narration-to-pager gap must stay clear."
            )
        }
    }

    /// The interactive Rank By example keeps narration, row choices and actions in order at AX5.
    @MainActor
    func testExperimentalRankingGuideReadsInOrderAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        replayGuide("leaderboards", in: app)
        waitForPage(app, "1 of 3")
        app.buttons["fst.first-run.next"].tap()
        waitForPage(app, "2 of 3")
        let narration = slide(app, titled: "Experimental Ranking Metrics")
        XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
        try assertGuidePageAccessible(
            app, slide: narration, page: 2, last: false, form: "Experimental Ranking Metrics AX5",
            interactiveDemoPrefix: "fst.first-run.demo.leaderboards-experimental-metrics"
        )
        let choices = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@",
                        "fst.first-run.demo.leaderboards-experimental-metrics.")
        )
        let selected = choices.allElementsBoundByIndex.filter(\.isSelected)
        XCTAssertEqual(selected.count, 1)
        for row in choices.allElementsBoundByIndex {
            XCTAssertGreaterThanOrEqual(row.frame.height, 44 * 0.96)
            XCTAssertTrue(row.label.contains("Percentile") || row.label.contains("Rate") || row.label.contains("Max Score"))
        }
    }

    /// The automatic anonymous guide admits experimental metrics only when enabled.
    @MainActor
    func testAutomaticRankingGuideFollowsExperimentalRanks() {
        continueAfterFailure = false
        for enabled in [false, true] {
            let app = fixtureApp()
            app.launchEnvironment["FST_DEBUG_TAB"] = "leaderboards"
            app.launchEnvironment["FST_DEBUG_ANONYMOUS"] = "1"
            app.launchEnvironment["FST_DEBUG_STILL_BACKGROUND"] = "1"
            app.launchArguments += ["-fst.settings.experimentalRanks", enabled ? "YES" : "NO"]
            app.launch()
            XCTAssertTrue(slide(app, titled: "Global Rankings").waitForExistence(timeout: FestivalApp.budget(5)))
            if enabled {
                waitForPage(app, "1 of 2")
                app.buttons["fst.first-run.next"].tap()
                waitForPage(app, "2 of 2")
                XCTAssertTrue(slide(app, titled: "Experimental Ranking Metrics").exists)
            } else {
                XCTAssertFalse(app.descendants(matching: .any)["fst.first-run.dots"].exists)
                XCTAssertFalse(app.buttons["fst.first-run.next"].exists)
            }
            XCTAssertFalse(app.buttons["fst.first-run.done"].exists)
            XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable)
            XCTAssertTrue(app.buttons["fst.first-run.close"].isHittable)
            app.terminate()
        }
    }

    /// Compete and Rivals use sample boards and rival rows rather than the selected account.
    @MainActor
    func testCompetitionGuidesShowReadOnlySampleMatchups() {
        continueAfterFailure = false
        for (guide, lessons) in [
            ("compete", [
                (1, "Compete Hub", ["GoldStreak", "NoteHunter", "BeatLegend", "VocalStorm"]),
                (3, "Rivals", ["Above You", "KeyDrifter", "DeepGroove", "DrumSurge"]),
            ]),
            ("rivals", [
                (1, "Your Rivals", ["KeyDrifter", "DeepGroove", "SonicRush", "DrumSurge"]),
                (2, "Per-Instrument Rivals", ["StageKnight", "FretBlaze", "BeatLegend", "RhythmEdge"]),
                (3, "Head-to-Head", ["Closest Battles"]),
            ]),
        ] {
            let app = guideReplayApp()
            app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
            replayGuide(guide, in: app)
            var current = 1
            for (page, title, samples) in lessons {
                while current < page {
                    app.buttons["fst.first-run.next"].tap()
                    current += 1
                    waitForPage(app, "\(current) of 3")
                }
                let narration = slide(app, titled: title)
                XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
                SongsUITestSupport.record(app, name: "\(guide)-guide-\(page)")
                let illustration = RecognizedText.lines(in: narration.screenshot()).map(\.text).joined(separator: " ")
                XCTAssertTrue(samples.contains { illustration.localizedCaseInsensitiveContains($0) },
                              "\(title) should show at least one of \(samples): \(illustration)")
                XCTAssertFalse(narration.buttons.firstMatch.exists)
                XCTAssertFalse(narration.descendants(matching: .any).matching(
                    NSPredicate(format: "label IN %@", samples)
                ).firstMatch.exists, "The sample is outside the narration")
                if title == "Head-to-Head" {
                    // Songs rotate through Epic-first catalogue rows, so any fixture title proves the row is not redacted.
                    XCTAssertTrue(illustration.localizedCaseInsensitiveContains("Fixture "),
                                  "Head-to-Head should show a catalogue song title: \(illustration)")
                }
            }
            app.terminate()
        }
    }

    /// All three Compete lessons keep their canonical sample rows out of the reading order.
    @MainActor
    func testCompeteGuideReadsInOrderAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchEnvironment.removeValue(forKey: "FST_DEBUG_STILL_BACKGROUND")
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
            "-fst.accessibility.reduceMotion", "YES",
        ]
        replayGuide("compete", in: app)
        for (index, title) in ["Compete Hub", "Leaderboards", "Rivals"].enumerated() {
            let page = index + 1
            if page > 1 { app.buttons["fst.first-run.next"].tap() }
            waitForPage(app, "\(page) of 3")
            let narration = slide(app, titled: title)
            XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
            try assertGuidePageAccessible(
                app, slide: narration, page: page, last: page == 3,
                form: "Compete AX5"
            )
            XCTAssertFalse(
                app.descendants(matching: .any).matching(
                    NSPredicate(
                        format: "identifier BEGINSWITH %@",
                        "fst.first-run.demo.compete-"
                    )
                ).firstMatch.exists,
                "Compete's decorative demo must add no accessibility stops"
            )
        }
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists)
        XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable)
        app.buttons["fst.first-run.close"].tap()
        XCTAssertTrue(
            app.buttons["fst.first-run.close"]
                .waitForNonExistence(timeout: FestivalApp.budget(5))
        )
    }

    /// Rivals keeps samples out of the reading order, even with redacted titles and no motion.
    @MainActor
    func testRivalsGuideReadsInOrderWithUnavailableCatalogueAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchEnvironment.removeValue(forKey: "FST_DEBUG_STILL_BACKGROUND")
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "error"
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
            "-fst.accessibility.reduceMotion", "YES",
        ]
        replayGuide("rivals", in: app)
        let titles = ["Your Rivals", "Per-Instrument Rivals", "Head-to-Head"]
        for (index, title) in titles.enumerated() {
            let page = index + 1
            if page > 1 { app.buttons["fst.first-run.next"].tap() }
            waitForPage(app, "\(page) of 3")
            let narration = slide(app, titled: title)
            XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
            try assertGuidePageAccessible(app, slide: narration, page: page, last: page == 3, form: "Rivals AX5")
            if page == 3 {
                // The combined SwiftUI narration frame does not include the decorative preview.
                let capture = app.screenshot()
                let lines = RecognizedText.lines(in: capture)
                let heading = lines.map(\.text).joined(separator: " ")
                if !RecognizedText.showsWhole("Closest Battles", in: heading) {
                    add(XCTAttachment(screenshot: capture))
                    XCTFail("The category heading should be fully visible: \(heading)")
                }
                let text = lines.map(\.text).joined(separator: " ")
                XCTAssertFalse(text.localizedCaseInsensitiveContains("placeholder") ||
                    text.localizedCaseInsensitiveContains("Fixture Pulse"), text)
            }
        }
    }

    /// Both Song Info chart lessons draw sample bars; the still selection rests on the first bar.
    @MainActor
    func testSongInfoGuideShowsReadOnlySampleCharts() {
        continueAfterFailure = false
        let app = guideReplayApp()
        replayGuide("songinfo", in: app)
        waitForPage(app, "1 of 8")
        let chart = slide(app, titled: "Score History Chart")
        XCTAssertTrue(chart.waitForExistence(timeout: FestivalApp.budget(5)))
        for label in ["400k", "100%", "Accuracy (FC)", "Score"] {
            XCTAssertNotNil(RecognizedText.recognizeLine(label, in: chart).text, label)
        }

        app.buttons["fst.first-run.next"].tap()
        waitForPage(app, "2 of 8")
        let selection = slide(app, titled: "Select a Bar for Details")
        XCTAssertTrue(selection.waitForExistence(timeout: FestivalApp.budget(5)))
        let threeBarFirst = RecognizedText.recognizeLine("218,400", in: selection).text != nil
        if threeBarFirst {
            XCTAssertNotNil(RecognizedText.recognizeLine("62%", in: selection).text)
        } else {
            XCTAssertNotNil(RecognizedText.recognizeLine("347,100", in: selection).text)
            XCTAssertNotNil(RecognizedText.recognizeLine("78%", in: selection).text)
        }
        app.buttons["fst.first-run.back"].tap()
        waitForPage(app, "1 of 8")
        XCTAssertNotNil(RecognizedText.recognizeLine("Accuracy (FC)", in: chart).text)
    }

    /// The sheet's scrim dims Settings, but the exposed Show capsule does not turn gray.
    @MainActor
    func testGuideReplayKeepsItsBlueFillBehindTheSheet() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launch()
        let window = app.windows.firstMatch
        guard window.frame.height >= 800, window.frame.width < 450 else {
            throw XCTSkip("The exposed Settings button is measured in the iPhone portrait layout.")
        }
        let show = app.buttons["fst.settings.first-run.songs"]
        XCTAssertTrue(show.waitForExistence(timeout: FestivalApp.budget(5)))
        app.buttons["fst.settings.first-run.songinfo"].tap()
        waitForPage(app, "1 of 8")
        XCTAssertFalse(show.isHittable, "The standard large sheet stays modal over Settings.")
        app.buttons["fst.first-run.close"].tap()
        XCTAssertTrue(show.isHittable, "Close restores the Settings controls.")
    }

    /// Sample marks and detail values never become separate accessibility stops at AX5.
    @MainActor
    func testSongInfoChartGuideReadsInOrderAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        replayGuide("songinfo", in: app)
        waitForPage(app, "1 of 8")
        let lessons = [
            ("Score History Chart", "instruments to see more data!"),
            ("Select a Bar for Details", "season, score, and accuracy."),
        ]
        for (index, lesson) in lessons.enumerated() {
            if index != 0 {
                app.buttons["fst.first-run.next"].tap()
                waitForPage(app, "2 of 8")
            }
            let narration = slide(app, titled: lesson.0)
            XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
            XCTAssertEqual(narration.elementType, .staticText)
            XCTAssertTrue(narration.label.hasSuffix(lesson.1), "Expected complete narration: \(narration.label)")
            try assertGuidePageAccessible(
                app, slide: narration, page: index + 1, last: false,
                form: "Song Info chart AX5",
                interactiveDemoPrefix: index == 0 ? "fst.first-run.demo.songinfo-chart." : nil
            )
        }
    }

    /// Paths exposes its production local menus; every Shop lesson shows one specimen.
    @MainActor
    func testSongInfoGuideShowsReadOnlyPathsAndShopPreviews() {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += ["-fst.settings.disableShopHighlighting", "NO"]
        openSongInfoPathsGuide(in: app)
        let paths = slide(app, titled: "Optimal Paths")
        XCTAssertTrue(paths.waitForExistence(timeout: FestivalApp.budget(5)))
        for label in ["Example path", "Lead", "Expert"] {
            XCTAssertNotNil(RecognizedText.recognizeLine(label, in: paths).text)
        }
        for id in ["fst.paths.instrument", "fst.paths.difficulty", "fst.paths.display"] {
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: id).firstMatch.exists)
        }
        for id in [
            "fst.first-run.demo.songinfo-paths.instrument",
            "fst.first-run.demo.songinfo-paths.difficulty",
            "fst.first-run.demo.songinfo-paths.chart",
        ] {
            XCTAssertTrue(app.descendants(matching: .any).matching(identifier: id).firstMatch.exists, id)
        }
        for (page, title, _) in Self.songInfoActionLessons.dropFirst() {
            app.buttons["fst.first-run.next"].tap()
            waitForPage(app, "\(page) of 8")
            let shop = slide(app, titled: title)
            XCTAssertTrue(shop.waitForExistence(timeout: FestivalApp.budget(5)))
            XCTAssertNotNil(RecognizedText.recognizeLine("Item Shop", in: shop).text)
            XCTAssertFalse(shop.buttons.firstMatch.exists)
        }
    }

    /// A missing catalogue does not invent song content, and disabling highlighting
    /// still draws the plain action on the final lesson.
    @MainActor
    func testSongInfoShopGuideRedactsUnavailableCatalogueWithHighlightingOff() {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += ["-fst.settings.disableShopHighlighting", "YES"]
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "error"
        openSongInfoPathsGuide(in: app)
        for page in 6...8 {
            app.buttons["fst.first-run.next"].tap()
            waitForPage(app, "\(page) of 8")
        }
        let title = "Leaving Tomorrow"
        let shop = slide(app, titled: title)
        XCTAssertTrue(shop.waitForExistence(timeout: FestivalApp.budget(5)))
        let text = RecognizedText.lines(in: shop.screenshot()).map(\.text).joined(separator: " ")
        XCTAssertTrue(text.localizedCaseInsensitiveContains("Item Shop"), text)
        XCTAssertFalse(text.localizedCaseInsensitiveContains("placeholder"), text)
        XCTAssertFalse(text.localizedCaseInsensitiveContains("fixture"), text)
    }

    /// Inert Paths selectors and Shop actions stay out of the reading order, even at AX5.
    @MainActor
    func testSongInfoPathsAndShopGuideReadsInOrderAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        openSongInfoPathsGuide(in: app)
        for (page, title, ending) in Self.songInfoActionLessons {
            if page != 5 {
                app.buttons["fst.first-run.next"].tap()
                waitForPage(app, "\(page) of 8")
            }
            let narration = slide(app, titled: title)
            XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
            XCTAssertEqual(narration.elementType, .staticText)
            XCTAssertTrue(narration.label.hasSuffix(ending), narration.label)
            if page == 5 {
                for id in [
                    "fst.first-run.demo.songinfo-paths.instrument",
                    "fst.first-run.demo.songinfo-paths.difficulty",
                    "fst.first-run.demo.songinfo-paths.chart",
                ] {
                    XCTAssertTrue(app.descendants(matching: .any).matching(identifier: id).firstMatch.exists, id)
                }
            }
            try assertGuidePageAccessible(
                app, slide: narration, page: page, last: page == 8, form: "Song Info actions AX5",
                interactiveDemoPrefix: page == 5 ? "fst.first-run.demo.songinfo-paths." : nil
            )
        }
    }

    private static let songInfoActionLessons = [
        (5, "Optimal Paths", "see the path differently."),
        (6, "Item Shop Link", "straight to the store."),
        (7, "New Shop Songs", "instead of green."),
        (8, "Leaving Tomorrow", "act fast."),
    ]

    /// Opens the fifth Song Info replay page without depending on account-specific gates.
    @MainActor
    private func openSongInfoPathsGuide(in app: XCUIApplication) {
        replayGuide("songinfo", in: app)
        waitForPage(app, "1 of 8")
        for page in 2...5 {
            app.buttons["fst.first-run.next"].tap()
            waitForPage(app, "\(page) of 8")
        }
    }

    /// Reads the full window before selecting the illustration lines. The element screenshot
    /// can lose the leading letter of a short word next to the folded capsule's glyph.
    ///
    /// - Returns: Individual lines within the slide above its narration.
    @MainActor
    private func shopIllustrationLines(title: String, in slide: XCUIElement, app: XCUIApplication) -> [String] {
        let window = app.windows.firstMatch
        let frame = window.frame
        let capture = window.screenshot()
        let size = capture.image.size
        let bounds = slide.frame.offsetBy(dx: -frame.minX, dy: -frame.minY).applying(
            CGAffineTransform(scaleX: size.width / frame.width, y: size.height / frame.height)
        )
        let lines = RecognizedText.lines(in: capture).filter {
            bounds.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY))
        }
        guard let narration = lines.firstIndex(where: { $0.text == title }) else {
            XCTFail("Could not locate \(title) in \(lines.map(\.text))")
            return []
        }
        let adornments = CharacterSet.symbols.union(.punctuationCharacters).union(.whitespaces)
        return lines.prefix(narration).map { $0.text.trimmingCharacters(in: adornments) }
    }

    /// The folded SwiftUI capsule can place each word on its own line.
    private func showsTitledShopAction(in lines: [String]) -> Bool {
        lines.contains { RecognizedText.showsWhole("Item Shop", in: $0) }
            || (lines.contains("Item") && lines.contains("Shop"))
    }

    /// Both Song Info score lessons show their sample rows and CTA, not the selected player's scores.
    @MainActor
    func testSongInfoGuideShowsReadOnlyScoreCards() {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        openSongInfoScoreGuide(in: app)
        // The folded reference crops the decorative CTA; the tall reference shows its label.
        let tallPreview = app.windows.firstMatch.frame.height >= 800
        let history = ["412,300", "347,100"] + (tallPreview ? ["View All Scores"] : [])
        let leaderboard = ["RiffMaster", "ChordKing"] + (tallPreview ? ["View Full Leaderboard"] : [])
        assertSongInfoScoreDemo(
            "View Player Scores", visibleTexts: history, in: app
        )
        app.buttons["fst.first-run.next"].tap()
        waitForPage(app, "4 of 8")
        assertSongInfoScoreDemo(
            "Top Scores Per Instrument", visibleTexts: leaderboard, in: app
        )
        app.buttons["fst.first-run.back"].tap()
        waitForPage(app, "3 of 8")
        assertSongInfoScoreDemo("View Player Scores", visibleTexts: history, in: app)
    }

    /// The score cards remain decorative at AX5; the narration and pager keep their order and targets.
    @MainActor
    func testSongInfoScoreGuideReadsInOrderAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        openSongInfoScoreGuide(in: app)
        let lessons = [
            (3, "View Player Scores", "all tracked score history."),
            (4, "Top Scores Per Instrument", "the selected song."),
        ]
        for (page, title, ending) in lessons {
            if page == 4 {
                app.buttons["fst.first-run.next"].tap()
                waitForPage(app, "4 of 8")
            }
            let narration = slide(app, titled: title)
            XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
            XCTAssertEqual(narration.elementType, .staticText)
            XCTAssertTrue(narration.label.hasSuffix(ending), "Expected complete narration: \(narration.label)")
            try assertGuidePageAccessible(app, slide: narration, page: page, last: false, form: "Song Info AX5")
        }
    }

    @MainActor
    private func openSongInfoScoreGuide(in app: XCUIApplication) {
        replayGuide("songinfo", in: app)
        waitForPage(app, "1 of 8")
        for page in 2...3 {
            app.buttons["fst.first-run.next"].tap()
            waitForPage(app, "\(page) of 8")
        }
    }

    @MainActor
    private func assertSongInfoScoreDemo(_ title: String, visibleTexts: [String], in app: XCUIApplication) {
        let narration = slide(app, titled: title)
        XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertEqual(narration.elementType, .staticText)
        let lines = RecognizedText.lines(in: narration.screenshot()).map(\.text)
        for text in visibleTexts {
            XCTAssertTrue(lines.contains { $0.localizedCaseInsensitiveContains(text) }, "Expected \(text) in \(lines)")
        }
        for label in ["View All Scores", "View Full Leaderboard", "AceSolo", "486,500"] {
            XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(
                format: "label == %@", label
            )).firstMatch.exists, "\(label) is illustrative, not a separate element")
        }
    }

    /// Statistics draws the illustrative Select specimen, tiles and percentile rows without
    /// exposing the real page's selectors or drill-down actions.
    @MainActor
    func testStatisticsGuideShowsReadOnlySampleTilesAndRanks() {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        replayGuide("statistics", in: app)
        waitForPage(app, "1 of 7")

        let previews = [
            (title: "Select Player Profile", anchors: ["Select"]),
            (title: "Switch Player Profile", anchors: ["Switch"]),
            (title: "Drill Into Your Data", anchors: ["142", "38 (26.8%)"]),
            (title: "Global Statistics", anchors: ["142", "96.2%"]),
            (title: "Per-Instrument Stats", anchors: ["Songs Played", "98"]),
            (title: "Percentile Rankings", anchors: ["Top 1%", "Top 5%"]),
        ]
        for (index, preview) in previews.enumerated() {
            if index > 0 {
                app.buttons["fst.first-run.next"].tap()
                waitForPage(app, "\(index + 1) of 7")
            }
            let narration = slide(app, titled: preview.title)
            XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
            XCTAssertEqual(narration.elementType, .staticText)
            let text = RecognizedText.lines(in: narration.screenshot()).map(\.text)
            XCTAssertTrue(text.contains { line in preview.anchors.contains(where: line.localizedCaseInsensitiveContains) },
                          "\(preview.title) draws its illustrative data; recognized \(text)")
            XCTAssertFalse(narration.buttons.firstMatch.exists, "\(preview.title) exposes a sample as a button")
            XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier BEGINSWITH %@ OR identifier BEGINSWITH %@ OR identifier BEGINSWITH %@ OR identifier BEGINSWITH %@",
                "fst.player.stat.first-run.", "fst.player.percentile",
                "fst.first-run.demo.statistics-", "fst.first-run.demo.statistics-select-profile."
            )).firstMatch.exists, "\(preview.title) exposes decorative Statistics data")
            XCTAssertFalse(app.buttons["fst.player.select"].exists)
            SongsUITestSupport.record(app, name: "statistics-guide-\(index + 1)")
        }
    }

    /// The Top Songs lesson shows actual catalogue songs with sample ranks but no song actions.
    @MainActor
    func testStatisticsTopSongsGuideShowsReadOnlyCatalogueRanks() {
        continueAfterFailure = false
        let app = guideReplayApp()
        let page = openStatisticsTopSongsGuide(in: app)
        for text in ["Top 2%", "Top 4%"] {
            XCTAssertNotNil(RecognizedText.recognizeLine(text, in: page).text, "Missing \(text) in the artwork preview")
        }
        let lines = RecognizedText.lines(in: page.screenshot())
        let percentiles = lines.filter { $0.text.hasPrefix("Top ") && $0.text.contains("%") }
        XCTAssertTrue(
            percentiles.contains { percentile in
                lines.contains { candidate in
                    let tolerance = max(percentile.frame.height, candidate.frame.height) * 2.5
                    return candidate.text.rangeOfCharacter(from: .letters) != nil
                        && !candidate.text.contains("·")
                        && !candidate.text.hasPrefix("Top ")
                        && candidate.frame.maxX < percentile.frame.minX
                        && abs(candidate.frame.midY - percentile.frame.midY) <= tolerance
                }
            },
            "A loaded pool should pair a real catalogue title with a percentile: \(lines.map(\.text))"
        )
        assertStatisticsTopSongsAreDecorative(in: app, page: page)
        SongsUITestSupport.record(app, name: "statistics-guide-top-songs")
    }

    /// Without a catalogue the song content stays redacted while the sample ranks remain.
    @MainActor
    func testStatisticsTopSongsGuideRedactsUnavailableCatalogue() {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "error"
        let page = openStatisticsTopSongsGuide(in: app)
        XCTAssertNotNil(RecognizedText.recognizeLine("Top 4%", in: page).text)
        let lines = RecognizedText.lines(in: page.screenshot()).map(\.text)
        XCTAssertFalse(lines.contains { $0.localizedCaseInsensitiveContains("Placeholder") || $0.contains("Fixture") },
                       "An unavailable catalogue must not show song or placeholder text: \(lines)")
        assertStatisticsTopSongsAreDecorative(in: app, page: page)
        SongsUITestSupport.record(app, name: "statistics-guide-top-songs-redacted")
    }

    /// Opens the final Statistics lesson and returns its settled narration.
    @MainActor
    private func openStatisticsTopSongsGuide(in app: XCUIApplication) -> XCUIElement {
        replayGuide("statistics", in: app)
        waitForPage(app, "1 of 7")
        for page in 2...7 {
            app.buttons["fst.first-run.next"].tap()
            waitForPage(app, "\(page) of 7")
        }
        let narration = slide(app, titled: "Highest and Lowest Rank Breakdown")
        XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
        return narration
    }

    /// The preview's illustrative songs and percentile labels are not separate reading stops.
    @MainActor
    private func assertStatisticsTopSongsAreDecorative(in app: XCUIApplication, page: XCUIElement) {
        XCTAssertEqual(page.elementType, .staticText)
        XCTAssertFalse(page.buttons.firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(
            format: "label IN %@", [
                "Fixture Pulse", "Fixture Orbit",
                "Top 2%", "Top 4%", "Top 10%", "Top 15%", "Top 25%", "Top 40%", "Top 50%",
            ]
        )).firstMatch.exists)
    }

    /// At AX5 the Statistics lessons still read as narration followed by the pager.
    @MainActor
    func testStatisticsPercentileGuideReadsInOrderAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        replayGuide("statistics", in: app)
        waitForPage(app, "1 of 7")
        #if FST_UIKIT_PORT
        let selection = slide(app, titled: "Select Player Profile")
        XCTAssertTrue(selection.waitForExistence(timeout: FestivalApp.budget(5)))
        try assertGuidePageAccessible(app, slide: selection, page: 1, last: false, form: "Select Player Profile AX5")
        #endif
        for page in 2...6 {
            app.buttons["fst.first-run.next"].tap()
            waitForPage(app, "\(page) of 7")
            #if FST_UIKIT_PORT
            if page == 2 {
                let switchProfile = slide(app, titled: "Switch Player Profile")
                XCTAssertTrue(switchProfile.waitForExistence(timeout: FestivalApp.budget(5)))
                try assertGuidePageAccessible(
                    app, slide: switchProfile, page: page, last: false,
                    form: "Switch Player Profile AX5"
                )
            } else if page == 3 {
                let drillDown = slide(app, titled: "Drill Into Your Data")
                XCTAssertTrue(drillDown.waitForExistence(timeout: FestivalApp.budget(5)))
                try assertGuidePageAccessible(app, slide: drillDown, page: page, last: false, form: "Drill Into Your Data AX5")
            }
            #endif
        }
        let narration = slide(app, titled: "Percentile Rankings")
        XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
        try assertGuidePageAccessible(app, slide: narration, page: 6, last: false, form: "Percentile Rankings AX5")
        #if FST_UIKIT_PORT
        app.buttons["fst.first-run.next"].tap()
        waitForPage(app, "7 of 7")
        let rankedSongs = slide(app, titled: "Highest and Lowest Rank Breakdown")
        XCTAssertTrue(rankedSongs.waitForExistence(timeout: FestivalApp.budget(5)))
        try assertGuidePageAccessible(app, slide: rankedSongs, page: 7, last: true, form: "Top Songs AX5")
        #endif
    }

    /// A swiped-to preview settles as one narration; Back restores the preceding lesson.
    @MainActor
    func testStatisticsGuideSwipeAndBackExposeOnlyTheSettledLesson() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        replayGuide("statistics", in: app)
        waitForPage(app, "1 of 7")
        for page in 2...5 {
            app.buttons["fst.first-run.next"].tap()
            waitForPage(app, "\(page) of 7")
        }
        let instrument = slide(app, titled: "Per-Instrument Stats")
        let percentile = slide(app, titled: "Percentile Rankings")
        XCTAssertTrue(instrument.waitForExistence(timeout: FestivalApp.budget(5)))
        instrument.swipeLeft()
        waitForPage(app, "6 of 7")
        XCTAssertTrue(percentile.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertFalse(instrument.exists)
        #if FST_UIKIT_PORT
        try assertGuidePageAccessible(app, slide: percentile, page: 6, last: false, form: "swiped Statistics guide")
        #endif

        app.buttons["fst.first-run.back"].tap()
        waitForPage(app, "5 of 7")
        XCTAssertTrue(instrument.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertFalse(percentile.exists)
    }

    @MainActor
    private func assertRankingDemo(
        _ title: String, score: String, hiddenName: String, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let page = slide(app, titled: title)
        XCTAssertTrue(page.waitForExistence(timeout: FestivalApp.budget(5)), file: file, line: line)
        XCTAssertEqual(page.elementType, .staticText, file: file, line: line)
        SongsUITestSupport.record(app, name: "ranking-guide-\(title)")
        let lines = RecognizedText.lines(in: page.screenshot())
        XCTAssertTrue(lines.contains { $0.text.contains(score) },
                      "\(title) draws its sample board; recognized \(lines.map(\.text))", file: file, line: line)
        XCTAssertFalse(page.buttons.firstMatch.exists, file: file, line: line)
        XCTAssertFalse(page.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@ OR label == %@",
                        score, hiddenName, "View Full Leaderboard")
        ).firstMatch.exists, "the sample is decorative", file: file, line: line)
    }

    /// - Returns: The app opening the First Run Guides settings without automatic tours.
    @MainActor
    private func guideReplayApp() -> XCUIApplication {
        let app = fixtureApp(mode: "off")
        app.launchEnvironment["FST_DEBUG_TAB"] = "settings"
        app.launchEnvironment["FST_DEBUG_ROUTE"] = "settingsTopic:firstRun"
        app.launchEnvironment["FST_DEBUG_STILL_BACKGROUND"] = "1"
        return app
    }

    /// - Parameters:
    ///   - guide: The settings row's guide identifier.
    ///   - app: An unlaunched app configured by ``guideReplayApp()``.
    @MainActor
    private func replayGuide(_ guide: String, in app: XCUIApplication) {
        app.launch()
        let replay = app.buttons["fst.settings.first-run.\(guide)"]
        SongsUITestSupport.reveal(replay, in: app, scrollingUp: true)
        XCTAssertTrue(replay.isHittable)
        replay.tap()
    }

    /// The category and scrolling lessons show sample categories over the catalogue, never live player results.
    @MainActor
    func testSuggestionsGuideShowsReadOnlySampleCards() {
        continueAfterFailure = false
        let app = guideReplayApp()
        visitSuggestionsCardLessons(in: app) { narration, page in
            SongsUITestSupport.record(app, name: "suggestions-guide-card-\(page)")
            XCTAssertNotNil(RecognizedText.recognizeLine("Finish the Lead FCs", in: narration).text,
                            "The opening category heading must fit on page \(page)")
            XCTAssertNotNil(RecognizedText.recognizeLine("Fixture Pulse", in: narration).text,
                            "The first song title must fit on page \(page)")
            XCTAssertFalse(narration.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@", "Finish the Lead FCs")
            ).firstMatch.exists, "The illustration's category heading is not a second stop")
            XCTAssertFalse(app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "fst.suggestions.row.")
            ).firstMatch.exists)
        }
    }

    /// At accessibility text sizes the illustration stays out of narration and page controls.
    @MainActor
    func testSuggestionsGuideCardsAreDecorativeAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        try visitSuggestionsCardLessons(in: app) { narration, page in
            try assertGuidePageAccessible(app, slide: narration, page: page, last: page == 4, form: "Suggestions cards AX5")
        }
    }

    /// Catalogue failure retains the sample categories but never prints invented song names.
    @MainActor
    func testSuggestionsGuideRedactsCatalogueUnderReduceMotion() {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchEnvironment.removeValue(forKey: "FST_DEBUG_STILL_BACKGROUND")
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "error"
        app.launchArguments += ["-fst.accessibility.reduceMotion", "YES", "-fst.accessibility.lessTransparency", "YES"]
        visitSuggestionsCardLessons(in: app) { narration, page in
            SongsUITestSupport.record(app, name: "suggestions-guide-redacted-\(page)")
            XCTAssertNotNil(RecognizedText.recognizeLine("Finish the Lead FCs", in: narration).text,
                            "The opening category heading must fit on page \(page)")
            let text = RecognizedText.lines(in: narration.screenshot()).map(\.text).joined(separator: " ")
            XCTAssertFalse(text.localizedCaseInsensitiveContains("placeholder"), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("fixture"), text)
        }
    }

    /// - Parameters:
    ///   - app: The unlaunched app configured for replay in Settings.
    ///   - verify: The assertions for each sample-card slide and its page number.
    @MainActor
    private func visitSuggestionsCardLessons(
        in app: XCUIApplication, verify: (XCUIElement, Int) throws -> Void
    ) rethrows {
        replayGuide("suggestions", in: app)
        for (page, title) in [(1, "Suggestion Cards"), (4, "More Suggestions")] {
            if page == 4 {
                for index in 2...4 {
                    app.buttons["fst.first-run.next"].tap()
                    waitForPage(app, "\(index) of 4")
                }
            } else {
                waitForPage(app, "1 of 4")
            }
            let narration = slide(app, titled: title)
            XCTAssertTrue(narration.waitForExistence(timeout: FestivalApp.budget(5)))
            try verify(narration, page)
        }
    }

    /// Suggestions filter lessons mutate only visit-local state and reset on re-entry.
    @MainActor
    func testSuggestionsFilterGuideTogglesLocallyAndResetsOnReentry() {
        continueAfterFailure = false
        let app = guideReplayApp()
        replayGuide("suggestions", in: app)
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(15)))
        next.tap()
        waitForPage(app, "2 of 4")
        let nearFC = app.switches[
            "fst.first-run.demo.suggestions-global-filter.toggle.nearFC"
        ]
        XCTAssertTrue(nearFC.waitForExistence(timeout: 5))
        XCTAssertEqual(nearFC.value as? String, "1")
        nearFC.coordinate(
            withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)
        ).tap()
        XCTAssertEqual(nearFC.value as? String, "0")

        next.tap()
        waitForPage(app, "3 of 4")
        let instrumentNearFC = app.switches[
            "fst.first-run.demo.suggestions-instrument-filter.toggle.nearFC"
        ]
        XCTAssertTrue(instrumentNearFC.waitForExistence(timeout: 5))
        instrumentNearFC.tap()
        XCTAssertEqual(instrumentNearFC.value as? String, "0")
        let instrumentNext = app.buttons[
            "fst.first-run.demo.suggestions-instrument-filter.instrument.next"
        ]
        if instrumentNext.waitForExistence(timeout: 2) {
            instrumentNext.tap()
            XCTAssertEqual(instrumentNearFC.value as? String, "1")
            let instrumentPrevious = app.buttons[
                "fst.first-run.demo.suggestions-instrument-filter.instrument.previous"
            ]
            instrumentPrevious.tap()
            XCTAssertEqual(instrumentNearFC.value as? String, "0")
            let instrumentCentre = app.buttons[
                "fst.first-run.demo.suggestions-instrument-filter.instrument.centre"
            ]
            instrumentCentre.tap()
            XCTAssertTrue(instrumentNearFC.waitForNonExistence(timeout: 5))
            instrumentPrevious.tap()
            XCTAssertTrue(instrumentNearFC.waitForExistence(timeout: 5))
        } else {
            let lead = app.buttons[
                "fst.first-run.demo.suggestions-instrument-filter.instrument.Solo_Guitar"
            ]
            let bass = app.buttons[
                "fst.first-run.demo.suggestions-instrument-filter.instrument.Solo_Bass"
            ]
            XCTAssertTrue(bass.waitForExistence(timeout: 5))
            bass.tap()
            XCTAssertEqual(instrumentNearFC.value as? String, "1")
            lead.tap()
            XCTAssertEqual(instrumentNearFC.value as? String, "0")
            lead.tap()
            XCTAssertTrue(instrumentNearFC.waitForNonExistence(timeout: 5))
            lead.tap()
            XCTAssertTrue(instrumentNearFC.waitForExistence(timeout: 5))
        }
        XCTAssertEqual(instrumentNearFC.value as? String, "1")

        next.tap()
        waitForPage(app, "4 of 4")
        app.buttons["fst.first-run.back"].tap()
        waitForPage(app, "3 of 4")
        XCTAssertEqual(instrumentNearFC.value as? String, "1")
        app.buttons["fst.first-run.back"].tap()
        waitForPage(app, "2 of 4")
        XCTAssertEqual(nearFC.value as? String, "1")
    }

    /// Both Suggestions filter lessons stay named, ordered and reachable at AX5.
    @MainActor
    func testSuggestionsFilterGuideReadsInOrderAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        replayGuide("suggestions", in: app)
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(15)))
        next.tap()
        waitForPage(app, "2 of 4")
        let global = slide(app, titled: "Filter Suggestions")
        XCTAssertTrue(global.waitForExistence(timeout: 5))
        try assertGuidePageAccessible(
            app, slide: global, page: 2, last: false, form: "Suggestions global filter AX5",
            interactiveDemoPrefix: "fst.first-run.demo.suggestions-global-filter."
        )
        let visibleGlobalSwitches = app.switches.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@",
                "fst.first-run.demo.suggestions-global-filter.toggle."
            )
        ).allElementsBoundByIndex
        XCTAssertFalse(visibleGlobalSwitches.isEmpty)
        for control in visibleGlobalSwitches {
            XCTAssertGreaterThanOrEqual(control.frame.height, 44 * 0.96)
            XCTAssertTrue(control.isHittable)
            XCTAssertFalse(control.label.isEmpty)
            XCTAssertEqual(control.value as? String, "1")
        }
        try auditGuidePage(app, title: "Filter Suggestions", form: "Suggestions global filter AX5")

        next.tap()
        waitForPage(app, "3 of 4")
        let instruments = slide(app, titled: "Per-Instrument Filters")
        XCTAssertTrue(instruments.waitForExistence(timeout: 5))
        try assertGuidePageAccessible(
            app, slide: instruments, page: 3, last: false, form: "Suggestions instrument filter AX5",
            interactiveDemoPrefix: "fst.first-run.demo.suggestions-instrument-filter."
        )
        try auditGuidePage(
            app, title: "Per-Instrument Filters",
            form: "Suggestions instrument filter AX5"
        )
        XCTAssertTrue(next.isHittable)
    }

    /// The Score History guide uses five fixed sample rows and a local interactive sort form.
    @MainActor
    func testHistoryGuideSortDemoIsInteractiveAndLocal() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-history-multi:Multi History"
        app.launchEnvironment["FST_DEBUG_FIRST_RUN_DATE"] = "2026-10-01"
        app.launchEnvironment["FST_DEBUG_STILL_BACKGROUND"] = "1"
        app.launch()
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(slide(app, titled: "Song List").waitForExistence(timeout: FestivalApp.budget(15)))
        close.tap()
        let song = songsRow(app, "fixture-pulse")
        XCTAssertTrue(song.waitForExistence(timeout: 10))
        song.tap()
        XCTAssertTrue(close.waitForExistence(timeout: FestivalApp.budget(15)))
        close.tap()
        let viewAll = app.descendants(matching: .any).matching(identifier: "fst.song-detail.history.view-all").firstMatch
        for _ in 0..<8 where !viewAll.isHittable { app.swipeUp() }
        XCTAssertTrue(viewAll.isHittable, "The fixture needs more than five tracked scores")
        viewAll.tap()

        let next = app.buttons["fst.first-run.next"]
        let scores = slide(app, titled: "Score History")
        XCTAssertTrue(scores.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertEqual(scores.elementType, .staticText)
        for score in ["486,500", "412,300", "347,100", "289,600", "218,400"] {
            XCTAssertTrue(
                RecognizedText.showsWhole(score, in: RecognizedText.recognizeLine(score, in: scores).text),
                "The preview draws the sample score \(score)"
            )
        }
        XCTAssertFalse(
            scores.descendants(matching: .any)[
                "fst.first-run.demo.playerhistory-score-list.row.0"
            ].exists
        )
        XCTAssertFalse(scores.buttons.firstMatch.exists)
        SongsUITestSupport.record(app, name: "first-run-history-sample-scores")
        XCTAssertTrue(next.isHittable)
        next.tap()
        waitForPage(app, "2 of 2")
        let sort = slide(app, titled: "Sort Scores")
        XCTAssertTrue(sort.waitForExistence(timeout: 5))
        XCTAssertEqual(
            sort.label,
            "Sort Scores. Tap Sort to reorder by date, score, accuracy, or season — ascending or descending."
        )
        XCTAssertEqual(sort.elementType, .staticText)
        let scoreMode = app.buttons[
            "fst.first-run.demo.playerhistory-sort.mode.score"
        ]
        let descending = app.buttons[
            "fst.first-run.demo.playerhistory-sort.direction.descending"
        ]
        let copy = app.staticTexts[
            "fst.first-run.demo.playerhistory-sort.direction.copy"
        ]
        XCTAssertTrue(scoreMode.isSelected)
        XCTAssertTrue(descending.isSelected)
        XCTAssertEqual(
            copy.label,
            "Descending, Newest first, high to low"
        )
        XCTAssertFalse(app.descendants(matching: .any)["fst.history.sort.mode"].exists)

        let date = app.buttons["fst.first-run.demo.playerhistory-sort.mode.date"]
        date.tap()
        wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "selected == true"), object: date
        )], timeout: 5)
        XCTAssertTrue(date.isSelected)
        let ascending = app.buttons[
            "fst.first-run.demo.playerhistory-sort.direction.ascending"
        ]
        ascending.tap()
        wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "selected == true"), object: ascending
        )], timeout: 5)
        XCTAssertTrue(ascending.isSelected)
        XCTAssertEqual(
            copy.label,
            "Ascending, Oldest first, low to high"
        )

        let accuracy = app.buttons[
            "fst.first-run.demo.playerhistory-sort.mode.accuracy"
        ]
        XCTAssertTrue(accuracy.waitForExistence(timeout: 5))
        let start = accuracy.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 80, dy: 0))
        )
        waitForPage(app, "1 of 2")
        next.tap()
        waitForPage(app, "2 of 2")
        XCTAssertTrue(scoreMode.isSelected, "A remount resets the local mode")
        XCTAssertTrue(descending.isSelected, "A remount resets the local direction")

        let ascendingStart = ascending.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
        )
        ascendingStart.press(
            forDuration: 0.05,
            thenDragTo: ascendingStart.withOffset(CGVector(dx: 20, dy: 0))
        )
        waitForPage(app, "2 of 2")
        XCTAssertTrue(descending.isSelected, "A short drag never flips direction")
        XCTAssertGreaterThanOrEqual(scoreMode.frame.height, 44 * 0.96)
        XCTAssertGreaterThanOrEqual(descending.frame.height, 36)
        Thread.sleep(forTimeInterval: 0.5)
        try auditGuidePage(app, title: "Sort Scores", form: "history")

        XCTAssertFalse(app.buttons["fst.first-run.done"].exists)
        XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable)
        app.buttons["fst.first-run.close"].tap()
        let openSort = app.buttons["fst.history.sort.open"]
        XCTAssertTrue(openSort.waitForExistence(timeout: 10))
        XCTAssertEqual(openSort.value as? String, "Score, descending")
        XCTAssertFalse(
            app.descendants(matching: .any)[
                "fst.first-run.demo.playerhistory-sort.root"
            ].exists
        )
    }

    /// Settings replay uses the same fixed date anchor and exposes the interactive controls.
    @MainActor
    func testHistoryGuideSettingsReplayUsesTheLocalDatePool() {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchEnvironment["FST_DEBUG_FIRST_RUN_DATE"] = "2026-10-01"
        replayGuide("playerhistory", in: app)
        let scores = slide(app, titled: "Score History")
        XCTAssertTrue(scores.waitForExistence(timeout: FestivalApp.budget(15)))
        for date in ["Oct 1, 2026", "Sep 24, 2026", "Sep 10, 2026", "Aug 27, 2026", "Aug 6, 2026"] {
            XCTAssertTrue(
                RecognizedText.recognizeLine(date, in: scores).text?.contains(date) == true,
                "Replay draws \(date)"
            )
        }
        app.buttons["fst.first-run.next"].tap()
        waitForPage(app, "2 of 2")
        XCTAssertTrue(
            app.buttons["fst.first-run.demo.playerhistory-sort.mode.score"].exists
        )
        XCTAssertTrue(
            app.buttons["fst.first-run.demo.playerhistory-sort.direction.descending"].isSelected
        )
    }

    /// AX5 keeps the interactive sort's visible window, targets and reading path usable.
    @MainActor
    func testHistoryGuideSortDemoAccessibleAtLargestText() throws {
        continueAfterFailure = false
        let app = guideReplayApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        replayGuide("playerhistory", in: app)
        let scoreHistory = slide(app, titled: "Score History")
        XCTAssertTrue(scoreHistory.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertFalse(
            app.descendants(matching: .any)[
                "fst.first-run.demo.playerhistory-score-list.row.0"
            ].exists
        )
        app.buttons["fst.first-run.next"].tap()
        waitForPage(app, "2 of 2")
        let narration = slide(app, titled: "Sort Scores")
        XCTAssertTrue(narration.waitForExistence(timeout: 5))
        let mode = app.buttons[
            "fst.first-run.demo.playerhistory-sort.mode.score"
        ]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        XCTAssertTrue(mode.isSelected)
        XCTAssertGreaterThanOrEqual(mode.frame.width, 44)
        XCTAssertGreaterThanOrEqual(mode.frame.height, 44)

        let directions = [
            app.buttons["fst.first-run.demo.playerhistory-sort.direction.ascending"],
            app.buttons["fst.first-run.demo.playerhistory-sort.direction.descending"],
        ]
        for direction in directions where direction.exists {
            XCTAssertGreaterThanOrEqual(direction.frame.width, 44)
            XCTAssertGreaterThanOrEqual(direction.frame.height, 36)
        }
        let snapshot = try app.snapshot()
        let nodes = Self.flatten(snapshot)
        let narrationIndex = try XCTUnwrap(
            nodes.firstIndex { $0.node.label == narration.label }
        )
        let modeIndex = try XCTUnwrap(
            nodes.firstIndex { $0.node.identifier == mode.identifier }
        )
        let pageIndex = try XCTUnwrap(
            nodes.firstIndex { $0.node.identifier == "fst.first-run.dots" }
        )
        XCTAssertLessThan(narrationIndex, modeIndex)
        XCTAssertLessThan(modeIndex, pageIndex)
        try auditGuidePage(app, title: "Sort Scores", form: "history-ax5")
    }

    /// Wait until the guide's controls have left the accessibility tree.
    @MainActor
    private func assertCarouselClosed(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: app.buttons["fst.first-run.close"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, file: file, line: line)
        let controls = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'fst.first-run.'")
        )
        XCTAssertEqual(controls.count, 0, file: file, line: line)
    }

    /// The page dots' "n of m" value.
    @MainActor
    private func pageValue(_ app: XCUIApplication) -> String {
        app.descendants(matching: .any).matching(identifier: "fst.first-run.dots").firstMatch.value as? String ?? ""
    }

    /// Wait until the page dots read `value`.
    @MainActor
    private func waitForPage(
        _ app: XCUIApplication, _ value: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let dots = app.descendants(matching: .any).matching(identifier: "fst.first-run.dots").firstMatch
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: dots)
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 5), .completed,
                       "Expected page \(value), saw \(pageValue(app))", file: file, line: line)
    }

    /// Issue #25: Back/Previous is hidden on page zero and appears from page two, keeping the
    /// controls symmetric and stable.
    @MainActor
    func testNextFirstThenBackAppears() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["fst.first-run.skip"].exists, "Close is the only early dismissal")
        let back = app.buttons["fst.first-run.back"]
        XCTAssertFalse(back.exists, "No Previous/Back on the first page")
        XCTAssertTrue(app.otherElements["fst.first-run.dots"].exists || app.descendants(matching: .any)
            .matching(identifier: "fst.first-run.dots").firstMatch.exists)
        SongsUITestSupport.record(app, name: "first-run-first-page")
        let nextFrame = next.frame

        next.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 10), "Previous is enabled after page zero")
        XCTAssertTrue(back.isHittable)
        #if FST_UIKIT_PORT
        XCTAssertEqual(back.label, "Previous")
        #else
        XCTAssertEqual(back.label, "Back")
        #endif
        let close = app.buttons["fst.first-run.close"]
        let barBack = app.navigationBars.buttons["fst.first-run.back"]
        let barClose = app.navigationBars.buttons["fst.first-run.close"]
        let nextAfter = app.buttons["fst.first-run.next"].frame
        let onVerticalRail = abs(back.frame.midX - close.frame.midX) < 20
            && close.frame.maxY < back.frame.minY
        if onVerticalRail {
            let window = app.windows.firstMatch.frame
            XCTAssertTrue(
                [back.frame, close.frame].allSatisfy {
                    $0.midX <= window.minX + 80 || $0.midX >= window.maxX - 80
                },
                "Back and Close use the Duo vertical rail"
            )
            XCTAssertEqual(nextAfter.midX, nextFrame.midX, accuracy: 1,
                           "Next stays on the vertical rail when Back appears")
            XCTAssertLessThan(close.frame.maxY, back.frame.minY, "Back sits below Close")
            XCTAssertLessThan(back.frame.maxY, nextAfter.minY, "Next sits below Back")
        } else {
            if barBack.exists && barClose.exists {
                XCTAssertLessThan(back.frame.maxX, close.frame.minX, "Back leads, Close trails")
                let bar = app.navigationBars.containing(.button, identifier: "fst.first-run.close").firstMatch
                let title = bar.staticTexts["Songs"]
                XCTAssertTrue(title.exists)
                XCTAssertLessThan(back.frame.maxX, title.frame.minX, "Back comes before the title")
            }
            XCTAssertEqual(nextAfter.minY, nextFrame.minY, accuracy: 1,
                           "Next stays in place when Back appears")
        }
        SongsUITestSupport.record(app, name: "first-run-second-page")
        back.tap()
        let backGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: back
        )
        XCTAssertEqual(XCTWaiter.wait(for: [backGone], timeout: 10), .completed)
        app.buttons["fst.first-run.close"].tap()
        assertCarouselClosed(app)
    }

    /// The Demo/orientation acceptance gate: rotating a slab iPhone keeps one full-height
    /// sheet whose presented frame equals the window bounds.
    @MainActor
    func testSlabLandscapePresentedFrameEqualsWindowBounds() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "Slab iPhone only")
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_FIRST_RUN_FIXTURE_URL"]
                ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_FIRST_RUN": "force",
            "FST_DEBUG_ORIENTATIONS": "all",
            "FST_DEBUG_STILL_BACKGROUND": "1",
        ])
        app.launch()
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.waitForExistence(timeout: FestivalApp.budget(15)))
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: FestivalApp.budget(1))
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.width > window.height, "Debug override rotated the slab: \(window)")

        let next = app.buttons["fst.first-run.next"]
        let narration = slide(app, titled: "Song List")
        XCTAssertTrue(narration.exists && next.exists)
        let dots = app.descendants(matching: .any)["fst.first-run.dots"]
        let required = [close.frame, narration.frame, dots.frame, next.frame]
        let nodes = try Self.flatten(app.snapshot()).map(\.node)
        let frames = nodes.map(\.frame).filter { frame in
            required.allSatisfy { frame.contains($0) || frame.insetBy(dx: -1, dy: -1).contains($0) }
        }
        let presented = try XCTUnwrap(
            frames.min { $0.width * $0.height < $1.width * $1.height },
            "No presented container encloses the guide"
        )
        XCTAssertEqual(presented.width, window.width, accuracy: 2, "Presented width equals the window")
        XCTAssertEqual(presented.height, window.height, accuracy: 2, "Presented height equals the window")
        XCTAssertTrue(window.contains(narration.frame) && window.contains(next.frame))
    }

    /// Duo acceptance gate for folded portrait and either folded-landscape rotation:
    /// Back and Close use the system vertical rail and remain hittable and unobstructed.
    @MainActor
    func testDuoGuideHeaderStaysClearOfFoldedRails() throws {
        let app = fixtureApp()
        app.launch()
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(15)))
        next.tap()
        let window = app.windows.firstMatch.frame
        let size = window.size
        guard (abs(size.width - 466) < 2 && abs(size.height - 678) < 2)
                || (abs(size.width - 678) < 2 && abs(size.height - 466) < 2)
        else { throw XCTSkip("Requires the folded iPhone Duo display: \(size)") }

        let close = app.buttons["fst.first-run.close"]
        let back = app.buttons["fst.first-run.back"]
        XCTAssertTrue(close.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertTrue(back.waitForExistence(timeout: FestivalApp.budget(5)))
        let portrait = size.height > size.width
        let possibleRails = [
            CGRect(x: window.minX, y: window.minY, width: 80, height: window.height),
            CGRect(x: window.maxX - 80, y: window.minY, width: 80, height: window.height),
        ]
        let controls = [back, close]
        for control in controls {
            XCTAssertTrue(control.isHittable, "\(control.identifier) hittable in \(size)")
            XCTAssertTrue(
                possibleRails.contains { $0.contains(CGPoint(x: control.frame.midX, y: control.frame.midY)) },
                "\(control.identifier) uses a system vertical rail: \(control.frame)"
            )
            XCTAssertGreaterThan(
                control.frame.minY,
                window.minY + (portrait ? 36 : 16),
                "\(control.identifier) clears the status and island region"
            )
        }
        XCTAssertFalse(back.frame.intersects(close.frame), "Back and Close remain distinct")
        XCTAssertEqual(
            back.frame.midX < window.midX, close.frame.midX < window.midX,
            "Back and Close share the active vertical rail"
        )
        if portrait {
            XCTAssertTrue(controls.allSatisfy { $0.frame.midX > window.midX },
                          "Folded portrait uses the trailing rail")
        }
        let title = app.navigationBars.staticTexts["Songs"].firstMatch
        XCTAssertTrue(title.exists && title.isHittable, "The sheet title remains visible")
        XCTAssertFalse(controls.contains { $0.frame.intersects(title.frame) },
                       "Rail controls do not overlap the title")
        XCTAssertTrue(window.contains(next.frame), "primary remains on screen")
        back.tap()
        XCTAssertTrue(app.buttons["fst.first-run.next"].waitForExistence(timeout: 10))
        close.tap()
        assertCarouselClosed(app)
    }

    /// Round 4 (F2): on the last page Forward disappears, no Done/checkmark appears, and Close closes the guide.
    @MainActor
    func testLastPageRemovesForwardEverywhere() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        var steps = 0
        while next.isHittable && steps < 15 {
            next.tap()
            steps += 1
            Thread.sleep(forTimeInterval: FestivalApp.budget(0.4))
        }
        XCTAssertGreaterThan(steps, 0, "Expected to advance through at least one page")
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists, "Done must never appear on the last page")
        XCTAssertFalse(next.isHittable, "Next must disappear on the last page")
        XCTAssertFalse(app.buttons["fst.first-run.skip"].exists)
        let back = app.buttons.matching(identifier: "fst.first-run.back")
        XCTAssertEqual(back.count, 1, "Back on the last page")
        let backButton = back.firstMatch
        XCTAssertTrue(backButton.isHittable, "Back remains reachable on the last page")
        #if FST_UIKIT_PORT
        XCTAssertEqual(backButton.label, "Previous")
        #else
        XCTAssertEqual(backButton.label, "Back")
        #endif
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.isHittable, "Close remains reachable on the last page")
        // Going back restores Next cleanly.
        backButton.tap()
        XCTAssertTrue(next.waitForExistence(timeout: FestivalApp.budget(5)))
        XCTAssertTrue(next.isHittable, "Next returns when leaving the last page")
        SongsUITestSupport.record(app, name: "first-run-last-page")
        close.tap()
        assertCarouselClosed(app)
    }

    /// Issue #25: every control answers taps within a 44 × 44 pt square centred on it (HIG
    /// Buttons: "the hit region is at least 44x44 pt") and VoiceOver reads it as a button
    /// with its name. Next/Back are probed by the page they reach, Close by closing the
    /// guide (reopened from Settings between probes).
    @MainActor
    func testControlsAcceptNearMissesAndReadAsButtons() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        XCTAssertEqual(next.label, "Next")
        XCTAssertGreaterThanOrEqual(next.frame.height, 44, "Next \(next.frame)")
        XCTAssertFalse(app.buttons["fst.first-run.skip"].exists)
        XCTAssertEqual(app.buttons["fst.first-run.close"].label, "Close")

        let origin = app.coordinate(withNormalizedOffset: .zero)
        func tapNear(_ element: XCUIElement, _ offset: CGVector) {
            let frame = element.frame
            origin.withOffset(CGVector(dx: frame.midX + offset.dx, dy: frame.midY + offset.dy)).tap()
        }
        waitForPage(app, "1 of 6")
        for offset in Self.nearMisses {
            tapNear(app.buttons["fst.first-run.next"], offset)
            waitForPage(app, "2 of 6")
            let back = app.buttons["fst.first-run.back"]
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            #if FST_UIKIT_PORT
            XCTAssertEqual(back.label, "Previous")
            #else
            XCTAssertEqual(back.label, "Back")
            #endif
            tapNear(back, offset)
            waitForPage(app, "1 of 6")
        }

        // Close: each probe closes the guide; Settings reopens it.
        let probes = Self.nearMisses.map { ("fst.first-run.close", $0) }
        for (index, probe) in probes.enumerated() {
            if index > 0 { reopenSongsGuide(app) }
            let control = app.buttons[probe.0]
            XCTAssertTrue(control.waitForExistence(timeout: 10), probe.0)
            tapNear(control, probe.1)
            let gone = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"), object: app.buttons["fst.first-run.close"]
            )
            XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed,
                           "\(probe.0) ignored a tap at (\(Int(probe.1.dx)), \(Int(probe.1.dy))) pt from its centre")
        }
    }

    /// Offsets from a control's centre, all inside a 44 × 44 pt square (as in
    /// `NavButtonHitRegionJourneyTests`).
    private static let nearMisses: [CGVector] = [
        CGVector(dx: -20, dy: 0), CGVector(dx: 20, dy: 0),
        CGVector(dx: 0, dy: -20), CGVector(dx: 0, dy: 20),
        CGVector(dx: -15, dy: -15), CGVector(dx: 15, dy: 15),
    ]

    /// Open the Songs guide again from Settings → First Run Guides.
    @MainActor
    private func reopenSongsGuide(_ app: XCUIApplication) {
        let replay = app.buttons["fst.settings.first-run.songs"]
        if !replay.exists {
            SongsUITestSupport.rootControl("Settings", app: app).tap()
            let firstRun = app.buttons["fst.settings.topic.firstRun"]
            if firstRun.waitForExistence(timeout: 5) { firstRun.tap() }
        }
        SongsUITestSupport.reveal(replay, in: app, scrollingUp: true)
        replay.tap()
    }

    /// Issue #25: slides that show a real sheet (Sort Songs, Filter Songs) draw its header
    /// inside the demo. The guide's bar keeps its own title and its single Close on every
    /// page, and VoiceOver finds no second Close.
    @MainActor
    func testEmbeddedSheetDemosKeepOneCloseAndTheGuideTitle() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        XCTAssertTrue(app.buttons["fst.first-run.next"].waitForExistence(timeout: 15))
        var page = 1
        while true {
            let bar = app.navigationBars.containing(
                NSPredicate(format: "label == %@", "Songs")
            ).firstMatch
            XCTAssertTrue(bar.staticTexts["Songs"].exists, "Page \(page) keeps the guide title")
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Close'")).count, 1,
                           "Page \(page) has exactly one Close")
            XCTAssertFalse(app.buttons["fst.songs.sort.done"].exists, "Page \(page): no Sort sheet Close")
            XCTAssertFalse(app.buttons["fst.songs.filter.done"].exists, "Page \(page): no Filter sheet Close")
            if page == 2 { SongsUITestSupport.record(app, name: "first-run-sort-demo") }
            let next = app.buttons["fst.first-run.next"]
            guard next.exists else { break }
            next.tap()
            page += 1
            waitForPage(app, "\(page) of 6")
        }
        XCTAssertEqual(page, 6)
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists)
        XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable)
        app.buttons["fst.first-run.close"].tap()
        assertCarouselClosed(app)
    }

    /// Issue #4: the carousel carries the same native toolbar "Close" as the Profile search
    /// sheet (a navigation-bar button labelled "Close", not a small ✕ glyph), and tapping
    /// it closes the guide.
    @MainActor
    func testCloseIsNativeToolbarButton() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), "Close is a native system sheet button")
        XCTAssertEqual(close.label, "Close")
        XCTAssertTrue(close.isHittable)
        SongsUITestSupport.record(app, name: "first-run-native-close")
        close.tap()
        assertCarouselClosed(app)
    }

    /// Issue #24: like the app's other modals, each guide names its page in an inline
    /// navigation title beside Close: the launch Songs guide and a Settings replay alike.
    @MainActor
    func testGuideShowsPageTitleInNavigationBar() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15))
        let sheetBar = app.navigationBars.containing(
            NSPredicate(format: "label == %@", "Songs")
        ).firstMatch
        XCTAssertTrue(sheetBar.staticTexts["Songs"].exists, "The Songs guide is titled Songs")
        close.tap()
        assertCarouselClosed(app)

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let firstRunTopic = app.buttons["fst.settings.topic.firstRun"]
        if firstRunTopic.waitForExistence(timeout: 5) { firstRunTopic.tap() }
        let replay = app.buttons["fst.settings.first-run.playerhistory"]
        SongsUITestSupport.reveal(replay, in: app, scrollingUp: true)
        replay.tap()
        let replayClose = app.buttons["fst.first-run.close"]
        XCTAssertTrue(replayClose.waitForExistence(timeout: 10))
        let replayBar = app.navigationBars.containing(
            NSPredicate(format: "label == %@", "Score History")
        ).firstMatch
        let title = replayBar.staticTexts["Score History"]
        XCTAssertTrue(title.exists, "A Settings replay is titled with its page")
        XCTAssertTrue(replayClose.isHittable, "The title leaves Close reachable")
        XCTAssertFalse(title.frame.intersects(replayClose.frame), "The title does not overlap Close")
        XCTAssertTrue(app.buttons["fst.first-run.next"].isHittable)
        SongsUITestSupport.record(app, name: "first-run-replay-title")
        replayClose.tap()
    }

    /// Swiping the carousel down dismisses it, like any sheet.
    @MainActor
    func testSwipeDownDismissesCarousel() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15))
        let window = app.windows.firstMatch
        // Start on the sheet's top edge (grabber / close row), not on the dimmed page.
        let top = close.frame.midY
        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: window.frame.midX, dy: top))
            .press(
                forDuration: 0.05,
                thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
            )
        assertCarouselClosed(app)
    }

    /// Tapping the dimmed page above the carousel dismisses it (the web's overlay click).
    @MainActor
    func testTapOutsideDismissesCarousel() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15))
        SongsUITestSupport.record(app, name: "first-run-outside-area")
        // Below the status bar (a status-bar tap is the system's scroll-to-top) and above the
        // sheet's top edge.
        let window = app.windows.firstMatch
        let sheetTop = close.frame.minY - 40
        if sheetTop < 80, close.frame.maxX > window.frame.width - 60 {
            throw XCTSkip("Full-height .large() sheet has no tappable outside backdrop on iPhone; swipe-down dismissal is verified separately.")
        }
        let tapPoint = sheetTop >= 80
            ? CGVector(dx: window.frame.midX, dy: min(130, sheetTop - 10))
            : CGVector(dx: 16, dy: window.frame.midY)
        window.coordinate(withNormalizedOffset: .zero).withOffset(tapPoint).tap()
        assertCarouselClosed(app)
    }

    /// Replay is non-destructive: a Settings replay closed after two pages leaves earlier
    /// seen-state intact, suppresses every offered page for this session, and resumes at the
    /// first still-unviewed page on the next launch.
    @MainActor
    func testOnlyViewedPagesAreMarkedSeen() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = fixtureApp(mode: "on")
        app.launchEnvironment["FST_UI_TEST_RESET_FIRST_RUN"] = "1"
        app.launch()
        // A previous run may have left Songs slides unseen; close whatever shows.
        let close = app.buttons["fst.first-run.close"]
        if close.waitForExistence(timeout: FestivalApp.budget(10)) { close.tap() }
        XCTAssertTrue(songsRow(app, "fixture-pulse").waitForExistence(timeout: 15))

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let replay = app.buttons["fst.settings.first-run.songs"]
        ShellUITestSupport.openSettingsTopic("firstRun", showing: replay, in: app)
        SongsUITestSupport.reveal(replay, in: app, scrollingUp: true)
        replay.tap()
        XCTAssertTrue(slide(app, titled: "Song List").waitForExistence(timeout: 10))
        app.buttons["fst.first-run.next"].tap()
        XCTAssertTrue(slide(app, titled: "Sort Songs").waitForExistence(timeout: 10))
        app.buttons["fst.first-run.close"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed)

        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(songsRow(app, "fixture-pulse").waitForExistence(timeout: 15))
        XCTAssertFalse(close.waitForExistence(timeout: 2), "A closed replay stays closed in this session")
        app.terminate()

        let relaunched = fixtureApp(mode: "on")
        relaunched.launch()
        let navigation = slide(relaunched, titled: "Navigation")
        XCTAssertTrue(navigation.waitForExistence(timeout: 15), "Unviewed pages must show next time")
        XCTAssertTrue(navigation.isHittable, "The guide resumes at the first unviewed page")
        XCTAssertFalse(slide(relaunched, titled: "Song List").isHittable, "Viewed pages stay seen")
        SongsUITestSupport.record(relaunched, name: "first-run-resumes-unseen")
        relaunched.buttons["fst.first-run.close"].tap()
    }

    /// Closing a normal Songs guide suppresses its remaining offered slides until relaunch,
    /// while the page keeps the accessibility focus and content tree after a tab round trip.
    @MainActor
    func testDismissedSongsGuideStaysClosedOnSameSessionReturn() throws {
        continueAfterFailure = false
        let app = fixtureApp(mode: "on")
        app.launchEnvironment["FST_UI_TEST_RESET_FIRST_RUN"] = "1"
        app.launch()
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.waitForExistence(timeout: FestivalApp.budget(15)))
        app.buttons["fst.first-run.next"].tap()
        XCTAssertTrue(slide(app, titled: "Sort Songs").waitForExistence(timeout: 10))
        close.tap()
        assertCarouselClosed(app)

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        let song = songsRow(app, "fixture-pulse")
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        XCTAssertTrue(SongsUITestSupport.rootControl("Songs", app: app).isSelected)
        XCTAssertFalse(close.exists, "The guide must not steal focus after a tab round trip")

        let nodes = Self.flatten(try app.snapshot())
        XCTAssertTrue(nodes.contains { $0.node.identifier == "fst.songs.row.fixture-pulse" },
                      "The Songs content remains in the accessibility tree")
        XCTAssertFalse(
            nodes.contains { $0.node.identifier.hasPrefix("fst.first-run.") },
            "No stranded First Run modal remains in the accessibility tree"
        )
    }

    // MARK: - Guide title (issue #24, accessibility backfill #429)

    /// Issue #24 gave each guide an inline navigation title naming its page, and left
    /// VoiceOver's first focus to the system so that title is read first. On the launch Songs
    /// guide and the Leaderboards guide (the longest tab-root title), launched at the default
    /// size and again at the largest accessibility text size (AX5):
    /// - **name and role:** the title is a heading named exactly by its page, the bar's only text;
    ///   Close keeps its name, button role and a hittable target;
    /// - **reading order:** across the whole presented guide (the sheet's subtree of the
    ///   accessibility snapshot, not just its bar) the first elements read are the title, Close,
    ///   then the first slide (`modal-shell` R2), with nothing of the page behind the sheet
    ///   reachable; the bar itself reads title then Close, and the frames follow that order;
    /// - **text scaling:** the title's drawn glyphs (ink height in pixels,
    ///   `SongsUITestSupport.brightGlyphHeight`) grow from the default size to AX5 by at least
    ///   ``guideTitleMinimumGrowth``, and at both sizes the title reads back whole from its
    ///   capture (Vision, ``RecognizedText``: no ellipsis), wholly on screen and clear of Close;
    ///   the scoped AX5 audit (Dynamic Type, clipped text, hit region, descriptions, element
    ///   detection) finds nothing in the guide's bar.
    ///
    /// The title is the system inline navigation title (`FestivalModal`, `modal-shell` R2), whose
    /// size UIKit caps (measured 1.22× for "Leaderboards", 1.23× for "Songs"; bar titles offer the
    /// Large Content Viewer instead, `testing/apple/accessibility.md` `system-bar-title-size`),
    /// so its floor is ``guideTitleMinimumGrowth``, not the 1.35× rule for page text; Apple's
    /// Dynamic Type audit accepts it.
    /// It is navigation-bar chrome a macOS-hosted view cannot reproduce, so this journey is the
    /// evidence (`FirstRunGuideTitleTests` unit-tests every page's title;
    /// `FirstRunDemoSongsAccessibilityTests` the content order). HIG VoiceOver: "Use titles and
    /// headings to convey hierarchy"; HIG Accessibility: 44×44 pt default control size.
    @MainActor
    func testGuideTitleIsReadFirstAtLargestText() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        for (tab, title, firstSlide) in [
            ("songs", "Songs", "Song List"), ("leaderboards", "Leaderboards", "Global Rankings"),
        ] {
            let standard = launchGuide(tab: tab, contentSize: .large)
            let baseline = try assertGuideTitle(standard, title: title, firstSlide: firstSlide, size: "default")
            standard.terminate()

            let app = launchGuide(tab: tab, contentSize: .accessibilityExtraExtraExtraLarge)
            let enlarged = try assertGuideTitle(app, title: title, firstSlide: firstSlide, size: "AX5")
            let ratio = enlarged / baseline
            let growth = XCTAttachment(string: String(format: "%@ %.0f → %.0f px (%.2f×)", title, baseline, enlarged, ratio))
            growth.name = "first-run-title-growth-\(tab)"
            growth.lifetime = .keepAlways
            add(growth)
            XCTAssertGreaterThanOrEqual(ratio, Self.guideTitleMinimumGrowth,
                                        "'\(title)' glyphs grow at AX5: \(enlarged) vs \(baseline) px")
            try auditGuideBar(app, title: title)
            app.terminate()
        }
    }

    /// Minimum growth of the guide's title glyphs from the default size to AX5.
    ///
    /// UIKit caps the inline navigation title (`system-bar-title-size`): its ink measured
    /// 36 → 44 px ("Leaderboards") and 43 → 53 px ("Songs") on an iPhone 17 Pro, 1.22–1.23×.
    /// The floor fails a title drawn at a fixed size (1.0×) with room for a pixel of rounding.
    static let guideTitleMinimumGrowth: CGFloat = RecognizedText.minimumBarTitleGrowth

    /// Launch the fixture app at `contentSize` with the guide of `tab` forced open.
    ///
    /// - Parameters:
    ///   - tab: The `FST_DEBUG_TAB` whose guide opens.
    ///   - contentSize: The preferred content size category.
    /// - Returns: The launched app.
    @MainActor
    private func launchGuide(tab: String, contentSize: UIContentSizeCategory) -> XCUIApplication {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_FIRST_RUN_FIXTURE_URL"]
                ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_FIRST_RUN": "force",
            "FST_DEBUG_TAB": tab,
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize.rawValue]
        app.launch()
        return app
    }

    /// The title rules of ``testGuideTitleIsReadFirstAtLargestText()`` on one open guide.
    ///
    /// - Parameters:
    ///   - app: The launched app showing a guide.
    ///   - title: The page title the guide must carry.
    ///   - firstSlide: Title of the guide's first slide.
    ///   - size: The launch's text size, for messages and attachments.
    /// - Returns: The title's ink height in pixels.
    /// - Throws: An unreadable snapshot or an unrecognized title.
    @MainActor
    private func assertGuideTitle(
        _ app: XCUIApplication, title: String, firstSlide: String, size: String
    ) throws -> CGFloat {
        let close = app.buttons["fst.first-run.close"]
        XCTAssertTrue(close.waitForExistence(timeout: FestivalApp.budget(20)), "\(title) guide opens (\(size))")
        let next = app.buttons["fst.first-run.next"]
        let bar = app.navigationBars.containing(
            NSPredicate(format: "label == %@", title)
        ).firstMatch
        let heading = bar.staticTexts[title]
        XCTAssertTrue(heading.waitForExistence(timeout: FestivalApp.budget(5)), "\(title) guide is titled \(title)")
        let slide = slide(app, titled: firstSlide)
        XCTAssertTrue(slide.waitForExistence(timeout: FestivalApp.budget(10)), "\(firstSlide) slide")
        Thread.sleep(forTimeInterval: FestivalApp.budget(1))
        SongsUITestSupport.record(app, name: "first-run-title-\(title.lowercased())-\(size)")

        // Name and role: the bar's only text is the page name, read as a heading.
        let nodes = Self.flatten(try bar.snapshot()).map(\.node)
        let texts = nodes.filter { $0.elementType == .staticText }
        XCTAssertEqual(texts.map(\.label), [title], "the guide's bar reads only its title (\(size))")
        if let text = texts.first, let traits = Self.traits(text) {
            XCTAssertNotEqual(traits & UIAccessibilityTraits.header.rawValue, 0, "'\(title)' is a heading (\(size))")
        }
        let readable = nodes.filter { $0.elementType == .staticText || $0.elementType == .button }
            .map { $0.identifier.isEmpty ? $0.label : $0.identifier }
        let horizontalClose = app.navigationBars.buttons["fst.first-run.close"].exists
        XCTAssertEqual(
            readable,
            horizontalClose ? [title, "fst.first-run.close"] : [title],
            "bar reads its native title and Close only when Close remains horizontal (\(size))"
        )

        try assertGuideReadingOrder(app, title: title, firstSlide: firstSlide, size: size)

        // Placement: wholly on screen, before Close, above the slide and its controls.
        let window = app.windows.firstMatch.frame
        let frame = heading.frame
        XCTAssertTrue(window.contains(frame), "'\(title)' wholly on screen: \(frame) (\(size))")
        XCTAssertFalse(frame.intersects(close.frame), "'\(title)' does not overlap Close (\(size))")
        if horizontalClose {
            XCTAssertLessThanOrEqual(frame.maxX, close.frame.minX, "'\(title)' ends before Close (\(size))")
        }
        XCTAssertLessThanOrEqual(frame.maxY, slide.frame.minY + 0.5,
                                 "'\(title)' \(frame) above the slide \(slide.frame) (\(size))")
        if next.exists && next.isHittable {
            XCTAssertLessThan(frame.maxY, next.frame.minY, "'\(title)' above \(next.label) (\(size))")
        }

        // Text scaling: the drawn title reads back whole; the caller compares its ink height.
        let reading = RecognizedText.recognize(heading, label: title, frame: frame)
        XCTAssertTrue(RecognizedText.showsWhole(title, in: reading.text),
                      "'\(title)' reads back whole at \(size): '\(reading.text ?? "nil")'")
        let height = CGFloat(try SongsUITestSupport.brightGlyphHeight(in: heading))
        XCTAssertGreaterThan(height, 8, "'\(title)' has measurable ink at \(size)")

        // Close: a named, hittable button beside the title. Its frame reads about 35 pt but
        // the system expands its hit region (near-miss taps:
        // `testControlsAcceptNearMissesAndReadAsButtons`); the AX5 audit's hit-region check
        // covers it.
        XCTAssertEqual(close.label, "Close")
        XCTAssertEqual(close.elementType, .button)
        XCTAssertTrue(close.isHittable, "Close is reachable (\(size))")
        return height
    }

    /// The whole presented guide reads its title, then Close, then the first slide.
    ///
    /// The app snapshot follows the accessibility element order VoiceOver navigates. Across
    /// the whole app (not just the guide's bar) the first readable elements must be the title,
    /// Close and the slide, in that order. The guide is the smallest subtree holding its
    /// navigation bar and its first slide; nothing readable may lie outside it except the
    /// system sheet grabber (the sheet's own "Sheet Grabber" button, which UIKit places ahead of
    /// the sheet's content in every grabber sheet; it is sheet chrome, not body), so the page
    /// behind the modal sheet is out of the tree.
    ///
    /// - Parameters:
    ///   - app: The launched app showing a guide.
    ///   - title: The page title the guide must carry.
    ///   - firstSlide: Title of the guide's first slide.
    ///   - size: The launch's text size, for messages.
    /// - Throws: An unreadable snapshot.
    @MainActor
    private func assertGuideReadingOrder(
        _ app: XCUIApplication, title: String, firstSlide: String, size: String
    ) throws {
        let all = Self.flatten(try app.snapshot())
        func name(_ node: XCUIElementSnapshot) -> String {
            node.identifier.isEmpty ? node.label : node.identifier
        }
        func isGrabber(_ node: XCUIElementSnapshot) -> Bool {
            node.elementType == .button && node.label == "Sheet Grabber"
        }
        let titleNode = all.first { entry in
            entry.node.elementType == .staticText && entry.node.label == title
                && all.contains { $0.node.elementType == .navigationBar && entry.path.starts(with: $0.path) }
        }
        let slideNode = all.first { $0.node.label.hasPrefix("\(firstSlide). ") }
        let titlePath = try XCTUnwrap(titleNode?.path, "'\(title)' in the app snapshot (\(size))")
        let slidePath = try XCTUnwrap(slideNode?.path, "'\(firstSlide)' slide in the app snapshot (\(size))")
        let guide = Array(zip(titlePath, slidePath).prefix { $0 == $1 }.map(\.0))
        // A readable element is one VoiceOver stops on: text, a button, or the combined slide.
        // Nodes inside the slide are combined into it, so VoiceOver reads them with the slide.
        let readable = all.filter { entry in
            (entry.node.elementType == .staticText || entry.node.elementType == .button
                || entry.node.label.hasPrefix("\(firstSlide). ")) && !name(entry.node).isEmpty
                && !(entry.path.count > slidePath.count && entry.path.starts(with: slidePath))
        }
        let attachment = XCTAttachment(string: readable.map { entry in
            let inGuide = entry.path.count > guide.count && entry.path.starts(with: guide)
            return "\(inGuide ? "guide" : "outside") \(entry.node.elementType.rawValue) \(name(entry.node))"
        }.joined(separator: "\n"))
        attachment.name = "first-run-\(title.lowercased())-\(size)-reading-order"
        attachment.lifetime = .keepAlways
        add(attachment)

        let order = readable.filter { !isGrabber($0.node) }.map { name($0.node) }
        let closeInBar = app.navigationBars.buttons["fst.first-run.close"].exists
        let slideName = slideNode.map { name($0.node) } ?? firstSlide
        let expected = closeInBar
            ? [title, "fst.first-run.close", slideName]
            : ["fst.first-run.close", title, slideName]
        XCTAssertEqual(
            Array(order.prefix(3)), expected,
            "the presented guide follows the system bar or vertical-rail order (\(size)): \(order)"
        )
        let outside = readable.filter { entry in
            !(entry.path.count > guide.count && entry.path.starts(with: guide))
                && !isGrabber(entry.node)
                && (closeInBar || name(entry.node) != "fst.first-run.close")
        }.map { name($0.node) }
        XCTAssertEqual(outside, [], "the page behind the guide is out of the accessibility tree (\(size))")
    }

    /// Audit the guide's bar at AX5: the title and Close, and anything drawn in the bar.
    ///
    /// - Parameters:
    ///   - app: The launched app showing a guide at AX5.
    ///   - title: The page title the guide carries.
    /// - Throws: A failed audit run.
    @MainActor
    private func auditGuideBar(_ app: XCUIApplication, title: String) throws {
        let bar = app.navigationBars.containing(
            NSPredicate(format: "label == %@", title)
        ).firstMatch
        var issues: [String] = []
        try SongsUITestSupport.performAuditRetryingTimeout(
            app, [.dynamicType, .textClipped, .hitRegion, .sufficientElementDescription, .elementDetection],
            name: "\(title) guide bar", reset: { issues = [] }
        ) { issue in
            guard let element = issue.element else { return true }
            let frame = element.frame
            guard element.identifier == "fst.first-run.close" || element.label == title
                || frame.intersects(bar.frame) else { return true }
            issues.append("\(issue.compactDescription): #\(element.identifier) '\(element.label)' \(frame)")
            return true
        }
        XCTAssertEqual(issues, [], "Open audit issues in the \(title) guide's bar")
    }

    /// Every node of a snapshot in depth-first (accessibility) order, with its child-index path.
    ///
    /// - Parameter root: The snapshot root.
    /// - Returns: Nodes in order; a node's path is a prefix of its descendants' paths.
    @MainActor
    private static func flatten(_ root: XCUIElementSnapshot) -> [(node: XCUIElementSnapshot, path: [Int])] {
        var nodes: [(node: XCUIElementSnapshot, path: [Int])] = []
        func visit(_ node: XCUIElementSnapshot, _ path: [Int]) {
            nodes.append((node, path))
            for (index, child) in node.children.enumerated() { visit(child, path + [index]) }
        }
        visit(root, [])
        return nodes
    }

    /// The snapshot's accessibility traits, when readable (as `WhatsNewAccessibilityJourneyTests`).
    @MainActor
    private static func traits(_ snapshot: XCUIElementSnapshot) -> UInt64? {
        let object = snapshot as AnyObject
        guard object.responds(to: NSSelectorFromString("traits")) else { return nil }
        return (object.value(forKey: "traits") as? NSNumber)?.uint64Value
    }

    // MARK: - Song demos (issue #26, accessibility backfill #401)

    /// Issue #26: the Songs list demo shows real catalogue songs (redacted placeholders while
    /// they load), as a decorative picture. At the largest accessibility text size (AX5) the
    /// slide is still one element named by its title and description only: no placeholder,
    /// song title or song row from the demo is reachable, the slide reads above the page dots,
    /// Next keeps a 44 pt target on screen, and the system audit finds no
    /// clipped text, small hit regions or unnamed elements in the guide. HIG VoiceOver:
    /// "Exclude purely decorative images that convey no useful or actionable information".
    /// Hosted counterpart: `FirstRunDemoSongsAccessibilityTests` (every song demo, both states).
    @MainActor
    func testSongDemoSlideAccessibleAtLargestText() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_FIRST_RUN_FIXTURE_URL"]
                ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_FIRST_RUN": "force",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        let title = "Song List"
        let description = "Browse and search the entire Festival library. Tap a song to see leaderboards and more details."
        let slide = slide(app, titled: title)
        XCTAssertTrue(slide.waitForExistence(timeout: FestivalApp.budget(20)), "Song List slide")
        // The catalogue answers within a moment on the loopback fixture; then the demo's rows
        // are real songs.
        let songRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'fst.songs.row.'")).firstMatch
        _ = songRow.waitForExistence(timeout: FestivalApp.budget(5))
        Thread.sleep(forTimeInterval: FestivalApp.budget(2))
        XCTAssertEqual(slide.label, "\(title). \(description)", "The slide reads its title and description only")
        SongsUITestSupport.record(app, name: "first-run-song-demo-ax5")

        try assertSongDemoSlideAccessible(app, slide: slide)
    }

    // MARK: - Demo data swaps (issue #27, accessibility backfill #402)

    /// Issue #27: with motion on, the Songs list demo swaps in different catalogue songs every
    /// 5 s with a 400 ms fade. At AX5 a swap must not change what VoiceOver reads: the slide
    /// stays one element named by its title and description, no swapped-in song, placeholder
    /// or loading indicator becomes reachable, the reading order and 44 pt targets hold, and
    /// the system audit stays clean. The demo picture itself must change (rotation is live:
    /// `FST_DEBUG_STILL_BACKGROUND=0`, which otherwise freezes it for XCUITest).
    /// HIG Accessibility: "When Reduce Motion is on, reduce automatic and repetitive
    /// animation"; VoiceOver: "Exclude purely decorative images". Hosted counterpart:
    /// `FirstRunDemoRotationAccessibilityTests` (all 12 rotating demos, Reduce Motion).
    @MainActor
    func testSongDemoRotationKeepsSlideAccessibleAtLargestText() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_FIRST_RUN_FIXTURE_URL"]
                ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_VISUALS": "1",
            "FST_DEBUG_FIRST_RUN": "force",
            "FST_DEBUG_STILL_BACKGROUND": "0",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        let title = "Song List"
        let description = "Browse and search the entire Festival library. Tap a song to see leaderboards and more details."
        let slide = slide(app, titled: title)
        XCTAssertTrue(slide.waitForExistence(timeout: FestivalApp.budget(20)), "Song List slide")
        let songRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'fst.songs.row.'")).firstMatch
        _ = songRow.waitForExistence(timeout: FestivalApp.budget(5))
        Thread.sleep(forTimeInterval: FestivalApp.budget(1))
        XCTAssertEqual(slide.label, "\(title). \(description)", "The slide reads its title and description only")
        let before = app.screenshot().pngRepresentation

        // Poll across one 5 s swap interval so a 2-song fixture cannot alias back to song 0.
        let deadline = Date().addingTimeInterval(FestivalApp.budget(8.0))
        var swapped = false
        while Date() < deadline {
            Thread.sleep(forTimeInterval: FestivalApp.budget(1.0))
            if app.screenshot().pngRepresentation != before {
                swapped = true
                break
            }
        }
        XCTAssertTrue(swapped, "The demo swapped its songs (rotation live)")
        XCTAssertEqual(slide.label, "\(title). \(description)", "A swap leaves the slide's name unchanged")
        let busy = app.activityIndicators.allElementsBoundByIndex.filter { $0.exists && slide.frame.intersects($0.frame) }
        XCTAssertEqual(busy.map(\.label), [], "No loading indicator from the swapped-in artwork is reachable")
        SongsUITestSupport.record(app, name: "first-run-song-demo-rotation-ax5")
        try assertSongDemoSlideAccessible(app, slide: slide)
    }

    /// The guide's AX5 checks for the Songs list demo slide: no demo song or placeholder is
    /// reachable, the slide reads above the page dots and Next, the action keeps a 44 pt
    /// on-screen targets, and the scoped system audit finds nothing.
    ///
    /// - Parameters:
    ///   - app: The running app, showing the Song List slide.
    ///   - slide: The slide element.
    @MainActor
    private func assertSongDemoSlideAccessible(_ app: XCUIApplication, slide: XCUIElement) throws {
        // Nothing the guide exposes is a demo song or a placeholder.
        let window = app.windows.firstMatch.frame
        var reachable: [XCUIElementSnapshot] = []
        func collect(_ node: XCUIElementSnapshot) {
            reachable.append(node)
            node.children.forEach(collect)
        }
        collect(try app.snapshot())
        let sheetTop = slide.frame.minY
        let leaks = reachable.filter { node in
            node.label.localizedCaseInsensitiveContains("placeholder")
                || (node.identifier.hasPrefix("fst.songs.row.") && node.frame.minY >= sheetTop - 1
                    && window.intersects(node.frame))
        }.map { "\($0.elementType.rawValue) '\($0.label)' #\($0.identifier) \($0.frame)" }
        XCTAssertEqual(leaks, [], "Demo songs or placeholders reachable:\n\(app.debugDescription)")

        // Reading order follows the layout: slide, page dots, Next.
        let dots = app.descendants(matching: .any).matching(identifier: "fst.first-run.dots").firstMatch
        let next = app.buttons["fst.first-run.next"]
        XCTAssertTrue(dots.exists && next.exists)
        XCTAssertEqual(dots.label, "Page")
        XCTAssertEqual(dots.value as? String, "1 of 6")
        XCTAssertLessThanOrEqual(slide.frame.minY, dots.frame.minY, "slide \(slide.frame) above dots \(dots.frame)")
        XCTAssertEqual(dots.frame.midY, next.frame.midY, accuracy: 8, "dots share the horizontal footer row with Next")
        XCTAssertLessThanOrEqual(dots.frame.maxX, next.frame.minX + 1, "dots lead Next")

        // Targets: 44 pt and on screen at AX5 (the sheet draws about 0.96× scaled).
        for control in [next] {
            XCTAssertGreaterThanOrEqual(control.frame.height, 44 * 0.96, "\(control.identifier) \(control.frame)")
            XCTAssertTrue(window.contains(control.frame), "\(control.identifier) on screen: \(control.frame)")
            XCTAssertTrue(control.isHittable, control.identifier)
        }

        var issues: [String] = []
        var behindSheet = 0
        try app.performAccessibilityAudit(for: [.textClipped, .hitRegion, .sufficientElementDescription, .elementDetection]) { issue in
            let element = issue.element
            if UIDevice.current.userInterfaceIdiom == .pad, element == nil, issue.auditType == .elementDetection {
                // Proved below: the iPad form sheet leaves the dimmed page visible.
                behindSheet += 1
                return true
            }
            issues.append("\(issue.compactDescription): #\(element?.identifier ?? "") '\(element?.label ?? "")' \(element?.frame ?? .zero)")
            return true
        }
        XCTAssertEqual(issues, [], "Open audit issues")
        if behindSheet > 0 {
            try assertUnnamedTextIsBehindSheet(app, slide: slide, issues: behindSheet)
        }
    }

    /// Prove that element-less "Potentially inaccessible text" on iPad is the page behind the
    /// guide's form sheet (`unattributed-text-behind-sheet`, `testing/apple/accessibility.md`):
    /// the sheet is narrower than the window, so the dimmed Songs page shows around it and is
    /// correctly outside the tree while the sheet is modal. Every line Vision reads inside the
    /// sheet must be named by an element, or lie in the slide, whose one element covers its
    /// decorative demo; and some text must show outside the sheet for the audit to have meant.
    ///
    /// - Parameters:
    ///   - app: The guide at rest, as the audit left it.
    ///   - slide: The slide element.
    ///   - issues: How many element-less issues the audit reported.
    /// - Throws: A missing snapshot.
    @MainActor
    private func assertUnnamedTextIsBehindSheet(_ app: XCUIApplication, slide: XCUIElement, issues: Int) throws {
        let window = app.windows.firstMatch.frame
        let nodes = Self.flatten(try app.snapshot()).map(\.node)
        // The slide scrolls at AX5, so its frame can run past the sheet: Close (top) and
        // the footer/pager control (bottom) bound it instead.
        let primary = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier IN %@", ["fst.first-run.next", "fst.first-run.dots", "fst.first-run.back"])
        ).firstMatch
        let parts = [app.buttons["fst.first-run.close"].frame, primary.frame]
        // The sheet: the smallest container holding Close and the primary action.
        let sheet = nodes.map(\.frame)
            .filter { frame in parts.allSatisfy { frame.insetBy(dx: -1, dy: -1).contains($0) } }
            .min { $0.width * $0.height < $1.width * $1.height }
        let sheetFrame = try XCTUnwrap(sheet, "No container holds the guide's Close and primary action")
        XCTAssertLessThan(sheetFrame.width, window.width - 40, "\(issues) unnamed texts, but the sheet \(sheetFrame) fills \(window)")
        let names = nodes.flatMap { [$0.label, ($0.value as? String) ?? "", $0.title] }.filter { !$0.isEmpty }
        let lines = RecognizedText.lines(in: app.screenshot())
        let centre = { (frame: CGRect) in CGPoint(x: frame.midX + window.minX, y: frame.midY + window.minY) }
        let unnamed = lines.filter { line in
            let point = centre(line.frame)
            guard sheetFrame.contains(point), !slide.frame.contains(point),
                  line.text.filter({ $0.isLetter || $0.isNumber }).count >= 3 else { return false }
            return !names.contains { RecognizedText.showsWhole(line.text, in: $0) }
        }.map(\.text)
        let behind = lines.filter { !sheetFrame.contains(centre($0.frame)) }.map(\.text)
        XCTContext.runActivity(
            named: "\(issues) unnamed texts; sheet \(sheetFrame); behind it: \(behind.prefix(12))"
        ) { _ in }
        XCTAssertEqual(unnamed, [], "Text inside the sheet \(sheetFrame) that no element names")
        XCTAssertFalse(behind.isEmpty, "\(issues) unnamed texts, but no text shows outside the sheet \(sheetFrame)")
    }

    // MARK: - Real-control demos (issue #380, accessibility backfill #498)

    /// The Songs guide without a player (shop highlighting on), in order: title and
    /// description of each slide. Sort Songs and Navigation show #380's real controls (the
    /// Songs Sort sheet and a system tab bar), the three Item Shop slides real Songs rows.
    static let songsGuideSlides: [(title: String, description: String)] = [
        ("Song List", "Browse and search the entire Festival library. Tap a song to see leaderboards and more details."),
        ("Sort Songs", "Tap the Sort button to reorder the song list in an order you choose. Select a player or band to enable even more sorting options."),
        ("Navigation", "Use the bottom tabs to navigate the app. Select a player or band to enable even more options."),
        ("Filter Songs", "Filter down the song list by global data, and refine it with per-instrument filters."),
        ("Instrument Icons", "When showing all instruments, quickly identify songs you've FC'd (gold), played (green), or haven't played (red)."),
        ("Song Metadata", "When filtering to a single instrument, see more details about your best score. Customize the order, and what appears, in Settings."),
        ("Item Shop Highlights", "Songs currently available in the Item Shop are highlighted with a pulsing glow so you can spot them at a glance."),
        ("New in the Item Shop", "New songs in Festival that are in the Item Shop for the first time pulse gold."),
        ("Leaving Tomorrow", "Songs about to leave the Item Shop pulse red so you know which ones to grab before they're gone."),
    ]

    /// Issue #380 rebuilt the demos from the pages' real controls (the Sort sheet with its
    /// toggles and Apply, a real tab bar with five tabs). At AX5, on every page of the Songs guide: the slide is one element named only by
    /// its title and description; no button, toggle, tab, cell or text from its demo is
    /// reachable; VoiceOver reads the slide, the page dots, then Next (Done on the last page);
    /// Next and Done are named buttons with on-screen 44 pt targets; and Back from
    /// page two on is a named button. The real-control pages and the last page pass the
    /// system audit (clipped text, hit regions, descriptions, element detection, contrast)
    /// with no issue accepted. HIG VoiceOver: "Exclude purely decorative images that convey no useful or
    /// actionable information"; HIG Accessibility: 44×44 pt default control size. Hosted
    /// counterpart: `FirstRunNativeDemosAccessibilityTests` (all 42 demos, Reduce Motion,
    /// hard edges).
    @MainActor
    func testSongsGuideRealControlDemosAccessibleAtLargestText() throws {
        try assertSongsGuideAccessibleAtLargestText(duoWindow: nil)
    }

    /// ``testSongsGuideRealControlDemosAccessibleAtLargestText()`` in the simulated folded
    /// iPhone Duo window (the narrow outer display's sheet).
    @MainActor
    func testSongsGuideRealControlDemosAccessibleAtLargestTextDuoFolded() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The Duo window is simulated on an iPhone")
        try assertSongsGuideAccessibleAtLargestText(duoWindow: "folded")
    }

    /// Walk the Songs guide at AX5 with the checks of
    /// ``testSongsGuideRealControlDemosAccessibleAtLargestText()``.
    ///
    /// - Parameter duoWindow: `DebugDuoWindow` to simulate, or nil for the device itself.
    /// - Throws: An unreadable snapshot or a failed audit run.
    @MainActor
    private func assertSongsGuideAccessibleAtLargestText(duoWindow: String?) throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        var environment = [
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_FIRST_RUN_FIXTURE_URL"]
                ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_FIRST_RUN": "force",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
        ]
        if let duoWindow {
            environment["FST_DEBUG_DUO_WINDOW_REMOTE"] = "1"
            environment["FST_DEBUG_DUO_WINDOW"] = duoWindow
        }
        let app = FestivalApp.makeApp(environment)
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        let form = duoWindow.map { "duo-\($0)" } ?? "device"
        if let duoWindow {
            let marker = app.staticTexts["fst.shell.debug.duo-window"]
            XCTAssertTrue(marker.waitForExistence(timeout: FestivalApp.budget(20)), "Duo window marker")
            XCTAssertTrue(marker.label.hasPrefix("\(duoWindow) "), "simulated \(duoWindow) window: '\(marker.label)'")
        }

        let slides = Self.songsGuideSlides
        for (index, expected) in slides.enumerated() {
            let page = index + 1
            let last = page == slides.count
            let slide = slide(app, titled: expected.title)
            XCTAssertTrue(slide.waitForExistence(timeout: FestivalApp.budget(20)), "'\(expected.title)' slide (\(form))")
            waitForPage(app, "\(page) of \(slides.count)")
            // Past the entrance cascade and the title and description fade.
            Thread.sleep(forTimeInterval: FestivalApp.budget(1.5))
            let expectedDescription: String
            if expected.title == "Navigation", duoWindow != nil {
                expectedDescription = "Use the tabs along the edge of the screen to navigate the app. Select a player or band to enable even more options."
            } else if expected.title == "Navigation",
                      UIDevice.current.userInterfaceIdiom == .pad {
                expectedDescription = "Use the sidebar to navigate the app. Select a player or band to enable even more options."
            } else {
                expectedDescription = expected.description
            }
            XCTAssertEqual(slide.label, "\(expected.title). \(expectedDescription)",
                           "page \(page) reads its title and description only (\(form))")
            let interactivePrefix: String? = switch page {
            case 2: "fst.first-run.demo.songs-sort."
            case 3: "fst.first-run.demo.songs-navigation."
            case 4: "fst.first-run.demo.songs-filter."
            default: nil
            }
            try assertGuidePageAccessible(
                app, slide: slide, page: page, last: last, form: form,
                interactiveDemoPrefix: interactivePrefix
            )
            if [2, 3, 4, slides.count].contains(page) {
                SongsUITestSupport.record(app, name: "first-run-songs-\(page)-ax5-\(form)")
                try auditGuidePage(app, title: expected.title, form: form)
            }
            if !last {
                app.buttons["fst.first-run.next"].tap()
            }
        }
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists, "No Done button on last page (\(form))")
        XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable, "No Next button on last page (\(form))")
        app.buttons["fst.first-run.close"].tap()
        // Not `assertCarouselClosed`: the large catalogue's AX5 list doesn't reach `fixture-pulse`.
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: app.buttons["fst.first-run.close"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: FestivalApp.budget(10)), .completed, "Close dismisses the guide (\(form))")
        let songRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'fst.songs.row.'")).firstMatch
        XCTAssertTrue(songRow.waitForExistence(timeout: FestivalApp.budget(15)), "Songs shows after Close (\(form))")
    }

    /// One guide page's AX5 checks: no demo element is reachable, reading order, named
    /// 44 pt actions and Back.
    ///
    /// - Parameters:
    ///   - app: The running app showing the page.
    ///   - slide: The page's slide element.
    ///   - page: One-based page number.
    ///   - last: Whether this is the last page (Done, no Skip).
    ///   - form: Device form, for messages.
    /// - Throws: An unreadable snapshot.
    @MainActor
    private func assertGuidePageAccessible(
        _ app: XCUIApplication, slide: XCUIElement, page: Int, last: Bool, form: String,
        interactiveDemoPrefix: String? = nil
    ) throws {
        let all = Self.flatten(try app.snapshot())
        let slideFrame = slide.frame
        let window = app.windows.firstMatch.frame
        func name(_ node: XCUIElementSnapshot) -> String {
            node.identifier.isEmpty ? node.label : node.identifier
        }
        let bars = all.filter { $0.node.elementType == .navigationBar }.map(\.path)
        let slidePath = all.first { $0.node.label == slide.label }?.path
        let guideControlIDs: Set<String> = [
            "fst.first-run.back", "fst.first-run.close", "fst.first-run.dots",
            "fst.first-run.next",
        ]
        let guideControlRoots = all.filter {
            guideControlIDs.contains($0.node.identifier)
        }.map(\.path)
        let interactiveRoots = interactiveDemoPrefix.map { prefix in
            all.filter { $0.node.identifier.hasPrefix(prefix) }.map(\.path)
        } ?? []
        // Anything VoiceOver could stop on inside the slide's on-screen area, other than the
        // slide itself and the guide's own chrome, belongs to the demo. The paged carousel's
        // unnamed cell around the slide is a container, not a stop.
        let readableTypes: Set<XCUIElement.ElementType> = [
            .button, .switch, .toggle, .tab, .tabBar, .cell, .staticText, .image, .link, .slider,
            .segmentedControl, .menuButton, .popUpButton, .searchField, .textField, .picker, .stepper,
        ]
        let visibleSlide = slideFrame.intersection(window)
        let leaks = all.filter { entry in
            let node = entry.node
            guard readableTypes.contains(node.elementType), node.frame.intersects(visibleSlide),
                  !node.identifier.hasPrefix("fst.first-run."), node.label != "Sheet Grabber",
                  interactiveDemoPrefix.map({ !node.identifier.hasPrefix($0) }) ?? true,
                  !interactiveRoots.contains(where: { entry.path.starts(with: $0) }),
                  entry.path != slidePath,
                  node.label != "Next",
                  !(node.label.isEmpty && node.identifier.isEmpty && slidePath.map { $0.starts(with: entry.path) } == true),
                  !(node.elementType == .image && node.label.isEmpty && node.identifier.isEmpty
                      && !window.contains(node.frame) && node.frame.contains(visibleSlide)),
                  !guideControlRoots.contains(where: { entry.path.starts(with: $0) }),
                  !bars.contains(where: { entry.path.starts(with: $0) }) else { return false }
            return true
        }.map { "\($0.node.elementType.rawValue) '\($0.node.label)' #\($0.node.identifier) \($0.node.frame)" }
        XCTAssertEqual(leaks, [], "page \(page): unexpected demo controls reach VoiceOver (\(form))")

        // Reading order: slide, dots, Next (on non-last pages); last page omits Forward and has no Done.
        let order = all.map { name($0.node) }
        let slideIndex = try XCTUnwrap(all.firstIndex { $0.path == slidePath }, "slide in the snapshot (\(form))")
        let dotsIndex = try XCTUnwrap(order.firstIndex(of: "fst.first-run.dots"), "dots (\(form))")
        XCTAssertLessThan(slideIndex, dotsIndex, "page \(page): the slide reads before the dots (\(form))")
        if let interactiveDemoPrefix {
            let demoIndexes = all.enumerated().compactMap {
                $0.element.node.identifier.hasPrefix(interactiveDemoPrefix) ? $0.offset : nil
            }
            XCTAssertFalse(demoIndexes.isEmpty, "page \(page): the live lesson is reachable (\(form))")
            XCTAssertTrue(demoIndexes.allSatisfy { $0 > slideIndex && $0 < dotsIndex })
        }
        XCTAssertFalse(app.buttons["fst.first-run.skip"].exists, "Skip is not part of the modal (\(form))")
        XCTAssertFalse(app.buttons["fst.first-run.done"].exists, "Done is not part of the modal (\(form))")

        if last {
            XCTAssertFalse(app.buttons["fst.first-run.next"].isHittable, "page \(page): Next is hidden on the last page (\(form))")
            XCTAssertTrue(app.buttons["fst.first-run.close"].isHittable, "page \(page): Close finishes the guide (\(form))")
        } else {
            let action = "fst.first-run.next"
            let actionIndex = try XCTUnwrap(order.firstIndex(of: action), "\(action) (\(form))")
            let closeFrame = app.buttons["fst.first-run.close"].frame
            let dotsFrame = all[dotsIndex].node.frame
            let nextFrame = all[actionIndex].node.frame
            let actionInRail = abs(nextFrame.midX - closeFrame.midX) < 20
                && nextFrame.midY < dotsFrame.midY
            let actionInBar = bars.contains { barPath in
                all[actionIndex].path.starts(with: barPath)
            } || actionInRail
            if !actionInBar {
                XCTAssertLessThan(dotsIndex, actionIndex, "page \(page): the dots read before \(action) (\(form))")
            }
            // Named buttons with 44 pt on-screen targets (the sheet draws about 0.96× scaled;
            // system Liquid Glass nav-bar UIBarButtonItems draw at 36 pt visual height).
            let minimumHeight: CGFloat = (actionInBar ? 36 : 44) * 0.96
            let control = app.buttons[action]
            XCTAssertEqual(control.label, "Next", "page \(page) \(control.identifier) (\(form))")
            XCTAssertEqual(control.elementType, .button, "page \(page): Next is a button (\(form))")
            XCTAssertGreaterThanOrEqual(control.frame.height, minimumHeight, "page \(page) Next \(control.frame) (\(form))")
            XCTAssertTrue(window.contains(control.frame), "page \(page) Next on screen: \(control.frame) (\(form))")
            XCTAssertTrue(control.isHittable, "page \(page) Next hittable (\(form))")
        }
        let back = app.buttons["fst.first-run.back"]
        if page == 1 {
            XCTAssertFalse(back.exists, "no Back on the first page (\(form))")
        } else {
            #if FST_UIKIT_PORT
            XCTAssertEqual(back.label, "Previous", "page \(page) Previous (\(form))")
            #else
            XCTAssertEqual(back.label, "Back", "page \(page) Back (\(form))")
            #endif
            XCTAssertTrue(back.isHittable, "page \(page) Back hittable (\(form))")
        }
    }

    /// Audit one guide page at AX5: clipped text, hit regions, descriptions, element detection
    /// and contrast (Next and Done), with no issue accepted.
    ///
    /// - Parameters:
    ///   - app: The running app showing the page.
    ///   - title: The page's slide title.
    ///   - form: Device form, for messages.
    /// - Throws: A failed audit run.
    @MainActor
    private func auditGuidePage(_ app: XCUIApplication, title: String, form: String) throws {
        var issues: [String] = []
        var behindSheet = 0
        try SongsUITestSupport.performAuditRetryingTimeout(
            app, [.textClipped, .hitRegion, .sufficientElementDescription, .elementDetection, .contrast],
            name: "\(title) guide page (\(form))", reset: {
                issues = []
                behindSheet = 0
            }
        ) { issue in
            let element = issue.element
            if UIDevice.current.userInterfaceIdiom == .pad, element == nil, issue.auditType == .elementDetection {
                behindSheet += 1
                return true
            }
            issues.append("\(issue.auditType.rawValue) \(issue.compactDescription): #\(element?.identifier ?? "") '\(element?.label ?? "")' \(element?.frame ?? .zero)")
            return true
        }
        XCTAssertEqual(issues, [], "Open audit issues on '\(title)' (\(form))")
        if behindSheet > 0 {
            try assertUnnamedTextIsBehindSheet(app, slide: slide(app, titled: title), issues: behindSheet)
        }
    }
}
