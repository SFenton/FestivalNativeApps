import XCTest
#if FST_UIKIT_PORT
import UIKit
#endif

/// Leaderboards overview, full rankings, band rankings and the Quick Links menu,
/// fixture-backed against `tools/mock_service.py`'s `/api/rankings/*` routes.
///
/// Hosted (macOS) snapshot coverage for card/row rendering and the
/// `QuickLinksController` logic lives in `LeaderboardsHostedTests.swift`; this
/// file covers real navigation and the native `Menu`-based Quick Links button
/// that only a device can drive.
final class LeaderboardsJourneyTests: XCTestCase {
    @MainActor
    private func fixtureApp() -> XCUIApplication {
        FestivalApp.makeApp([
            "FST_API_BASE_URL": "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": "leaderboards",
        ])
    }

#if FST_UIKIT_PORT
    /// A wide standalone overview uses two cards across at Large and stacks at
    /// AX5. Instrument Rankings always gives it one leading column. Back restores
    /// the standalone layout, and Quick Links can still jump to a section.
    @MainActor
    func testWideOverviewReflowsForRankingsSplitAndRestores() throws {
        try verifyOverviewReflow(at: .large, opaque: false)
    }

    /// The leading split remains readable in the largest text and opaque appearance.
    @MainActor
    func testWideOverviewSplitAtAX5WithReduceTransparency() throws {
        try verifyOverviewReflow(at: .accessibilityExtraExtraExtraLarge, opaque: true)
    }

