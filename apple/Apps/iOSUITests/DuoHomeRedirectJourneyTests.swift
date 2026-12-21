import UIKit
import XCTest

#if compiler(>=6.4.4) && targetEnvironment(simulator)
/// Real unfolded Duo launch and relaunch journeys using an isolated fixture.
final class DuoHomeRedirectJourneyTests: XCTestCase {
    /// Cold anonymous launch opens the Songs root on the inner landscape display.
    @MainActor
    func testDuoUnfoldedColdLaunchRedirectsToSongs() throws {
        try withDuo(orientation: .portrait, player: false) { app, _ in
            try self.assertSongsRoot(app)
            self.record(app, name: "duo-home-redirect-951x669")
        }
    }

    /// Backgrounding and terminating after selecting Leaderboards does not restore that tab.
    @MainActor
    func testDuoUnfoldedRelaunchDoesNotRestoreTab() throws {
        try withDuo(orientation: .portrait, player: false) { app, environment in
            try self.assertSongsRoot(app)
            let leaderboards = try XCTUnwrap(
                ShellUITestSupport.tabButtons("Leaderboards", in: app).first(where: \.isHittable),
                "Leaderboards is not reachable"
            )
            leaderboards.tap()
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                leaderboards.isSelected && app.navigationBars["Leaderboards"].exists
                    && !app.descendants(matching: .any)["fst.songs.list"].exists
            }, "Leaderboards was not selected before relaunch")
            XCTContext.runActivity(named: "Leaderboards selected before background and relaunch") { _ in }
            XCUIDevice.shared.press(.home)
            guard FeedbackJourney.waitUntil(timeout: 10, {
                let state = app.state
                return state == .runningBackground || state == .runningBackgroundSuspended
            }) else {
                XCTFail("App did not enter background; state: \(app.state)")
                return
            }
            let backgroundState = app.state
            XCTAssertNotEqual(backgroundState, .runningForeground)
            XCTAssertNotEqual(backgroundState, .notRunning)
            guard backgroundState == .runningBackground || backgroundState == .runningBackgroundSuspended else {
                XCTFail("App left background before termination; state: \(backgroundState)")
                return
            }
            app.terminate()

