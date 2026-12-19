import UIKit
import XCTest

/// The account bell follows identity transitions in place on folded iPhone Duo.
final class AccountChromeSelectionJourneyTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Selection, switch and drawer deselection update the native bell without navigating away.
    @MainActor
    func testSelectSwitchAndDeselectUpdatesBellWithoutNavigation() throws {
        let app = launch(reduceMotion: false)
        defer { app.terminate() }
        try runJourney(in: app)
    }

    /// The same transitions settle immediately at AX5 and retain a clean accessibility tree.
    @MainActor
    func testReduceMotionCompletesBellTransitionsWithoutAnimation() throws {
        let app = launch(
            reduceMotion: true,
            contentSizeCategory: "UICTContentSizeCategoryAccessibilityExtraExtraExtraLarge"
        )
        defer { app.terminate() }
        try runJourney(in: app, switches: false)
    }

    /// Switching from many unread to two, then zero, never navigates away from the selected profile.
    @MainActor
    func testSwitchFromManyToTwoToZeroUpdatesBellWithoutNavigation() throws {
        let app = launch(reduceMotion: false, profile: "fixture-notify-many:Notify Many")
        defer { app.terminate() }
        assertBell(in: app, label: "Notifications, 24 unread")
        assertReadingOrder(in: app)
        for (query, label) in [
            ("Fixture Player 1", "Notifications, 2 unread"),
            ("Fixture Player 2", "Notifications"),
        ] {
            switchToPlayer(query, in: app)
            assertBell(in: app, label: label)
            XCTAssertTrue(SongsUITestSupport.playerPage(in: app).exists, "Switch navigated away from the profile")
            assertReadingOrder(in: app)
        }
    }

    /// Opens the fixture and selects a fresh profile.
    ///
    /// - Parameters:
    ///   - reduceMotion: Whether to enable the app's Reduce Motion setting.
    ///   - contentSizeCategory: Optional Dynamic Type override passed as a launch argument.
    ///   - profile: An optional preselected debug profile; otherwise launch clears the selection.
    /// - Returns: The launched app.
    @MainActor
    private func launch(
        reduceMotion: Bool, contentSizeCategory: String? = nil, profile: String? = nil
    ) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        var environment = [
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_DEBUG_FLAT_BACKDROP": "1",
            "FST_DEBUG_TAB": "settings", "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_STILL_BACKGROUND": "0",
        ]
        if let profile { environment["FST_DEBUG_PROFILE"] = profile }
        else { environment["FST_UI_TEST_CLEAR_PROFILE"] = "1" }
        let app = FestivalApp.makeApp(environment)
        app.launchArguments += ["-fst.accessibility.reduceMotion", reduceMotion ? "1" : "0"]
        if let contentSizeCategory {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSizeCategory]
        }
        app.launch()
        return app
    }

    /// Exercises selection and deselection, optionally switching to a zero-unread player.
    ///
    /// - Parameters:
    ///   - app: The running fixture app.
    ///   - switches: Whether to include the A-to-B switch.
    /// - Throws: A missing control or confirmation.
    @MainActor
    private func runJourney(in app: XCUIApplication, switches: Bool = true) throws {
        let profile = app.buttons["fst.shell.profile"]
        let bell = app.buttons["fst.shell.notifications"]
        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertEqual(profile.label, "Choose Profile")
        XCTAssertFalse(bell.exists)
        SongsUITestSupport.viewFixturePlayer("fixture-player-1", query: "Fixture Player 1", in: app)
        let select = SongsUITestSupport.profileSelectionAction(in: app)
        XCTAssertTrue(select.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertEqual(select.label, "Select Profile")
        XCTAssertTrue(select.isHittable)
        select.tap()
        assertBell(in: app, label: "Notifications, 2 unread")
        XCTAssertTrue(SongsUITestSupport.playerPage(in: app).exists, "Selection navigated away from the profile")
        assertReadingOrder(in: app)

        if switches {
            switchToPlayer("Fixture Player 2", in: app)
            assertBell(in: app, label: "Notifications")
            XCTAssertTrue(SongsUITestSupport.playerPage(in: app).exists, "Switch navigated away from the profile")
            assertReadingOrder(in: app)
        }

        for _ in 0..<3 {
            let drawer = app.buttons["fst.shell.drawer.open"]
            let overflow = ShellUITestSupport.overflowButton(in: app)
            if (drawer.exists && drawer.isHittable) || (overflow.exists && overflow.isHittable) { break }
            let back = ShellUITestSupport.backButton(in: app)
            XCTAssertTrue(back.waitForExistence(timeout: FestivalApp.budget(10)))
            back.tap()
        }
        ShellUITestSupport.tapToolbarItem(
            "fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app
        )
        let deselectID = "fst.shell.drawer.deselect-profile"
        let deselect = app.buttons[deselectID]
        XCTAssertTrue(deselect.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(deselect.isHittable)
        deselect.tap()
        let confirm = app.buttons.matching(NSPredicate(
            format: "label == %@ AND identifier != %@", "Deselect Profile", deselectID
        )).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: FestivalApp.budget(10)))
        confirm.tap()
        XCTAssertTrue(bell.waitForNonExistence(timeout: FestivalApp.budget(10)), "The bell remained after deselection")
        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertEqual(profile.label, "Choose Profile")
        XCTAssertTrue(profile.isHittable)
        XCTAssertFalse(app.buttons[deselectID].exists)
    }

    /// Opens global search from the current page and confirms switching to the named player.
    @MainActor
    private func switchToPlayer(_ name: String, in app: XCUIApplication) {
        let search = app.buttons.matching(NSPredicate(format: "label == %@", "Search")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: FestivalApp.budget(10)))
        search.tap()
        let field = app.searchFields["Search songs, players, or bands"]
        XCTAssertTrue(field.waitForExistence(timeout: FestivalApp.budget(10)))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40) + name)
        let result = app.buttons.matching(identifier: "fst.global-search.result.player").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: FestivalApp.budget(15)), "Search for \(name) left \(field.value ?? "")")
        result.tap()
        XCTAssertTrue(SongsUITestSupport.playerPage(in: app).waitForExistence(timeout: FestivalApp.budget(15)))
        SongsUITestSupport.assertPlayerTitle(name, in: app)
        let switchAction = SongsUITestSupport.profileSelectionAction(in: app)
        XCTAssertTrue(switchAction.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertEqual(switchAction.label, "Switch To This Profile")
        switchAction.tap()
        let confirm = app.buttons["Switch Profile"]
        XCTAssertTrue(confirm.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(confirm.isHittable)
        confirm.tap()
    }

    /// Requires the exact, uncapped accessibility label and a hittable native bell.
    ///
    /// - Parameters:
    ///   - app: The running app.
    ///   - label: The expected VoiceOver label.
    @MainActor
    private func assertBell(in app: XCUIApplication, label: String) {
        let bell = app.buttons["fst.shell.notifications"]
        XCTAssertTrue(bell.waitForExistence(timeout: FestivalApp.budget(15)), "The bell did not appear")
        let expected = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: bell)
        wait(for: [expected], timeout: FestivalApp.budget(15))
        XCTAssertEqual(bell.identifier, "fst.shell.notifications")
        XCTAssertTrue(bell.isHittable)
    }

    /// The bell precedes Profile in the rail's accessibility and visual reading order.
    ///
    /// - Parameter app: The running app on a profile page.
    @MainActor
    private func assertReadingOrder(in app: XCUIApplication) {
        let bell = app.buttons["fst.shell.notifications"]
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.isHittable)
        XCTAssertLessThan(bell.frame.midY, profile.frame.midY)
        let nodes = try? FestivalApp.snapshotNodes(in: app) {
            ["fst.shell.notifications", "fst.shell.profile"].contains($0.identifier)
        }
        XCTAssertEqual(nodes?.map(\.identifier), ["fst.shell.notifications", "fst.shell.profile"])
    }
}
