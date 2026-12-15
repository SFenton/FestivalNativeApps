import UIKit
import XCTest

/// Shell chrome journeys: the hamburger drawer, tab re-tap-to-root, and the
/// trailing bell/avatar capsule order — fixture-backed, never production.
///
/// Hosted (macOS) snapshot coverage for the drawer's per-profile content lives in
/// `ShellChromeHostedTests.swift`; this file covers what only a real device
/// navigation stack and toolbar layout can prove.
final class ShellJourneyTests: XCTestCase {
    /// Launch against the loopback fixture service with a selected profile and no
    /// first-run carousel in the way (`FST_DEBUG_FIRST_RUN` defaults to off in Debug).
    @MainActor
    private func fixtureApp(profile: Bool) -> XCUIApplication {
        var env = [
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
        ]
        if profile {
            env["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        }
        return FestivalApp.makeApp(env)
    }

    /// Read only the dedicated local fixture's refresh counters.
    ///
    /// - Returns: Targeted endpoint read counts.
    /// - Throws: A fixture, transport or decoding error.
    private static func refreshReads() async throws -> [String: Int] {
        var url = try XCTUnwrap(URLComponents(string: SongsUITestSupport.fixtureURL))
        try XCTSkipUnless(url.scheme == "http" && url.host == "127.0.0.1" && url.port != nil,
                          "Refresh evidence requires an owned loopback fixture")
        url.path = "/__fixture__/refresh-test-reads"
        let (data, response) = try await URLSession.shared.data(
            for: URLRequest(url: try XCTUnwrap(url.url), timeoutInterval: 5)
        )
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        return try JSONDecoder().decode([String: Int].self, from: data)
    }

    /// Require a fresh service read after the pull, not merely a successful swipe.
    ///
    /// - Parameters:
    ///   - scroll: The page's refreshable scroll view.
    ///   - key: The counter for the page's refreshed resource.
    /// - Throws: A fixture or timing error.
    @MainActor
    private func assertPullRefresh(_ scroll: XCUIElement, key: String) async throws {
        XCTAssertTrue(scroll.waitForExistence(timeout: 15))
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let initialReads = try await Self.refreshReads()
        let before = try XCTUnwrap(initialReads[key])
        let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
        start.press(forDuration: 0.1, thenDragTo: end)
        var after = before
        let deadline = Date().addingTimeInterval(FestivalApp.budget(10))
        while after <= before && Date() < deadline {
            try await Task.sleep(nanoseconds: 250_000_000)
            let currentReads = try await Self.refreshReads()
            after = try XCTUnwrap(currentReads[key])
        }
        XCTAssertGreaterThan(after, before, "\(key) pull did not initiate a new read")
    }

    /// Songs' refresh gesture reissues the catalogue read.
    @MainActor
    func testSongsPullToRefreshReadsCatalogue() async throws {
        let app = fixtureApp(profile: false)
        app.launchEnvironment["FST_DEBUG_TAB"] = "songs"
        app.launchEnvironment["FST_UI_TEST_RESET_SONG_CARDS"] = "1"
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 20))
        try await assertPullRefresh(app.collectionViews["fst.songs.list"], key: "songs")
    }

