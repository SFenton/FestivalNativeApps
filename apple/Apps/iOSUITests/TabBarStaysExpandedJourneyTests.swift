import XCTest

/// A horizontal system tab bar retains every destination and its full frame while pages scroll.
final class TabBarStaysExpandedJourneyTests: XCTestCase {
    @MainActor
    func testSongsScrollKeepsTheHorizontalTabBarExpanded() throws {
        guard #available(iOS 26.0, *) else {
            throw XCTSkip("tabBarMinimizeBehavior is available on iOS 26+.")
        }
        let origin = ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"]
            ?? "http://127.0.0.1:8765"
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": origin,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
        ])
        app.launch()
        defer { app.terminate() }

        let list = app.collectionViews["fst.songs.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        let bar = app.tabBars.firstMatch
        guard bar.waitForExistence(timeout: 10), bar.frame.width > bar.frame.height * 2 else {
            throw XCTSkip("This journey needs a horizontal system tab bar.")
        }
        let labels = ["Songs", "Suggestions", "Compete", "Settings", "Search"]
        let startingBarFrame = bar.frame
        let startingFrames = Dictionary(uniqueKeysWithValues: labels.map {
            ($0, bar.buttons[$0].frame)
        })
        XCTAssertTrue(bar.buttons.allElementsBoundByIndex.allSatisfy {
            !$0.frame.isEmpty && $0.isHittable
        })

        for _ in 0..<3 { list.swipeUp() }

        for label in labels {
            let button = bar.buttons[label]
            XCTAssertTrue(button.exists, "\(label) left the expanded tab bar")
            XCTAssertTrue(button.isHittable, "\(label) is not hittable after scrolling")
            XCTAssertNotEqual(button.value as? String, "Collapsed")
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertEqual(button.frame, startingFrames[label] ?? .zero)
        }
        XCTAssertEqual(bar.frame, startingBarFrame)
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription]) {
            let identifier = $0.element?.identifier ?? ""
            return !labels.contains($0.element?.label ?? "") && identifier != "Search"
        }
    }
}
