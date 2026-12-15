import UIKit
import XCTest

/// Rivals/Compete navigation journeys, fixture-backed against
/// `tools/mock_service.py`'s Rivals/Compete/rankings routes (extended by this
/// lane: `/api/player/{id}/rivals/*`, `/api/player/{id}/leaderboard-rivals/*`
/// and `/api/rankings/{instrument}`; see `mock_service.py`'s `RIVAL_DISPLAY_NAMES`
/// and `_rivals_scenario` for the `-empty`/`-503` account-id scenario switch).
///
/// Hosted (macOS) snapshot coverage for every declared control state (loading,
/// loaded song/leaderboard tab, Common/Combo sections, empty, unavailable, Find
/// Rival search states, rival detail categories, rivalry ordering) lives in
/// `RivalsRenderTests.swift`/`CompeteRenderTests.swift`; this file covers only
/// what a real device navigation stack and native controls (`NSSegmentedControl`
/// has no iOS analog here — Rivals' Song/Leaderboard picker is a real
/// `UISegmentedControl` on device) can prove: taps actually pushing routes,
/// the Quick Links menu, Find Rival's real search-then-push, and `DebugLaunchRoute`
/// scope-carrying deep links.
final class RivalsJourneyTests: XCTestCase {
    @MainActor
    private func fixtureApp() -> XCUIApplication {
        FestivalApp.makeApp([
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_FIXTURE_URL"] ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_DEBUG_PROFILE": "fixture-riv:Fixture Riv",
        ])
    }

    // MARK: - Compete -> Rivals -> rival row -> All Rivals -> Rival Detail -> Rivalry

    /// A full drill-down: Compete tab, into the Rivals hub, "View All Rivals" on a
    /// per-instrument section, a row in All Rivals, then the purple "View All"
    /// below the first (non-empty) rivalry category (#321).
    @MainActor
    func testCompeteToRivalsToAllRivalsToDetailToRivalryDrillDown() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_TAB"] = "compete"
        app.launch()
        XCTAssertTrue(app.navigationBars["Compete"].waitForExistence(timeout: 15))

        // Drawer -> Rivals (Rivals is a drawer-reached pushed page, not a tab root;
        // see `.agents/controls/app-navigation/ios.md`).
        let drawerOpen = app.buttons["fst.shell.drawer.open"]
        XCTAssertTrue(drawerOpen.waitForExistence(timeout: 15))
        drawerOpen.tap()
        let rivalsItem = app.buttons["fst.shell.drawer.rivals"]
        XCTAssertTrue(rivalsItem.waitForExistence(timeout: 10))
        rivalsItem.tap()
        XCTAssertTrue(app.navigationBars["Rivals"].waitForExistence(timeout: 15))

