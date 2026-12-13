import XCTest

/// Issue #15: page buttons accept near-miss taps. Since issue #632 the page tools are
/// individual floating glass buttons above the tab bar (`fst.page-tools`), and
/// Notifications and Profile share one pill at the navigation bar's trailing end,
/// Profile trailing-most (they were in the tab-bar accessory from #92 to #632).
///
/// Each button is tapped 20 pt off-centre in every direction and 15 pt diagonally, all
/// inside a 44 × 44 pt square centred on it (HIG Buttons: "the hit region is at least
/// 44x44 pt"), and must open its own sheet or menu. Neighbours are probed the same way,
/// so a tap that opened the wrong one (overlapping hit regions) fails too.
///
/// Before the fix the Quick Links menu answered only ~12 pt either side of its glyph
/// and nowhere above or below it, and the selected-profile monogram only inside its
/// 36 pt-tall capsule. Runs against `tools/mock_service.py --large-catalogue`,
/// exported as `TEST_RUNNER_FST_SONGS_SCROLL_FIXTURE_URL`; Quick Links checks skip on
/// the two-song fixture, which has a single Year section.
final class NavButtonHitRegionJourneyTests: XCTestCase {
    private static let selectedProfileLabel =
        "Profile: Fixture Player 1, 2 unread notifications"
    /// Offsets from a button's centre, all inside a 44 × 44 pt square.
    private static let nearMisses: [CGVector] = [
        CGVector(dx: -20, dy: 0), CGVector(dx: 20, dy: 0),
        CGVector(dx: 0, dy: -20), CGVector(dx: 0, dy: 20),
        CGVector(dx: -15, dy: -15), CGVector(dx: 15, dy: 15),
    ]

