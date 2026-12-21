import Foundation
import XCTest

/// Exercise the native AppKit shell without a browser or live API.
final class FestivalDesktopUITests: XCTestCase {
    // MARK: - Window and navigation

    /// Open the fixture catalogue, then switch to native Settings with Command-Comma.
    ///
    /// - Throws: A missing page control or failed app launch.
    @MainActor
    func testSongsAndSettingsSidebar() throws {
        continueAfterFailure = false
        let app = try FestivalDesktopApp.launch()
        let song = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.row.fixture-pulse").firstMatch
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        capture(app, name: "macos-songs")

        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "fst.nav.settings").firstMatch.exists)
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.windows.containing(.staticText, identifier: "fst.settings.whats-new").firstMatch
            .waitForExistence(timeout: 10) || app.buttons["General"].waitForExistence(timeout: 10))
        capture(app, name: "macos-settings")
    }

    /// Inspect native row hit target, destination and score pagination.
    ///
    /// - Throws: A missing Detail, leaderboard or page-two control.
    @MainActor
    func testSongDetailAndLeaderboard() throws {
        continueAfterFailure = false
        let app = try FestivalDesktopApp.launch()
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
        let page = app.steppers["fst.song-leaderboard.page-info"]
        let advanced = expectation(for: NSPredicate(format: "value == %@", "2 of 2"), evaluatedWith: page)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 10), .completed)
        capture(app, name: "macos-score-page2")
    }

    /// The first available Songs sort control announces the choice restored at launch.
    @MainActor
    func testSongsSortRestoresOnRelaunch() throws {
        continueAfterFailure = false
        let environment = ["FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off"]
        let app = try FestivalDesktopApp.launch(environment)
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

        let relaunched = try FestivalDesktopApp.launch(environment, resetPagePreferences: false)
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
}

/// Shared macOS launch policy for hermetic page-preference journeys.
enum FestivalDesktopApp {
    private static let resets = [
        "FST_UI_TEST_RESET_FIRST_RUN", "FST_UI_TEST_RESET_VISUALS",
        "FST_UI_TEST_RESET_SONG_CARDS", "FST_UI_TEST_RESET_PATH_WARNING",
    ]

    /// Fails closed when the runner has not supplied an explicit numeric loopback origin.
    private static func fixtureOrigin() throws -> String {
        let environment = ProcessInfo.processInfo.environment
        guard let raw = environment["TEST_RUNNER_FST_MAC_FIXTURE_URL"] ?? environment["FST_MAC_FIXTURE_URL"],
              let parts = URLComponents(string: raw), parts.scheme == "http",
              parts.host == "127.0.0.1" || parts.host == "::1",
              let port = parts.port, (1...65535).contains(port),
              parts.user == nil, parts.password == nil, parts.path.isEmpty || parts.path == "/",
              parts.query == nil, parts.fragment == nil else {
            throw NSError(domain: "FestivalDesktopUITests", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Set TEST_RUNNER_FST_MAC_FIXTURE_URL to an explicit numeric loopback fixture origin",
            ])
        }
        return raw
    }

    /// Creates a configured app without launching it.
    ///
    /// - Parameters:
    ///   - env: Environment entries beyond the fixture origin.
    ///   - resetPagePreferences: Clear persisted page choices unless a relaunch journey opts out.
    /// - Returns: The configured app.
    @MainActor
    static func makeApp(
        _ env: [String: String] = [:], resetPagePreferences: Bool = true
    ) throws -> XCUIApplication {
        let origin = try fixtureOrigin()
        let app = XCUIApplication()
        app.launchEnvironment["FST_API_BASE_URL"] = origin
        app.launchEnvironment["FST_DEBUG_ANONYMOUS"] = "1"
        app.launchEnvironment["FST_DEBUG_TAB"] = "songs"
        app.launchEnvironment["FST_DEBUG_FIRST_RUN"] = "off"
        app.launchEnvironment["FST_DEBUG_WHATS_NEW"] = "off"
        for key in resets { app.launchEnvironment[key] = "1" }
        if resetPagePreferences { app.launchEnvironment["FST_UI_TEST_RESET_PAGE_PREFERENCES"] = "1" }
        for (key, value) in env {
            if key == "FST_API_BASE_URL" && value != origin {
                throw NSError(domain: "FestivalDesktopUITests", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "A journey cannot replace its fixture origin",
                ])
            }
            app.launchEnvironment[key] = value
        }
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
    ) throws -> XCUIApplication {
        let app = try makeApp(env, resetPagePreferences: resetPagePreferences)
        app.launch()
        return app
    }
}
