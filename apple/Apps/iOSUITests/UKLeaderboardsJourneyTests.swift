import UIKit
import XCTest

// MARK: - Leaderboards accessibility

/// Identifiers, labels, traits, 44 pt targets, AX5 growth and a scoped accessibility audit
/// for the Leaderboards overview, Full Rankings and Band Rankings, fixture-backed against
/// `tools/mock_service.py`. Both apps satisfy the same contract, so the tests run in the
/// SwiftUI app and in the UIKit port (`--app uikit`).
///
/// HIG Accessibility: "Strive for the platform's recommended minimum control size" (iOS
/// 44x44 pt); HIG Typography: "Keep text truncation to a minimum as font size increases".
final class UKLeaderboardsJourneyTests: XCTestCase {
    private static let ax5 = UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: Helpers

    @MainActor
    private func launch(tab: String? = nil, route: String? = nil, size: String? = nil) -> XCUIApplication {
        var env = [
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
        ]
        if let tab { env["FST_DEBUG_TAB"] = tab }
        if let route { env["FST_DEBUG_ROUTE"] = route }
        let app = FestivalApp.makeApp(env)
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        app.launch()
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// The board's one bar heading. Its label also names the text drawn inside it, so query the ID.
    private func rankingsTitles(in app: XCUIApplication) -> XCUIElementQuery {
        app.staticTexts.matching(identifier: "fst.full-rankings.pane-title")
    }

    private func assertTarget(_ element: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(element.frame.height, 43.5, "\(name) is shorter than 44 pt", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 43.5, "\(name) is narrower than 44 pt", file: file, line: line)
    }

    #if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
    /// The native instrument menu still exposes readable and operable choices at AX5.
    @MainActor
    func testPhysicalDuoFullRankingsInstrumentChoicesAtAX5() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = .pi / 2
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL, "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": "leaderboards", "FST_DEBUG_ROUTE": "fullRankings:Solo_Guitar",
            "FST_DEBUG_FLAT_BACKDROP": "1",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", Self.ax5,
                                "-fst.settings.showLead", "YES", "-fst.settings.showDrums", "YES"]
        app.launch()
        defer { app.terminate() }
        let instrument = app.buttons["fst.full-rankings.instrument-menu"]
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            window.frame.size == CGSize(width: 951, height: 669) && abs(hinge.angle - .pi / 2) < 0.05
                && instrument.isHittable
        }, "Expected a visible instrument picker in the physical book window")
        try selectInstrument(.bass, in: app, atAX5: true)
    }

    /// Observe the real split board while its first response is held, then on reveal and Back.
    @MainActor
    func testPhysicalDuoFullRankingsFirstLoadAndBack() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a physical iPhone Duo simulator"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = .pi / 2
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL, "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": "leaderboards", "FST_DEBUG_FLAT_BACKDROP": "1",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
                                "-fst.settings.showLead", "YES", "-fst.settings.showDrums", "YES"]
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let selection = app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            window.frame.size == CGSize(width: 951, height: 669) && abs(hinge.angle - .pi / 2) < 0.05
                && selection.isHittable
        }, "Expected the overview on the 951 × 669 pt physical book window")
        let heading = rankingsTitles(in: app)
        let title = heading.firstMatch
        let contentHeading = element("fst.full-rankings.title", in: app)
        let collection = app.collectionViews["fst.full-rankings.rows"]
        let count = element("fst.full-rankings.ranked-count", in: app)
        let back = app.buttons[SplitBandUITestSupport.rootBackID]
        let spinner = app.activityIndicators["fst.full-rankings.loading"]
        try await Self.setFullRankingsHold("hold")
        addTeardownBlock { try await Self.setFullRankingsHold("release") }
        selection.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
        XCTAssertTrue(spinner.waitForExistence(timeout: 8))
        recordRankingsChrome(in: app, phase: "loading")
        XCTAssertFalse(count.exists, "The result is still held")
        XCTAssertTrue(title.isHittable, "The rail's native page title should identify the held board")
        XCTAssertEqual(heading.count, 1)
        let loadingTitleFrame = title.frame
        XCTAssertTrue(back.isHittable)
        XCTAssertEqual(back.label, "Back")
        XCTAssertFalse(app.buttons["fst.shell.drawer.open"].exists, "Back owns the rail while the detail is open")

        try await Self.setFullRankingsHold("release")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 12) { count.isHittable && title.isHittable && !spinner.exists })
        recordRankingsChrome(in: app, phase: "loaded")
        XCTAssertEqual(heading.count, 1)
        XCTAssertFalse(contentHeading.exists, "The board must not add a second title on the rail")
        XCTAssertEqual(title.frame.midX, loadingTitleFrame.midX, accuracy: 1)
        XCTAssertEqual(title.frame.midY, loadingTitleFrame.midY, accuracy: 1)
        XCTAssertLessThan(title.frame.maxY, count.frame.minY)

        collection.swipeUp()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) { !count.isHittable })
        try assertPaintedTrailingTitle(title, phase: "scrolled", in: app)
        XCTAssertEqual(heading.count, 1)
        XCTAssertTrue(back.isHittable)
        recordRankingsChrome(in: app, phase: "scrolled")
        collection.swipeDown()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) { title.isHittable && count.isHittable })
        try assertPaintedTrailingTitle(title, phase: "returned-to-top", in: app)
        XCTAssertEqual(heading.count, 1)

        try selectInstrument(.drums, in: app, atAX5: false)
        XCTAssertTrue(count.isHittable)
        XCTAssertEqual(heading.count, 1)
        XCTAssertEqual(title.label, "Drums Rankings")
        XCTAssertFalse(contentHeading.exists)

        back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(SplitBandUITestSupport.nearMisses[0]).tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: false))
        XCTAssertTrue(selection.isHittable && !selection.isSelected)
        XCTAssertTrue(app.buttons["fst.shell.drawer.open"].isHittable)
        XCTAssertFalse(title.exists)
        recordRankingsChrome(in: app, phase: "back")
    }

    /// Repeated real Back cycles keep one native rail identity while Lead, Bass, band and
    /// selected-Compete details open and close in the unfolded Duo.
    @MainActor
    func testPhysicalDuoPaneAnimatesAndRailActionsRemainReachableAcrossBoards() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on an unfolded iPhone Duo simulator with the loopback fixture"
        )
        XCTAssertFalse(
            UIAccessibility.isReduceMotionEnabled,
            "Run the motion evidence with system and app Reduce Motion off"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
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
        // Selecting a player swaps the Leaderboards tab for Compete, so each account state
        // opens the boards its own tab offers.
        for selectsPlayer in [false, true] {
            let app = FestivalApp.makeApp([
                "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
                "FST_UI_TEST_CLEAR_PROFILE": "1",
                "FST_DEBUG_TAB": selectsPlayer ? "compete" : "leaderboards",
                "FST_DEBUG_FLAT_BACKDROP": "1",
                "FST_DEBUG_SPLIT_ANIMATION_TRACE": "1",
            ].merging(selectsPlayer ? ["FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1"] : [:]) { $1 })
            app.launchArguments += ["-fst.accessibility.reduceMotion", "NO"]
            app.launch()
            defer { app.terminate() }
            let window = app.windows.firstMatch
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
                window.frame.size == CGSize(width: 951, height: 669) && abs(hinge.angle - .pi) < 0.05
            }, "Expected the real unfolded Duo inner landscape window: \(window.frame)")

            func traceFields(_ raw: String) -> [String: String] {
                Dictionary(uniqueKeysWithValues: raw.split(separator: ";").compactMap { value in
                    let pair = value.split(separator: "=", maxSplits: 1)
                    return pair.count == 2 ? (String(pair[0]), String(pair[1])) : nil
                })
            }
            let probe = element("fst.debug.split-animation-trace", in: app)
            XCTAssertTrue(probe.waitForExistence(timeout: 10), "The pane/rail presentation trace is absent")
            func generation() -> Int {
                let fields = traceFields(probe.value as? String ?? "")
                return Int(fields["generation"] ?? "") ?? -1
            }
            func waitForTrace(after previous: Int, route: String, edge: String) throws -> String {
                var result = ""
                let settled = FeedbackJourney.waitUntil(timeout: 12) {
                    let raw = probe.value as? String ?? ""
                    let fields = traceFields(raw)
                    guard Int(fields["generation"] ?? "") ?? -1 > previous,
                          fields["state"] == "settled" else { return false }
                    result = raw
                    return true
                }
                let attachment = XCTAttachment(string: result)
                attachment.name = "duo-rail-\(route)-\(edge)-presentation"
                attachment.lifetime = .keepAlways
                add(attachment)
                XCTAssertTrue(settled, "\(route) \(edge): no settled rail presentation trace: \(result)")
                return result
            }
            func assertPaneAnimated(_ raw: String, route: String, edge: String) {
                let fields = traceFields(raw)
                XCTAssertEqual(fields["format"], "split-presentation-v2")
                XCTAssertEqual(
                    Float(fields["target-trailing-opacity"] ?? ""),
                    edge == "open" ? 1 : 0,
                    "\(route) \(edge): wrong trailing pane opacity target"
                )
                let opacities = (fields["trailing-opacity-samples"] ?? "")
                    .split(separator: "|")
                    .compactMap { sample -> Float? in
                        let pair = sample.split(separator: "@", maxSplits: 1)
                        guard pair.count == 2 else { return nil }
                        return Float(pair[1])
                    }
                    .filter { $0 > 0 && $0 < 1 }
                XCTAssertGreaterThanOrEqual(
                    opacities.count, 2,
                    "\(route) \(edge): no intermediate trailing pane opacity: \(raw)"
                )
            }
            struct RailCycle {
                let route: String
                let action: String
                let contextual: String
            }
            let cycles = selectsPlayer ? [
                RailCycle(
                    route: "compete-lead", action: "fst.compete.leaderboard-card.Solo_Guitar.view-all",
                    contextual: "fst.full-rankings.instrument-menu"
                ),
            ] : [
                RailCycle(
                    route: "lead-full", action: "fst.leaderboards.card.Solo_Guitar.view-all",
                    contextual: "fst.full-rankings.instrument-menu"
                ),
                RailCycle(
                    route: "bass-full", action: "fst.leaderboards.card.Solo_Bass.view-all",
                    contextual: "fst.full-rankings.instrument-menu"
                ),
                RailCycle(
                    route: "duets-band", action: "fst.leaderboards.band-card.Band_Duets.view-all",
                    contextual: "fst.band-rankings.band-type-menu"
                ),
            ]
            for (index, cycle) in cycles.enumerated() {
                let action = app.buttons[cycle.action]
                for _ in 0..<15 where !(action.exists && action.isHittable) { app.swipeUp() }
                XCTAssertTrue(action.isHittable, "\(cycle.route): opener did not become visible")
                let openingGeneration = generation()
                action.tap()
                XCTAssertTrue(
                    SplitBandUITestSupport.waitForPane(app, open: true),
                    "\(cycle.route): split did not open"
                )
                let opening = try waitForTrace(after: openingGeneration, route: cycle.route, edge: "open")
                assertPaneAnimated(opening, route: cycle.route, edge: "open")
                let back = app.buttons[SplitBandUITestSupport.rootBackID]
                let contextual = app.buttons[cycle.contextual]
                let profile = app.buttons["fst.shell.profile"]
                XCTAssertTrue(back.isHittable, "\(cycle.route): Back is not operable")
                XCTAssertTrue(profile.isHittable, "\(cycle.route): profile left the rail")
                XCTAssertTrue(contextual.isHittable, "\(cycle.route): contextual action is not operable")
                // R42: the board's own menu is a page tool at the foot of its pane, not a rail item.
                let pane = try XCTUnwrap(SplitBandUITestSupport.trailingPane(app))
                XCTAssertTrue(pane.contains(contextual.frame), "\(cycle.route): the menu left its pane")
                XCTAssertLessThanOrEqual(contextual.frame.maxX, back.frame.minX, "\(cycle.route): the menu meets the rail")
                XCTAssertGreaterThanOrEqual(contextual.frame.width, 43.5)
                XCTAssertGreaterThanOrEqual(contextual.frame.height, 43.5)
                let nodes = try FestivalApp.snapshotNodes(in: app) { node in
                    [SplitBandUITestSupport.rootBackID, "fst.shell.profile"].contains(node.identifier)
                }
                let backIndex = try XCTUnwrap(nodes.firstIndex { $0.identifier == SplitBandUITestSupport.rootBackID })
                let profileIndex = try XCTUnwrap(nodes.firstIndex { $0.identifier == "fst.shell.profile" })
                XCTAssertLessThan(backIndex, profileIndex, "\(cycle.route): Back must lead account")
                let closingGeneration = generation()
                // The system draws rail items at 38 pt, so prove Back's 44 pt target by touch
                // (page-tools-and-nav-chrome R27), at another edge each time.
                back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    .withOffset(SplitBandUITestSupport.nearMisses[index]).tap()
                XCTAssertTrue(
                    SplitBandUITestSupport.waitForPane(app, open: false),
                    "\(cycle.route): actual Back did not close"
                )
                let closing = try waitForTrace(after: closingGeneration, route: cycle.route, edge: "back")
                assertPaneAnimated(closing, route: cycle.route, edge: "back")
                XCTAssertFalse(action.isSelected, "\(cycle.route): Back did not clear the split selection")
                XCTAssertTrue(app.buttons["fst.shell.drawer.open"].isHittable)
            }

            guard !selectsPlayer else { continue }
            // Interrupt an entering split with the real Back item instead of waiting for idle.
            let rapid = app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
            XCTAssertTrue(rapid.waitForExistence(timeout: 10))
            for _ in 0..<15 where !rapid.isHittable { app.swipeDown() }
            XCTAssertTrue(rapid.isHittable, "Rapid Lead opener did not return to view")
            rapid.tap()
            let rapidBack = app.buttons[SplitBandUITestSupport.rootBackID]
            XCTAssertTrue(rapidBack.waitForExistence(timeout: 3))
            rapidBack.tap()
            XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: false), "Rapid Back did not settle closed")
            XCTAssertTrue(app.buttons["fst.shell.drawer.open"].isHittable)
        }
    }

    private enum InstrumentChoice: String {
        case bass = "Solo_Bass"
        case drums = "Solo_Drums"

        var label: String { self == .bass ? "Bass" : "Drums" }
    }

    @MainActor
    private func selectInstrument(_ choice: InstrumentChoice, in app: XCUIApplication, atAX5: Bool) throws {
        let instrument = app.buttons["fst.full-rankings.instrument-menu"]
        XCTAssertEqual(instrument.label, "Instrument")
        XCTAssertEqual(instrument.value as? String, "Lead")
        if atAX5 {
            instrument.tap()
        } else {
            // UIKit reports the painted bar item, not its 44 pt touch region.
            instrument.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(SplitBandUITestSupport.nearMisses[2]).tap()
        }
        recordRankingsChrome(in: app, phase: "instrument-menu")
        let item = app.buttons["fst.full-rankings.instrument.\(choice.rawValue)"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Instrument did not open the native menu")
        XCTAssertEqual(item.label, choice.label)
        XCTAssertTrue(item.isHittable)
        if atAX5 {
            let reading = RecognizedText.recognize(item, label: choice.label, frame: item.frame)
            let painted = try XCTUnwrap(reading.text, "The AX5 instrument label did not paint")
            XCTAssertTrue(RecognizedText.showsWhole(choice.label, in: painted),
                          "AX5 menu clipped \(choice.label): \(painted)")
        }
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        let title = rankingsTitles(in: app).firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 12) {
            title.isHittable && title.label == "\(choice.label) Rankings"
                && instrument.value as? String == choice.label
                && !app.activityIndicators["fst.full-rankings.loading"].exists
        })
        recordRankingsChrome(in: app, phase: "instrument")
    }

    /// Records the first held Compete board reveal with and without Reduce Motion.
    @MainActor
    func testPhysicalDuoCompeteRankingsRevealAndCompactTitle() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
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
        addTeardownBlock { try await Self.setFullRankingsHold("release") }
        for reduceMotion in [false, true] {
            let app = FestivalApp.makeApp([
                "FST_API_BASE_URL": SongsUITestSupport.fixtureURL, "FST_UI_TEST_CLEAR_PROFILE": "1",
                "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1", "FST_DEBUG_TAB": "compete",
                "FST_DEBUG_FLAT_BACKDROP": "1", "FST_DEBUG_KEEP_FADES": "1",
            ])
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
                "-fst.accessibility.reduceMotion", reduceMotion ? "YES" : "NO",
            ]
            app.launch()
            defer { app.terminate() }
            let action = app.buttons["fst.compete.leaderboard-card.Solo_Guitar.view-all"]
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
                app.windows.firstMatch.frame.size == CGSize(width: 951, height: 669) && action.isHittable
            })
            let title = rankingsTitles(in: app).firstMatch
            let spinner = app.activityIndicators["fst.full-rankings.loading"]
            let collection = app.collectionViews["fst.full-rankings.rows"]
            let count = element("fst.full-rankings.ranked-count", in: app)
            let phase = reduceMotion ? "reduced-motion" : "standard-motion"
            try await Self.setFullRankingsHold("hold")
            action.tap()
            XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
            XCTAssertTrue(spinner.waitForExistence(timeout: 8))
            XCTAssertFalse(count.exists)
            SongsUITestSupport.record(app, name: "ranks-\(phase)-held")
            try await Self.setFullRankingsHold("release")
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 12) {
                count.exists && title.isHittable && !spinner.isHittable
            }, "\(phase): the held Compete Rankings did not settle")
            SongsUITestSupport.record(app, name: "ranks-\(phase)-revealed")
            let countTop = count.frame.minY
            collection.swipeUp()
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) {
                !count.exists || countTop - count.frame.minY > 44
            }, "\(phase): the trailing board did not scroll")
            try assertPaintedTrailingTitle(title, phase: "\(phase) scrolled", in: app)
            XCTAssertEqual(rankingsTitles(in: app).count, 1)
            let back = app.buttons[SplitBandUITestSupport.rootBackID]
            XCTAssertTrue(back.isHittable)
            XCTAssertFalse(app.buttons["fst.shell.drawer.open"].exists)
            back.tap()
            XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: false))
            XCTAssertTrue(action.isHittable)
            XCTAssertFalse(title.exists)
        }
    }

    /// Measures both held reloads on the real cover display.
    @MainActor
    func testPhysicalDuoCoverRankingsReloadsCenterInUsablePane() async throws {
        try await verifyRankingsReloads(angle: 0, width: 466, height: 678)
    }

    /// The same reloads center within the trailing pane on the inner display.
    @MainActor
    func testPhysicalDuoSplitRankingsReloadsCenterInUsablePane() async throws {
        try await verifyRankingsReloads(angle: .pi, width: 951, height: 669)
    }

    @MainActor
    private func verifyRankingsReloads(angle: CGFloat, width: CGFloat, height: CGFloat) async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let savedAngle = hinge.angle
        let savedOrientation = device.orientation
        defer {
            device.orientation = savedOrientation
            hinge.angle = savedAngle
        }
        device.orientation = .portrait
        hinge.angle = angle
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL, "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": "leaderboards", "FST_DEBUG_RANKINGS_VIEWPORT": "1",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
                                "-fst.settings.showDrums", "YES"]
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let viewAll = app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            window.frame.size == CGSize(width: width, height: height)
                && abs(hinge.angle - angle) < 0.05 && viewAll.isHittable
        })
        viewAll.tap()
        if angle > 0 {
            XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
        }
        let next = app.buttons["fst.full-rankings.page-next"]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 12) { next.isHittable && next.isEnabled },
                      "The reload journey needs the large rankings fixture")
        let spinner = app.activityIndicators["fst.full-rankings.loading"]
        let viewport = element("fst.full-rankings.debug.loading-viewport", in: app)
        try await Self.setFullRankingsHold("hold", target: "next")
        addTeardownBlock { try await Self.setFullRankingsHold("release", target: "next") }
        next.tap()
        assertRankingsSpinner(spinner, in: viewport, app: app, phase: "next")
        XCTAssertTrue(next.isHittable, "The retained pager must stay available")
        XCTAssertLessThan(viewport.frame.maxY, next.frame.midY, "The loading pane ends above the pager")
        try await Self.setFullRankingsHold("release", target: "next")
        XCTAssertTrue(spinner.waitForNonExistence(timeout: 12))

        let instrument = app.buttons["fst.full-rankings.instrument-menu"]
        XCTAssertTrue(instrument.waitForExistence(timeout: 8) && instrument.isHittable)
        instrument.tap()
        let drums = app.buttons["fst.full-rankings.instrument.Solo_Drums"]
        XCTAssertTrue(drums.waitForExistence(timeout: 5))
        try await Self.setFullRankingsHold("hold", target: "drums")
        addTeardownBlock { try await Self.setFullRankingsHold("release", target: "drums") }
        drums.tap()
        assertRankingsSpinner(spinner, in: viewport, app: app, phase: "instrument")
        try await Self.setFullRankingsHold("release", target: "drums")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 12) {
            !spinner.exists && instrument.value as? String == "Drums" && next.isHittable
        })
    }

    @MainActor
    private func assertRankingsSpinner(
        _ spinner: XCUIElement, in viewport: XCUIElement, app: XCUIApplication, phase: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 8) {
            spinner.exists && viewport.exists && viewport.frame.contains(spinner.frame)
        }, "\(phase): the named spinner must be in the usable pane", file: file, line: line)
        let usable = viewport.frame
        let indicator = spinner.frame
        XCTAssertEqual(indicator.midX, usable.midX, accuracy: 1, file: file, line: line)
        XCTAssertEqual(indicator.midY, usable.midY, accuracy: 1, file: file, line: line)
        recordRankingsChrome(in: app, phase: phase)
    }

    @MainActor
    private func recordRankingsChrome(in app: XCUIApplication, phase: String) {
        SongsUITestSupport.record(app, name: "duo-full-rankings-\(phase)")
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = "duo-full-rankings-\(phase)-tree"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The trailing pane must expose and paint its compact title, not only name its navigation bar.
    @MainActor
    private func assertPaintedTrailingTitle(
        _ title: XCUIElement, phase: String, in app: XCUIApplication
    ) throws {
        XCTAssertTrue(title.waitForExistence(timeout: 8), "\(phase): the title left the accessibility tree")
        XCTAssertEqual(title.elementType, .staticText, phase)
        XCTAssertTrue(title.isHittable, "\(phase): the title is not accessibility-visible")
        let trailing = app.collectionViews["fst.full-rankings.rows"].frame
        XCTAssertTrue((trailing.minX...trailing.maxX).contains(title.frame.midX),
                      "\(phase): the title is not owned by the trailing pane")
        let reading = RecognizedText.recognize(title, label: "Lead Rankings", frame: title.frame)
        XCTAssertTrue(RecognizedText.showsWhole("Lead Rankings", in: reading.text),
                      "\(phase): the title did not paint as 'Lead Rankings': \(reading.text ?? "nothing")")
    }

    /// Measures one named Songs, profile or Rankings scroller on the real Duo inner
    /// display using the in-app display-link probe. The runner reads the file without
    /// querying UI mid-run.
    @MainActor
    func testMeasureDuoProfileOrRankingsScroll() throws {
        let test = ProcessInfo.processInfo.environment
        guard let surface = test["FST_DUO_SCROLL_SURFACE"],
              let path = test["FST_DUO_SCROLL_FILE"],
              (test["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo") else {
            throw XCTSkip("Opt in with FST_DUO_SCROLL_SURFACE and FST_DUO_SCROLL_FILE on a Duo simulator")
        }
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let fixture = try XCTUnwrap(URLComponents(string: SongsUITestSupport.fixtureURL))
        XCTAssertEqual(fixture.scheme, "http")
        XCTAssertEqual(fixture.host, "127.0.0.1")
        XCTAssertNotNil(fixture.port)

        let scrollID: String
        let route: String
        let tab: String
        switch surface {
        case "songs", "songs-selected":
            scrollID = "fst.songs.list"
            route = ""
            tab = "songs"
        case "profile":
            scrollID = "fst.player.available"
            route = "statistics"
            tab = "songs"
        case "leaderboards", "compete":
            scrollID = "fst.full-rankings.rows"
            route = "fullRankings:Solo_Guitar"
            tab = surface
        default:
            XCTFail("Unknown scroll surface: \(surface)")
            return
        }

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

        let output = URL(fileURLWithPath: path)
        try Data().write(to: output)
        var environment = [
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": tab,
            "FST_PERF_AUTORUN": "12",
            "FST_PERF_FILE": path,
            "FST_PERF_NAME": surface,
            "FST_PERF_SCROLL_ID": scrollID,
        ]
        if !route.isEmpty { environment["FST_DEBUG_ROUTE"] = route }
        if !["leaderboards", "songs"].contains(surface) {
            environment["FST_DEBUG_PROFILE"] = "fixture-player-1:FixturePlayer"
        }
        if test["FST_PERF_LAYER_CENSUS"] == "1" {
            environment["FST_PERF_LAYER_CENSUS"] = "1"
        }
        let app = FestivalApp.makeApp(environment)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
                                "-fst.accessibility.reduceMotion", "NO"]
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        XCTAssertEqual(window.frame.size, CGSize(width: 951, height: 669))
        XCTAssertEqual(hinge.angle, .pi, accuracy: 0.05)
        let scroll = element(scrollID, in: app)
        XCTAssertTrue(scroll.waitForExistence(timeout: FestivalApp.budget(8)), "No ready \(surface) scroller")
        let frame = scroll.frame
        if ["leaderboards", "compete"].contains(surface) {
            let overview = surface == "compete" ? "Compete" : "Leaderboards"
            XCTAssertTrue(app.navigationBars[overview].exists, "Check the actual rankings entrance")
            let pane = try XCTUnwrap(SplitBandUITestSupport.trailingPane(app))
            XCTAssertTrue(pane.contains(CGPoint(x: frame.midX, y: frame.midY)))
        }

        func readMetrics() -> String? { try? String(contentsOf: output, encoding: .utf8) }
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 55) {
            readMetrics()?.hasSuffix("FSTPERF_DONE\n") == true
        }, "The optimized, probe-enabled app must finish recording")
        let metrics = try XCTUnwrap(readMetrics())
        let lines = metrics.split(separator: "\n").filter { $0.hasPrefix("FSTPERF\t\(surface)\tscroll\t") }
        XCTAssertEqual(lines.count, 2)
        for line in lines {
            let fields = line.split(separator: " ")
            func number(_ key: String) throws -> Double {
                let value = try XCTUnwrap(fields.first { $0.hasPrefix(key + "=") }, "\(key) missing: \(line)")
                return try XCTUnwrap(Double(value.dropFirst(key.count + 1)))
            }
            XCTAssertTrue(fields.contains("target_id=\(scrollID)"))
            XCTAssertTrue(fields.contains("no_op=0"))
            XCTAssertGreaterThan(try number("travelled"), 100)
            XCTAssertGreaterThan(try number("range_y"), 100)
            XCTAssertGreaterThan(try number("fps"), 0)
            XCTAssertEqual(try number("target_w"), frame.width, accuracy: 2)
            XCTAssertEqual(try number("target_h"), frame.height, accuracy: 2)
        }
        let attachment = XCTAttachment(string: metrics)
        attachment.name = "duo-scroll-\(surface)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Solo song board

    /// The solo board's selected-player action covers Song Detail and the board, then
    /// native Back restores the same split, footer and page.
    @MainActor
    func testPhysicalDuoSongBoardFooterCoversAndRestoresSplit() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let origin = try XCTUnwrap(URLComponents(string: SongsUITestSupport.fixtureURL))
        try XCTSkipUnless(origin.scheme == "http" && origin.host == "127.0.0.1" && origin.port != nil,
                          "Needs the plain loopback fixture")
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_SONG": "fixture-pulse",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
        defer {
            app.terminate()
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = .pi
        app.launch()
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            window.frame.size == CGSize(width: 951, height: 669) && abs(hinge.angle - .pi) < 0.05
        })
        let action = app.buttons["fst.song-detail.leaderboard.Solo_Guitar"]
        XCTAssertTrue(action.waitForExistence(timeout: 20))
        let scroll = app.scrollViews["fst.song-detail.scroll"]
        let bar = app.navigationBars.firstMatch
        func clearsTopEdge() -> Bool {
            action.isHittable && action.frame.minY >= bar.frame.maxY && action.frame.maxY < scroll.frame.maxY
        }
        for _ in 0..<8 where !clearsTopEdge() {
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.5))
            let limit = scroll.frame.height * 0.3
            let delta = max(-limit, min(limit, scroll.frame.midY - action.frame.midY))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: delta)),
                        withVelocity: .slow, thenHoldForDuration: 0.15)
            SongsUITestSupport.waitUntilFrameSettles(action)
        }
        XCTAssertTrue(clearsTopEdge(), "The Lead action must be clear of the painted title bar before tapping")
        action.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
        let footer = app.buttons["fst.song-leaderboard.spotlight-open"]
        let pager = element("fst.song-leaderboard.page-info", in: app)
        XCTAssertTrue(footer.waitForExistence(timeout: 15) && footer.isHittable)
        let pane = try XCTUnwrap(SplitBandUITestSupport.trailingPane(app))
        let footerFrame = footer.frame
        let page = try XCTUnwrap(pager.value as? String)
        XCTAssertTrue(pane.contains(footerFrame))
        XCTAssertTrue(footer.label.contains("Open your statistics"))
        assertTarget(footer, "Open your statistics")

        footer.tap()
        let profile = app.scrollViews["fst.player.available"]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            profile.exists && profile.frame.width > pane.width + 100 && !footer.isHittable
        }, "The selected Profile must cover both panes")
        SongsUITestSupport.assertPlayerTitle("Fixture Player 1", in: app)
        XCTAssertFalse(action.isHittable)
        let back = ShellUITestSupport.backButton(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5) && back.isHittable)
        back.tap()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) { !profile.exists && footer.isHittable })
        SongsUITestSupport.waitUntilFrameSettles(footer)
        XCTAssertEqual(SplitBandUITestSupport.trailingPane(app), pane)
        XCTAssertEqual(footer.frame.minY, footerFrame.minY, accuracy: 1)
        XCTAssertEqual(pager.value as? String, page)
        XCTAssertTrue(app.buttons[SplitBandUITestSupport.rootBackID].isHittable)
    }

    /// Jump from the first page to the selected rank on a held, successful page 4.
    /// Check the rendered name, season and score rather than only the footer's outer frame.
    @MainActor
    func testPhysicalDuoSongBoardKeepsPinnedScoreInPlaceDuringJump() async throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SPLIT_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a physical iPhone Duo simulator"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        let origin = SongsUITestSupport.fixtureURL
        var health = try XCTUnwrap(URLComponents(string: origin))
        guard health.scheme == "http", health.host == "localhost" || health.host == "127.0.0.1" else {
            throw XCTSkip("Needs the loopback --song-leaderboard-jump fixture")
        }
        health.path = "/__fixture__/health"
        struct Health: Decodable {
            struct Options: Decodable { let songLeaderboardJump: Bool? }
            let options: Options
        }
        let (data, response) = try await URLSession.shared.data(
            for: URLRequest(url: try XCTUnwrap(health.url), timeoutInterval: 5)
        )
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        try XCTSkipUnless(try JSONDecoder().decode(Health.self, from: data).options.songLeaderboardJump == true,
                          "Needs the --song-leaderboard-jump fixture")

        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .landscapeLeft
        hinge.angle = .pi
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": origin,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-page-jump:Fixture Jump",
            "FST_DEBUG_SONG": "fixture-pulse",
            "FST_DEBUG_SONG_INSTRUMENT": "Solo_Guitar",
            "FST_DEBUG_STILL_BACKGROUND": "1",
        ])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
        app.launch()
        defer { app.terminate() }

        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            abs(window.frame.width - 669) < 1 && abs(window.frame.height - 951) < 1 && abs(hinge.angle - .pi) < 0.05
        }, "Expected the 669 × 951 pt inner portrait viewport, got \(window.frame)")
        let prefix = "fst.song-leaderboard"
        let jumpID = "\(prefix).spotlight-jump"
        let openID = "\(prefix).spotlight-open"
        let jump = app.buttons[jumpID]
        let open = app.buttons[openID]
        let footer = app.buttons.matching(NSPredicate(format: "identifier IN %@", [jumpID, openID])).firstMatch
        let page = element("\(prefix).page-info", in: app)
        let spinner = element("\(prefix).loading", in: app)
        let selected = element("\(prefix).row.fixture-page-jump", in: app)
        XCTAssertTrue(jump.waitForExistence(timeout: 20))
        XCTAssertEqual(jump.label, "Your rank, 86th. Jump to your position.")
        XCTAssertTrue(jump.isHittable)
        assertTarget(jump, "Jump to your position")
        XCTAssertEqual(page.value as? String, "1 of 4")
        let before = try pinnedScorePaint(in: footer, phase: "page-1")

        jump.tap()
        XCTAssertTrue(spinner.waitForExistence(timeout: 4), "The held page-4 request did not show its spinner")
        let loading = try pinnedScorePaint(in: footer, phase: "page-4-loading")
        XCTAssertTrue(spinner.exists, "The sample was taken after the held result was released")
        XCTAssertEqual(page.value as? String, "4 of 4")
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            selected.exists && selected.isHittable && selected.frame.maxY <= open.frame.minY + 0.5
        }, "The selected rank must land above the pinned row")
        XCTAssertTrue(open.isHittable)
        XCTAssertEqual(open.label, "Your rank, 86th. Open your statistics.")
        XCTAssertFalse(jump.exists)
        assertTarget(open, "Open profile")
        let after = try pinnedScorePaint(in: footer, phase: "page-4-loaded")

        for (index, start) in before.enumerated() {
            for (phase, actual) in [("loading", loading[index]), ("loaded", after[index])] {
                XCTAssertEqual(actual.minX, start.minX, accuracy: 1.5, "\(phase), paint item \(index): \(start) → \(actual)")
                XCTAssertEqual(actual.minY, start.minY, accuracy: 1.5, "\(phase), paint item \(index): \(start) → \(actual)")
            }
        }
    }

    /// Read the visible footer's outside frame and the painted name, season and score in
    /// window coordinates, without adding extra accessibility stops to its button.
    @MainActor
    private func pinnedScorePaint(in footer: XCUIElement, phase: String) throws -> [CGRect] {
        XCTAssertTrue(footer.exists, "\(phase): pinned control is missing")
        let frame = footer.frame
        let capture = footer.screenshot()
        let evidence = XCTAttachment(screenshot: capture)
        evidence.name = "song-board-footer-\(phase)"
        evidence.lifetime = .keepAlways
        add(evidence)
        let size = capture.image.size
        let rotated = size.width < size.height
        let orientation: CGImagePropertyOrientation = rotated ? .right : .up
        let terms = ["Fixture Jump", "S8", "91,500"]
        let lines = RecognizedText.lines(in: capture, orientation: orientation, matching: terms)
        let width = rotated ? size.height : size.width
        let height = rotated ? size.width : size.height
        let text = try terms.map { expected in
            let hit = try XCTUnwrap(lines.first { $0.text == expected }, "\(phase): '\(expected)' missing from \(lines)")
            return CGRect(
                x: frame.minX + hit.frame.minX * frame.width / width,
                y: frame.minY + hit.frame.minY * frame.height / height,
                width: hit.frame.width * frame.width / width,
                height: hit.frame.height * frame.height / height
            )
        }
        let geometry = XCTAttachment(string: "\(phase): button=\(frame); name/season/score=\(text)")
        geometry.name = "song-board-footer-\(phase)-geometry"
        geometry.lifetime = .keepAlways
        add(geometry)
        return [frame] + text
    }
    #endif

    // MARK: Overview

    private static func setFullRankingsHold(_ phase: String, target: String = "lead") async throws {
        var control = try XCTUnwrap(URLComponents(string: SongsUITestSupport.fixtureURL))
        try XCTSkipUnless(control.scheme == "http" && control.host == "127.0.0.1" && control.port != nil,
                          "The rankings hold needs an owned loopback fixture")
        control.path = "/__fixture__/hold-full-rankings"
        control.queryItems = [URLQueryItem(name: "phase", value: phase), URLQueryItem(name: "target", value: target)]
        let request = URLRequest(url: try XCTUnwrap(control.url), timeoutInterval: 5)
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: data)["phase"], phase)
    }

    #if FST_UIKIT_PORT
    /// The initial Full Rankings spinner owns the instrument menu until content reveals.
    @MainActor
    func testFullRankingsInstrumentWaitsForFirstReveal() async throws {
        try await Self.setFullRankingsHold("hold")
        addTeardownBlock { try await Self.setFullRankingsHold("release") }
        let app = launch(route: "fullRankings:Solo_Guitar")
        defer { app.terminate() }
        let spinner = app.activityIndicators["fst.full-rankings.loading"]
        XCTAssertTrue(spinner.waitForExistence(timeout: FestivalApp.budget(15)))
        let menu = app.buttons["fst.full-rankings.instrument-menu"]
        XCTAssertFalse(menu.exists)
        XCTAssertFalse(menu.isHittable)
        try await Self.setFullRankingsHold("release")
        XCTAssertTrue(menu.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(menu.isHittable)
        XCTAssertFalse(menu.label.isEmpty)
    }

    /// Band size stays available after the first reveal, including during a later switch.
    @MainActor
    func testBandRankingsMenuWaitsForFirstReveal() async throws {
        @Sendable func hold(_ phase: String) async throws {
            var control = try XCTUnwrap(URLComponents(string: SongsUITestSupport.fixtureURL))
            try XCTSkipUnless(control.scheme == "http" && control.host == "127.0.0.1" && control.port != nil)
            control.path = "/__fixture__/hold-band-rankings"
            control.queryItems = [URLQueryItem(name: "phase", value: phase)]
            let (data, response) = try await URLSession.shared.data(from: XCTUnwrap(control.url))
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: data)["phase"], phase)
        }
        try await hold("hold")
        addTeardownBlock { try await hold("release") }
        let app = launch(route: "bandRankings:Band_Duets")
        defer { app.terminate() }
        let spinner = app.activityIndicators["Loading rankings"]
        XCTAssertTrue(spinner.waitForExistence(timeout: FestivalApp.budget(15)))
        let menu = app.buttons["fst.band-rankings.band-type-menu"]
        XCTAssertFalse(menu.exists)
        XCTAssertFalse(menu.isHittable)
        try await hold("release")
        XCTAssertTrue(menu.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(menu.isHittable)
        XCTAssertEqual(menu.label, "Band size")
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription]) { issue in
            issue.element?.identifier != "fst.band-rankings.band-type-menu"
        }
        try await hold("hold")
        menu.tap()
        let trios = app.buttons["fst.band-rankings.band-type.Band_Trios"]
        XCTAssertTrue(trios.waitForExistence(timeout: 5))
        trios.tap()
        XCTAssertTrue(spinner.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(menu.isHittable)
        try await hold("release")
        XCTAssertTrue(spinner.waitForNonExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(menu.isHittable)
    }

    /// An incomplete overview exposes neither rows nor section jumps. The fully prepared
    /// accessible grid and its farthest Quick Link arrive together.
    @MainActor
    func testOverviewKeepsRowsAndQuickLinksBehindTheLoadingGate() async throws {
        try await Self.setFullRankingsHold("hold", target: "overview")
        addTeardownBlock { try await Self.setFullRankingsHold("release", target: "overview") }
        let app = launch(tab: "leaderboards", size: Self.ax5)
        defer { app.terminate() }
        let loading = app.activityIndicators["fst.leaderboards.loading"]
        XCTAssertTrue(loading.waitForExistence(timeout: 12))
        let first = app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
        let links = app.buttons["fst.quick-links.open"]
        XCTAssertFalse(first.exists)
        XCTAssertFalse(links.exists)

        try await Self.setFullRankingsHold("release", target: "overview")
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        assertTarget(first, "Lead rankings action")
        XCTAssertTrue(app.buttons["fst.leaderboards.band-card.Band_Quad.view-all"].exists)
        XCTAssertTrue(links.waitForExistence(timeout: 5))
        links.tap()
        let lead = FestivalApp.quickLinkRow("instrument:Solo_Guitar", label: "Lead", in: app)
        let list = app.collectionViews.containing(.button, identifier: "fst.quick-links.item.instrument:Solo_Guitar").firstMatch
        XCTAssertTrue(lead.waitForExistence(timeout: 8))
        let quads = FestivalApp.quickLinkRow("band:Band_Quad", label: "Quads", in: app)
        // The native sheet realizes only the visible rows at AX5.
        if !quads.isHittable { list.swipeUp() }
        for _ in 0..<4 where !quads.isHittable { app.swipeUp() }
        XCTAssertTrue(quads.isHittable)
    }
    #endif

    /// The Solo Guitar card is a group of rows and a View All button, each a 44 pt target
    /// with its spoken label.
    @MainActor
    func testOverviewCardRowsAndViewAllAreAccessibleTargets() throws {
        let app = launch(tab: "leaderboards")
        let card = element("fst.leaderboards.card.Solo_Guitar", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: FestivalApp.budget(20)))
        let row = card.buttons["fst.rankings.row.fixture-player-1"]
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(10)))
        assertTarget(row, "ranking row")
        XCTAssertTrue(row.label.contains("Fixture Player 1"), "Row label \(row.label)")
        XCTAssertTrue(row.label.hasPrefix("#1"), "Row label \(row.label)")
        let viewAll = app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
        XCTAssertTrue(viewAll.exists)
        assertTarget(viewAll, "View Full Leaderboard")
        XCTAssertEqual(viewAll.label, "View Full Leaderboard, Lead")
    }

    // MARK: Full Rankings

    /// The pager exposes four 44 pt buttons and the spoken page count. Unavailable steps
    /// stay visible, whether the fixture contains one page of rankings or many.
    @MainActor
    func testFullRankingsPagerIsAccessible() throws {
        let app = launch(route: "fullRankings:Solo_Guitar")
        let pager = element("fst.full-rankings.pager", in: app)
        XCTAssertTrue(pager.waitForExistence(timeout: FestivalApp.budget(20)))
        let info = element("fst.full-rankings.page-info", in: app)
        XCTAssertTrue(info.exists)
        XCTAssertEqual(info.label, "Page")
        let value = try XCTUnwrap(info.value as? String)
        XCTAssertTrue(value.hasPrefix("1 of "), value)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let totalPages = try XCTUnwrap(formatter.number(from: String(value.dropFirst("1 of ".count)))).intValue
        XCTAssertGreaterThan(totalPages, 0)
        for step in ["first", "previous", "next", "last"] {
            let button = app.buttons["fst.full-rankings.page-\(step)"]
            XCTAssertTrue(button.exists, "missing \(step)")
            assertTarget(button, "\(step) button")
            XCTAssertEqual(button.isEnabled, totalPages > 1 && (step == "next" || step == "last"), step)
        }
        let first = app.buttons["fst.full-rankings.page-first"]
        let image = try XCTUnwrap(first.screenshot().image.cgImage)
        let pixels = try SongsUITestSupport.bitmapPixels(image)
        let glyphPixels = (image.height / 4 ..< 3 * image.height / 4).reduce(0) { count, y in
            count + (image.width / 4 ..< 3 * image.width / 4).filter { x in
                let offset = 4 * (y * image.width + x)
                return Int(pixels[offset + 2]) > 95 && Int(pixels[offset]) > 65
            }.count
        }
        XCTAssertGreaterThan(glyphPixels, 10, "the disabled First Page glyph is visible over the card")
        XCTAssertTrue(element("fst.full-rankings.ranked-count", in: app).exists)
        XCTAssertTrue(rankingsTitles(in: app).firstMatch.isHittable)
        XCTAssertFalse(element("fst.full-rankings.title", in: app).exists)
        let firstRow = app.buttons["fst.rankings.row.fixture-player-1"]
        let secondRow = app.buttons["fst.rankings.row.fixture-player-2"]
        XCTAssertTrue(firstRow.exists && secondRow.exists)
        if secondRow.frame.minX > firstRow.frame.maxX {
            // Unfolded Duo: rows pair as separate cards (leaderboard-row R10, two columns).
            XCTAssertEqual(secondRow.frame.minY, firstRow.frame.minY, accuracy: 1.0 / 3.0)
            let nextPair = app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "fst.rankings.row.")
            ).element(boundBy: 2)
            XCTAssertEqual(nextPair.frame.minX, firstRow.frame.minX, accuracy: 1.0 / 3.0)
            XCTAssertEqual(nextPair.frame.minY - firstRow.frame.maxY, 6, accuracy: 1.0 / 3.0,
                           "paired cards keep the 6 pt row gap")
        } else {
            XCTAssertEqual(secondRow.frame.minY - firstRow.frame.minY, 49, accuracy: 1.0 / 3.0,
                           "row pitch includes the 48 pt content and 1 pt separator")
        }
    }

    /// Instrument Rankings keeps one compact bar title from load through scroll, with its
    /// Instrument menu in the page-tools row.
    @MainActor
    func testInstrumentRankingsTitleNeverCollapses() throws {
        let app = launch(route: "fullRankings:Solo_Guitar")
        let pinned = rankingsTitles(in: app).firstMatch
        XCTAssertTrue(pinned.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertFalse(element("fst.full-rankings.title", in: app).exists)
        let bar = app.navigationBars.firstMatch
        let initialTitle = pinned.frame
        let initialBar = bar.frame
        let rows = app.collectionViews["fst.full-rankings.rows"]
        for _ in 0..<3 { rows.swipeUp() }
        RunLoop.current.run(until: Date().addingTimeInterval(FestivalApp.budget(1)))
        XCTAssertEqual(pinned.frame.minY, initialTitle.minY, accuracy: 1)
        XCTAssertEqual(pinned.frame.height, initialTitle.height, accuracy: 1)
        XCTAssertEqual(bar.frame.height, initialBar.height, accuracy: 1)
        if UIDevice.current.userInterfaceIdiom == .phone {
            // R42: the instrument menu is in the page-tools row, apart from the account button.
            let instrument = app.buttons["fst.full-rankings.instrument-menu"]
            let profile = app.buttons["fst.shell.profile"]
            XCTAssertTrue(instrument.isHittable)
            XCTAssertTrue(profile.isHittable)
            XCTAssertFalse(instrument.frame.insetBy(dx: -4, dy: -4).intersects(profile.frame))
        }
    }

    /// At AX5 the rows stack and grow, nothing is clipped past the screen edges, and the
    /// scoped audit finds no Dynamic Type or clipped-text issues.
    @MainActor
    func testFullRankingsGrowsAtAX5() throws {
        let texts = ["fst.rankings.row.fixture-player-1", "fst.full-rankings.ranked-count"]
        var defaults: [String: CGFloat] = [:]
        let standard = launch(route: "fullRankings:Solo_Guitar")
        for id in texts {
            let text = element(id, in: standard)
            XCTAssertTrue(text.waitForExistence(timeout: FestivalApp.budget(20)), id)
            defaults[id] = text.frame.height
        }
        standard.terminate()

        let app = launch(route: "fullRankings:Solo_Guitar", size: Self.ax5)
        let row = app.buttons["fst.rankings.row.fixture-player-1"]
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(20)))
        let screen = app.windows.firstMatch.frame
        XCTAssertGreaterThan(row.frame.height, 80, "AX5 row did not grow: \(row.frame)")
        XCTAssertGreaterThanOrEqual(row.frame.minX, screen.minX - 0.5)
        XCTAssertLessThanOrEqual(row.frame.maxX, screen.maxX + 0.5)
        // The audit can call text "partially unsupported" without naming an element, so the
        // page's own text is measured against the default size (testing/apple/accessibility.md).
        for id in texts {
            let height = element(id, in: app).frame.height
            XCTAssertGreaterThanOrEqual(height, try XCTUnwrap(defaults[id]) * 1.35, "\(id) did not grow at AX5")
        }
        // It also calls a label "clipped" without naming it, so every text of the count and the
        // first row must be painted whole before an unnamed issue is accepted.
        let count = element("fst.full-rankings.ranked-count", in: app)
        for (text, shown) in [(count, ["1,200 ranked players"]), (row, ["Fixture Player 1", "39 / 50", "89,000,000"])] {
            for value in shown {
                let reading = RecognizedText.recognize(text, label: value, frame: text.frame)
                XCTAssertTrue(
                    RecognizedText.showsWhole(value, in: reading.text), "'\(value)' is cut: '\(reading.text ?? "")'"
                )
            }
        }
        var issues: [String] = []
        try app.performAccessibilityAudit(for: [.dynamicType, .textClipped]) { issue in
            if issue.element == nil { return true }
            // The system bar and floating tools are not this page's.
            let id = issue.element?.identifier ?? "unidentified"
            guard issue.element == nil || id.hasPrefix("fst.rankings.") || id.hasPrefix("fst.full-rankings.") else { return true }
            issues.append("\(id) '\(issue.element?.label ?? "")': \(issue.compactDescription) \(issue.detailedDescription)")
            return true
        }
        XCTAssertEqual(issues, [])
    }

    // MARK: Band Rankings

    /// Band Rankings shows its ranked count, rows and the floating pager bar with the
    /// band-size switcher, every control a 44 pt target.
    @MainActor
    func testBandRankingsBarIsAccessible() throws {
        let app = launch(route: "bandRankings:Band_Duets")
        XCTAssertTrue(element("fst.band-rankings.ranked-count", in: app).waitForExistence(timeout: FestivalApp.budget(20)))
        let menu = app.buttons["fst.band-rankings.band-type-menu"]
        XCTAssertTrue(menu.exists, "band-size menu missing")
        assertTarget(menu, "band-size menu")
        XCTAssertEqual(menu.label, "Band size")
        let info = element("fst.band-rankings.page-info", in: app)
        XCTAssertTrue(info.exists)
        XCTAssertEqual(info.label, "Page")
        for step in ["first", "previous", "next", "last"] {
            let button = app.buttons["fst.band-rankings.page-\(step)"]
            assertTarget(button, "\(step) button")
            XCTAssertFalse(button.frame.intersects(menu.frame), "\(step) shares its touch area with the band size menu")
        }
    }
}
