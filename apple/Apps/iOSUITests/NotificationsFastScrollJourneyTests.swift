import XCTest

/// Exercises the varied, 50-row notification fixture through real collection reuse.
final class NotificationsFastScrollJourneyTests: XCTestCase {
    private static let rowPrefix = "fst.notifications.row."

    @MainActor
    private func launch() -> XCUIApplication {
        let origin = ProcessInfo.processInfo.environment["FST_NOTIFICATIONS_FIXTURE_URL"]
            ?? "http://127.0.0.1:8765"
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": origin,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-notify-varied:Notify Varied",
        ])
        app.launch()
        return app
    }

    /// Fast flings leave every visible notification named, tall enough and separate.
    @MainActor
    func testFastFlingsKeepVisibleRowsIntact() throws {
        continueAfterFailure = false
        let app = launch()
        defer { app.terminate() }
        openSheet(app)
        let list = app.collectionViews["fst.notifications.list"]
        XCTAssertTrue(list.waitForExistence(timeout: FestivalApp.budget(15)))

        for step in 0..<12 {
            if step < 6 {
                list.swipeUp(velocity: .fast)
            } else {
                list.swipeDown(velocity: .fast)
            }
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "notifications-fast-fling-\(step)"
            attachment.lifetime = .keepAlways
            add(attachment)
            let viewport = list.frame.intersection(app.windows.firstMatch.frame)
            let rows = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@", Self.rowPrefix)
            ).allElementsBoundByIndex.filter { $0.frame.intersects(viewport) }
            XCTAssertFalse(rows.isEmpty, "No visible notification rows after fling \(step)")
            let frames = rows.map(\.frame)
            for (row, frame) in zip(rows, frames) {
                let title = row.label.components(separatedBy: ".").first?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                XCTAssertFalse(title.isEmpty, "\(row.identifier) has no title after fling \(step)")
                XCTAssertGreaterThanOrEqual(frame.height, 64 - 0.5, "\(row.identifier): \(frame)")
            }
            for first in frames.indices {
                for second in frames.indices where second > first {
                    let overlap = frames[first].intersection(frames[second])
                    XCTAssertFalse(overlap.width > 0.5 && overlap.height > 0.5,
                                   "Overlapping rows after fling \(step): \(frames[first]) and \(frames[second])")
                }
            }
        }
    }

    /// Repeated dismissals and an unscrolled reopen do not restore a seen badge.
    @MainActor
    func testBadgeStaysClearAfterRepeatedReopen() {
        continueAfterFailure = false
        let app = launch()
        defer { app.terminate() }
        let bell = app.buttons["fst.shell.notifications"]
        for cycle in 0..<6 {
            openSheet(app)
            app.buttons["fst.notifications.close"].tap()
            XCTAssertTrue(bell.waitForExistence(timeout: FestivalApp.budget(10)))
            assertClear(bell, phase: "cycle \(cycle)")
        }
        openSheet(app)
        app.buttons["fst.notifications.close"].tap()
        XCTAssertTrue(bell.waitForExistence(timeout: FestivalApp.budget(10)))
        assertClear(bell, phase: "unscrolled reopen")
    }

    @MainActor
    private func openSheet(_ app: XCUIApplication) {
        ShellUITestSupport.tapToolbarItem(
            "fst.shell.notifications", overflowLabels: ["Notifications"], in: app
        )
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", Self.rowPrefix))
                .firstMatch.waitForExistence(timeout: FestivalApp.budget(20)),
            "The varied notification feed did not load"
        )
    }

    @MainActor
    private func assertClear(_ bell: XCUIElement, phase: String) {
        XCTAssertEqual(bell.label, "Notifications", "\(phase): stale unread label")
        let value = bell.value as? String ?? ""
        XCTAssertTrue(value.isEmpty || value == "0", "\(phase): stale badge value \(value)")
    }
}