    /// Suggestions' pull starts another mix and rereads its catalogue.
    @MainActor
    func testSuggestionsPullToRefreshReadsCatalogue() async throws {
        let app = fixtureApp(profile: true)
        app.launchEnvironment["FST_DEBUG_TAB"] = "suggestions"
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["Fixture Pulse"].firstMatch.waitForExistence(timeout: 20))
        try await assertPullRefresh(app.collectionViews["fst.suggestions.list"], key: "songs")
    }

    /// Leaderboards' refresh gesture reissues the Lead rankings read.
    @MainActor
    func testLeaderboardsPullToRefreshReadsRankings() async throws {
        let app = fixtureApp(profile: false)
        app.launchEnvironment["FST_DEBUG_ROUTE"] = "leaderboards"
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"].waitForExistence(timeout: 20))
        try await assertPullRefresh(app.scrollViews["fst.leaderboards.list"], key: "lead")
    }

    /// Band Detail's refresh gesture reissues the selected band's read.
    @MainActor
    func testBandDetailPullToRefreshReadsBand() async throws {
        let app = fixtureApp(profile: false)
        app.launchEnvironment["FST_DEBUG_ROUTE"] = "bandRankings:Band_Duets"
        app.launch()
        defer { app.terminate() }
        let row = app.descendants(matching: .any)["fst.band-rankings.row.fixture-team-1"]
        XCTAssertTrue(row.waitForExistence(timeout: 20) && row.isHittable)
        row.tap()
        let members = app.descendants(matching: .any)["fst.band.members-section"]
        XCTAssertTrue(members.waitForExistence(timeout: 20))
        let scroll = app.scrollViews.containing(.any, identifier: "fst.band.members-section").firstMatch
        try await assertPullRefresh(scroll, key: "bandDetail")
    }

    // MARK: - Drawer

    /// The drawer opens on the hamburger button and closes on its own close button.
    @MainActor
    func testDrawerOpensAndCloses() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: false)
        app.launch()
        let open = app.buttons["fst.shell.drawer.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let drawer = app.descendants(matching: .any).matching(identifier: "fst.shell.drawer").firstMatch
        XCTAssertTrue(drawer.waitForExistence(timeout: 10))
        app.buttons["fst.shell.drawer.close"].tap()
        XCTAssertTrue(waitForDisappearance(of: drawer, timeout: 10))
    }

    // MARK: - Tab re-tap pops to root

    /// Drawer routes for Leaderboards and Rivals are hosted by Compete on a phone.
    @MainActor
    func testDrawerLeaderboardsAndRivalsSelectCompeteOnPhone() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone tab hosting")
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launchEnvironment["FST_DEBUG_TAB"] = "songs"
        app.launch()
        defer { app.terminate() }
        let songs = SongsUITestSupport.rootControl("Songs", app: app)
        XCTAssertTrue(songs.waitForExistence(timeout: 15))
        XCTAssertTrue(songs.isSelected)
        for (destination, title) in [("leaderboards", "Leaderboards"), ("rivals", "Rivals")] {
            ShellUITestSupport.tapToolbarItem(
                "fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app
            )
            let entry = app.buttons["fst.shell.drawer.\(destination)"]
            XCTAssertTrue(entry.waitForExistence(timeout: 10) && entry.isHittable)
            entry.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 15))
            let compete = SongsUITestSupport.rootControl("Compete", app: app)
            XCTAssertTrue(compete.isSelected, "\(title) must belong to Compete")
            XCTAssertFalse(songs.isSelected)
            XCTAssertTrue(app.buttons["fst.shell.drawer.open"].waitForExistence(timeout: 10),
                          "\(title) opened from the drawer must show root navigation chrome")
            XCTAssertFalse(app.buttons["BackButton"].exists,
                           "\(title) opened from the drawer must not expose a Back button to Compete")
            compete.tap()
            XCTAssertTrue(app.navigationBars["Compete"].waitForExistence(timeout: 15),
                          "Re-tapping the Compete tab must return to the Compete hub")
            songs.tap()
            XCTAssertTrue(app.navigationBars["Songs"].waitForExistence(timeout: 10))
            XCTAssertTrue(songs.isSelected)
        }
    }

    /// Tapping a song in Suggestions switches directly to the Songs tab on Song Detail
    /// without going through the Songs page, Back returns to Suggestions, and re-tapping
    /// Songs reveals the Songs catalogue.
    @MainActor
    func testSuggestionSongOpensUnderSongsAndBackReturnsToSuggestions() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Phone tab hosting")
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launchEnvironment["FST_DEBUG_TAB"] = "suggestions"
        app.launch()
        defer { app.terminate() }

        let suggestionsTab = SongsUITestSupport.rootControl("Suggestions", app: app)
        let songsTab = SongsUITestSupport.rootControl("Songs", app: app)
        XCTAssertTrue(suggestionsTab.waitForExistence(timeout: 15))
        XCTAssertTrue(suggestionsTab.isSelected)

        let songButton = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "fst.suggestions.row.")
        ).firstMatch
        XCTAssertTrue(songButton.waitForExistence(timeout: 20), "Suggestions did not load a song row")
        songButton.tap()

        let heroTitle = app.descendants(matching: .any)["fst.song-detail.hero-title"]
        XCTAssertTrue(heroTitle.waitForExistence(timeout: 15), "Song Detail did not open")
        XCTAssertTrue(songsTab.isSelected, "Song Detail from Suggestions must highlight the Songs tab")
        XCTAssertFalse(suggestionsTab.isSelected)
        let returnBack = app.buttons["fst.nav.return-back"]
        XCTAssertTrue(returnBack.waitForExistence(timeout: 10),
                      "Cross-tab Song Detail must expose a Back button returning to Suggestions")
        XCTAssertFalse(app.buttons["fst.shell.drawer.open"].exists,
                       "Cross-tab Song Detail must not expose a drawer button")

        returnBack.tap()
        XCTAssertTrue(app.navigationBars["Suggestions"].waitForExistence(timeout: 15),
                      "Back on cross-tab Song Detail must return straight to Suggestions")
        XCTAssertTrue(suggestionsTab.isSelected)
        XCTAssertFalse(app.navigationBars["Songs"].exists)

        // Open again and verify re-tapping the Songs tab opens the Songs catalogue.
        XCTAssertTrue(songButton.waitForExistence(timeout: 10))
        songButton.tap()
        XCTAssertTrue(heroTitle.waitForExistence(timeout: 15))
        XCTAssertTrue(songsTab.isSelected)
        songsTab.tap()
        XCTAssertTrue(app.navigationBars["Songs"].waitForExistence(timeout: 15),
                      "Re-tapping the Songs tab must open the Songs catalogue")
    }

    /// Re-tapping the already-selected Leaderboards tab pops a pushed Full Rankings
    /// page back to the Leaderboards root, matching the web's tab semantics.
    @MainActor
    func testReTappingActiveTabPopsToRoot() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: false)
        app.launch()
        let leaderboardsTab = app.tabBars.buttons["Leaderboards"]
        XCTAssertTrue(leaderboardsTab.waitForExistence(timeout: 15))
        leaderboardsTab.tap()
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: 15))
        // Label is now "View all N rankings"; match the card's stable identifier.
        let viewAll = app.buttons.matching(
            NSPredicate(format: "identifier ENDSWITH '.view-all'")
        ).firstMatch
        XCTAssertTrue(viewAll.waitForExistence(timeout: 15))
        viewAll.tap()
        let rankingsTitle = app.navigationBars.matching(
            NSPredicate(format: "identifier CONTAINS 'Rankings'")
        ).firstMatch
        XCTAssertTrue(rankingsTitle.waitForExistence(timeout: 15))
        // Re-tap the same (already active) tab: this must pop back to the root,
        // not merely re-select an already-selected tab and do nothing.
        leaderboardsTab.tap()
        XCTAssertTrue(app.navigationBars["Leaderboards"].waitForExistence(timeout: 15))
        XCTAssertFalse(rankingsTitle.exists)
    }

    /// Switching tabs retains a real Songs push; tapping the selected tab again pops it.
    @MainActor
    func testSwitchingTabsRetainsSongDetailUntilSongsIsReselected() throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launchEnvironment["FST_DEBUG_TAB"] = "songs"
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.settings.hideShop", "YES",
            "-fst.songs.sortMode", "title", "-fst.songs.sortAscending", "YES",
        ]
        app.launch()
        defer { app.terminate() }

        let row = app.buttons["fst.songs.row.fixture-pulse"]
        let pausedSort = app.descendants(matching: .any)["fst.songs.sort-paused"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        XCTAssertFalse(pausedSort.exists)
        let songs = SongsUITestSupport.rootControl("Songs", app: app)
        XCTAssertTrue(songs.isSelected)
        SongsUITestSupport.record(app, name: "song-tab-initial-root")
        row.tap()
        let detail = app.staticTexts["Intensity"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10) && detail.isHittable)
        SongsUITestSupport.record(app, name: "song-tab-detail-pushed")

        let settings = SongsUITestSupport.rootControl("Settings", app: app)
        XCTAssertTrue(settings.isHittable)
        settings.tap()
        let instruments = app.descendants(matching: .any)["fst.settings.show-instrument-icons"].firstMatch
        ShellUITestSupport.openSettingsTopic("appSettings", showing: instruments, in: app)
        XCTAssertTrue(instruments.waitForExistence(timeout: 10))
        XCTAssertTrue(settings.isSelected)
        XCTAssertFalse(songs.isSelected)
        XCTAssertFalse(detail.isHittable)
        SongsUITestSupport.record(app, name: "song-tab-settings-selected")

        songs.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 10) && detail.isHittable)
        XCTAssertTrue(songs.isSelected)
        XCTAssertFalse(settings.isSelected)
        SongsUITestSupport.record(app, name: "song-tab-detail-restored")

        songs.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10) && row.isHittable)
        XCTAssertTrue(songs.isSelected)
        XCTAssertFalse(pausedSort.exists)
        XCTAssertFalse(detail.isHittable)
        SongsUITestSupport.record(app, name: "song-tab-reselected-root")
    }

    #if FST_UIKIT_PORT && compiler(>=6.4.4) && targetEnvironment(simulator)
    /// Leaving a real Rankings split replaces only its page content and keeps the native tab rail in place.
    @MainActor
    func testPhysicalDuoRankingsToSongsDoesNotMoveTheRail() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["FST_DUO_SPLIT_TEST"] == "1"
            && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"))
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let angle = hinge.angle
        let orientation = device.orientation
        defer {
            device.orientation = orientation
            hinge.angle = angle
        }
        device.orientation = .portrait
        hinge.angle = .pi
        let app = fixtureApp(profile: false)
        app.launchEnvironment["FST_DEBUG_TAB"] = "leaderboards"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
        app.launch()
        defer { app.terminate() }

        let window = app.windows.firstMatch
        let viewAll = app.buttons["fst.leaderboards.card.Solo_Guitar.view-all"]
        XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 20) {
            window.frame.size == CGSize(width: 951, height: 669) && abs(hinge.angle - .pi) < 0.05
                && viewAll.isHittable
        })
        viewAll.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))

        let songs = SongsUITestSupport.rootControl("Songs", app: app)
        let leaderboards = SongsUITestSupport.rootControl("Leaderboards", app: app)
        let settings = SongsUITestSupport.rootControl("Settings", app: app)
        let tabs = [songs, leaderboards, settings]
        XCTAssertTrue(tabs.allSatisfy(\.isHittable))
        let before = tabs.map(\.frame)
        SongsUITestSupport.record(app, name: "duo-rankings-before-songs")
        songs.tap()
        XCTAssertTrue(app.navigationBars["Songs"].waitForExistence(timeout: 10))
        XCTAssertTrue(songs.isSelected)
        XCTAssertFalse(leaderboards.isSelected)
        for (tab, frame) in zip(tabs, before) {
            XCTAssertEqual(tab.frame.midX, frame.midX, accuracy: 1, tab.label)
            XCTAssertEqual(tab.frame.midY, frame.midY, accuracy: 1, tab.label)
        }
        SongsUITestSupport.record(app, name: "duo-songs-after-rankings")
        leaderboards.tap()
        XCTAssertTrue(SplitBandUITestSupport.waitForPane(app, open: true))
        XCTAssertTrue(app.navigationBars["Lead Rankings"].exists, "Leaving does not reset the Rankings selection")
    }
    #endif

    // MARK: - Trailing capsule order

    /// The standard phone tab bar carries the unread badge on its one avatar.
    @MainActor
    func testSelectedAvatarIsTheOnlyAccountItem() throws {
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        let avatar = app.buttons["fst.shell.profile"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["fst.shell.notifications"].exists)
        XCTAssertEqual(avatar.label, "Profile: Fixture Player 1, 2 unread notifications")
        XCTAssertGreaterThanOrEqual(avatar.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(avatar.frame.height, 43.5)
    }

    /// The folded Duo keeps Back/Hamburger, the unread bell and selected identity on the
    /// native rail before contextual More.
    @MainActor
    func testFoldedRailKeepsSelectedAccountVisible() throws {
        try XCTSkipUnless((ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
                          "Needs the actual folded Duo vertical bar")
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        let bell = app.buttons["fst.shell.notifications"]
        let profile = app.buttons["fst.shell.profile"]
        let drawer = app.buttons["fst.shell.drawer.open"]
        let more = app.buttons["BottomOverflowBarButtonItem"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 15))
        XCTAssertTrue(bell.waitForExistence(timeout: 15))
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        XCTAssertTrue(more.waitForNonExistence(timeout: 10))
        let unread = NSPredicate(format: "label == %@", "Notifications, 2 unread")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: unread, evaluatedWith: bell)], timeout: 15), .completed)
        XCTAssertEqual(profile.label, "Profile: Fixture Player 1")
        XCTAssertTrue(drawer.isHittable && bell.isHittable && profile.isHittable)
        XCTAssertLessThan(drawer.frame.midY, bell.frame.midY)
        XCTAssertLessThan(bell.frame.midY, profile.frame.midY)

        bell.tap()
        let close = app.buttons["fst.notifications.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10))
        drawer.tap()
        let panel = app.descendants(matching: .any)["fst.shell.drawer"]
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
    }

    /// Audit the actual folded rail's navigation and account controls.
    @MainActor
    func testFoldedRailAccessibilityAudit() throws {
        try XCTSkipUnless((ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
                          "Needs the actual folded Duo vertical bar")
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        defer { app.terminate() }
        let ids = Set(["fst.shell.drawer.open", "fst.shell.notifications", "fst.shell.profile"])
        for id in ids {
            let control = app.buttons[id]
            XCTAssertTrue(control.waitForExistence(timeout: 15) && control.isHittable, "\(id) missing")
        }
        var issues: [String] = []
        try app.performAccessibilityAudit(for: .all) { issue in
            guard let element = issue.element else {
                XCTContext.runActivity(named: "Unattributed audit issue: \(issue.detailedDescription)") { _ in }
                return true
            }
            if ids.contains(element.identifier) {
                issues.append("\(element.identifier): \(issue.compactDescription)")
            }
            return true
        }
        XCTAssertEqual(issues, [], "Folded rail audit")
    }

    /// Audit the folded rail at AX5 and retain every issue for page-level attribution.
    @MainActor
    func testFoldedRailAccessibilityAuditAtAX5() throws {
        try XCTSkipUnless((ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
                          "Needs the actual folded Duo vertical bar")
        continueAfterFailure = false
        let ids = ["fst.shell.drawer.open", "fst.shell.notifications", "fst.shell.profile"]
        for tab in ["songs", "settings"] {
            let app = fixtureApp(profile: true)
            app.launchEnvironment["FST_DEBUG_TAB"] = tab
            app.launchArguments += [
                "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue
            ]
            app.launch()
            defer { app.terminate() }
            XCTAssertEqual(app.windows.firstMatch.frame.width, 466, accuracy: 1, "Requires folded portrait")
            let controls = ids.map { app.buttons[$0] }
            for control in controls {
                XCTAssertTrue(control.waitForExistence(timeout: 20) && control.isHittable,
                              "\(tab): \(control.identifier) missing")
                XCTAssertFalse(control.label.isEmpty)
            }
            XCTAssertLessThan(controls[0].frame.midY, controls[1].frame.midY)
            XCTAssertLessThan(controls[1].frame.midY, controls[2].frame.midY)
            XCTAssertFalse(app.buttons["BottomOverflowBarButtonItem"].exists)
            var railIssues: [String] = []
            var details: [String] = []
            try app.performAccessibilityAudit(for: .all) { issue in
                let element = issue.element
                let description = """
                detailed: \(issue.detailedDescription)
                compact: \(issue.compactDescription)
                element: \(element?.debugDescription ?? "nil")
                """
                details.append(description)
                if let element, ids.contains(element.identifier) {
                    railIssues.append(description)
                }
                return true
            }
            let report = XCTAttachment(string: details.isEmpty ? "No audit issues" : details.joined(separator: "\n---\n"))
            report.name = "folded-ax5-\(tab)-audit-details"
            report.lifetime = .keepAlways
            add(report)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "folded-ax5-\(tab)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            XCTAssertEqual(railIssues, [], "\(tab): folded rail audit")
            app.terminate()
        }
    }

    /// The native rail's Menu responds throughout a 44 pt hit region.
    @MainActor
    func testFoldedRailMenuHitRegion() throws {
        try XCTSkipUnless((ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
                          "Needs the actual folded Duo vertical bar")
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        defer { app.terminate() }
        let menu = app.buttons["fst.shell.drawer.open"]
        XCTAssertTrue(menu.waitForExistence(timeout: 15) && menu.isHittable)
        for offset in [
            CGVector(dx: -21.5, dy: 0), CGVector(dx: 21.5, dy: 0),
            CGVector(dx: 0, dy: -21.5), CGVector(dx: 0, dy: 21.5),
        ] {
            let frame = menu.frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX + offset.dx, dy: frame.midY + offset.dy)).tap()
            let close = app.buttons["fst.shell.drawer.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 10), "Menu ignored offset \(offset) from \(frame)")
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 10))
        }
    }

    /// Account items respond throughout 44 pt targets despite smaller accessibility frames.
    @MainActor
    func testFoldedRailAccountHitRegions() throws {
        try XCTSkipUnless((ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
                          "Needs the actual folded Duo vertical bar")
        continueAfterFailure = false
        let app = fixtureApp(profile: true)
        app.launch()
        defer { app.terminate() }
        let offsets = [
            CGVector(dx: -21.5, dy: 0), CGVector(dx: 21.5, dy: 0),
            CGVector(dx: 0, dy: -21.5), CGVector(dx: 0, dy: 21.5),
        ]
        for id in ["fst.shell.notifications", "fst.shell.profile"] {
            for offset in offsets {
                let control = app.buttons[id]
                XCTAssertTrue(control.waitForExistence(timeout: 15) && control.isHittable)
                let frame = control.frame
                app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: frame.midX + offset.dx, dy: frame.midY + offset.dy)).tap()
                if id == "fst.shell.notifications" {
                    let close = app.buttons["fst.notifications.close"]
                    XCTAssertTrue(close.waitForExistence(timeout: 10), "\(id) ignored offset \(offset) from \(frame)")
                    close.tap()
                    XCTAssertTrue(close.waitForNonExistence(timeout: 10))
                } else {
                    let player = SongsUITestSupport.playerPage(in: app)
                    XCTAssertTrue(player.waitForExistence(timeout: 15), "\(id) ignored offset \(offset) from \(frame)")
                    let back = ShellUITestSupport.backButton(in: app)
                    XCTAssertTrue(back.waitForExistence(timeout: 10) && back.isHittable)
                    back.tap()
                    XCTAssertTrue(player.waitForNonExistence(timeout: 10))
                }
            }
        }
    }

    /// Poll for an element to stop existing, since `XCTWaiter` has no
    /// "wait until it disappears" convenience on this Xcode version.
    ///
    /// - Parameters:
    ///   - element: Element expected to disappear.
    ///   - timeout: Seconds to poll.
    /// - Returns: True once the element no longer exists, false on timeout.
    @MainActor
    private func waitForDisappearance(of element: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !element.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return !element.exists
    }
}
