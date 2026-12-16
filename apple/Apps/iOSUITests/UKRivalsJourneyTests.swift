import XCTest

/// The Rivals, Compete and Suggestions pages in the UIKit port (`UIKit/Features/Rivals`):
/// identifiers, element types, 44 pt targets, Dynamic Type growth at AX5 and a scoped audit.
/// Every test runs on both apps (the page contract is the SwiftUI one), so a port difference
/// fails on one app only. Fixture: `tools/mock_service.py` as `fixture-riv`.
///
/// Run with `python3 tools/ios_sim.py uitest --app uikit --only UKRivalsJourneyTests`.
final class UKRivalsJourneyTests: XCTestCase {
    private static let instrumentKeys = [
        "fst.settings.showLead", "fst.settings.showBass", "fst.settings.showDrums",
        "fst.settings.showVocals", "fst.settings.showProLead", "fst.settings.showProBass",
        "fst.settings.showKaraoke", "fst.settings.showProCymbals", "fst.settings.showProDrums",
    ]
    private static let shownKeys: Set<String> = ["fst.settings.showLead", "fst.settings.showBass"]

    override func setUp() {
        continueAfterFailure = false
    }

    // MARK: - Helpers

    @MainActor
    private func launch(
        _ env: [String: String], contentSize: String? = nil, duoWindow: String? = nil,
        reduceMotion: Bool = false
    ) -> XCUIApplication {
        var environment = [
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-riv:Fixture Riv",
        ]
        environment.merge(env) { $1 }
        if let duoWindow {
            environment["FST_DEBUG_DUO_WINDOW_REMOTE"] = "1"
            environment["FST_DEBUG_DUO_WINDOW"] = duoWindow
        }
        let app = FestivalApp.makeApp(environment)
        if let contentSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", contentSize]
        }
        if reduceMotion {
            app.launchArguments += ["-fst.accessibility.reduceMotion", "YES"]
        }
        for key in Self.instrumentKeys {
            app.launchArguments += ["-\(key)", Self.shownKeys.contains(key) ? "YES" : "NO"]
        }
        app.launch()
        return app
    }

    private static let ax5 = UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue

    #if FST_UIKIT_PORT
    /// Rival Detail's View Profile must leave the accessibility tree when returning to Lead
    /// Rivals while Quick Links swaps cleanly to Lead Rivals' Ahead/Behind sections.
    @MainActor
    func testRivalDetailBackClearsPageTools() throws {
        try checkRivalDetailBackClearsPageTools(largeText: false)
    }

    /// The same navigation at AX5 and with the app's Reduce Motion preference enabled.
    @MainActor
    func testRivalDetailBackClearsPageToolsAtAX5ReduceMotion() throws {
        try checkRivalDetailBackClearsPageTools(largeText: true)
    }

    /// Interactive edge-swipe back restores Rival Detail's tools when cancelled and clears
    /// View Profile while swapping Quick Links to Lead Rivals when completed.
    @MainActor
    func testRivalDetailEdgeSwipeCancelAndComplete() throws {
        let app = launch(["FST_DEBUG_ROUTE": "rivals"])
        defer { app.terminate() }
        let title = try openLeadRivalDetail(in: app)
        let profile = app.buttons["fst.rival-detail.view-profile"]
        let quickLinks = app.buttons["fst.quick-links.open"]
        try assertRivalDetailToolsAccessible(profile: profile, quickLinks: quickLinks, in: app)

        // Cancelled short edge swipe restores both buttons intact and >= 44 pt.
        let leftEdge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5))
        let shortDrag = app.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.5))
        leftEdge.press(forDuration: 0.05, thenDragTo: shortDrag, withVelocity: .slow, thenHoldForDuration: 0.05)
        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(quickLinks.waitForExistence(timeout: FestivalApp.budget(10)))
        try assertRivalDetailToolsAccessible(profile: profile, quickLinks: quickLinks, in: app)

        // Completed edge swipe pops back to Lead Rivals: View Profile clears and Quick Links
        // swaps to Lead Rivals' Ahead/Behind menu.
        let fullDrag = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5))
        leftEdge.press(forDuration: 0.05, thenDragTo: fullDrag, withVelocity: .default, thenHoldForDuration: 0)
        try assertReturnedToLeadRivals(title: title, profile: profile, quickLinks: quickLinks, in: app)
    }

    @MainActor
    private func openLeadRivalDetail(in app: XCUIApplication) throws -> XCUIElement {
        let hubLinks = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(hubLinks.waitForExistence(timeout: FestivalApp.budget(25)))
        hubLinks.tap()
        let instrument = FestivalApp.quickLinkRow("instrument-rivals", label: "Instrument Rivals", in: app)
        XCTAssertTrue(instrument.waitForExistence(timeout: FestivalApp.budget(10)))
        instrument.tap()
        let card = app.descendants(matching: .any)["fst.rivals.song-card.Solo_Guitar"]
        XCTAssertTrue(card.waitForExistence(timeout: FestivalApp.budget(25)))
        let viewAll = app.buttons["fst.rivals.song.Solo_Guitar.view-all"]
        let scroll = app.collectionViews["fst.rivals.page.scroll"]
        for _ in 0..<16 where !viewAll.isHittable {
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.65))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.35))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        XCTAssertTrue(viewAll.isHittable, "Lead Rivals' View All must be reachable")
        viewAll.tap()
        let title = app.descendants(matching: .any).matching(identifier: "fst.all-rivals.title").firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertEqual(title.label, "Lead Rivals")
        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "fst.all-rivals.row."
        )).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(20)))
        row.tap()
        return title
    }

    @MainActor
    private func assertRivalDetailToolsAccessible(
        profile: XCUIElement, quickLinks: XCUIElement, in app: XCUIApplication
    ) throws {
        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(quickLinks.waitForExistence(timeout: FestivalApp.budget(20)))
        for tool in [profile, quickLinks] {
            XCTAssertTrue(tool.isHittable)
            XCTAssertTrue(tool.isEnabled)
            XCTAssertFalse(tool.label.isEmpty)
            XCTAssertGreaterThanOrEqual(tool.frame.width, 44)
            XCTAssertGreaterThanOrEqual(tool.frame.height, 44)
        }
        XCTAssertEqual(profile.label, "View Profile")
        XCTAssertEqual(quickLinks.label, "Quick Links")
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .dynamicType, .textClipped]) {
            issue in
            !["fst.rival-detail.view-profile", "fst.quick-links.open"].contains(issue.element?.identifier ?? "")
        }
    }

    @MainActor
    private func assertReturnedToLeadRivals(
        title: XCUIElement, profile: XCUIElement, quickLinks: XCUIElement, in app: XCUIApplication
    ) throws {
        XCTAssertTrue(title.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertTrue(profile.waitForNonExistence(timeout: FestivalApp.budget(10)))
        XCTAssertFalse(profile.isHittable)
        XCTAssertTrue(quickLinks.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(quickLinks.isHittable)
        quickLinks.tap()
        let aheadLink = FestivalApp.quickLinkRow("ahead", label: "Ahead", in: app)
        XCTAssertTrue(aheadLink.waitForExistence(timeout: FestivalApp.budget(10)))
        aheadLink.tap()
    }

    @MainActor
    private func checkRivalDetailBackClearsPageTools(largeText: Bool) throws {
        let app = launch(
            ["FST_DEBUG_ROUTE": "rivals"],
            contentSize: largeText ? Self.ax5 : nil,
            reduceMotion: largeText
        )
        defer { app.terminate() }
        let title = try openLeadRivalDetail(in: app)
        let profile = app.buttons["fst.rival-detail.view-profile"]
        let quickLinks = app.buttons["fst.quick-links.open"]
        try assertRivalDetailToolsAccessible(profile: profile, quickLinks: quickLinks, in: app)
        let railBack = app.buttons["BackButton"]
        (railBack.exists && railBack.isHittable ? railBack : app.navigationBars.buttons.firstMatch).tap()
        try assertReturnedToLeadRivals(title: title, profile: profile, quickLinks: quickLinks, in: app)
    }
    #endif

    // MARK: - All Rivals

    /// Both direction buckets share one collection cell each, and their Quick Links
    /// navigate between headings without changing the rows' spoken descriptions.
    @MainActor
    func testAllRivalsBucketsQuickLinksAndRowCopy() throws {
        let app = launch(["FST_DEBUG_ROUTE": "allRivals:song:Solo_Guitar"])
        let scroll = app.collectionViews["fst.rivals.page.scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: FestivalApp.budget(20)))
        let navTitle = app.navigationBars.descendants(matching: .any)["fst.all-rivals.title"]
        XCTAssertTrue(navTitle.waitForExistence(timeout: FestivalApp.budget(10)), "All Rivals title sits in the navigation bar")
        XCTAssertFalse(scroll.descendants(matching: .any)["fst.all-rivals.title"].exists, "No duplicate in-page title header")
        let aheadHeading = scroll.descendants(matching: .any)["fst.all-rivals.section.ahead"]
        XCTAssertTrue(aheadHeading.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertEqual(aheadHeading.label, "Ahead")
        let golfID = "fst.all-rivals.row.f1c749eb07c32578cfa3e59ec38c03a8"
        let echoID = "fst.all-rivals.row.f1c7f9da2f4c13b52437fac7ae3f9120"
        let golf = app.buttons[golfID]
        XCTAssertTrue(golf.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertEqual(golf.label, "Fixture Rival Golf, 128 songs ahead, 243 songs behind")
        let cell = scroll.cells.containing(.button, identifier: golfID).firstMatch
        XCTAssertTrue(cell.exists, "Ahead rows are hosted in one collection cell")
        XCTAssertTrue(cell.buttons[echoID].exists, "Multiple Ahead rows share that cell")

        let painted = RecognizedText.recognize(golf, label: "128 Ahead", frame: golf.frame).text ?? ""
        XCTAssertTrue(painted.contains("128 Ahead"), "Ahead chip: \(painted)")
        XCTAssertTrue(painted.contains("243 Behind"), "Behind chip: \(painted)")

        let open = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(open.waitForExistence(timeout: FestivalApp.budget(10)))
        open.tap()
        let aheadLink = FestivalApp.quickLinkRow("ahead", label: "Ahead", in: app)
        let behindLink = FestivalApp.quickLinkRow("behind", label: "Behind", in: app)
        XCTAssertTrue(aheadLink.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(behindLink.exists)
        XCTAssertLessThan(aheadLink.frame.minY, behindLink.frame.minY)
        behindLink.tap()
        let behindHeading = scroll.descendants(matching: .any)["fst.all-rivals.section.behind"]
        XCTAssertTrue(behindHeading.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertEqual(behindHeading.label, "Behind")
        XCTAssertTrue(behindHeading.isHittable, "Behind is visible after its Quick Link")
        let charlieID = "fst.all-rivals.row.f1c725ca7ae938ccd4c504e849839509"
        let bravoID = "fst.all-rivals.row.f1c71052e0052ae7143f3b3c750f2f49"
        let behindCell = scroll.cells.containing(.button, identifier: charlieID).firstMatch
        XCTAssertTrue(behindCell.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(behindCell.buttons[bravoID].exists, "Multiple Behind rows share that cell")
        open.tap()
        XCTAssertTrue(aheadLink.waitForExistence(timeout: FestivalApp.budget(10)))
        aheadLink.tap()
        XCTAssertTrue(aheadHeading.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(aheadHeading.isHittable, "Ahead is visible after its Quick Link")
    }
    // MARK: - Hub

    /// Every rival row is one button of at least 44 pt that speaks its name and both
    /// counts, and each card's View All Rivals is a button naming its card.
    @MainActor
    func testRivalsHubRowsAreButtonsWithSpokenCounts() throws {
        let app = launch(["FST_DEBUG_ROUTE": "rivals"])
        let songHeading = app.descendants(matching: .any)["fst.rivals.section.song-rivals"]
        XCTAssertTrue(
            songHeading.waitForExistence(timeout: FestivalApp.budget(20)),
            "Song Rivals is the first page section"
        )
        XCTAssertTrue(
            app.buttons["fst.quick-links.open"].waitForExistence(
                timeout: FestivalApp.budget(10)
            ),
            "the offscreen sections remain in Quick Links"
        )
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.rivals.row.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(20)), "rival rows are buttons")
        XCTAssertTrue(row.label.contains(" songs ahead, "), "a row speaks both counts: \(row.label)")
        XCTAssertTrue(row.label.hasSuffix(" songs behind"), row.label)
        XCTAssertGreaterThanOrEqual(row.frame.height, 44, "a rival row is at least 44 pt tall: \(row.frame)")
        let viewAll = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "View All Rivals, ")).firstMatch
        XCTAssertTrue(viewAll.waitForExistence(timeout: FestivalApp.budget(10)), "View All Rivals names its card")
        // The six fixture rows in the first section use the native single-line text metric.
        // At the iPhone's default size their visual drift should be less than one point by row six.
        if app.windows.firstMatch.frame.width.rounded() == 402 {
            let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.rivals.row."))
                .allElementsBoundByIndex.filter { $0.frame.minY >= row.frame.minY && $0.frame.maxY <= viewAll.frame.minY }
                .sorted { $0.frame.minY < $1.frame.minY }
            XCTAssertEqual(rows.count, 6)
            let last = try XCTUnwrap(rows.last)
            XCTAssertEqual(last.frame.minY - row.frame.minY, 293.33, accuracy: 1)
        }
    }

    /// One page spinner owns the initial eligible reads; no section, card or Quick Links
    /// appears early, and no card spinner replaces it.
    @MainActor
    func testRivalsHubInitialLoadUsesOnePageGate() async throws {
        try await Self.setSongRivalsHold("hold")
        addTeardownBlock { try await Self.setSongRivalsHold("release") }
        let app = launch(["FST_DEBUG_ROUTE": "rivals"])
        let spinner = app.descendants(matching: .any)["fst.rivals.loading"]
        XCTAssertTrue(spinner.waitForExistence(timeout: FestivalApp.budget(5)), "the named page spinner opens")
        XCTAssertEqual(app.activityIndicators.count, 1, "one loading control owns the page")
        let songHeading = app.descendants(matching: .any)["fst.rivals.section.song-rivals"]
        let instrumentHeading = app.descendants(matching: .any)["fst.rivals.section.instrument-rivals"]
        let leaderboardHeading = app.descendants(matching: .any)["fst.rivals.section.leaderboard-rivals"]
        XCTAssertFalse(songHeading.exists, "sections wait for the first settle")
        XCTAssertFalse(instrumentHeading.exists)
        XCTAssertFalse(leaderboardHeading.exists)
        XCTAssertFalse(app.buttons["fst.quick-links.open"].exists, "Quick Links waits with the cards")
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.rivals.row."))
        XCTAssertFalse(rows.firstMatch.exists, "The covered hub must not expose a partially mounted row")

        try await Self.setSongRivalsHold("release")
        XCTAssertTrue(songHeading.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(
            app.buttons["fst.quick-links.open"].waitForExistence(
                timeout: FestivalApp.budget(10)
            ),
            "all settled sections appear in Quick Links"
        )
        XCTAssertTrue(spinner.waitForNonExistence(timeout: FestivalApp.budget(10)))
        XCTAssertEqual(app.activityIndicators.count, 0, "cards never replace the page spinner with local spinners")
        XCTAssertTrue(rows.firstMatch.exists)
        XCTAssertTrue(rows.firstMatch.label.contains(" songs ahead, "))
    }

    private static func fixtureEndpoint(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        var control = try XCTUnwrap(URLComponents(string: SongsUITestSupport.fixtureURL))
        try XCTSkipUnless(control.scheme == "http" && control.host == "127.0.0.1" && control.port != nil,
                          "The Rivals hold needs an owned loopback fixture")
        control.path = path
        control.queryItems = query.isEmpty ? nil : query
        return try XCTUnwrap(control.url)
    }

    private static func fixtureResponse<Value: Decodable>(
        _ type: Value.Type, path: String, query: [URLQueryItem] = []
    ) async throws -> Value {
        let request = URLRequest(url: try fixtureEndpoint(path, query: query), timeoutInterval: 5)
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try JSONDecoder().decode(type, from: data)
    }

    private static func setSongRivalsHold(_ phase: String, target: String = "initial") async throws {
        let result = try await fixtureResponse(
            [String: String].self, path: "/__fixture__/hold-song-rivals",
            query: [URLQueryItem(name: "phase", value: phase), URLQueryItem(name: "target", value: target)]
        )
        XCTAssertEqual(result["phase"], phase)
    }

    /// One failed scope keeps an inline Retry; retrying it uses the page gate instead of
    /// putting a spinner inside the card.
    @MainActor
    func testRivalsHubFailureRetryStaysScopedBehindThePageGate() async throws {
        let countsPath = "/__fixture__/rivals-retry-reads"
        let initial = try await Self.fixtureResponse([String: Int].self, path: countsPath)
        let app = launch([
            "FST_DEBUG_ROUTE": "rivals",
            "FST_DEBUG_PROFILE": "fixture-riv-503:Fixture Riv",
        ])
        let card = app.descendants(matching: .any)["fst.rivals.song-card.Solo_Guitar"]
        let retry = card.buttons["fst.service-status.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertGreaterThanOrEqual(
            app.descendants(matching: .any).matching(identifier: "fst.service-status.inline").count, 2
        )
        var expected = try await Self.fixtureResponse([String: Int].self, path: countsPath)
        XCTAssertEqual(expected["song:Solo_Guitar", default: 0], initial["song:Solo_Guitar", default: 0] + 1)
        expected["song:Solo_Guitar", default: 0] += 1
        try await Self.setSongRivalsHold("hold", target: "retry")
        addTeardownBlock { try await Self.setSongRivalsHold("release", target: "retry") }
        retry.tap()
        let spinner = app.descendants(matching: .any)["fst.rivals.loading"]
        XCTAssertTrue(
            spinner.waitForExistence(timeout: FestivalApp.budget(5)),
            "scoped Retry uses the canonical page gate"
        )
        XCTAssertEqual(app.activityIndicators.count, 1)
        XCTAssertFalse(retry.isHittable, "the failed card is not interactive behind the spinner")
        try await Self.setSongRivalsHold("release", target: "retry")
        XCTAssertTrue(
            retry.waitForExistence(timeout: FestivalApp.budget(20)),
            "the same failure returns as an inline card error"
        )
        XCTAssertTrue(spinner.waitForNonExistence(timeout: FestivalApp.budget(10)))
        XCTAssertEqual(app.activityIndicators.count, 0, "the failed cards still have no local spinners")
        let actual = try await Self.fixtureResponse([String: Int].self, path: countsPath)
        XCTAssertEqual(actual, expected, "Retry must not reissue Combo, Bass or Leaderboard reads")
    }

    /// The three section headings define Quick Links order after the gate reveals.
    @MainActor
    func testRivalsHubQuickLinksFollowSongInstrumentThenLeaderboardSections() throws {
        let app = launch(["FST_DEBUG_ROUTE": "rivals"])
        let scroll = app.collectionViews["fst.rivals.page.scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: FestivalApp.budget(20)))
        let songHeading = scroll.descendants(matching: .any)["fst.rivals.section.song-rivals"]
        XCTAssertTrue(songHeading.waitForExistence(timeout: FestivalApp.budget(20)))
        let songStart = songHeading.frame.minY
        let open = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(open.waitForExistence(timeout: FestivalApp.budget(20)))
        open.tap()
        let song = FestivalApp.quickLinkRow("song-rivals", label: "Song Rivals", in: app)
        let instrument = FestivalApp.quickLinkRow(
            "instrument-rivals", label: "Instrument Rivals", in: app
        )
        let leaderboard = FestivalApp.quickLinkRow(
            "leaderboard-rivals", label: "Leaderboard Rivals", in: app
        )
        XCTAssertTrue(song.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(instrument.exists)
        XCTAssertTrue(leaderboard.exists)
        XCTAssertLessThan(song.frame.minY, instrument.frame.minY)
        XCTAssertLessThan(instrument.frame.minY, leaderboard.frame.minY)
        let leaderHeading = scroll.descendants(matching: .any)["fst.rivals.section.leaderboard-rivals"]
        let leaderboardCard = scroll.descendants(
            matching: .any
        )["fst.rivals.leaderboard-card.Solo_Guitar"]
        XCTAssertFalse(
            leaderboardCard.isHittable,
            "Leaderboard Rivals is offscreen before its Quick Link jump"
        )
        leaderboard.tap()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            guard leaderHeading.exists else { return false }
            let frame = leaderHeading.frame
            let moved = !songHeading.exists || abs(songStart - songHeading.frame.minY) > 44
            return moved && frame.minY >= scroll.frame.minY && frame.maxY <= scroll.frame.maxY
        }, "Quick Links did not bring the Leaderboard Rivals heading into view")
        XCTAssertTrue(
            leaderboardCard.waitForExistence(timeout: FestivalApp.budget(10)),
            "Quick Links realizes the offscreen Leaderboard Rivals section"
        )
    }

    /// One drag cannot compress a retained section or stack its instrument cards.
    @MainActor
    func testRivalsHubScrollKeepsCardsSeparated() throws {
        let app = launch(["FST_DEBUG_ROUTE": "rivals"])
        let scroll = app.collectionViews["fst.rivals.page.scroll"]
        XCTAssertTrue(scroll.waitForExistence(timeout: FestivalApp.budget(20)))
        scroll.swipeUp()
        let heading = app.descendants(
            matching: .any
        )["fst.rivals.section.instrument-rivals"]
        XCTAssertTrue(heading.waitForExistence(timeout: FestivalApp.budget(10)))

        let cards = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ OR identifier BEGINSWITH %@",
                "fst.rivals.song-card.",
                "fst.rivals.leaderboard-card."
            )
        ).allElementsBoundByIndex.filter {
            $0.isHittable && $0.frame.intersects(scroll.frame)
        }
        XCTAssertGreaterThan(cards.count, 1)
        var frames: [CGRect] = []
        for card in cards {
            frames.append(card.frame)
        }
        frames.sort {
            $0.minY == $1.minY ? $0.minX < $1.minX : $0.minY < $1.minY
        }
        for (index, first) in frames.enumerated() {
            for second in frames.dropFirst(index + 1) {
                XCTAssertFalse(
                    first.intersects(second),
                    "Rivals cards overlap after scrolling: \(first) / \(second)"
                )
            }
        }
    }

    /// Instrument Rivals remains a single pinned heading while its cards move.
    @MainActor
    func testInstrumentRivalsHeadingStaysPinnedAtDefaultAndAX5() throws {
        for size in [UIContentSizeCategory.large.rawValue, Self.ax5] {
            let app = launch(["FST_DEBUG_ROUTE": "rivals"], contentSize: size)
            defer { app.terminate() }
            let quickLinks = app.buttons["fst.quick-links.open"]
            XCTAssertTrue(quickLinks.waitForExistence(timeout: FestivalApp.budget(20)))
            quickLinks.tap()
            let instrument = FestivalApp.quickLinkRow(
                "instrument-rivals", label: "Instrument Rivals", in: app
            )
            XCTAssertTrue(instrument.waitForExistence(timeout: FestivalApp.budget(10)))
            instrument.tap()
            let scroll = app.collectionViews["fst.rivals.page.scroll"]
            let heading = app.descendants(matching: .any)["fst.rivals.section.instrument-rivals"]
            XCTAssertTrue(heading.waitForExistence(timeout: FestivalApp.budget(15)))
            SongsUITestSupport.waitUntilFrameSettles(heading)
            let landing = XCTAttachment(screenshot: app.screenshot())
            landing.name = "rivals-instrument-quick-link-\(size)"
            landing.lifetime = .keepAlways
            add(landing)
            XCTAssertTrue(heading.isHittable, "Quick Links must reveal Instrument Rivals at \(size)")
            let initial = heading.frame
            let card = app.descendants(matching: .any)["fst.rivals.song-card.Solo_Guitar"]
            XCTAssertTrue(card.waitForExistence(timeout: FestivalApp.budget(10)))
            let cardY = card.frame.minY
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.65))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.55))
            start.press(forDuration: 0.1, thenDragTo: end)
            SongsUITestSupport.waitUntilFrameSettles(heading)
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.name = "rivals-instrument-pinned-\(size)"
            capture.lifetime = .keepAlways
            add(capture)
            XCTAssertLessThan(card.frame.minY, cardY - 5, "The cards did not scroll at \(size)")
            XCTAssertEqual(heading.frame.minY, initial.minY, accuracy: 1, "Heading did not pin at \(size)")
            XCTAssertEqual(heading.label, "Instrument Rivals")
            XCTAssertEqual(
                app.descendants(matching: .any).matching(identifier: "fst.rivals.section.instrument-rivals").count,
                1, "Duplicate Instrument Rivals headings at \(size)"
            )
            XCTAssertLessThanOrEqual(
                app.descendants(matching: .any).matching(identifier: "fst.rivals.section.song-rivals").count,
                1, "Duplicate Song Rivals headings at \(size)"
            )
        }
    }

    // MARK: - Find Rival

    /// Find Rival is a sheet with a labelled search field and the system Close in the bar.
    @MainActor
    func testFindRivalSheetHasLabelledFieldAndBarClose() throws {
        let app = launch(["FST_DEBUG_ROUTE": "rivals"])
        let find = app.buttons["fst.rivals.findRival"]
        XCTAssertTrue(find.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertEqual(find.label, "Find Rival")
        // Native rail controls report their glass, not their touch region.
        find.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: -20)).tap()
        let field = app.textFields["fst.rivals.findRival.search"]
        XCTAssertTrue(field.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertEqual(field.label, "Find Rival")
        let close = app.buttons["fst.rivals.findRival.close"]
        XCTAssertTrue(close.waitForExistence(timeout: FestivalApp.budget(10)), "Close remains a system bar button")
        XCTAssertEqual(close.label, "Close")
        XCTAssertTrue(app.staticTexts["Enter at least two characters to search for a rival."].exists)
    }

    /// Find Rival's direct form rows fade under the system bar while Close and the field stay reachable.
    @MainActor
    func testFindRivalResultsScrollUnderBarStayReachable() throws {
        let app = launch(["FST_DEBUG_ROUTE": "rivals"])
        defer { app.terminate() }
        let find = app.buttons["fst.rivals.findRival"]
        XCTAssertTrue(find.waitForExistence(timeout: FestivalApp.budget(20)))
        find.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: -20)).tap()
        let field = app.textFields["fst.rivals.findRival.search"]
        XCTAssertTrue(field.waitForExistence(timeout: FestivalApp.budget(10)))
        field.typeText("ab")
        let firstResult = app.buttons[
            "fst.rivals.findRival.result.fixture-rival-scroll-1"
        ]
        XCTAssertTrue(firstResult.waitForExistence(timeout: FestivalApp.budget(15)))
        let form = app.collectionViews["fst.rivals.findRival.form"]
        XCTAssertTrue(form.exists)
        form.swipeUp(velocity: .slow)

        let close = app.buttons["fst.rivals.findRival.close"]
        XCTAssertTrue(close.exists && close.isEnabled && close.isHittable)
        XCTAssertEqual(close.label, "Close")
        XCTAssertTrue(field.exists, "The visual-only row fade must keep the field in the tree")
        XCTAssertTrue(firstResult.exists, "The covered result remains a named element")

        let identifiers = [
            close.identifier,
            field.identifier,
            firstResult.identifier,
        ]
        let nodes = try FestivalApp.snapshotNodes(in: app) {
            identifiers.contains($0.identifier)
        }
        let order = nodes.map(\.identifier)
        for identifier in identifiers {
            XCTAssertTrue(order.contains(identifier), "Missing \(identifier) from the sheet order: \(order)")
        }
        XCTAssertLessThan(
            try XCTUnwrap(order.firstIndex(of: close.identifier)),
            try XCTUnwrap(order.firstIndex(of: field.identifier)),
            "Close remains before form content: \(order)"
        )
        try app.performAccessibilityAudit(
            for: [.hitRegion, .dynamicType, .textClipped, .sufficientElementDescription]
        ) { issue in
            let identifier = issue.element?.identifier ?? ""
            let ours = identifier == close.identifier
                || identifier.hasPrefix("fst.rivals.findRival.")
            return !ours
        }
        SongsUITestSupport.record(app, name: "find-rival-scrolled-under-bar")
    }

    // MARK: - Comparison

    /// Rank pills use separate lines when they would crowd the delta badge. The comparison
    /// stays one named button and its row ends before the folded rail.
    @MainActor
    func testCompactRivalSongPillsLeaveRoomForDelta() throws {
        let app = launch([
            "FST_DEBUG_ROUTE": "rivalDetail:f1c749eb07c32578cfa3e59ec38c03a8:song:Solo_Guitar",
            "FST_DEBUG_STILL_BACKGROUND": "1",
        ])
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Fixture Pulse, Lead, you rank 12")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(row.isHittable)
        XCTAssertTrue(row.label.contains("Fixture Rival Golf ranks 13, you lead"), row.label)
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        let lines = RecognizedText.lines(in: row.screenshot())
        let player = try XCTUnwrap(lines.first { $0.text.contains("#12 Fixture Riv") })
        let rival = try XCTUnwrap(lines.first { $0.text.contains("#13 Fixture Rival Golf") })
        XCTAssertLessThan(player.frame.maxY, rival.frame.minY, "the two standing pills need separate lines")
        let window = app.windows.firstMatch.frame
        if [window.width.rounded(), window.height.rounded()] == [466, 678] {
            let settings = app.buttons.matching(NSPredicate(format: "label == %@", "Settings")).allElementsBoundByIndex
            let rail = try XCTUnwrap(settings.first { $0.frame.midX > window.maxX - 80 && $0.frame.width > 0 })
            XCTAssertLessThanOrEqual(row.frame.maxX, rail.frame.minX)
        }
    }

