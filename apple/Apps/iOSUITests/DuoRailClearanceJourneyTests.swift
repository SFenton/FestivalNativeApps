#if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
import XCTest

/// Verifies that fold-then-Back and fresh folded launches keep Settings, Leaderboards
/// and Songs controls clear of the Duo's display-edge rail.
final class DuoRailClearanceJourneyTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testFoldedPagesStayInsideTheDisplayEdgeRail() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let original = hinge.angle
        defer { hinge.angle = original }

        let settings = launch(tab: "settings")
        try setHinge(.pi, in: settings, hinge: hinge)
        defer { settings.terminate() }
        let appSettings = settings.buttons["fst.settings.topic.appSettings"]
        XCTAssertTrue(appSettings.waitForExistence(timeout: 20))
        appSettings.tap()
        XCTAssertTrue(settings.switches["fst.settings.show-instrument-icons"].waitForExistence(timeout: 15))
        try setHinge(0, in: settings, hinge: hinge)
        ShellUITestSupport.backButton(in: settings).tap()
        XCTAssertTrue(appSettings.waitForExistence(timeout: 15))
        try assertPageClear(prefix: "fst.settings.", in: settings)

        try setHinge(.pi, in: settings, hinge: hinge)
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
            ShellUITestSupport.tabButtons("Leaderboards", in: settings).contains(where: \.isHittable)
        }, "Leaderboards did not enter the unfolded rail")
        let leaderboards = try XCTUnwrap(
            ShellUITestSupport.tabButtons("Leaderboards", in: settings).first(where: \.isHittable)
        )
        leaderboards.tap()
        let full = settings.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
        XCTAssertTrue(full.waitForExistence(timeout: 20))
        full.tap()
        XCTAssertTrue(settings.collectionViews["fst.full-rankings.rows"].waitForExistence(timeout: 20))
        try setHinge(0, in: settings, hinge: hinge)
        ShellUITestSupport.backButton(in: settings).tap()
        XCTAssertTrue(full.waitForExistence(timeout: 15))
        try assertPageClear(prefix: "fst.leaderboards.", in: settings)
        settings.terminate()

        for tab in [
            ("songs", "fst.songs.list"),
            ("leaderboards", "fst.leaderboards.card.Solo_Guitar.view-all"),
            ("settings", "fst.settings.topic.appSettings"),
        ] {
            hinge.angle = 0
            let app = launch(tab: tab.0)
            XCTAssertTrue(
                app.descendants(matching: .any).matching(identifier: tab.1).firstMatch
                    .waitForExistence(timeout: 20),
                "\(tab.0) did not load on the folded Duo"
            )
            try assertPageClear(prefix: "fst.\(tab.0).", in: app)
            app.terminate()
        }
    }

    @MainActor
    private func launch(tab: String) -> XCUIApplication {
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_TAB": tab,
        ])
        app.launch()
        return app
    }

    @MainActor
    private func setHinge(
        _ angle: CGFloat, in app: XCUIApplication, hinge: XCUIHinge
    ) throws {
        hinge.angle = angle
        let expectedWidth: CGFloat = angle < 0.05 ? 466 : 951
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            abs(hinge.angle - angle) < 0.05
                && abs(app.windows.firstMatch.frame.width - expectedWidth) < 1
        }, "The Duo did not settle at \(angle) radians")
    }

    @MainActor
    private func assertPageClear(prefix: String, in app: XCUIApplication) throws {
        let rail = ["Songs", "Leaderboards", "Settings"]
            .map { SongsUITestSupport.rootControl($0, app: app) }
            .filter { $0.exists && $0.frame.width > 0 }
        let railMinX = try XCTUnwrap(rail.map(\.frame.minX).min(), "The folded rail is missing")
        XCTAssertGreaterThan(railMinX, 390)

        var controls: [XCUIElement] = []
        for type in [XCUIElement.ElementType.button, .switch, .cell, .staticText] {
            controls += app.descendants(matching: type).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", prefix)
            ).allElementsBoundByIndex
        }
        let visible = controls.filter { !$0.frame.isEmpty && $0.isHittable }
        XCTAssertFalse(visible.isEmpty, "No \(prefix) page controls were reachable")
        for control in visible {
            XCTAssertLessThanOrEqual(
                control.frame.maxX, railMinX - 8,
                "\(prefix) \(control.elementType) \(control.identifier) reaches under the rail"
            )
        }
    }
}
#endif
