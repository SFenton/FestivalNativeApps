import XCTest

#if compiler(>=6.4.4) && targetEnvironment(simulator)
/// Checks the reader's actual on-screen place, independently of any app-reported anchor.
@MainActor
final class DuoFoldReadingPositionJourneyTests: XCTestCase {
    // MARK: - Scrolled pages

    /// The default fixture's two-row boards leave Compete too short to scroll this far.
    func testCompeteRetainsItsScrolledCardOnReturnToFlat() throws {
        try requireLargeRankings()
        try check(
            launch: ["FST_DEBUG_TAB": "compete", "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1"],
            scrollID: "fst.rivals.page.scroll", anchorID: "fst.compete.leaderboard-card.Solo_Bass"
        )
    }

    func testPlayerProfileRetainsItsScrolledCardOnReturnToFlat() throws {
        try check(
            launch: ["FST_DEBUG_TAB": "songs", "FST_DEBUG_ROUTE": "player:fixture-player-1",
                     "FST_DEBUG_PROFILE": "fixture-player-1:Fixture Player 1"],
            scrollID: "fst.player.available", anchorID: "fst.player.instrument.Solo_Bass"
        )
    }

    func testSongDetailRetainsItsScrolledChartOnReturnToFlat() throws {
        try check(
            launch: ["FST_DEBUG_TAB": "songs", "FST_DEBUG_SONG": "fixture-pulse", "FST_DEBUG_ANONYMOUS": "1"],
            scrollID: "fst.song-detail.scroll", anchorID: "fst.song-detail.card-header.Solo_Guitar"
        )
    }

    func testReversingTheFoldKeepsTheChartAndItsAccessibleAction() throws {
        try check(
            launch: ["FST_DEBUG_TAB": "songs", "FST_DEBUG_SONG": "fixture-pulse", "FST_DEBUG_ANONYMOUS": "1"],
            scrollID: "fst.song-detail.scroll", anchorID: "fst.song-detail.card-header.Solo_Guitar",
            reverseDuringFold: true
        )
    }

    // MARK: - Independent pane widths