#if FST_UIKIT_PORT
    /// Wide landscape pairs the same cards under full-width Song and Leaderboard headings;
    /// AX5 uses one readable column without changing their order.
    @MainActor
    func testWideRivalsCardsReflowAtAX5() throws {
        let originalOrientation = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = originalOrientation }
        XCUIDevice.shared.orientation = .landscapeLeft

        let regular = launch(
            ["FST_DEBUG_ROUTE": "rivals"],
            contentSize: UIContentSizeCategory.large.rawValue,
            duoWindow: "unfolded-landscape"
        )
        XCTAssertGreaterThan(regular.windows.firstMatch.frame.width, 850)
        assertCardColumns(regular, expected: 2, phase: "wide")
        regular.terminate()

        let accessible = launch(
            ["FST_DEBUG_ROUTE": "rivals"], contentSize: Self.ax5,
            duoWindow: "unfolded-landscape"
        )
        assertCardColumns(accessible, expected: 1, phase: "wide AX5")
    }

    /// The physical book fold keeps the AX5 card wholly on one display and restores the
    /// same one-column card when the hinge opens flat again.
    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    @MainActor
    func testPhysicalDuoRivalsCardsReflowAcrossHingeBothWaysAtAX5() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["FST_DUO_RIVALS_TEST"] == "1" else {
            throw XCTSkip("Opt in with TEST_RUNNER_FST_DUO_RIVALS_TEST=1 on a physical Duo model")
        }
        guard (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo") else {
            throw XCTSkip("The Rivals hinge journey requires an iPhone Duo simulator")
        }
        guard #available(iOS 27.3, *) else {
            throw XCTSkip("The Rivals hinge journey requires iOS 27.3")
        }

        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge, "The Duo simulator has no XCUIHinge")
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            hinge.angle = originalAngle
            device.orientation = originalOrientation
        }
        device.orientation = .portrait
        hinge.angle = .pi

        let app = launch(
            ["FST_DEBUG_ROUTE": "rivals"], contentSize: Self.ax5
        )
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(15)) {
            abs(hinge.angle - .pi) < 0.05 && window.frame.width > 900
                && app.descendants(matching: .any)["fst.rivals.section.song-rivals"].exists
        })
        let card = app.descendants(matching: .any)["fst.rivals.song-card.common"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: FestivalApp.budget(15)))
        SongsUITestSupport.waitUntilFrameSettles(card)
        let flat = card.frame

        hinge.angle = .pi / 2
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            abs(hinge.angle - .pi / 2) < 0.05
                && card.frame.width < flat.width * 0.7
        }, "AX5 card reflows from the flat page into one hinge side: \(card.frame)")
        let book = card.frame
        XCTAssertLessThan(book.width, flat.width * 0.7)
        XCTAssertTrue(
            book.maxX < window.frame.midX - 10 || book.minX > window.frame.midX + 10,
            "The AX5 card clears the active fold: \(book), window \(window.frame)"
        )
        try auditRivals(app, phase: "book")

        hinge.angle = .pi
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            abs(hinge.angle - .pi) < 0.05
                && abs(card.frame.width - flat.width) < 1
        }, "AX5 card returns to its flat width: \(card.frame), expected \(flat)")
        XCTAssertEqual(card.frame.minX, flat.minX, accuracy: 1)
        try auditRivals(app, phase: "flat return")
    }

    @MainActor
    private func auditRivals(_ app: XCUIApplication, phase: String) throws {
        var issues: [String] = []
        try app.performAccessibilityAudit(
            for: [.dynamicType, .textClipped, .hitRegion, .sufficientElementDescription, .contrast]
        ) { issue in
            guard let element = issue.element,
                  element.identifier.hasPrefix("fst.rivals.")
                    || element.label == "Song Rivals"
                    || element.label == "Instrument Rivals"
                    || element.label == "Leaderboard Rivals" else {
                return true
            }
            issues.append("\(element.identifier) '\(element.label)': \(issue.compactDescription)")
            return true
        }
        XCTAssertEqual(issues, [], "Rivals \(phase) accessibility")
    }
    #endif

    /// Assert the first row-major group and the independent second section.
    @MainActor
    private func assertCardColumns(_ app: XCUIApplication, expected: Int, phase: String) {
        let songCards = ["common", "combo"].map {
            app.descendants(matching: .any)["fst.rivals.song-card.\($0)"].firstMatch
        }
        let instrumentCards = ["Solo_Guitar", "Solo_Bass"].map {
            app.descendants(matching: .any)["fst.rivals.song-card.\($0)"].firstMatch
        }
        XCTAssertTrue(songCards.allSatisfy { $0.waitForExistence(timeout: FestivalApp.budget(15)) },
                      "\(phase): Song Rivals cards loaded")
        XCTAssertTrue(instrumentCards.allSatisfy { $0.waitForExistence(timeout: FestivalApp.budget(15)) },
                      "\(phase): Instrument Rivals cards loaded")
        let songHeading = app.descendants(matching: .any)["fst.rivals.section.song-rivals"]
        let instrumentHeading = app.descendants(matching: .any)["fst.rivals.section.instrument-rivals"]
        let leaderboardHeading = app.descendants(matching: .any)["fst.rivals.section.leaderboard-rivals"]
        XCTAssertTrue(leaderboardHeading.waitForExistence(timeout: FestivalApp.budget(10)))
        let songFrames = songCards.map(\.frame)
        let instrumentFrames = instrumentCards.map(\.frame)
        XCTAssertLessThanOrEqual(songHeading.frame.maxY, songFrames.map(\.minY).min()! + 1)
        XCTAssertGreaterThanOrEqual(
            instrumentHeading.frame.minY + 1, songFrames.map(\.maxY).max()!,
            "\(phase): Instrument Rivals follows Common and Combo cards"
        )
        XCTAssertLessThanOrEqual(
            instrumentHeading.frame.maxY, instrumentFrames.map(\.minY).min()! + 1
        )
        XCTAssertGreaterThanOrEqual(
            leaderboardHeading.frame.minY + 1, instrumentFrames.map(\.maxY).max()!,
            "\(phase): Leaderboard Rivals follows Instrument Rivals"
        )
        if expected == 2 {
            XCTAssertEqual(songFrames[0].minY, songFrames[1].minY, accuracy: 1)
            XCTAssertLessThan(songFrames[0].maxX, songFrames[1].minX)
            XCTAssertEqual(instrumentFrames[0].minY, instrumentFrames[1].minY, accuracy: 1)
            XCTAssertLessThan(instrumentFrames[0].maxX, instrumentFrames[1].minX)
        } else {
            XCTAssertGreaterThanOrEqual(songFrames[1].minY, songFrames[0].maxY - 1)
            XCTAssertGreaterThanOrEqual(
                instrumentFrames[1].minY, instrumentFrames[0].maxY - 1
            )
        }
    }
