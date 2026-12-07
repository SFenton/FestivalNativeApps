import UIKit
import XCTest

/// Issue #23: every modal is built on the shared `FestivalModal`, so each one dismisses with
/// the system Close (`Button(role: .close)`, the ✕ glyph on iOS 26) in its own navigation
/// bar, labelled "Close" for VoiceOver — never a hand-drawn ✕, a text "Done" or a bottom
/// Close. Each test opens a group of modals and closes every one through that button.
///
/// Needs `tools/mock_service.py --port 18823` (a dedicated port, so another lane's fixture
/// service on 8765 is never assumed).
final class ModalCloseJourneyTests: XCTestCase {
    /// Loopback fixture origin for this class.
    private static let fixtureOrigin = ProcessInfo.processInfo.environment["FST_FIXTURE_URL"]
        ?? "http://127.0.0.1:18823"

    /// The fixture app, first-run guides off unless a test asks for them.
    ///
    /// - Parameter extra: Additional launch environment.
    /// - Returns: An unlaunched app.
    @MainActor
    private func fixtureApp(_ extra: [String: String] = [:]) -> XCUIApplication {
        var environment = [
            "FST_API_BASE_URL": Self.fixtureOrigin,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_FIRST_RUN": "off",
        ]
        environment.merge(extra) { _, new in new }
        return FestivalApp.makeApp(environment)
    }

    /// Assert the modal's Close is the navigation-bar system Close, then close with it.
    ///
    /// - Parameters:
    ///   - identifier: The Close button's accessibility identifier.
    ///   - app: The running application.
    ///   - shot: Optional screenshot name recorded before closing.
    @MainActor
    private func closeWithSystemClose(
        _ identifier: String, in app: XCUIApplication, shot: String? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let close = app.navigationBars.buttons[identifier]
        XCTAssertTrue(
            close.waitForExistence(timeout: 15),
            "\(identifier) is not a navigation-bar button", file: file, line: line
        )
        XCTAssertEqual(close.label, "Close", file: file, line: line)
        XCTAssertTrue(close.isHittable, "\(identifier) is not hittable", file: file, line: line)
        if let shot { SongsUITestSupport.record(app, name: shot) }
        close.tap()
        XCTAssertTrue(
            app.buttons[identifier].waitForNonExistence(timeout: 10),
            "\(identifier) did not dismiss its modal", file: file, line: line
        )
    }

    /// Tap a control once it exists.
    @MainActor
    private func tap(_ identifier: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let element = app.buttons[identifier]
        XCTAssertTrue(element.waitForExistence(timeout: 15), "missing \(identifier)", file: file, line: line)
        element.tap()
    }

    /// Replace the text in the Find Rival search field while it owns keyboard focus.
    @MainActor
    private func replaceFindRivalSearch(_ old: String, with new: String, in app: XCUIApplication) {
        let field = app.textFields["fst.rivals.findRival.search"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if !field.hasFocus { field.tap() }
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + new)
    }

