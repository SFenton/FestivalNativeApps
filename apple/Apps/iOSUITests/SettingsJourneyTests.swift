import UIKit
import XCTest

/// Native journeys for Settings: a toggle survives a cold relaunch, the inline reorder
/// lists drag to reorder, View Licenses opens a third-party-only page, Privacy Policy opens
/// a dismissible sheet, and Reset App
/// Settings restores a changed toggle to its registered default
/// (`SettingsRegistry.defaults`). Needs `tools/mock_service.py --port 18790`.
///
/// **Re-investigated and un-skipped 2026-09-28 (Lane C):** all three methods
/// were previously skipped as "consistently hung the full 300s lock-hold
/// budget, inconclusive root cause." Ruled out a product bug on inspection:
/// unlike `Features/Songs` (see `Design/MarqueeText.swift`'s fix for
/// `FST_DEBUG_STILL_BACKGROUND` not stopping its `TimelineView`), nothing in
/// `Features/Settings/**` or `FirstRunSettingsSection.swift` uses
/// `TimelineView`/`repeatForever`/`Timer`, and a live `tools/ios_sim.py drive`
/// load-then-scroll-then-tap sequence against Settings completed in under 20s.
/// Re-run individually via `tools/ios_sim.py uitest` after this lane's
/// `FestivalApp` launch-helper fix (every journey now always gets
/// `FST_DEBUG_STILL_BACKGROUND=1`): all three passed alone —
/// `testSongRowOrderReorderSheetOpensAndCloses` in 267.8s (cold
/// build-for-testing), `testResetAppSettingsRestoresChangedToggle` in 68.2s,
/// `testAccessibilityToggleSurvivesRelaunch` (a full terminate+relaunch) in
/// 281.8s. Running two of them together in one 200s batch did time out once
/// during this investigation — consistent with the original finding being
/// shared-simulator contention (this Mac had 10+ other lanes' concurrent
/// `xcodebuild` processes at points during this session) rather than a
/// deterministic hang: batch multiple Settings tests with a generous
/// `--timeout` (300s+) or run them one at a time.
final class SettingsJourneyTests: XCTestCase {
    private static var fixtureOrigin: String {
        ProcessInfo.processInfo.environment[
            "FST_SETTINGS_SYNC_FIXTURE_URL"
        ] ?? "http://127.0.0.1:18790"
    }

    @MainActor
    private func fixtureApp() -> XCUIApplication {
        FestivalApp.makeApp([
            "FST_UI_TEST_CLEAR_PROFILE": "1",
            "FST_API_BASE_URL": Self.fixtureOrigin,
            "FST_DEBUG_TAB": "settings",
        ])
    }