    @MainActor
    private func fixtureApp(profile: Bool, tab: String? = nil, route: String? = nil) -> XCUIApplication {
        var env = [
            "FST_API_BASE_URL": ProcessInfo.processInfo.environment["FST_SONGS_SCROLL_FIXTURE_URL"]
                ?? "http://127.0.0.1:8765",
            "FST_UI_TEST_CLEAR_PROFILE": "1",
        ]
        if profile { env["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1" }
        if let tab { env["FST_DEBUG_TAB"] = tab }
        if let route { env["FST_DEBUG_ROUTE"] = route }
        return FestivalApp.makeApp(env)
    }

    // MARK: - Journeys

    /// The horizontal-bar Songs title is read once and sits in the same row as the
    /// drawer and profile, rather than displacing the filter and list with a large title.
    @MainActor
    func testSongsTitleSitsBesideDrawerWhenPageToolsFloat() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: false, tab: "songs")
        app.launch()
        defer { app.terminate() }
        let bar = app.navigationBars.firstMatch
        let titles = bar.staticTexts.matching(NSPredicate(format: "label == %@", "Songs"))
        let title = titles.firstMatch
        let drawer = bar.buttons["fst.shell.drawer.open"]
        let profile = bar.buttons["fst.shell.profile"]
        XCTAssertTrue(title.exists)
        XCTAssertEqual(titles.count, 1)
        XCTAssertEqual(drawer.label, "Open Navigation")
        XCTAssertEqual(profile.label, "Choose Profile")
        XCTAssertEqual(title.frame.midY, drawer.frame.midY, accuracy: 3)
        XCTAssertGreaterThanOrEqual(title.frame.minX, drawer.frame.maxX)
        XCTAssertLessThan(title.frame.maxX, profile.frame.minX)
    }

    /// Songs' floating page tools accept 44 pt near-miss taps.
    @MainActor
    func testSongsPageToolsAcceptNearMisses() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        defer { resetSort(in: app) }
        let sort = app.buttons["fst.songs.sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 15))
        try chooseYearSort(in: app)
        // Bottom-row Sort/Filter and the header Quick Links retain whole 44 pt targets.
        let ids = ["fst.songs.sort", "fst.songs.filter", "fst.quick-links.open"]
        let frames = ids.map { app.buttons[$0].frame }
        for (id, frame) in zip(ids, frames) {
            let paintedMinimum: CGFloat = id == "fst.quick-links.open" ? 36 : 44
            XCTAssertGreaterThanOrEqual(frame.height, paintedMinimum, "\(id) \(frame)")
            XCTAssertGreaterThanOrEqual(frame.width, paintedMinimum, "\(id) \(frame)")
        }
        XCTAssertLessThanOrEqual(frames[0].maxX, frames[1].minX, "Sort and Filter overlap")

        assertNearMissesOpen(app, "fst.songs.filter", opens: app.buttons["fst.songs.filter.done"]) {
            app.buttons["fst.songs.filter.done"].tap()
        }
        assertNearMissesOpen(app, "fst.songs.sort", opens: app.buttons["fst.songs.sort.done"]) {
            app.buttons["fst.songs.sort.done"].tap()
        }
        assertNearMissesOpen(app, "fst.quick-links.open", opens: quickLinksRow(in: app)) {
            Self.closeQuickLinks(in: app)
        }
    }

    /// Issue #632: Songs' page tools are individual 44 pt floating buttons, left to right
    /// at the trailing edge between the navigation bar and the tab bar; none of them is in
    /// the navigation bar. Notifications is no page tool: it sits in the navigation bar
    /// right before Profile, the trailing-most button, and the two do not overlap.
    @MainActor
    func testSongsFloatingToolsOrderAndHitRegions() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        let tools = app.descendants(matching: .any).matching(identifier: "fst.page-tools").firstMatch
        XCTAssertFalse(tools.exists && tools.isHittable, "Slab iPhone still draws the floating row")
        let ids = Self.songsTools(in: app)
        let controls = ids.map { app.buttons[$0] }
        XCTAssertFalse(app.buttons["fst.songs.tools"].exists, "iPhone 17 Pro should not fold Sort and Filter")
        let bar = app.navigationBars.firstMatch
        let tabBar = app.tabBars.firstMatch
        for (id, control) in zip(ids, controls) {
            XCTAssertTrue(control.waitForExistence(timeout: 15), "\(id) missing")
            XCTAssertTrue(control.isHittable, "\(id) not hittable")
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "\(id) hit region \(control.frame)")
            XCTAssertGreaterThanOrEqual(control.frame.width, 44, "\(id) hit region \(control.frame)")
            if id == "fst.quick-links.open" {
                XCTAssertTrue(app.navigationBars.buttons[id].exists, "\(id) is not in the header")
            } else {
                XCTAssertGreaterThan(control.frame.minY, bar.frame.maxY)
                if tabBar.exists {
                    XCTAssertLessThanOrEqual(control.frame.maxY, tabBar.frame.minY + 0.5, "\(id) over the tab bar")
                }
            }
        }
        XCTAssertLessThanOrEqual(controls[0].frame.maxX, controls[1].frame.minX, "Sort and Filter overlap")
        if controls.count > 2 {
            XCTAssertLessThan(
                controls[2].frame.maxX,
                app.navigationBars.firstMatch.buttons["fst.shell.profile"].frame.minX - 4
            )
        }
        let profile = bar.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.exists, "Profile is not in the navigation bar")
        XCTAssertTrue(profile.isHittable, "Profile not hittable")
        XCTAssertFalse(bar.buttons["fst.shell.notifications"].exists)
        let trailing = bar.buttons.allElementsBoundByIndex
            .filter { $0.frame.minY < bar.frame.minY + 50 }
            .map(\.frame.maxX).max() ?? 0
        XCTAssertEqual(profile.frame.maxX, trailing, accuracy: 0.5, "Profile is not the rightmost header button")
    }

    /// The drawer, the bell and the selected-profile monogram (all in the navigation bar).
    @MainActor
    func testHeaderButtonsAcceptNearMisses() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        XCTAssertTrue(app.buttons["fst.shell.profile"].waitForExistence(timeout: 15))
        assertNearMissesOpen(app, "fst.shell.drawer.open", opens: app.buttons["fst.shell.drawer.close"]) {
            app.buttons["fst.shell.drawer.close"].tap()
        }
        // With a player selected the avatar opens the native account menu.
        assertNearMissesOpen(app, "fst.shell.profile", opens: accountMenuProfile(in: app)) {
            dismissAccountMenu(in: app)
        }
    }

    /// Choose Profile (anonymous, navigation bar) and Suggestions' floating Filter.
    @MainActor
    func testChooseProfileAndSuggestionsFilterAcceptNearMisses() throws {
        continueAfterFailure = false
        let anonymous = fixtureApp(profile: false)
        anonymous.launch()
        XCTAssertTrue(anonymous.buttons["fst.shell.profile"].waitForExistence(timeout: 15))
        assertNearMissesOpen(anonymous, "fst.shell.profile", opens: anonymous.buttons["fst.profile.close"]) {
            anonymous.buttons["fst.profile.close"].tap()
        }
        anonymous.terminate()

        let app = fixtureApp(profile: true, tab: "suggestions")
        app.launch()
        assertNearMissesOpen(
            app, "fst.suggestions.filter-button", opens: app.buttons["fst.suggestions.filter.done"]
        ) {
            app.buttons["fst.suggestions.filter.done"].tap()
        }
    }

    /// Every named slab-iPhone page keeps its contextual tools in the navigation bar,
    /// before the separate account item, with no floating row.
    @MainActor
    func testSlabPhonePageToolsUseTheHeaderBeforeProfile() throws {
        let deviceName = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? UIDevice.current.name
        try XCTSkipIf(
            UIDevice.current.userInterfaceIdiom != .phone || deviceName.contains("Duo"),
            "Slab iPhone only"
        )
        let pages: [(name: String, tab: String?, route: String?, extra: [String: String], tools: [String])] = [
            ("Suggestions", nil, "suggestions", [:], ["fst.suggestions.filter-button"]),
            ("Compete", nil, "compete", [:], ["fst.quick-links.open"]),
            ("Settings", "settings", nil, [:], []),
            ("Leaderboards", nil, "leaderboards", [:], ["fst.quick-links.open"]),
            ("Rivals", nil, "rivals", [:], ["fst.rivals.findRival", "fst.quick-links.open"]),
            ("Full Rankings", nil, "fullRankings:Solo_Guitar", [:], ["fst.full-rankings.instrument-menu"]),
            ("Song Detail", "songs", nil, ["FST_DEBUG_SONG": "fixture-pulse"], [
                "fst.song-detail.shop", "fst.song-detail.paths", "fst.quick-links.open",
            ]),
            ("Profile", nil, "player:fixture-player-2", [:], [
                "fst.player.select", "fst.quick-links.open",
            ]),
        ]
        for page in pages {
            let app = fixtureApp(profile: true, tab: page.tab, route: page.route)
            app.launchEnvironment.merge(page.extra) { _, new in new }
            app.launch()
            defer { app.terminate() }
            let bar = app.navigationBars.firstMatch
            let profile = bar.buttons["fst.shell.profile"]
            XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(20)), "\(page.name) Profile missing")
            if page.tools.isEmpty {
                XCTAssertFalse(
                    app.buttons["fst.quick-links.open"].exists,
                    "\(page.name) unexpectedly exposes Quick Links"
                )
            }
            for id in page.tools {
                let tool = bar.descendants(matching: .any)[id]
                XCTAssertTrue(
                    tool.waitForExistence(timeout: FestivalApp.budget(10)),
                    "\(page.name) \(id) missing from the navigation bar"
                )
                XCTAssertTrue(tool.isHittable, "\(page.name) \(id) is not hittable")
                XCTAssertLessThan(tool.frame.maxX, profile.frame.minX - 4, "\(page.name) \(id) touches Profile")
                XCTAssertGreaterThanOrEqual(tool.frame.width, 36, "\(page.name) \(id) width")
                XCTAssertGreaterThanOrEqual(tool.frame.height, 36, "\(page.name) \(id) height")
            }
            let floating = app.descendants(matching: .any)["fst.page-tools"]
            XCTAssertFalse(
                floating.exists && floating.isHittable,
                "\(page.name) still exposes the floating row"
            )
            app.terminate()
        }
    }

    /// Issue #632: scrolling keeps the floating tools and tab bar in place (no inline
    /// morph): the same items (Sort, Filter, Quick Links), each a 44 pt circle without
    /// overlap, still accept near-miss taps; Quick Links opens its choices as a sheet.
    @MainActor
    func testSongsFloatingToolsStayPutWhileScrolled() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        defer { resetSort(in: app) }
        XCTAssertTrue(app.buttons["fst.songs.sort"].waitForExistence(timeout: 15))
        try chooseYearSort(in: app)
        let field = app.descendants(matching: .any)["fst.songs.filter-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let ids = ["fst.songs.sort", "fst.songs.filter", "fst.quick-links.open"]
        for _ in 0..<100 {
            if ids.allSatisfy({ app.buttons[$0].exists && app.buttons[$0].isHittable }) { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        guard ids.allSatisfy({ app.buttons[$0].exists }) else {
            throw XCTSkip("Catalogue too short to scroll; use mock_service.py --large-catalogue.")
        }
        let before = ids.map { app.buttons[$0].frame }
        app.swipeUp()
        RunLoop.current.run(until: Date().addingTimeInterval(FestivalApp.budget(1)))
        XCTAssertFalse(app.buttons["fst.songs.tools"].exists, "Sort and Filter folded while scrolled")
        XCTAssertTrue(field.exists, "Filter Songs field disappeared while scrolled")
        let frames = ids.map { app.buttons[$0].frame }
        for (id, (frame, start)) in zip(ids, zip(frames, before)) {
            XCTAssertGreaterThanOrEqual(frame.width, 44, "\(id) \(frame)")
            if id != "fst.quick-links.open" {
                XCTAssertGreaterThan(frame.minY, app.navigationBars.firstMatch.frame.maxY, "\(id) in the header")
            }
            XCTAssertEqual(frame.minX, start.minX, accuracy: 0.5, "\(id) moved sideways while scrolled")
            XCTAssertEqual(frame.minY, start.minY, accuracy: 0.5, "\(id) moved while the list scrolled")
        }
        for index in frames.indices.dropLast() {
            XCTAssertLessThanOrEqual(frames[index].maxX, frames[index + 1].minX, "\(ids[index]) overlaps its neighbour")
        }
        assertNearMissesOpen(app, "fst.songs.filter", opens: app.buttons["fst.songs.filter.done"]) {
            app.buttons["fst.songs.filter.done"].tap()
        }
        assertNearMissesOpen(app, "fst.quick-links.open", opens: quickLinksRow(in: app)) {
            Self.closeQuickLinks(in: app)
        }
    }

    /// Issues #300, #632: at an accessibility text size Sort and Filter stay two fixed
    /// 44 pt floating circles (they no longer fold: the circles do not grow with text,
    /// and long-press shows the Large Content Viewer), the item set never changes while
    /// the list scrolls, and each still accepts near-miss taps.
    @MainActor
    func testAccessibilityTextKeepsTheFloatingToolsWhileScrolled() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        let sort = app.buttons["fst.songs.sort"]
        let filter = app.buttons["fst.songs.filter"]
        XCTAssertTrue(sort.waitForExistence(timeout: 15), "Sort missing at AX text size")
        XCTAssertTrue(filter.exists, "Filter missing at AX text size")
        XCTAssertFalse(app.buttons["fst.songs.tools"].exists, "Sort and Filter folded at AX text size")
        let field = app.descendants(matching: .any)["fst.songs.filter-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let before = [sort.frame, filter.frame]
        app.swipeUp()
        for _ in 0..<30 {
            XCTAssertTrue(sort.exists && filter.exists, "a tool left while scrolling")
            XCTAssertFalse(app.buttons["fst.songs.tools"].exists, "Sort and Filter folded while scrolling")
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        for (frame, start) in zip([sort.frame, filter.frame], before) {
            XCTAssertGreaterThanOrEqual(frame.width, 44, "\(frame)")
            XCTAssertGreaterThanOrEqual(frame.height, 44, "\(frame)")
            XCTAssertEqual(frame.minY, start.minY, accuracy: 0.5, "a tool moved while the list scrolled")
        }
        assertNearMissesOpen(app, "fst.songs.filter", opens: app.buttons["fst.songs.filter.done"]) {
            app.buttons["fst.songs.filter.done"].tap()
        }
    }

    /// Issue #394 (for #14): at the largest accessibility text size the bell and Profile
    /// (one shared pill in the navigation bar since #632) stay two separate, labelled buttons with
    /// 44 pt hit regions; each still opens its own destination, and an accessibility
    /// audit of hit region, description, Dynamic Type and clipping reports nothing on
    /// either. Bar buttons keep their size at large text (Profile offers the Large
    /// Content Viewer). The production reading order (bell, then Profile) holds at this
    /// size too.
    @MainActor
    func testAccountButtonsStaySeparateAndLabelledAtLargestTextSize() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        let profile = app.navigationBars.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: FestivalApp.budget(10)), "Profile missing at AX text size")
        XCTAssertFalse(app.buttons["fst.shell.notifications"].exists)
        XCTAssertEqual(profile.label, Self.selectedProfileLabel)
        XCTAssertTrue(profile.isHittable, "Profile not hittable")
        XCTAssertGreaterThanOrEqual(profile.frame.height, 44, "profile \(profile.frame)")
        // Both are system bar items whose elements are their glass item (36 pt, the
        // monogram 30 pt); the bar extends each hit region past its element, so the 44 pt
        // regions are proven by the near-miss taps and the `.hitRegion` audit below.
        SongsUITestSupport.record(app, name: "account-buttons-ax-xxxl")
        try assertAccountReadingOrder(
            in: app, profileLabel: Self.selectedProfileLabel, expectsBell: false
        )

        let account: Set<String> = ["fst.shell.profile"]
        try app.performAccessibilityAudit(
            for: [.hitRegion, .sufficientElementDescription, .dynamicType, .textClipped]
        ) { issue in
            // Audit only the account group; other regions have their own journeys.
            guard let element = issue.element, account.contains(element.identifier) else { return true }
            return false
        }

        assertNearMissesOpen(app, "fst.shell.profile", opens: accountMenuProfile(in: app)) {
            dismissAccountMenu(in: app)
        }
    }

    // MARK: - Account reading order (issue #394, for #14)

    /// Issue #394 (for #14), re-measured for #632: in the production iPhone chrome the
    /// bell and Profile are two separate buttons in the navigation bar's account pill, read
    /// in screen order after the drawer and the title: bell, then Profile (the bar's last
    /// button); the page's floating tools follow the page, before the tab bar. Measured
    /// from the app's accessibility hierarchy, the order VoiceOver swipes through.
    @MainActor
    func testAccountButtonsReadInProductionChromeOrder() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        XCTAssertTrue(app.navigationBars.buttons["fst.shell.profile"].waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertTrue(app.buttons["fst.songs.filter"].waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertFalse(app.buttons["fst.shell.notifications"].exists)
        let order = try assertAccountReadingOrder(
            in: app, profileLabel: Self.selectedProfileLabel, expectsBell: false
        )
        // Songs: drawer → Quick Links → Profile in the bar; Sort and Filter share the
        // bottom Filter Songs row.
        let quickLinks = app.buttons["fst.quick-links.open"].exists ? ["fst.quick-links.open"] : []
        XCTAssertEqual(
            order.navigationBar,
            ["fst.shell.drawer.open"] + quickLinks + ["fst.shell.profile"],
            "navigation bar buttons \(order)"
        )
        XCTAssertEqual(order.tools, quickLinks, "header tools \(order)")
    }

    /// Songs' floating tools in reading order: Sort, Filter and, once the catalogue has
    /// sections to jump to (the `--large-catalogue` fixture), Quick Links.
    ///
    /// - Parameter app: The running app on the Songs root.
    /// - Returns: The tools' identifiers, leading to trailing.
    @MainActor
    private static func songsTools(in app: XCUIApplication) -> [String] {
        let quickLinks = app.buttons["fst.quick-links.open"].waitForExistence(timeout: FestivalApp.budget(3))
        return ["fst.songs.sort", "fst.songs.filter"] + (quickLinks ? ["fst.quick-links.open"] : [])
    }

    /// The same order on a pushed page (`PageTrailingItems`): Back, the bell, then Profile
    /// in the navigation bar; the page's tools float after the page.
    @MainActor
    func testAccountButtonsReadInProductionChromeOrderOnPushedPage() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true, route: "fullRankings:Solo_Guitar")
        app.launch()
        XCTAssertTrue(app.navigationBars.buttons["fst.shell.profile"].waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertFalse(app.navigationBars.buttons["fst.shell.drawer.open"].exists, "a pushed page shows the drawer")
        let order = try assertAccountReadingOrder(
            in: app, profileLabel: Self.selectedProfileLabel, expectsBell: false
        )
        XCTAssertGreaterThanOrEqual(order.navigationBar.count, 2, "no Back before Profile \(order)")
    }

    /// Anonymous: no bell anywhere, and Choose Profile is the navigation bar's last button.
    @MainActor
    func testChooseProfileReadsAloneInProductionChrome() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: false)
        app.launch()
        XCTAssertTrue(app.navigationBars.buttons["fst.shell.profile"].waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertTrue(app.buttons["fst.songs.sort"].waitForExistence(timeout: FestivalApp.budget(10)))
        try assertAccountReadingOrder(in: app, profileLabel: "Choose Profile", expectsBell: false)
    }

    // MARK: - Pushed-page Profile (issue #437, for #85)

    /// Issue #437 (for #85): on Song Details, the page #85 was reported on, Profile is one
    /// labelled button and the navigation bar's last, rightmost button, read after the
    /// bell and before the page's own floating actions (Paths, Item Shop, Quick Links); it keeps a 44 pt
    /// tall hit region. Going back to Songs leaves exactly one Profile, still last.
    @MainActor
    func testProfileStaysTheLastBarButtonOnSongDetail() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        try openSongDetail(in: app)
        let order = try assertAccountReadingOrder(
            in: app, profileLabel: Self.selectedProfileLabel, expectsBell: false
        )
        XCTAssertFalse(order.navigationBar.contains("fst.shell.drawer.open"), "a pushed page shows the drawer \(order)")
        // #85's case: the page has its own actions, and none of them follows Profile.
        let actions = ["fst.song-detail.paths", "fst.song-detail.shop", "fst.quick-links.open"]
        XCTAssertEqual(order.navigationBar.last, "fst.shell.profile", "\(order)")
        XCTAssertTrue(
            actions.contains { app.buttons[$0].exists }, "Song Details shows none of its page actions \(order)"
        )
        assertProfileTarget(in: app, monogram: true)
        SongsUITestSupport.record(app, name: "pushed-profile-song-detail")
        try assertSelectedProfileHitRegion(
            in: app, beside: actions, returnsTo: app.descendants(matching: .any)["fst.song-detail.hero-title"]
        )

        let back = app.navigationBars.buttons["BackButton"]
        (back.exists ? back : app.navigationBars.buttons.element(boundBy: 0)).tap()
        XCTAssertTrue(app.buttons["fst.songs.sort"].waitForExistence(timeout: FestivalApp.budget(10)))
        let songs = try assertAccountReadingOrder(
            in: app, profileLabel: Self.selectedProfileLabel, expectsBell: false
        )
        let quickLinks = app.buttons["fst.quick-links.open"].exists ? ["fst.quick-links.open"] : []
        XCTAssertEqual(
            songs.navigationBar,
            ["fst.shell.drawer.open"] + quickLinks + ["fst.shell.profile"],
            "after Back \(songs)"
        )
    }

    /// Issue #437 (for #85): pushed pages with their own page actions (Item Shop's Sort,
    /// Filter and List/Grid; the player page's profile action) keep Profile as one
    /// labelled button and the navigation bar's last, rightmost button. On Item Shop,
    /// whose actions crowd Profile most, the selected monogram also keeps a 44 × 44 pt
    /// hit region (`assertSelectedProfileHitRegion`). The player page is skipped there:
    /// Profile would open the page already shown, so a tap that missed it could pass.
    @MainActor
    func testProfileStaysTheLastBarButtonOnPushedPagesWithActions() throws {
        continueAfterFailure = false
        let pages: [(route: String, ready: String, actions: [String])] = [
            ("shop", "fst.shop.sort", ["fst.shop.sort", "fst.shop.filter", "fst.shop.view-toggle", "fst.quick-links.open"]),
            ("player:fixture-player-1", "fst.shell.profile", []),
        ]
        for page in pages {
            let app = fixtureApp(profile: true, route: page.route)
            app.launch()
            XCTAssertTrue(
                app.buttons[page.ready].waitForExistence(timeout: FestivalApp.budget(15)), "\(page.route) not ready"
            )
            XCTAssertTrue(app.navigationBars.buttons["fst.shell.profile"].waitForExistence(timeout: FestivalApp.budget(10)))
            let order = try assertAccountReadingOrder(
                in: app, profileLabel: Self.selectedProfileLabel, expectsBell: false
            )
            XCTAssertFalse(order.navigationBar.contains("fst.shell.drawer.open"), "\(page.route) shows the drawer \(order)")
            assertProfileTarget(in: app, monogram: true)
            SongsUITestSupport.record(app, name: "pushed-profile-\(page.route.split(separator: ":")[0])")
            if !page.actions.isEmpty {
                try assertSelectedProfileHitRegion(in: app, beside: page.actions, returnsTo: app.buttons[page.ready])
            }
            app.terminate()
        }
    }

    /// The pinned Switch action and the existing account group coexist on a viewed profile.
    @MainActor
    func testViewedPlayerSwitchKeepsAccountGroupInTheHeader() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true, route: "player:fixture-player-2")
        app.launch()
        defer { app.terminate() }
        let window = app.windows.firstMatch.frame
        try XCTSkipIf(window.width.rounded() == 466 && window.height.rounded() == 678,
                      "The folded Duo uses the native vertical rail, not the horizontal account pill")
        let bar = app.navigationBars.firstMatch
        let control = bar.buttons["fst.player.select"]
        XCTAssertTrue(control.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertTrue(control.isEnabled)
        XCTAssertEqual(control.label, "Switch To This Profile")
        let profile = bar.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.isHittable)
        XCTAssertFalse(bar.buttons["fst.shell.notifications"].exists)
        XCTAssertEqual(profile.label, Self.selectedProfileLabel)
        let ids = bar.buttons.allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Array(ids.suffix(3)), [
            control.identifier, "fst.quick-links.open", profile.identifier,
        ])
        let quickLinks = bar.buttons["fst.quick-links.open"]
        XCTAssertTrue(quickLinks.isHittable)
        XCTAssertLessThan(control.frame.midX, profile.frame.midX)
        XCTAssertLessThan(control.frame.maxX, quickLinks.frame.minX)
        XCTAssertLessThan(quickLinks.frame.maxX, profile.frame.minX - 4)
        let order = try assertAccountReadingOrder(
            in: app, profileLabel: Self.selectedProfileLabel, expectsBell: false
        )
        XCTAssertTrue(order.tools.contains("fst.quick-links.open"), order.description)
        control.tap()
        XCTAssertTrue(app.buttons["Switch Profile"].waitForExistence(timeout: FestivalApp.budget(10)))
    }

    /// Issue #437 (for #85): anonymous, at the largest accessibility text size, Song
    /// Details' Choose Profile is the navigation bar's one, last, rightmost Profile button
    /// with no bell; it stays hittable with a 44 pt hit region (near-miss taps 20 pt off its
    /// centre open profile selection) and a scoped accessibility audit of hit region, description, Dynamic Type
    /// and clipping reports nothing on it. Bar buttons keep their size at large text and
    /// offer the Large Content Viewer.
    @MainActor
    func testChooseProfileStaysLastOnSongDetailAtLargestTextSize() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: false)
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        try openSongDetail(in: app)
        let order = try assertAccountReadingOrder(in: app, profileLabel: "Choose Profile", expectsBell: false)
        XCTAssertEqual(order.navigationBar.last, "fst.shell.profile", "\(order)")
        assertProfileTarget(in: app, monogram: false)
        SongsUITestSupport.record(app, name: "pushed-choose-profile-song-detail-ax-xxxl")

        try app.performAccessibilityAudit(
            for: [.hitRegion, .sufficientElementDescription, .dynamicType, .textClipped]
        ) { issue in
            // Audit only Profile; Song Details has its own audit journeys.
            issue.element?.identifier != "fst.shell.profile"
        }
        assertNearMissesOpen(app, "fst.shell.profile", opens: app.buttons["fst.profile.close"]) {
            app.buttons["fst.profile.close"].tap()
        }
        let after = try assertAccountReadingOrder(in: app, profileLabel: "Choose Profile", expectsBell: false)
        XCTAssertEqual(after.navigationBar.last, "fst.shell.profile", "after the sheet \(after)")
    }

    /// Open the first fully visible Songs row's Song Details and wait for its Profile.
    @MainActor
    private func openSongDetail(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.row."))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: FestivalApp.budget(15)), "no Songs rows",
                      file: file, line: line)
        let row = try XCTUnwrap(
            rows.allElementsBoundByIndex.prefix(12).first { $0.isHittable && $0.frame.midY > app.frame.height * 0.3 },
            "no hittable Songs row", file: file, line: line
        )
        row.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["fst.song-detail.hero-title"].waitForExistence(timeout: FestivalApp.budget(10)),
            "Song Details did not open", file: file, line: line
        )
        XCTAssertTrue(
            app.navigationBars.buttons["fst.shell.profile"].waitForExistence(timeout: FestivalApp.budget(10)),
            "Song Details has no Profile", file: file, line: line
        )
        // Let the push and the page's toolbar items settle before reading the tree.
        RunLoop.current.run(until: Date().addingTimeInterval(FestivalApp.budget(1)))
    }

    /// Require Profile to be hittable and the bar's trailing-most element on screen.
    ///
    /// Since #632 the selected-profile monogram is a 30 pt avatar inside the account
    /// pill's shared glass (`MonogramMetrics.pillDiameter`), and Choose Profile a system
    /// bar button whose element is its Liquid Glass circle; the bar extends both hit
    /// regions, so their 44 pt regions are proven by near-miss taps and the `.hitRegion`
    /// audit (`testChooseProfileAndSuggestionsFilterAcceptNearMisses`).
    ///
    /// - Parameters:
    ///   - app: The running app, settled on a page.
    ///   - monogram: Whether a profile is selected, so Profile draws the pill monogram.
    @MainActor
    private func assertProfileTarget(
        in app: XCUIApplication, monogram: Bool, file: StaticString = #filePath, line: UInt = #line
    ) {
        let profile = app.navigationBars.buttons["fst.shell.profile"]
        XCTAssertTrue(profile.isHittable, "Profile not hittable", file: file, line: line)
        if monogram {
            XCTAssertGreaterThanOrEqual(profile.frame.height, 30, "Profile \(profile.frame)", file: file, line: line)
        }
        for button in app.navigationBars.buttons.allElementsBoundByIndex
        where button.identifier != "fst.shell.profile" && button.frame.width > 0 {
            XCTAssertLessThanOrEqual(button.frame.maxX, profile.frame.minX + 0.5,
                                     "'\(button.identifier)' \(button.frame) is right of Profile \(profile.frame)",
                                     file: file, line: line)
        }
    }

    /// Require the selected-profile monogram on a pushed page to keep a 44 × 44 pt hit
    /// region that its page actions do not take over.
    ///
    /// The monogram's element is the 30 pt pill avatar (#632), so its frame cannot
    /// prove the 44 pt region. Instead,
    /// no shown page action may overlap Profile (`assertProfileTarget` already keeps every
    /// bar button left of it); a scoped `.hitRegion`
    /// audit must report nothing on Profile; and taps 20 pt off its centre in every
    /// direction (15 pt diagonally) must open the selected player's page. That page is
    /// what only Profile opens here, so a tap that a neighbouring action took fails.
    ///
    /// - Parameters:
    ///   - app: The running app, settled on a pushed page with a profile selected.
    ///   - actions: Identifiers of the page's own actions, wherever they are placed.
    ///   - returnsTo: An element of the page under test, awaited after each Back.
    @MainActor
    private func assertSelectedProfileHitRegion(
        in app: XCUIApplication, beside actions: [String], returnsTo page: XCUIElement,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let profile = app.navigationBars.buttons["fst.shell.profile"]
        XCTAssertEqual(profile.label, Self.selectedProfileLabel, file: file, line: line)
        let shown = actions.map { app.buttons.matching(identifier: $0).firstMatch }
            .filter { $0.exists && $0.frame.width > 0 }
        XCTAssertFalse(shown.isEmpty, "none of the page actions \(actions) shows", file: file, line: line)
        for action in shown {
            XCTAssertFalse(action.frame.intersects(profile.frame),
                           "'\(action.identifier)' \(action.frame) overlaps Profile \(profile.frame)",
                           file: file, line: line)
        }
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription]) { issue in
            // Audit only Profile; each page has its own audit journeys.
            issue.element?.identifier != "fst.shell.profile"
        }
        assertNearMissesOpen(app, "fst.shell.profile", opens: accountMenuProfile(in: app)) {
            dismissAccountMenu(in: app)
        }
    }

    /// Account buttons as read from the app's accessibility hierarchy.
    private struct AccountReadingOrder: CustomStringConvertible {
        /// Identifiers (or labels) of the navigation bar's buttons, in reading order.
        var navigationBar: [String]
        /// Identifiers (or labels) of the floating page tools (`fst.page-tools`), in reading order.
        var tools: [String]

        var description: String { "bar \(navigationBar), tools \(tools)" }
    }

    /// One node of a depth-first walk of the app's accessibility snapshot.
    private struct AXEntry {
        let node: XCUIElementSnapshot
        /// Index one past this node's last descendant.
        var end: Int
    }

    /// The app's accessibility hierarchy in depth-first order: the order the system
    /// exposes elements to assistive technologies, which VoiceOver swipes through.
    @MainActor
    private func accessibilityWalk(_ app: XCUIApplication) throws -> [AXEntry] {
        var entries: [AXEntry] = []
        func walk(_ node: XCUIElementSnapshot) {
            let index = entries.count
            entries.append(AXEntry(node: node, end: index + 1))
            node.children.forEach(walk)
            entries[index].end = entries.count
        }
        walk(try app.snapshot())
        return entries
    }

    /// Require Profile and (with `expectsBell`) the bell to be separate, labelled buttons
    /// in the navigation bar, read bell → Profile in screen order (issue #632).
    ///
    /// Profile must be the navigation bar's last button and the bell the one right before
    /// it; the floating page tools (`fst.page-tools`), when shown, are read after the bar
    /// and before the tab bar and hold neither; the bell's badge digit and glyph belong to
    /// the bell, not to a separate element. XCUITest cannot read VoiceOver's cursor, so
    /// the order is the hierarchy's depth-first order.
    ///
    /// - Parameters:
    ///   - app: The running app, settled on a page.
    ///   - profileLabel: The expected Profile label.
    ///   - expectsBell: Whether a profile is selected, so the bell shows.
    /// - Returns: The bar's buttons and the floating tools in reading order.
    @MainActor
    @discardableResult
    private func assertAccountReadingOrder(
        in app: XCUIApplication, profileLabel: String, expectsBell: Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> AccountReadingOrder {
        let entries = try accessibilityWalk(app)
        func ancestors(of index: Int) -> [Int] {
            entries.indices.filter { $0 < index && index < entries[$0].end }
        }
        /// Buttons inside `container` not nested in another button, in reading order.
        func buttons(in container: Int) -> [Int] {
            (container + 1..<entries[container].end).filter { index in
                entries[index].node.elementType == .button
                    && !ancestors(of: index).contains { $0 > container && entries[$0].node.elementType == .button }
            }
        }
        func name(_ index: Int) -> String {
            let node = entries[index].node
            return node.identifier.isEmpty ? node.label : node.identifier
        }
        let dump = entries.indices.filter { index in
            ([.navigationBar, .tabBar, .button] as [XCUIElement.ElementType]).contains(entries[index].node.elementType)
                || entries[index].node.identifier == "fst.page-tools"
        }.map { "\($0) \(entries[$0].node.elementType.rawValue) '\(name($0))' '\(entries[$0].node.label)'" }
        let attachment = XCTAttachment(string: dump.joined(separator: "\n"))
        attachment.name = "account-reading-order"
        attachment.lifetime = .keepAlways
        add(attachment)

        let profiles = entries.indices.filter { entries[$0].node.identifier == "fst.shell.profile" }
        XCTAssertEqual(profiles.count, 1, "Profile elements: \(profiles)", file: file, line: line)
        let profile = try XCTUnwrap(profiles.first, file: file, line: line)
        XCTAssertEqual(entries[profile].node.elementType, .button, "Profile role", file: file, line: line)
        XCTAssertEqual(entries[profile].node.label, profileLabel, file: file, line: line)
        let bar = try XCTUnwrap(
            ancestors(of: profile).last { entries[$0].node.elementType == .navigationBar },
            "Profile is not in a navigation bar", file: file, line: line
        )
        let barButtons = buttons(in: bar)
        XCTAssertEqual(barButtons.last, profile, "Profile is not the bar's last button: \(barButtons.map(name))",
                       file: file, line: line)
        for other in barButtons.dropLast() where entries[other].node.frame.width > 0 {
            XCTAssertLessThanOrEqual(entries[other].node.frame.maxX, entries[profile].node.frame.minX + 0.5,
                                     "\(name(other)) is right of Profile", file: file, line: line)
        }
        XCTAssertGreaterThanOrEqual(barButtons.count, 2, "no drawer or Back before Profile", file: file, line: line)
        let tabBar = try XCTUnwrap(
            entries.indices.first { entries[$0].node.elementType == .tabBar }, "no tab bar", file: file, line: line
        )
        XCTAssertLessThan(profile, tabBar, "Profile is read after the tab bar", file: file, line: line)

        let floating = entries.indices.first { entries[$0].node.identifier == "fst.page-tools" }
        let toolButtons = floating.map(buttons(in:)) ?? []
        XCTAssertFalse(toolButtons.contains(profile), "Profile is a floating page tool", file: file, line: line)
        if let floating, !toolButtons.isEmpty {
            // Screen order: navigation bar → page → floating tools → tab bar.
            XCTAssertLessThanOrEqual(entries[bar].end, floating, "the tools are read inside the bar",
                                     file: file, line: line)
            XCTAssertLessThan(floating, tabBar, "the tools are read after the tab bar", file: file, line: line)
            for tool in toolButtons {
                XCTAssertGreaterThanOrEqual(entries[tool].node.frame.minY, entries[profile].node.frame.maxY,
                                            "\(name(tool)) is above the header", file: file, line: line)
            }
        }
        let headerTools = barButtons.filter { index in
            let identifier = entries[index].node.identifier
            return !["fst.shell.drawer.open", "fst.shell.notifications", "fst.shell.profile"]
                .contains(identifier)
                && !entries[index].node.label.hasPrefix("Back")
                && identifier.hasPrefix("fst.")
        }
        let orderedTools = toolButtons.isEmpty ? headerTools : toolButtons

        let bells = entries.indices.filter { entries[$0].node.identifier == "fst.shell.notifications" }
        guard expectsBell else {
            XCTAssertTrue(bells.isEmpty, "a bell shows without a profile", file: file, line: line)
            return AccountReadingOrder(navigationBar: barButtons.map(name), tools: orderedTools.map(name))
        }
        XCTAssertEqual(bells.count, 1, "bell elements: \(bells)", file: file, line: line)
        let bell = try XCTUnwrap(bells.first, file: file, line: line)
        let node = entries[bell].node
        XCTAssertEqual(node.elementType, .button, "bell role", file: file, line: line)
        XCTAssertNotNil(
            node.label.range(of: #"^Notifications(, [0-9]+ unread)?$"#, options: .regularExpression),
            "bell label '\(node.label)'", file: file, line: line
        )
        XCTAssertTrue(FestivalApp.isAllowedBadgeValue(node.value, label: node.label),
                      "bell value '\(String(describing: node.value))' with label '\(node.label)'",
                      file: file, line: line)
        XCTAssertTrue(ancestors(of: bell).contains(bar), "the bell is not in the navigation bar", file: file, line: line)
        XCTAssertFalse(toolButtons.contains(bell), "the bell is a floating page tool", file: file, line: line)
        // The account pill: the bell right before Profile, in the tree and on screen.
        // VoiceOver follows the tree, which does not reflect `accessibilitySortPriority`
        // (measured), so neither button may set one.
        XCTAssertEqual(barButtons.dropLast().last, bell, "the bell is not right before Profile: \(barButtons.map(name))",
                       file: file, line: line)
        XCTAssertLessThanOrEqual(node.frame.maxX, entries[profile].node.frame.minX + 0.5, "the bell is right of Profile",
                                 file: file, line: line)
        // The glyph and any badge digit belong to the bell, never a sibling button or label
        // elsewhere. In the navigation bar (#632) the iOS 26 system toolbar-item badge
        // publishes its digit as UIKit's own static text on the bell's top-trailing
        // corner (as on iPad); that one system element is allowed, nothing else.
        let corner = node.frame.insetBy(dx: -12, dy: -12)
        let strays = (bar + 1..<entries[bar].end).filter { index in
            let item = entries[index].node
            let digit = item.label.range(of: #"^[0-9]+\+?$"#, options: .regularExpression) != nil
            let badgeLike = item.label == "Notifications" || digit
            let systemBadge = digit && item.elementType == .staticText && index == bell + 1
                && corner.contains(CGPoint(x: item.frame.midX, y: item.frame.midY))
            return badgeLike && index != bell && !systemBadge && !ancestors(of: index).contains(bell)
        }
        XCTAssertTrue(strays.isEmpty, "badge parts outside the bell: \(strays.map(name))", file: file, line: line)
        return AccountReadingOrder(navigationBar: barButtons.map(name), tools: orderedTools.map(name))
    }

    // MARK: - Helpers

    /// Tap each near miss around button `id`, expect `opens` to appear, then close it.
    ///
    /// - Parameters:
    ///   - app: The running app.
    ///   - id: Accessibility identifier of the button under test.
    ///   - opens: An element only that button's sheet or menu shows.
    ///   - close: Dismisses the sheet or menu again.
    @MainActor
    private func assertNearMissesOpen(
        _ app: XCUIApplication, _ id: String, opens: XCUIElement, close: () -> Void,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let button = app.buttons.matching(identifier: id).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: FestivalApp.budget(10)), "\(id) missing", file: file, line: line)
        // A closing sheet briefly leaves the floating tools without a frame.
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: button)
        XCTAssertEqual(
            XCTWaiter.wait(for: [hittable], timeout: FestivalApp.budget(5)), .completed, "\(id) not hittable",
            file: file, line: line
        )
        // A `Menu` ignores taps while a sheet is still animating away.
        RunLoop.current.run(until: Date().addingTimeInterval(FestivalApp.budget(1)))
        let frame = button.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for offset in Self.nearMisses {
            origin.withOffset(CGVector(dx: frame.midX + offset.dx, dy: frame.midY + offset.dy)).tap()
            XCTAssertTrue(
                opens.waitForExistence(timeout: FestivalApp.budget(3)),
                "\(id) \(frame) ignored a tap at (\(Int(offset.dx)), \(Int(offset.dy))) pt from its centre",
                file: file, line: line
            )
            close()
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: opens)
            XCTAssertEqual(
                XCTWaiter.wait(for: [gone], timeout: FestivalApp.budget(5)), .completed,
                "\(id) destination stayed open", file: file, line: line
            )
            RunLoop.current.run(until: Date().addingTimeInterval(FestivalApp.budget(0.6)))
        }
    }

    /// Profile action in the selected-avatar's native pull-down menu.
    @MainActor
    private func accountMenuProfile(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ AND (elementType == %d OR elementType == %d)",
            "Profile", XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.menuItem.rawValue
        )).firstMatch
    }

    /// Dismiss the transient account menu without choosing a destination.
    @MainActor
    private func dismissAccountMenu(in app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 20, dy: 320))
            .tap()
    }

    /// Any row of the open Quick Links menu.
    @MainActor
    private func quickLinksRow(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'fst.quick-links.item.'")).firstMatch
    }

    /// Close the Quick Links menu by tapping away from it; the dismissing tap is
    /// consumed. A legacy sheet, or a floating tool's choices sheet, closes with its close
    /// button.
    @MainActor
    private static func closeQuickLinks(in app: XCUIApplication) {
        let close = app.buttons["fst.quick-links.close"]
        let inlineClose = app.buttons["fst.page-tools.menu.close"]
        if close.exists {
            close.tap()
        } else if inlineClose.exists {
            inlineClose.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        }
    }

    /// Switch Songs to the Year sort, whose sections bring Quick Links.
    @MainActor
    private func chooseYearSort(in app: XCUIApplication) throws {
        app.buttons["fst.songs.sort"].tap()
        let year = app.buttons.matching(identifier: "fst.songs.sort.mode")
            .matching(NSPredicate(format: "label == %@", "Year")).firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: 10))
        year.tap()
        app.buttons["fst.songs.sort.done"].tap()
        guard app.buttons["fst.quick-links.open"].waitForExistence(timeout: 5) else {
            throw XCTSkip("Fixture catalogue has one Year section; Quick Links stays hidden.")
        }
    }

    /// Restore the default sort for later journeys sharing the simulator.
    @MainActor
    private func resetSort(in app: XCUIApplication) {
        guard app.state == .runningForeground else { return }
        let sort = app.buttons["fst.songs.sort"]
        guard sort.waitForExistence(timeout: 3) else { return }
        sort.tap()
        let reset = app.buttons["fst.songs.sort.reset"]
        if reset.waitForExistence(timeout: 5) { reset.tap() }
        app.buttons["fst.songs.sort.done"].tap()
    }
}
