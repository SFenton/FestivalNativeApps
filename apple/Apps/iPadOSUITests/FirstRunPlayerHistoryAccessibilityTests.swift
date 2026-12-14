import XCTest

/// iPad Player History FRE: fixed sample rows and a locally interactive Sort specimen.
final class FirstRunPlayerHistoryAccessibilityTests: XCTestCase {
    @MainActor
    func testPlayerHistoryGuideReplaysLocalSortAtAX5() throws {
        continueAfterFailure = false
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_FIRST_RUN_FIXTURE_URL"]
                ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_FIRST_RUN_DATE": "2026-10-01",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_TAB": "settings",
            "FST_DEBUG_ROUTE": "settingsTopic:firstRun",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()

        let replay = app.buttons["fst.settings.first-run.playerhistory"]
        SongsUITestSupport.reveal(replay, in: app, scrollingUp: true)
        XCTAssertTrue(replay.isHittable)
        replay.tap()

        let scoreHistory = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Score History. "))
            .firstMatch
        XCTAssertTrue(scoreHistory.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertFalse(
            app.descendants(matching: .any)[
                "fst.first-run.demo.playerhistory-score-list.row.0"
            ].exists
        )

        app.buttons["fst.first-run.next"].tap()
        let narration = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Sort Scores. "))
            .firstMatch
        XCTAssertTrue(narration.waitForExistence(timeout: 5))
        let date = app.buttons[
            "fst.first-run.demo.playerhistory-sort.mode.date"
        ]
        let score = app.buttons[
            "fst.first-run.demo.playerhistory-sort.mode.score"
        ]
        let ascending = app.buttons[
            "fst.first-run.demo.playerhistory-sort.direction.ascending"
        ]
        let descending = app.buttons[
            "fst.first-run.demo.playerhistory-sort.direction.descending"
        ]
        XCTAssertTrue(score.waitForExistence(timeout: 5))
        XCTAssertTrue(score.isSelected)
        XCTAssertGreaterThanOrEqual(score.frame.width, 44)
        XCTAssertGreaterThanOrEqual(score.frame.height, 44)

        XCTAssertFalse(date.exists, "AX5 keeps the contiguous selected-only mode window")
        ascending.tap()
        XCTAssertTrue(ascending.isSelected)
        XCTAssertFalse(descending.isSelected)
        XCTAssertEqual(
            app.staticTexts[
                "fst.first-run.demo.playerhistory-sort.direction.copy"
            ].label,
            "Sort Direction, Ascending (oldest first, low–high)"
        )

        var issues: [String] = []
        let body = app.descendants(matching: .any)["fst.first-run.body"]
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        try SongsUITestSupport.performAuditRetryingTimeout(
            app,
            [.textClipped, .hitRegion, .sufficientElementDescription, .elementDetection, .contrast],
            name: "Player History Sort guide at AX5",
            reset: { issues = [] }
        ) { issue in
            // iPad's visible but modally covered Settings page produces element-less
            // "potentially inaccessible text" findings that cannot be scoped to this sheet.
            guard let element = issue.element else { return true }
            if !body.frame.intersects(element.frame) {
                return true
            }
            issues.append(
                "\(issue.compactDescription) #\(element.identifier) "
                    + "\(element.label) \(element.frame)"
            )
            return true
        }
        XCTAssertEqual(issues, [])
    }
}