    @MainActor
    private func configureSlowSyncProbe(at origin: String) async throws {
        var request = URLRequest(
            url: try XCTUnwrap(URL(
                string: origin
                    + "/__fixture__/sync-fault?mode=slow&target=manifest"
                    + "&delayMs=1500&failCount=0"
            ))
        )
        request.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    @MainActor
    private func assertProgressStaysHidden(
        for duration: TimeInterval, in app: XCUIApplication,
        besideHeaderID headerID: String, originalMinY: CGFloat
    ) {
        let progress = app.descendants(matching: .any)
            .matching(identifier: "fst.settings.sync.progress").firstMatch
        let header = app.descendants(matching: .any)
            .matching(identifier: headerID).firstMatch
        let deadline = Date().addingTimeInterval(duration)
        while Date() < deadline {
            XCTAssertFalse(progress.exists, "Synced artwork exposed a progress row")
            XCTAssertEqual(
                header.frame.minY, originalMinY, accuracy: 0.5,
                "A no-work sync moved the Settings section"
            )
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
    }

    /// Toggling an accessibility override must still read back the same value after
    /// a full process relaunch (real `UserDefaults.standard`, not `FST_DEBUG_PROFILE`'s
    /// in-memory-only identity), then restore it so later tests see the default.
    @MainActor
    func testAccessibilityToggleSurvivesRelaunch() throws {
        continueAfterFailure = false
        let toggleId = "fst.settings.more-contrast"
        let firstLaunch = fixtureApp()
        firstLaunch.launch()
        let toggle = firstLaunch.switches[toggleId]
        ShellUITestSupport.openSettingsTopic("accessibility", showing: toggle, in: firstLaunch)
        SongsUITestSupport.reveal(toggle, in: firstLaunch, scrollingUp: true)
        let original = try XCTUnwrap(toggle.value as? String)
        let flipped = original == "1" ? "0" : "1"
        SongsUITestSupport.setSwitch(toggle, to: flipped)
        SongsUITestSupport.record(firstLaunch, name: "settings-toggle-before-relaunch")
        firstLaunch.terminate()

        let relaunched = fixtureApp()
        relaunched.launch()
        let restoredToggle = relaunched.switches[toggleId]
        ShellUITestSupport.openSettingsTopic("accessibility", showing: restoredToggle, in: relaunched)
        SongsUITestSupport.reveal(restoredToggle, in: relaunched, scrollingUp: true)
        XCTAssertEqual(
            restoredToggle.value as? String, flipped,
            "Accessibility override did not survive a cold relaunch"
        )
        SongsUITestSupport.record(relaunched, name: "settings-toggle-after-relaunch")
        // Restore the original value so later tests/lanes see the registered default.
        SongsUITestSupport.setSwitch(restoredToggle, to: original)
    }

    /// Sync OFF is non-destructive; Clear uses the centred explicit confirmation.
    @MainActor
    func testSyncToggleProgressAndStorageAccessibility() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchEnvironment["FST_DEBUG_ARTWORK_SYNC_PROGRESS"] = "syncing:2:10"
        app.launch()
        let toggle = app.switches["fst.settings.sync"]
        ShellUITestSupport.openSettingsTopic("syncSettings", showing: toggle, in: app)
        SongsUITestSupport.reveal(toggle, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(toggle, to: "1")
        let progress = app.descendants(matching: .any).matching(
            identifier: "fst.settings.sync.progress"
        ).firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 5), "Album art progress did not expand")
        XCTAssertTrue(
            (progress.value as? String)?.contains("20%, 2 of 10 covers") == true,
            "Progress must expose its percentage and count as one value"
        )
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
        try app.performAccessibilityAudit(
            for: [.sufficientElementDescription, .hitRegion, .textClipped]
        )

        let storage = app.descendants(matching: .any).matching(
            identifier: "fst.settings.sync-storage"
        ).firstMatch
        XCTAssertTrue(storage.label.contains("Album Art Storage"))
        let storageValue = storage.value as? String

        // Disabling Album Art Sync prompts that local art stays until manually cleared.
        toggle.tap()
        let disableAlert = app.alerts["Disable Album Art Sync?"]
        let disableCancel = app.buttons["fst.settings.sync.turn-off.cancel"].firstMatch
        let disableConfirm = app.buttons["fst.settings.sync.turn-off.confirm"].firstMatch
        XCTAssertTrue(disableAlert.waitForExistence(timeout: 5))
        XCTAssertTrue(disableCancel.exists && disableConfirm.exists)
        XCTAssertEqual(toggle.value as? String, "1")
        disableCancel.tap()
        XCTAssertTrue(disableConfirm.waitForNonExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(progress.exists)

        SongsUITestSupport.tapSwitch(toggle)
        XCTAssertTrue(disableConfirm.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")
        disableConfirm.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        let collapsed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: progress
        )
        XCTAssertEqual(XCTWaiter.wait(for: [collapsed], timeout: 5), .completed)
        XCTAssertTrue(storage.waitForExistence(timeout: 2))
        XCTAssertEqual(storage.value as? String, storageValue)
        XCTAssertTrue(app.switches["fst.settings.sync-on-cellular"].exists)
        let imageArt = app.switches["fst.settings.image-art-on-cellular"]
        XCTAssertTrue(imageArt.exists)
        XCTAssertEqual(imageArt.value as? String, "1")
        SongsUITestSupport.setSwitch(toggle, to: "1")
        XCTAssertTrue(progress.waitForExistence(timeout: 5), "Progress did not return after re-enable")

        let clearAll = app.buttons["fst.settings.sync.clear-all"].firstMatch
        let clearArt = app.buttons["fst.settings.sync-storage.clear"].firstMatch
        XCTAssertTrue(clearArt.waitForExistence(timeout: 2))
        XCTAssertEqual(clearArt.label, "Clear Album Art")
        XCTAssertGreaterThanOrEqual(clearArt.frame.width, 44)
        XCTAssertGreaterThanOrEqual(clearArt.frame.height, 44)
        SongsUITestSupport.reveal(clearAll, in: app, scrollingUp: false)
        clearAll.tap()
        let cancel = app.buttons["fst.settings.sync.clear-all.cancel"].firstMatch
        let confirm = app.buttons["fst.settings.sync.clear-all.confirm"].firstMatch
        XCTAssertTrue(app.alerts["Clear All Synced Data?"].waitForExistence(timeout: 5))
        XCTAssertTrue(cancel.exists && confirm.exists)
        cancel.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "1")

        clearAll.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(
            FeedbackJourney.waitUntil(timeout: 10) {
                (storage.value as? String) == "0 KB"
            }
        )
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(progress.waitForExistence(timeout: 10), "Clear with Sync ON re-syncs artwork")
    }

