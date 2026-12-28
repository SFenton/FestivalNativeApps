import XCTest

// MARK: - ProfileJourneyTests

/// Player-selection journeys against the loopback fixture (`tools/mock_service.py`
/// on `127.0.0.1:8765`), guarding the wrong-account bug fixed by Lane Z2.
///
/// Root cause: `ProfileSelectionSheet` placed every search result inside one Form
/// row, and an iOS List row fires *every* default-style Button it contains on one
/// tap, so tapping any result pushed one `/player/:accountId` per result and left
/// the last result's profile on top. These journeys assert the tapped account, and
/// only that account, is pushed: the page names it, and one Back returns to the
/// presenting tab root.
final class ProfileJourneyTests: XCTestCase {
    // MARK: Launch

    /// Anonymous fixture app on Songs with a still background (no carousel idle waits).
    @MainActor
    private func launchFixtureApp() -> XCUIApplication {
        FestivalApp.launch([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
        ])
    }

    // MARK: Helpers

    /// Open the root profile sheet, search, and tap one exact result row.
    ///
    /// - Parameters:
    ///   - accountId: Fixture account whose result row to tap.
    ///   - query: Search text that returns several results including `accountId`.
    ///   - app: Launched fixture app on a tab root.
    @MainActor
    private func openResult(_ accountId: String, query: String, in app: XCUIApplication) {
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        profile.tap()
        let search = app.searchFields.matching(NSPredicate(format: "placeholderValue == %@", "Search players or bands")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText(query)
        let result = app.buttons["fst.profile.result.\(accountId)"]
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        result.tap()
    }

    /// Require the pushed profile page to belong to exactly `displayName`.
    ///
    /// - Parameters:
    ///   - displayName: Fixture display name expected in the page title.
    ///   - app: App on the pushed player page.
    @MainActor
    private func assertViewing(_ displayName: String, in app: XCUIApplication) {
        XCTAssertTrue(SongsUITestSupport.playerPage(in: app).waitForExistence(timeout: 15))
        SongsUITestSupport.assertPlayerTitle(displayName, in: app)
    }

    /// One Back must land on the presenting tab root: only one route was pushed.
    ///
    /// - Parameter app: App on the pushed player page.
    @MainActor
    private func assertSingleBackReturnsToRoot(in app: XCUIApplication) {
        let back = ShellUITestSupport.backButton(in: app)
        guard back.waitForExistence(timeout: 10), back.isHittable else {
            XCTFail("No reachable Back button on the pushed player page")
            return
        }
        back.tap()
        XCTAssertTrue(
            app.buttons["fst.shell.profile"].waitForExistence(timeout: 10),
            "Back did not return to the tab root; more than one profile was pushed"
        )
        XCTAssertFalse(SongsUITestSupport.playerPage(in: app).exists)
    }

    // MARK: Journeys

    /// Tapping the *first* of several results opens that player, not the last one.
    @MainActor
    func testTappedSearchResultOpensExactlyThatPlayer() {
        let app = launchFixtureApp()
        openResult("fixture-player-1", query: "Fixture Player", in: app)
        assertViewing("Fixture Player 1", in: app)
        assertSingleBackReturnsToRoot(in: app)
    }

    /// A middle result of a longer list opens only that account.
    @MainActor
    func testMiddleSearchResultOpensExactlyThatPlayer() {
        let app = launchFixtureApp()
        openResult("fixture-player-2", query: "Player", in: app)
        assertViewing("Fixture Player 2", in: app)
        assertSingleBackReturnsToRoot(in: app)
    }

    /// Operator rule: Select on the Player Profile page updates it in place (the
    /// Select action leaves; Deselect lives in the drawer since operator batch 7; there
    /// is no "This Is Me" / "Public Profile" subtitle, matching the web). They never pop, push or dismiss, and
    /// the page keeps showing the same account throughout. Uses Settings, the one
    /// iPhone tab that exists both with and without a selected player, so tab-set
    /// changes cannot mask a navigation.
    @MainActor
    func testSelectAndDeselectUpdateProfilePageInPlace() {
        let app = FestivalApp.launch([
            "FST_API_BASE_URL": "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": "settings",
            "FST_DEBUG_ROUTE": "player:fixture-player-1",
        ])
        assertViewing("Fixture Player 1", in: app)

        let select = app.buttons["fst.player.select"]
        XCTAssertTrue(select.waitForExistence(timeout: 10))
        select.tap()
        // Selected in place: the Select action leaves and no Deselect replaces it (the
        // drawer owns Deselect since operator batch 7).
        let selectGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: select)
        XCTAssertEqual(XCTWaiter.wait(for: [selectGone], timeout: 10), .completed,
                       "Select did not update the page to its selected state in place")
        XCTAssertFalse(app.buttons["fst.player.deselect"].exists, "The player page must not offer Deselect")
        XCTAssertFalse(app.staticTexts["This Is Me"].exists)
        assertViewing("Fixture Player 1", in: app)
        XCTAssertTrue(app.navigationBars.buttons["BackButton"].exists, "The page was popped")
    }

    /// View A, go back, then view B: B's page shows B (no state kept from A).
    @MainActor
    func testSecondSearchShowsSecondPlayerNotFirst() {
        let app = launchFixtureApp()
        openResult("fixture-player-2", query: "Fixture Player", in: app)
        assertViewing("Fixture Player 2", in: app)
        assertSingleBackReturnsToRoot(in: app)
        openResult("fixture-player-1", query: "Fixture Player", in: app)
        assertViewing("Fixture Player 1", in: app)
        assertSingleBackReturnsToRoot(in: app)
    }

