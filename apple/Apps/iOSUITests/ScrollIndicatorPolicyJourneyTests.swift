import XCTest

/// UIKit pages and sheets hide scroll indicators while preserving an accessible scroll cue.
final class ScrollIndicatorPolicyJourneyTests: XCTestCase {
    private static let origin =
        ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"]
        ?? "http://127.0.0.1:8765"

    @MainActor
    func testPrimaryTabsNeverExposeScrollBars() throws {
        let iPad = UIDevice.current.userInterfaceIdiom == .pad
        let app = fixtureApp(profile: true, tab: iPad ? "songs" : nil)
        app.launch()
        defer { app.terminate() }

        var destinations = [("Songs", "fst.songs.list")]
        if !iPad {
            destinations += [
                ("Suggestions", "fst.suggestions.list"),
                ("Compete", "fst.rivals.page.scroll"),
            ]
        }
        for (tab, identifier) in destinations {
            if tab != "Songs" {
                let control = SongsUITestSupport.rootControl(tab, app: app)
                XCTAssertTrue(control.waitForExistence(timeout: 20), "Missing \(tab) tab")
                if !control.isSelected { control.tap() }
            }
            let scroll = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
            XCTAssertTrue(scroll.waitForExistence(timeout: 20), "Missing \(tab) scroll surface")
            scroll.swipeUp()
            slowDrag(scroll)
            assertNoScrollBars(app)
        }
    }

    @MainActor
    func testSettingsNeverExposesScrollBars() {
        let app = fixtureApp(profile: true, tab: "settings")
        app.launch()
        defer { app.terminate() }

        let scroll = app.scrollViews["fst.settings.page.scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: 20), "Missing Settings scroll surface")
        scroll.swipeUp()
        slowDrag(scroll)
        assertNoScrollBars(app)
    }

    @MainActor
    func testNotificationsNeverExposeScrollBars() throws {
        let app = fixtureApp(profile: true)
        app.launch()
        defer { app.terminate() }

        // PLAN S2 routes Notifications through the selected avatar menu on slab phones.
        ShellUITestSupport.openNotifications(in: app)
        let list = app.collectionViews["fst.notifications.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 15), "Notifications list did not load")
        list.swipeUp()
        slowDrag(list)
        assertNoScrollBars(app)
    }

    @MainActor
    func testSongsSectionIndexStaysReachableWithoutScrollBars() throws {
        let app = fixtureApp()
        app.launch()
        defer { app.terminate() }

        let list = app.collectionViews["fst.songs.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        XCTAssertTrue(list.isHittable)
        let elements = app.descendants(matching: .any)
        let rail = elements["fst.songs.section-index"]
        XCTAssertTrue(rail.waitForExistence(timeout: 10), "Songs has no section index")
        let adjustable = elements["fst.songs.section-index.adjustable"]
        XCTAssertTrue(adjustable.waitForExistence(timeout: 5), "Songs index is not adjustable")
        let target = adjustable.value as? String == "Z" ? "A" : "Z"
        let letter = rail.staticTexts[target]
        XCTAssertTrue(letter.exists, "Songs index is missing \(target)")
        letter.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", target), object: adjustable)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: FestivalApp.budget(8)), .completed)
        assertNoScrollBars(app)
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription]) {
            $0.element?.identifier.hasPrefix("fst.songs.section-index") != true
        }
    }

    @MainActor
    private func fixtureApp(profile: Bool = false, tab: String? = nil) -> XCUIApplication {
        var environment = [
            "FST_API_BASE_URL": Self.origin,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
        ]
        if profile {
            environment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        }
        if let tab { environment["FST_DEBUG_TAB"] = tab }
        return FestivalApp.makeApp(environment)
    }

    @MainActor
    private func assertNoScrollBars(
        _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        let bars = app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH 'Vertical scroll bar' OR label BEGINSWITH 'Horizontal scroll bar'"
        ))
        XCTAssertEqual(bars.count, 0, "A UIKit scroll indicator is exposed", file: file, line: line)
    }

    @MainActor
    private func slowDrag(_ scroll: XCUIElement) {
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        start.press(
            forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -180)),
            withVelocity: .slow, thenHoldForDuration: 0.3
        )
    }
}