            var relaunchEnvironment = environment
            relaunchEnvironment.removeValue(forKey: "FST_UI_TEST_CLEAR_PROFILE")
            relaunchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_SONG_CARDS")
            let relaunched = FestivalApp.makeApp(relaunchEnvironment, resetPagePreferences: false)
            relaunched.launch()
            defer { relaunched.terminate() }
            self.assertWindow(relaunched, width: 951, height: 669)
            try self.assertSongsRoot(relaunched)
        }
    }

    /// Cold anonymous launch opens Songs on the inner portrait display.
    @MainActor
    func testDuoUnfoldedOtherOrientationColdLaunchRedirectsToSongs() throws {
        try withDuo(orientation: .landscapeLeft, player: false) { app, _ in
            try self.assertSongsRoot(app)
            self.record(app, name: "duo-home-redirect-669x951")
        }
    }

    /// Cold launch with a fixture player still opens the Songs root.
    @MainActor
    func testDuoUnfoldedColdLaunchWithPlayerRedirectsToSongs() throws {
        try withDuo(orientation: .portrait, player: true) { app, _ in
            try self.assertSongsRoot(app)
            self.record(app, name: "duo-home-redirect-player-951x669")
        }
    }

    /// Launch with the real hinge and a validated, explicitly supplied loopback fixture.
    @MainActor
    private func withDuo(
        orientation: UIDeviceOrientation, player: Bool,
        body: (XCUIApplication, [String: String]) throws -> Void
    ) throws {
        continueAfterFailure = false
        let process = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            process["FST_DUO_SPLIT_TEST"] == "1"
                && (process["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Requires an opted-in dedicated iPhone Duo"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Requires the iOS 27.3 hinge runtime") }
        let origin = try XCTUnwrap(process["FST_FIXTURE_URL"], "Explicit fixture origin required")
        let url = try XCTUnwrap(URLComponents(string: origin), "Invalid fixture origin")
        let validOrigin = url.scheme == "http" && url.host == "127.0.0.1"
                && (url.port ?? 0) > 0 && (url.port ?? 0) <= 65535
                && url.user == nil && url.password == nil && url.path.isEmpty
                && url.query == nil && url.fragment == nil
        _ = try XCTUnwrap(
            validOrigin ? origin : nil,
            "Fixture must be a numeric loopback HTTP origin with an explicit port"
        )
        _ = try XCTUnwrap(FeedbackJourney.fixtureReachable(origin: origin) ? origin : nil,
                          "Fixture is not reachable")
        var environment = [
            "FST_API_BASE_URL": origin,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
        ]
        if player {
            environment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        } else {
            environment["FST_DEBUG_ANONYMOUS"] = "1"
        }

        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge, "Duo hinge unavailable")
        let savedOrientation = device.orientation
        let savedAngle = hinge.angle
        let app = FestivalApp.makeApp(environment)
        defer {
            app.terminate()
            device.orientation = savedOrientation
            hinge.angle = savedAngle
        }
        device.orientation = orientation
        hinge.angle = .pi
        app.launch()
        let width: CGFloat = orientation == .portrait ? 951 : 669
        let height: CGFloat = orientation == .portrait ? 669 : 951
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            abs(app.windows.firstMatch.frame.width - width) <= 1
                && abs(app.windows.firstMatch.frame.height - height) <= 1
                && abs(hinge.angle - .pi) < 0.05
        }, "Expected unfolded \(width) × \(height), got \(app.windows.firstMatch.frame), angle \(hinge.angle)")
        try body(app, environment)
    }

    /// Assert the expected window remains present after a relaunch.
    @MainActor
    private func assertWindow(_ app: XCUIApplication, width: CGFloat, height: CGFloat) {
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            abs(app.windows.firstMatch.frame.width - width) <= 1
                && abs(app.windows.firstMatch.frame.height - height) <= 1
        }, "Unexpected relaunch window \(app.windows.firstMatch.frame)")
    }

    /// Assert the selected Songs root has neither Back nor Home/redirect elements.
    @MainActor
    private func assertSongsRoot(
        _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertTrue(app.descendants(matching: .any)["fst.songs.list"].waitForExistence(timeout: 15),
                      file: file, line: line)
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 15),
                      file: file, line: line)
        let titles = app.navigationBars.matching(identifier: "Songs").allElementsBoundByIndex
            .filter(\.isHittable)
        XCTAssertEqual(titles.count, 1, "Expected one hittable Songs title", file: file, line: line)
        XCTAssertTrue(ShellUITestSupport.tabButtons("Songs", in: app).contains {
            $0.isHittable && $0.isSelected
        }, "Songs tab is not selected", file: file, line: line)
        let back = ShellUITestSupport.backButton(in: app)
        XCTAssertFalse(back.exists && back.isHittable, file: file, line: line)
        let backs = app.buttons.matching(NSPredicate(format: "label == %@", "Back"))
            .allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertTrue(backs.isEmpty, "Unexpected Back buttons", file: file, line: line)
        XCTAssertFalse(app.buttons["fst.split.close"].exists, file: file, line: line)
        XCTAssertFalse(app.buttons["fst.split.list-back"].exists, file: file, line: line)
        let forbidden = app.descendants(matching: .any).matching(NSPredicate(
            format: "label ==[c] %@ OR identifier CONTAINS[c] %@ OR identifier CONTAINS[c] %@",
            "Home", "home", "redirect"
        )).allElementsBoundByIndex
        let details = forbidden.map { "id=\($0.identifier), label=\($0.label), type=\($0.elementType.rawValue)" }
        XCTAssertTrue(forbidden.isEmpty, "Unexpected Home/redirect elements: \(details)", file: file, line: line)
    }

    /// Attach the actual app screenshot to the test result.
    @MainActor
    private func record(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