    @MainActor
    private func verifyOverviewReflow(at size: UIContentSizeCategory, opaque: Bool) throws {
        continueAfterFailure = false
        let environment = [
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_TAB": "leaderboards",
        ]
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let device = XCUIDevice.shared
        let originalOrientation = device.orientation
        var restoreHinge: (() -> Void)?
        defer {
            restoreHinge?()
            device.orientation = originalOrientation
        }
        let isExpectedWindow: (XCUIElement) -> Bool
        if isPad {
            device.orientation = .landscapeLeft
            isExpectedWindow = { $0.frame.width > $0.frame.height }
        } else {
            #if compiler(>=6.4.4) && targetEnvironment(simulator)
            let test = ProcessInfo.processInfo.environment
            try XCTSkipUnless(
                test["FST_DUO_SPLIT_TEST"] == "1" && (test["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
                "Run on a filled iPad or opt in on a dedicated iPhone Duo"
            )
            guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
            let hinge = try XCTUnwrap(device.hinge)
            let originalAngle = hinge.angle
            restoreHinge = { hinge.angle = originalAngle }
            let angle: CGFloat = test["FST_DUO_OVERVIEW_BOOK_TEST"] == "1" ? .pi / 2 : .pi
            device.orientation = .portrait
            hinge.angle = angle
            isExpectedWindow = { window in
                abs(hinge.angle - angle) < 0.05 && window.frame.size == CGSize(width: 951, height: 669)
            }
            #else
            throw XCTSkip("Run on a filled iPad or a simulator with XCTest hinge support")
            #endif
        }
        let app = FestivalApp.makeApp(environment)
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", size.rawValue,
            "-fst.accessibility.lessTransparency", opaque ? "YES" : "NO",
        ]
        app.launch()
        defer { if app.state == .runningForeground { app.terminate() } }
        if isPad {
            XCTAssertTrue(WindowResize.fill(app), "Leaderboards needs a filled iPad window")
        }
        let window = app.windows.firstMatch
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(15)) { isExpectedWindow(window) },
                      "Expected a landscape inner display or filled iPad window, got \(window.frame)")
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: FestivalApp.budget(20)))

        let cardIDs = [
            "fst.leaderboards.card.Solo_Guitar",
            "fst.leaderboards.card.Solo_Bass",
            "fst.leaderboards.card.Solo_Drums",
        ]
        func cards() -> [XCUIElement] {
            cardIDs.map { app.descendants(matching: .any)[$0].firstMatch }
        }
        func waitForColumns(_ count: Int, phase: String) -> [CGRect] {
            let rendered = cards()
            XCTAssertTrue(
                FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
                    guard rendered.allSatisfy({ $0.exists && !$0.frame.isEmpty }) else { return false }
                    let frames = rendered.map(\.frame)
                    if count == 2 {
                        return abs(frames[0].minY - frames[1].minY) <= 1
                            && frames[0].maxX < frames[1].minX
                    }
                    return abs(frames[0].minX - frames[1].minX) <= 1
                        && frames[1].minY >= frames[0].maxY - 1
                        && frames[2].minY >= frames[1].maxY - 1
                },
                "\(phase): cards did not settle in \(count) column(s): \(rendered.map(\.frame))"
            )
            return rendered.map(\.frame)
        }
        func assertReadingOrder(_ phase: String) {
            guard let snapshot = try? app.snapshot() else {
                XCTFail("\(phase): no accessibility snapshot")
                return
            }
            let wanted = Set(cardIDs)
            var seen: Set<String> = []
            let order = FestivalApp.nodes(in: snapshot) {
                wanted.contains($0.identifier) && seen.insert($0.identifier).inserted
            }.map(\.identifier)
            XCTAssertEqual(order, cardIDs, "\(phase): Leaderboards cards keep row-major accessibility order")
        }

        let standaloneColumns = size.isAccessibilityCategory ? 1 : 2
        let standalone = waitForColumns(standaloneColumns, phase: "full width")
        assertReadingOrder("full width")
        let viewAll = app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
        XCTAssertTrue(viewAll.waitForExistence(timeout: FestivalApp.budget(15)))
        SongsUITestSupport.reveal(viewAll, in: app, scrollingUp: true)
        let quickLinks = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(quickLinks.waitForExistence(timeout: FestivalApp.budget(10)))

        viewAll.tap()
        let pane = SplitBandUITestSupport.element(app, SplitBandUITestSupport.paneID)
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
        XCTAssertTrue(pane.exists)
        let split = waitForColumns(1, phase: "rankings split")
        assertReadingOrder("rankings split")
        XCTAssertTrue(viewAll.isSelected, "View All remains the selected split route")
        XCTAssertLessThanOrEqual(split[0].maxX, pane.frame.minX,
                                 "the leading card must not extend into the board")

        var auditIssues: [String] = []
        try app.performAccessibilityAudit(for: [.dynamicType, .textClipped, .hitRegion]) { issue in
            guard let element = issue.element,
                  element.identifier.hasPrefix("fst.leaderboards.")
                    || element.identifier.hasPrefix("fst.rankings.row.") else {
                return true
            }
            auditIssues.append("\(element.identifier) '\(element.label)': \(issue.compactDescription)")
            return true
        }
        XCTAssertEqual(auditIssues, [], "split overview accessibility audit")

        let close = app.buttons[SplitBandUITestSupport.rootBackID]
        XCTAssertTrue(close.waitForExistence(timeout: FestivalApp.budget(10)))
        close.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: false))
        let restored = waitForColumns(standaloneColumns, phase: "split closed")
        assertReadingOrder("split closed")
        XCTAssertEqual(restored[0].width, standalone[0].width, accuracy: 1)
        XCTAssertFalse(viewAll.isSelected, "closing clears only the split selection")
        XCTAssertTrue(quickLinks.isHittable, "Quick Links survives close")
        quickLinks.tap()
        let drums = FestivalApp.quickLinkRow("instrument:Solo_Drums", label: "Drums", in: app)
        XCTAssertTrue(drums.waitForExistence(timeout: FestivalApp.budget(10)))
        drums.tap()
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: FestivalApp.budget(10)) {
            quickLinks.isHittable && quickLinks.value as? String == "Drums"
                && cards()[0].frame.minY < restored[0].minY - 40
        }, "the Quick Links jump must move the actual overview")
        let scrolled = XCTAttachment(screenshot: app.screenshot())
        scrolled.name = "leaderboards-scrolled-\(opaque ? "opaque-AX5" : "soft-Large")"
        scrolled.lifetime = .keepAlways
        add(scrolled)
    }
