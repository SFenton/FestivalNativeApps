import UIKit
import XCTest

/// Shell chrome journeys: the hamburger drawer, tab re-tap-to-root, and the
/// trailing bell/avatar capsule order — fixture-backed, never production.
///
/// Hosted (macOS) snapshot coverage for the drawer's per-profile content lives in
/// `ShellChromeHostedTests.swift`; this file covers what only a real device
/// navigation stack and toolbar layout can prove.
final class ShellJourneyTests: XCTestCase {
    /// Launch against the loopback fixture service with a selected profile and no
    /// first-run carousel in the way (`FST_DEBUG_FIRST_RUN` defaults to off in Debug).
    @MainActor
    private func fixtureApp(profile: Bool) -> XCUIApplication {
        var env = [
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
        ]
        if profile {
            env["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        }
        return FestivalApp.makeApp(env)
    }

    // MARK: - Drawer

    /// The drawer opens on the hamburger button and closes on its own close button.
    @MainActor
    func testDrawerOpensAndCloses() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: false)
        app.launch()
        let open = app.buttons["fst.shell.drawer.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let drawer = app.descendants(matching: .any).matching(identifier: "fst.shell.drawer").firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        app.buttons["fst.shell.drawer.close"].tap()
        XCTAssertTrue(waitForDisappearance(of: drawer, timeout: 10))
    }

    // MARK: - Tab re-tap pops to root

    /// Re-tapping the already-selected Leaderboards tab pops a pushed Full Rankings
    /// page back to the Leaderboards root, matching the web's tab semantics.
    @MainActor
    func testReTappingActiveTabPopsToRoot() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: false)
        app.launch()
        let leaderboardsTab = app.tabBars.buttons["Leaderboards"]
        XCTAssertTrue(leaderboardsTab.waitForExistence(timeout: 15))
        leaderboardsTab.tap()
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: 15))
        // Label is now "View all N rankings"; match the card's stable identifier.
        let viewAll = app.buttons.matching(
            NSPredicate(format: "identifier ENDSWITH '.view-all'")
        ).firstMatch
        XCTAssertTrue(viewAll.waitForExistence(timeout: 15))
        viewAll.tap()
        let rankingsTitle = app.navigationBars.matching(
            NSPredicate(format: "identifier CONTAINS 'Rankings'")
        ).firstMatch
        XCTAssertTrue(rankingsTitle.waitForExistence(timeout: 15))
        // Re-tap the same (already active) tab: this must pop back to the root,
        // not merely re-select an already-selected tab and do nothing.
        leaderboardsTab.tap()
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: 15))
        XCTAssertFalse(rankingsTitle.exists)
    }

    /// Switching tabs retains a real Songs push; tapping the selected tab again pops it.
    @MainActor
    func testSwitchingTabsRetainsSongDetailUntilSongsIsReselected() throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launchEnvironment["FST_DEBUG_TAB"] = "songs"
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.settings.hideShop", "YES",
            "-fst.songs.sortMode", "title", "-fst.songs.sortAscending", "YES",
        ]
        app.launch()
        defer { app.terminate() }

        let row = app.buttons["fst.songs.row.fixture-pulse"]
        let pausedSort = app.descendants(matching: .any)["fst.songs.sort-paused"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertFalse(pausedSort.exists)
        let songs = SongsUITestSupport.rootControl("Songs", app: app)
        XCTAssertTrue(songs.isSelected)
        SongsUITestSupport.record(app, name: "song-tab-initial-root")
        row.tap()
        let detail = app.staticTexts["Intensity"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10) && detail.isHittable)
        SongsUITestSupport.record(app, name: "song-tab-detail-pushed")

        let settings = SongsUITestSupport.rootControl("Settings", app: app)
        XCTAssertTrue(settings.isHittable)
        settings.tap()
        let instruments = app.descendants(matching: .any)["fst.settings.show-instrument-icons"].firstMatch
        ShellUITestSupport.openSettingsTopic("appSettings", showing: instruments, in: app)
        XCTAssertTrue(instruments.waitForExistence(timeout: 10))
        XCTAssertTrue(settings.isSelected)
        XCTAssertFalse(songs.isSelected)
        XCTAssertFalse(detail.isHittable)
        SongsUITestSupport.record(app, name: "song-tab-settings-selected")

        songs.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 10) && detail.isHittable)
        XCTAssertTrue(songs.isSelected)
        XCTAssertFalse(settings.isSelected)
        SongsUITestSupport.record(app, name: "song-tab-detail-restored")

        songs.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10) && row.isHittable)
        XCTAssertTrue(songs.isSelected)
        XCTAssertFalse(pausedSort.exists)
        XCTAssertFalse(detail.isHittable)
        SongsUITestSupport.record(app, name: "song-tab-reselected-root")
    }

    #if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
    /// Leaving a real Rankings split replaces only its page content and keeps the native tab rail in place.
    @MainActor
    func testPhysicalDuoRankingsToSongsDoesNotMoveTheRail() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let angle = hinge.angle
        let orientation = device.orientation
        defer {
            device.orientation = orientation
            hinge.angle = angle
        }
        device.orientation = .portrait
        hinge.angle = .pi
        let app = fixtureApp(profile: false)
        app.launchEnvironment["FST_DEBUG_TAB"] = "leaderboards"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
        app.launch()
        defer { app.terminate() }

        let window = app.windows.firstMatch
        let viewAll = app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            window.frame.size == CGSize(width: 951, height: 669) && abs(hinge.angle - .pi) < 0.05
                && viewAll.isHittable
        })
        viewAll.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))

        let songs = SongsUITestSupport.rootControl("Songs", app: app)
        let leaderboards = SongsUITestSupport.rootControl("Leaderboards", app: app)
        let settings = SongsUITestSupport.rootControl("Settings", app: app)
        let tabs = [songs, leaderboards, settings]
        XCTAssertTrue(tabs.allSatisfy(\.isHittable))
        let before = tabs.map(\.frame)
        SongsUITestSupport.record(app, name: "duo-rankings-before-songs")
        songs.tap()
        XCTAssertTrue(app.navigationBars["Songs"].waitForExistence(timeout: 10))
        XCTAssertTrue(songs.isSelected)
        XCTAssertFalse(leaderboards.isSelected)
        for (tab, frame) in zip(tabs, before) {
            XCTAssertEqual(tab.frame.midX, frame.midX, accuracy: 1, tab.label)
            XCTAssertEqual(tab.frame.midY, frame.midY, accuracy: 1, tab.label)
        }
        SongsUITestSupport.record(app, name: "duo-songs-after-rankings")
        leaderboards.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
        XCTAssertTrue(app.navigationBars["Lead Rankings"].exists, "Leaving does not reset the Rankings selection")
    }
    #endif

    // MARK: - Trailing capsule order

    /// With a profile selected, the bell sits left of the avatar in the trailing
    /// capsule (avatar rightmost), per the toolbar order rule in
    /// `.agents/controls/app-navigation/ios.md`.
    @MainActor
    func testBellSitsLeftOfAvatarInTrailingCapsule() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        let bell = app.buttons["fst.shell.notifications"]
        let avatar = app.buttons["fst.shell.profile"]
        XCTAssertTrue(bell.waitForExistence(timeout: 15))
        XCTAssertTrue(avatar.waitForExistence(timeout: 10))
        XCTAssertLessThan(
            bell.frame.minX, avatar.frame.minX,
            "The profile avatar must stay rightmost of the shared trailing capsule"
        )
    }

    /// The folded Duo keeps Back/Hamburger, the unread bell and selected identity on the
    /// native rail before contextual More.
    @MainActor
    func testFoldedRailKeepsSelectedAccountVisible() throws {
        try XCTSkipUnless((ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
                          "Needs the actual folded Duo vertical bar")
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        let bell = app.buttons["fst.shell.notifications"]
        let profile = app.buttons["fst.shell.profile"]
        let drawer = app.buttons["fst.shell.drawer.open"]
        let more = app.buttons["BottomOverflowBarButtonItem"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 15))
        XCTAssertTrue(bell.waitForExistence(timeout: 15))
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        XCTAssertTrue(more.waitForNonExistence(timeout: 10))
        let unread = NSPredicate(format: "label == %@", "Notifications, 2 unread")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: unread, evaluatedWith: bell)], timeout: 15), .completed)
        XCTAssertEqual(profile.label, "Profile: Fixture Player 1")
        XCTAssertTrue(drawer.isHittable && bell.isHittable && profile.isHittable)
        for control in [drawer, bell, profile] {
            XCTAssertGreaterThanOrEqual(control.frame.width, 44)
            XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        }
        XCTAssertLessThan(drawer.frame.midY, bell.frame.midY)
        XCTAssertLessThan(bell.frame.midY, profile.frame.midY)

        bell.tap()
        let close = app.buttons["fst.notifications.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10))
        drawer.tap()
        let panel = app.descendants(matching: .any)["fst.shell.drawer"]
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
    }

    /// Poll for an element to stop existing, since `XCTWaiter` has no
    /// "wait until it disappears" convenience on this Xcode version.
    ///
    /// - Parameters:
    ///   - element: Element expected to disappear.
    ///   - timeout: Seconds to poll.
    /// - Returns: True once the element no longer exists, false on timeout.
    @MainActor
    private func waitForDisappearance(of element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !element.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return !element.exists
    }
}