    func testOpeningRivalDetailFitsTheLeadingCardsToTheirPaneAcrossAFold() throws {
        let app = try fixtureApp([
            "FST_DEBUG_TAB": "compete", "FST_DEBUG_ROUTE": "rivals", "FST_DEBUG_PROFILE": "fixture-riv:Fixture Riv",
        ])
        guard #available(iOS 27.3, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Requires the native simulator hinge")
        }
        let device = XCUIDevice.shared
        let angle = hinge.angle, orientation = device.orientation
        defer { device.orientation = orientation; hinge.angle = angle }
        device.orientation = .portrait
        hinge.angle = .pi
        app.launch()
        defer { app.terminate() }
        let row = app.buttons.matching(identifier: "fst.rivals.row.f1c749eb07c32578cfa3e59ec38c03a8").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(25)))
        if abs(hinge.angle - .pi) >= 0.02 { hinge.angle = .pi }
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 10) { abs(hinge.angle - .pi) < 0.02 })
        let hub = app.descendants(matching: .any)["fst.rivals.song-card.common"].firstMatch
        let instrument = app.descendants(matching: .any)["fst.rivals.song-card.Solo_Guitar"].firstMatch
        row.tap()
        let detail = app.descendants(matching: .any)[SplitBandUITestSupport.paneID].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        let flat = try settledFrame(of: instrument) { $0.minY >= hub.frame.maxY - 1 }
        XCTAssertLessThanOrEqual(flat.maxX, detail.frame.minX + 1, "The leading card extends into detail")
        hinge.angle = .pi / 2
        let book = try settledFrame(of: instrument) { $0.width > flat.width + 10 }
        XCTAssertGreaterThanOrEqual(book.minY, hub.frame.maxY - 1)
        hinge.angle = .pi
        let returned = try settledFrame(of: instrument) { abs($0.width - flat.width) < 2 }
        XCTAssertLessThanOrEqual(returned.maxX, detail.frame.minX + 1)
        XCTAssertTrue(app.buttons["fst.rival-detail.view-profile"].isHittable)
    }

    // MARK: - Fixture and measurements

    /// Skips, naming the command to run, unless the fixture serves full-length boards.
    private func requireLargeRankings() throws {
        let origin = try XCTUnwrap(
            ProcessInfo.processInfo.environment["FST_FIXTURE_URL"], "Set FST_FIXTURE_URL to the loopback fixture"
        )
        let url = try XCTUnwrap(URL(string: "\(origin)/__fixture__/health"))
        let done = expectation(description: "fixture options")
        nonisolated(unsafe) var large = false
        URLSession.shared.dataTask(with: url) { data, _, _ in
            let health = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            large = (health?["options"] as? [String: Any])?["largeRankings"] as? Bool ?? false
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 5)
        try XCTSkipUnless(large, "Start `mock_service.py --large-rankings`")
    }

    /// Restricts every journey to the owned loopback service.
    private func fixtureApp(_ launch: [String: String]) throws -> XCUIApplication {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["FST_DUO_SPLIT_TEST"] == "1", "Opt in on a real Duo simulator with loopback fixtures")
        let origin = try XCTUnwrap(env["FST_FIXTURE_URL"])
        let url = try XCTUnwrap(URL(string: origin))
        XCTAssertEqual(url.scheme, "http")
        XCTAssertEqual(url.host, "127.0.0.1")
        let app = FestivalApp.makeApp(launch.merging([
            "FST_API_BASE_URL": origin, "FST_DEBUG_FIRST_RUN": "off", "FST_DEBUG_WHATS_NEW": "off",
        ]) { _, fixture in fixture })
        app.launchArguments += ["-fst.accessibility.reduceMotion", "NO"]
        return app
    }

    /// Scrolls real fixture content and performs a flat-book-flat cycle in one foreground scene.
    private func check(launch: [String: String], scrollID: String, anchorID: String, reverseDuringFold: Bool = false) throws {
        let app = try fixtureApp(launch)
        guard #available(iOS 27.3, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Requires the native simulator hinge")
        }
        let device = XCUIDevice.shared
        let oldAngle = hinge.angle, oldOrientation = device.orientation
        defer { device.orientation = oldOrientation; hinge.angle = oldAngle }
        device.orientation = .portrait
        hinge.angle = .pi
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch
        if abs(hinge.angle - .pi) >= 0.02 { hinge.angle = .pi }
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 12) {
            window.frame.size == CGSize(width: 951, height: 669) && abs(hinge.angle - .pi) < 0.02
        })
        let anchor = app.descendants(matching: .any)[anchorID].firstMatch
        let list = app.descendants(matching: .any)[scrollID].firstMatch
        XCTAssertTrue(anchor.waitForExistence(timeout: FestivalApp.budget(25)))
        XCTAssertTrue(list.exists)
        let original = anchor.frame
        let start = list.coordinate(withNormalizedOffset: .init(dx: 0.47, dy: 0.72))
        let stop = list.coordinate(withNormalizedOffset: .init(dx: 0.47, dy: 0.34))
        start.press(forDuration: 0.12, thenDragTo: stop, withVelocity: .slow, thenHoldForDuration: 0.12)
        let flat = try settledFrame(of: anchor) { original.minY - $0.minY > 100 }
        let before = try anchor.snapshot()
        let scoreID = "fst.song-detail.preview-row.Solo_Guitar.fixture-player-1"
        let score = app.descendants(matching: .any)[scoreID].firstMatch
        let scoreBefore = reverseDuringFold ? try score.snapshot() : nil
        hinge.angle = .pi / 2
        if reverseDuringFold {
            // Reverse on the hinge, without an accessibility query that would wait for quiescence.
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
        } else {
            _ = try settledFrame(of: anchor) { abs($0.width - flat.width) > 8 && abs(hinge.angle - .pi / 2) < 0.05 }
        }
        hinge.angle = .pi
        let returned = try settledFrame(of: anchor) { abs(hinge.angle - .pi) < 0.05 && abs($0.width - flat.width) <= 2 }
        XCTAssertEqual(returned.minY, flat.minY, accuracy: 2,
                       "\(anchorID) lost its reading position on a geometry-only round trip")
        let after = try anchor.snapshot()
        XCTAssertEqual(after.label, before.label)
        XCTAssertEqual(after.elementType, before.elementType)
        XCTAssertTrue(window.frame.intersects(after.frame))
        if let scoreBefore {
            let scoreAfter = try score.snapshot()
            XCTAssertEqual(scoreAfter.label, scoreBefore.label)
            XCTAssertEqual(scoreAfter.elementType, scoreBefore.elementType)
            XCTAssertGreaterThanOrEqual(scoreAfter.frame.height, 44)
            XCTAssertTrue(score.isHittable)
            let nodes = try FestivalApp.snapshotNodes(in: list) {
                $0.identifier == anchorID || $0.identifier == scoreID
            }
            XCTAssertEqual(nodes.map(\.identifier), [anchorID, scoreID])
        }
    }

    /// Two equal rectangles inside the animation are not evidence that the final layout settled.
    private func settledFrame(of element: XCUIElement, matching matches: @escaping (CGRect) -> Bool) throws -> CGRect {
        var previous: CGRect?, since = Date(), result: CGRect?
        _ = FeedbackJourney.waitUntil(timeout: 12) {
            let frame = element.frame
            guard matches(frame) else { previous = nil; return false }
            if frame != previous { previous = frame; since = Date(); return false }
            if Date().timeIntervalSince(since) < 0.35 { return false }
            result = frame
            return true
        }
        return try XCTUnwrap(result, "\(element.identifier) did not settle in the requested pose; last frame \(element.frame)")
    }
}
#endif
