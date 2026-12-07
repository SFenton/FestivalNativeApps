import XCTest

/// Full-audit coverage for the shared UIKit catalogue Sort sheet on iPad.
///
/// The tests use the loopback `tools/mock_service.py` fixtures selected by
/// `TEST_RUNNER_FST_FIXTURE_URL`; they never contact production.
final class SortAccessibilityJourneyTests: XCTestCase {
    override func setUpWithError() throws {
        let isPad = MainActor.assumeIsolated { UIDevice.current.userInterfaceIdiom == .pad }
        try XCTSkipUnless(isPad, "iPadOS Sort accessibility journey")
        continueAfterFailure = false
        MainActor.assumeIsolated { XCUIDevice.shared.orientation = .portrait }
    }

    /// The Item Shop Sort sheet exposes all of its painted copy and passes a full audit.
    @MainActor
    func testShopSortSheetPassesFullAccessibilityAudit() throws {
        let app = fixtureApp()
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 20))
        SongsUITestSupport.openItemShop(in: app)
        let sort = app.buttons["fst.shop.sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 10))
        sort.tap()
        SongsUITestSupport.revealSheetReset(
            "fst.shop.sort.reset", cancelId: "fst.shop.sort.done",
            sheetName: "Shop Sort", in: app
        ).tap()
        XCTAssertTrue(app.staticTexts["Ascending, A–Z, low to high"].waitForExistence(timeout: 5))
        XCTAssertEqual(
            app.buttons.matching(identifier: "fst.shop.sort.mode")
                .allElementsBoundByIndex.map(\.label),
            ["Title", "Artist", "Year", "Duration"]
        )
        try audit(app, name: "shop-sort")
    }

    /// Closing and reopening Songs Sort preserves Descending and passes a full audit.
    @MainActor
    func testSongsSortReopenDescendingPassesFullAccessibilityAudit() throws {
        let app = fixtureApp()
        app.launch()
        defer { app.terminate() }
        let sort = app.buttons["fst.songs.sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 20))
        sort.tap()
        SongsUITestSupport.revealSortReset(in: app).tap()
        app.buttons["fst.songs.sort.done"].tap()
        XCTAssertTrue(sort.waitForExistence(timeout: 10))

        sort.tap()
        let ascending = app.buttons["fst.songs.sort.direction.ascending"]
        let descending = app.buttons["fst.songs.sort.direction.descending"]
        XCTAssertTrue(descending.waitForExistence(timeout: 10))
        descending.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        app.buttons["fst.songs.sort.done"].tap()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
            (sort.value as? String) == "Title, descending"
                || sort.label == "Sort, Title, descending"
        })

        sort.tap()
        XCTAssertTrue(descending.waitForExistence(timeout: 10))
        XCTAssertTrue(descending.isSelected)
        XCTAssertFalse(ascending.isSelected)
        XCTAssertTrue(app.otherElements["fst.songs.sort.direction"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts["Descending, Z–A, high to low"].waitForExistence(timeout: 5)
        )
        XCTAssertGreaterThanOrEqual(descending.frame.width, 44)
        XCTAssertGreaterThanOrEqual(descending.frame.height, 44)
        try audit(app, name: "songs-sort-reopen-descending")
    }

    /// A fixture-backed app launch with no selected profile.
    @MainActor
    private func fixtureApp() -> XCUIApplication {
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = IPadShellJourneyTests.fixtureURL
        app.launchEnvironment["FST_UI_TEST_FULL_SCREEN_SHEETS"] = "1"
        return app
    }

    /// Dumps the audited tree and records every issue without suppressing its category.
    ///
    /// - Parameters:
    ///   - app: Foreground app with the Sort sheet open.
    ///   - name: Stable attachment prefix.
    @MainActor
    private func audit(_ app: XCUIApplication, name: String) throws {
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "\(name)-audit-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        try app.performAccessibilityAudit(for: .all) { issue in
            let auditType = issue.auditType == .elementDetection
                ? "elementDetection (\(issue.auditType))"
                : "\(issue.auditType)"
            let report = (
                "SORT_AUDIT state=\(name) auditType=\(auditType) "
                    + "compact=\(issue.compactDescription) "
                    + "detailed=\(issue.detailedDescription) "
                    + "element=\(issue.element?.debugDescription ?? "nil")"
            )
            print(report)
            let diagnostic = XCTAttachment(string: report + "\n\nHierarchy:\n" + app.debugDescription)
            diagnostic.name = "\(name)-audit-issue"
            diagnostic.lifetime = .keepAlways
            self.add(diagnostic)
            return false
        }
    }
}
