import XCTest

// MARK: - Shell chrome helpers

/// Shell chrome lookups shared by the phone and iPhone Duo journeys (tabs in a
/// horizontal or system vertical bar, toolbar items that may sit in the bar's overflow).
enum ShellUITestSupport {
    /// Open Notifications from the standalone bell or the slab avatar's account menu.
    @MainActor
    static func openNotifications(
        in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        tapAccountDestination(
            directIdentifier: "fst.shell.notifications", menuLabel: "Notifications",
            in: app, file: file, line: line
        )
    }

    /// Open the selected player's Profile from the slab avatar menu or other Profile item.
    @MainActor
    static func openOwnProfile(
        in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(
            profile.waitForExistence(timeout: FestivalApp.budget(10)),
            "No account avatar is visible", file: file, line: line
        )
        profile.tap()
        if app.buttons["fst.shell.notifications"].exists { return }
        let menu = menuAccountAction("Profile", in: app)
        XCTAssertTrue(
            menu.waitForExistence(timeout: FestivalApp.budget(5)),
            "The account menu has no Profile", file: file, line: line
        )
        menu.tap()
    }

    /// The native Back control, including the folded rail outside the navigation bar.
    @MainActor
    static func backButton(in app: XCUIApplication) -> XCUIElement {
        let systemBack = app.buttons["BackButton"].firstMatch
        return systemBack.exists ? systemBack : app.buttons.matching(
            NSPredicate(format: "label == %@", "Back")
        ).firstMatch
    }

