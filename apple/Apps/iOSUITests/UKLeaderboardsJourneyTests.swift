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
            "FST_API_BASE_URL": "http://127.0.0.1:8765",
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

    private func assertTarget(_ element: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(element.frame.height, 43.5, "\(name) is shorter than 44 pt", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.width, 43.5, "\(name) is narrower than 44 pt", file: file, line: line)
    }

    #if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
    // MARK: - Solo song board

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
        assertTarget(viewAll, "View all rankings")
        XCTAssertTrue(viewAll.label.hasPrefix("View all rankings"), "View all label \(viewAll.label)")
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
        XCTAssertTrue(element("fst.full-rankings.title", in: app).exists)
        let firstRow = app.buttons["fst.rankings.row.fixture-player-1"]
        let secondRow = app.buttons["fst.rankings.row.fixture-player-2"]
        XCTAssertTrue(firstRow.exists && secondRow.exists)
        XCTAssertEqual(secondRow.frame.minY - firstRow.frame.minY, 49, accuracy: 1.0 / 3.0,
                       "row pitch includes the 48 pt content and 1 pt separator")
    }

    /// At AX5 the rows stack and grow, nothing is clipped past the screen edges, and the
    /// scoped audit finds no Dynamic Type or clipped-text issues.
    @MainActor
    func testFullRankingsGrowsAtAX5() throws {
        let app = launch(route: "fullRankings:Solo_Guitar", size: Self.ax5)
        let row = app.buttons["fst.rankings.row.fixture-player-1"]
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(20)))
        let screen = app.windows.firstMatch.frame
        XCTAssertGreaterThan(row.frame.height, 80, "AX5 row did not grow: \(row.frame)")
        XCTAssertGreaterThanOrEqual(row.frame.minX, screen.minX - 0.5)
        XCTAssertLessThanOrEqual(row.frame.maxX, screen.maxX + 0.5)
        try app.performAccessibilityAudit(for: [.dynamicType, .textClipped]) { issue in
            // The system bar and floating tools are not this page's.
            guard let element = issue.element else { return false }
            return !element.identifier.hasPrefix("fst.rankings.") && !element.identifier.hasPrefix("fst.full-rankings.")
        }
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
