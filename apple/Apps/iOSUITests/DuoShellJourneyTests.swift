import UIKit
import XCTest

/// iPhone Duo shell journey (issue #337): folding and unfolding keeps the phone tabs,
/// the selected section and its pushed pages, and the Profile button opens Statistics.
///
/// The cross-phone journey uses the Debug `FST_DEBUG_DUO_WINDOW_REMOTE` switch:
/// each ``post(_:)`` sends a Darwin notification
/// that makes the app simulate that window (`DebugDuoWindow`: size, size classes, hinge,
/// vertical bar) *and* overrides its root view controllers' size classes, so the real
/// `UITabBarController` goes through the trait changes a fold or unfold pushes (the
/// 2026-10-04 tab-rebuild crash path). The opt-in physical journey uses XCTest's
/// hinge on a real Duo simulator. Both run against a fixture service started from
/// this revision:
///
///     python3 tools/mock_service.py --port 18337
final class DuoShellJourneyTests: XCTestCase {
    /// Tabs every phone pose shows with a player selected (`FestivalTabPolicy.fittingSearchTab`).
    private let playerTabs = ["Songs", "Suggestions", "Compete", "Settings"]
    /// Sections the wide shells list that phone tabs leave to Compete, the drawer and Profile.
    private let wideOnlyTabs = ["Leaderboards", "Rivals", "Statistics"]