    /// Album Art on Cellular remains independently interactive while Sync is off.
    @MainActor
    func testImageArtOnCellularCanBeDisabledWhileSyncIsOff() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchArguments += ["-fst.settings.syncEnabled", "NO"]
        app.launch()
        let imageArt = app.switches["fst.settings.image-art-on-cellular"]
        ShellUITestSupport.openSettingsTopic("syncSettings", showing: imageArt, in: app)
        SongsUITestSupport.reveal(imageArt, in: app, scrollingUp: true)
        XCTAssertEqual(imageArt.value as? String, "1")
        SongsUITestSupport.setSwitch(imageArt, to: "0")
        XCTAssertEqual(imageArt.value as? String, "0")
        XCTAssertTrue(imageArt.isEnabled)
        XCTAssertGreaterThanOrEqual(imageArt.frame.height, 44)
        SongsUITestSupport.setSwitch(imageArt, to: "1")
        XCTAssertEqual(imageArt.value as? String, "1")
    }

    /// Album art storage stays readable as a zero value at the largest text size.
    @MainActor
    func testSyncStorageIsZeroAtAX5Accessibility() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            UIContentSizeCategory.accessibilityExtraExtraExtraLarge.rawValue,
            "-fst.settings.syncEnabled", "NO",
        ]
        app.launch()
        let storage = app.descendants(matching: .any).matching(
            identifier: "fst.settings.sync-storage"
        ).firstMatch
        ShellUITestSupport.openSettingsTopic("syncSettings", showing: storage, in: app)
        SongsUITestSupport.reveal(storage, in: app, scrollingUp: true)
        XCTAssertTrue(storage.label.contains("Album Art Storage"))
        XCTAssertEqual(storage.value as? String, "0 KB")
        XCTAssertGreaterThanOrEqual(storage.frame.height, 44)
        try app.performAccessibilityAudit(
            for: [.sufficientElementDescription, .hitRegion, .textClipped]
        )
    }

    /// A foreground-active re-probe of already-synced art remains visually silent.
    @MainActor
    func testForegroundSyncedArtworkProbeStaysSilent() async throws {
        continueAfterFailure = false
        let origin = Self.fixtureOrigin
        try await configureSlowSyncProbe(at: origin)
        let app = fixtureApp()
        app.launchEnvironment["FST_ARTWORK_DISK_ROOT"] =
            "/tmp/fst-settings-foreground-\(UUID().uuidString)"
        app.launch()
        let toggle = app.switches["fst.settings.sync"]
        ShellUITestSupport.openSettingsTopic("syncSettings", showing: toggle, in: app)
        let storage = app.descendants(matching: .any)
            .matching(identifier: "fst.settings.sync-storage").firstMatch
        let progress = app.descendants(matching: .any)
            .matching(identifier: "fst.settings.sync.progress").firstMatch
        XCTAssertTrue(
            FeedbackJourney.waitUntil(timeout: FestivalApp.budget(30)) {
                guard storage.exists,
                      let value = storage.value as? String,
                      !value.isEmpty, value != "0 KB" else { return false }
                return !progress.exists
            },
            "Initial artwork sync did not finish"
        )
        let networkHeader = app.descendants(matching: .any)
            .matching(identifier: "fst.settings.sync.section.network").firstMatch
        XCTAssertTrue(networkHeader.waitForExistence(timeout: 5))
        let headerMinY = networkHeader.frame.minY
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(networkHeader.waitForExistence(timeout: 5))
        assertProgressStaysHidden(
            for: 3, in: app,
            besideHeaderID: "fst.settings.sync.section.network",
            originalMinY: headerMinY
        )
    }

    /// Turning Sync off and back on does not reveal progress for bytes already on disk.
    @MainActor
    func testSyncedArtworkToggleOffOnStaysSilent() async throws {
        continueAfterFailure = false
        let origin = Self.fixtureOrigin
        try await configureSlowSyncProbe(at: origin)
        let app = fixtureApp()
        app.launchEnvironment["FST_ARTWORK_DISK_ROOT"] =
            "/tmp/fst-settings-toggle-\(UUID().uuidString)"
        app.launch()
        let toggle = app.switches["fst.settings.sync"]
        ShellUITestSupport.openSettingsTopic("syncSettings", showing: toggle, in: app)
        let storage = app.descendants(matching: .any)
            .matching(identifier: "fst.settings.sync-storage").firstMatch
        let progress = app.descendants(matching: .any)
            .matching(identifier: "fst.settings.sync.progress").firstMatch
        XCTAssertTrue(
            FeedbackJourney.waitUntil(timeout: FestivalApp.budget(30)) {
                guard storage.exists,
                      let value = storage.value as? String,
                      !value.isEmpty, value != "0 KB" else { return false }
                return !progress.exists
            },
            "Initial artwork sync did not finish"
        )

        toggle.tap()
        let confirm = app.buttons[
            "fst.settings.sync.turn-off.confirm"
        ].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        let collapsed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: progress
        )
        XCTAssertEqual(XCTWaiter.wait(for: [collapsed], timeout: 5), .completed)

        let networkHeader = app.descendants(matching: .any)
            .matching(identifier: "fst.settings.sync.section.network").firstMatch
        let headerMinY = networkHeader.frame.minY
        SongsUITestSupport.setSwitch(toggle, to: "1")
        assertProgressStaysHidden(
            for: 3, in: app,
            besideHeaderID: "fst.settings.sync.section.network",
            originalMinY: headerMinY
        )
    }

    /// Operator batch 6 (6.11): enabling Independent Song Row Visual Order shows its
    /// reorder list inline (no sheet), and CHOpt Text Path Column Order rows reorder by
    /// dragging their grip handle; Reset restores the default order.
    @MainActor
    func testInlineReorderListsDragToReorder() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let enable = app.switches["fst.settings.enable-visual-order"]
        ShellUITestSupport.openSettingsTopic("appSettings", showing: enable, in: app)
        SongsUITestSupport.reveal(enable, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(enable, to: "1")
        let visualScore = app.descendants(matching: .any)
            .matching(identifier: "fst.settings.song-row-order.score").firstMatch
        XCTAssertTrue(visualScore.waitForExistence(timeout: 10), "Visual order list is not inline")
        XCTAssertFalse(app.buttons["Done"].exists, "No reorder sheet")

        func row(_ key: String) -> XCUIElement {
            app.descendants(matching: .any)
                .matching(identifier: "fst.settings.path-column-order.\(key)").firstMatch
        }
        // Earlier runs may have left a custom order: find the current first and last rows.
        let keys = ["note", "beat", "time", "od", "score"]
        ShellUITestSupport.leaveSettingsTopic(in: app)
        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: row("note"), in: app)
        SongsUITestSupport.reveal(row("score"), in: app, scrollingUp: true)
        SongsUITestSupport.reveal(row("note"), in: app, scrollingUp: false)
        let first = try XCTUnwrap(keys.map(row).first { $0.value as? String == "1 of 5" })
        let last = try XCTUnwrap(keys.map(row).first { $0.value as? String == "5 of 5" })
        XCTAssertLessThan(first.frame.minY, last.frame.minY)
        SongsUITestSupport.record(app, name: "settings-path-columns-before-drag")

        // Drag the last row by its leading grip handle onto the first.
        last.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).press(
            forDuration: 0.3,
            thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.3))
        )
        let moved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "1 of 5"), object: last
        )
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 10), .completed, "Row was not dragged to the top")
        XCTAssertEqual(first.value as? String, "2 of 5")
        SongsUITestSupport.record(app, name: "settings-path-columns-after-drag")
        let score = row("score")

        // A quick swipe that starts on the list still scrolls the page.
        let before = score.frame.minY
        app.swipeUp()
        XCTAssertNotEqual(score.frame.minY, before, "Swiping over a reorder list must scroll the page")

        ShellUITestSupport.leaveSettingsTopic(in: app)
        let resetButton = app.buttons["fst.settings.reset"]
        SongsUITestSupport.reveal(resetButton, in: app, scrollingUp: true)
        resetButton.tap()
        // The page button shares the dialog button's label; tap the dialog's.
        let confirmations = app.buttons.matching(NSPredicate(format: "label == %@", "Reset App Settings"))
        let dialog = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count > 1"), object: confirmations
        )
        XCTAssertEqual(XCTWaiter.wait(for: [dialog], timeout: 10), .completed)
        let confirm = try XCTUnwrap(
            confirmations.allElementsBoundByIndex.first { $0.isHittable && $0.identifier != "fst.settings.reset" }
        )
        confirm.tap()
        ShellUITestSupport.openSettingsTopic("scoreAndPath", showing: score, in: app)
        SongsUITestSupport.reveal(score, in: app, scrollingUp: false)
        let restored = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "5 of 5"), object: score
        )
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 10), .completed)
        ShellUITestSupport.leaveSettingsTopic(in: app)
        ShellUITestSupport.openSettingsTopic("appSettings", showing: enable, in: app)
        XCTAssertFalse(visualScore.exists, "Reset turns the independent visual order off")
    }

    /// Settings hides the Third-Party Licenses row when the build has no third-party software,
    /// while the `/settings/licenses` deep link still renders the third-party-only page.
    @MainActor
    func testLicensesRowIsHiddenOnSettingsWhenBuildUsesNoThirdPartySoftware() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let privacy = app.buttons["fst.settings.privacy-policy"]
        SongsUITestSupport.reveal(privacy, in: app, scrollingUp: true)
        XCTAssertFalse(app.buttons["fst.settings.licenses"].exists,
                       "Settings hides Third-Party Licenses when the build has no third-party software")
        app.terminate()

        let licensesRoute = fixtureApp()
        licensesRoute.launchEnvironment["FST_DEBUG_ROUTE"] = "licenses"
        licensesRoute.launch()
        XCTAssertTrue(licensesRoute.staticTexts["Third-Party Software"].waitForExistence(timeout: 10))
        XCTAssertFalse(licensesRoute.staticTexts["Bundled Assets"].exists)
        XCTAssertFalse(licensesRoute.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Iconography")).firstMatch.exists)
        SongsUITestSupport.record(licensesRoute, name: "settings-licenses-page")
    }

    /// Issue #98: the Privacy Policy row opens the policy as a titled sheet whose text
    /// scrolls to its Contact section, and the system Close returns to Settings.
    @MainActor
    func testPrivacyPolicyRowOpensDismissibleSheet() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let row = app.buttons["fst.settings.privacy-policy"]
        SongsUITestSupport.reveal(row, in: app, scrollingUp: true)
        row.tap()

        XCTAssertTrue(app.navigationBars["Privacy Policy"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["fst.privacy-policy.effective-date"].exists)
        let firstHeading = app.staticTexts["fst.privacy-policy.section.information-collected"]
        XCTAssertTrue(firstHeading.exists)
        SongsUITestSupport.record(app, name: "settings-privacy-policy-top")

        let window = app.windows.firstMatch
        let content = app.scrollViews["fst.privacy-policy.content"]
        if #available(iOS 27.0, *),
           [CGSize(width: 402, height: 874), CGSize(width: 466, height: 678)].contains(window.frame.size) {
            XCTAssertEqual(content.frame.maxY, window.frame.maxY, accuracy: 1,
                           "The full-height sheet scrolls to the display edge, not just the safe-area edge")
            let screenshot = window.screenshot()
            let lines = RecognizedText.lines(in: screenshot)
            let pointsPerPixel = window.frame.height / screenshot.image.size.height
            let overview = try XCTUnwrap(lines.first { $0.text == "Overview" })
            let information = try XCTUnwrap(lines.first { $0.text == "Information We Collect" })
            XCTAssertEqual((information.frame.minY - overview.frame.minY) * pointsPerPixel, 303, accuracy: 1.5,
                           "Wrapped policy paragraphs do not accumulate extra leading")
            if window.frame.width == 466 {
                let first = try XCTUnwrap(lines.first { $0.text.hasPrefix("Festival Score Tracker is an independent") })
                let last = try XCTUnwrap(lines.first { $0.text.hasSuffix("by Epic Games.") })
                let opening = lines.filter {
                    $0.frame.minY >= first.frame.minY && $0.frame.minY <= last.frame.minY
                        && abs($0.frame.minX - first.frame.minX) * pointsPerPixel <= 4
                }
                XCTAssertEqual(opening.count, 5, "The opening paragraph wraps like the reference")
                let close = app.buttons["fst.privacy-policy.close"]
                let rightEdge = try XCTUnwrap(opening.map(\.frame.maxX).max())
                XCTAssertLessThanOrEqual(rightEdge * window.frame.width / screenshot.image.size.width, close.frame.minX - 20,
                                         "The folded policy keeps rendered text clear of the Close rail")
            }
        }

        let contact = app.staticTexts["fst.privacy-policy.section.contact"]
        let contactLink = app.links.matching(
            NSPredicate(format: "label CONTAINS %@", "github.com/SFenton/FestivalNativeApps/issues")
        ).firstMatch
        for _ in 0..<12 where !contactLink.isHittable { content.swipeUp() }
        XCTAssertTrue(contact.isHittable, "The policy does not scroll to its Contact section")
        XCTAssertTrue(contactLink.isHittable, "Contact Us exposes the public issues address as a link")
        XCTAssertGreaterThan(contactLink.frame.minY, contact.frame.minY, "The link follows the Contact heading")
        SongsUITestSupport.record(app, name: "settings-privacy-policy-contact")

        let close = app.buttons["fst.privacy-policy.close"]
        XCTAssertTrue(close.isHittable)
        XCTAssertEqual(close.label, "Close")
        close.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let closed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: app.navigationBars["Privacy Policy"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 10), .completed)
    }

    /// The policy's body grows at AX5 and offers native selection without entering edit mode.
    @MainActor
    func testPrivacyPolicyBodyGrowsAndOffersCopyAtLargestText() throws {
        continueAfterFailure = false
        var standardLineHeight: CGFloat = 0
        for size in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let app = fixtureApp()
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size.rawValue]
            app.launch()
            let row = app.buttons["fst.settings.privacy-policy"]
            let window = app.windows.firstMatch
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15))
            SongsUITestSupport.reveal(row, in: app, scrollingUp: true)
            row.tap()
            XCTAssertTrue(app.navigationBars["Privacy Policy"].waitForExistence(timeout: 10))
            let screenshot = window.screenshot()
            let lines = RecognizedText.lines(in: screenshot)
            let line = try XCTUnwrap(lines.first { $0.text.hasPrefix("Festival") })
            let scale = window.frame.height / screenshot.image.size.height
            if size == .large {
                standardLineHeight = line.frame.height * scale
                app.terminate()
                continue
            }

            XCTAssertGreaterThan(line.frame.height * scale, standardLineHeight * RecognizedText.minimumGrowth)
            if #available(iOS 27.0, *),
               [CGSize(width: 402, height: 874), CGSize(width: 466, height: 678)].contains(window.frame.size) {
                let third = try XCTUnwrap(lines.first { $0.text.hasPrefix("independent") })
                XCTAssertEqual((third.frame.minY - line.frame.minY) * scale / 2, 63, accuracy: 2,
                               "AX5 body uses the reference line advance without accumulating extra leading")
            }
            let x = (line.frame.minX + line.frame.height / 2) * window.frame.width / screenshot.image.size.width
            let word = window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x, dy: line.frame.midY * scale))
            word.press(forDuration: 1)
            let copy = app.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@ AND (elementType == %d OR elementType == %d)",
                            "Copy", XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.menuItem.rawValue)
            ).firstMatch
            XCTAssertTrue(copy.waitForExistence(timeout: 5), "Selecting policy text offers Copy")
            XCTAssertFalse(app.keyboards.firstMatch.exists, "Selecting read-only text must not enter edit mode")
            SongsUITestSupport.record(app, name: "settings-privacy-policy-ax5-selection")
        }
    }

    /// Reset App Settings restores a changed toggle to its registered default.
    @MainActor
    func testResetAppSettingsRestoresChangedToggle() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        let hideShop = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: hideShop, in: app)
        SongsUITestSupport.reveal(hideShop, in: app, scrollingUp: true)
        SongsUITestSupport.setSwitch(hideShop, to: "1")
        SongsUITestSupport.record(app, name: "settings-hide-shop-before-reset")

        ShellUITestSupport.leaveSettingsTopic(in: app)
        let resetButton = app.buttons["fst.settings.reset"]
        SongsUITestSupport.reveal(resetButton, in: app, scrollingUp: false)
        resetButton.tap()
        let confirmations = app.buttons.matching(NSPredicate(format: "label == %@", "Reset App Settings"))
        let dialog = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count > 1"), object: confirmations
        )
        XCTAssertEqual(XCTWaiter.wait(for: [dialog], timeout: 10), .completed)
        let confirm = try XCTUnwrap(
            confirmations.allElementsBoundByIndex.first { $0.isHittable && $0.identifier != "fst.settings.reset" }
        )
        confirm.tap()

        let restoredHideShop = app.switches["fst.settings.hide-shop"]
        ShellUITestSupport.openSettingsTopic("itemShop", showing: restoredHideShop, in: app)
        SongsUITestSupport.reveal(restoredHideShop, in: app, scrollingUp: true)
        let settledOff = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "0"), object: restoredHideShop
        )
        XCTAssertEqual(XCTWaiter.wait(for: [settledOff], timeout: 10), .completed)
        SongsUITestSupport.record(app, name: "settings-hide-shop-after-reset")
    }

    /// **Removed (#374):** the Debug-only Diagnostics section (Tap Diagnostics, Tap
    /// Telemetry) must not render in this Debug build. Sweeps the whole page from the top
    /// to Reset App Settings so a lazily realized section cannot slip past offscreen.
    @MainActor
    func testDiagnosticsSectionIsAbsentInDebug() throws {
        continueAfterFailure = false
        let app = fixtureApp()
        app.launch()
        #if FST_UIKIT_PORT
        XCTAssertTrue(app.buttons["fst.settings.topic.appSettings"].waitForExistence(timeout: 15), "Settings did not load")
        let accessibility = app.buttons["fst.settings.topic.accessibility"]
        #else
        XCTAssertTrue(app.staticTexts["App Settings"].waitForExistence(timeout: 15), "Settings did not load")
        let accessibility = app.switches["fst.settings.more-contrast"]
        #endif
        XCTAssertFalse(app.buttons["fst.quick-links.open"].exists, "Settings must not offer Quick Links")
        let reset = app.buttons["fst.settings.reset"]
        // Positive control: the sweep must pass Accessibility, where Diagnostics used to sit.
        var sawAccessibility = false
        var reachedReset = false
        for _ in 0..<24 {
            XCTAssertFalse(app.switches["fst.settings.tap-diagnostics"].exists, "Tap Diagnostics is back")
            XCTAssertFalse(app.switches["fst.settings.tap-telemetry"].exists, "Tap Telemetry is back")
            XCTAssertFalse(app.staticTexts["Diagnostics"].exists, "The Diagnostics section header is back")
            XCTAssertFalse(app.staticTexts["Tap Diagnostics"].exists, "Tap Diagnostics copy is back")
            sawAccessibility = sawAccessibility || accessibility.exists
            if reset.exists && reset.isHittable {
                reachedReset = true
                break
            }
            app.swipeUp()
        }
        XCTAssertTrue(sawAccessibility, "The sweep never passed the Accessibility section")
        XCTAssertTrue(reachedReset, "Did not sweep Settings down to Reset App Settings")
        SongsUITestSupport.record(app, name: "settings-no-diagnostics")
    }
}
