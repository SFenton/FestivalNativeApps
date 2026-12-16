import UIKit
import XCTest

/// Fixture-backed native journeys for the Songs catalogue: Sort, Filter, the selected-player score/Shop pipeline, publication rollover and accessibility evidence.
///
/// Migrated from the legacy `FestivalMobileUITests` monolith (Wave 3 UX-test triage). Shared
/// fixture-launch, Settings/Filter/Sort scrolling and pixel-accessibility helpers live in
/// ``SongsUITestSupport`` so this file, ``SongDetailJourneyTests`` and ``ShopJourneyTests`` can
/// each carry only their own journeys.
final class SongsJourneyTests: XCTestCase {
    /// A selected card grows when actual largest Dynamic Type reaches native layout.
    ///
    /// - Throws: A missing icon state or accessibility-size row clipped at its old height.
    @MainActor
    func testSelectedInstrumentChipsRemainReachableAtLargestText() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        let row = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        SongsUITestSupport.viewFixturePlayer("fixture-player-2", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        XCTAssertTrue(SongsUITestSupport.chipEntries(for: "fixture-pulse", in: app).contains("Drums, scored"))
        let normalHeight = row.frame.height
        SongsUITestSupport.record(app, name: "songs-default-chips-normal-type")

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_CLEAR_PROFILE")
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_SONG_CARDS")
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        let enlarged = app.buttons["fst.songs.row.fixture-pulse"]
        let list = app.collectionViews["fst.songs.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        for _ in 0..<6 {
            if enlarged.exists && enlarged.isHittable { break }
            list.swipeUp()
        }
        XCTAssertTrue(enlarged.waitForExistence(timeout: 10))
        XCTAssertTrue(enlarged.isHittable, "The selected Pulse row could not be scrolled into view")
        let scoreLoaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Drums, scored"),
            object: enlarged
        )
        XCTAssertEqual(XCTWaiter.wait(for: [scoreLoaded], timeout: 15), .completed)
        let loadedChips = SongsUITestSupport.chipEntries(for: "fixture-pulse", in: app)
        XCTAssertEqual(loadedChips.count, 9)
        XCTAssertTrue(loadedChips.contains("Lead, full combo"))
        XCTAssertTrue(loadedChips.contains("Drums, scored"))
        XCTAssertGreaterThan(enlarged.frame.height, normalHeight * 1.2)
        let chipGroup = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.instrument-status.fixture-pulse").firstMatch
        let visibleTop = list.frame.minY + 8
        let tabBar = app.tabBars.firstMatch
        let visibleBottom = (tabBar.exists
            ? tabBar.frame.minY : app.windows.firstMatch.frame.maxY) - 8
        for _ in 0..<6 {
            if !chipGroup.exists {
                list.swipeUp()
                continue
            }
            let frame = chipGroup.frame
            if frame.minY >= visibleTop && frame.maxY <= visibleBottom { break }
            if frame.maxY > visibleBottom {
                list.swipeUp()
            } else {
                list.swipeDown()
            }
        }
        XCTAssertTrue(chipGroup.isHittable, "Visible chip status stayed behind system navigation")
        XCTAssertGreaterThanOrEqual(chipGroup.frame.minY, visibleTop)
        XCTAssertLessThanOrEqual(chipGroup.frame.maxY, visibleBottom)
        SongsUITestSupport.record(app, name: "songs-default-chips-accessibility-xxxlarge")
        try SongsUITestSupport.deselectFixturePlayer(in: app)
    }

    /// The chip-only AX layout must not replace anonymous row navigation.
    ///
    /// - Throws: A clipped anonymous catalogue row or offscreen Detail destination.
    @MainActor
    func testAnonymousSongsRowAtLargestTextRetainsDetailNavigation() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        let list = app.collectionViews["fst.songs.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        for _ in 0..<6 {
            if orbit.exists && orbit.isHittable { break }
            list.swipeUp()
        }
        XCTAssertTrue(orbit.isHittable)
        XCTAssertTrue(orbit.label.contains("Fixture Orbit"))
        XCTAssertTrue(orbit.label.contains("Synthetic Quartet"))
        XCTAssertFalse(app.descendants(matching: .any).matching(
            identifier: "fst.songs.instrument-status.fixture-orbit"
        ).firstMatch.exists)
        SongsUITestSupport.record(app, name: "songs-anonymous-row-largest-text")
        orbit.tap()
        XCTAssertTrue(app.staticTexts["Fixture Orbit"].waitForExistence(timeout: 10))
    }

    /// Applied Settings and cold launch must affect one chosen player's real score card.
    ///
    /// - Throws: Stale anonymous rows, ignored switches, or disk-cached scores.
    @MainActor
    func testSelectedPlayerMetadataAndColdRelaunchRespectSettings() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launch()
        let row = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        SongsUITestSupport.showSelectedScoreMetadata(in: app)
        SongsUITestSupport.viewFixturePlayer("fixture-player-1", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 10))

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let score = app.switches["fst.settings.metadata.score"]
        ShellUITestSupport.openSettingsTopic("metadata", showing: score, in: app)
        SongsUITestSupport.reveal(score, in: app, scrollingUp: true)
        XCTAssertTrue(score.isEnabled)
        let originalScore = try XCTUnwrap(score.value as? String)
        SongsUITestSupport.setSwitch(score, to: "1")
        let percentage = app.switches["fst.settings.metadata.percentage"]
        SongsUITestSupport.reveal(percentage, in: app, scrollingUp: true)
        let originalPercentage = try XCTUnwrap(percentage.value as? String)
        SongsUITestSupport.setSwitch(percentage, to: "1")
        let lead = app.switches["fst.settings.instrument.Solo_Guitar"]
        ShellUITestSupport.openSettingsTopic("instruments", showing: lead, in: app)
        SongsUITestSupport.reveal(lead, in: app, scrollingUp: false)
        let originalLead = try XCTUnwrap(lead.value as? String)
        SongsUITestSupport.setSwitch(lead, to: "1")
        let filtering = app.switches["Filter Invalid Scores"]
        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: filtering, in: app)
        SongsUITestSupport.reveal(filtering, in: app, scrollingUp: false)
        let originalFilter = try XCTUnwrap(filtering.value as? String)
        SongsUITestSupport.setSwitch(filtering, to: "0")

        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("Score 99,900"))
        XCTAssertTrue(row.label.contains("Accuracy 97.9 percent"))
        SongsUITestSupport.record(app, name: "songs-player-score-and-percentage-enabled")

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        ShellUITestSupport.openSettingsTopic("metadata", showing: score, in: app)
        SongsUITestSupport.reveal(score, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(score, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertFalse(row.label.contains("Score 99,900"))
        XCTAssertTrue(row.label.contains("Accuracy 97.9 percent"))
        SongsUITestSupport.record(app, name: "songs-profile-score-hidden-percentage-retained")

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        ShellUITestSupport.openSettingsTopic("metadata", showing: score, in: app)
        SongsUITestSupport.reveal(score, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(score, to: "1")
        SongsUITestSupport.reveal(percentage, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(percentage, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(row.label.contains("Score 99,900"))
        XCTAssertFalse(row.label.contains("Accuracy 97.9 percent"))

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        ShellUITestSupport.openSettingsTopic("metadata", showing: percentage, in: app)
        SongsUITestSupport.reveal(percentage, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(percentage, to: "1")
        ShellUITestSupport.openSettingsTopic("instruments", showing: lead, in: app)
        SongsUITestSupport.reveal(lead, in: app, scrollingUp: false)
        SongsUITestSupport.setSwitch(lead, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(row.label.contains("No Bass score"))
        XCTAssertTrue(
            app.buttons["fst.songs.row.fixture-orbit"].label
                .contains("Bass is not charted"),
            "A hidden Lead score reappeared on an uncharted Bass song"
        )
        SongsUITestSupport.record(app, name: "songs-hidden-lead-reveals-bass-status")

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        ShellUITestSupport.openSettingsTopic("instruments", showing: lead, in: app)
        SongsUITestSupport.reveal(lead, in: app, scrollingUp: false)
        SongsUITestSupport.setSwitch(lead, to: "1")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(row.label.contains("Score 99,900"))

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_CLEAR_PROFILE")
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_SONG_CARDS")
        app.launch()
        let restored = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(restored.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["fst.shell.profile"].label.contains("Fixture Player 1"))
        let restoredScore = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Score 99,900"),
            object: restored
        )
        XCTAssertEqual(XCTWaiter.wait(for: [restoredScore], timeout: 15), .completed)
        SongsUITestSupport.record(app, name: "songs-player-identity-restored-scores-refetched")

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(score, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(score, to: originalScore)
        SongsUITestSupport.reveal(percentage, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(percentage, to: originalPercentage)
        SongsUITestSupport.reveal(lead, in: app, scrollingUp: false)
        SongsUITestSupport.setSwitch(lead, to: originalLead)
        SongsUITestSupport.reveal(filtering, in: app, scrollingUp: false)
        SongsUITestSupport.setSwitch(filtering, to: originalFilter)
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        try SongsUITestSupport.deselectFixturePlayer(in: app)
    }

    /// A coherent long-title, seven-digit and Shop case must reflow without a new API.
    ///
    /// - Throws: An unavailable edge profile, clipped score/pill or stalled iPad sidebar.
    @MainActor
    func testLongScoreMetadataAndShopRemainReachableAcrossWidths() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = ProcessInfo.processInfo.environment["FST_METADATA_FIXTURE_URL"]
            ?? "http://127.0.0.1:8776"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launch()
        let row = app.buttons["fst.songs.row.fixture-marathon"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        SongsUITestSupport.showSelectedScoreMetadata(in: app)
        SongsUITestSupport.viewFixturePlayer("fixture-edge", query: "Fixture Edge", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        let score = SongsUITestSupport.metadataElement("score", songId: "fixture-marathon", in: app)
        let accuracy = SongsUITestSupport.metadataElement("accuracy", songId: "fixture-marathon", in: app)
        let difficulty = SongsUITestSupport.metadataElement("difficulty", songId: "fixture-marathon", in: app)
        XCTAssertTrue(score.waitForExistence(timeout: 15))
        XCTAssertTrue(accuracy.waitForExistence(timeout: 10))
        XCTAssertTrue(difficulty.waitForExistence(timeout: 10))
        XCTAssertEqual(score.label, "Score 1,234,567")
        XCTAssertEqual(accuracy.label, "Full combo, accuracy 97.9 percent")
        XCTAssertTrue(row.label.contains(
            "A Very Long Synthetic Festival Anthem with an Extended Encore"
        ))
        XCTAssertTrue(row.label.contains(
            "Synthetic Quartet Featuring an Extended Ensemble"
        ))
        XCTAssertTrue(row.label.contains("2026 · 6:06"))
        let lastPlayed = SongsUITestSupport.metadataElement(
            "lastPlayed", songId: "fixture-marathon", in: app
        )
        XCTAssertTrue(lastPlayed.waitForExistence(timeout: 10))
        XCTAssertTrue(lastPlayed.label.contains("Last played"))
        XCTAssertTrue(lastPlayed.label.contains("2026"))
        let fieldLabels = row.label
        let difficultyIndex = try XCTUnwrap(
            fieldLabels.range(of: difficulty.label)
        ).lowerBound
        let lastPlayedIndex = try XCTUnwrap(
            fieldLabels.range(of: lastPlayed.label)
        ).lowerBound
        XCTAssertLessThan(difficultyIndex, lastPlayedIndex)
        XCTAssertFalse(difficulty.frame.intersects(lastPlayed.frame))
        XCTAssertLessThanOrEqual(abs(score.frame.maxX - lastPlayed.frame.maxX), 2)
        let shop = app.descendants(matching: .any).matching(
            identifier: "fst.songs.shop-badge.fixture-marathon"
        ).firstMatch
        XCTAssertTrue(shop.waitForExistence(timeout: 10))
        XCTAssertFalse(shop.frame.intersects(score.frame))
        XCTAssertTrue(row.isHittable)
        SongsUITestSupport.record(app, name: "songs-long-title-seven-digit-shop-score")

        if UIDevice.current.userInterfaceIdiom == .pad {
            SongsUITestSupport.collapseSidebarOnPad(app)
            XCTAssertTrue(score.waitForExistence(timeout: 10))
            XCTAssertEqual(score.label, "Score 1,234,567")
            XCTAssertLessThanOrEqual(abs(score.frame.maxX - lastPlayed.frame.maxX), 2)
            SongsUITestSupport.record(app, name: "ipad-long-metadata-sidebar-hidden")
            let restore = app.buttons.matching(
                NSPredicate(format: "label CONTAINS[c] %@", "sidebar")
            ).firstMatch
            XCTAssertTrue(restore.waitForExistence(timeout: 10))
            restore.tap()
            XCTAssertTrue(shop.isHittable)
        }

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_CLEAR_PROFILE")
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_SONG_CARDS")
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        let list = app.collectionViews["fst.songs.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        let restored = app.buttons["fst.songs.row.fixture-marathon"]
        for _ in 0..<5 {
            if restored.exists && restored.isHittable { break }
            list.swipeUp()
        }
        XCTAssertTrue(restored.isHittable)
        let scoreLoaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Score 1,234,567"),
            object: restored
        )
        XCTAssertEqual(XCTWaiter.wait(for: [scoreLoaded], timeout: 15), .completed)
        XCTAssertTrue(restored.label.contains("Full combo, accuracy 97.9 percent"))
        XCTAssertTrue(restored.label.contains("Song intensity 3 of 7"))
        XCTAssertTrue(restored.label.contains("Last played"))
        XCTAssertTrue(restored.label.contains("2026 · 6:06"))
        let tabs = app.tabBars.firstMatch
        let visibleBottom = (tabs.exists
            ? tabs.frame.minY : app.windows.firstMatch.frame.maxY) - 8
        for _ in 0..<6 {
            if shop.exists && shop.frame.maxY <= visibleBottom { break }
            list.swipeUp()
        }
        XCTAssertTrue(shop.isHittable)
        XCTAssertLessThanOrEqual(shop.frame.maxY, visibleBottom)
        XCTAssertTrue(lastPlayed.isHittable)
        let axStars = SongsUITestSupport.metadataElement(
            "stars", songId: "fixture-marathon", in: app
        )
        XCTAssertTrue(axStars.isHittable)
        XCTAssertEqual(axStars.label, "5 stars")
        XCTAssertFalse(shop.frame.intersects(lastPlayed.frame))
        XCTAssertLessThanOrEqual(
            abs(shop.frame.maxX - lastPlayed.frame.maxX), 2,
            "Wrapped Last Played must share the Shop badge's trailing card edge"
        )
        let width = app.windows.firstMatch.frame.width
        if width == 402 || width == 466 {
            let painted = RecognizedText.recognize(lastPlayed, label: lastPlayed.label, frame: lastPlayed.frame)
            XCTAssertTrue(RecognizedText.showsWhole(lastPlayed.label, in: painted.text))
            XCTAssertLessThan(try XCTUnwrap(painted.leftEdgeSpread), 8, "Wrapped date lines start at the same edge")
        }
        SongsUITestSupport.record(app, name: "songs-long-metadata-accessibility-xxxlarge")
        try SongsUITestSupport.deselectFixturePlayer(in: app)
    }

    #if compiler(>=6.4.4) && targetEnvironment(simulator)
    /// Keep a selected player's score and FC readable when the same Songs list changes displays.
    @MainActor
    func testScoreMetadataSurvivesPhysicalDuoDisplays() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            environment["FST_DUO_SONGS_HINGE_TEST"] == "1"
                && (environment["SIMULATOR_DEVICE_NAME"] ?? "").contains("Duo"),
            "Opt in on a dedicated iPhone Duo with the metadata-edge fixture"
        )
        guard #available(iOS 27.3, *) else { throw XCTSkip("Needs the iOS 27.3 hinge runtime") }
        continueAfterFailure = false
        let origin = try XCTUnwrap(environment["FST_METADATA_FIXTURE_URL"])
        let url = try XCTUnwrap(URLComponents(string: origin))
        XCTAssertEqual(url.scheme, "http")
        XCTAssertEqual(url.host, "127.0.0.1")
        let app = FestivalApp.makeApp([
            "FST_API_BASE_URL": origin,
            "FST_DEBUG_PROFILE": "fixture-edge:Fixture Edge Player",
            "FST_DEBUG_TAB": "songs",
            "FST_DEBUG_STILL_BACKGROUND": "1",
        ])
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.settings.showInstrumentIcons", "NO", "-fst.settings.showLead", "YES",
            "-fst.settings.metadataScore", "YES", "-fst.settings.metadataPercentage", "YES",
            "-fst.settings.metadataLastPlayed", "YES", "-fst.settings.hideShop", "NO",
            "-fst.settings.disableShopHighlighting", "NO", "-fst.settings.enableVisualOrder", "NO",
            "-fst.settings.filterInvalidScores", "NO", "-fst.songs.sortMode", "title",
        ]
        let device = XCUIDevice.shared
        let hinge = try XCTUnwrap(device.hinge)
        let originalAngle = hinge.angle
        let originalOrientation = device.orientation
        defer {
            app.terminate()
            device.orientation = originalOrientation
            hinge.angle = originalAngle
        }
        device.orientation = .portrait
        hinge.angle = 0
        app.launch()

        let cover = CGSize(width: 466, height: 678)
        let inner = CGSize(width: 951, height: 669)
        let window = app.windows.firstMatch
        let song = "fixture-marathon"
        let score = SongsUITestSupport.metadataElement("score", songId: song, in: app)
        let accuracy = SongsUITestSupport.metadataElement("accuracy", songId: song, in: app)
        let date = SongsUITestSupport.metadataElement("lastPlayed", songId: song, in: app)
        let tile = app.descendants(matching: .any)["fst.songs.profile-panel.\(song).Solo_Guitar"].firstMatch
        let shop = app.descendants(matching: .any)["fst.songs.shop-bag.\(song)"].firstMatch
        let filter = app.descendants(matching: .any)["fst.songs.filter-field"].firstMatch
        let scoreLabel = "Score 1,234,567"
        let accuracyLabel = "Full combo, accuracy 97.9 percent"
        for (pose, angle, size) in [
            ("cover", CGFloat.zero, cover), ("flat", CGFloat.pi, inner),
            ("book", CGFloat.pi / 2, inner), ("cover-return", CGFloat.zero, cover),
        ] {
            hinge.angle = angle
            XCTAssertTrue(FeedbackJourney.waitUntil(timeout: 15) {
                abs(hinge.angle - angle) < 0.05 && abs(window.frame.width - size.width) < 1
                    && abs(window.frame.height - size.height) < 1
                    && (pose != "book" || (filter.isHittable && filter.frame.minX >= window.frame.midX))
            }, "\(pose): expected \(size), got \(window.frame) at \(hinge.angle) rad")
            let metadata = angle == 0 ? [score, accuracy, date] : [tile]
            let ready = FeedbackJourney.waitUntil(timeout: 15) {
                guard shop.isHittable, metadata.allSatisfy(\.isHittable) else { return false }
                if angle == 0 {
                    return score.label == scoreLabel && accuracy.label == accuracyLabel && date.label.hasPrefix("Last played")
                }
                return tile.label.hasPrefix("Lead: ") && tile.label.contains(scoreLabel) && tile.label.contains(accuracyLabel)
            }
            SongsUITestSupport.record(app, name: "songs-score-metadata-\(pose)")
            XCTAssertTrue(ready, "\(pose): the scored row did not expose \(angle == 0 ? "inline fields" : "the Lead tile")")
            XCTAssertEqual(shop.label, "In the Item Shop")
            let frame = window.frame
            for element in metadata + [shop] {
                XCTAssertTrue(frame.contains(element.frame), "\(pose): \(element.label) is outside the visible window")
            }
            if pose == "book" {
                XCTAssertGreaterThanOrEqual(tile.frame.minX, frame.midX, "The Lead tile crosses the book fold")
                XCTAssertLessThanOrEqual(shop.frame.maxX, frame.midX, "The Shop bag crosses the book fold")
            }
            let frames = (metadata + [shop]).map { "\($0.label): \($0.frame)" }
            let geometry = XCTAttachment(string:
                "\(pose): \(hinge.angle) rad, window \(frame)\n" + frames.joined(separator: "\n")
            )
            geometry.name = "songs-score-metadata-\(pose)-geometry"
            geometry.lifetime = .keepAlways
            add(geometry)
            let scoreRegion = angle == 0 ? score : tile
            let painted = RecognizedText.recognize(scoreRegion, label: "1,234,567", frame: scoreRegion.frame)
            XCTAssertTrue(RecognizedText.showsWhole("1,234,567", in: painted.text), "\(pose): score is not fully painted")
        }
    }
    #endif

    /// A grouped selected-player catalogue must expose both rows above the tab bar.
    ///
    /// - Throws: Missing Shop groups, unreadable lower score row or failed full audit.
    @MainActor
    func testSelectedShopSortSongsRowsClearTabBar() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launchArguments += [
            "-fst.settings.hideShop", "NO",
            "-fst.songs.sortMode", "shop",
            "-fst.songs.sortAscending", "YES",
        ]
        app.launch()
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(pulse.waitForExistence(timeout: 15))
        SongsUITestSupport.showSelectedScoreMetadata(in: app)
        SongsUITestSupport.viewFixturePlayer("fixture-player-2", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        let sort = app.buttons["fst.songs.sort"]
        XCTAssertEqual(sort.value as? String, "Item Shop, ascending")
        let leaving = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-section.leaving-tomorrow").firstMatch
        let inShop = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-section.in-shop").firstMatch
        XCTAssertTrue(leaving.waitForExistence(timeout: 10))
        XCTAssertTrue(inShop.exists)
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        XCTAssertTrue(orbit.exists && pulse.exists)
        XCTAssertTrue(pulse.label.contains("Score 99,800"))
        XCTAssertLessThan(orbit.frame.minY, pulse.frame.minY)
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.exists)
        SongsUITestSupport.record(app, name: "songs-selected-shop-sort-tab-edge")
        XCTAssertLessThanOrEqual(
            pulse.frame.maxY, tabs.frame.minY,
            "Grouped card \(pulse.frame) extends behind tab bar \(tabs.frame)"
        )
        try app.performAccessibilityAudit(for: .all) { issue in
            guard UIDevice.current.userInterfaceIdiom == .phone,
                  UIDevice.current.systemVersion == "26.5",
                  issue.auditType == .contrast else {
                return false
            }
            XCTContext.runActivity(named: "Known iOS 26.5 fixture contrast near-pass") { _ in }
            return true
        }
    }

    /// Stage selected-player per-chart score checks and prove real Songs row changes.
    ///
    /// - Throws: Missing chart toggles, a leaked draft, unchanged rows or lost cold preference.
    @MainActor
    func testSelectedPlayerScoreFilterDraftApplyAndColdRelaunch() throws {
        throw XCTSkip("Draft/Apply/Discard sheets were replaced by immediate-apply sheets with Done (operator, 2026-09-28); this journey tests the removed discard path and needs a rewrite.")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launchArguments += [
            "-fst.settings.hideShop", "NO",
            "-fst.songs.sortMode", "title",
            "-fst.songs.sortAscending", "YES",
        ]
        app.launch()
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        XCTAssertTrue(pulse.waitForExistence(timeout: 15) && orbit.exists)
        let filter = app.buttons["fst.songs.filter"]
        XCTAssertFalse(filter.exists)
        SongsUITestSupport.viewFixturePlayer("fixture-player-2", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        filter.tap()
        let scoreSections = app.buttons["fst.songs.filter.score-sections"]
        XCTAssertTrue(scoreSections.waitForExistence(timeout: 10))
        XCTAssertEqual(scoreSections.value as? String, "Collapsed")
        scoreSections.tap()
        let allScores = app.switches["fst.songs.filter.score.global.hasScores"]
        XCTAssertTrue(allScores.waitForExistence(timeout: 10))
        XCTAssertEqual(allScores.value as? String, "0")
        let apply = app.buttons["fst.songs.filter.done"]
        XCTAssertFalse(apply.isEnabled)
        SongsUITestSupport.record(app, name: "songs-score-filter-default")
        try app.performAccessibilityAudit(for: .all)

        let drums = app.descendants(matching: .any).matching(
            identifier: "fst.songs.filter.score.instrument.Solo_Drums"
        ).firstMatch
        SongsUITestSupport.revealFilterOption(drums, in: app).tap()
        let hasDrums = app.switches["fst.songs.filter.score.chart.Solo_Drums.hasScores"]
        let readyHasDrums = SongsUITestSupport.revealFilterOption(hasDrums, in: app)
        XCTAssertEqual(readyHasDrums.value as? String, "0")
        SongsUITestSupport.setSwitch(readyHasDrums, to: "1")
        XCTAssertTrue(apply.isEnabled)
        SongsUITestSupport.record(app, name: "songs-score-filter-drums-draft")
        app.buttons["fst.songs.filter.done"].tap()
        XCTAssertTrue(app.buttons["Discard Changes"].waitForExistence(timeout: 10))
        app.buttons["Continue Editing"].tap()
        XCTAssertEqual(hasDrums.value as? String, "1")
        apply.tap()
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertFalse(orbit.exists)
        XCTAssertTrue((filter.value as? String)?.contains("1 player score check") == true)
        SongsUITestSupport.record(app, name: "songs-score-filter-has-drums")

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_CLEAR_PROFILE")
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_SONG_CARDS")
        app.launch()
        XCTAssertTrue(filter.waitForExistence(timeout: 15))
        let saved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "1 player score check"),
            object: filter
        )
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 15), .completed)
        XCTAssertTrue(pulse.waitForExistence(timeout: 15))
        XCTAssertFalse(orbit.exists)
        filter.tap()
        let reset = SongsUITestSupport.revealFilterReset(in: app)
        reset.tap()
        XCTAssertTrue(apply.isEnabled)
        apply.tap()
        XCTAssertTrue(orbit.waitForExistence(timeout: 10))
        XCTAssertEqual(filter.value as? String, "No filters")
        SongsUITestSupport.record(app, name: "songs-score-filter-reset")
    }

    /// Reach a real chart score toggle and footer at AccessibilityXXXL on iPhone.
    ///
    /// - Throws: A clipped control, unchanged score rows or an unwaived accessibility finding.
    @MainActor
    func testSelectedPlayerScoreFilterAtLargestText() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launchArguments += [
            "-fst.songs.sortMode", "title",
            "-fst.songs.sortAscending", "YES",
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        XCTAssertTrue(pulse.waitForExistence(timeout: 15) && orbit.exists)
        SongsUITestSupport.viewFixturePlayer("fixture-player-2", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        let filter = SongsUITestSupport.openFilterSheet(in: app)
        #if FST_UIKIT_PORT
        SongsUITestSupport.openFilterSubpage(
            "fst.songs.filter.score.global", title: "All Enabled Charts", in: app
        )
        #else
        let scoreSections = app.buttons["fst.songs.filter.score-sections"]
        XCTAssertTrue(scoreSections.waitForExistence(timeout: 10))
        scoreSections.tap()
        #endif
        let global = app.switches["fst.songs.filter.score.global.hasScores"]
        XCTAssertTrue(SongsUITestSupport.revealFilterOption(global, in: app).isEnabled)
        #if FST_UIKIT_PORT
        SongsUITestSupport.openFilterSubpage(
            "fst.songs.filter.score.individual", title: "Individual Charts", in: app
        )
        #else
        let drums = app.descendants(matching: .any).matching(
            identifier: "fst.songs.filter.score.instrument.Solo_Drums"
        ).firstMatch
        SongsUITestSupport.revealFilterOption(drums, in: app).tap()
        #endif
        let hasDrums = app.switches["fst.songs.filter.score.chart.Solo_Drums.hasScores"]
        SongsUITestSupport.setSwitch(SongsUITestSupport.revealFilterOption(hasDrums, in: app), to: "1")
        try app.performAccessibilityAudit(for: .all)
        #if FST_UIKIT_PORT
        SongsUITestSupport.returnToFilterRoot(in: app)
        #endif
        let apply = app.buttons["fst.songs.filter.done"]
        XCTAssertTrue(apply.isEnabled && apply.isHittable)
        try SongsUITestSupport.assertHeaderContrast(apply, in: app, leadingTextWidth: 160)
        SongsUITestSupport.record(app, name: "songs-score-filter-ax5-draft")
        apply.tap()
        XCTAssertTrue(pulse.waitForExistence(timeout: 15))
        XCTAssertFalse(orbit.exists)
        SongsUITestSupport.record(app, name: "songs-score-filter-ax5-applied")

        _ = SongsUITestSupport.openFilterSheet(in: app)
        #if !FST_UIKIT_PORT
        XCTAssertEqual(scoreSections.value as? String, "Expanded")
        #endif
        SongsUITestSupport.revealFilterReset(in: app).tap()
        XCTAssertTrue(apply.isEnabled)
        apply.tap()
        XCTAssertTrue(orbit.waitForExistence(timeout: 15))
        XCTAssertEqual(filter.value as? String, "No filters")
    }

    /// Keep saved score checks applied and enabled under Filter Invalid Scores (#615),
    /// pause them honestly while their charts are hidden, then reset every filter on
    /// deselect like the web's `resetSongSettingsForDeselect` (#359).
    ///
    /// - Throws: Raw-score filtering, hidden-chart leakage, a kept filter or stale identity.
    @MainActor
    func testPlayerScoreFilterSettingsPauseAndDeselectScope() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launchArguments += [
            "-fst.settings.hideShop", "NO",
            "-fst.songs.sortMode", "title",
            "-fst.songs.sortAscending", "YES",
        ]
        app.launch()
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        XCTAssertTrue(pulse.waitForExistence(timeout: 15) && orbit.exists)
        SongsUITestSupport.viewFixturePlayer("fixture-player-2", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        let filter = app.buttons["fst.songs.filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        // General sits above the score sections; set it before scrolling down to them.
        SongsUITestSupport.openShopFilter(in: app)
        let unavailable = app.switches["fst.songs.filter.shop-unavailable"]
        SongsUITestSupport.setSwitch(unavailable, to: "0")
        #if FST_UIKIT_PORT
        SongsUITestSupport.openFilterSubpage(
            "fst.songs.filter.score.individual", title: "Individual Charts", in: app
        )
        #else
        let scoreSections = app.buttons["fst.songs.filter.score-sections"]
        SongsUITestSupport.revealFilterOption(scoreSections, in: app).tap()
        let drums = app.descendants(matching: .any).matching(
            identifier: "fst.songs.filter.score.instrument.Solo_Drums"
        ).firstMatch
        SongsUITestSupport.revealFilterOption(drums, in: app).tap()
        #endif
        let hasDrums = app.switches["fst.songs.filter.score.chart.Solo_Drums.hasScores"]
        SongsUITestSupport.setSwitch(SongsUITestSupport.revealFilterOption(hasDrums, in: app), to: "1")
        SongsUITestSupport.closeFilterSheet(in: app)
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertFalse(orbit.exists)
        XCTAssertTrue((filter.value as? String)?.contains("Item Shop filter") == true)
        XCTAssertTrue((filter.value as? String)?.contains("1 player score check") == true)

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let invalid = app.switches["fst.settings.filter-invalid-scores"]
        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: invalid, in: app)
        SongsUITestSupport.reveal(invalid, in: app, scrollingUp: false)
        SongsUITestSupport.setSwitch(invalid, to: "1")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        // Filter Invalid Scores applies the saved checks to effective scores instead of
        // pausing them (#613, #615); every fixture score is valid, so rows don't change.
        let paused = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.score-filter-paused").firstMatch
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertFalse(orbit.exists)
        XCTAssertFalse(paused.exists)
        XCTAssertTrue((filter.value as? String)?.contains("1 player score check") == true)
        filter.tap()
        #if !FST_UIKIT_PORT
        XCTAssertEqual(scoreSections.value as? String, "Expanded")
        #endif
        let globalHas = SongsUITestSupport.revealFilterOption(
            app.switches["fst.songs.filter.score.global.hasScores"], in: app
        )
        XCTAssertTrue(globalHas.isEnabled)
        XCTAssertEqual(globalHas.label, "Has Scores")
        let globalOver = SongsUITestSupport.revealFilterOption(
            app.switches["fst.songs.filter.score.global.overThreshold"], in: app
        )
        XCTAssertTrue(globalOver.isEnabled)
        XCTAssertEqual(globalOver.label, "Over CHOpt Threshold")
        XCTAssertEqual(globalOver.value as? String, "0")
        // The re-enabled checks stay full-size switch rows. The sheet's whole-page audit has
        // open findings in rows this change leaves alone (accessibility.md, Open findings).
        XCTAssertGreaterThanOrEqual(globalHas.frame.height, 43)
        XCTAssertGreaterThanOrEqual(globalOver.frame.height, 43)
        SongsUITestSupport.record(app, name: "songs-score-filter-invalid-score-mode-global")
        let savedDrums = SongsUITestSupport.revealFilterOption(hasDrums, in: app)
        XCTAssertTrue(savedDrums.isEnabled)
        XCTAssertEqual(savedDrums.value as? String, "1")
        let overDrums = SongsUITestSupport.revealFilterOption(
            app.switches["fst.songs.filter.score.chart.Solo_Drums.overThreshold"], in: app
        )
        XCTAssertTrue(overDrums.isEnabled)
        XCTAssertEqual(overDrums.label, "Drums Over CHOpt Threshold")
        XCTAssertGreaterThanOrEqual(savedDrums.frame.height, 43)
        XCTAssertGreaterThanOrEqual(overDrums.frame.height, 43)
        XCTAssertFalse(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "paused while Filter Invalid Scores")
        ).firstMatch.exists)
        SongsUITestSupport.record(app, name: "songs-score-filter-invalid-score-mode-enabled")
        SongsUITestSupport.closeFilterSheet(in: app)
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertFalse(orbit.exists)

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(invalid, in: app, scrollingUp: false)
        SongsUITestSupport.setSwitch(invalid, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertFalse(orbit.exists)
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let drumsVisibility = app.switches["fst.settings.instrument.Solo_Drums"]
        ShellUITestSupport.openSettingsTopic("instruments", showing: drumsVisibility, in: app)
        SongsUITestSupport.reveal(drumsVisibility, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(drumsVisibility, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(pulse.exists && orbit.exists)
        XCTAssertTrue(paused.waitForExistence(timeout: 10))
        XCTAssertTrue(paused.label.contains("hidden in Settings"))
        XCTAssertTrue((filter.value as? String)?.contains("1 player score check") == true)
        SongsUITestSupport.record(app, name: "songs-score-filter-hidden-chart-paused")

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(drumsVisibility, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(drumsVisibility, to: "1")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertFalse(orbit.exists)
        try SongsUITestSupport.deselectFixturePlayer(in: app)
        SongsUITestSupport.reshowSongsToolbar(in: app)
        SongsUITestSupport.record(app, name: "songs-filters-reset-after-deselect")
        let reset = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "No filters"),
            object: filter
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [reset], timeout: 10), .completed,
            "After deselect Filter value: \(filter.value as? String ?? "<missing>"); "
                + "rows: \(pulse.exists), \(orbit.exists)"
        )
        XCTAssertTrue(pulse.exists && orbit.exists)
        XCTAssertFalse(paused.exists, "No score-filter notice without a player (#359)")
        SongsUITestSupport.viewFixturePlayer("fixture-player-1", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        let stillReset = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "No filters"),
            object: filter
        )
        XCTAssertEqual(XCTWaiter.wait(for: [stillReset], timeout: 10), .completed)
        XCTAssertTrue(pulse.waitForExistence(timeout: 10) && orbit.exists)
    }

    /// A selected player's Shop Filter stages choices and persists only Apply.
    ///
    /// - Throws: Anonymous Filter leakage, a discarded draft, unchanged rows or lost preference.
    @MainActor
    func testSelectedShopFilterDraftApplyDiscardAndRelaunch() throws {
        throw XCTSkip("Draft/Apply/Discard sheets were replaced by immediate-apply sheets with Done (operator, 2026-09-28); this journey tests the removed discard path and needs a rewrite.")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-single"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launch()
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let hidden = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: hidden, in: app)
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        let originallyHidden = try XCTUnwrap(hidden.value as? String)
        SongsUITestSupport.setSwitch(hidden, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        XCTAssertTrue(pulse.waitForExistence(timeout: 15))
        XCTAssertTrue(orbit.exists)
        let filter = app.buttons["fst.songs.filter"]
        XCTAssertFalse(filter.exists, "Source mobile Filter requires an available player")

        SongsUITestSupport.viewFixturePlayer("fixture-player-1", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        SongsUITestSupport.openSongsFilter(in: app)
        let inShop = app.switches["fst.songs.filter.in-shop"]
        let leaving = app.switches["fst.songs.filter.leaving"]
        let apply = app.buttons["fst.songs.filter.done"]
        XCTAssertEqual(inShop.value as? String, "0")
        XCTAssertEqual(leaving.value as? String, "0")
        XCTAssertFalse(apply.isEnabled)
        let available = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"), object: inShop
        )
        XCTAssertEqual(XCTWaiter.wait(for: [available], timeout: 15), .completed)
        SongsUITestSupport.record(app, name: "songs-player-shop-filter-default")
        try app.performAccessibilityAudit(for: .all)

        SongsUITestSupport.setSwitch(inShop, to: "1")
        XCTAssertTrue(apply.isEnabled)
        app.buttons["fst.songs.filter.done"].tap()
        XCTAssertTrue(app.buttons["Discard Changes"].waitForExistence(timeout: 10))
        app.buttons["Continue Editing"].tap()
        XCTAssertEqual(inShop.value as? String, "1")
        apply.tap()
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertFalse(orbit.exists)
        XCTAssertEqual(filter.value as? String, "In Shop")
        SongsUITestSupport.record(app, name: "songs-player-filtered-in-shop")

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_CLEAR_PROFILE")
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_SONG_CARDS")
        app.launch()
        XCTAssertTrue(filter.waitForExistence(timeout: 15))
        for _ in 0..<100 {
            if pulse.exists && !orbit.exists
                && (filter.value as? String) == "In Shop" { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(pulse.exists)
        XCTAssertFalse(orbit.exists)
        SongsUITestSupport.openSongsFilter(in: app)
        let reset = app.buttons["fst.songs.filter.reset"]
        for _ in 0..<6 {
            if reset.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(reset.isHittable)
        reset.tap()
        XCTAssertTrue(apply.isEnabled)
        apply.tap()
        XCTAssertTrue(orbit.waitForExistence(timeout: 10))
        XCTAssertEqual(filter.value as? String, "No filters")
        SongsUITestSupport.record(app, name: "songs-player-shop-filter-reset")

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: originallyHidden)
    }

    /// Keep saved Item Shop filters honest across hide, failure, true empty and deselection.
    ///
    /// - Throws: A hidden song, fabricated empty feed, lost setting or unreachable Reset.
    @MainActor
    func testSelectedShopFilterPausesAndRecoversAcrossShopStates() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-single"
        app.launch()
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let hidden = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: hidden, in: app)
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        let originallyHidden = try XCTUnwrap(hidden.value as? String)
        SongsUITestSupport.setSwitch(hidden, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        SongsUITestSupport.viewFixturePlayer("fixture-player-1", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        let filter = app.buttons["fst.songs.filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        SongsUITestSupport.openShopFilter(in: app)
        let unavailable = app.switches["fst.songs.filter.shop-unavailable"]
        SongsUITestSupport.setSwitch(unavailable, to: "0")
        SongsUITestSupport.closeFilterSheet(in: app)
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertFalse(orbit.exists)

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: "1")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        let paused = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.filter-paused").firstMatch
        XCTAssertTrue(paused.waitForExistence(timeout: 10))
        XCTAssertTrue(paused.label.contains("Shop is hidden"))
        XCTAssertTrue(orbit.waitForExistence(timeout: 10))
        _ = SongsUITestSupport.openFilterSheet(in: app)
        XCTAssertFalse(app.descendants(matching: .any)
            .matching(identifier: "fst.songs.filter.shop").firstMatch.exists,
            "Item Shop accordion is hidden with the Shop, like web")
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(identifier: "fst.songs.filter.double-bass").firstMatch.exists)
        SongsUITestSupport.closeFilterSheet(in: app)
        SongsUITestSupport.record(app, name: "songs-player-filter-paused-while-shop-hidden")

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertFalse(paused.exists)
        XCTAssertFalse(orbit.exists)
        XCTAssertTrue(pulse.exists)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_CLEAR_PROFILE")
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_SONG_CARDS")
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-error"
        app.launch()
        let shopPause = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "Shop data loads"),
            object: paused
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [shopPause], timeout: 15), .completed,
            "Expected a Shop-specific pause; last notice: \(paused.label)"
        )
        XCTAssertTrue(orbit.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-error").firstMatch.exists)
        SongsUITestSupport.openShopFilter(in: app)
        XCTAssertEqual(unavailable.value as? String, "0")
        XCTAssertTrue(app.staticTexts[
            "Item Shop filters need matching public Songs and Shop data."
        ].exists)
        SongsUITestSupport.closeFilterSheet(in: app)
        SongsUITestSupport.record(app, name: "songs-player-filter-paused-on-shop-error")

        app.terminate()
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-empty"
        app.launch()
        XCTAssertTrue(app.staticTexts["No Results"].waitForExistence(timeout: 15))
        XCTAssertFalse(paused.exists)
        XCTAssertTrue(app.staticTexts["No songs match your filters."].exists)
        XCTAssertFalse(pulse.exists)
        SongsUITestSupport.record(app, name: "songs-player-filter-validated-empty-shop")

        app.terminate()
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-single"
        app.launch()
        XCTAssertTrue(pulse.waitForExistence(timeout: 15))
        XCTAssertFalse(orbit.exists)
        try SongsUITestSupport.deselectFixturePlayer(in: app)
        SongsUITestSupport.reshowSongsToolbar(in: app)
        // Web `resetSongSettingsForDeselect` (#359): deselecting resets General filters too.
        let reset = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "No filters"), object: filter
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [reset], timeout: 15), .completed,
            "Deselect resets every filter; value: \(filter.value as? String ?? "<missing>")"
        )
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertTrue(orbit.waitForExistence(timeout: 10))
        XCTAssertFalse(paused.exists)
        // General filters still work without a profile.
        SongsUITestSupport.openShopFilter(in: app)
        XCTAssertFalse(app.buttons["fst.songs.filter.score-sections"].exists,
                       "Without a profile only General filters are shown")
        XCTAssertEqual(unavailable.value as? String, "1")
        SongsUITestSupport.setSwitch(unavailable, to: "0")
        SongsUITestSupport.closeFilterSheet(in: app)
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertFalse(orbit.exists)
        XCTAssertEqual(filter.value as? String, "Item Shop filter")
        SongsUITestSupport.openSongsFilter(in: app)
        SongsUITestSupport.record(app, name: "songs-anonymous-general-filter-sheet")
        SongsUITestSupport.revealFilterReset(in: app).tap()
        SongsUITestSupport.closeFilterSheet(in: app)
        XCTAssertTrue(orbit.waitForExistence(timeout: 10))
        XCTAssertTrue(filter.exists, "Filter stays available without a profile")
        XCTAssertEqual(filter.value as? String, "No filters")
        SongsUITestSupport.record(app, name: "songs-anonymous-shop-filter-cleared")

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: originallyHidden)
    }

    /// Verify Shop Filter actions and controls grow and remain reachable at AX5.
    ///
    /// - Throws: A stale draft, clipped footer, unscaled glyphs or failed manufacturer audit.
    @MainActor
    func testSelectedShopFilterAtLargestText() throws {
        throw XCTSkip("Draft/Apply/Discard sheets were replaced by immediate-apply sheets with Done (operator, 2026-09-28); this journey tests the removed discard path and needs a rewrite.")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-single"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launch()
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let hidden = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: hidden, in: app)
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        let originallyHidden = try XCTUnwrap(hidden.value as? String)
        SongsUITestSupport.setSwitch(hidden, to: "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        SongsUITestSupport.viewFixturePlayer("fixture-player-1", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        SongsUITestSupport.openSongsFilter(in: app)
        let inShop = app.switches["fst.songs.filter.in-shop"]
        let apply = app.buttons["fst.songs.filter.done"]
        let available = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"), object: inShop
        )
        XCTAssertEqual(XCTWaiter.wait(for: [available], timeout: 15), .completed)
        SongsUITestSupport.setSwitch(inShop, to: "1")
        XCTAssertTrue(apply.isEnabled)
        let normalGlyphHeight = try SongsUITestSupport.brightGlyphHeight(in: apply)
        app.buttons["fst.songs.filter.done"].tap()
        XCTAssertTrue(app.buttons["Discard Changes"].waitForExistence(timeout: 10))
        app.buttons["Discard Changes"].tap()

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_CLEAR_PROFILE")
        app.launchEnvironment.removeValue(forKey: "FST_UI_TEST_RESET_SONG_CARDS")
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        XCTAssertTrue(app.buttons["fst.songs.filter"].waitForExistence(timeout: 15))
        SongsUITestSupport.openSongsFilter(in: app)
        let reset = SongsUITestSupport.revealFilterReset(in: app)
        XCTAssertTrue(reset.isHittable)
        let footerBottom = app.windows.firstMatch.frame.maxY - 16
        XCTAssertTrue(apply.isHittable)
        XCTAssertLessThanOrEqual(apply.frame.maxY, footerBottom)
        XCTAssertEqual(inShop.value as? String, "0")
        SongsUITestSupport.setSwitch(inShop, to: "1")
        XCTAssertTrue(apply.isEnabled)
        let largeGlyphHeight = try SongsUITestSupport.brightGlyphHeight(in: apply)
        XCTAssertGreaterThan(
            Double(largeGlyphHeight), Double(normalGlyphHeight) * 1.35,
            "Filter Apply glyphs did not scale with Dynamic Type"
        )
        try SongsUITestSupport.assertHeaderContrast(apply, in: app, leadingTextWidth: 160)
        SongsUITestSupport.record(app, name: "songs-player-shop-filter-ax5-sheet")
        try app.performAccessibilityAudit(for: .all)
        apply.tap()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"]
            .waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["fst.songs.row.fixture-orbit"].exists)
        SongsUITestSupport.record(app, name: "songs-player-shop-filter-ax5-applied")

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: originallyHidden)
    }

    /// Native Sort stages changes, persists rows and audits reachable modal text.
    ///
    /// - Throws: Wrong row order, silent discard, lost preference or visible contrast.
    @MainActor
    func testAnonymousSongsSortDraftApplyDiscardAndRelaunch() throws {
        throw XCTSkip("Draft/Apply/Discard sheets were replaced by immediate-apply sheets with Done (operator, 2026-09-28); this journey tests the removed discard path and needs a rewrite.")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        let sort = app.buttons["fst.songs.sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 10))
        if (sort.value as? String) != "Title, ascending" {
            let savedSort = try XCTUnwrap(sort.value as? String)
            sort.tap()
            let initialDirection = app.segmentedControls["fst.songs.sort.direction"]
            XCTAssertTrue(initialDirection.waitForExistence(timeout: 10))
            XCTAssertTrue(
                initialDirection.buttons[
                    savedSort.hasSuffix("descending") ? "Descending" : "Ascending"
                ].isSelected,
                "Saved \(savedSort) did not initialize the modal draft"
            )
            SongsUITestSupport.record(app, name: "songs-sort-before-baseline-reset")
            SongsUITestSupport.revealSortReset(in: app).tap()
            SongsUITestSupport.record(app, name: "songs-sort-after-baseline-reset")
            let initialApply = app.buttons["fst.songs.sort.done"]
            for _ in 0..<30 {
                if initialApply.isEnabled { break }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            XCTAssertTrue(initialApply.isEnabled, "Could not restore the default sort")
            initialApply.tap()
            XCTAssertEqual(sort.value as? String, "Title, ascending")
        }
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(orbit.waitForExistence(timeout: 15))
        XCTAssertTrue(pulse.exists)
        XCTAssertLessThan(orbit.frame.minY, pulse.frame.minY)

        sort.tap()
        SongsUITestSupport.record(app, name: "songs-sort-default-sheet")
        if UIDevice.current.userInterfaceIdiom == .phone {
            try app.performAccessibilityAudit(for: .all)
        } else {
            try SongsUITestSupport.assertHeaderContrast(app.staticTexts["Sort Songs"], in: app)
        }
        let direction = app.segmentedControls["fst.songs.sort.direction"]
        XCTAssertTrue(direction.waitForExistence(timeout: 10))
        let descending = direction.buttons["Descending"]
        XCTAssertTrue(descending.exists)
        let apply = app.buttons["fst.songs.sort.done"]
        XCTAssertFalse(apply.isEnabled)
        let artist = app.buttons["Artist"]
        XCTAssertTrue(artist.exists)
        artist.tap()
        XCTAssertTrue(apply.isEnabled, "Choosing Artist did not change the sort draft")
        app.buttons["Title"].tap()
        XCTAssertFalse(apply.isEnabled, "Restoring Title did not clear the sort draft")
        descending.tap()
        XCTAssertTrue(descending.isSelected)
        SongsUITestSupport.record(app, name: "songs-sort-draft-descending")
        if UIDevice.current.userInterfaceIdiom == .phone {
            try app.performAccessibilityAudit(for: .all)
        } else {
            try SongsUITestSupport.assertHeaderContrast(app.buttons["fst.songs.sort.done"], in: app)
        }
        XCTAssertTrue(apply.isEnabled, "Changing direction did not create a draft")
        app.buttons["fst.songs.sort.done"].tap()
        let continueEditing = app.buttons["Continue Editing"]
        XCTAssertTrue(continueEditing.waitForExistence(timeout: 10))
        continueEditing.tap()
        XCTAssertTrue(descending.isSelected)
        XCTAssertTrue(apply.isEnabled)
        app.buttons["fst.songs.sort.done"].tap()
        let discard = app.buttons["Discard Changes"]
        XCTAssertTrue(discard.waitForExistence(timeout: 10))
        discard.tap()
        XCTAssertLessThan(orbit.frame.minY, pulse.frame.minY)

        sort.tap()
        XCTAssertTrue(direction.buttons["Ascending"].isSelected)
        descending.tap()
        XCTAssertTrue(apply.isEnabled)
        apply.tap()
        for _ in 0..<30 {
            if pulse.frame.minY < orbit.frame.minY { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertLessThan(pulse.frame.minY, orbit.frame.minY)
        XCTAssertEqual(sort.value as? String, "Title, descending")
        SongsUITestSupport.record(app, name: "songs-title-descending")

        app.terminate()
        app.launch()
        XCTAssertTrue(pulse.waitForExistence(timeout: 15))
        XCTAssertLessThan(pulse.frame.minY, orbit.frame.minY)
        sort.tap()
        XCTAssertTrue(direction.buttons["Descending"].isSelected)
        SongsUITestSupport.revealSortReset(in: app).tap()
        app.buttons["fst.songs.sort.done"].tap()
        XCTAssertTrue(app.buttons["Discard Changes"].waitForExistence(timeout: 10))
        app.buttons["Discard Changes"].tap()
        XCTAssertEqual(sort.value as? String, "Title, descending")
        sort.tap()
        XCTAssertTrue(direction.buttons["Descending"].isSelected)
        SongsUITestSupport.revealSortReset(in: app).tap()
        let resetApply = app.buttons["fst.songs.sort.done"]
        for _ in 0..<30 {
            if resetApply.isEnabled { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(resetApply.isEnabled, "Reset did not create a changed sort draft")
        app.buttons["fst.songs.sort.done"].tap()
        for _ in 0..<30 {
            if orbit.frame.minY < pulse.frame.minY { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertLessThan(orbit.frame.minY, pulse.frame.minY)
        XCTAssertEqual(sort.value as? String, "Title, ascending")
    }

    /// Select a root from its native tab or, in a non-tab chrome, from the drawer.
    @MainActor
    private func selectSection(_ name: String, in app: XCUIApplication) {
        let tab = SongsUITestSupport.rootControl(name, app: app)
        if tab.exists, tab.isHittable {
            tab.tap()
            return
        }
        ShellUITestSupport.tapToolbarItem(
            "fst.shell.drawer.open", overflowLabels: ["Menu", "Open Navigation"], in: app
        )
        let destination = app.buttons["fst.shell.drawer.\(name.lowercased())"]
        XCTAssertTrue(destination.waitForExistence(timeout: 5), "No \(name) in the navigation drawer")
        destination.tap()
    }

    /// Item Shop sorting uses validated membership and retains paused saved preferences.
    ///
    /// - Throws: Wrong order, unreadable headings, unavailable Shop as empty or lost sort.
    @MainActor
    func testAnonymousItemShopSortRestoresAfterHideAndFeedFailure() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-single"
        app.launch()
        selectSection("Settings", in: app)
        let hidden = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: hidden, in: app)
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        let originallyHidden = try XCTUnwrap(hidden.value as? String)
        SongsUITestSupport.setSwitch(hidden, to: "0")
        selectSection("Songs", in: app)

        let sort = app.buttons["fst.songs.sort"]
        func sortState() -> String {
            if let value = sort.value as? String, !value.isEmpty { return value }
            // SwiftUI's system bar speaks the state as part of the label.
            let prefix = "Sort, "
            let label = sort.label
            return label.hasPrefix(prefix) ? String(label.dropFirst(prefix.count)) : label
        }
        XCTAssertTrue(sort.waitForExistence(timeout: 10))
        if sortState() != "Title, ascending" {
            sort.tap()
            SongsUITestSupport.revealSortReset(in: app).tap()
            let resetApply = app.buttons["fst.songs.sort.done"]
            XCTAssertTrue(resetApply.isEnabled)
            resetApply.tap()
            XCTAssertTrue(resetApply.waitForNonExistence(timeout: 10), "The Sort sheet did not close")
            XCTAssertEqual(sortState(), "Title, ascending")
        }
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(orbit.waitForExistence(timeout: 15))
        XCTAssertTrue(pulse.exists)
        XCTAssertLessThan(orbit.frame.minY, pulse.frame.minY)

        sort.tap()
        let inShop = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-section.in-shop").firstMatch
        let notInShop = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-section.not-in-shop").firstMatch
        let leaving = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-section.leaving-tomorrow").firstMatch
        let shopMode = app.buttons.matching(
            identifier: "fst.songs.sort.mode"
        ).matching(NSPredicate(format: "label == %@", "Item Shop")).firstMatch
        XCTAssertTrue(
            shopMode.waitForExistence(timeout: 10),
            "Sort picker options: \(app.buttons.allElementsBoundByIndex.prefix(20).map(\.label))"
        )
        for _ in 0..<100 {
            if shopMode.isEnabled { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(shopMode.isEnabled, "Shop mode was never backed by its public feed")
        let readyShop = SongsUITestSupport.revealShopSort(in: app)
        SongsUITestSupport.record(app, name: "songs-shop-sort-choice")
        if UIDevice.current.userInterfaceIdiom == .phone {
            try app.performAccessibilityAudit(for: .all)
        } else {
            try SongsUITestSupport.assertHeaderContrast(readyShop, in: app, leadingTextWidth: 180)
        }
        readyShop.tap()
        let apply = app.buttons["fst.songs.sort.done"]
        XCTAssertTrue(apply.isEnabled)
        apply.tap()
        for _ in 0..<30 {
            if pulse.frame.minY < orbit.frame.minY { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertLessThan(pulse.frame.minY, orbit.frame.minY)
        XCTAssertEqual(sortState(), "Item Shop, ascending")
        XCTAssertTrue(inShop.waitForExistence(timeout: 10))
        XCTAssertTrue(notInShop.exists)
        XCTAssertLessThan(inShop.frame.minY, notInShop.frame.minY)
        SongsUITestSupport.record(app, name: "songs-shop-sort-ascending")
        if UIDevice.current.userInterfaceIdiom == .phone {
            try SongsUITestSupport.assertHeaderContrast(inShop, in: app, leadingTextWidth: 180, isStaticHeading: true)
            try SongsUITestSupport.assertHeaderContrast(notInShop, in: app, leadingTextWidth: 180, isStaticHeading: true)
        } else {
            let search = SongsUITestSupport.songsSearchEntry(in: app)
            XCTAssertTrue(search.exists)
            let contentX = search.frame.minX
            XCTAssertGreaterThan(contentX, app.windows.firstMatch.frame.minX)
            try SongsUITestSupport.assertHeaderContrast(
                inShop, in: app, leadingTextWidth: 180, horizontalOrigin: contentX
            )
            try SongsUITestSupport.assertHeaderContrast(
                notInShop, in: app, leadingTextWidth: 180, horizontalOrigin: contentX
            )
        }
        pulse.tap()
        let official = app.descendants(matching: .any).matching(
            identifier: "fst.song-detail.shop"
        ).firstMatch
        XCTAssertTrue(official.waitForExistence(timeout: 10))
        let back = ShellUITestSupport.backButton(in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        back.tap()
        XCTAssertTrue(inShop.waitForExistence(timeout: 10))

        sort.tap()
        XCTAssertTrue(app.buttons["fst.songs.sort.direction.ascending"].isSelected)
        app.buttons["fst.songs.sort.direction.descending"].tap()
        XCTAssertTrue(apply.isEnabled)
        apply.tap()
        for _ in 0..<30 {
            if orbit.frame.minY < pulse.frame.minY { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertLessThan(orbit.frame.minY, pulse.frame.minY)
        XCTAssertEqual(sortState(), "Item Shop, descending")
        XCTAssertLessThan(notInShop.frame.minY, inShop.frame.minY)

        selectSection("Settings", in: app)
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: "1")
        selectSection("Songs", in: app)
        let paused = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.sort-paused").firstMatch
        XCTAssertTrue(paused.waitForExistence(timeout: 10))
        XCTAssertTrue(paused.label.contains("while Shop is hidden"))
        XCTAssertLessThan(pulse.frame.minY, orbit.frame.minY)
        XCTAssertTrue(sortState().contains("paused; showing Title"))
        XCTAssertFalse(inShop.exists)
        XCTAssertFalse(notInShop.exists)
        SongsUITestSupport.record(app, name: "songs-shop-sort-paused-hidden")
        sort.tap()
        XCTAssertFalse(shopMode.exists, "Hidden Shop is still a selectable sort option")
        apply.tap()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 10), "The Sort sheet did not close")

        selectSection("Settings", in: app)
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: "0")
        selectSection("Songs", in: app)
        for _ in 0..<40 {
            if sortState() == "Item Shop, descending" { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(sortState(), "Item Shop, descending")
        XCTAssertLessThan(orbit.frame.minY, pulse.frame.minY)
        XCTAssertLessThan(notInShop.frame.minY, inShop.frame.minY)

        app.terminate()
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-error"
        app.launch()
        XCTAssertTrue(orbit.waitForExistence(timeout: 15))
        XCTAssertTrue(paused.waitForExistence(timeout: 10))
        XCTAssertTrue(paused.label.contains("until public Shop data loads"))
        XCTAssertTrue(app.descendants(matching: .any).matching(
            identifier: "fst.songs.shop-error"
        ).firstMatch.exists)
        XCTAssertLessThan(pulse.frame.minY, orbit.frame.minY)
        XCTAssertTrue(sortState().contains("paused; showing Title"))
        XCTAssertFalse(inShop.exists)
        XCTAssertFalse(notInShop.exists)
        sort.tap()
        let unavailableShop = app.buttons.matching(
            identifier: "fst.songs.sort.mode"
        ).matching(NSPredicate(format: "label == %@", "Item Shop")).firstMatch
        XCTAssertTrue(unavailableShop.exists, "Unavailable Shop choice disappeared")
        XCTAssertFalse(unavailableShop.isEnabled, "A failed Shop feed can be selected")
        app.buttons["fst.songs.sort.done"].tap()

        app.terminate()
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-empty"
        app.launch()
        XCTAssertTrue(orbit.waitForExistence(timeout: 15))
        for _ in 0..<40 {
            if sortState() == "Item Shop, descending" { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(sortState(), "Item Shop, descending")
        XCTAssertFalse(paused.exists, "Known-empty Shop was treated as an unavailable feed")
        XCTAssertLessThan(pulse.frame.minY, orbit.frame.minY)
        XCTAssertFalse(inShop.exists)
        XCTAssertFalse(notInShop.exists, "One Shop bucket should have no visible heading")
        sort.tap()
        XCTAssertTrue(SongsUITestSupport.revealShopSort(in: app).isEnabled)
        app.buttons["fst.songs.sort.done"].tap()

        app.terminate()
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "shop-single"
        app.launch()
        XCTAssertTrue(pulse.waitForExistence(timeout: 15))
        for _ in 0..<40 {
            if sortState() == "Item Shop, descending" { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(sortState(), "Item Shop, descending")
        XCTAssertLessThan(orbit.frame.minY, pulse.frame.minY)
        XCTAssertLessThan(notInShop.frame.minY, inShop.frame.minY)

        app.terminate()
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "demo"
        app.launch()
        XCTAssertTrue(pulse.waitForExistence(timeout: 15))
        XCTAssertTrue(leaving.waitForExistence(timeout: 10))
        XCTAssertEqual(sortState(), "Item Shop, descending")
        XCTAssertLessThan(inShop.frame.minY, leaving.frame.minY)
        XCTAssertFalse(notInShop.exists)
        sort.tap()
        SongsUITestSupport.revealSortReset(in: app).tap()
        apply.tap()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 10), "The Sort sheet did not close")
        XCTAssertEqual(sortState(), "Title, ascending")
        selectSection("Settings", in: app)
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: originallyHidden)
    }

    /// Run the system audit against a visible fixture-backed native screen.
    ///
    /// - Throws: An accessibility audit issue for actionable labels/contrast/order.
    @MainActor
    func testSongsAccessibilityAudit() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launch()
        app.activate()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 15))
        let screenshot = try XCTUnwrap(app.screenshot().image.cgImage)
        let simulator = ProcessInfo.processInfo.environment
        let width = try XCTUnwrap(Int(simulator["SIMULATOR_MAINSCREEN_WIDTH"] ?? ""))
        let height = try XCTUnwrap(Int(simulator["SIMULATOR_MAINSCREEN_HEIGHT"] ?? ""))
        XCTAssertEqual(
            screenshot.width, width,
            "App capture does not match the native device display"
        )
        XCTAssertEqual(screenshot.height, height)
        let brand: [UInt8] = [26, 8, 48]
        let base = Array(repeating: brand, count: 256).flatMap { $0 }
        var painted = base
        for _ in 0..<20 {
            painted = try SongsUITestSupport.backgroundSignature(app)
            if SongsUITestSupport.pixelDistance(painted, base) > 1_500 { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertGreaterThan(
            SongsUITestSupport.pixelDistance(painted, base), 1_500,
            "Cannot audit artwork contrast before original fixture art is visible"
        )
        SongsUITestSupport.record(app, name: "songs-before-accessibility-audit")
        try app.performAccessibilityAudit(for: .all)
    }

    /// A Filter disclosure header speaks the state the person asked for at once (pattern
    /// `accordion` R4, #561): Collapsed → tap → Expanded with readable, hittable 44 pt
    /// switches after the fade; tap → Collapsed straight away, then the switches leave.
    ///
    /// - Throws: A missing Year accordion.
    @MainActor
    func testSongsFilterDisclosureSpeaksRequestedState() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 15))
        _ = SongsUITestSupport.openFilterSheet(in: app)
        let year = app.buttons["fst.songs.filter.year"]
        XCTAssertTrue(year.waitForExistence(timeout: 10))
        #if FST_UIKIT_PORT
        XCTAssertEqual(year.value as? String, "All")
        XCTAssertTrue(year.value as? String == "All")
        #else
        XCTAssertEqual(year.value as? String, "Collapsed")
        #endif
        let decades = app.switches.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "fst.songs.filter.year.")
        )
        XCTAssertEqual(decades.count, 0, "Year options showed while collapsed")

        year.tap()
        #if FST_UIKIT_PORT
        XCTAssertTrue(app.navigationBars["Year"].waitForExistence(timeout: 5))
        #else
        XCTAssertEqual(year.value as? String, "Expanded")
        #endif
        let first = decades.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5), "Opening Year did not reveal its options")
        XCTAssertTrue(first.isHittable, "The revealed option is not hittable")
        XCTAssertFalse(first.label.isEmpty, "The revealed option has no label")
        XCTAssertGreaterThanOrEqual(first.frame.height, 44, "The revealed option's target is too short")
        SongsUITestSupport.record(app, name: "songs-filter-year-expanded")

        #if FST_UIKIT_PORT
        SongsUITestSupport.returnToFilterRoot(in: app)
        XCTAssertTrue(year.waitForExistence(timeout: 5))
        XCTAssertEqual(year.value as? String, "All")
        #else
        year.tap()
        XCTAssertEqual(year.value as? String, "Collapsed")
        XCTAssertTrue(first.waitForNonExistence(timeout: 5), "Closing Year did not remove its options")
        #endif
        app.buttons["fst.songs.filter.done"].tap()
    }

    /// Exercise real native no-results and service-error presentation.
    ///
    /// - Throws: A missing fixture-only state or retry action.
    @MainActor
    func testEmptyAndErrorCatalogueStates() throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "empty"
        app.launch()
        XCTAssertTrue(app.staticTexts["No Results"].waitForExistence(timeout: 15))
        SongsUITestSupport.record(app, name: "songs-empty")
        app.terminate()

        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "error"
        app.launch()
        XCTAssertTrue(app.staticTexts["Songs unavailable"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Retry"].exists)
        SongsUITestSupport.record(app, name: "songs-service-error")
        try app.performAccessibilityAudit(for: .all) { issue in
            SongsUITestSupport.isSystemSearchPlaceholderContrast(issue)
        }
        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let publication = app.buttons["Check Publication"]
        SongsUITestSupport.reveal(publication, in: app, scrollingUp: true)
        publication.tap()
        let status = app.staticTexts["fst.settings.publication-status"]
        SongsUITestSupport.reveal(status, in: app, scrollingUp: true)
        XCTAssertTrue(
            status.label.hasPrefix("Publication 7; songs update failed:"),
            "A successful publication check must not hide a failed song refresh"
        )
    }

    /// Keep Retry reachable when large accessibility fonts exceed the visible page.
    ///
    /// - Throws: An ignored text-size override or an action hidden behind native chrome.
    @MainActor
    func testFailureActionRemainsReachableAtLargestTypeAndLandscape() throws {
        continueAfterFailure = false
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "error"
        app.launch()
        let title = app.staticTexts["Songs unavailable"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        let normalHeight = title.frame.height
        app.terminate()

        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertGreaterThan(title.frame.height, normalHeight * 1.2)
        try SongsUITestSupport.revealFailureAction(app)
        SongsUITestSupport.record(app, name: "songs-error-largest-text-portrait")
        let errorScroll = app.scrollViews.containing(.button, identifier: "Retry").firstMatch
        XCTAssertTrue(errorScroll.exists)
        errorScroll.swipeDown()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(title.exists)
        XCTAssertFalse(app.staticTexts["Loading songs"].exists)

        XCUIDevice.shared.orientation = .landscapeLeft
        for _ in 0..<30 {
            let frame = app.windows.firstMatch.frame
            if frame.width > frame.height { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
        SongsUITestSupport.record(app, name: "songs-error-largest-text-landscape-before-scroll")
        try SongsUITestSupport.revealFailureAction(app)
        SongsUITestSupport.record(app, name: "songs-error-largest-text-landscape")
        XCUIDevice.shared.orientation = .portrait
    }

    /// An initial 503 can recover on the same publication without a stuck Songs error.
    ///
    /// - Throws: Failed fixture-only retry, missing white art or inaccessible error state.
    @MainActor
    func testSongsRecoversAfterSamePublicationSettingsCheck() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        // `TEST_RUNNER_FST_RECOVERY_FIXTURE_PORT` points a rerun at a fresh listener.
        let port = ProcessInfo.processInfo.environment["FST_RECOVERY_FIXTURE_PORT"]
            .flatMap(Int.init) ?? 8769
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:\(port)"
        app.launchEnvironment["FST_FIXTURE_SCENARIO"] = "art-white"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Songs unavailable"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Retry"].exists)
        SongsUITestSupport.record(app, name: "songs-first-catalogue-503")
        try app.performAccessibilityAudit(for: .all) { issue in
            SongsUITestSupport.isSystemSearchPlaceholderContrast(issue)
        }

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let publication = app.buttons["Check Publication"]
        SongsUITestSupport.reveal(publication, in: app, scrollingUp: true)
        publication.tap()
        let status = app.staticTexts["fst.settings.publication-status"]
        SongsUITestSupport.reveal(status, in: app, scrollingUp: true)
        XCTAssertEqual(status.label, "Publication 7")
        SongsUITestSupport.reveal(app.staticTexts["App Settings"], in: app, scrollingUp: false)
        try await SongsUITestSupport.assertWhiteArtVisible(in: app)
        SongsUITestSupport.record(app, name: "settings-recovered-white-art")

        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-white"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Songs unavailable"].exists)
        try await SongsUITestSupport.assertWhiteArtVisible(in: app)
        SongsUITestSupport.record(app, name: "songs-recovered-same-publication")
        try app.performAccessibilityAudit(for: .all)
    }

    /// A confirmed app-settings reset must not erase the current Songs query.
    ///
    /// - Throws: Missing reset confirmation, lost route state or wrong defaults.
    @MainActor
    func testAppOnlyResetPreservesSongsSearch() throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launch()
        XCTAssertTrue(app.buttons["fst.songs.row.fixture-pulse"].waitForExistence(timeout: 15))
        let search = SongsUITestSupport.songsSearchField(in: app)
        search.tap()
        search.typeText("zzzz\n")
        let noMatches = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "No Results for")
        ).firstMatch
        XCTAssertTrue(noMatches.waitForExistence(timeout: 10))
        SongsUITestSupport.rootControl("Settings", app: app).tap()

        let filter = app.switches["Filter Invalid Scores"]
        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: filter, in: app)
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        SongsUITestSupport.setSwitch(filter, to: "1")
        let motion = app.switches["fst.settings.reduce-motion"]
        ShellUITestSupport.openSettingsTopic("accessibility", showing: motion, in: app)
        SongsUITestSupport.reveal(motion, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(motion, to: "1")

        ShellUITestSupport.leaveSettingsTopic(in: app)
        let publication = app.buttons["Check Publication"]
        SongsUITestSupport.reveal(publication, in: app, scrollingUp: true)
        publication.tap()
        let status = app.staticTexts["fst.settings.publication-status"]
        SongsUITestSupport.reveal(status, in: app, scrollingUp: true)
        XCTAssertEqual(status.label, "Publication 7")
        let reset = app.buttons["fst.settings.reset"]
        SongsUITestSupport.reveal(reset, in: app, scrollingUp: true)
        reset.tap()
        let confirmation = app.buttons.matching(
            NSPredicate(format: "label == %@", "Reset App Settings")
        ).allElementsBoundByIndex.first(where: \.isHittable)
        XCTAssertNotNil(confirmation, "Reset confirmation was not presented")
        confirmation?.tap()

        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: filter, in: app)
        SongsUITestSupport.reveal(filter, in: app, scrollingUp: false)
        XCTAssertEqual(filter.value as? String, "0")
        XCTAssertFalse(app.sliders["fst.settings.leeway"].exists)
        ShellUITestSupport.openSettingsTopic("accessibility", showing: motion, in: app)
        SongsUITestSupport.reveal(motion, in: app, scrollingUp: true)
        XCTAssertEqual(motion.value as? String, "0")
        SongsUITestSupport.rootControl("Songs", app: app).tap()
        XCTAssertTrue(noMatches.waitForExistence(timeout: 10))
    }

    /// An unpinned generation change keeps an open Song Detail and refreshes it in place
    /// (issue #304): no pop to Songs and no "Published scores changed" notice.
    ///
    /// - Throws: Missing unverified-data label, a popped Detail route or a reset notice.
    @MainActor
    func testHeaderlessRolloverRefreshesDetailInPlace() async throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        // A spent listener stays on generation 8; `TEST_RUNNER_FST_ROLLOVER_FIXTURE_PORT`
        // points a rerun at a fresh one without stopping a listener another lane owns.
        let port = ProcessInfo.processInfo.environment["FST_ROLLOVER_FIXTURE_PORT"]
            .flatMap(Int.init) ?? (UIDevice.current.userInterfaceIdiom == .pad ? 8768 : 8767)
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:\(port)"
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        let appeared = song.waitForExistence(timeout: 15)
        if !appeared {
            SongsUITestSupport.record(app, name: "songs-unpinned-rollover-initial-failure")
        }
        XCTAssertTrue(
            appeared, "Unpinned Songs initial state: \(app.debugDescription.prefix(1_800))"
        )
        XCTAssertFalse(app.staticTexts[
            "Showing live songs without publication verification"
        ].exists)
        song.tap()
        XCTAssertTrue(app.staticTexts["Intensity"].waitForExistence(timeout: 10))

        try await SongsUITestSupport.advanceFixturePublication(port: port)

        SongsUITestSupport.rootControl("Settings", app: app).tap()
        let publication = app.buttons["Check Publication"]
        SongsUITestSupport.reveal(publication, in: app, scrollingUp: true)
        publication.tap()
        let status = app.staticTexts["fst.settings.publication-status"]
        SongsUITestSupport.reveal(status, in: app, scrollingUp: true)
        XCTAssertEqual(status.label, "Publication 8; songs live (publication unverified)")

        SongsUITestSupport.rootControl("Songs", app: app).tap()
        let detail = app.staticTexts["Intensity"]
        let stayed = detail.waitForExistence(timeout: 10)
        if !stayed {
            SongsUITestSupport.record(app, name: "songs-unpinned-rollover-left-detail")
        }
        XCTAssertTrue(stayed, "Rollover kept Song Detail: \(app.debugDescription.prefix(2_400))")
        XCTAssertTrue(app.descendants(matching: .any)["fst.publication.refreshing"]
            .waitForNonExistence(timeout: 10), "The refresh spinner fades out")
        XCTAssertTrue(detail.exists, "Song Detail is rebuilt in place, not popped")
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Published scores changed.")
        ).firstMatch.exists)
        SongsUITestSupport.record(app, name: "songs-unpinned-rollover-in-place")
    }

    /// A live publication refresh while Song Detail is on screen keeps VoiceOver on that
    /// page (issue #304): the live loop picks the new generation up with no user action,
    /// the page anchor (an invisible heading named with the page title) replaces the hidden
    /// content through the spinner, and it is still the focus target after the rebuild.
    ///
    /// XCUITest cannot run VoiceOver, so `FST_UI_TEST_PAGE_ANCHOR=inside` simulates focus in the page
    /// without it; `PublicationRefreshFocusTests` covers when focus moves to it.
    ///
    /// - Throws: A popped route, a missing or misnamed anchor, or old content left readable.
    @MainActor
    func testLiveRolloverKeepsVoiceOverOnDetail() async throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        // A fresh `--unpinned --rollover-on-command` listener (spent after one advance).
        let port = ProcessInfo.processInfo.environment["FST_LIVE_ROLLOVER_FIXTURE_PORT"]
            .flatMap(Int.init) ?? (UIDevice.current.userInterfaceIdiom == .pad ? 8780 : 8779)
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:\(port)"
        // The mock has no socket: the live loop re-reads the publication between
        // reconnect attempts (1 s → 30 s backoff), which is what picks up the advance.
        app.launchEnvironment["FST_LIVE_PUBLICATION_UPDATES"] = "1"
        app.launchEnvironment["FST_UI_TEST_PAGE_ANCHOR"] = "inside"
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        let detail = app.staticTexts["Intensity"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        let anchor = app.descendants(matching: .any)["fst.publication.page-anchor"]
        XCTAssertFalse(anchor.exists, "No page anchor before a refresh")

        try await SongsUITestSupport.advanceFixturePublication(port: port)

        let refreshed = anchor.waitForExistence(timeout: 45)
        if !refreshed {
            SongsUITestSupport.record(app, name: "songs-live-rollover-no-anchor")
        }
        XCTAssertTrue(refreshed, "The live loop refreshes the open page with no user action")
        XCTAssertEqual(anchor.label, "Fixture Pulse", "The anchor names the current page")
        // One atomic tree: the anchor's value and the hidden content change in the same
        // update, while the spinner lingers in the tree through its fade-out.
        let tree = try app.snapshot()
        let anchorNode = Self.firstNode(in: tree) { $0.identifier == "fst.publication.page-anchor" }
        if (anchorNode?.value as? String) == "Loading new scores" {
            XCTAssertNil(
                Self.firstNode(in: tree) { $0.elementType == .staticText && $0.label == "Intensity" },
                "Old content is hidden from VoiceOver during the spinner"
            )
        }
        let spinner = app.descendants(matching: .any)["fst.publication.refreshing"]
        XCTAssertTrue(spinner.waitForNonExistence(timeout: 15), "The refresh spinner fades out")

        XCTAssertTrue(detail.waitForExistence(timeout: 10), "Song Detail is rebuilt in place")
        XCTAssertTrue(anchor.exists, "Focus is restored to the page anchor after the rebuild")
        XCTAssertEqual(anchor.label, "Fixture Pulse")
        XCTAssertTrue((anchor.value as? String ?? "").isEmpty, "The loading value clears")
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Published scores changed.")
        ).firstMatch.exists)
    }

    /// A live publication refresh while VoiceOver focus is outside the page (tab bar,
    /// navigation bar) leaves focus alone (issue #304, load-transition R9): no page anchor
    /// is added at any point, the update is announced (the Debug `fst.publication.announced`
    /// marker) and the page still refreshes in place.
    ///
    /// `FST_UI_TEST_PAGE_ANCHOR=outside` simulates the focus location XCUITest cannot
    /// produce without VoiceOver; `PublicationRefreshFocusTests` covers how the location
    /// is established.
    ///
    /// - Throws: A popped route or a page anchor that would pull focus into the page.
    @MainActor
    func testLiveRolloverLeavesOutsideFocusAlone() async throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        // A fresh `--unpinned --rollover-on-command` listener (spent after one advance).
        let port = ProcessInfo.processInfo.environment["FST_OUTSIDE_ROLLOVER_FIXTURE_PORT"]
            .flatMap(Int.init) ?? (UIDevice.current.userInterfaceIdiom == .pad ? 8784 : 8783)
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:\(port)"
        app.launchEnvironment["FST_LIVE_PUBLICATION_UPDATES"] = "1"
        app.launchEnvironment["FST_UI_TEST_PAGE_ANCHOR"] = "outside"
        app.launch()
        let song = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(song.waitForExistence(timeout: 15))
        song.tap()
        let detail = app.staticTexts["Intensity"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10))

        try await SongsUITestSupport.advanceFixturePublication(port: port)

        // The announcement marker persists; the ~1 s spinner can fall between slow queries.
        let announced = app.descendants(matching: .any)["fst.publication.announced"]
        let refreshed = announced.waitForExistence(timeout: 45)
        if !refreshed {
            SongsUITestSupport.record(app, name: "songs-live-rollover-outside-no-announcement")
        }
        XCTAssertTrue(refreshed, "The live loop refreshes the open page with no user action")
        XCTAssertEqual(announced.label, "Loading new scores", "The update is announced instead")
        let anchor = app.descendants(matching: .any)["fst.publication.page-anchor"]
        XCTAssertFalse(anchor.exists, "Focus outside the page is not pulled to a page anchor")
        let spinner = app.descendants(matching: .any)["fst.publication.refreshing"]
        XCTAssertTrue(spinner.waitForNonExistence(timeout: 15), "The refresh spinner fades out")
        XCTAssertTrue(detail.waitForExistence(timeout: 10), "Song Detail is rebuilt in place")
        XCTAssertFalse(anchor.exists, "No page anchor after the rebuild either")
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Published scores changed.")
        ).firstMatch.exists)
    }

    /// A live publication refresh while the Songs list itself is on screen refreshes the
    /// list in place through the shared publication boundary (issue #304, load-transition
    /// R3/R9): the list is hidden from VoiceOver behind the spinner while a page anchor
    /// named "Songs" holds focus, the search field and page tools stay put, and the
    /// rebuilt list returns with focus still on the anchor. No notice, no navigation.
    ///
    /// `FST_UI_TEST_PAGE_ANCHOR=inside` simulates VoiceOver focus in the list.
    ///
    /// - Throws: A missing or misnamed anchor, old rows left readable, lost page tools or
    ///   a list that never returns.
    @MainActor
    func testLiveRolloverRefreshesSongsListInPlace() async throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        // A fresh `--unpinned --rollover-on-command` listener (spent after one advance).
        let port = ProcessInfo.processInfo.environment["FST_SONGS_ROLLOVER_FIXTURE_PORT"]
            .flatMap(Int.init) ?? (UIDevice.current.userInterfaceIdiom == .pad ? 8786 : 8785)
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:\(port)"
        app.launchEnvironment["FST_LIVE_PUBLICATION_UPDATES"] = "1"
        app.launchEnvironment["FST_UI_TEST_PAGE_ANCHOR"] = "inside"
        app.launch()
        let row = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        let anchor = app.descendants(matching: .any)["fst.publication.page-anchor"]
        XCTAssertFalse(anchor.exists, "No page anchor before a refresh")

        try await SongsUITestSupport.advanceFixturePublication(port: port)

        let refreshed = anchor.waitForExistence(timeout: 45)
        if !refreshed {
            SongsUITestSupport.record(app, name: "songs-list-live-rollover-no-anchor")
        }
        XCTAssertTrue(refreshed, "The live loop refreshes the Songs list with no user action")
        XCTAssertEqual(anchor.label, "Songs", "The anchor names the Songs page")
        // Poll atomic trees for the spinner phase: under the spinner the old List rows are
        // out of the accessibility tree, the anchor reads the loading state, and the page
        // tools outside the list stay usable.
        var spinnerTree: XCUIElementSnapshot?
        let deadline = Date().addingTimeInterval(10)
        while spinnerTree == nil, Date() < deadline {
            let tree = try app.snapshot()
            if Self.firstNode(in: tree, where: { $0.identifier == "fst.publication.refreshing" }) != nil {
                spinnerTree = tree
            }
        }
        let tree = try XCTUnwrap(spinnerTree, "The refresh shows the loading spinner")
        XCTAssertEqual(
            Self.firstNode(in: tree) { $0.identifier == "fst.publication.page-anchor" }?.value as? String,
            "Loading new scores"
        )
        XCTAssertNil(
            Self.firstNode(in: tree) { $0.identifier == "fst.songs.row.fixture-pulse" },
            "Old rows are hidden from VoiceOver during the refresh"
        )
        XCTAssertNotNil(
            Self.firstNode(in: tree) { $0.identifier == "fst.songs.sort" },
            "Sort stays put outside the refreshed list"
        )
        let spinner = app.descendants(matching: .any)["fst.publication.refreshing"]
        XCTAssertTrue(spinner.waitForNonExistence(timeout: 15), "The refresh spinner fades out")

        XCTAssertTrue(row.waitForExistence(timeout: 10), "The Songs list is rebuilt in place")
        XCTAssertTrue(anchor.exists, "Focus is restored to the page anchor after the rebuild")
        XCTAssertEqual(anchor.label, "Songs")
        XCTAssertTrue((anchor.value as? String ?? "").isEmpty, "The loading value clears")
        XCTAssertTrue(app.buttons["fst.songs.sort"].exists, "Page tools stayed")
        XCTAssertTrue(
            app.buttons["fst.songs.row.fixture-orbit"].label.contains("Fixture Orbit (v8)"),
            "The visible rollover reveals the new fixture title"
        )
        XCTAssertFalse(app.descendants(matching: .any)["fst.songs.navigation-notice"].exists)
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Published scores changed.")
        ).firstMatch.exists)
        SongsUITestSupport.record(app, name: "songs-list-live-rollover-in-place")
    }

    /// An unchanged publication adopts provenance without repainting, focusing or moving Songs.
    @MainActor
    func testLiveRolloverWithUnchangedSongsKeepsListStill() async throws {
        continueAfterFailure = false
        let app = SongsUITestSupport.fixtureApp()
        let port = ProcessInfo.processInfo.environment[
            "FST_SONGS_SILENT_ROLLOVER_FIXTURE_PORT"
        ].flatMap(Int.init) ?? (UIDevice.current.userInterfaceIdiom == .pad ? 8790 : 8789)
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:\(port)"
        app.launchEnvironment["FST_LIVE_PUBLICATION_UPDATES"] = "1"
        app.launchEnvironment["FST_UI_TEST_PAGE_ANCHOR"] = "inside"
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
        ]
        app.launch()

        let list = app.collectionViews["fst.songs.list"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        let publication = app.descendants(matching: .any)[
            "fst.songs.debug.publication"
        ]
        XCTAssertTrue(publication.waitForExistence(timeout: 15))
        let initialWait = await XCTWaiter().fulfillment(
            of: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", "Publication 7"),
                object: publication
            )],
            timeout: 10
        )
        XCTAssertEqual(initialWait, .completed)
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        XCTAssertTrue(orbit.waitForExistence(timeout: 15))
        let orbitInitialTop = orbit.frame.minY
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        for _ in 0..<4 {
            if pulse.exists && pulse.isHittable && (!orbit.exists || orbit.frame.minY < orbitInitialTop - 20) {
                break
            }
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)),
                withVelocity: .slow,
                thenHoldForDuration: 0.3
            )
        }
        XCTAssertTrue(pulse.waitForExistence(timeout: 10))
        XCTAssertTrue(pulse.isHittable, "The scrolled Pulse row must be reachable")
        XCTAssertTrue(
            !orbit.exists || orbit.frame.minY < orbitInitialTop - 20,
            "The Songs list must actually scroll before the silent rollover"
        )
        // Wait past LargeTitleRestWatch.settleDelay (400 ms) + snap animation before snapshotting.
        try await Task.sleep(for: .milliseconds(700))
        var settledTop = pulse.frame.minY
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(150))
            let nextTop = pulse.frame.minY
            if abs(nextTop - settledTop) < 0.5 { break }
            settledTop = nextTop
        }
        let initialTop = settledTop
        XCTAssertTrue(
            !orbit.exists || orbit.frame.minY < orbitInitialTop - 20,
            "The Songs list must remain scrolled after deceleration settles"
        )
        try await SongsUITestSupport.advanceFixturePublication(
            port: port, unchanged: true
        )

        let adopted = NSPredicate(
            format: "label == %@", "Publication 8"
        )
        let adoptedWait = await XCTWaiter().fulfillment(
            of: [XCTNSPredicateExpectation(
                predicate: adopted, object: publication
            )],
            timeout: 10
        )
        XCTAssertEqual(adoptedWait, .completed)

        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            XCTAssertFalse(
                app.descendants(matching: .any)["fst.publication.refreshing"].exists,
                "Silent rollover never starts the publication spinner"
            )
            XCTAssertFalse(
                app.descendants(matching: .any)["fst.publication.page-anchor"].exists,
                "Silent rollover never installs a page anchor"
            )
            XCTAssertFalse(
                app.descendants(matching: .any)["fst.publication.announced"].exists,
                "Silent rollover never announces a publication refresh"
            )
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(pulse.exists)
        XCTAssertLessThan(abs(pulse.frame.minY - initialTop), 1)
        pulse.tap()
        XCTAssertTrue(
            app.staticTexts["Intensity"].waitForExistence(timeout: 10),
            "The silently adopted row still opens from the fresh catalogue"
        )
        SongsUITestSupport.record(
            app, name: "songs-list-live-rollover-unchanged-silent"
        )
    }

    /// Keep old Songs unfiltered and unbadged when only new Shop/profile reads succeed.
    ///
    /// - Throws: Mixed-publication rows, false No Results or an unowned fixture response.
    @MainActor
    func testPublicationRolloverPausesShopDerivedSongs() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        // `TEST_RUNNER_FST_SHOP_ROLLOVER_FIXTURE_PORT` points a rerun at a fresh listener.
        let port = ProcessInfo.processInfo.environment["FST_SHOP_ROLLOVER_FIXTURE_PORT"]
            .flatMap(Int.init) ?? (UIDevice.current.userInterfaceIdiom == .pad ? 8778 : 8777)
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:\(port)"
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue,
            "-fst.songs.sortAscending", "YES",
        ]
        app.launch()
        func openSort() {
            ShellUITestSupport.tapToolbarItem("fst.songs.sort", overflowLabels: ["Sort"], in: app)
            XCTAssertTrue(app.buttons["fst.songs.sort.done"].waitForExistence(timeout: 10))
        }
        selectSection("Settings", in: app)
        let hidden = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: hidden, in: app)
        let highlights = app.switches["fst.settings.shop-highlights"]
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        let originallyHidden = try XCTUnwrap(hidden.value as? String)
        SongsUITestSupport.setSwitch(hidden, to: "0")
        SongsUITestSupport.reveal(highlights, in: app, scrollingUp: true)
        let originalHighlights = try XCTUnwrap(highlights.value as? String)
        SongsUITestSupport.setSwitch(highlights, to: "1")
        ShellUITestSupport.leaveSettingsTopic(in: app)
        selectSection("Songs", in: app)
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        XCTAssertTrue(orbit.waitForExistence(timeout: 15))
        XCTAssertTrue(pulse.exists)
        SongsUITestSupport.viewFixturePlayer("fixture-player-2", query: "Fixture Player", in: app)
        SongsUITestSupport.selectViewedPlayer(in: app)
        SongsUITestSupport.openShopFilter(in: app)
        let unavailable = app.switches["fst.songs.filter.shop-unavailable"]
        SongsUITestSupport.setSwitch(unavailable, to: "0")
        SongsUITestSupport.closeFilterSheet(in: app)
        XCTAssertTrue(pulse.exists && orbit.exists)

        let sort = app.buttons["fst.songs.sort"]
        openSort()
        SongsUITestSupport.revealShopSort(in: app).tap()
        app.buttons["fst.songs.sort.done"].tap()
        let inShop = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-section.in-shop").firstMatch
        XCTAssertTrue(inShop.waitForExistence(timeout: 10), "Item Shop grouping never applied")
        if sort.exists { XCTAssertEqual(sort.value as? String, "Item Shop, ascending") }
        let orbitBadge = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-badge.fixture-orbit").firstMatch
        let pulseBadge = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-badge.fixture-pulse").firstMatch
        XCTAssertTrue(orbitBadge.waitForExistence(timeout: 10))
        XCTAssertTrue(pulseBadge.exists)
        XCTAssertTrue(
            SongsUITestSupport.chipEntries(for: "fixture-pulse", in: app).contains("Lead, full combo")
        )
        SongsUITestSupport.record(app, name: "songs-shop-join-publication-seven")

        try await SongsUITestSupport.advanceFixturePublication(port: port)
        selectSection("Settings", in: app)
        let publication = app.buttons["Check Publication"]
        SongsUITestSupport.reveal(publication, in: app, scrollingUp: true)
        publication.tap()
        let status = app.staticTexts["fst.settings.publication-status"]
        let failed = XCTNSPredicateExpectation(
            predicate: NSPredicate(
                format: "label BEGINSWITH %@", "Publication 8; songs update failed:"
            ), object: status
        )
        XCTAssertEqual(XCTWaiter.wait(for: [failed], timeout: 15), .completed)
        selectSection("Songs", in: app)
        let filterPaused = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.filter-paused").firstMatch
        let sortPaused = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.sort-paused").firstMatch
        let filterNotice = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "publications differ"),
            object: filterPaused
        )
        let sortNotice = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@", "publications differ"),
            object: sortPaused
        )
        XCTAssertEqual(XCTWaiter.wait(for: [filterNotice, sortNotice], timeout: 15),
                       .completed)

        var reads = try await SongsUITestSupport.fixturePublicationJoinReads(port: port)
        for _ in 0..<80 {
            if reads.shop == 8 && reads.player == 8 && reads.failedSongs == 8 { break }
            try await Task.sleep(for: .milliseconds(100))
            reads = try await SongsUITestSupport.fixturePublicationJoinReads(port: port)
        }
        XCTAssertEqual(reads.shop, 8)
        XCTAssertEqual(reads.player, 8)
        XCTAssertEqual(reads.failedSongs, 8)
        let profilePaused = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.profile-paused").firstMatch
        let scoreNotice = XCTNSPredicateExpectation(
            predicate: NSPredicate(
                format: "label CONTAINS %@", "current observed publication"
            ), object: profilePaused
        )
        XCTAssertEqual(XCTWaiter.wait(for: [scoreNotice], timeout: 15), .completed)
        let list = app.collectionViews["fst.songs.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        for _ in 0..<8 {
            if orbit.exists && pulse.exists { break }
            list.swipeUp()
        }
        XCTAssertTrue(orbit.exists && pulse.exists, "Old catalogue rows must remain visible")
        let refreshedChips = app.descendants(matching: .any).matching(
            identifier: "fst.songs.instrument-status.fixture-pulse"
        ).firstMatch
        XCTAssertFalse(refreshedChips.exists, "Newer player chips decorated older Songs")
        XCTAssertFalse(app.descendants(matching: .any).matching(
            identifier: "fst.songs.shop-error"
        ).firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(
            identifier: "fst.songs.profile-status"
        ).firstMatch.exists)
        XCTAssertLessThan(orbit.frame.minY, pulse.frame.minY)
        XCTAssertFalse(orbitBadge.exists)
        XCTAssertFalse(pulseBadge.exists)
        XCTAssertFalse(inShop.exists)
        if sort.exists {
            XCTAssertTrue((sort.value as? String)?.contains("paused; showing Title order") == true)
        }
        let filter = app.buttons["fst.songs.filter"]
        if filter.exists {
            XCTAssertTrue((filter.value as? String)?.contains("paused; showing all songs") == true)
        }
        SongsUITestSupport.record(app, name: "songs-shop-join-old-catalogue-new-shop-paused")
        for (row, name) in [(orbit, "orbit"), (pulse, "pulse")] {
            SongsUITestSupport.revealSongsControlAboveTab(
                row, in: list, app: app,
                failureName: "songs-shop-join-\(name)-unreachable",
                bottomMargin: 0
            )
            XCTAssertTrue(
                row.label.contains("Score 99,800"),
                "The retained \(name) row keeps the coherent publication-N score"
            )
            SongsUITestSupport.record(app, name: "songs-shop-join-\(name)-fully-visible")
        }

        selectSection("Settings", in: app)
        let icons = app.switches["fst.settings.show-instrument-icons"]
        ShellUITestSupport.openSettingsTopic("appSettings", showing: icons, in: app)
        SongsUITestSupport.reveal(icons, in: app, scrollingUp: false)
        XCTAssertEqual(icons.value as? String, "1")
        SongsUITestSupport.setSwitch(icons, to: "0")
        selectSection("Songs", in: app)
        let flatList = app.collectionViews["fst.songs.list"]
        SongsUITestSupport.revealSongsControlAboveTab(
            pulse, in: flatList, app: app,
            failureName: "songs-shop-join-icons-off-pulse-unreachable",
            bottomMargin: 0
        )
        XCTAssertFalse(pulse.label.contains("Player scores paused until songs update"))
        XCTAssertFalse(pulse.label.contains("Score 99,850"))
        XCTAssertTrue(pulse.label.contains("Score 99,800"))
        XCTAssertFalse(app.descendants(matching: .any).matching(
            identifier: "fst.songs.metadata.score.fixture-pulse"
        ).firstMatch.exists)
        #if FST_UIKIT_PORT
        let pause = app.staticTexts["fst.songs.profile-paused-row.fixture-pulse"]
        XCTAssertFalse(pause.exists)
        if app.frame.width <= 470 {
            let font = UIFont.preferredFont(
                forTextStyle: .footnote, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)
            )
            XCTAssertGreaterThanOrEqual(pause.frame.height, 2 * font.lineHeight, "The compact pause text should wrap")
            XCTAssertTrue(pulse.frame.contains(pause.frame), "The reflowed text must fit inside the retained row")
        }
        #endif
        SongsUITestSupport.record(app, name: "songs-player-newer-score-paused-with-icons-off")

        SongsUITestSupport.openShopFilter(in: app)
        XCTAssertEqual(unavailable.value as? String, "0")
        XCTAssertTrue(app.staticTexts[
            "Item Shop filters need matching public Songs and Shop data."
        ].exists)
        SongsUITestSupport.closeFilterSheet(in: app)
        openSort()
        let shopChoice = app.buttons.matching(
            identifier: "fst.songs.sort.mode"
        ).matching(NSPredicate(format: "label == %@", "Item Shop")).firstMatch
        XCTAssertTrue(shopChoice.waitForExistence(timeout: 10))
        XCTAssertFalse(shopChoice.isEnabled)
        app.buttons["fst.songs.sort.done"].tap()

        selectSection("Settings", in: app)
        SongsUITestSupport.reveal(icons, in: app, scrollingUp: false)
        SongsUITestSupport.setSwitch(icons, to: "1")
        ShellUITestSupport.openSettingsTopic("itemShop", showing: highlights, in: app)
        SongsUITestSupport.reveal(highlights, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(highlights, to: originalHighlights)
        SongsUITestSupport.reveal(hidden, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hidden, to: originallyHidden)
    }

    /// The Item Shop sort's Quick Links menu must jump to a real Shop bucket.
    ///
    /// Title/Artist/Year hide Quick Links in favor of the section-index scrubber
    /// (`songs-section-index/ios.md`), so this exercises the one sort mode where the
    /// Songs Quick Links menu is actually visible with the shared two-song fixture:
    /// `fixture-pulse` (New) and `fixture-orbit` (Leaving Tomorrow) give two distinct,
    /// non-empty Shop buckets.
    ///
    /// - Throws: A hidden menu, a missing bucket item or a jump that doesn't scroll.
    @MainActor
    func testSongsItemShopSortQuickLinksJump() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = "http://127.0.0.1:8765"
        app.launchArguments += [
            "-fst.settings.hideShop", "NO",
            "-fst.songs.sortMode", "shop",
            "-fst.songs.sortAscending", "YES",
        ]
        app.launch()
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        XCTAssertTrue(pulse.waitForExistence(timeout: 15))
        XCTAssertTrue(orbit.exists)

        let quickLinks = app.buttons["fst.quick-links.open"]
        XCTAssertTrue(
            quickLinks.waitForExistence(timeout: 10),
            "Item Shop sort must show Quick Links once two Shop buckets exist"
        )
        SongsUITestSupport.record(app, name: "songs-shop-quick-links-closed")
        quickLinks.tap()

        let leaving = FestivalApp.quickLinkRow("shop:leaving-tomorrow", label: "Leaving Tomorrow", in: app)
        let inShop = FestivalApp.quickLinkRow("shop:in-shop", label: "In Shop", in: app)
        XCTAssertTrue(leaving.waitForExistence(timeout: 10))
        XCTAssertTrue(inShop.exists)
        SongsUITestSupport.record(app, name: "songs-shop-quick-links-open")
        leaving.tap()

        XCTAssertTrue(orbit.waitForExistence(timeout: 10))
        XCTAssertTrue(orbit.isHittable, "Jumping to Leaving Tomorrow must scroll it into view")
        let activeValue = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS[c] %@", "Leaving"),
            object: quickLinks
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [activeValue], timeout: 10), .completed,
            "Quick Links did not report the jumped-to section as active: "
                + "\(quickLinks.value as? String ?? "<missing>")"
        )
        SongsUITestSupport.record(app, name: "songs-shop-quick-links-jumped")
    }

    /// Item Shop section titles stay readable, unclipped headings at the largest text size
    /// (#91, tests #441): each title grows with Dynamic Type, is named as shown, sits above
    /// its own song with no opaque band, keeps 4.5:1 rendered contrast and passes the audit.
    /// The macOS hosted check for every grouped sort is `SongsSectionTitleAccessibilityTests`.
    /// `apple-ci` runs this journey on an iPhone simulator (`JOURNEYS` in `apple-ci.yml`).
    ///
    /// - Throws: A missing or clipped title, rows read out of order or an audit finding.
    @MainActor
    func testSongsShopSortSectionTitlesAreAccessibleAtAX5() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = SongsUITestSupport.fixtureApp()
        app.launchEnvironment["FST_API_BASE_URL"] = SongsUITestSupport.fixtureURL
        app.launchEnvironment["FST_UI_TEST_RESET_VISUALS"] = "1"
        let size = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
        app.launchArguments += [
            "-fst.settings.hideShop", "NO",
            "-fst.songs.sortMode", "shop",
            "-fst.songs.sortAscending", "YES",
            "-UIPreferredContentSizeCategoryName", size.rawValue,
        ]
        app.launch()
        let leaving = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-section.leaving-tomorrow").firstMatch
        let orbit = app.buttons["fst.songs.row.fixture-orbit"]
        XCTAssertTrue(leaving.waitForExistence(timeout: FestivalApp.budget(15)))
        XCTAssertTrue(orbit.waitForExistence(timeout: FestivalApp.budget(10)))
        XCTAssertEqual(leaving.label, "Leaving Tomorrow")
        XCTAssertNotEqual(leaving.elementType, .button, "A section title is a heading, not a control")
        let line = UIFont.preferredFont(
            forTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: size)
        ).lineHeight
        XCTAssertGreaterThanOrEqual(
            leaving.frame.height, line - 1,
            "Title \(leaving.frame) did not grow to the AX5 \(line)pt line"
        )
        XCTAssertLessThanOrEqual(leaving.frame.maxY, orbit.frame.minY + 1, "Title must read above its song")
        XCTAssertLessThan(
            orbit.frame.minY - leaving.frame.maxY, 12,
            "Title \(leaving.frame) drifted away from its song \(orbit.frame)"
        )
        try SongsUITestSupport.assertHeaderContrast(leaving, in: app, leadingTextWidth: 260)
        SongsUITestSupport.record(app, name: "songs-shop-section-titles-ax5")

        let inShop = app.descendants(matching: .any)
            .matching(identifier: "fst.songs.shop-section.in-shop").firstMatch
        let pulse = app.buttons["fst.songs.row.fixture-pulse"]
        let list = app.collectionViews["fst.songs.list"]
        // At AX5 Orbit and Pulse do not fit on screen together, and the list drops rows it
        // has scrolled away (#710): read In Shop against Orbit while both are on screen.
        var orbitEnd: (title: CGFloat, song: CGFloat)?
        func readOrder() {
            if orbitEnd == nil, inShop.exists, orbit.exists { orbitEnd = (inShop.frame.minY, orbit.frame.maxY) }
        }
        readOrder()
        // A quarter-list drag held at its end has no momentum: a swipe's fling carried the
        // AX5 Orbit row off screen before In Shop arrived on the CI runner (#712).
        for _ in 0..<16 where !(inShop.exists && pulse.exists && pulse.isHittable) {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -list.frame.height / 4)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
            readOrder()
        }
        XCTAssertTrue(inShop.exists && pulse.exists)
        XCTAssertEqual(inShop.label, "In Shop")
        let order = try XCTUnwrap(orbitEnd, "In Shop and Orbit were never on screen together")
        XCTAssertGreaterThanOrEqual(order.title, order.song - 1, "In Shop must read after Leaving Tomorrow's song")
        XCTAssertLessThanOrEqual(inShop.frame.maxY, pulse.frame.minY + 1, "In Shop must read above its song")
        try auditSectionTitlePage(app)
    }

    /// Run the full accessibility audit on Songs' grouped Item Shop list (#441).
    ///
    /// Only text the shared scroll-edge pattern dims by design is accepted: rows under the
    /// pinned title's 40 pt row fade (`scroll-edge` R2/R5) and text behind the bottom chrome,
    /// both covered by their own journeys. A section title above the bottom chrome is never
    /// accepted, and every such title must measure at least 4.5:1 rendered before an unattributed
    /// issue is; any other flagged text must measure at least 4.5:1 rendered. A larger catalogue's
    /// next title (Not in Shop) may sit behind the tab bar, where it is chrome-band text like any
    /// row there. Every issue is attached.
    ///
    /// - Parameter app: Running app on the Shop sort with both section titles on screen.
    /// - Throws: An audit failure outside the fade bands.
    @MainActor
    private func auditSectionTitlePage(_ app: XCUIApplication) throws {
        let window = app.windows.firstMatch.frame
        let chromeTop = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : window.maxY
        // One snapshot for the titles and rows: a bound-by-index walk of the lazy list fails
        // when it recycles a row mid-walk (#572).
        let tree = try FestivalApp.snapshotNodes(in: app) {
            $0.identifier.hasPrefix("fst.songs.shop-section.") || SongsUITestSupport.isSongsRow($0)
        }
        let titles = tree.filter {
            $0.identifier.hasPrefix("fst.songs.shop-section.") && window.intersects($0.frame)
                && $0.frame.maxY <= chromeTop
        }
        XCTAssertTrue(
            titles.contains { $0.identifier == "fst.songs.shop-section.in-shop" },
            "In Shop must be audited above the bottom chrome"
        )
        let pinned = try XCTUnwrap(titles.min { $0.frame.minY < $1.frame.minY }, "No section title on screen")
        let fadeEnd = pinned.frame.maxY + 40
        let rows = tree.filter(SongsUITestSupport.isSongsRow).map(\.frame).filter(window.intersects)
        let rowInFade = rows.contains { $0.minY < fadeEnd || $0.maxY > chromeTop }
        // The audit may not attribute a contrast issue; no title it could mean may read below 4.5:1.
        for title in Set(titles.map(\.identifier)).sorted() {
            let element = app.descendants(matching: .any).matching(identifier: title).firstMatch
            try SongsUITestSupport.assertHeaderContrast(element, in: app, leadingTextWidth: 260)
        }
        try app.performAccessibilityAudit(for: .all) { issue in
            let element = issue.element
            let attachment = XCTAttachment(
                string: "\(issue.auditType): \(issue.detailedDescription); "
                    + "element=\(element?.identifier ?? "unidentified"), label=\(element?.label ?? "unidentified"), "
                    + "frame=\(String(describing: element?.frame)), fadeEnd=\(fadeEnd), chromeTop=\(chromeTop), "
                    + "rowInFade=\(rowInFade)"
            )
            attachment.name = "songs-section-titles-audit-issue"
            attachment.lifetime = .keepAlways
            self.add(attachment)
            guard issue.auditType == .contrast else { return false }
            guard let element, !element.frame.isEmpty else { return rowInFade }
            if element.frame.maxY > chromeTop { return true }
            if element.identifier.hasPrefix("fst.songs.shop-section.") { return false }
            if element.frame.minY < fadeEnd { return true }
            try SongsUITestSupport.assertHeaderContrast(element, in: app)
            return true
        }
    }

    /// Depth-first search of one accessibility snapshot.
    ///
    /// - Parameters:
    ///   - node: Snapshot root.
    ///   - matches: Predicate for the wanted node.
    /// - Returns: The first matching node, or `nil`.
    private static func firstNode(
        in node: XCUIElementSnapshot, where matches: (XCUIElementSnapshot) -> Bool
    ) -> XCUIElementSnapshot? {
        if matches(node) { return node }
        for child in node.children {
            if let found = firstNode(in: child, where: matches) { return found }
        }
        return nil
    }
}
