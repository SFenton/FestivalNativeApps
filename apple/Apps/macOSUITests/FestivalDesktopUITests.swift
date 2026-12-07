import XCTest

/// Exercise actual AppKit-hosted SwiftUI screens without a browser or live API.
final class FestivalDesktopUITests: XCTestCase {
    // MARK: - Window and navigation

    /// Open the fixture catalogue, then switch to native sidebar Settings.
    ///
    /// - Throws: A missing page control or failed app launch.
    @MainActor
    func testSongsAndSettingsSidebar() throws {
        continueAfterFailure = false
        let app = FestivalDesktopApp.launch()
        let song = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.row.fixture-pulse").firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        capture(app, name: "macos-songs")

        let settings = app.descendants(matching: .any)
            .matching(identifier: "fst.nav.settings").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.click()
        XCTAssertTrue(app.staticTexts["App Settings"].waitForExistence(timeout: 10))
        capture(app, name: "macos-settings")
    }

    /// Inspect native row hit target, destination and score pagination.
    ///
    /// - Throws: A missing Detail, leaderboard or page-two control.
    @MainActor
    func testSongDetailAndLeaderboard() throws {
        continueAfterFailure = false
        let app = FestivalDesktopApp.launch()
        let song = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.row.fixture-pulse").firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.click()
        XCTAssertTrue(app.staticTexts["Intensity"].waitForExistence(timeout: 10))
        capture(app, name: "macos-song-detail")

        let chart = app.descendants(matching: .any)
            .matching(identifier: "fst.song-detail.leaderboard.Solo_Guitar").firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        chart.click()
        let next = app.buttons["fst.song-leaderboard.page-next"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        next.click()
        XCTAssertTrue(app.staticTexts["2 / 2"].waitForExistence(timeout: 10))
        capture(app, name: "macos-score-page2")
    }

    /// The first available Songs sort control announces the choice restored at launch.
    @MainActor
    func testSongsSortRestoresOnRelaunch() {
        continueAfterFailure = false
        let environment = ["FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off"]
        let app = FestivalDesktopApp.launch(environment)
        let sort = app.descendants(matching: .any).matching(identifier: "fst.songs.sort").firstMatch
        XCTAssertTrue(sort.waitForExistence(timeout: 15))
        sort.click()
        let descending = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.sort.direction.descending").firstMatch
        XCTAssertTrue(descending.waitForExistence(timeout: 10))
        descending.click()
        let applied = expectation(
            for: NSPredicate(format: "value == %@", "Title, descending"),
            evaluatedWith: sort
        )
        XCTAssertEqual(XCTWaiter.wait(for: [applied], timeout: 10), .completed)
        app.terminate()

        let relaunched = FestivalDesktopApp.launch(environment, resetPagePreferences: false)
        let restored = relaunched.descendants(matching: .any)
            .matching(identifier: "fst.songs.sort").firstMatch
        XCTAssertTrue(restored.waitForExistence(timeout: 15))
        XCTAssertEqual(restored.value as? String, "Title, descending")
        restored.click()
        let selected = relaunched.descendants(matching: .any)
            .matching(identifier: "fst.songs.sort.direction.descending").firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 10))
        XCTAssertTrue(selected.isSelected)
    }

    // MARK: - Evidence

    /// Retain only our native app's window in the Xcode result bundle.
    ///
    /// - Parameters:
    ///   - app: Launched Festival desktop app.
    ///   - name: Page/state identifier for the visual matrix.
    @MainActor
    private func capture(_ app: XCUIApplication, name: String) {
        XCTContext.runActivity(named: name) { activity in
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            activity.add(screenshot)
        }
    }

    /// Shared macOS launch policy for hermetic page-preference journeys.
    enum FestivalDesktopApp {
        /// Creates a configured app without launching it.
        ///
        /// - Parameters:
        ///   - env: Environment entries beyond the fixture origin.
        ///   - resetPagePreferences: Clear persisted page choices unless a relaunch journey opts out.
        /// - Returns: The configured app.
        @MainActor
        static func makeApp(
            _ env: [String: String] = [:], resetPagePreferences: Bool = true
        ) -> XCUIApplication {
            let app = XCUIApplication()
            app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
            if resetPagePreferences {
                app.launchEnvironment["FST_UI_TEST_RESET_PAGE_PREFERENCES"] = "1"
            }
            for (key, value) in env { app.launchEnvironment[key] = value }
            return app
        }

        /// Creates and launches a configured app.
        ///
        /// - Parameters:
        ///   - env: Environment entries beyond the fixture origin.
        ///   - resetPagePreferences: Clear persisted page choices unless the journey opts out.
        /// - Returns: The launched app.
        @MainActor
        static func launch(
            _ env: [String: String] = [:], resetPagePreferences: Bool = true
        ) -> XCUIApplication {
            let app = makeApp(env, resetPagePreferences: resetPagePreferences)
            app.launch()
            return app
        }
    }
}
