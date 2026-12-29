import XCTest

// MARK: - Duo deep-scroll reflow

/// The same mounted page survives Duo unfolded ↔ book reflow deep in each canonical
/// scroll container. Loopback fixtures only; pose changes use the simulator's real hinge.
final class DuoScrollReflowJourneyTests: XCTestCase {
    private struct Scroll: Codable {
        let identifier: String
        let scrollIdentityRetained: Bool
        let dataSourceIdentityRetained: Bool?
        let ownerIdentityRetained: Bool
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
        let clamped: Bool
        let gestureInterrupted: Bool
        let dataChanged: Bool
        let anchorMissing: Bool
    }

    private struct Report: Codable {
        let state: String
        let generation: Int
        let from: String
        let to: String
        let scrolls: [Scroll]
        let scrollsBefore: Int
        let scrollsRetained: Int
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    private struct Destination {
        let name: String
        let tab: String
        let route: String?
        let extras: [String: String]
        let scrollIdentifiers: [String]
        let swipes: Int
        let selectedProfile: Bool
        let requireOverflow: Bool
        /// Looks for the scroller in the split's trailing pane, whose page can share its
        /// scroller identifier with the page beside it.
        let inTrailingPane: Bool
        /// Scrolls by short exact drags instead of flicks, to stop short of a page's end.
        /// Each pose has its own page length, so a place at the very end has to move.
        let drags: Bool

        init(
            _ name: String, tab: String, route: String? = nil, extras: [String: String] = [:],
            scrolls: [String], swipes: Int = 5, profile: Bool = false, overflow: Bool = true,
            trailingPane: Bool = false, drags: Bool = false
        ) {
            self.name = name
            self.tab = tab
            self.route = route
            self.extras = extras
            self.scrollIdentifiers = scrolls
            self.swipes = swipes
            self.selectedProfile = profile
            self.requireOverflow = overflow
            self.inTrailingPane = trailingPane
            self.drags = drags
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
                scrolls: ["fst.song-detail.scroll"], swipes: 2, drags: true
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
    func testSuggestionsKeepsItsDeepCollectionThroughReflow() throws {
        try verify(Destination("suggestions", tab: "suggestions", scrolls: ["fst.suggestions.list"], swipes: 3, profile: true), audit: true)
    }

    @MainActor
    func testCompeteAndRivalsReportOverflowHonestly() throws {
        for destination in [
            Destination(
                "compete", tab: "compete", route: "compete",
                scrolls: ["fst.rivals.page.scroll"], swipes: 5, profile: true
            ),
            Destination(
                "rivals", tab: "rivals", route: "rivals",
                scrolls: ["fst.rivals.page.scroll"], swipes: 5, profile: true
            ),
        ] {
            try verify(destination)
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
                scrolls: ["fst.settings.page.scroll"], swipes: 5, trailingPane: true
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
    #endif

    /// An ordinary iPad resize exercises the same registered event path without a Duo
    /// launch: the board virtualizes, changes width/columns, and then clamps at the end.
    @MainActor
    func testIPadDeepBoardKeepsLogicalRowAcrossWidthAndEndClamp() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires a resizable iPad window")
        // A page of rows fits a portrait window whole, which leaves no place to keep.
        XCUIDevice.shared.orientation = .landscapeLeft
        let fixtureURL = ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_TAB": "leaderboards",
            "FST_DEBUG_ROUTE": "fullRankings:Solo_Guitar",
            "FST_DEBUG_DUO_SCROLL_REFLOW": "1",
        ])
        app.launchArguments += ["-fst.accessibility.reduceMotion", "NO"]
        app.launch()
        defer { app.terminate() }

        try XCTSkipUnless(
            app.windows.firstMatch.frame.width > 800,
            "Requires the filled iPad simulator window"
        )
        let list = app.descendants(matching: .any)["fst.full-rankings.rows"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: FestivalApp.budget(25)))
        // A short exact drag stops between the top and the end, so the leading row must hold.
        let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.65))
        start.press(
            forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -160)),
            withVelocity: .slow, thenHoldForDuration: 0.3
        )
        let first = try leadingRow(in: list, app: app)
        let firstWindowWidth = app.windows.firstMatch.frame.width

        let probe = app.descendants(matching: .any)["fst.debug.duo-scroll-reflow"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 10))
        let generation = decodedReport(probe.value as? String)?.generation ?? 0
        defer { XCTAssertTrue(WindowResize.fill(app), "Did not restore the iPad window") }
        WindowResize.resize(app, toScreenFraction: 0.55)
        let narrowed = try XCTUnwrap(
            waitForWidthChange(probe: probe, generation: generation, app: app, from: firstWindowWidth),
            "Trace: \(probe.value ?? "none"), window \(app.windows.firstMatch.frame)"
        )
        assertIPadReport(narrowed, anchor: first.identifier)
        let narrowedElement = app.descendants(matching: .any)[first.accessibilityIdentifier].firstMatch
        XCTAssertTrue(narrowedElement.waitForExistence(timeout: 10))
        XCTAssertTrue(narrowedElement.isHittable, "The live row \(first.identifier) was recycled away")

        scrollDeep(list, times: 10)
        let last = app.buttons["fst.rankings.row.fixture-rank-25"]
        XCTAssertTrue(last.isHittable, "The board must rest at its end: \(last.frame)")
        let narrowWidth = app.windows.firstMatch.frame.width
        let narrowGeneration = narrowed.generation
        WindowResize.resize(app, toScreenFraction: 1)
        let widened = try XCTUnwrap(
            waitForWidthChange(probe: probe, generation: narrowGeneration, app: app, from: narrowWidth)
        )
        let scroll = try XCTUnwrap(widened.scrolls.first(where: {
            $0.identifier == "fst.full-rankings.rows"
        }))
        XCTAssertTrue(scroll.clamped, "A board resting at its end stays there (page-tools-and-nav-chrome R44)")
        XCTAssertTrue(last.isHittable, "The last row must stay clear of the pager: \(last.frame)")
        XCTAssertTrue(scroll.scrollIdentityRetained)
        XCTAssertEqual(scroll.dataSourceIdentityRetained, true)
        XCTAssertTrue(
            scroll.offsetDelta.isFinite && scroll.rangeDelta.isFinite,
            "The trace must report signed finite deltas"
        )
        var issues: [String] = []
        try app.performAccessibilityAudit(for: .all) { issue in
            // The audit guesses that an unnamed label may clip at larger text sizes;
            // `testFullRankingsGrowsAtAX5` reads this page's painted text there instead.
            if issue.auditType == .textClipped, issue.element == nil { return true }
            issues.append(issue.compactDescription)
            return true
        }
        XCTAssertTrue(issues.isEmpty, issues.joined(separator: " | "))
    }

    /// Width-only overview regrouping retains the live card container and its row/action
    /// subviews instead of replacing the whole card with a stable-looking empty shell.
    @MainActor
    func testIPadOverviewRetainsLiveCardRowsAcrossWidthReflow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires a resizable iPad window")
        // A page of rows fits a portrait window whole, which leaves no place to keep.
        XCUIDevice.shared.orientation = .landscapeLeft
        let fixtureURL = ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765"
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_STILL_BACKGROUND": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
            "FST_DEBUG_TAB": "leaderboards",
            "FST_DEBUG_DUO_SCROLL_REFLOW": "1",
        ])
        app.launchArguments += ["-fst.accessibility.reduceMotion", "NO"]
        app.launch()
        defer { app.terminate() }

        let list = app.descendants(matching: .any)["fst.leaderboards.list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: FestivalApp.budget(25)))
        scrollDeep(list, times: 3)
        let cards = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'fst.leaderboards.card.'")
        ).allElementsBoundByIndex.filter {
            $0.exists && $0.frame.maxY > list.frame.minY && $0.frame.minY < list.frame.maxY
        }.sorted { $0.frame.minY < $1.frame.minY }
        let card = try XCTUnwrap(cards.first, "No deep Leaderboards card is visible")
        let cardID = card.identifier
        // The leading card's first rows can sit above the visible area; follow one that is shown.
        let rows = card.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'fst.rankings.row.'")
        )
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        let row = try XCTUnwrap(rows.allElementsBoundByIndex.first(where: \.isHittable), "No row of \(cardID) is visible")
        let rowID = row.identifier
        XCTAssertTrue(row.label.contains("Fixture "), row.label)

        let probe = app.descendants(matching: .any)["fst.debug.duo-scroll-reflow"].firstMatch
        XCTAssertTrue(probe.waitForExistence(timeout: 10))
        let generation = decodedReport(probe.value as? String)?.generation ?? 0
        let width = app.windows.firstMatch.frame.width
        defer { XCTAssertTrue(WindowResize.fill(app), "Did not restore the iPad window") }
        WindowResize.resize(app, toScreenFraction: 0.55)
        let report = try XCTUnwrap(
            waitForWidthChange(probe: probe, generation: generation, app: app, from: width)
        )
        let scroll = try XCTUnwrap(report.scrolls.first {
            $0.identifier == "fst.leaderboards.list"
        })
        XCTAssertTrue(scroll.scrollIdentityRetained)
        XCTAssertTrue(scroll.ownerIdentityRetained)
        XCTAssertEqual(scroll.anchorViewIdentityRetained, true)
        XCTAssertFalse(scroll.anchorMissing)
        let retainedCard = app.descendants(matching: .any)[cardID].firstMatch
        XCTAssertTrue(retainedCard.waitForExistence(timeout: 10))
        let retainedRow = retainedCard.descendants(matching: .any)[rowID].firstMatch
        XCTAssertTrue(retainedRow.waitForExistence(timeout: 10))
        XCTAssertTrue(
            retainedRow.isHittable, "\(cardID) \(rowID) left the window: \(retainedRow.frame), \(scroll)"
        )
        XCTAssertTrue(retainedRow.label.contains("Fixture "), retainedRow.label)
    }

    // MARK: Journey

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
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
        app.launchArguments += ["-fst.accessibility.reduceMotion", "NO"]
        app.launch()
        defer { app.terminate() }

        // After a preceding journey restores the cover, target the new foreground scene, not the home screen.
        XCUIDevice.shared.orientation = .portrait
        hinge.angle = .pi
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
            let container = destination.inTrailingPane
                ? app.descendants(matching: .any)[SplitBandUITestSupport.paneID].firstMatch : app
            let list = container.descendants(matching: .any).matching(identifier: identifier).firstMatch
            XCTAssertTrue(
                list.waitForExistence(timeout: FestivalApp.budget(25)),
                "\(destination.name): missing \(identifier)"
            )
            if identifier == "fst.suggestions.list" {
                let row = list.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'fst.suggestions.row.'")).firstMatch
                XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 12) { row.exists && row.isHittable },
                              "Suggestions must show an accessible row before scrolling")
            }
            if identifier == "fst.suggestions.list" || destination.drags {
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.65))
                let end = start.withOffset(CGVector(dx: 0, dy: -220))
                for _ in 0..<destination.swipes {
                    start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
                }
            } else {
                for _ in 0..<destination.swipes where list.isHittable {
                    list.swipeUp()
                    Thread.sleep(forTimeInterval: 0.15)
                }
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
        let songList = exerciseTapAndBack ? lists.first : nil
        let flatRows = try songList.map(visibleSongPositions)
        hinge.angle = .pi / 2
        let opened = try waitForReport(
            in: probe, after: priorGeneration, from: "unfolded", to: "partiallyFolded"
        )
        capture(app: app, destination: destination, phase: "partial")
        write(opened, destination: destination, phase: "unfolded-to-partial")
        let partialRows = try songList.map(visibleSongPositions)
        if let flatRows, let partialRows {
            try assertVisibleSong(before: flatRows, after: partialRows)
        }

        let partialGeneration = opened.generation
        hinge.angle = .pi
        let returned = try waitForReport(in: probe, after: partialGeneration, from: "partiallyFolded", to: "unfolded")
        capture(app: app, destination: destination, phase: "unfolded-return")
        write(returned, destination: destination, phase: "partial-to-unfolded")
        let returnedRows = try songList.map(visibleSongPositions)
        if let partialRows, let returnedRows {
            try assertVisibleSong(before: partialRows, after: returnedRows)
        }

        let reports = [opened, returned]
        for report in reports {
            assertReport(report, destination: destination)
        }

        if audit {
            var issues: [String] = []
            try app.performAccessibilityAudit(for: .all) { issue in
                issues.append(issue.compactDescription)
                return true
            }
            XCTAssertTrue(issues.isEmpty, "\(destination.name): \(issues.joined(separator: " | "))")
        }
        if let flatRows, let partialRows, let returnedRows, let songList {
            // The audit can resize or recycle rows. Hit a retained row near the
            // current viewport centre, not one clipped behind the title bar.
            let current = try visibleSongPositions(songList)
            let middle = songList.frame.height / 2
            let id = try XCTUnwrap(current.sorted { abs($0.value - middle) < abs($1.value - middle) }.first {
                flatRows[$0.key] != nil && partialRows[$0.key] != nil && returnedRows[$0.key] != nil
                    && app.buttons[$0.key].isHittable
            }?.key, "No deep Songs row remained operable through the round trip")
            let row = app.buttons[id]
            row.tap()
            XCTAssertTrue(app.descendants(matching: .any)["fst.song-detail.scroll"].waitForExistence(timeout: 15))
            app.buttons["BackButton"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["fst.songs.list"].waitForExistence(timeout: 10))
        }
        return returnReports ? reports : []
    }

    /// Reads the actual accessible row positions independently of the in-app layout trace.
    @MainActor
    private func visibleSongPositions(_ list: XCUIElement) throws -> [String: CGFloat] {
        let tree = try list.snapshot()
        let viewport = tree.frame
        let rows = FestivalApp.nodes(in: tree) {
            $0.elementType == .button && $0.identifier.hasPrefix("fst.songs.row.")
                && viewport.intersects($0.frame)
        }
        var result: [String: CGFloat] = [:]
        for row in rows {
            result[row.identifier] = row.frame.minY - viewport.minY
        }
        return result
    }

    private func assertVisibleSong(before: [String: CGFloat], after: [String: CGFloat]) throws {
        // Choose from the old viewport alone. The layout's first intersecting item
        // may be hidden from accessibility underneath the sticky alphabet heading.
        let ordered = before.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value }
        XCTAssertFalse(ordered.isEmpty, "No accessible song was visible before the hinge moved")
        let (id, oldY) = try XCTUnwrap(ordered.dropFirst(ordered.count / 2).first)
        let newY = try XCTUnwrap(after[id], "\(id) is not visible after the hinge settled")
        XCTAssertEqual(oldY, newY, accuracy: 12, "The settled row moved within its actual page viewport")
    }

    @MainActor
    private func waitForReport(in probe: XCUIElement, after generation: Int, from: String, to: String) throws -> Report {
        var report: Report?
        _ = FeedbackJourney.waitUntil(timeout: 15) {
            guard let value = self.decodedReport(probe.value as? String),
                  value.state == "complete",
                  value.generation > generation,
                  value.from == from, value.to == to else { return false }
            report = value
            return true
        }
        return try XCTUnwrap(report, "No complete Duo scroll reflow report for \(from) -> \(to): \(probe.value as? String ?? "none")")
    }
    #endif

    private func decodedReport(_ raw: String?) -> Report? {
        guard let data = raw?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Report.self, from: data)
    }

    @MainActor
    private func scrollDeep(_ list: XCUIElement, times: Int) {
        for _ in 0..<times {
            list.swipeUp()
            Thread.sleep(forTimeInterval: 0.12)
        }
    }

    private struct RowAnchor {
        let identifier: String
        let accessibilityIdentifier: String
    }

    @MainActor
    private func leadingRow(in list: XCUIElement, app: XCUIApplication) throws -> RowAnchor {
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'fst.rankings.row.'")
        ).allElementsBoundByIndex.filter {
            $0.exists && $0.frame.minX >= list.frame.minX - 1 && $0.frame.maxX <= list.frame.maxX + 1
                && $0.frame.maxY > list.frame.minY && $0.frame.minY < list.frame.maxY && $0.isHittable
        }.sorted { $0.frame.minY < $1.frame.minY }
        let row = try XCTUnwrap(rows.first, "The virtualized board must retain a named visible row")
        let identifier = row.identifier
        let token = String(identifier.dropFirst("fst.rankings.row.".count))
        return RowAnchor(
            identifier: token,
            accessibilityIdentifier: identifier
        )
    }

    @MainActor
    private func waitForWidthChange(
        probe: XCUIElement, generation: Int, app: XCUIApplication, from width: CGFloat
    ) -> Report? {
        var report: Report?
        FeedbackJourney.waitUntil(timeout: 20) {
            guard abs(app.windows.firstMatch.frame.width - width) > 20,
                  let candidate = self.decodedReport(probe.value as? String),
                  candidate.state == "complete", candidate.generation > generation else { return false }
            report = candidate
            return true
        }
        XCTAssertNotNil(report, "No completed width reflow report followed \(width)")
        return report
    }

    @MainActor
    private func assertIPadReport(_ report: Report, anchor: String) {
        let scroll = try? XCTUnwrap(report.scrolls.first {
            $0.identifier == "fst.full-rankings.rows"
        })
        guard let scroll else {
            XCTFail("No registered Full Rankings scroller in report")
            return
        }
        XCTAssertEqual(scroll.anchor, "row:\(anchor)")
        XCTAssertEqual(scroll.scrollIdentityRetained, true)
        XCTAssertEqual(scroll.dataSourceIdentityRetained, true)
        XCTAssertFalse(scroll.gestureInterrupted)
        XCTAssertFalse(scroll.dataChanged)
        XCTAssertFalse(scroll.anchorMissing)
        if let after = scroll.anchorYAfter {
            XCTAssertLessThanOrEqual(abs(after - scroll.anchorYBefore), 12)
        }
        XCTAssertFalse(scroll.clamped)
        XCTAssertGreaterThan(scroll.layoutSamples, 0)
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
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
                "fst.songs.list", "fst.full-rankings.rows", "fst.suggestions.list",
                "fst.band-rankings.rows", "fst.song-leaderboard.rows",
                "fst.song-band-leaderboard.rows",
            ].contains(scroll.identifier)
            XCTAssertTrue(scroll.scrollIdentityRetained, "\(destination.name): \(scroll.identifier) was remounted")
            XCTAssertTrue(
                scroll.ownerIdentityRetained,
                "\(destination.name): \(scroll.identifier) owner was no longer visible"
            )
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
            XCTAssertGreaterThan(scroll.layoutSamples, 0, "\(destination.name): no completed layout event sampled")
            if !virtualized, let retained = scroll.anchorViewIdentityRetained {
                XCTAssertTrue(retained, "\(destination.name): \(anchor) view identity changed")
            }
        }
        XCTAssertEqual(report.scrollsRetained, report.scrollsBefore, "\(destination.name): a registered scroller was lost")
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
    #endif
}
