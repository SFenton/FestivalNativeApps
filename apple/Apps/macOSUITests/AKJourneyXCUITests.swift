import Foundation
import XCTest

/// Native Mac journeys. They are compiled by default and run only on an authorized GUI runner.
final class AKJourneyXCUITests: XCTestCase {
    // MARK: - Shell and accessibility

    @MainActor
    func testNativeShellAnonymousAndSelectedNavigation() throws {
        for (profile, expected) in [(false, "Select Profile"), (true, "Fixture Player 1")] {
            let app = try FestivalDesktopApp.launch(profile ? ["FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1"] : [:])
            defer { app.terminate() }
            XCTAssertTrue(element("fst.nav.songs", in: app).waitForExistence(timeout: 15))
            XCTAssertEqual(element("fst.nav.statistics", in: app).exists, profile)
            XCTAssertTrue(app.buttons[expected].waitForExistence(timeout: 10) || app.descendants(matching: .any)
                .matching(identifier: profile ? "fst.profile.sidebar.name" : "fst.profile.sidebar.select").firstMatch.exists)
            app.typeKey(",", modifierFlags: .command)
            XCTAssertTrue(app.buttons["General"].waitForExistence(timeout: 10)
                          || app.descendants(matching: .any).matching(identifier: "fst.settings.pane.general.content").firstMatch.exists)
            XCTAssertFalse(element("fst.nav.settings", in: app).exists)
            capture(app, "shell-\(profile ? "selected" : "anonymous")")
        }
    }

    /// The toolbar and the menu must activate the exact same command, without changing
    /// a stale sidebar selection when Command-Comma opens Settings.
    @MainActor
    func testToolbarMenuEquivalenceAndNativeAccessibility() throws {
        let app = try FestivalDesktopApp.launch()
        defer { app.terminate() }
        let sort = element("fst.songs.sort", in: app)
        XCTAssertTrue(sort.waitForExistence(timeout: 15))
        sort.click()
        XCTAssertTrue(element("fst.songs.sort.form", in: app).waitForExistence(timeout: 10))
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let menu = app.menuBars.menuBarItems["View"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.click()
        XCTAssertTrue(menu.menuItems["Sort…"].waitForExistence(timeout: 10))
        menu.menuItems["Sort…"].click()
        XCTAssertTrue(element("fst.songs.sort.form", in: app).waitForExistence(timeout: 10))
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.buttons["General"].waitForExistence(timeout: 10))
        XCTAssertFalse(element("fst.nav.settings", in: app).exists)
        if #available(macOS 14, *) {
            try app.performAccessibilityAudit(for: .all) { _ in false }
        }
    }

    /// A wide native split and narrow push must preserve the same route and reading position.
    @MainActor
    func testSplitResizeAndKeyboardFollowSelectedRoute() throws {
        let app = try FestivalDesktopApp.launch([
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1", "FST_DEBUG_TAB": "rivals",
            "FST_DEBUG_WINDOW_SIZE": "1280x820",
        ])
        defer { app.terminate() }
        XCTAssertTrue(element("fst.nav.rivals", in: app).waitForExistence(timeout: 15))
        let row = element("fst.rivals.row.", in: app, prefix: true)
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.click()
        XCTAssertTrue(element("fst.split.trailing", in: app).waitForExistence(timeout: 15))
        capture(app, "split-wide")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTAssertFalse(element("fst.split.trailing", in: app).exists)
        let narrow = try FestivalDesktopApp.launch([
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1", "FST_DEBUG_TAB": "rivals",
            "FST_DEBUG_WINDOW_SIZE": "760x540",
        ])
        defer { narrow.terminate() }
        XCTAssertTrue(element("fst.rivals.row.", in: narrow, prefix: true).waitForExistence(timeout: 15))
        element("fst.rivals.row.", in: narrow, prefix: true).click()
        XCTAssertFalse(element("fst.split.trailing", in: narrow).exists)
        XCTAssertTrue(narrow.buttons["Back"].waitForExistence(timeout: 10))
        capture(narrow, "split-narrow")
    }

    // MARK: - Feature routes

    @MainActor
    func testFeatureRoutesAnonymousAndSelected() throws {
        for (tab, expected) in [
            ("songs", "fst.songs.page"), ("leaderboards", "fst.leaderboards"), ("shop", "fst.shop.list"),
            ("suggestions", "fst.rivals.list"), ("statistics", "fst.player.available"),
            ("rivals", "fst.rivals.list"), ("compete", "fst.rivals.list"),
        ] {
            let selected = ["suggestions", "statistics", "rivals", "compete"].contains(tab)
            let app = try FestivalDesktopApp.launch([
                "FST_DEBUG_TAB": tab, "FST_DEBUG_PROFILE": selected ? "fixture-player-1:Fixture Player 1" : "",
            ])
            defer { app.terminate() }
            XCTAssertTrue(element(expected, in: app).waitForExistence(timeout: 20), tab)
            if ["suggestions", "rivals", "compete"].contains(tab) {
                XCTAssertEqual(app.windows.firstMatch.title, tab.capitalized)
            }
            capture(app, tab)
            if tab == "songs" {
                let song = element("fst.songs.row.fixture-pulse", in: app)
                XCTAssertTrue(song.waitForExistence(timeout: 15))
                song.click()
                XCTAssertTrue(element("fst.song-detail.intensity.Solo_Guitar", in: app).waitForExistence(timeout: 15))
                capture(app, "song-detail")
            }
        }
    }

    @MainActor
    func testUnavailableProfileOffersRetryWithoutLosingNavigation() throws {
        let app = try FestivalDesktopApp.launch(["FST_DEBUG_ROUTE": "player:fixture-denied"])
        defer { app.terminate() }
        let retry = app.buttons["Retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        XCTAssertTrue(retry.isEnabled)
        retry.click()
        XCTAssertTrue(retry.waitForExistence(timeout: 15))
        app.typeKey("[", modifierFlags: .command)
        XCTAssertTrue(element("fst.songs.row.fixture-pulse", in: app).waitForExistence(timeout: 15))
    }

    @MainActor
    func testNativeFixtureLaunchPerformance() throws {
        let app = try FestivalDesktopApp.makeApp()
        defer { app.terminate() }
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            app.launch()
        }
    }

    // MARK: - Helpers

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication, prefix: Bool = false) -> XCUIElement {
        let query = app.descendants(matching: .any)
        return (prefix ? query.matching(NSPredicate(format: "identifier BEGINSWITH %@", identifier))
            : query.matching(identifier: identifier)).firstMatch
    }

    @MainActor
    private func capture(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "ak-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
