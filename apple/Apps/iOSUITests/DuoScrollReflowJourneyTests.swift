import XCTest

// MARK: - Duo deep-scroll reflow

/// The same mounted page survives Duo unfolded ↔ book reflow deep in each canonical
/// scroll container. Loopback fixtures only; pose changes use the simulator's real hinge.
final class DuoScrollReflowJourneyTests: XCTestCase {
    private struct Scroll: Codable {
        let identifier: String
        let scrollIdentityRetained: Bool
        let dataSourceIdentityRetained: Bool?
        let offsetBefore: Double
        let offsetAfter: Double
        let rangeBefore: Double
        let rangeAfter: Double
        let anchor: String?
        let anchorYBefore: Double
        let anchorYAfter: Double?
        let anchorDelta: Double?
        let anchorViewIdentityRetained: Bool?
        let offsetDelta: Double
        let rangeDelta: Double
        let layoutSamples: Int
        let restoreCount: Int
        let wasDeep: Bool
        let gestureInterrupted: Bool
        let dataChanged: Bool
        let anchorMissing: Bool
    }

    private struct Report: Codable {
        let state: String
        let generation: Int
        let from: String
        let to: String
        let preserve: Bool
        let scrolls: [Scroll]
        let controllersBefore: Int
        let controllersAfter: Int
        let controllersRetained: Int
    }

    private struct Destination {
        let name: String
        let tab: String
        let route: String?
        let extras: [String: String]
        let scrollIdentifiers: [String]
        let swipes: Int
        let selectedProfile: Bool
        let requireOverflow: Bool

        init(
            _ name: String, tab: String, route: String? = nil, extras: [String: String] = [:],
            scrolls: [String], swipes: Int = 5, profile: Bool = false, overflow: Bool = true
        ) {
            self.name = name
            self.tab = tab
            self.route = route
            self.extras = extras
            self.scrollIdentifiers = scrolls
            self.swipes = swipes
            self.selectedProfile = profile
            self.requireOverflow = overflow
        }
    }

    @MainActor
    func testSongsKeepsItsDeepLeadingRowAndNavigation() throws {
        try verify(
            Destination(
                "songs", tab: "songs", scrolls: ["fst.songs.list"], swipes: 8
            ),
            audit: true,
            exerciseTapAndBack: true
        )
    }

    @MainActor
    func testStandaloneRankingsAndBoardsKeepTheirDeepRows() throws {
        try verify(
            Destination(
                "full-rankings", tab: "leaderboards", route: "fullRankings:Solo_Guitar",
                scrolls: ["fst.full-rankings.rows"], swipes: 4
            )
        )
        try verify(
            Destination(
                "band-rankings", tab: "leaderboards", route: "bandRankings:Band_Duets",
                scrolls: ["fst.band-rankings.rows"], swipes: 4
            )
        )
        try verify(
            Destination(
                "song-board", tab: "songs",
                extras: ["FST_DEBUG_SONG": "fixture-pulse", "FST_DEBUG_SONG_INSTRUMENT": "Solo_Guitar"],
                scrolls: ["fst.song-leaderboard.rows"], swipes: 4
            )
        )
        try verify(
            Destination(
                "song-band-board", tab: "songs",
                extras: ["FST_DEBUG_SONG": "fixture-pulse", "FST_DEBUG_SONG_BAND": "Band_Duets"],
                scrolls: ["fst.song-band-leaderboard.rows"], swipes: 4
            )
        )
    }

    @MainActor
    func testLongSongAndPlayerDetailsKeepTheirDeepSections() throws {
        try verify(
            Destination(
                "song-detail", tab: "songs", extras: ["FST_DEBUG_SONG": "fixture-pulse"],
                scrolls: ["fst.song-detail.scroll"], swipes: 6
            )
        )
        try verify(
            Destination(
                "player-detail", tab: "leaderboards", route: "player:fixture-player-1",
                scrolls: ["fst.player.available"], swipes: 5
            )
        )
    }

    @MainActor
    func testCompeteSuggestionsAndRivalsReportOverflowHonestly() throws {
        for destination in [
            Destination(
                "compete", tab: "compete", route: "compete",
                scrolls: ["fst.rivals.page.scroll"], swipes: 5, profile: true
            ),
            Destination(
                "suggestions", tab: "suggestions", route: "suggestions",
                scrolls: ["fst.suggestions.collection"], swipes: 6, profile: true
            ),
            Destination(
                "rivals", tab: "rivals", route: "rivals",
                scrolls: ["fst.rivals.page.scroll"], swipes: 5, profile: true
            ),
        ] {
            try verify(destination, audit: destination.name == "suggestions")
        }
    }

    @MainActor
    func testSettingsAndStaticTopicKeepTheirLongContent() throws {
        try verify(
            Destination(
                "settings", tab: "settings", scrolls: ["fst.settings.page.scroll"], swipes: 6
            ),
            audit: true
        )
        try verify(
            Destination(
                "privacy-policy", tab: "settings", route: "settingsTopic:privacyPolicy",
                scrolls: ["fst.privacy-policy.content"], swipes: 5, overflow: false
            )
        )
    }

