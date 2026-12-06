import UIKit
import XCTest

/// Checks the instrument title on the physical folded Duo simulator.
final class DuoSplitPaneTitleJourneyTests: XCTestCase {
    /// Bass Rankings has one named heading centred over the board, including at AX5.
    @MainActor
    func testFoldedBassTitleIsCentredAndAccessible() throws {
        try XCTSkipUnless(
            (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Requires the physical Duo simulator in its folded pose"
        )
        continueAfterFailure = false
        let origin = ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
        for size in [UIContentSizeCategory.large.rawValue,
                     UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue] {
            let app = FestivalApp.makeApp([
                "FST_API_BASE_URL": origin,
                "FST_UI_TEST_CLEAR_PROFILE": "1",
                "FST_DEBUG_TAB": "leaderboards",
            ])
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size,
                                    "-fst.settings.showBass", "YES"]
            app.launch()
            defer { app.terminate() }
            let viewAll = app.buttons["fst.leaderboards.card.Solo_Bass.view-all"]
            XCTAssertTrue(viewAll.waitForExistence(timeout: FestivalApp.budget(20)))
            for _ in 0..<8 where !viewAll.isHittable { app.swipeUp() }
            XCTAssertTrue(viewAll.isHittable, "Bass View All must be reachable")
            viewAll.tap()

            let titles = app.staticTexts.matching(identifier: "fst.full-rankings.pane-title")
            let title = titles.firstMatch
            let row = app.buttons["fst.rankings.row.fixture-player-1"]
            XCTAssertTrue(title.waitForExistence(timeout: FestivalApp.budget(15)))
            XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(20)))
            XCTAssertEqual(titles.count, 1, "The navigation title must not be duplicated")
            XCTAssertEqual(title.label, "Bass Rankings", "The decorative instrument is not spoken")
            let snapshot = try title.snapshot()
            let object = snapshot as AnyObject
            XCTAssertTrue(object.responds(to: NSSelectorFromString("traits")), "Heading traits are unavailable")
            let traits = try XCTUnwrap(object.value(forKey: "traits") as? NSNumber)
            XCTAssertNotEqual(traits.uint64Value & UIAccessibilityTraits.header.rawValue, 0)
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "duo-folded-bass-title-\(size)"
            attachment.lifetime = .keepAlways
            add(attachment)
            let icon = title.images["instrument_bass"]
            let text = title.staticTexts["Bass Rankings"]
            XCTAssertTrue(icon.exists && text.exists, "The visible instrument title is missing")
            let painted = icon.frame.union(text.frame)
            XCTAssertEqual(painted.midX, row.frame.midX, accuracy: 2,
                           "The painted title must centre on the visible board span: \(painted)")
        }
    }
}