    /// Suggestions keeps navigation and accounts in the rail, and its filter at the bottom.
    @MainActor
    func testFoldedSuggestionsFilterUsesBottomRail() throws {
        try requireFoldedDuo()
        continueAfterFailure = false
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_DEBUG_TAB": "suggestions",
        ])
        app.launch()
        defer { app.terminate() }
        let drawer = app.buttons["fst.shell.drawer.open"]
        let bell = app.buttons["fst.shell.notifications"]
        let profile = app.buttons["fst.shell.profile"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 20) && drawer.isHittable)
        XCTAssertTrue(bell.waitForExistence(timeout: 10) && bell.isHittable)
        XCTAssertTrue(profile.waitForExistence(timeout: 10) && profile.isHittable)
        XCTAssertLessThan(drawer.frame.midY, bell.frame.midY)
        XCTAssertLessThan(bell.frame.midY, profile.frame.midY)
        XCTAssertFalse(app.buttons["BottomOverflowBarButtonItem"].exists)
        let filter = try assertBottomTools(["fst.suggestions.filter-button"], in: app)[0]
        XCTAssertEqual(filter.label, "Filter")
        filter.tap()
        let instrument = app.switches["fst.suggestions.filter.instrument.Solo_Guitar"]
        XCTAssertTrue(instrument.waitForExistence(timeout: 10))
        let original = try XCTUnwrap(instrument.value as? String)
        if original == "1" { instrument.tap() }
        let done = app.buttons["fst.suggestions.filter.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) { filter.isSelected },
                      "The active filter must be exposed as selected")
        let image = try XCTUnwrap(filter.screenshot().image.cgImage)
        let pixels = try XCTUnwrap(ButtonFillPixels(image: image, pointWidth: filter.frame.width))
        let plate = CGRect(origin: .zero, size: filter.frame.size).insetBy(dx: 8, dy: 8)
        let blue = try XCTUnwrap(pixels.fraction(in: plate, matching: ButtonFillPixels.accentBlue))
        XCTAssertGreaterThan(blue, 0.35, "The active Suggestions filter must have a blue plate")
        record(app, name: "duo-suggestions-active-bottom-rail")
        filter.tap()
        XCTAssertTrue(instrument.waitForExistence(timeout: 10))
        if instrument.value as? String != original { instrument.tap() }
        done.tap()
    }

    /// Shop's compact controls share the bottom rail, separately from the native Back.
    @MainActor
    func testFoldedShopToolsUseBottomRail() throws {
        try requireFoldedDuo()
        continueAfterFailure = false
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_DEBUG_TAB": "songs",
            "FST_DEBUG_ROUTE": "shop",
        ])
        app.launch()
        defer { app.terminate() }
        let controls = try assertBottomTools(["fst.shop.sort", "fst.shop.filter"], in: app)
        XCTAssertFalse(app.buttons["fst.shop.view-toggle"].exists, "Compact Shop has no view toggle")
        let back = ShellUITestSupport.backButton(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 10) && back.isHittable)
        XCTAssertFalse(app.buttons["fst.shell.drawer.open"].exists)
        XCTAssertEqual(controls[0].label, "Sort Item Shop")
        XCTAssertEqual(controls[1].label, "Filter Item Shop")
        let list = app.collectionViews["fst.shop.list"]
        let first = app.buttons["fst.shop.song.fixture-orbit"]
        let last = app.buttons["fst.shop.song.fixture-pulse"]
        XCTAssertTrue(first.waitForExistence(timeout: 10) && last.waitForExistence(timeout: 10))
        XCTAssertTrue(list.frame.contains(first.frame) && list.frame.contains(last.frame),
                      "This check needs both fixture offers to fit")
        let before = first.frame.minY
        list.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(first.frame.minY, before, accuracy: 1, "Fitting Shop changed its resting position")
        record(app, name: "duo-shop-bottom-rail")
        controls[0].tap()
        let close = app.buttons["fst.shop.sort.done"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
    }

    /// Require the real folded cover, not a Debug window simulation.
    @MainActor
    private func requireFoldedDuo() throws {
        try XCTSkipUnless(
            (ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Requires the actual iPhone Duo"
        )
    }

    /// Check bottom-tool placement, labels and hit frames against the native Search item.
    @MainActor
    private func assertBottomTools(_ identifiers: [String], in app: XCUIApplication) throws -> [XCUIElement] {
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        XCTAssertEqual(window.frame.width, 466, accuracy: 1, "Requires the folded portrait cover")
        let tools = app.descendants(matching: .any)["fst.page-tools"]
        XCTAssertTrue(tools.waitForExistence(timeout: 20))
        let search = try XCTUnwrap(ShellUITestSupport.tabButtons("Search", in: app).first(where: \.isHittable))
        let controls = identifiers.map { tools.buttons[$0] }
        for (id, control) in zip(identifiers, controls) {
            XCTAssertTrue(control.waitForExistence(timeout: 10) && control.isHittable, "\(id) not in bottom rail")
            XCTAssertGreaterThanOrEqual(control.frame.width, 43.5)
            XCTAssertGreaterThanOrEqual(control.frame.height, 43.5)
            XCTAssertEqual(control.frame.midY, search.frame.midY, accuracy: 4, "\(id) not aligned with Search")
            XCTAssertFalse(app.navigationBars.buttons[id].exists, "\(id) remains in navigation chrome")
        }
        for index in controls.indices.dropLast() {
            XCTAssertLessThanOrEqual(controls[index].frame.maxX, controls[index + 1].frame.minX + 1)
        }
        return controls
    }

    /// Fold → unfolded landscape → unfolded portrait → fold, with Compete selected and
    /// Rivals pushed on its stack, then Profile → Statistics, which opens under Songs and leaves
    /// Compete's stack alone (back-keeps-place R7).
    @MainActor
    func testFoldAndUnfoldKeepPhoneTabsSelectionAndStack() throws {
        continueAfterFailure = false
        let origin = ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:18337"
        let probe = expectation(description: "fixture probe")
        var reachable = false
        URLSession.shared.dataTask(with: URL(string: "\(origin)/api/features")!) { _, response, _ in
            reachable = (response as? HTTPURLResponse)?.statusCode == 200
            probe.fulfill()
        }.resume()
        wait(for: [probe], timeout: 5)
        try XCTSkipUnless(reachable, "Start the fixture service at \(origin) from this revision")
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": origin,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_DEBUG_TAB": "compete",
            "FST_DEBUG_DUO_WINDOW_REMOTE": "1",
            "FST_DEBUG_DUO_WINDOW": "folded",
        ])
        app.launch()
        waitForWindow("folded", in: app)
        XCTAssertTrue(app.navigationBars["Compete"].waitForExistence(timeout: 15))
        assertPhoneTabs(selected: "Compete", in: app, pose: "folded")

        // Rivals is pushed on Compete's stack from the drawer (not a phone tab).
        ShellUITestSupport.tapToolbarItem("fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app)
        let rivals = app.buttons["fst.shell.drawer.rivals"]
        XCTAssertTrue(rivals.waitForExistence(timeout: 10))
        rivals.tap()
        XCTAssertTrue(app.navigationBars["Rivals"].waitForExistence(timeout: 15))

        for pose in ["unfolded-landscape", "unfolded-portrait", "folded"] {
            post(pose)
            waitForWindow(pose, in: app)
            XCTAssertEqual(app.state, .runningForeground, "The app stopped after switching to \(pose)")
            assertPhoneTabs(selected: "Compete", in: app, pose: pose)
            XCTAssertTrue(app.navigationBars["Rivals"].waitForExistence(timeout: 10),
                          "Compete's pushed Rivals page was lost after switching to \(pose)")
            record(app, name: "duo-shell-rivals-\(pose)")
        }

        // The Profile button opens the player's own Statistics under Songs.
        post("unfolded-landscape")
        waitForWindow("unfolded-landscape", in: app)
        ShellUITestSupport.tapToolbarItem("fst.shell.profile", overflowLabels: ["Profile: Fixture Player 1", "Fixture Player 1", "FP"], in: app)
        XCTAssertTrue(SongsUITestSupport.playerPage(in: app).waitForExistence(timeout: 15),
                      "Profile did not open the selected player's Statistics")
        SongsUITestSupport.assertPlayerTitle("Fixture Player 1", in: app)
        assertPhoneTabs(selected: "Songs", in: app, pose: "unfolded-landscape")
        record(app, name: "duo-shell-statistics-unfolded-landscape")

        for pose in ["unfolded-portrait", "folded"] {
            post(pose)
            waitForWindow(pose, in: app)
            XCTAssertEqual(app.state, .runningForeground, "The app stopped after switching to \(pose)")
            assertPhoneTabs(selected: "Songs", in: app, pose: pose)
            XCTAssertTrue(SongsUITestSupport.playerPage(in: app).waitForExistence(timeout: 10),
                          "Statistics left Songs' stack after switching to \(pose)")
        }

        // Back reaches the Songs root, and Compete still has Rivals open.
        // The Duo puts Back in the system vertical bar, outside the navigation bar.
        let back = app.buttons["BackButton"]
        (back.waitForExistence(timeout: 5) && back.isHittable ? back : app.navigationBars.buttons.firstMatch).tap()
        XCTAssertTrue(SongsUITestSupport.playerPage(in: app).waitForNonExistence(timeout: 10))
        assertPhoneTabs(selected: "Songs", in: app, pose: "folded")
        try XCTUnwrap(ShellUITestSupport.tabButtons("Compete", in: app).first(where: \.isHittable)).tap()
        XCTAssertTrue(app.navigationBars["Rivals"].waitForExistence(timeout: 10))
    }

    #if FST_UIKIT_PORT
    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// The physical split has one Back after a folded View All opens and the hinge unfolds.
    @MainActor
    func testPhysicalFoldViewAllUnfoldHasOneBackAndNoStaleChrome() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let angle = hinge.angle
        let orientation = device.orientation
        defer {
            device.orientation = orientation
            hinge.angle = angle
        }
        device.orientation = .portrait
        hinge.angle = 0
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_DEBUG_ROUTE": "leaderboards",
        ])
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let viewAll = app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            abs(window.frame.width - 466) < 1 && abs(hinge.angle) < 0.05 && viewAll.isHittable
        })
        viewAll.tap()
        XCTAssertTrue(app.navigationBars["Lead Rankings"].waitForExistence(timeout: 15))
        hinge.angle = .pi
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            abs(window.frame.width - 951) < 1 && abs(hinge.angle - .pi) < 0.05
                && app.buttons["fst.split.close"].exists
        })
        let back = app.buttons["fst.split.close"]
        record(app, name: "duo-fold-view-all-unfold")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) { back.isHittable })
        XCTAssertEqual(back.label, "Back")
        XCTAssertFalse(app.buttons["fst.split.list-back"].exists)
        let visibleBacks = app.buttons.matching(NSPredicate(format: "label == %@", "Back"))
            .allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertEqual(visibleBacks.count, 1, "The split must expose exactly one Back")
        XCTAssertEqual(app.buttons.matching(identifier: "fst.shell.notifications").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "fst.shell.profile").count, 1)
        for id in ["fst.shell.notifications", "fst.shell.profile", "fst.quick-links.open"] {
            for control in app.buttons.matching(identifier: id).allElementsBoundByIndex where control.isHittable {
                XCTAssertGreaterThanOrEqual(control.frame.minX, window.frame.midX - 1,
                                            "\(id) remained in leading-pane chrome")
            }
        }
        back.tap()
        XCTAssertTrue(back.waitForNonExistence(timeout: 10))
        // Leaderboards opens as its own root, so closing the board leaves nothing to go back to.
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) { viewAll.isHittable })
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label == %@", "Back"))
                .allElementsBoundByIndex.contains(where: \.isHittable),
            "Closing the board left a stale Back"
        )
        record(app, name: "duo-board-closed")
    }

    /// Compare the native horizontal tab slots with no tools, with Song Detail's
    /// contextual tools, then after returning. A Debug window cannot prove this.
    @MainActor
    func testPhysicalDuoPortraitTabsKeepTheirSizeWithFloatingTools() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SONGS_HINGE_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the plain loopback fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let angle = hinge.angle
        let orientation = device.orientation
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_DEBUG_TAB": "songs",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
        ])
        app.launchArguments += ["-fst.songs.sortMode", "title", "-fst.songs.sortAscending", "YES"]
        defer {
            app.terminate()
            device.orientation = orientation
            hinge.angle = angle
        }
        device.orientation = .landscapeLeft
        hinge.angle = .pi
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            abs(window.frame.width - 669) < 1 && abs(window.frame.height - 951) < 1
                && abs(hinge.angle - .pi) < 0.05
        }, "Expected the physical inner portrait display, got \(window.frame) at \(hinge.angle)")
        let tools = app.descendants(matching: .any)["fst.page-tools"]
        let names = ["Songs", "Suggestions", "Compete", "Settings", "Search"]
        func tab(_ title: String) throws -> XCUIElement {
            try XCTUnwrap(ShellUITestSupport.tabButtons(title, in: app).first(where: \.isHittable), title)
        }
        func capture(_ phase: String) throws -> [CGRect] {
            let frames = try names.map { try tab($0).frame }
            let attachment = XCTAttachment(string: zip(names, frames).map { "\($0): \($1)" }.joined(separator: "\n"))
            attachment.name = "duo-portrait-tab-frames-\(phase)"
            attachment.lifetime = .keepAlways
            add(attachment)
            record(app, name: "duo-portrait-tabs-\(phase)")
            return frames
        }

        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(pulse.waitForExistence(timeout: 15) && pulse.isHittable)
        XCTAssertFalse(tools.exists)
        let baseline = try capture("no-tools")
        pulse.tap()
        let paths = tools.buttons["fst.song-detail.paths"]
        XCTAssertTrue(paths.waitForExistence(timeout: 15) && paths.isHittable)
        let active = try capture("song-tools")
        for (name, frame) in zip(names, active) {
            XCTAssertLessThanOrEqual(paths.frame.maxY, frame.minY + 1, "Paths overlaps \(name)")
        }
        let back = ShellUITestSupport.backButton(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5) && back.isHittable)
        back.tap()
        XCTAssertTrue(pulse.waitForExistence(timeout: 10) && pulse.isHittable)
        XCTAssertTrue(tools.waitForNonExistence(timeout: 5))
        let restored = try capture("tools-removed")
        for (index, name) in names.enumerated() {
            for (phase, frame) in [("song tools", active[index]), ("tools removed", restored[index])] {
                XCTAssertEqual(frame.minX, baseline[index].minX, accuracy: 1, "\(name) moved in \(phase)")
                XCTAssertEqual(frame.minY, baseline[index].minY, accuracy: 1, "\(name) moved in \(phase)")
                XCTAssertEqual(frame.width, baseline[index].width, accuracy: 1, "\(name) resized in \(phase)")
                XCTAssertEqual(frame.height, baseline[index].height, accuracy: 1, "\(name) resized in \(phase)")
            }
        }
    }
    #endif

    /// A physical Duo enables rotation through its reported hinge or vertical bar.
    /// A simulated Duo window must not unlock rotation on a portrait-only iPhone.
    @MainActor
    func testUIKitOrientationPolicyRecordsPhysicalHingeInsteadOfSimulatedPose() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Requires a phone simulator")
        continueAfterFailure = false
        let device = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.name
        let expected = device.contains("Duo") ? "Physical hinge" : "No physical hinge"
        let origin = ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": origin,
            "FST_DEBUG_ANONYMOUS": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_DUO_WINDOW_REMOTE": "1",
            "FST_DEBUG_DUO_WINDOW": "folded",
        ])
        app.launch()
        defer { app.terminate() }

        for pose in ["folded", "book", "unfolded-portrait"] {
            DuoWindowSwitch.post(pose)
            waitForWindow(pose, in: app)
            let readout = app.staticTexts["fst.shell.debug.duo-window"]
            let actual = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", expected), object: readout
            )
            XCTAssertEqual(XCTWaiter.wait(for: [actual], timeout: 5), .completed,
                           "\(pose): physical orientation policy did not match \(device)")
        }
    }
    #endif

    // MARK: - Helpers

    /// Ask the app to simulate a Duo window (`DebugDuoWindow`).
    ///
    /// - Parameter pose: `folded`, `unfolded-landscape` or `unfolded-portrait`.
    private func post(_ pose: String) {
        DuoWindowSwitch.post(pose)
    }

    /// Wait until the app reports the simulated window and its resolved layout.
    ///
    /// - Parameters:
    ///   - pose: Expected `DebugDuoWindow` raw value.
    ///   - app: The running app.
    @MainActor
    private func waitForWindow(_ pose: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let readout = app.staticTexts["fst.shell.debug.duo-window"]
        let expected = NSPredicate(format: "label BEGINSWITH %@", "\(pose) ")
        let reached = XCTNSPredicateExpectation(predicate: expected, object: readout)
        XCTAssertEqual(XCTWaiter().wait(for: [reached], timeout: 10), .completed,
                       "The app never simulated \(pose): \(readout.exists ? readout.label : "no readout")",
                       file: file, line: line)
        XCTAssertTrue(readout.label.contains("regularSet=false"),
                      "\(pose) resolved the wide section set: \(readout.label)", file: file, line: line)
        if pose != "folded" {
            XCTAssertTrue(readout.label.contains("width=regular"), readout.label, file: file, line: line)
        }
    }

    /// Require the phone tab set with `selected` chosen, and none of the wide-only sections.
    ///
    /// The Duo shows its tabs in a vertical bar that XCUITest does not report as a tab bar,
    /// so tabs are the on-screen buttons with a section's title outside navigation bars
    /// (where a back button may carry the previous page's title).
    ///
    /// - Parameters:
    ///   - selected: The tab that must stay selected.
    ///   - app: The running app.
    ///   - pose: The simulated window, for failure messages.
    @MainActor
    private func assertPhoneTabs(
        selected: String, in app: XCUIApplication, pose: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(10)
        while playerTabs.contains(where: { ShellUITestSupport.tabButtons($0, in: app).isEmpty }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        for tab in playerTabs {
            XCTAssertFalse(ShellUITestSupport.tabButtons(tab, in: app).isEmpty, "\(pose) is missing the \(tab) tab", file: file, line: line)
        }
        for tab in wideOnlyTabs {
            XCTAssertTrue(ShellUITestSupport.tabButtons(tab, in: app).isEmpty, "\(pose) shows a \(tab) tab", file: file, line: line)
        }
        XCTAssertTrue(ShellUITestSupport.tabButtons(selected, in: app).contains(where: \.isSelected),
                      "\(pose) moved the selection off \(selected)", file: file, line: line)
    }

    /// Attach a screenshot to the test report.
    @MainActor
    private func record(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