    /// Issue #290, the reported steps: choose a player from the profile button, select
    /// them, return to Songs, then press the profile button again. It opens that player's
    /// own profile (Statistics) instead of profile search, every time, and pressing it on
    /// that page pushes nothing more.
    @MainActor
    func testProfileButtonOpensSelectedPlayerInsteadOfSearch() {
        let app = launchFixtureApp()
        openResult("fixture-player-1", query: "Fixture Player", in: app)
        assertViewing("Fixture Player 1", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        XCTAssertTrue(profile.label.contains("Fixture Player 1"), profile.label)
        let page = SongsUITestSupport.playerPage(in: app)
        for attempt in 1...2 {
            ShellUITestSupport.openOwnProfile(in: app)
            XCTAssertTrue(page.waitForExistence(timeout: 15), "Press \(attempt) did not open the selected profile")
            XCTAssertFalse(app.buttons["fst.profile.close"].exists, "Press \(attempt) opened profile search")
            if UIDevice.current.userInterfaceIdiom == .pad {
                // Statistics is a sidebar row on iPad: the button selected it.
                SongsUITestSupport.rootControl("Songs", app: app).tap()
                XCTAssertTrue(page.waitForNonExistence(timeout: 10))
            } else {
                // Already on the selected player's page: nothing more is pushed.
                ShellUITestSupport.openOwnProfile(in: app)
                XCTAssertFalse(app.buttons["fst.profile.close"].waitForExistence(timeout: 2))
                assertSingleBackReturnsToRoot(in: app)
            }
        }
    }

    /// The native search field keeps the sheet's title and Close while focused
    /// (`.searchable` hides the navigation bar by default) and the two-character hint
    /// sits below the scope control. Anonymous: with a selected player the profile
    /// button opens their Statistics instead (issue #290).
    @MainActor
    func testSearchFocusKeepsTitleAndCloseInProfileSheet() {
        let app = launchFixtureApp()
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        profile.tap()
        let close = app.buttons["fst.profile.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["fst.profile.selected"].exists)
        let hint = app.staticTexts["fst.profile.hint"]
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(hint.frame.minY, app.segmentedControls["fst.profile.scope"].frame.maxY)
        let search = app.searchFields.matching(
            NSPredicate(format: "placeholderValue == %@", "Search players or bands")
        ).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        let title = app.navigationBars["Profiles"].staticTexts["Profiles"]
        XCTAssertTrue(title.exists)
        XCTAssertLessThan(title.frame.maxY, search.frame.midY)
        XCTAssertTrue(close.isHittable, "Native Close is not reachable before search")
        SongsUITestSupport.record(app, name: "profile-picker-idle")
        search.tap()
        search.typeText("F")
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        XCTAssertTrue(close.isHittable, "Close hid behind the focused search field")
        XCTAssertTrue(app.navigationBars["Profiles"].exists, "Sheet title hid while searching")
        SongsUITestSupport.record(app, name: "profile-picker-focused")
        // Close is the sheet's only X: the focused field adds no Cancel beside itself.
        let beside = app.buttons.allElementsBoundByIndex.filter {
            $0.frame.minX >= search.frame.maxX - 1 && abs($0.frame.midY - search.frame.midY) < 22
                && !$0.frame.isEmpty && !["fst.profile.close", "fst.profile.clear"].contains($0.identifier)
        }
        XCTAssertTrue(beside.isEmpty, "A redundant button sits beside the field: \(beside.map(\.label))")
        if (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo") {
            let scope = app.segmentedControls["fst.profile.scope"].frame
            XCTAssertGreaterThan(search.frame.minY, scope.maxY, "The Duo field is not under the scope bar")
            XCTAssertLessThan(hint.frame.maxY, search.frame.minY, "The hint is not above the bottom field")
            let keyboard = app.keyboards.firstMatch
            if keyboard.waitForExistence(timeout: 3) {
                XCTAssertLessThanOrEqual(search.frame.maxY, keyboard.frame.minY)
            }
        }
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// The Profiles sheet keeps one bottom field in the scope bar's column, inside the sheet and
    /// clear of the fold and keyboard, while the physical hinge moves under the open sheet.
    @MainActor
    func testProfileSearchFieldStaysAtSheetBottomAcrossPhysicalDuoPoses() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = .pi
        let app = launchFixtureApp()
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        profile.tap()
        let fields = app.descendants(matching: .any).matching(identifier: "fst.profile.search")
        let scope = app.segmentedControls["fst.profile.scope"]
        let window = app.windows.firstMatch
        XCTAssertTrue(scope.waitForExistence(timeout: 10))
        for (pose, angle) in [("flat", CGFloat.pi), ("book", CGFloat.pi / 2), ("flat-again", CGFloat.pi)] {
            hinge.angle = angle
            let settled = FeedbackJourney.waitUntil(timeout: 12) {
                guard abs(hinge.angle - angle) < 0.05, fields.count == 1 else { return false }
                let field = fields.firstMatch.frame
                let bar = scope.frame
                let fold = window.frame.midX
                let clearsFold = pose != "book" || bar.maxX <= fold || bar.minX >= fold
                return abs(field.minX - bar.minX) < 2 && abs(field.maxX - bar.maxX) < 2
                    && field.minY > window.frame.midY && field.maxY <= window.frame.maxY - 16 && clearsFold
            }
            SongsUITestSupport.record(app, name: "profile-duo-\(pose)")
            XCTAssertTrue(settled, "\(pose): field \(fields.firstMatch.frame), scope \(scope.frame), window \(window.frame)")
        }
        fields.firstMatch.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 5) { fields.firstMatch.frame.maxY <= keyboard.frame.minY })
        SongsUITestSupport.record(app, name: "profile-duo-flat-keyboard")
    }
    #endif
}