    /// Open a Settings topic from the UIKit list; the SwiftUI reference keeps its inline controls.
    @MainActor
    static func openSettingsTopic(
        _ topic: String, showing control: XCUIElement, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        #if FST_UIKIT_PORT
        if !control.exists {
            let row = app.buttons["fst.settings.topic.\(topic)"]
            if !row.waitForExistence(timeout: FestivalApp.budget(2)) {
                leaveSettingsTopic(in: app, file: file, line: line)
            }
            XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(10)), file: file, line: line)
            let scroll = app.scrollViews.containing(.button, identifier: row.identifier).firstMatch
            for _ in 0..<6 where !row.isHittable { scroll.swipeUp() }
            for _ in 0..<6 where !row.isHittable { scroll.swipeDown() }
            XCTAssertTrue(row.isHittable, file: file, line: line)
            row.tap()
            XCTAssertTrue(control.waitForExistence(timeout: FestivalApp.budget(10)), file: file, line: line)
        }
        #endif
    }

    /// Return from a UIKit topic to the root list, whether it pushed or opened a split detail.
    @MainActor
    static func leaveSettingsTopic(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        #if FST_UIKIT_PORT
        let splitBack = app.buttons[SplitBandUITestSupport.rootBackID]
        let back = splitBack.exists ? splitBack : backButton(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: FestivalApp.budget(10)), file: file, line: line)
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: FestivalApp.budget(5)), file: file, line: line)
        #endif
    }

    /// On-screen buttons titled `title` that are not in a navigation bar or the drawer.
    ///
    /// The Duo shows its tabs in a vertical bar that XCUITest does not report as a tab
    /// bar, so tabs are the on-screen buttons with a section's title outside navigation
    /// bars (where a back button may carry the previous page's title) and outside the
    /// navigation drawer (whose rows carry the same titles).
    ///
    /// - Parameters:
    ///   - title: The section title.
    ///   - app: The running app.
    /// - Returns: The matching tab buttons.
    @MainActor
    static func tabButtons(_ title: String, in app: XCUIApplication) -> [XCUIElement] {
        let bars = app.navigationBars.allElementsBoundByIndex.map(\.frame)
        return app.buttons.matching(NSPredicate(
            format: "label == %@ AND NOT (identifier BEGINSWITH %@)", title, "fst.shell.drawer"
        )).allElementsBoundByIndex.filter { button in
            let frame = button.frame
            return frame.width > 1 && frame.height > 1 && !bars.contains { $0.intersects(frame) }
        }
    }

    /// Tap a shell toolbar button, from the toolbar overflow (More) when the vertical bar
    /// has no room for it (the drawer and Profile buttons on a pushed page).
    ///
    /// - Parameters:
    ///   - identifier: The button's accessibility identifier.
    ///   - labels: Titles the overflow menu may list it under (its `Label` title).
    ///   - app: The running app.
    @MainActor
    static func tapToolbarItem(
        _ identifier: String, overflowLabels labels: [String], in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let direct = app.buttons[identifier]
        if direct.waitForExistence(timeout: 3), direct.isHittable {
            direct.tap()
            return
        }
        let more = overflowButton(in: app)
        XCTAssertTrue(more.waitForExistence(timeout: 10), "No \(identifier) or toolbar overflow", file: file, line: line)
        more.tap()
        let entry = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@", identifier, labels)).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "The overflow has no \(identifier) entry", file: file, line: line)
        entry.tap()
    }

    /// Tap a direct account item, otherwise open the retained avatar menu first.
    @MainActor
    private static func tapAccountDestination(
        directIdentifier: String?, menuLabel: String, in app: XCUIApplication,
        file: StaticString, line: UInt
    ) {
        if let directIdentifier {
            let direct = app.buttons[directIdentifier]
            if direct.waitForExistence(timeout: FestivalApp.budget(2)), direct.isHittable {
                direct.tap()
                return
            }
        }
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(
            profile.waitForExistence(timeout: FestivalApp.budget(10)),
            "No account avatar is visible", file: file, line: line
        )
        profile.tap()
        let action = menuAccountAction(menuLabel, in: app)
        XCTAssertTrue(
            action.waitForExistence(timeout: FestivalApp.budget(5)),
            "The account menu has no \(menuLabel)", file: file, line: line
        )
        action.tap()
    }

    @MainActor
    private static func menuAccountAction(
        _ label: String, in app: XCUIApplication
    ) -> XCUIElement {
        let predicate = NSPredicate(format: "label BEGINSWITH %@", label)
        let button = app.buttons.matching(predicate).firstMatch
        if button.waitForExistence(timeout: 3) { return button }
        return app.menuItems.matching(predicate).firstMatch
    }

    /// The bar's More button: the bottom toolbar's, or the navigation bar's where the
    /// UIKit shell collapses Open Navigation into it (the folded iPhone Duo window with a
    /// profile, `UKRootChrome.install`).
    ///
    /// - Parameter app: The running app.
    /// - Returns: The first overflow button.
    @MainActor
    static func overflowButton(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "identifier IN %@", ["BottomOverflowBarButtonItem", "TopOverflowBarButtonItem"])
        ).firstMatch
    }
}

// MARK: - iPhone Duo pose

extension XCTestCase {
    /// Hold the Duo's hinge at an angle for the rest of this test, then put it back. Call it
    /// before measuring anything that depends on the panel, so the result never depends on the
    /// pose the previous test left behind.
    ///
    /// The simulated hinge sometimes stops short of the requested angle, so a stalled move is
    /// asked for again before it counts as a failure.
    ///
    /// - Parameter angle: Radians: 0 is the folded cover, `.pi` fully open.
    /// - Returns: False, changing nothing, on a device without a hinge.
    @MainActor
    @discardableResult
    func holdDuoHinge(
        at angle: CGFloat, file: StaticString = #filePath, line: UInt = #line
    ) -> Bool {
        #if compiler(>=6.4.4) && targetEnvironment(simulator)
        guard #available(iOS 27.3, *), let hinge = XCUIDevice.shared.hinge else { return false }
        let original = hinge.angle
        addTeardownBlock { @MainActor in
            XCUIDevice.shared.hinge?.angle = original
        }
        for _ in 0..<3 {
            if abs(hinge.angle - angle) < 0.02 { return true }
            hinge.angle = angle
            if FeedbackJourney.waitUntil(timeout: 5, { abs(hinge.angle - angle) < 0.02 }) { return true }
        }
        XCTFail("The hinge stopped at \(hinge.angle), not \(angle)", file: file, line: line)
        return true
        #else
        return false
        #endif
    }
}