        // The first "View All Rivals" row belongs to whichever section loaded
        // first (Common Rivals when 2+ instruments are visible, else the first
        // per-instrument section); either way it reaches `AllRivalsScreen`.
        // Spoken "View All Rivals, <card>" (view-all-cta R4).
        let viewAll = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "View All Rivals")).firstMatch
        XCTAssertTrue(viewAll.waitForExistence(timeout: 15))
        viewAll.tap()

        // A rival row in All Rivals pushes to Rival Detail.
        let allRivalsRow = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "fst.all-rivals.row."
        )).firstMatch
        XCTAssertTrue(allRivalsRow.waitForExistence(timeout: 15))
        allRivalsRow.tap()
        let viewProfile = app.buttons["fst.rival-detail.view-profile"]
        XCTAssertTrue(viewProfile.waitForExistence(timeout: 15))

        // "View All" under the first category (always "Closest Battles" when any
        // shared songs exist) reaches Rivalry; it speaks the label first, then the card.
        let categoryViewAll = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@", "fst.rival-detail.category.", ".view-all"
        )).firstMatch
        XCTAssertTrue(categoryViewAll.waitForExistence(timeout: 10))
        XCTAssertTrue(categoryViewAll.label.hasPrefix("View All, "))
        XCTAssertFalse(app.buttons["See All"].exists)
        let detailTitle = app.descendants(matching: .any)["fst.rival-detail.title"]
        // Common Rivals gives "Rivals", a per-instrument section "{Instrument} Rivals".
        XCTAssertTrue(detailTitle.exists && detailTitle.label.hasSuffix("Rivals") && detailTitle.label.contains(", "),
                      "Rival Detail is the rival's name over its Rivals list (#604): \(detailTitle.label)")
        categoryViewAll.tap()
        XCTAssertTrue(app.buttons["fst.rivalry.view-profile"].waitForExistence(timeout: 15))
        let rivalryTitle = app.descendants(matching: .any)["fst.rivalry.title"]
        XCTAssertTrue(rivalryTitle.label.hasPrefix("Closest Battles, "),
                      "Rivalry is the section over the rival's name (#604): \(rivalryTitle.label)")
    }

    // MARK: - Compete -> rival row (#369)

    /// A phone window (iPhone, the folded iPhone Duo) never splits: a rival row on
    /// Compete pushes Rival Detail full width with native depth Back (no split root Back), a
    /// category's View All pushes Rivalry on the same stack, and Back returns step by
    /// step to Compete. The split-capable layouts open the rival beside Compete instead
    /// (`IPadShellJourneyTests.testCompeteRivalOpensBesideCompete`).
    @MainActor
    func testCompeteRivalRowPushesFullPageOnPhone() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_TAB"] = "compete"
        app.launch()
        XCTAssertTrue(app.navigationBars["Compete"].waitForExistence(timeout: 15))
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.rivals.row."))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15), "Compete lists rivals")
        for _ in 0..<8 where !rows.allElementsBoundByIndex.contains(where: \.isHittable) {
            app.swipeUp()
        }
        let row = try XCTUnwrap(rows.allElementsBoundByIndex.first(where: \.isHittable), "an on-screen rival row")
        row.tap()
        XCTAssertTrue(app.buttons["fst.rival-detail.view-profile"].waitForExistence(timeout: 15), "Rival Detail opens")
        XCTAssertFalse(app.descendants(matching: .any)["fst.split.trailing"].exists, "no trailing pane on a phone")
        XCTAssertFalse(app.buttons["fst.split.close"].exists, "a pushed page has native depth Back")
        XCTAssertFalse(app.navigationBars["Compete"].exists, "Rival Detail covers Compete")
        let viewAll = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@", "fst.rival-detail.category.", ".view-all"
        )).firstMatch
        XCTAssertTrue(viewAll.waitForExistence(timeout: 15))
        viewAll.tap()
        XCTAssertTrue(app.buttons["fst.rivalry.view-profile"].waitForExistence(timeout: 15), "Rivalry opens")
        XCTAssertFalse(app.buttons["fst.split.close"].exists, "Rivalry has native depth Back")
        tapBack(app)
        XCTAssertTrue(app.buttons["fst.rival-detail.view-profile"].waitForExistence(timeout: 10), "Back to Rival Detail")
        tapBack(app)
        XCTAssertTrue(app.navigationBars["Compete"].waitForExistence(timeout: 10), "Back to Compete")
    }

    #if FST_UIKIT_PORT
    /// In a split-eligible window, All Rivals is Compete's trailing root and a row there
    /// adds Rival Detail to that actual trailing stack. Back therefore reveals All Rivals
    /// rather than resetting the trail to Compete.
    @MainActor
    func testCompeteAllRivalsKeepsTrailingStackDepth() throws {
        continueAfterFailure = false
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        defer { if isPad { XCUIDevice.shared.orientation = .portrait } }
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_ROUTE"] = "compete"
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipUnless(window.width >= 720 && window.width > window.height,
                          "Requires a split-eligible landscape iPad or unfolded Duo")

        let viewAll = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@",
                        "fst.rivals.", ".view-all")
        ).firstMatch
        for _ in 0..<12 where !viewAll.isHittable { app.swipeUp() }
        XCTAssertTrue(viewAll.waitForExistence(timeout: FestivalApp.budget(15)), "Compete lists View All Rivals")
        viewAll.tap()
        XCTAssertTrue(app.descendants(matching: .any)["fst.split.trailing"].waitForExistence(timeout: FestivalApp.budget(5)))

        let row = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "fst.all-rivals.row."
        )).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertTrue(row.label.contains(" songs ahead, "), "All Rivals rows retain their accessible count description")
        row.tap()
        XCTAssertTrue(app.buttons["fst.rival-detail.view-profile"].waitForExistence(timeout: FestivalApp.budget(15)))

        let systemBack = app.buttons["BackButton"]
        (systemBack.exists && systemBack.isHittable ? systemBack : app.navigationBars.buttons.firstMatch).tap()
        XCTAssertTrue(row.waitForExistence(timeout: FestivalApp.budget(10)),
                      "Back from the nested rival returns to the trailing All Rivals stack")
        XCTAssertTrue(app.descendants(matching: .any)["fst.split.trailing"].exists)
        XCTAssertTrue(app.navigationBars["Compete"].exists, "Compete remains the leading page")
    }
    #endif

    /// The system Back: in the iPhone Duo vertical bar when it has one, else the
    /// navigation bar's first button.
    @MainActor
    private func tapBack(_ app: XCUIApplication) {
        let bar = app.buttons["BackButton"]
        (bar.exists && bar.isHittable ? bar : app.navigationBars.buttons.firstMatch).tap()
    }

    // MARK: - Compete -> View Full Leaderboard (#36)

    /// Like the web's `CompetePage`, Compete has no "Leaderboards Overview" button;
    /// each instrument's "View Full Leaderboard" pushes that instrument's full board.
    @MainActor
    func testCompeteHasNoOverviewButtonAndViewFullLeaderboardPushesFullRankings() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_TAB"] = "compete"
        app.launch()
        XCTAssertTrue(app.navigationBars["Compete"].waitForExistence(timeout: 15))
        // The section's container identifier overrides this link's own in the
        // accessibility tree, so match the label; the first board is Lead.
        let viewFull = app.buttons["View Full Leaderboard"].firstMatch
        XCTAssertTrue(viewFull.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Leaderboards Overview"].exists)
        XCTAssertFalse(app.staticTexts["Leaderboards Overview"].exists)
        viewFull.tap()
        XCTAssertTrue(app.navigationBars["Lead Rankings"].waitForExistence(timeout: 15))
    }

    // MARK: - Quick Links

    /// Compete's Quick Links menu lists its two coarse sections ("Leaderboards",
    /// "Rivals") and jumping to one updates the active section.
    ///
    /// **Fixed bug (lane/bugfix, 2026-09-28):** tapping a `QuickLinksMenu` row
    /// other than the first used to activate the row *above* the one tapped —
    /// reproduced here (tapping `fst.quick-links.item.rivals`, the 2nd of 2 rows,
    /// activated "Leaderboards", the 1st) and on `RivalsScreen`. Root cause was in
    /// the shared `Common/QuickLinks/QuickLinksModifiers.swift`: the scroll
    /// animation's completion handler could fire before the target section's real,
    /// post-scroll frame had published, so `QuickLinkTracker.settle` read stale
    /// geometry and fell back to the previous section. Fixed by
    /// `QuickLinksContainerModifier.correctAndSettle`, which polls the target's
    /// frame until it stabilizes before settling — see that lane's commit for the
    /// full root-cause writeup. The polling loop below is kept (rather than a bare
    /// wait) since settling is still asynchronous, just now correct.
    @MainActor
    func testCompeteQuickLinksMenuListsBothSections() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_TAB"] = "compete"
        app.launch()
        XCTAssertTrue(app.navigationBars["Compete"].waitForExistence(timeout: 15))
        let quickLinks = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(quickLinks.waitForExistence(timeout: 15))
        let bar = app.navigationBars.firstMatch
        XCTAssertTrue(bar.buttons["fst.quick-links.open"].exists)
        XCTAssertLessThan(
            quickLinks.frame.maxX,
            bar.buttons["fst.shell.profile"].frame.minX - 4
        )
        quickLinks.tap()
        XCTAssertTrue(FestivalApp.quickLinkRow("leaderboards", label: "Leaderboards", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(FestivalApp.quickLinkRow("rivals", label: "Rivals", in: app).exists)
        FestivalApp.quickLinkRow("rivals", label: "Rivals", in: app).tap()
        var value = quickLinks.value as? String
        for _ in 0..<40 where value != "Rivals" {
            Thread.sleep(forTimeInterval: 0.1)
            value = quickLinks.value as? String
        }
        XCTAssertEqual(value, "Rivals")
    }

    // MARK: - Find Rival: search -> select

    /// Typing a search term in Find Rival, waiting for a real result, and
    /// selecting it pushes straight to that rival's detail.
    @MainActor
    func testFindRivalSearchThenSelectPushesToRivalDetail() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_ROUTE"] = "rivals"
        app.launch()
        XCTAssertTrue(app.navigationBars["Rivals"].waitForExistence(timeout: 15))
        let findRival = app.buttons["fst.rivals.findRival"]
        XCTAssertTrue(findRival.waitForExistence(timeout: 15))
        findRival.tap()
        let search = app.textFields["fst.rivals.findRival.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("Fixture")
        let result = app.buttons["fst.rivals.findRival.result.fixture-player-1"]
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        result.tap()
        XCTAssertTrue(app.buttons["fst.rival-detail.view-profile"].waitForExistence(timeout: 15))
    }

    // MARK: - Deep link with a carried `RivalScope`

    /// `DebugLaunchRoute`'s `rivalDetail:<id>:<scope>` opens directly into the
    /// scope-resolved detail — the same information a tapped row would carry,
    /// with no navigation bridge to re-stash it (see `RivalScope`).
    @MainActor
    func testDeepLinkIntoRivalDetailWithSongScope() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_ROUTE"] =
            "rivalDetail:f1c749eb07c32578cfa3e59ec38c03a8:song:Solo_Guitar"
        app.launch()
        XCTAssertTrue(app.buttons["fst.rival-detail.view-profile"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Closest Battles"].waitForExistence(timeout: 10))
    }

    // MARK: - Song comparison cards (#558, pattern rival-rows)

    /// At the largest accessibility size each Rival Detail song card is still one element
    /// reading the song, both ranks and who leads (colour is never the only signal), keeps a
    /// 44 pt target, and the audit finds no clipped text or small hit region in the cards
    /// now that their "#rank Name" pills wrap and the art column joins them.
    @MainActor
    func testRivalDetailSongCardsAreAccessibleAtAX5() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_ROUTE"] =
            "rivalDetail:f1c749eb07c32578cfa3e59ec38c03a8:song:Solo_Guitar"
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", ", you rank ")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: FestivalApp.budget(20)))
        XCTAssertTrue(
            card.label.hasSuffix(" leads") || card.label.hasSuffix("you lead") || card.label.hasSuffix(", tied"),
            "Card label must name who leads: \(card.label)"
        )
        XCTAssertTrue(card.label.contains(" ranks "), "Card label must read the rival's rank: \(card.label)")
        XCTAssertGreaterThanOrEqual(card.frame.height, 44)

        var open: [String] = []
        try app.performAccessibilityAudit(for: [.textClipped, .hitRegion]) { issue in
            guard let element = issue.element, element.label.contains(", you rank ") else { return true }
            open.append("\(issue.compactDescription): '\(element.label)' \(element.frame)")
            return true
        }
        XCTAssertEqual(open, [], "Rival song cards must not clip or shrink at AX5")
    }

    /// A `leaderboard:<instrument>:<rankBy>` scope also resolves directly.
    @MainActor
    func testDeepLinkIntoAllRivalsWithLeaderboardScope() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_ROUTE"] = "allRivals:leaderboard:Solo_Guitar:totalscore"
        app.launch()
        // `Instrument.lead.rawValue == "Solo_Guitar"`; `AllRivalsScreen`'s title
        // uses the instrument's display label ("Lead"), not its raw wire value.
        XCTAssertTrue(app.navigationBars["Lead Leaderboard Rivals"].waitForExistence(timeout: 15))
    }

    // MARK: - All Rivals title (#557)

    /// The icon-led navigation heading remains the only title at the top and after scrolling.
    @MainActor
    func testAllRivalsTitleLeadsTheListAndPinsAfterScroll() throws {
        continueAfterFailure = false
        try checkAllRivalsTitle(largeText: false)
        try checkAllRivalsTitle(largeText: true)
    }

    /// Open Lead Rivals and check its navigation title at the top and after scrolling.
    ///
    /// - Parameter largeText: Launch at the largest accessibility text size (AX5).
    @MainActor
    private func checkAllRivalsTitle(largeText: Bool) throws {
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_ROUTE"] = "allRivals:song:Solo_Guitar"
        if largeText {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ]
        }
        app.launch()
        defer { app.terminate() }
        let firstRow = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "fst.all-rivals.row."
        )).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: FestivalApp.budget(15)))
        let title = try assertBarTitle("fst.all-rivals.title", label: "Lead Rivals", in: app)
        XCTAssertLessThanOrEqual(title.frame.maxY, firstRow.frame.minY + 1, "The title reads before the rows")
        app.swipeUp()
        _ = try assertBarTitle("fst.all-rivals.title", label: "Lead Rivals", in: app)
        try auditTitleRegion(app, name: largeText ? "ax5 scrolled" : "default scrolled")
    }

    // MARK: - Rival page titles (#604)

    /// Rival Detail is titled with the rival's name over the decorative Lead icon and
    /// "Lead Rivals"; Rivalry with the section over the rival's name (owner, #604;
    /// page-tools-and-nav-chrome R23). Each title is one heading read title then subtitle,
    /// before the page's content and inside the bar at rest and after scrolling.
    @MainActor
    func testRivalPageTitlesNameTheRivalAndTheSection() throws {
        continueAfterFailure = false
        let pages: [(route: String, prefix: String, title: String, subtitle: String)] = [
            ("rivalDetail:f1c749eb07c32578cfa3e59ec38c03a8:song:Solo_Guitar", "fst.rival-detail",
             "Fixture Rival Golf", "Lead Rivals"),
            ("rivalry:f1c749eb07c32578cfa3e59ec38c03a8:closest_battles:song:Solo_Guitar", "fst.rivalry",
             "Closest Battles", "Fixture Rival Golf"),
        ]
        for page in pages {
            try checkRivalPageTitle(page, largeText: false)
            try checkRivalPageTitle(page, largeText: true)
        }
    }

    /// Open one Rival page and check its navigation title at the top and after scrolling.
    ///
    /// - Parameters:
    ///   - page: The debug route, identifier prefix and the expected title and subtitle.
    ///   - largeText: Launch at the largest accessibility text size (AX5).
    @MainActor
    private func checkRivalPageTitle(
        _ page: (route: String, prefix: String, title: String, subtitle: String), largeText: Bool
    ) throws {
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_ROUTE"] = page.route
        if largeText {
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ]
        }
        app.launch()
        defer { app.terminate() }
        let label = "\(page.title), \(page.subtitle)"
        let firstCard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", ", you rank ")).firstMatch
        XCTAssertTrue(firstCard.waitForExistence(timeout: FestivalApp.budget(15)))
        let title = try assertBarTitle("\(page.prefix).title", label: label, in: app)
        XCTAssertLessThanOrEqual(title.frame.maxY, firstCard.frame.minY + 1, "The title reads before the songs")
        let owned: Set<String> = ["\(page.prefix).title"]
        let texts: Set<String> = [page.title, page.subtitle, label]
        app.swipeUp()
        _ = try assertBarTitle("\(page.prefix).title", label: label, in: app)
        try auditTitleRegion(app, name: "\(page.prefix) scrolled", owned: owned, texts: texts)
    }

    /// Simulated vertical-bar poses retain one icon-led navigation heading after scrolling.
    @MainActor
    func testAllRivalsDuoVerticalBarKeepsSystemTitle() throws {
        continueAfterFailure = false
        for window in ["folded", "unfolded-landscape"] {
            let app = fixtureApp()
            app.launchEnvironment["FST_DEBUG_ROUTE"] = "allRivals:song:Solo_Guitar"
            app.launchEnvironment["FST_DEBUG_DUO_WINDOW_REMOTE"] = "1"
            app.launchEnvironment["FST_DEBUG_DUO_WINDOW"] = window
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ]
            app.launch()
            defer { app.terminate() }
            let readout = app.staticTexts["fst.shell.debug.duo-window"]
            let simulated = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@",
                                       "\(window) ", "chrome=verticalBar"),
                object: readout
            )
            XCTAssertEqual(XCTWaiter().wait(for: [simulated], timeout: FestivalApp.budget(15)), .completed,
                           "\(window): the app never simulated the vertical bar (\(readout.label))")
            _ = try assertBarTitle("fst.all-rivals.title", label: "Lead Rivals", in: app)
            app.swipeUp()
            _ = try assertBarTitle("fst.all-rivals.title", label: "Lead Rivals", in: app)
            try auditTitleRegion(app, name: "\(window) ax5")
        }
    }

    /// Assert the one accessible title is in the bar, not duplicated in the page.
    @MainActor
    private func assertBarTitle(
        _ identifier: String, label: String, in app: XCUIApplication
    ) throws -> XCUIElement {
        let titles = app.descendants(matching: .any).matching(identifier: identifier)
        let title = titles.firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: FestivalApp.budget(15)), identifier)
        XCTAssertEqual(title.label, label)
        let bar = app.navigationBars.firstMatch.frame
        XCTAssertTrue(bar.insetBy(dx: -1, dy: -1).contains(title.frame),
                      "\(identifier): title \(title.frame) is inside bar \(bar)")
        XCTAssertFalse(titles.allElementsBoundByIndex.contains {
            $0.exists && $0.frame.minY >= bar.maxY && $0.frame.height > 0
        }, "\(identifier): no identified title in content")
        let snapshot = try title.snapshot()
        let object = snapshot as AnyObject
        XCTAssertTrue(object.responds(to: NSSelectorFromString("traits")))
        let traits = try XCTUnwrap(object.value(forKey: "traits") as? NSNumber)
        XCTAssertNotEqual(traits.uint64Value & UIAccessibilityTraits.header.rawValue, 0)
        let duplicates = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
            .filter { $0.exists && $0.frame.minY >= bar.maxY && $0.frame.height > 0 }
        XCTAssertTrue(duplicates.isEmpty, "\(identifier): duplicate in content: \(duplicates.map(\.frame))")
        return title
    }

    /// Audit the title region; other regions have their own journeys.
    ///
    /// - Parameters:
    ///   - app: The page (All Rivals, Rival Detail or Rivalry).
    ///   - name: Names the audit pass.
    ///   - owned: Identifiers of the navigation title.
    ///   - texts: The title's own texts (title, subtitle and their combined label).
    @MainActor
    private func auditTitleRegion(
        _ app: XCUIApplication, name: String,
        owned: Set<String> = ["fst.all-rivals.title"],
        texts: Set<String> = ["Lead Rivals"]
    ) throws {
        var rejected: [String] = []
        var elsewhere: [String] = []
        let check: (XCUIAccessibilityAuditIssue) -> Bool = { issue in
            let element = issue.element.map {
                "\($0.elementType.rawValue) '\($0.identifier)' '\($0.label)' \($0.frame)"
            } ?? "no element"
            let description = "\(issue.compactDescription) [\(element)]"
            if let target = issue.element, owned.contains(target.identifier) || texts.contains(target.label) {
                let bar = app.navigationBars.firstMatch.frame
                if issue.auditType == .dynamicType, target.elementType == .staticText,
                   bar.insetBy(dx: 0, dy: -1).contains(target.frame) {
                    // The bar title is capped and offers the Large Content Viewer.
                    elsewhere.append("bar-capped title: \(description)")
                } else {
                    rejected.append(description)
                }
            } else {
                elsewhere.append(description)
            }
            return true
        }
        do {
            try app.performAccessibilityAudit(for: .all, check)
        } catch let error as NSError
            where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            rejected = []
            elsewhere = []
            try app.performAccessibilityAudit(for: .all, check)
        }
        XCTContext.runActivity(named: "\(name): outside the title \(elsewhere)") { _ in }
        XCTAssertTrue(rejected.isEmpty, "\(name): \(rejected)")
    }
}