    /// The element representing one of the Find Rival result states.
    @MainActor
    private func findRivalState(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Songs: Sort, Profiles, and Song Detail's Paths.
    @MainActor
    func testSongsModalsCloseWithSystemClose() throws {
        continueAfterFailure = false
        let app = fixtureApp(["FST_DEBUG_TAB": "songs"])
        app.launch()
        tap("fst.songs.sort", in: app)
        closeWithSystemClose("fst.songs.sort.done", in: app)
        tap("fst.shell.profile", in: app)
        closeWithSystemClose("fst.profile.close", in: app, shot: "modal-close-profiles")
        tap("fst.songs.row.fixture-pulse", in: app)
        tap("fst.song-detail.paths", in: app)
        PathsUITestSupport.dismissKaraokeNotice(in: app)
        XCTAssertTrue(app.navigationBars.buttons["fst.paths.zoom-in"].waitForExistence(timeout: 15))
        closeWithSystemClose("fst.paths.close", in: app, shot: "modal-close-paths")
    }

    /// Settings: What's New (a full-screen cover on iPhone) and a first-run guide replay.
    @MainActor
    func testSettingsModalsCloseWithSystemClose() throws {
        continueAfterFailure = false
        let app = fixtureApp(["FST_DEBUG_TAB": "settings"])
        app.launch()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 20))
        let whatsNew = app.buttons["fst.settings.whats-new"]
        ShellUITestSupport.openSettingsTopic("version", showing: whatsNew, in: app)
        SongsUITestSupport.reveal(whatsNew, in: app, scrollingUp: true)
        whatsNew.tap()
        closeWithSystemClose("fst.whats-new.close", in: app, shot: "modal-close-whats-new")
        let replay = app.buttons["fst.settings.first-run.songs"]
        ShellUITestSupport.openSettingsTopic("firstRun", showing: replay, in: app)
        SongsUITestSupport.reveal(replay, in: app, scrollingUp: true)
        replay.tap()
        closeWithSystemClose("fst.first-run.close", in: app, shot: "modal-close-first-run")
    }

    /// The Suggestions filter, which used a text "Done" before issue #23.
    @MainActor
    func testSuggestionsFilterClosesWithSystemClose() throws {
        continueAfterFailure = false
        let app = fixtureApp([
            "FST_DEBUG_TAB": "suggestions",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
        ])
        app.launch()
        tap("fst.suggestions.filter-button", in: app)
        XCTAssertTrue(app.navigationBars["Filter Suggestions"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Done"].exists, "Filter Suggestions still has a text Done")
        closeWithSystemClose("fst.suggestions.filter.done", in: app, shot: "modal-close-suggestions-filter")
    }

    /// The system sheet Close responds near every edge of a 44 pt hit region.
    @MainActor
    func testSuggestionsFilterSystemCloseHitRegion() throws {
        continueAfterFailure = false
        let app = fixtureApp([
            "FST_DEBUG_TAB": "suggestions",
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
        ])
        app.launch()
        defer { app.terminate() }
        let open = app.buttons["fst.suggestions.filter-button"]
        let close = app.buttons["fst.suggestions.filter.done"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        for offset in [
            CGVector(dx: -21.5, dy: 0), CGVector(dx: 21.5, dy: 0),
            CGVector(dx: 0, dy: -21.5), CGVector(dx: 0, dy: 21.5),
        ] {
            open.tap()
            XCTAssertTrue(close.waitForExistence(timeout: 10) && close.isHittable)
            XCTAssertEqual(close.label, "Close")
            let frame = close.frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX + offset.dx, dy: frame.midY + offset.dy)).tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 10),
                          "Close ignored offset \(offset) from \(frame)")
        }
    }

    /// Find Rival uses the system Close, which UIKit can move to the Duo window rail.
    @MainActor
    func testFindRivalClosesWithSystemClose() throws {
        continueAfterFailure = false
        let app = fixtureApp([
            "FST_DEBUG_ROUTE": "rivals",
            "FST_DEBUG_PROFILE": "fixture-riv:Fixture Riv",
        ])
        app.launch()
        tap("fst.rivals.findRival", in: app)
        let identifier = "fst.rivals.findRival.close"
        let search = app.textFields["fst.rivals.findRival.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        let close = app.buttons[identifier]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        if !app.navigationBars.buttons[identifier].exists {
            let window = app.windows.firstMatch.frame
            XCTAssertGreaterThan(close.frame.midX, window.maxX - 80, "UIKit moved Close to the rail")
        }
        XCTAssertEqual(close.label, "Close")
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 10))
        XCTAssertFalse(close.exists)
    }

    /// Query cancellation, failure/retry, empty and result states remain explicit, and a
    /// selected result pushes into the sheet's own navigation stack.
    @MainActor
    func testFindRivalSearchStatesAndSelectionStayInSheet() throws {
        continueAfterFailure = false
        let app = fixtureApp([
            "FST_DEBUG_ROUTE": "rivals",
            "FST_DEBUG_PROFILE": "fixture-riv:Fixture Riv",
        ])
        app.launch()
        tap("fst.rivals.findRival", in: app)

        let bar = app.navigationBars["Find Rival"]
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Find a Rival"].exists, "the task heading is duplicated")
        let field = app.textFields["fst.rivals.findRival.search"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.label, "Find Rival")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "the field takes focus")
        XCTAssertTrue(findRivalState("fst.rivals.findRival.hint", in: app).exists)

        field.typeText("slowpoke")
        let loading = findRivalState("fst.rivals.findRival.loading", in: app)
        XCTAssertTrue(loading.waitForExistence(timeout: 5), "the held search exposes a loading state")

        replaceFindRivalSearch("slowpoke", with: "busy", in: app)
        let failure = findRivalState("fst.rivals.findRival.error", in: app)
        XCTAssertTrue(failure.waitForExistence(timeout: 15), "cancelled search is replaced by the new failure")
        let retry = app.buttons["fst.service-status.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        retry.tap()
        XCTAssertTrue(failure.waitForExistence(timeout: 15),
                      "Retry completes another request and returns the fixture's failure")

        replaceFindRivalSearch("busy", with: "zzz-nobody", in: app)
        let empty = findRivalState("fst.rivals.findRival.empty", in: app)
        XCTAssertTrue(empty.waitForExistence(timeout: 15))
        XCTAssertFalse(retry.exists, "an empty result is not a retryable failure")

        replaceFindRivalSearch("zzz-nobody", with: "Fixture", in: app)
        let result = app.buttons["fst.rivals.findRival.result.fixture-player-1"]
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["fst.rivals.findRival.result.fixture-player-2"].exists)
        XCTAssertEqual(result.label, "View rivalry with Fixture Player 1")
        result.tap()
        XCTAssertTrue(app.buttons["fst.rival-detail.view-profile"].waitForExistence(timeout: 15))
        XCTAssertFalse(field.isHittable, "a pushed result covers the search field")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "opening a result ends keyboard editing")
        XCTAssertFalse(app.buttons["fst.rivals.findRival.close"].isHittable,
                       "the pushed destination must not show the root sheet's Close")
    }

    /// On the folded Duo cover, the native search, cardless states and grouped result rows
    /// stay above the keyboard at AX5, with complete labels and 44 pt targets.
    @MainActor
    func testFindRivalFoldedDuoAX5FitsKeyboardAndAudits() throws {
        #if compiler(>=6.4.4) && targetEnvironment(simulator)
        let test = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            test["FST_DUO_SPLIT_TEST"] == "1" && (test["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated Duo simulator"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let orientation = device.orientation
        let angle = hinge.angle
        defer {
            device.orientation = orientation
            hinge.angle = angle
        }
        device.orientation = .portrait
        hinge.angle = 0
        continueAfterFailure = false
        let app = fixtureApp([
            "FST_DEBUG_ROUTE": "rivals",
            "FST_DEBUG_PROFILE": "fixture-riv:Fixture Riv",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            abs(hinge.angle) < 0.05 && window.frame.size == CGSize(width: 466, height: 678)
        }, "Expected the real Duo cover display, not a synthetic size class")
        tap("fst.rivals.findRival", in: app)

        let field = app.textFields["fst.rivals.findRival.search"]
        let form = app.collectionViews["fst.rivals.findRival.form"]
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) {
            keyboard.exists && form.frame.maxY <= keyboard.frame.minY + 1
        }, "The scroll viewport ends above the keyboard")
        XCTAssertGreaterThanOrEqual(field.frame.height, 44)

        func revealBottom(of element: XCUIElement) {
            if element.frame.maxY > form.frame.maxY + 1 { form.swipeUp() }
            XCTAssertTrue(keyboard.exists, "Scrolling the form must keep the keyboard open")
            XCTAssertLessThanOrEqual(element.frame.maxY, form.frame.maxY + 1, element.identifier)
        }

        field.typeText("busy")
        let failure = findRivalState("fst.rivals.findRival.error", in: app)
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        let retry = app.buttons["fst.service-status.retry"]
        revealBottom(of: retry)
        XCTAssertTrue(retry.isHittable)
        XCTAssertGreaterThanOrEqual(retry.frame.width, 44)
        XCTAssertGreaterThanOrEqual(retry.frame.height, 44)
        if !field.isHittable { form.swipeDown() }

        replaceFindRivalSearch("busy", with: "zzz-nobody", in: app)
        let empty = findRivalState("fst.rivals.findRival.empty", in: app)
        XCTAssertTrue(empty.waitForExistence(timeout: 15))
        XCTAssertTrue(empty.label.contains("Check the spelling or try another player name."))
        revealBottom(of: empty)
        if !field.isHittable { form.swipeDown() }

        replaceFindRivalSearch("zzz-nobody", with: "Fixture", in: app)
        let first = app.buttons["fst.rivals.findRival.result.fixture-player-1"]
        let second = app.buttons["fst.rivals.findRival.result.fixture-player-2"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertTrue(first.isHittable)
        XCTAssertTrue(first.label.hasSuffix("Fixture Player 1"))
        XCTAssertTrue(second.label.hasSuffix("Fixture Player 2"))
        XCTAssertGreaterThanOrEqual(first.frame.height, 44)
        XCTAssertGreaterThanOrEqual(second.frame.height, 44)
        XCTAssertLessThan(first.frame.minY, second.frame.minY, "rows keep their result order")
        revealBottom(of: second)
        XCTAssertTrue(second.isHittable)
        XCTAssertGreaterThanOrEqual(second.frame.minY, form.frame.minY - 1)
        let visibleName = RecognizedText.lines(in: second.screenshot()).map(\.text).joined(separator: " ")
        XCTAssertTrue(visibleName.contains("Fixture Player 2"), "The complete result name must paint: \(visibleName)")
        let searchKey = keyboard.buttons["Search"]
        XCTAssertTrue(searchKey.exists)
        searchKey.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 10))
        try app.performAccessibilityAudit(
            for: XCUIAccessibilityAuditType.all.subtracting(.contrast)
        )
        #else
        throw XCTSkip("Run on a simulator with XCTest hinge support")
        #endif
    }

    /// Notifications (the bell shows only with a selected profile). `fixture-riv` has an
    /// empty feed, so closing it records no seen-state `NotificationsJourneyTests` relies on.
    @MainActor
    func testNotificationsClosesWithSystemClose() throws {
        continueAfterFailure = false
        let app = fixtureApp([
            "FST_DEBUG_TAB": "songs",
            "FST_DEBUG_PROFILE": "fixture-riv:Fixture Riv",
        ])
        app.launch()
        ShellUITestSupport.openNotifications(in: app)
        closeWithSystemClose("fst.notifications.close", in: app)
    }
}