#endif

    // MARK: - Suggestions

    #if FST_UIKIT_PORT
    /// Suggestions tools become accessible only after the first result is ready.
    @MainActor
    func testSuggestionsFilterWaitsForFirstReveal() async throws {
        @Sendable func hold(_ phase: String) async throws {
            let result = try await Self.fixtureResponse(
                [String: String].self, path: "/__fixture__/hold-suggestions",
                query: [URLQueryItem(name: "phase", value: phase)]
            )
            XCTAssertEqual(result["phase"], phase)
        }
        try await hold("hold")
        addTeardownBlock { try await hold("release") }
        let app = launch(["FST_DEBUG_TAB": "suggestions"])
        defer { app.terminate() }
        let spinner = app.activityIndicators["fst.suggestions.loading"]
        XCTAssertTrue(spinner.waitForExistence(timeout: FestivalApp.budget(15)))
        let filter = app.buttons["fst.suggestions.filter-button"]
        XCTAssertFalse(filter.exists)
        XCTAssertFalse(filter.isHittable)
        try await hold("release")
        XCTAssertTrue(filter.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(filter.isHittable)
        XCTAssertFalse(filter.label.isEmpty)
        // UIKit's system bar reports its visual frame, not its full hit region.
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription]) { issue in
            issue.element?.identifier != "fst.suggestions.filter-button"
        }
    }
    #endif

    /// The filter sheet's switches carry their identifiers and are switches.
    @MainActor
    func testSuggestionsFilterSwitchesAreSwitches() throws {
        let app = launch(["FST_DEBUG_TAB": "suggestions"])
        let filter = app.buttons["fst.suggestions.filter-button"]
        XCTAssertTrue(filter.waitForExistence(timeout: FestivalApp.budget(25)))
        filter.tap()
        let toggle = app.switches["fst.suggestions.filter.instrument.Solo_Guitar"]
        XCTAssertTrue(toggle.waitForExistence(timeout: FestivalApp.budget(15)), "instrument toggles are switches")
        XCTAssertTrue(app.navigationBars.buttons["fst.suggestions.filter.done"].exists, "Close is a bar button")
        let form = app.collectionViews["fst.suggestions.filter.form"]
        let reset = app.buttons["fst.suggestions.filter.reset"]
        XCTAssertTrue(form.exists)
        for _ in 0..<8 where !reset.isHittable { form.swipeUp() }
        XCTAssertTrue(reset.isHittable, "Reset remains reachable below the filter sections")
        XCTAssertEqual(reset.label, "Reset Suggestion Filters")
    }

    // MARK: - Dynamic Type

    /// At AX5 a rival row still wraps its name and stacks its pills inside the screen.
    @MainActor
    func testRivalRowStaysOnScreenAtAX5() throws {
        let app = launch(["FST_DEBUG_ROUTE": "rivals"], contentSize: Self.ax5)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.rivals.row.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(25)))
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(row.frame.minX, window.minX - 0.5, "starts on screen: \(row.frame)")
        XCTAssertLessThanOrEqual(row.frame.maxX, window.maxX + 0.5, "ends on screen: \(row.frame)")
        XCTAssertGreaterThan(row.frame.height, 80, "the row grows with the text: \(row.frame)")
    }
}
