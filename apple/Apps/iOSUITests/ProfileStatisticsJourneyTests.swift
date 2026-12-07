import UIKit
import XCTest

/// Fixture-backed native journey for the player-profile flow: search → view a
/// player → select them → the Statistics tab shows their own profile → deselect.
///
/// Named `ProfileStatisticsJourneyTests` (not `ProfileJourneyTests`) to avoid
/// colliding with Lane Z2's `ProfileJourneyTests.swift`, which guards the
/// wrong-account bug fix and already owns that class name.
///
/// Reuses `SongsUITestSupport`'s search/view/select/deselect helpers, which
/// Lane Z2 already updated for `ProfileSelectionSheet.swift`'s current
/// "dismiss-then-push" navigation (a search result dismisses the sheet
/// immediately and pushes `AppRoute.player` onto the presenting tab's own
/// stack; selecting a *different* profile while presented from Songs pops
/// back to the Songs tab root itself — "Selected profile changed. Returned to
/// Songs to avoid mixed scores.", `fst.songs.navigation-notice`). Confirmed
/// independently via `tools/ios_sim.py drive` while building this test before
/// the rebase that picked up Lane Z2's fix.
final class ProfileStatisticsJourneyTests: XCTestCase {
    /// A selected player's account row on Compete moves to the owning Songs tab; Back
    /// lands on Songs while Compete keeps its own page.
    @MainActor
    func testCompeteOwnProfileOpensUnderSongs() throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launchEnvironment["FST_DEBUG_PROFILE"] = "fixture-player-1:Fixture Player 1"
        app.launchEnvironment["FST_DEBUG_TAB"] = "compete"
        app.launch()
        defer { app.terminate() }

        let row = app.buttons.matching(identifier: "fst.rankings.row.fixture-player-1").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Compete did not load its selected row")
        row.tap()
        SongsUITestSupport.assertPlayerTitle("Fixture Player 1", in: app)
        XCTAssertTrue(
            SongsUITestSupport.rootControl("Songs", app: app).isSelected,
            "The selected player's profile did not select Songs"
        )

        let back = ShellUITestSupport.backButton(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.navigationBars["Songs"].waitForExistence(timeout: 10))

        SongsUITestSupport.rootControl("Compete", app: app).tap()
        XCTAssertTrue(app.navigationBars["Compete"].waitForExistence(timeout: 10))
        XCTAssertFalse(
            app.navigationBars["Fixture Player 1"].exists,
            "Compete's own path should not contain the redirected profile"
        )
    }

    @MainActor
    func testSearchViewSelectStatisticsThenDeselect() throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launch()
        defer { app.terminate() }

        SongsUITestSupport.viewFixturePlayer("fixture-player-1", query: "Fixture Player 1", in: app)
        let unverified = app.staticTexts["fst.player.unverified"]
        let selectButton = SongsUITestSupport.profileSelectionAction(in: app)
        // A fresh publication read can briefly show the unverified notice before the
        // second, header-proven read arrives; wait for either terminal identity state.
        XCTAssertTrue(
            selectButton.waitForExistence(timeout: 15) || unverified.waitForExistence(timeout: 5),
            "Neither the Select action nor an honest unverified notice appeared"
        )
        if !selectButton.exists {
            // Publication caught up already, or a slow first read: give it one more beat.
            XCTAssertTrue(selectButton.waitForExistence(timeout: 10))
        }
        SongsUITestSupport.record(app, name: "profile-viewed-before-select")

        SongsUITestSupport.selectViewedPlayer(in: app)
        SongsUITestSupport.record(app, name: "profile-selected")

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_CLEAR_PROFILE")
        app.launch()
        let profile = app.buttons["fst.shell.profile"]
        let restored = expectation(
            for: NSPredicate(format: "label CONTAINS %@", "Fixture Player 1"), evaluatedWith: profile
        )
        wait(for: [restored], timeout: FestivalApp.budget(10))
        SongsUITestSupport.record(app, name: "profile-restored")

        #if FST_UIKIT_PORT
        if UIDevice.current.userInterfaceIdiom == .phone {
            ShellUITestSupport.tapToolbarItem("fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app)
            let close = app.buttons["fst.shell.drawer.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["fst.shell.drawer.statistics"].exists, "The drawer duplicates Profile")
            close.tap()
            XCTAssertTrue(profile.waitForExistence(timeout: 5))
            XCTAssertTrue(profile.isHittable, "Statistics must remain reachable from Profile")
        }
        #endif
        SongsUITestSupport.openStatistics(in: app)
        XCTAssertTrue(
            SongsUITestSupport.playerPage(in: app).waitForExistence(timeout: 15),
            "Statistics never reached the selected player's own profile: "
                + "\(app.staticTexts.allElementsBoundByIndex.prefix(12).map(\.label))"
        )
        SongsUITestSupport.assertPlayerTitle("Fixture Player 1", in: app)
        // Issue #97: no avatar/name chip repeats the title above the content.
        XCTAssertFalse(app.staticTexts["fst.player.name"].exists)
        SongsUITestSupport.record(app, name: "statistics-selected-player")

        let back = ShellUITestSupport.backButton(in: app)
        if back.exists, back.isHittable { back.tap() }
        try SongsUITestSupport.deselectFixturePlayer(in: app)
        SongsUITestSupport.record(app, name: "profile-deselected")
        // No player-specific destination remains after deselection.
        ShellUITestSupport.tapToolbarItem("fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app)
        XCTAssertFalse(app.buttons["fst.shell.drawer.statistics"].exists)
        app.buttons["fst.shell.drawer.close"].tap()
    }
}