#endif

    /// A rankings row navigates to the player's profile (`fixture-player-1`, seeded
    /// by `mock_service.py`'s rankings roster to overlap `player-demo`).
    ///
    /// **Fixed bug:** `AccountRankingRow`'s own `fst.rankings.row.<accountId>`
    /// accessibility identifier used to never reach the actual accessibility tree —
    /// every row (and the "View All" link) under a card reported the *card's*
    /// identifier instead, because the card's `.accessibilityIdentifier` shadowed
    /// its children (a container needs `.accessibilityElement(children: .contain)`
    /// before an identifier of its own, or the identifier silently propagates to
    /// every descendant). `LeaderboardsScreen.swift`'s `instrumentCard`/`bandCard`
    /// now set `.contain` first, so the row's own identifier is reachable directly.
    ///
    /// `fixture-player-1` ranks #1 on every instrument in the fixture roster, so
    /// `fst.rankings.row.fixture-player-1` alone matches once per card; scope the
    /// query to the Solo Guitar card specifically (`.descendants` under its own
    /// now-reachable-but-still-present container identifier) rather than the page.
    @MainActor
    func testRankingRowNavigatesToPlayerProfile() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: 15))
        let card = app.descendants(matching: .any)
            .matching(identifier: "fst.leaderboards.card.Solo_Guitar").firstMatch
        let row = card.buttons["fst.rankings.row.fixture-player-1"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(identifier: "fst.player.available").firstMatch
                .waitForExistence(timeout: 15)
        )
    }

    /// "View All" on a band card reaches the paginated Band Rankings page.
    ///
    /// Band cards are the last three of twelve in a `LazyVStack`: they aren't
    /// constructed (or their rankings loaded) until scrolled near, so this scrolls
    /// down first rather than assuming `waitForExistence` alone will find them.
    /// Uses `viewAllLink`'s own per-card identifier
    /// (`fst.leaderboards.band-card.<type>.view-all`), now that the card container
    /// no longer shadows its children's identifiers (see the bug fix note above).
    @MainActor
    func testBandCardViewAllReachesBandRankings() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: 15))
        let viewAll = app.buttons["fst.leaderboards.band-card.Band_Duets.view-all"]
        for _ in 0..<15 where !viewAll.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(viewAll.waitForExistence(timeout: 10))
        XCTAssertEqual(viewAll.label, "View Full Leaderboard, Duos")
        viewAll.tap()
        XCTAssertTrue(app.navigationBars["Duos Rankings"].waitForExistence(timeout: 15))
        // Unlike the overview cards, `BandRankingsScreen` uses a plain `List` with no
        // extra ancestor identifier, so the row's own identifier is not shadowed here.
        XCTAssertTrue(app.buttons["fst.band-rankings.row.fixture-team-1"].waitForExistence(timeout: 15))
    }

    /// The Quick Links menu opens and lists every section with correct identifiers.
    @MainActor
    func testQuickLinksMenuOpensWithCorrectSectionIdentifiers() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: 15))
        let quickLinks = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(quickLinks.waitForExistence(timeout: 15))
        XCTAssertEqual(quickLinks.value as? String, "Lead", "Starts on the first section")
        quickLinks.tap()
        XCTAssertTrue(
            FestivalApp.quickLinkRow("instrument:Solo_Drums", label: "Drums", in: app).waitForExistence(timeout: 10)
        )
        XCTAssertTrue(FestivalApp.quickLinkRow("band:Band_Quad", label: "Quads", in: app).exists)
    }

    /// **Fixed bug:** jumping used to land on an *earlier* section than requested
    /// — confirmed for both a near jump (tapping "Drums", the third instrument,
    /// landed on "Bass", the second) and a far jump (tapping "Quads", the last of
    /// 12 cards, landed on "Duos", two cards earlier); see
    /// `testQuickLinksJumpToNeverVisibleFarSectionReachesTarget` below. Root cause:
    /// `QuickLinksContainerModifier.scroll`'s `withAnimation(...) { proxy.scrollTo }`
    /// completion handler ran `QuickLinksController.jumpDidSettle()` immediately,
    /// before the target section's `onGeometryChange` had republished its real,
    /// post-scroll frame — so `QuickLinkTracker.settle` read stale geometry and
    /// fell back to `QuickLinks.naturalActive` one section short. Fixed by
    /// `correctAndSettle`: a second, corrective `scrollTo` plus a couple of
    /// run-loop turns for the real frame to publish before calling `settle`.
    @MainActor
    func testQuickLinksJumpToNearbySectionReachesExactTarget() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: 15))
        let quickLinks = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(quickLinks.waitForExistence(timeout: 15))
        quickLinks.tap()
        let drumsItem = FestivalApp.quickLinkRow("instrument:Solo_Drums", label: "Drums", in: app)
        XCTAssertTrue(drumsItem.waitForExistence(timeout: 10))
        drumsItem.tap()
        XCTAssertTrue(quickLinks.waitForExistence(timeout: 10))
        XCTAssertEqual(quickLinks.value as? String, "Drums")
    }

    /// **Fixed bug:** the same "lands before the target" bug from
    /// `testQuickLinksJumpToNearbySectionReachesExactTarget`, magnified for a far,
    /// never-before-visible target: jumping straight from the top of the page to
    /// "Quads" (the last of 12 cards, its `LazyVStack` frame never previously
    /// measured) used to leave both the scroll position and the Quick Links
    /// button's reported active section on "Duos" (two cards earlier). See the fix
    /// description above (`QuickLinksContainerModifier.correctAndSettle`).
    @MainActor
    func testQuickLinksJumpToNeverVisibleFarSectionReachesTarget() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: 15))
        // The page is a spinner until every card has loaded (operator batch 6.41).
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(identifier: "fst.leaderboards.card.Solo_Guitar").firstMatch.waitForExistence(timeout: 20))
        let quickLinks = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(quickLinks.waitForExistence(timeout: 15))
        quickLinks.tap()
        let bandItem = FestivalApp.quickLinkRow("band:Band_Quad", label: "Quads", in: app)
        XCTAssertTrue(bandItem.waitForExistence(timeout: 10))
        bandItem.tap()
        XCTAssertTrue(quickLinks.waitForExistence(timeout: 10))
        XCTAssertEqual(quickLinks.value as? String, "Quads")
    }

    /// Gap #9/#10 (Lane PB): the Lead card's footer opens Full Rankings with
    /// the shared pinned pager (single fixture page, so
    /// every step is disabled) and the toolbar instrument menu, which switches boards.
    @MainActor
    func testViewAllCountOpensSharedPagerAndInstrumentSwitch() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: 15))
        let viewAll = app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
        XCTAssertTrue(viewAll.waitForExistence(timeout: 15))
        XCTAssertEqual(viewAll.label, "View Full Leaderboard, Lead")
        viewAll.tap()

        XCTAssertTrue(app.navigationBars["Lead Rankings"].waitForExistence(timeout: 15))
        let info = app.descendants(matching: .any)
            .matching(identifier: "fst.full-rankings.page-info").firstMatch
        XCTAssertTrue(info.waitForExistence(timeout: 15))
        XCTAssertEqual(info.value as? String, "1 of 1")
        for step in ["first", "previous", "next", "last"] {
            let button = app.buttons["fst.full-rankings.page-\(step)"]
            XCTAssertTrue(button.exists, step)
            XCTAssertFalse(button.isEnabled, step)
        }
        XCTAssertTrue(app.staticTexts["3 ranked players"].exists)

        let menu = app.buttons["fst.full-rankings.instrument-menu"]
        XCTAssertTrue(menu.isHittable)
        XCTAssertEqual(menu.value as? String, "Lead")
        menu.tap()
        let bass = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Bass'")).firstMatch
        XCTAssertTrue(bass.waitForExistence(timeout: 10))
        bass.tap()
        XCTAssertTrue(app.navigationBars["Bass Rankings"].waitForExistence(timeout: 15))
        XCTAssertTrue(info.waitForExistence(timeout: 15))
        XCTAssertEqual(info.value as? String, "1 of 1")
        XCTAssertTrue(app.buttons["fst.rankings.row.fixture-player-1"].waitForExistence(timeout: 15))
    }
}
