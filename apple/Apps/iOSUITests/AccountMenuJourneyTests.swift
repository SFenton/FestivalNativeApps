import XCTest

/// Slab-iPhone account chrome: one avatar carries the count and owns a native menu.
final class AccountMenuJourneyTests: XCTestCase {
    private static let origin = ProcessInfo.processInfo.environment[
        "FST_NOTIFICATIONS_FIXTURE_URL"
    ] ?? "http://127.0.0.1:8765"

    @MainActor
    func testNoProfileShowsChooseProfileAndOpensPicker() throws {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": Self.origin,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
        ])
        app.launch()
        defer { app.terminate() }
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertEqual(profile.label, "Choose Profile")
        XCTAssertFalse(app.buttons["fst.shell.notifications"].exists)
        profile.tap()
        XCTAssertTrue(app.searchFields.matching(
            NSPredicate(format: "placeholderValue == %@", "Search players or bands")
        ).firstMatch.waitForExistence(timeout: FestivalApp.budget(15)))
    }

    @MainActor
    func testAvatarCarriesCountAndOpensMenu() throws {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": Self.origin,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-notify-many:Notify Many",
        ])
        app.launch()
        defer { app.terminate() }
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(15)))
        let counted = expectation(
            for: NSPredicate(format: "label CONTAINS %@", "24 unread notifications"),
            evaluatedWith: profile
        )
        XCTAssertEqual(XCTWaiter().wait(for: [counted], timeout: FestivalApp.budget(15)), .completed)
        XCTAssertFalse(app.buttons["fst.shell.notifications"].exists)
        XCTAssertTrue(FestivalApp.isAllowedBadgeValue(profile.value, label: profile.label))
        XCTAssertGreaterThanOrEqual(profile.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(profile.frame.height, 43.5)

        profile.tap()
        let actions = menuActions(in: app)
        XCTAssertTrue(actions.profile.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(actions.notifications.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(actions.notifications.label.hasPrefix("Notifications"))
        actions.notifications.tap()
        XCTAssertTrue(app.collectionViews["fst.notifications.list"].waitForExistence(
            timeout: FestivalApp.budget(15)
        ))
        let close = app.buttons["fst.notifications.close"]
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: FestivalApp.budget(10)))

        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(10)))
        profile.tap()
        let profileAction = menuActions(in: app).profile
        XCTAssertTrue(profileAction.waitForExistence(timeout: FestivalApp.budget(10)))
        profileAction.tap()
        XCTAssertTrue(app.scrollViews["fst.player.available"].waitForExistence(
            timeout: FestivalApp.budget(15)
        ))
        XCTAssertTrue(app.staticTexts["Global Statistics"].waitForExistence(
            timeout: FestivalApp.budget(10)
        ), "The Statistics page should show")
    }

    @MainActor
    func testAccountMenuAccessibility() throws {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": Self.origin,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-notify-many:Notify Many",
        ])
        app.launch()
        defer { app.terminate() }
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(15)))
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .hitRegion])
        profile.tap()
        XCTAssertTrue(menuActions(in: app).profile.waitForExistence(
            timeout: FestivalApp.budget(10)
        ))
        try app.performAccessibilityAudit(for: [
            .sufficientElementDescription, .hitRegion
        ])
    }

    @MainActor
    private func menuActions(in app: XCUIApplication) -> (
        profile: XCUIElement, notifications: XCUIElement
    ) {
        let profile = app.buttons.matching(
            NSPredicate(format: "label == %@", "Profile")
        ).firstMatch
        let notifications = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Notifications")
        ).firstMatch
        if profile.exists && notifications.exists { return (profile, notifications) }
        return (
            app.menuItems.matching(NSPredicate(format: "label == %@", "Profile")).firstMatch,
            app.menuItems.matching(
                NSPredicate(format: "label BEGINSWITH %@", "Notifications")
            ).firstMatch
        )
    }
}