    @MainActor
    func testSplitPanesKeepIndependentOffsetsAndMountedControllers() throws {
        let destination = Destination(
            "leaderboards-split", tab: "leaderboards", route: "fullRankings:Solo_Guitar",
            scrolls: ["fst.leaderboards.list", "fst.full-rankings.rows"], swipes: 4
        )
        let reports = try verify(destination, returnReports: true)
        for report in reports {
            let retained = report.scrolls.filter(\.wasDeep).filter(\.scrollIdentityRetained)
            XCTAssertGreaterThanOrEqual(
                retained.count, 2, "The split must retain independent leading and trailing scrolls"
            )
        }
    }

    // MARK: Journey

    @MainActor
    @discardableResult
    private func verify(
        _ destination: Destination, audit: Bool = false, exerciseTapAndBack: Bool = false,
        returnReports: Bool = false
    ) throws -> [Report] {
        continueAfterFailure = false
        let fixtureURL = ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
        var environment = [
            "FST_API_BASE_URL": fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_TAB": destination.tab,
            "FST_DEBUG_DUO_SCROLL_REFLOW": "1",
            "FST_DEBUG_DUO_SCROLL_REFLOW_PRESERVE":
                ProcessInfo.processInfo.environment["FST_REFLOW_BASELINE"] == "1" ? "0" : "1",
        ]
        if destination.selectedProfile {
            environment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        }
        if let route = destination.route { environment["FST_DEBUG_ROUTE"] = route }
        environment.merge(destination.extras) { _, next in next }
        let app = FestivalApp.makeApp(environment)
        guard #available(iOS 27.3, *), let hinge = XCUIDevice.shared.hinge else {
            throw XCTSkip("Requires the real iPhone Duo simulator hinge.")
        }
        let originalAngle = hinge.angle
        let originalOrientation = XCUIDevice.shared.orientation
        defer {
            XCUIDevice.shared.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        XCUIDevice.shared.orientation = .portrait
        hinge.angle = .pi
        app.launchArguments += ["-fst.accessibility.reduceMotion", "NO"]
        app.launch()
        defer { app.terminate() }

        waitForDuoWindow(widthAtLeast: 900, in: app)
        let metadata = """
        window=\(app.windows.firstMatch.frame)
        hingeAngle=\(hinge.angle)
        systemReduceMotion=\(UIAccessibility.isReduceMotionEnabled)
        appReduceMotionLaunchOverride=false
        foreground=\(app.state == .runningForeground)
        """
        evidence(Data(metadata.utf8), destination: destination.name, name: "real-duo-meta.txt")
        XCTAssertFalse(UIAccessibility.isReduceMotionEnabled, "Requires system Reduce Motion off")
        XCTAssertEqual(app.state, .runningForeground, "The real Duo app must be foreground")

        var lists: [XCUIElement] = []
        for identifier in destination.scrollIdentifiers {
            let list = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
            XCTAssertTrue(
                list.waitForExistence(timeout: FestivalApp.budget(25)),
                "\(destination.name): missing \(identifier)"
            )
            for _ in 0..<destination.swipes where list.isHittable {
                list.swipeUp()
                Thread.sleep(forTimeInterval: 0.15)
            }
            Thread.sleep(forTimeInterval: 0.5)
            lists.append(list)
        }

        let probe = app.descendants(matching: .any)[
            "fst.debug.duo-scroll-reflow"
        ].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 10), "\(destination.name): trace missing")
        let priorGeneration = decodedReport(probe.value as? String)?.generation ?? 0
        capture(app: app, destination: destination, phase: "unfolded")
        hinge.angle = .pi / 2
        let opened = waitForReport(
            in: probe, after: priorGeneration, from: "unfolded", to: "partiallyFolded"
        )
        capture(app: app, destination: destination, phase: "partial")
        write(opened, destination: destination, phase: "unfolded-to-partial")

        let partialGeneration = opened.generation
        hinge.angle = .pi
        let returned = waitForReport(in: probe, after: partialGeneration, from: "partiallyFolded", to: "unfolded")
        capture(app: app, destination: destination, phase: "unfolded-return")
        write(returned, destination: destination, phase: "partial-to-unfolded")

        let reports = [opened, returned]
        if ProcessInfo.processInfo.environment["FST_REFLOW_BASELINE"] != "1" {
            for report in reports {
                assertReport(report, destination: destination)
            }
        } else {
            let deltas = reports.flatMap { report in
                report.scrolls.compactMap { scroll -> String? in
                    guard scroll.wasDeep, let after = scroll.anchorYAfter else { return nil }
                    return "\(scroll.identifier):\(after - scroll.anchorYBefore)"
                }
            }
            NSLog("Duo reflow baseline \(destination.name): \(deltas.joined(separator: ","))")
        }

        if audit {
            var issues: [String] = []
            try app.performAccessibilityAudit(for: .all) { issue in
                issues.append(issue.compactDescription)
                return true
            }
            XCTAssertTrue(issues.isEmpty, "\(destination.name): \(issues.joined(separator: " | "))")
        }
        if exerciseTapAndBack {
            let row = app.descendants(matching: .button).matching(
                NSPredicate(format: "identifier BEGINSWITH 'fst.songs.row.fixture-song-'")
            ).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "No retained deep Songs row is reachable")
            row.tap()
            XCTAssertTrue(app.descendants(matching: .any)["fst.song-detail.scroll"].waitForExistence(timeout: 15))
            app.buttons["BackButton"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["fst.songs.list"].waitForExistence(timeout: 10))
        }
        return returnReports ? reports : []
    }

    @MainActor
    private func waitForReport(in probe: XCUIElement, after generation: Int, from: String, to: String) -> Report {
        var report: Report?
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
            guard let value = self.decodedReport(probe.value as? String),
                  value.state == "complete",
                  value.generation > generation,
                  value.from == from, value.to == to else { return false }
            report = value
            return true
        }, "No complete Duo scroll reflow report for \(from) -> \(to): \(probe.value as? String ?? "none")")
        return report!
    }

    private func decodedReport(_ raw: String?) -> Report? {
        guard let data = raw?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Report.self, from: data)
    }

    @MainActor
    private func assertReport(_ report: Report, destination: Destination) {
        let expected = Set(destination.scrollIdentifiers)
        let reported = report.scrolls.filter { expected.contains($0.identifier) && $0.wasDeep }
        if destination.requireOverflow, destination.scrollIdentifiers.count == reported.count {
            XCTAssertGreaterThan(reported.count, 0, "\(destination.name): no deep scroll was captured")
        } else if destination.requireOverflow {
            XCTFail("\(destination.name): expected every owned scroll to overflow: \(report.scrolls)")
        }
        for scroll in reported {
            let virtualized = [
                "fst.songs.list", "fst.full-rankings.rows", "fst.suggestions.collection",
                "fst.band-rankings.rows", "fst.song-leaderboard.rows",
                "fst.song-band-leaderboard.rows",
            ].contains(scroll.identifier)
            XCTAssertTrue(scroll.scrollIdentityRetained, "\(destination.name): \(scroll.identifier) was remounted")
            if virtualized {
                XCTAssertEqual(
                    scroll.dataSourceIdentityRetained, true,
                    "\(destination.name): \(scroll.identifier) data source was not retained"
                )
            }
            XCTAssertFalse(scroll.gestureInterrupted, "\(destination.name): the test unexpectedly stole an active gesture")
            XCTAssertFalse(scroll.dataChanged, "\(destination.name): publication changed during the test")
            XCTAssertFalse(scroll.anchorMissing, "\(destination.name): \(scroll.anchor ?? "anchor") disappeared")
            XCTAssertNotNil(scroll.anchor, "\(destination.name): no semantic leading item")
            let anchor = scroll.anchor ?? "missing-anchor"
            let after = scroll.anchorYAfter
            XCTAssertNotNil(after, "\(destination.name): \(anchor) disappeared")
            if let after {
                XCTAssertLessThanOrEqual(
                    abs(after - scroll.anchorYBefore), 12,
                    "\(destination.name): \(anchor) moved from \(scroll.anchorYBefore) to \(after)"
                )
            }
            XCTAssertGreaterThan(scroll.layoutSamples, 0, "\(destination.name): no layout reflow sampled")
            if !virtualized, let retained = scroll.anchorViewIdentityRetained {
                XCTAssertTrue(retained, "\(destination.name): \(anchor) view identity changed")
            }
        }
        XCTAssertEqual(
            report.controllersRetained, report.controllersBefore,
            "\(destination.name): a mounted controller was rebuilt"
        )
        XCTAssertTrue(report.preserve, "\(destination.name): anchor preservation was disabled")
    }

    @MainActor
    private func waitForDuoWindow(widthAtLeast width: CGFloat, in app: XCUIApplication) {
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 12) {
            app.windows.firstMatch.frame.width >= width
        }, "The app did not enter the real unfolded Duo window")
    }

    @MainActor
    private func capture(app: XCUIApplication, destination: Destination, phase: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(destination.name)-\(phase)"
        attachment.lifetime = .keepAlways
        add(attachment)
        evidence(
            screenshot.pngRepresentation,
            destination: destination.name, name: "\(phase).png"
        )
    }

    private func write(_ report: Report, destination: Destination, phase: String) {
        guard let data = try? JSONEncoder().encode(report) else { return }
        evidence(data, destination: destination.name, name: "\(phase).json")
    }

    private func evidence(_ data: Data, destination: String, name: String) {
        guard let root = ProcessInfo.processInfo.environment["FST_REFLOW_EVIDENCE_DIR"], !root.isEmpty else {
            return
        }
        let directory = URL(fileURLWithPath: root, isDirectory: true)
            .appendingPathComponent(destination, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }
}
