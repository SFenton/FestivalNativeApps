import UIKit
import XCTest

/// Persistence and accessibility of a live-applied catalogue sort.
final class PagePreferencesJourneyTests: XCTestCase {
    @MainActor
    func testSongsSortRestoresOnRelaunch() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let environment = [
            "FST_API_BASE_URL": SongsUITestSupport.fixtureURL,
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_UI_TEST_RESET_SONG_CARDS": "1",
            "FST_DEBUG_FIRST_RUN": "off",
            "FST_DEBUG_WHATS_NEW": "off",
        ]
        let app = FestivalApp.launch(environment)
        let sort = app.buttons["fst.songs.sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 15))
        sort.tap()
        let descending = app.buttons["fst.songs.sort.direction.descending"]
        XCTAssertTrue(descending.waitForExistence(timeout: 10))
        descending.tap()
        app.buttons["fst.songs.sort.done"].tap()
        XCTAssertEqual(sort.value as? String, "Title, descending")
        app.terminate()

        let relaunched = FestivalApp.launch(environment, resetPagePreferences: false)
        let restored = relaunched.buttons["fst.songs.sort"]
        XCTAssertTrue(restored.waitForExistence(timeout: 15))
        XCTAssertEqual(restored.value as? String, "Title, descending")
        restored.tap()
        let selected = relaunched.buttons["fst.songs.sort.direction.descending"]
        XCTAssertTrue(selected.waitForExistence(timeout: 10))
        XCTAssertTrue(selected.isSelected, "The restored direction must be accessible as selected")
    }
}
